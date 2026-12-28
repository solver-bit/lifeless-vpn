using System.Threading;
using System.Windows;
using Application = System.Windows.Application;

namespace LifelessTray;

/// <summary>
/// Точка входа. Держит единственный экземпляр приложения (Mutex) и
/// слушает именованное событие: повторный запуск из меню Пуск не плодит
/// второй трей, а просто показывает панель уже работающего экземпляра.
/// </summary>
public partial class App : Application
{
    private const string MutexName = @"Local\LifelessTray.SingleInstance";
    private const string ShowEventName = @"Local\LifelessTray.ShowPanel";

    private Mutex? _mutex;
    private EventWaitHandle? _showEvent;
    private CancellationTokenSource? _waitCts;
    private MainWindow? _window;

    protected override void OnStartup(StartupEventArgs e)
    {
        base.OnStartup(e);

        _mutex = new Mutex(true, MutexName, out bool created);
        _showEvent = new EventWaitHandle(false, EventResetMode.AutoReset, ShowEventName);

        if (!created)
        {
            // Уже запущено: просим первый экземпляр показать панель и выходим.
            try { _showEvent.Set(); } catch { }
            Shutdown();
            return;
        }

        bool minimized = e.Args.Any(a =>
            string.Equals(a, "--minimized", StringComparison.OrdinalIgnoreCase) ||
            string.Equals(a, "/minimized", StringComparison.OrdinalIgnoreCase));

        AppLog.Init();
        AppLog.Info($"Запуск Lifeless VPN ({(minimized ? "в трей" : "с панелью")})");

        _window = new MainWindow(startMinimized: minimized);
        MainWindow = _window;
        _window.Initialize();

        // Ждём сигнал «показать панель» от повторного запуска.
        _waitCts = new CancellationTokenSource();
        var token = _waitCts.Token;
        var ev = _showEvent;
        Task.Run(() =>
        {
            while (!token.IsCancellationRequested)
            {
                try
                {
                    if (ev.WaitOne(400))
                    {
                        Dispatcher.BeginInvoke(() => _window?.ShowPanel(useCursor: true));
                    }
                }
                catch
                {
                    break;
                }
            }
        });

        if (!minimized)
        {
            _window.ShowPanel(useCursor: false);
        }
    }

    protected override void OnExit(ExitEventArgs e)
    {
        try { _waitCts?.Cancel(); } catch { }
        try { _window?.Dispose(); } catch { }
        try { _showEvent?.Dispose(); } catch { }
        try
        {
            _mutex?.ReleaseMutex();
            _mutex?.Dispose();
        }
        catch { }
        base.OnExit(e);
    }
}
