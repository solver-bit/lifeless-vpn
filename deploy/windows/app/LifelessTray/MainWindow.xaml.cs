using System.Diagnostics;
using System.IO;
using System.Text;
using System.Windows;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Threading;
using Drawing = System.Drawing;
using Forms = System.Windows.Forms;
using KeyEventArgs = System.Windows.Input.KeyEventArgs;
using Brushes = System.Windows.Media.Brushes;
using Color = System.Windows.Media.Color;

namespace LifelessTray;

public partial class MainWindow : Window
{
    private readonly VpnController _vpn = new();
    private readonly bool _startMinimized;
    private bool _autoConnect;

    private readonly SolidColorBrush _accent = new(Color.FromRgb(0xE3, 0x0C, 0x00));
    private readonly SolidColorBrush _text = new(Color.FromRgb(0xF2, 0xF2, 0xF2));
    private readonly SolidColorBrush _muted = new(Color.FromRgb(0x8A, 0x8A, 0x8A));
    private readonly SolidColorBrush _mutedDot = new(Color.FromRgb(0x5C, 0x5C, 0x5C));
    private readonly SolidColorBrush _error = new(Color.FromRgb(0xFF, 0x6B, 0x5E));
    private readonly SolidColorBrush _surface = new(Color.FromRgb(0x1E, 0x1E, 0x1E));
    private readonly SolidColorBrush _borderStrong = new(Color.FromRgb(0x3A, 0x3A, 0x3A));

    private VpnState _state = VpnState.Disconnected;
    private string _message = "";
    private string? _noteText;
    private bool _noteIsError;
    private bool _uiReady;
    private bool _checking;
    private bool _autoToggling;
    private bool _suppressAuto;
    private bool _exiting;
    private bool _disposed;
    private bool _logsVisible;
    private bool _lastUseCursor;
    private long _autoHiddenAt;
    private long _showGuardUntil;
    private DispatcherTimer? _logTimer;

    private Forms.NotifyIcon? _tray;
    private Drawing.Icon? _iconOn;
    private Drawing.Icon? _iconOff;
    private Stream? _iconOnStream;
    private Stream? _iconOffStream;
    private Forms.ToolStripMenuItem? _miOpen;
    private Forms.ToolStripMenuItem? _miStatus;
    private Forms.ToolStripMenuItem? _miToggle;
    private Forms.ToolStripMenuItem? _miCheck;
    private Forms.ToolStripMenuItem? _miAutoStart;
    private Forms.ToolStripMenuItem? _miAutoConnect;

    public MainWindow(bool startMinimized)
    {
        _startMinimized = startMinimized;
        InitializeComponent();

        Closing += (_, e) =>
        {
            if (_exiting) return;
            // Закрытие панели (Alt+F4) — это сворачивание в трей, а не выход.
            e.Cancel = true;
            _autoHiddenAt = 0;
            HidePanel();
        };

        _vpn.StateChanged += OnStateChanged;
        _vpn.MetricsUpdated += OnMetricsUpdated;
    }

    /// <summary>Вызывается один раз из App после создания окна.</summary>
    public void Initialize()
    {
        var settings = SettingsStore.Load();
        _autoConnect = settings.AutoConnect;

        _uiReady = false;
        _vpn.SetTransport(settings.Transport);
        QuicRadio.IsChecked = _vpn.Transport == "quic";
        TcpRadio.IsChecked = _vpn.Transport == "tcp";
        ServerText.Text = ProfileInfo.AddressFor(_vpn.ProfilePath);
        _uiReady = true;

        CreateTray();
        ResetMetrics();
        UpdateUi();

        // Состояние задачи автозапуска читаем в фоне (schtasks).
        _ = Task.Run(() =>
        {
            bool on = _vpn.IsAutoStartEnabled();
            Dispatcher.BeginInvoke(new Action(() =>
            {
                _suppressAuto = true;
                AutoStartToggle.IsChecked = on;
                _suppressAuto = false;
            }));
        });

        _logTimer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(1) };
        _logTimer.Tick += (_, _) => { if (_logsVisible && IsVisible) RefreshLogs(); };
        _logTimer.Start();

        // Автоподключение при запуске (в том числе при автозапуске с --minimized).
        if (_autoConnect)
        {
            _ = Task.Run(async () =>
            {
                await Task.Delay(350).ConfigureAwait(false);
                _ = Dispatcher.BeginInvoke(new Action(() => { _ = ToggleConnectionAsync(); }));
            });
        }
    }

    // ---------------------------------------------------------------- panel

    public void ShowPanel(bool useCursor)
    {
        if (_exiting) return;
        _showGuardUntil = Environment.TickCount64 + 300;
        _lastUseCursor = useCursor;
        if (!IsVisible)
        {
            Opacity = 0;
            Show();
        }
        UpdateLayout();
        PositionWindow(useCursor);
        Opacity = 1;
        Activate();
        Topmost = true;
        Focus();
        if (_logsVisible) RefreshLogs();
    }

    private void HidePanel()
    {
        if (IsVisible) Hide();
    }

    private void PositionWindow(bool useCursor)
    {
        var wa = Forms.Screen.PrimaryScreen?.WorkingArea
                 ?? new Drawing.Rectangle(0, 0, 1920, 1080);
        if (useCursor)
        {
            wa = Forms.Screen.FromPoint(Forms.Cursor.Position).WorkingArea;
        }

        var dpi = VisualTreeHelper.GetDpi(this);
        double w = ActualWidth > 0 ? ActualWidth : Width;
        double h = ActualHeight > 0 ? ActualHeight : 340;
        double left = wa.Right / dpi.DpiScaleX - w - 2;
        double top = wa.Bottom / dpi.DpiScaleY - h - 2;
        Left = Math.Max(wa.Left / dpi.DpiScaleX, left);
        Top = Math.Max(wa.Top / dpi.DpiScaleY, top);
    }

    private void Header_MouseLeftButtonDown(object sender, MouseButtonEventArgs e)
    {
        if (e.LeftButton != MouseButtonState.Pressed) return;
        try { DragMove(); } catch { }
    }

    private void Hide_Click(object sender, RoutedEventArgs e)
    {
        _autoHiddenAt = 0;
        HidePanel();
    }

    private void Window_KeyDown(object sender, KeyEventArgs e)
    {
        if (e.Key == Key.Escape)
        {
            _autoHiddenAt = 0;
            HidePanel();
            e.Handled = true;
        }
    }

    private void Window_Deactivated(object? sender, EventArgs e)
    {
        if (!IsVisible || _exiting) return;
        if (Environment.TickCount64 < _showGuardUntil) return;
        _autoHiddenAt = Environment.TickCount64;
        HidePanel();
    }

    // ---------------------------------------------------------------- actions

    private async void Primary_Click(object sender, RoutedEventArgs e)
    {
        await ToggleConnectionAsync();
    }

    private async Task ToggleConnectionAsync()
    {
        switch (_vpn.State)
        {
            case VpnState.Connecting:
            case VpnState.Connected:
                await _vpn.DisconnectAsync();
                break;
            case VpnState.Disconnecting:
                break;
            default:
                await _vpn.ConnectAsync();
                break;
        }
    }

    private async void Check_Click(object sender, RoutedEventArgs e)
    {
        await RunCheckAsync();
    }

    private async Task RunCheckAsync()
    {
        if (_checking || _vpn.IsBusy) return;
        _checking = true;
        _noteText = null;
        UpdateUi();
        try
        {
            var (ok, text, _) = await _vpn.CheckAsync();
            _noteText = text;
            _noteIsError = !ok;
        }
        catch (Exception ex)
        {
            _noteText = "Проверка не удалась: " + ex.Message;
            _noteIsError = true;
        }
        finally
        {
            _checking = false;
            UpdateUi();
        }
    }

    private void Logs_Click(object sender, RoutedEventArgs e)
    {
        _logsVisible = !_logsVisible;
        LogsPanel.Visibility = _logsVisible ? Visibility.Visible : Visibility.Collapsed;
        UpdateLayout();
        PositionWindow(_lastUseCursor);
        if (_logsVisible) RefreshLogs();
    }

    private void OpenLogsFolder_Click(object sender, RoutedEventArgs e)
    {
        try
        {
            Directory.CreateDirectory(AppLog.LogDir);
            Process.Start(new ProcessStartInfo("explorer.exe", $"\"{AppLog.LogDir}\"")
            {
                UseShellExecute = true,
            });
        }
        catch (Exception ex)
        {
            AppLog.Error("Не удалось открыть папку логов: " + ex.Message);
        }
    }

    private void AutoStart_Click(object sender, RoutedEventArgs e)
    {
        if (_suppressAuto) return;
        ApplyAutoStart(AutoStartToggle.IsChecked == true);
    }

    private void ApplyAutoStart(bool want)
    {
        if (_autoToggling) return;
        _autoToggling = true;
        try
        {
            var (ok, msg) = _vpn.SetAutoStart(want);
            _suppressAuto = true;
            AutoStartToggle.IsChecked = ok ? want : _vpn.IsAutoStartEnabled();
            _suppressAuto = false;
            if (ok)
            {
                _noteText = want ? "Автозапуск включён (задача планировщика)" : "Автозапуск выключен";
                _noteIsError = false;
            }
            else
            {
                _noteText = "Автозапуск не изменён: " + msg;
                _noteIsError = true;
            }
        }
        finally
        {
            _autoToggling = false;
            UpdateUi();
        }
    }

    private async void Transport_Checked(object sender, RoutedEventArgs e)
    {
        if (!_uiReady) return;
        var want = TcpRadio.IsChecked == true ? "tcp" : "quic";
        if (want == _vpn.Transport) return;

        _vpn.SetTransport(want);
        var s = SettingsStore.Load();
        s.Transport = want;
        SettingsStore.Save(s);
        ServerText.Text = ProfileInfo.AddressFor(_vpn.ProfilePath);
        _noteText = null;
        AppLog.Info($"Транспорт: {want.ToUpperInvariant()}");

        if (_state == VpnState.Connected)
        {
            await _vpn.DisconnectAsync();
            await _vpn.ConnectAsync();
        }
    }

    // ---------------------------------------------------------------- state

    private void OnStateChanged(VpnState state, string message)
    {
        if (!Dispatcher.CheckAccess())
        {
            Dispatcher.BeginInvoke(new Action(() => OnStateChanged(state, message)));
            return;
        }
        _state = state;
        _message = message ?? "";
        _noteText = null;
        _noteIsError = false;
        if (state is VpnState.Connecting or VpnState.Disconnected or VpnState.Error)
        {
            ResetMetrics();
        }
        UpdateUi();
        if (state == VpnState.Error)
        {
            try
            {
                var tip = _message.Length > 200 ? _message[..200] : _message;
                _tray?.ShowBalloonTip(3500, "Lifeless VPN", tip, Forms.ToolTipIcon.Warning);
            }
            catch { }
        }
    }

    private void OnMetricsUpdated(ApiStatus st, double upBps, double downBps)
    {
        if (!Dispatcher.CheckAccess())
        {
            Dispatcher.BeginInvoke(new Action(() => OnMetricsUpdated(st, upBps, downBps)));
            return;
        }
        if (_state != VpnState.Connected) return;

        PingValue.Text = st.RttMs > 0 ? $"{st.RttMs} мс" : "—";
        ChannelsValue.Text = st.Channels.ToString();
        StreamsValue.Text = st.Streams.ToString();
        SpeedDownValue.Text = "↓ " + FormatSpeed(downBps);
        SpeedUpValue.Text = "↑ " + FormatSpeed(upBps);
        TrafficDownValue.Text = "↓ " + FormatBytes(st.Down);
        TrafficUpValue.Text = "↑ " + FormatBytes(st.Up);
    }

    private void ResetMetrics()
    {
        PingValue.Text = "—";
        ChannelsValue.Text = "—";
        StreamsValue.Text = "—";
        SpeedDownValue.Text = "↓ —";
        SpeedUpValue.Text = "↑ —";
        TrafficDownValue.Text = "↓ —";
        TrafficUpValue.Text = "↑ —";
    }

    private void UpdateUi()
    {
        if (_tray == null) return; // окно ещё не инициализировано

        var state = _state;
        bool busy = state is VpnState.Connecting or VpnState.Disconnecting;

        QuicRadio.IsEnabled = !busy;
        TcpRadio.IsEnabled = !busy;
        CheckButton.IsEnabled = !busy && !_checking;
        AutoStartToggle.IsEnabled = !_autoToggling;

        switch (state)
        {
            case VpnState.Connected:
                StatusText.Text = "ПОДКЛЮЧЕНО";
                StatusDot.Fill = _accent;
                PrimaryButton.Content = "ОТКЛЮЧИТЬСЯ";
                PrimaryButton.IsEnabled = true;
                PrimaryButton.Background = _surface;
                PrimaryButton.BorderBrush = _borderStrong;
                PrimaryButton.Foreground = _text;
                MetricsCard.Opacity = 1.0;
                break;
            case VpnState.Connecting:
                StatusText.Text = "ПОДКЛЮЧЕНИЕ…";
                StatusDot.Fill = _accent;
                PrimaryButton.Content = "ОТМЕНА";
                PrimaryButton.IsEnabled = true;
                PrimaryButton.Background = _surface;
                PrimaryButton.BorderBrush = _borderStrong;
                PrimaryButton.Foreground = _text;
                MetricsCard.Opacity = 0.45;
                break;
            case VpnState.Disconnecting:
                StatusText.Text = "ОТКЛЮЧЕНИЕ…";
                StatusDot.Fill = _mutedDot;
                PrimaryButton.Content = "ОТКЛЮЧЕНИЕ…";
                PrimaryButton.IsEnabled = false;
                PrimaryButton.Background = _surface;
                PrimaryButton.BorderBrush = _borderStrong;
                PrimaryButton.Foreground = _text;
                MetricsCard.Opacity = 0.45;
                break;
            case VpnState.Error:
                StatusText.Text = "ОШИБКА";
                StatusDot.Fill = _error;
                PrimaryButton.Content = "ПОДКЛЮЧИТЬСЯ";
                PrimaryButton.IsEnabled = true;
                PrimaryButton.Background = _accent;
                PrimaryButton.BorderBrush = Brushes.Transparent;
                PrimaryButton.Foreground = Brushes.White;
                MetricsCard.Opacity = 0.45;
                break;
            default:
                StatusText.Text = "ОТКЛЮЧЕНО";
                StatusDot.Fill = _mutedDot;
                PrimaryButton.Content = "ПОДКЛЮЧИТЬСЯ";
                PrimaryButton.IsEnabled = true;
                PrimaryButton.Background = _accent;
                PrimaryButton.BorderBrush = Brushes.Transparent;
                PrimaryButton.Foreground = Brushes.White;
                MetricsCard.Opacity = 0.45;
                break;
        }

        string text;
        SolidColorBrush color;
        if (_checking)
        {
            text = $"Проверка профиля ({_vpn.Transport.ToUpperInvariant()})…";
            color = _muted;
        }
        else if (_noteText != null)
        {
            text = _noteText;
            color = _noteIsError ? _error : _muted;
        }
        else
        {
            text = _message;
            color = state == VpnState.Error ? _error : _muted;
        }

        if (!string.IsNullOrEmpty(text))
        {
            MessageText.Text = text;
            MessageText.Foreground = color;
            MessageText.Visibility = Visibility.Visible;
        }
        else
        {
            MessageText.Text = "";
            MessageText.Visibility = Visibility.Collapsed;
        }

        UpdateTrayState();

        if (IsVisible)
        {
            Dispatcher.BeginInvoke(DispatcherPriority.Background, new Action(() =>
            {
                if (!IsVisible) return;
                UpdateLayout();
                PositionWindow(_lastUseCursor);
            }));
        }
    }

    private void UpdateTrayState()
    {
        if (_tray == null) return;
        _tray.Icon = _state == VpnState.Connected ? _iconOn : _iconOff;
        _tray.Text = _state switch
        {
            VpnState.Connected => "Lifeless VPN — подключено",
            VpnState.Connecting => "Lifeless VPN — подключение…",
            VpnState.Disconnecting => "Lifeless VPN — отключение…",
            VpnState.Error => "Lifeless VPN — ошибка",
            _ => "Lifeless VPN — отключено",
        };
        if (_miStatus != null)
        {
            _miStatus.Text = _state switch
            {
                VpnState.Connected => "Статус: подключено",
                VpnState.Connecting => "Статус: подключение…",
                VpnState.Disconnecting => "Статус: отключение…",
                VpnState.Error => "Статус: ошибка",
                _ => "Статус: отключено",
            };
        }
    }

    // ---------------------------------------------------------------- tray

    private void CreateTray()
    {
        var onSri = System.Windows.Application.GetResourceStream(
            new Uri("pack://application:,,,/Assets/lifeless-on.ico", UriKind.Absolute));
        var offSri = System.Windows.Application.GetResourceStream(
            new Uri("pack://application:,,,/Assets/lifeless-off.ico", UriKind.Absolute));
        if (onSri != null)
        {
            _iconOnStream = onSri.Stream;
            _iconOn = new Drawing.Icon(_iconOnStream);
        }
        if (offSri != null)
        {
            _iconOffStream = offSri.Stream;
            _iconOff = new Drawing.Icon(_iconOffStream);
        }

        var menu = new Forms.ContextMenuStrip
        {
            Renderer = new DarkMenuRenderer(),
            ShowImageMargin = false,
            ShowCheckMargin = true,
            BackColor = Drawing.Color.FromArgb(24, 24, 24),
            ForeColor = Drawing.Color.FromArgb(235, 235, 235),
            Font = new Drawing.Font("Segoe UI", 9f),
            Padding = new Forms.Padding(4, 4, 4, 4),
        };

        _miOpen = new Forms.ToolStripMenuItem("Открыть панель")
        {
            Font = new Drawing.Font("Segoe UI", 9f, Drawing.FontStyle.Bold),
        };
        _miOpen.Click += (_, _) => { _autoHiddenAt = 0; ShowPanel(true); };

        _miStatus = new Forms.ToolStripMenuItem("Статус: отключено") { Enabled = false };

        _miToggle = new Forms.ToolStripMenuItem("Подключиться");
        _miToggle.Click += async (_, _) => await ToggleConnectionAsync();

        _miCheck = new Forms.ToolStripMenuItem("Проверить соединение");
        _miCheck.Click += async (_, _) => await RunCheckAsync();

        _miAutoStart = new Forms.ToolStripMenuItem("Автозапуск") { CheckOnClick = false };
        _miAutoStart.Click += (_, _) => ApplyAutoStart(!_miAutoStart.Checked);

        _miAutoConnect = new Forms.ToolStripMenuItem("Подключаться при запуске") { CheckOnClick = false };
        _miAutoConnect.Click += (_, _) =>
        {
            var s = SettingsStore.Load();
            s.AutoConnect = !s.AutoConnect;
            SettingsStore.Save(s);
            _autoConnect = s.AutoConnect;
        };

        var miExit = new Forms.ToolStripMenuItem("Выход");
        miExit.Click += (_, _) => { _ = ExitAsync(); };

        menu.Items.AddRange(new Forms.ToolStripItem[]
        {
            _miOpen, _miStatus, new Forms.ToolStripSeparator(),
            _miToggle, _miCheck, new Forms.ToolStripSeparator(),
            _miAutoStart, _miAutoConnect, new Forms.ToolStripSeparator(),
            miExit,
        });

        menu.Opening += (_, _) =>
        {
            bool busy = _state is VpnState.Connecting or VpnState.Disconnecting;
            _miToggle.Text = _state == VpnState.Connected ? "Отключиться" : "Подключиться";
            _miToggle.Enabled = !busy;
            _miCheck.Enabled = !busy;
            _miAutoStart.Checked = _vpn.IsAutoStartEnabled();
            _miAutoConnect.Checked = SettingsStore.Load().AutoConnect;
        };

        _tray = new Forms.NotifyIcon
        {
            Icon = _iconOff ?? _iconOn,
            Text = "Lifeless VPN — отключено",
            Visible = true,
            ContextMenuStrip = menu,
        };
        _tray.MouseClick += (_, e) => TrayMouseClick(e);
    }

    private void TrayMouseClick(Forms.MouseEventArgs e)
    {
        if (e.Button != Forms.MouseButtons.Left) return;
        if (e.Clicks >= 2) return;

        // Клик по иконке трея при открытой панели сначала вызывает
        // Deactivated (панель прячется), а затем уже MouseClick — не
        // открываем её обратно тем же кликом.
        long now = Environment.TickCount64;
        if (_autoHiddenAt != 0 && now - _autoHiddenAt < 350)
        {
            _autoHiddenAt = 0;
            return;
        }
        if (IsVisible)
        {
            _autoHiddenAt = 0;
            HidePanel();
        }
        else
        {
            ShowPanel(useCursor: true);
        }
    }

    // ---------------------------------------------------------------- logs

    private void RefreshLogs()
    {
        var sb = new StringBuilder();

        void Section(string title, string path, int lines)
        {
            var tail = AppLog.ReadTail(path, lines);
            sb.Append("— ").Append(title).AppendLine(" —");
            sb.AppendLine(string.IsNullOrEmpty(tail) ? "(пусто)" : tail);
            sb.AppendLine();
        }

        Section("lifeless-tray.log", AppLog.TrayLogPath, 25);
        Section("lifeless.log", AppLog.LifelessLogPath, 30);
        Section("sing-box.log", AppLog.SingBoxLogPath, 20);

        var text = sb.ToString().TrimEnd();
        if (LogBox.Text != text)
        {
            LogBox.Text = text;
            LogBox.ScrollToEnd();
        }
    }

    // ---------------------------------------------------------------- formatting

    private static string FormatBytes(double bytes)
    {
        if (double.IsNaN(bytes) || bytes < 0) bytes = 0;
        if (bytes < 1024) return $"{bytes:0} Б";
        if (bytes < 1024 * 1024) return $"{bytes / 1024:0.#} КБ";
        if (bytes < 1024d * 1024 * 1024) return $"{bytes / (1024d * 1024):0.##} МБ";
        return $"{bytes / (1024d * 1024 * 1024):0.##} ГБ";
    }

    private static string FormatSpeed(double bytesPerSecond) => FormatBytes(bytesPerSecond) + "/с";

    // ---------------------------------------------------------------- exit

    private async Task ExitAsync()
    {
        if (_exiting) return;
        _exiting = true;
        AppLog.Info("Выход");
        try { if (_tray != null) _tray.Visible = false; } catch { }
        HidePanel();
        try { await _vpn.DisconnectAsync(); } catch { }
        _vpn.Dispose();
        DisposeTray();
        System.Windows.Application.Current.Shutdown();
    }

    public void Dispose()
    {
        if (_disposed) return;
        _disposed = true;
        _exiting = true;
        try { _logTimer?.Stop(); } catch { }
        try
        {
            _vpn.StateChanged -= OnStateChanged;
            _vpn.MetricsUpdated -= OnMetricsUpdated;
        }
        catch { }
        try { _vpn.Dispose(); } catch { }
        DisposeTray();
    }

    private void DisposeTray()
    {
        try
        {
            if (_tray != null)
            {
                _tray.Visible = false;
                _tray.Dispose();
                _tray = null;
            }
        }
        catch { }
        try { _iconOn?.Dispose(); } catch { }
        try { _iconOff?.Dispose(); } catch { }
        try { _iconOnStream?.Dispose(); } catch { }
        try { _iconOffStream?.Dispose(); } catch { }
    }

    // ---------------------------------------------------------------- dark menu

    private sealed class DarkColors : Forms.ProfessionalColorTable
    {
        public override Drawing.Color MenuItemSelected => Drawing.Color.FromArgb(42, 42, 42);
        public override Drawing.Color MenuBorder => Drawing.Color.FromArgb(58, 58, 58);
        public override Drawing.Color ToolStripDropDownBackground => Drawing.Color.FromArgb(24, 24, 24);
        public override Drawing.Color ImageMarginGradientBegin => Drawing.Color.FromArgb(24, 24, 24);
        public override Drawing.Color ImageMarginGradientMiddle => Drawing.Color.FromArgb(24, 24, 24);
        public override Drawing.Color ImageMarginGradientEnd => Drawing.Color.FromArgb(24, 24, 24);
    }

    private sealed class DarkMenuRenderer : Forms.ToolStripProfessionalRenderer
    {
        public DarkMenuRenderer() : base(new DarkColors())
        {
            RoundedEdges = false;
        }

        protected override void OnRenderToolStripBackground(Forms.ToolStripRenderEventArgs e)
        {
            e.Graphics.Clear(Drawing.Color.FromArgb(24, 24, 24));
        }

        protected override void OnRenderToolStripBorder(Forms.ToolStripRenderEventArgs e)
        {
            using var pen = new Drawing.Pen(Drawing.Color.FromArgb(58, 58, 58));
            var r = e.AffectedBounds;
            r.Width -= 1;
            r.Height -= 1;
            e.Graphics.DrawRectangle(pen, r);
        }

        protected override void OnRenderMenuItemBackground(Forms.ToolStripItemRenderEventArgs e)
        {
            if (!e.Item.Selected || !e.Item.Enabled) return;
            using var b = new Drawing.SolidBrush(Drawing.Color.FromArgb(42, 42, 42));
            e.Graphics.FillRectangle(b, new Drawing.Rectangle(2, 0, e.Item.Width - 4, e.Item.Height));
        }

        protected override void OnRenderItemText(Forms.ToolStripItemTextRenderEventArgs e)
        {
            e.TextColor = !e.Item.Enabled
                ? Drawing.Color.FromArgb(120, 120, 120)
                : e.Item.Selected ? Drawing.Color.White : Drawing.Color.FromArgb(228, 228, 228);
            base.OnRenderItemText(e);
        }

        protected override void OnRenderSeparator(Forms.ToolStripSeparatorRenderEventArgs e)
        {
            using var pen = new Drawing.Pen(Drawing.Color.FromArgb(48, 48, 48));
            int y = e.Item.Height / 2;
            e.Graphics.DrawLine(pen, 8, y, e.Item.Width - 8, y);
        }

        protected override void OnRenderItemCheck(Forms.ToolStripItemImageRenderEventArgs e)
        {
            var g = e.Graphics;
            g.SmoothingMode = Drawing.Drawing2D.SmoothingMode.AntiAlias;
            using var f = new Drawing.Font("Segoe UI", 9f, Drawing.FontStyle.Bold);
            using var b = new Drawing.SolidBrush(Drawing.Color.FromArgb(255, 74, 61));
            using var sf = new Drawing.StringFormat
            {
                Alignment = Drawing.StringAlignment.Center,
                LineAlignment = Drawing.StringAlignment.Center,
            };
            var rect = new Drawing.RectangleF(
                e.ImageRectangle.X - 2, e.ImageRectangle.Y,
                e.ImageRectangle.Width + 4, e.ImageRectangle.Height);
            g.DrawString("✓", f, b, rect, sf);
        }
    }
}
