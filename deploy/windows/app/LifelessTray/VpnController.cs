using System.Diagnostics;
using System.IO;
using System.Net;
using System.Net.Http;
using System.Net.NetworkInformation;
using System.Net.Sockets;
using System.Text;
using System.Text.Json;
using System.Threading;

namespace LifelessTray;

public enum VpnState
{
    Disconnected,
    Connecting,
    Connected,
    Disconnecting,
    Error,
}

public sealed record ApiStatus(
    long Up,
    long Down,
    int Channels,
    int RttMs,
    int Streams,
    int Errors,
    string Node,
    int UdpAssoc,
    int UdpDatagrams);

/// <summary>
/// Управляет связкой lifeless.exe (QUIC/TCP-клиент, SOCKS5 127.0.0.1:1080,
/// API 127.0.0.1:9999) и sing-box.exe (TUN-адаптер на весь компьютер).
/// </summary>
public sealed class VpnController : IDisposable
{
    private const string ApiUrl = "http://127.0.0.1:9999/";
    private const int SocksPort = 1080;
    private const string AutoStartTaskName = "Lifeless VPN";

    private readonly string _baseDir = AppContext.BaseDirectory;
    private readonly HttpClient _http;
    private readonly SemaphoreSlim _gate = new(1, 1);
    private readonly object _sync = new();

    private Process? _lifeless;
    private Process? _singbox;
    private LogSink? _lifelessSink;
    private LogSink? _singboxSink;
    private CancellationTokenSource? _connectCts;
    private CancellationTokenSource? _pollCts;

    private long _prevUp;
    private long _prevDown;
    private DateTime _prevAt;
    private int _apiFails;
    private bool _disposed;
    private bool _warpPaused;

    public VpnState State { get; private set; } = VpnState.Disconnected;
    public string Message { get; private set; } = "";
    public string Transport { get; private set; } = "quic";
    public ApiStatus? LastStatus { get; private set; }
    public bool IsBusy => State is VpnState.Connecting or VpnState.Disconnecting;

    /// <summary>(состояние, сообщение)</summary>
    public event Action<VpnState, string>? StateChanged;

    /// <summary>(статус API, скорость отдачи Б/с, скорость приёма Б/с)</summary>
    public event Action<ApiStatus, double, double>? MetricsUpdated;

    public VpnController()
    {
        var handler = new HttpClientHandler { UseProxy = false, AllowAutoRedirect = false };
        _http = new HttpClient(handler) { Timeout = TimeSpan.FromMilliseconds(900) };
        Transport = SettingsStore.Load().Transport;
    }

    public string ConfigDir => Path.Combine(_baseDir, "config");
    public string LifelessExe => Path.Combine(_baseDir, "lifeless.exe");
    public string SingBoxExe => Path.Combine(_baseDir, "sing-box.exe");
    public string SingBoxConfig => Path.Combine(ConfigDir, "sing-box.json");
    public string ProfilePath => Path.Combine(ConfigDir, Transport == "tcp" ? "client.conf" : "client-quic.conf");

    public void SetTransport(string transport)
    {
        Transport = transport == "tcp" ? "tcp" : "quic";
    }

    // ---------------------------------------------------------------- connect

    public async Task ConnectAsync()
    {
        await _gate.WaitAsync().ConfigureAwait(false);
        try
        {
            if (_disposed || State is VpnState.Connected or VpnState.Connecting) return;
            _connectCts?.Cancel();
            _connectCts?.Dispose();
            _connectCts = new CancellationTokenSource();
            var ct = _connectCts.Token;

            AppLog.Info($"Подключение: транспорт {Transport.ToUpperInvariant()}, профиль {ProfilePath}");
            SetState(VpnState.Connecting, "Запуск lifeless.exe…");
            try
            {
                await ConnectCoreAsync(ct).ConfigureAwait(false);
            }
            catch (OperationCanceledException)
            {
                AppLog.Info("Подключение отменено");
                await StopProcessesAsync().ConfigureAwait(false);
                SetState(VpnState.Disconnected, "");
            }
            catch (Exception ex)
            {
                AppLog.Error($"Ошибка подключения: {ex.Message}");
                await StopProcessesAsync().ConfigureAwait(false);
                SetState(VpnState.Error, ex.Message);
            }
        }
        finally
        {
            _gate.Release();
        }
    }

    public async Task DisconnectAsync()
    {
        try { _connectCts?.Cancel(); } catch { }

        bool hasProcesses;
        lock (_sync)
        {
            hasProcesses = _lifeless != null || _singbox != null || _pollCts != null;
        }
        if ((State != VpnState.Disconnected || hasProcesses) && State != VpnState.Disconnecting)
        {
            SetState(VpnState.Disconnecting, "");
        }

        await _gate.WaitAsync().ConfigureAwait(false);
        try
        {
            bool had = HasProcessesLocked();
            await StopProcessesAsync().ConfigureAwait(false);
            if (State != VpnState.Disconnected || had)
            {
                SetState(VpnState.Disconnected, "");
            }
        }
        finally
        {
            _gate.Release();
        }
    }

    private bool HasProcessesLocked()
    {
        lock (_sync)
        {
            return _lifeless != null || _singbox != null || _pollCts != null;
        }
    }

    private async Task ConnectCoreAsync(CancellationToken ct)
    {
        if (!File.Exists(LifelessExe)) throw new Exception($"Не найден {LifelessExe}");
        if (!File.Exists(SingBoxExe)) throw new Exception($"Не найден {SingBoxExe}");
        if (!File.Exists(SingBoxConfig)) throw new Exception($"Не найден {SingBoxConfig}");
        var profile = ProfilePath;
        if (!File.Exists(profile)) throw new Exception($"Не найден профиль {profile}");

        await Task.Run(KillOrphans).ConfigureAwait(false);
        ct.ThrowIfCancellationRequested();

        // 0. Проверяем конфликтующие VPN/TUN (Cloudflare WARP и т.п.):
        //    WARP на время VPN временно отключаем, иначе TUN и WARP ломают
        //    маршруты/DNS друг другу и сеть перестаёт работать целиком.
        SetState(VpnState.Connecting, "Проверка конфликтов VPN/TUN…");
        await PrepareNetworkForTunAsync(ct).ConfigureAwait(false);

        // 1. lifeless.exe connect — SOCKS5 + локальный API для метрик.
        var psi = new ProcessStartInfo
        {
            FileName = LifelessExe,
            WorkingDirectory = _baseDir,
            UseShellExecute = false,
            CreateNoWindow = true,
            RedirectStandardOutput = true,
            RedirectStandardError = true,
        };
        psi.ArgumentList.Add("connect");
        psi.ArgumentList.Add("-c");
        psi.ArgumentList.Add(profile);
        psi.ArgumentList.Add("--socks");
        psi.ArgumentList.Add($"127.0.0.1:{SocksPort}");
        psi.ArgumentList.Add("--api");
        psi.ArgumentList.Add("127.0.0.1:9999");
        psi.Environment["RUST_LOG"] = "info";

        var llSink = new LogSink(AppLog.LifelessLogPath, "lifeless connect");
        Process ll;
        try
        {
            ll = StartProcess(psi, llSink);
        }
        catch
        {
            llSink.Dispose();
            throw;
        }
        lock (_sync)
        {
            _lifeless = ll;
            _lifelessSink = llSink;
        }

        SetState(VpnState.Connecting, "Ожидание локального SOCKS/API…");
        await WaitForLocalReadyAsync(ll, ct).ConfigureAwait(false);

        // 2. sing-box.exe run — TUN на весь компьютер.
        ct.ThrowIfCancellationRequested();
        SetState(VpnState.Connecting, "Запуск sing-box (TUN)…");
        var sbi = new ProcessStartInfo
        {
            FileName = SingBoxExe,
            WorkingDirectory = _baseDir,
            UseShellExecute = false,
            CreateNoWindow = true,
            RedirectStandardOutput = true,
            RedirectStandardError = true,
        };
        sbi.ArgumentList.Add("run");
        sbi.ArgumentList.Add("-c");
        sbi.ArgumentList.Add(SingBoxConfig);

        var sbSink = new LogSink(AppLog.SingBoxLogPath, "sing-box run");
        Process sb;
        try
        {
            sb = StartProcess(sbi, sbSink);
        }
        catch
        {
            sbSink.Dispose();
            throw;
        }
        lock (_sync)
        {
            _singbox = sb;
            _singboxSink = sbSink;
        }

        // Даём sing-box поднять TUN; если он упал (нет прав, занят порт и т.п.) —
        // не оставляем систему без сети молча, а показываем ошибку.
        await Task.Delay(1200, ct).ConfigureAwait(false);
        if (sb.HasExited)
        {
            throw new Exception("sing-box.exe завершился: " + LastLine(AppLog.SingBoxLogPath, 180));
        }
        if (ll.HasExited)
        {
            throw new Exception("lifeless.exe завершился: " + LastLine(AppLog.LifelessLogPath, 180));
        }

        LogNetworkState("Сеть после запуска TUN");
        StartPolling();
        SetState(VpnState.Connected, "TUN lifeless · весь трафик идёт через VPN");
        AppLog.Info("Подключено");
    }

    // ------------------------------------------------- сеть: WARP/другие VPN

    private static readonly string[] OtherVpnKeywords =
    {
        "wireguard", "tailscale", "openvpn", "tap-windows", "wintun", "protonvpn",
        "nordlynx", "mullvad", "zerotier", "hamachi", "anyconnect", "globalprotect",
        "fortissl", "check point", "checkpoint", "amnezia", "outline", "tun2socks",
        "hiddify", "nekobox", "nekoray", "clash", "flclash", "v2ray", "throne",
        "karing", "sing-box", "singbox"
    };

    private static bool IsWarpAdapter(NetworkInterface ni)
    {
        var text = (ni.Name + " " + ni.Description).ToLowerInvariant();
        return text.Contains("cloudflarewarp") || text.Contains("cloudflare warp") ||
               (text.Contains("cloudflare") && text.Contains("warp"));
    }

    private static bool HasIPv4Unicast(NetworkInterface ni)
    {
        try
        {
            return ni.GetIPProperties().UnicastAddresses.Any(a =>
                a.Address.AddressFamily == AddressFamily.InterNetwork &&
                !IPAddress.IsLoopback(a.Address));
        }
        catch
        {
            return false;
        }
    }

    private static List<NetworkInterface> GetActiveWarpAdapters()
    {
        var list = new List<NetworkInterface>();
        try
        {
            foreach (var ni in NetworkInterface.GetAllNetworkInterfaces())
            {
                if (ni.OperationalStatus != OperationalStatus.Up) continue;
                if (!IsWarpAdapter(ni)) continue;
                if (!HasIPv4Unicast(ni)) continue;
                list.Add(ni);
            }
        }
        catch
        {
            // перечисление адаптеров — не критичная часть
        }
        return list;
    }

    private static List<NetworkInterface> GetForeignVpnAdapters()
    {
        var result = new List<NetworkInterface>();
        try
        {
            foreach (var ni in NetworkInterface.GetAllNetworkInterfaces())
            {
                if (ni.OperationalStatus != OperationalStatus.Up) continue;
                if (ni.NetworkInterfaceType == NetworkInterfaceType.Loopback) continue;
                var text = (ni.Name + " " + ni.Description).ToLowerInvariant();
                if (text.Contains("lifeless")) continue;
                if (IsWarpAdapter(ni)) continue;
                if (text.Contains("teredo") || text.Contains("isatap") ||
                    text.Contains("ip-https") || text.Contains("6to4") ||
                    text.Contains("pseudo")) continue;
                var keyword = OtherVpnKeywords.Any(k => text.Contains(k));
                var tunnel = ni.NetworkInterfaceType == NetworkInterfaceType.Tunnel &&
                             HasIPv4Unicast(ni);
                if (keyword || tunnel) result.Add(ni);
            }
        }
        catch
        {
            // перечисление адаптеров — не критичная часть
        }
        return result;
    }

    private static string? FindWarpCli()
    {
        var candidates = new List<string>();
        foreach (var root in new[]
                 {
                     Environment.GetEnvironmentVariable("ProgramFiles"),
                     Environment.GetEnvironmentVariable("ProgramFiles(x86)"),
                     Environment.GetEnvironmentVariable("ProgramW6432"),
                 })
        {
            if (string.IsNullOrWhiteSpace(root)) continue;
            candidates.Add(Path.Combine(root, "Cloudflare", "Cloudflare WARP", "warp-cli.exe"));
        }
        var path = Environment.GetEnvironmentVariable("PATH") ?? "";
        foreach (var dir in path.Split(Path.PathSeparator, StringSplitOptions.RemoveEmptyEntries))
        {
            var d = dir.Trim().Trim('"');
            if (d.Length == 0) continue;
            try { candidates.Add(Path.Combine(d, "warp-cli.exe")); } catch { }
        }
        foreach (var c in candidates)
        {
            try { if (File.Exists(c)) return c; } catch { }
        }
        return null;
    }

    private static (int Code, string Output) RunWarpCli(
        string exe, int timeoutMs, params string[] args)
    {
        try
        {
            using var p = Process.Start(HiddenPsi(exe, args));
            if (p == null) return (-1, "не удалось запустить warp-cli.exe");
            var so = p.StandardOutput.ReadToEndAsync();
            var se = p.StandardError.ReadToEndAsync();
            if (!p.WaitForExit(timeoutMs))
            {
                try { p.Kill(true); } catch { }
                return (-2, "warp-cli.exe не ответил");
            }
            return (p.ExitCode,
                (so.GetAwaiter().GetResult() + " " + se.GetAwaiter().GetResult()).Trim());
        }
        catch (Exception ex)
        {
            return (-1, ex.Message);
        }
    }

    private static bool IsWarpConnectedNow(string? warpCli, List<NetworkInterface> adapters)
    {
        if (warpCli != null)
        {
            var (code, output) = RunWarpCli(warpCli, 5000, "--accept-tos", "status");
            if (code == 0)
            {
                var lower = output.ToLowerInvariant();
                if (lower.Contains("disconnected")) return false;
                if (lower.Contains("connected")) return true;
            }
        }
        return adapters.Count > 0;
    }

    private static void LogNetworkState(string tag)
    {
        try
        {
            var parts = new List<string>();
            foreach (var ni in NetworkInterface.GetAllNetworkInterfaces())
            {
                if (ni.NetworkInterfaceType == NetworkInterfaceType.Loopback) continue;
                var ipProps = ni.GetIPProperties();
                var v4 = string.Join(",", ipProps.UnicastAddresses
                    .Where(a => a.Address.AddressFamily == AddressFamily.InterNetwork)
                    .Select(a => a.Address.ToString()));
                var gw = string.Join(",", ipProps.GatewayAddresses
                    .Where(g => g.Address.AddressFamily == AddressFamily.InterNetwork)
                    .Select(g => g.Address.ToString()));
                var dns = string.Join(",", ipProps.DnsAddresses
                    .Where(a => a.AddressFamily == AddressFamily.InterNetwork)
                    .Select(a => a.ToString()));
                parts.Add($"{ni.Name}[{ni.OperationalStatus}] ipv4={v4} gw={gw} " +
                          $"dns={dns} desc=\"{ni.Description}\"");
            }
            AppLog.Info($"{tag}: " +
                (parts.Count == 0 ? "нет адаптеров" : string.Join(" | ", parts)));
        }
        catch (Exception ex)
        {
            AppLog.Info($"{tag}: не удалось прочитать адаптеры: {ex.Message}");
        }
    }

    private async Task PrepareNetworkForTunAsync(CancellationToken ct)
    {
        LogNetworkState("Сеть до запуска TUN");
        await Task.Run(() =>
        {
            ct.ThrowIfCancellationRequested();

            var others = GetForeignVpnAdapters();
            if (others.Count > 0)
            {
                var names = string.Join(", ",
                    others.Select(a => $"{a.Name} ({a.Description})"));
                AppLog.Error("Обнаружен другой VPN/TUN: " + names);
                throw new Exception("Обнаружен другой VPN/TUN: " + names +
                    ". Отключите его перед подключением Lifeless.");
            }

            var warpCli = FindWarpCli();
            var warpAdapters = GetActiveWarpAdapters();
            if (!IsWarpConnectedNow(warpCli, warpAdapters)) return;

            var label = warpAdapters.Count > 0
                ? string.Join(", ", warpAdapters.Select(a => a.Name))
                : "Cloudflare WARP";
            AppLog.Info($"Обнаружен активный Cloudflare WARP ({label}) — " +
                        "приостанавливаю WARP на время VPN");
            if (warpCli == null)
            {
                throw new Exception("Обнаружен активный Cloudflare WARP, но warp-cli.exe " +
                    "не найден. Отключите WARP вручную и повторите подключение.");
            }

            var (code, output) = RunWarpCli(warpCli, 8000, "--accept-tos", "disconnect");
            AppLog.Info($"warp-cli disconnect: exit={code} {Shorten(output, 220)}");
            if (code != 0 && IsWarpConnectedNow(warpCli, GetActiveWarpAdapters()))
            {
                throw new Exception("Не удалось отключить Cloudflare WARP: " +
                    Shorten(output, 180));
            }
            SetWarpPaused(true);

            var sw = Stopwatch.StartNew();
            while (sw.Elapsed < TimeSpan.FromSeconds(8))
            {
                ct.ThrowIfCancellationRequested();
                if (!IsWarpConnectedNow(warpCli, GetActiveWarpAdapters())) return;
                Thread.Sleep(250);
            }
            throw new Exception("Cloudflare WARP не отключился за 8 с " +
                "(Always On/политика?). Отключите WARP вручную и повторите подключение.");
        }, ct).ConfigureAwait(false);
    }

    private void SetWarpPaused(bool paused)
    {
        lock (_sync)
        {
            _warpPaused = paused;
        }
    }

    private bool TakeWarpPaused()
    {
        lock (_sync)
        {
            var v = _warpPaused;
            _warpPaused = false;
            return v;
        }
    }

    private static void RestoreWarp()
    {
        var cli = FindWarpCli();
        if (cli == null)
        {
            AppLog.Error("Не найден warp-cli.exe — включите Cloudflare WARP вручную");
            return;
        }
        var (code, output) = RunWarpCli(cli, 8000, "--accept-tos", "connect");
        AppLog.Info($"warp-cli connect: exit={code} {Shorten(output, 220)}");
        if (code != 0)
        {
            AppLog.Error("Не удалось вернуть Cloudflare WARP — включите его вручную");
        }
    }

    private static string Shorten(string text, int max)
    {
        text = (text ?? "").Replace('\r', ' ').Replace('\n', ' ').Trim();
        return text.Length <= max ? text : text[..max] + "…";
    }

    private async Task WaitForLocalReadyAsync(Process ll, CancellationToken ct)
    {
        var sw = Stopwatch.StartNew();
        while (sw.Elapsed < TimeSpan.FromSeconds(25))
        {
            ct.ThrowIfCancellationRequested();
            if (ll.HasExited)
            {
                throw new Exception("lifeless.exe завершился: " + LastLine(AppLog.LifelessLogPath, 180));
            }
            var st = await FetchStatusAsync(ct).ConfigureAwait(false);
            if (st != null && await IsSocksReadyAsync(ct).ConfigureAwait(false))
            {
                return;
            }
            await Task.Delay(200, ct).ConfigureAwait(false);
        }
        throw new Exception("lifeless.exe не поднял SOCKS/API за 25 с");
    }

    private static async Task<bool> IsSocksReadyAsync(CancellationToken ct)
    {
        try
        {
            using var client = new TcpClient();
            using var cts = CancellationTokenSource.CreateLinkedTokenSource(ct);
            cts.CancelAfter(350);
            await client.ConnectAsync(IPAddress.Loopback, SocksPort, cts.Token).ConfigureAwait(false);
            return client.Connected;
        }
        catch (OperationCanceledException) when (ct.IsCancellationRequested)
        {
            throw;
        }
        catch
        {
            return false;
        }
    }

    // ---------------------------------------------------------------- polling

    private void StartPolling()
    {
        var cts = new CancellationTokenSource();
        lock (_sync)
        {
            _pollCts = cts;
        }
        var token = cts.Token;
        _prevAt = default;
        _prevUp = 0;
        _prevDown = 0;
        _apiFails = 0;

        _ = Task.Run(async () =>
        {
            while (!token.IsCancellationRequested)
            {
                try
                {
                    await Task.Delay(1000, token).ConfigureAwait(false);
                }
                catch (OperationCanceledException)
                {
                    break;
                }
                if (token.IsCancellationRequested) break;

                var sb = _singbox;
                var ll = _lifeless;
                if (sb == null || ll == null || sb.HasExited || ll.HasExited)
                {
                    OnPollingFault("VPN неожиданно остановился: " + TailOfProcessLogs());
                    break;
                }

                ApiStatus? st;
                try
                {
                    st = await FetchStatusAsync(token).ConfigureAwait(false);
                }
                catch (OperationCanceledException)
                {
                    break;
                }
                if (st == null)
                {
                    if (++_apiFails >= 6)
                    {
                        OnPollingFault("API клиента не отвечает");
                        break;
                    }
                    continue;
                }
                _apiFails = 0;

                var now = DateTime.UtcNow;
                double up = 0, down = 0;
                if (_prevAt != default)
                {
                    var dt = (now - _prevAt).TotalSeconds;
                    if (dt > 0.05)
                    {
                        up = Math.Max(0, st.Up - _prevUp) / dt;
                        down = Math.Max(0, st.Down - _prevDown) / dt;
                    }
                }
                _prevUp = st.Up;
                _prevDown = st.Down;
                _prevAt = now;
                LastStatus = st;

                try { MetricsUpdated?.Invoke(st, up, down); } catch { }
            }
        });
    }

    private async void OnPollingFault(string message)
    {
        try
        {
            await _gate.WaitAsync().ConfigureAwait(false);
            try
            {
                if (State != VpnState.Connected) return;
                AppLog.Error(message);
                await StopProcessesAsync().ConfigureAwait(false);
                SetState(VpnState.Error, message);
            }
            finally
            {
                _gate.Release();
            }
        }
        catch
        {
            // приложение уже закрывается
        }
    }

    private async Task<ApiStatus?> FetchStatusAsync(CancellationToken ct)
    {
        try
        {
            using var resp = await _http.GetAsync(ApiUrl, ct).ConfigureAwait(false);
            if (!resp.IsSuccessStatusCode) return null;
            var text = await resp.Content.ReadAsStringAsync(ct).ConfigureAwait(false);
            using var doc = JsonDocument.Parse(text);
            var r = doc.RootElement;

            long Long(string name) =>
                r.TryGetProperty(name, out var v) && v.TryGetInt64(out var x) ? x : 0;
            int Int(string name) =>
                r.TryGetProperty(name, out var v) && v.TryGetInt32(out var x) ? x : 0;
            string Str(string name) =>
                r.TryGetProperty(name, out var v) && v.ValueKind == JsonValueKind.String
                    ? v.GetString() ?? ""
                    : "";

            return new ApiStatus(
                Long("up"), Long("down"), Int("channels"), Int("rtt_ms"), Int("streams"),
                Int("errors"), Str("node"), Int("udp_assoc"), Int("udp_datagrams"));
        }
        catch (OperationCanceledException) when (ct.IsCancellationRequested)
        {
            throw;
        }
        catch
        {
            return null;
        }
    }

    // ---------------------------------------------------------------- stop

    private async Task StopProcessesAsync()
    {
        try { _pollCts?.Cancel(); } catch { }

        Process? sb, ll;
        LogSink? sbSink, llSink;
        CancellationTokenSource? poll, conn;
        lock (_sync)
        {
            sb = _singbox; _singbox = null;
            ll = _lifeless; _lifeless = null;
            sbSink = _singboxSink; _singboxSink = null;
            llSink = _lifelessSink; _lifelessSink = null;
            poll = _pollCts; _pollCts = null;
            conn = _connectCts; _connectCts = null;
        }

        // Сначала снимаем TUN (sing-box), потом закрываем SOCKS-клиент.
        await Task.Run(() =>
        {
            StopProcess(sb);
            StopProcess(ll);
        }).ConfigureAwait(false);

        try { sbSink?.Dispose(); } catch { }
        try { llSink?.Dispose(); } catch { }
        try { poll?.Dispose(); } catch { }
        try { conn?.Dispose(); } catch { }

        // Если мы приостанавливали Cloudflare WARP — возвращаем его после снятия TUN.
        if (TakeWarpPaused())
        {
            await Task.Run(RestoreWarp).ConfigureAwait(false);
        }
        LastStatus = null;
    }

    private static void StopProcess(Process? p)
    {
        if (p == null) return;
        try
        {
            if (!p.HasExited)
            {
                p.Kill(entireProcessTree: true);
                p.WaitForExit(4000);
            }
        }
        catch
        {
            // процесс уже завершился
        }
        try { p.Dispose(); } catch { }
    }

    private void KillOrphans()
    {
        foreach (var (name, exe) in new[] { ("sing-box", SingBoxExe), ("lifeless", LifelessExe) })
        {
            Process[] procs;
            try { procs = Process.GetProcessesByName(name); } catch { continue; }
            var expected = Path.GetFullPath(exe);
            foreach (var p in procs)
            {
                try
                {
                    string? path = null;
                    try { path = p.MainModule?.FileName; } catch { }
                    if (path != null &&
                        string.Equals(Path.GetFullPath(path), expected, StringComparison.OrdinalIgnoreCase))
                    {
                        AppLog.Info($"Останавливаю оставшийся процесс {name}.exe (pid {p.Id})");
                        p.Kill(true);
                        p.WaitForExit(1500);
                    }
                }
                catch
                {
                    // чужой или уже завершившийся процесс
                }
                finally
                {
                    try { p.Dispose(); } catch { }
                }
            }
        }
    }

    // ---------------------------------------------------------------- check

    /// <summary>Запускает `lifeless check -c профиль` отдельным процессом.</summary>
    public async Task<(bool Ok, string Text, double Ms)> CheckAsync()
    {
        var profile = ProfilePath;
        if (!File.Exists(LifelessExe)) return (false, $"Не найден {LifelessExe}", 0);
        if (!File.Exists(profile)) return (false, $"Не найден профиль {profile}", 0);

        var psi = new ProcessStartInfo
        {
            FileName = LifelessExe,
            WorkingDirectory = _baseDir,
            UseShellExecute = false,
            CreateNoWindow = true,
            RedirectStandardOutput = true,
            RedirectStandardError = true,
        };
        psi.ArgumentList.Add("check");
        psi.ArgumentList.Add("-c");
        psi.ArgumentList.Add(profile);
        psi.Environment["RUST_LOG"] = "warn";

        var sw = Stopwatch.StartNew();
        try
        {
            using var p = Process.Start(psi);
            if (p == null) return (false, "Не удалось запустить lifeless.exe", 0);
            var outTask = p.StandardOutput.ReadToEndAsync();
            var errTask = p.StandardError.ReadToEndAsync();
            using var cts = new CancellationTokenSource(TimeSpan.FromSeconds(30));
            try
            {
                await p.WaitForExitAsync(cts.Token).ConfigureAwait(false);
            }
            catch (OperationCanceledException)
            {
                try { p.Kill(true); } catch { }
                return (false, "Проверка не завершилась за 30 с", sw.Elapsed.TotalMilliseconds);
            }
            var outText = await outTask.ConfigureAwait(false);
            var errText = await errTask.ConfigureAwait(false);
            sw.Stop();
            var all = (outText + "\n" + errText).Trim();
            AppLog.Info($"check exit={p.ExitCode} за {sw.ElapsedMilliseconds} мс: {all.Replace('\n', ' ')}");

            if (p.ExitCode == 0)
            {
                return (true, $"Проверка пройдена ({Transport.ToUpperInvariant()}) · {sw.Elapsed.TotalMilliseconds:0} мс",
                    sw.Elapsed.TotalMilliseconds);
            }
            var last = all.Split('\n', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries)
                .LastOrDefault() ?? $"код {p.ExitCode}";
            if (last.Length > 200) last = last[^200..];
            return (false, "Проверка не пройдена: " + last, sw.Elapsed.TotalMilliseconds);
        }
        catch (Exception ex)
        {
            return (false, "Проверка не запустилась: " + ex.Message, sw.Elapsed.TotalMilliseconds);
        }
    }

    // ---------------------------------------------------------------- autostart

    public bool IsAutoStartEnabled()
    {
        try
        {
            using var p = Process.Start(HiddenPsi("schtasks.exe", "/Query", "/TN", AutoStartTaskName));
            if (p == null) return false;
            var so = p.StandardOutput.ReadToEndAsync();
            var se = p.StandardError.ReadToEndAsync();
            if (!p.WaitForExit(6000))
            {
                try { p.Kill(true); } catch { }
                return false;
            }
            return p.ExitCode == 0;
        }
        catch
        {
            return false;
        }
    }

    public (bool Ok, string Message) SetAutoStart(bool enabled)
    {
        try
        {
            var exe = Environment.ProcessPath;
            if (string.IsNullOrEmpty(exe)) exe = Path.Combine(_baseDir, "Lifeless.exe");
            ProcessStartInfo psi = enabled
                ? HiddenPsi("schtasks.exe", "/Create", "/TN", AutoStartTaskName,
                    "/TR", $"\"{exe}\" --minimized", "/SC", "ONLOGON", "/RL", "HIGHEST", "/F")
                : HiddenPsi("schtasks.exe", "/Delete", "/TN", AutoStartTaskName, "/F");
            using var p = Process.Start(psi);
            if (p == null) return (false, "не удалось запустить schtasks.exe");
            var so = p.StandardOutput.ReadToEndAsync();
            var se = p.StandardError.ReadToEndAsync();
            if (!p.WaitForExit(8000))
            {
                try { p.Kill(true); } catch { }
                return (false, "schtasks.exe не ответил");
            }
            if (p.ExitCode == 0)
            {
                AppLog.Info(enabled ? "Автозапуск включён" : "Автозапуск выключен");
                return (true, "");
            }
            var err = (se.GetAwaiter().GetResult() + " " + so.GetAwaiter().GetResult()).Trim();
            AppLog.Error($"Автозапуск: schtasks exit={p.ExitCode}: {err}");
            return (false, string.IsNullOrEmpty(err) ? $"schtasks код {p.ExitCode}" : err);
        }
        catch (Exception ex)
        {
            AppLog.Error($"Автозапуск: {ex.Message}");
            return (false, ex.Message);
        }
    }

    private static ProcessStartInfo HiddenPsi(string file, params string[] args)
    {
        var psi = new ProcessStartInfo
        {
            FileName = file,
            UseShellExecute = false,
            CreateNoWindow = true,
            RedirectStandardOutput = true,
            RedirectStandardError = true,
        };
        foreach (var a in args) psi.ArgumentList.Add(a);
        return psi;
    }

    // ---------------------------------------------------------------- helpers

    private static Process StartProcess(ProcessStartInfo psi, LogSink sink)
    {
        psi.UseShellExecute = false;
        psi.CreateNoWindow = true;
        psi.RedirectStandardOutput = true;
        psi.RedirectStandardError = true;
        var p = new Process { StartInfo = psi };
        p.OutputDataReceived += (_, e) => { if (e.Data != null) sink.WriteLine(e.Data); };
        p.ErrorDataReceived += (_, e) => { if (e.Data != null) sink.WriteLine(e.Data); };
        if (!p.Start())
        {
            p.Dispose();
            throw new Exception($"не удалось запустить {Path.GetFileName(psi.FileName)}");
        }
        p.BeginOutputReadLine();
        p.BeginErrorReadLine();
        return p;
    }

    private void SetState(VpnState state, string message)
    {
        State = state;
        Message = message ?? "";
        if (state != VpnState.Connected) LastStatus = null;
        try { StateChanged?.Invoke(state, Message); } catch { }
    }

    private static string LastLine(string path, int maxLen)
    {
        var tail = AppLog.ReadTail(path, 1).Trim();
        if (tail.Length == 0) return "процесс завершился";
        if (tail.Length > maxLen) tail = tail[^maxLen..];
        return tail;
    }

    private static string TailOfProcessLogs()
    {
        var sb = LastLine(AppLog.SingBoxLogPath, 160);
        if (sb == "процесс завершился") sb = LastLine(AppLog.LifelessLogPath, 160);
        return sb;
    }

    public void Dispose()
    {
        if (_disposed) return;
        _disposed = true;
        try { _connectCts?.Cancel(); } catch { }
        try { _pollCts?.Cancel(); } catch { }

        Process? sb, ll;
        LogSink? sbSink, llSink;
        lock (_sync)
        {
            sb = _singbox; _singbox = null;
            ll = _lifeless; _lifeless = null;
            sbSink = _singboxSink; _singboxSink = null;
            llSink = _lifelessSink; _lifelessSink = null;
        }
        StopProcess(sb);
        StopProcess(ll);
        if (TakeWarpPaused()) RestoreWarp();
        try { sbSink?.Dispose(); } catch { }
        try { llSink?.Dispose(); } catch { }
        try { _http.Dispose(); } catch { }
    }

    /// <summary>Построчный писатель журнала процесса.</summary>
    private sealed class LogSink : IDisposable
    {
        private static readonly Encoding Utf8NoBom = new UTF8Encoding(false);
        private readonly object _lock = new();
        private StreamWriter? _writer;

        public LogSink(string path, string header)
        {
            try
            {
                Directory.CreateDirectory(Path.GetDirectoryName(path)!);
                if (File.Exists(path) && new FileInfo(path).Length > 2 * 1024 * 1024)
                {
                    File.Delete(path);
                }
                var fs = new FileStream(path, FileMode.Append, FileAccess.Write,
                    FileShare.ReadWrite | FileShare.Delete);
                _writer = new StreamWriter(fs, Utf8NoBom) { AutoFlush = true };
                _writer.WriteLine($"--- {DateTime.Now:yyyy-MM-dd HH:mm:ss} {header} ---");
            }
            catch
            {
                _writer = null;
            }
        }

        public void WriteLine(string line)
        {
            lock (_lock)
            {
                try { _writer?.WriteLine(line); } catch { }
            }
        }

        public void Dispose()
        {
            lock (_lock)
            {
                try { _writer?.Dispose(); } catch { }
                _writer = null;
            }
        }
    }
}
