# AGENTS.md — Windows-порт Lifeless VPN (handoff)

Этот файл — краткий, но полный контекст для AI-агента (OpenCode),
который продолжает работу над Windows-приложением Lifeless. Прочитай его
целиком до изменений. Основной проект и его инварианты описаны в
`../../AGENTS.md` (если репозиторий доступен целиком).

## Задача

Сделать полноценное VPN-приложение под Windows 10/11 x64 для
существующего протокола Lifeless:

- трей + тёмная панель-виджет (WPF);
- TUN на весь компьютер через `sing-box.exe` (Wintun встроен в sing-box);
- использовать существующие профили `client-quic.conf` (QUIC, основной) и
  `client.conf` (TCP, fallback);
- сервер, протокол и Linux-клиент **не менять**;
- раздельное туннелирование по приложениям/сайтам (split tunneling)
  отложено пользователем: «пока туннелирование оставь пока то что есть».

## Ограничения и стиль

- Общение и комментарии в коде — по-русски; тон краткий и практичный.
- Не заявлять непроверенное как работающее: на реальной Windows 11 ещё
  ничего не запускалось (см. «Что проверено»).
- UI: тёмный монохром (`#141414`, `#1A1A1A`, `#F2F2F2`, `#8A8A8A`),
  красный акцент `#E30C00`, без неона, фиолетового, эмодзи и нагромождения
  карточек.
- Не трогать Linux-часть: эквалайзер/cava, Linux VPN-сервисы, TUN на
  Linux, бар Serpantinum; не запускать Linux VPN без явной просьбы.
- Секреты: `client-quic.conf`, `client.conf`, `client.master`,
  `server.conf` содержат ключи. Не логировать их, не публиковать, не
  возвращать в API. В `dist/windows/config/` лежат рабочие профили —
  предупреждать пользователя, что архив с ними приватный.
- Не запускать `e2e.sh` на общей машине (он делает `pkill`).
- Бинарники не подписаны; приложение всегда запускается elevated
  (`app.manifest` → `requireAdministrator`), потому что создаёт TUN.

## Архитектура

```
Lifeless.exe (C# WPF + WinForms NotifyIcon, self-contained .NET 10)
  ├─ preflight сети: логирует адаптеры/DNS; если активен Cloudflare WARP —
  │     временно отключает его через warp-cli.exe и запоминает это;
  │     другой VPN/TUN (WireGuard/Tailscale/OpenVPN/...) → ошибка и стоп;
  ├─ запускает lifeless.exe connect -c config\<профиль>
  │     --socks 127.0.0.1:1080 --api 127.0.0.1:9999
  │     (SOCKS5 + локальный HTTP API http://127.0.0.1:9999/)
  ├─ ждёт ответ API и открытый порт 1080
  ├─ запускает sing-box.exe run -c config\sing-box.json
  │     (TUN-адаптер `lifeless`, весь IPv4 TCP/UDP в SOCKS5 127.0.0.1:1080)
  ├─ опрашивает API раз в секунду: ping/каналы/потоки/скорость/трафик
  └─ при отключении: сначала убивает sing-box (снимает TUN), потом lifeless,
        затем возвращает WARP через warp-cli connect (если приостанавливали)
```

API `http://127.0.0.1:9999/` возвращает JSON:
`node, up, down, channels, rtt_ms, streams, errors` (+ `udp_assoc`,
`udp_datagrams` в QUIC). В TCP-режиме `rtt_ms` появляется только после
первого PING.

### Файлы

| Путь | Роль |
|---|---|
| `app/LifelessTray/LifelessTray.csproj` | `net10.0-windows`, `UseWPF` + `UseWindowsForms`, `EnableWindowsTargeting`, single-file self-contained `win-x64`, `AssemblyName=Lifeless`, иконки как `Resource` |
| `app/LifelessTray/app.manifest` | `requireAdministrator`, PerMonitorV2, Win10/11 |
| `app/LifelessTray/App.xaml(.cs)` | single instance (Mutex `Local\LifelessTray.SingleInstance`, EventWaitHandle `Local\LifelessTray.ShowPanel`), `--minimized`, `ShutdownMode=OnExplicitShutdown` |
| `app/LifelessTray/MainWindow.xaml(.cs)` | безрамочная тёмная панель 364 px: шапка, статус, сегмент QUIC\|TCP, карточка метрик (PING/КАНАЛЫ/ПОТОКИ, СКОРОСТЬ/ТРАФИК), сообщение, основная кнопка, ПРОВЕРИТЬ/ЛОГИ, тумблер АВТОЗАПУСК, панель журнала; трей + тёмное меню; позиция у правого нижнего угла; скрытие в трей по ×/Esc/Deactivated/Alt+F4; автоподключение |
| `app/LifelessTray/VpnController.cs` | запуск/остановка процессов, логи в `%LOCALAPPDATA%\Lifeless\logs`, ожидание API+SOCKS (25 с), polling, watchdog, kill orphan-процессов из своей папки, `check` (`lifeless.exe check -c <profile>`), автозапуск через `schtasks`; preflight сети: `LogNetworkState` (адаптеры/DNS), `PrepareNetworkForTunAsync` (WARP `warp-cli --accept-tos status/disconnect/connect`, проверка других VPN/TUN), `RestoreWarp` в `StopProcessesAsync`/`Dispose` |
| `app/LifelessTray/AppLog.cs` | `%LOCALAPPDATA%\Lifeless\logs\lifeless-tray.log`, чтение хвостов |
| `app/LifelessTray/AppSettings.cs` | `%LOCALAPPDATA%\Lifeless\settings.json`: `Transport` (`quic`/`tcp`), `AutoConnect` (по умолчанию `true`) |
| `app/LifelessTray/ProfileInfo.cs` | парсит адрес сервера из raw/base64url-профиля; дефолт `5.42.199.236:24443` |
| `app/LifelessTray/Assets/` | `lifeless.ico`, `lifeless-on.ico`, `lifeless-off.ico`, `lifeless.png` (сгенерированы PIL) |
| `config/sing-box.json` | Windows TUN-конфиг |
| `config/client-quic.conf`, `config/client.conf` | рабочие профили (секреты!) |
| `install.ps1`, `uninstall.ps1` | установка/удаление |
| `build.sh` | кросс-сборка с Linux и упаковка `dist/windows` + zip |
| `README.md` | инструкция для пользователя |

Собранные артефакты (в корне репозитория):
- `dist/windows/` и `dist/lifeless-windows-x64.zip`
- `target/x86_64-pc-windows-gnu/release/lifeless.exe` — Windows-клиент
- `target/winapp-publish/Lifeless.exe` — WPF-оболочка

### Важные детали реализации

- Приложение ожидает рядом с `Lifeless.exe`: `lifeless.exe`, `sing-box.exe`,
  `config\sing-box.json`, `config\client-quic.conf`, `config\client.conf`.
- `Lifeless.exe` всегда elevated (manifest), поэтому `schtasks` доступен.
- Автозапуск: задача планировщика `Lifeless VPN`,
  `schtasks /Create /TN "Lifeless VPN" /TR "\"<exe>\" --minimized" /SC ONLOGON /RL HIGHEST /F`.
  `install.ps1` создаёт её через `Register-ScheduledTask` (AtLogOn,
  Interactive, Highest); имя задачи должно совпадать.
- `VpnController.CheckAsync` вызывает `lifeless.exe check -c profile`
  (у `check` только флаг `-c`; `--socks/--api` не поддерживаются).
- `DisconnectAsync`: отменяет подключение, убивает sing-box, затем lifeless.
- `KillOrphans` при подключении убивает только процессы `sing-box`/`lifeless`
  из своей папки (по `MainModule.FileName`).
- `config/sing-box.json`:
  - `interface_name: "lifeless"`, `address: 172.19.0.1/30`, `mtu: 1400`,
    `auto_route: true`, `strict_route: true`, `stack: "system"`;
  - без `auto_redirect` (это Linux-опция);
  - DNS DoH `https://1.1.1.1` с `detour: "lifeless"`, `strategy: ipv4_only`;
  - `route.rules`: `sniff`, `hijack-dns`, `ip_cidr 172.19.0.0/30 →
    reject/drop` (защита от петли пакетов к адресу TUN обратно в TUN —
    issue SagerNet/sing-box#4455), `ip_cidr 5.42.199.236/32 → direct`,
    `ip_is_private → direct`, `ip_version 6 → reject`; `final: lifeless`;
  - `route_exclude_address: ["5.42.199.236/32"]`;
  - **IP сервера зашит в двух местах** (`route_exclude_address` и
    `route.rules[].ip_cidr`). При смене сервера/профиля на другой IP —
    обновить оба (или сделать генерацию runtime-конфига из профиля).
- `src/util.rs` (единственная правка Rust-кода): `try_clone_stream` закрыт
  `#[cfg(unix)]`, для non-unix — заглушка с `ErrorKind::Unsupported`.
  Функция нигде не вызывается, Linux не затронут.
- sing-box 1.14.11 windows-amd64 несёт Wintun внутри; отдельный
  `wintun.dll` не нужен. В пакете `sing-box.exe`, `libcronet.dll`, `LICENSE`
  (GPLv3).
- В `MainWindow.xaml.cs` из-за `UseWindowsForms` + `UseWPF` есть
  неоднозначности имён: используются алиасы `Drawing`, `Forms`, `Brushes`,
  `Color`, `KeyEventArgs`, `Application`. При добавлении кода учитывать.
- `MainWindow` создаётся один раз, `ShowPanel(useCursor)` показывает окно;
  клик по трею при открытой панели защищён от немедленного повторного
  открытия через `_autoHiddenAt`/`_showGuardUntil`.
- Сборка WPF из Linux: нужен .NET SDK 10. В этом окружении SDK 10.0.405
  лежит в `/tmp/opencode/dotnet/dotnet` (если `/tmp` очистили —
  `curl -fsSL https://dot.net/v1/dotnet-install.sh | bash -s -- --channel 10.0 --install-dir /tmp/opencode/dotnet --no-path`),
  `DOTNET_CLI_HOME=$PWD/target/dotnet-home`. Пересборка только оболочки без
  Rust-тулчейна:
  `DOTNET_ROOT=/tmp/opencode/dotnet /tmp/opencode/dotnet/dotnet publish deploy/windows/app/LifelessTray/LifelessTray.csproj -c Release -r win-x64 --self-contained true -p:PublishSingleFile=true -p:IncludeNativeLibrariesForSelfExtract=true -p:EnableCompressionInSingleFile=true -o target/winapp-publish`,
  затем скопировать `target/winapp-publish/Lifeless.exe` в `dist/windows/` и
  пересобрать zip. Rust-тулчейн (llvm-mingw/nasm/rustup target
  `x86_64-pc-windows-gnu`) в `/tmp/opencode` после очистки надо поднимать
  заново, но `lifeless.exe` пересобирается только при правках Rust-кода.
- Кросс-сборка Rust из Linux (в этом окружении):
  - `RUSTUP_HOME=/tmp/opencode/rustup`, `CARGO_HOME=/tmp/opencode/cargo`,
    toolchain stable 1.101.0 + target `x86_64-pc-windows-gnu`;
  - `PATH=/tmp/opencode/cargo/bin:/tmp/opencode/llvm-mingw/bin:/tmp/opencode/nasm/usr/bin:$PATH`;
  - `CC_x86_64_pc_windows_gnu=x86_64-w64-mingw32-clang`,
    `CXX=...-clang++`, `AR=...-ar`;
  - `CARGO_TARGET_X86_64_PC_WINDOWS_GNU_LINKER=/tmp/opencode/win-linker.sh`
    (обёртка добавляет `-L/tmp/opencode/mingw-compat`, где `libgcc.a` и
    `libgcc_eh.a` — копии `libunwind.a` из llvm-mingw);
  - `nasm` 2.16.03 нужен для `aws-lc-sys`;
  - всё это уже инкапсулировано в `build.sh` (сам находит пути в
    `/tmp/opencode` или берёт из env).
- Windows-сборка на самой Windows (проще для OpenCode на Windows):
  - `cargo build --release` даёт `target\release\lifeless.exe` (нужен Rust
    MSVC toolchain или GNU toolchain + MinGW; зависимости `aws-lc-sys`
    собираются через CMake/NASM — на Windows проще MSVC + nasm в PATH);
  - `dotnet publish app\LifelessTray\LifelessTray.csproj -c Release -r win-x64 --self-contained true -p:PublishSingleFile=true -p:IncludeNativeLibrariesForSelfExtract=true -p:EnableCompressionInSingleFile=true -o ..\..\..\dist\windows`
    (пути относительно `deploy\windows`; проверить, что рядом лежат
    `sing-box.exe`, `libcronet.dll`, `lifeless.exe`, `config\`).

## Что уже проверено

- `cargo test` на Linux: 35 тестов OK; `cargo build --release` на Linux OK.
- Windows `lifeless.exe` собран (5.4 МБ), `lifeless.exe --help` работает под
  Wine.
- WPF `Lifeless.exe` собран (67 МБ, single-file self-contained), manifest с
  `requireAdministrator` встроен; под Wine `Lifeless.exe --minimized`
  стартует, создаёт `lifeless-tray.log`, не падает. Версия с preflight
  WARP/других VPN/TUN (v0.2.0) пересобрана 2026-12-27; проверена сборка
  `dotnet publish` без ошибок и smoke-запуск под Wine (сеть под Wine не
  проверяется).
- `sing-box check -c config\sing-box.json`: OK на Windows sing-box 1.14.11
  (под Wine) и на Linux sing-box 1.13.21 (включая reject-правило
  `172.19.0.0/30`).
- Сеть из Linux: `lifeless check -c client-quic.conf` — OK (~271 мс);
  `client.conf` (TCP) — `early eof` на обоих профилях (похоже, TCP-порт
  сервера сейчас закрыт/не работает). QUIC — основной транспорт.
- Под Wine сеть не проверяется: QUIC даёт `OS Error 10045` (ограничение
  Wine), TCP — `early eof`.

## Что НЕ проверено (главное для следующего шага)

На реальной Windows 11 ещё не проверялись:
- создание TUN/Wintun (`sing-box.exe run`), права администратора, UAC;
- задача планировщика и автозапуск при входе;
- трей, панель, анимации/раскладка, клики, скрытие по Deactivated;
- сетевой QUIC через Windows-бинарник `lifeless.exe`, реальный трафик
  через TUN, DNS через DoH, IPv6 reject;
- preflight-конфликты: обнаружение WARP (`CloudflareWARP`/`warp-cli.exe`),
  `warp-cli --accept-tos disconnect`/`connect`, отказ при другом VPN/TUN;
- `uninstall.ps1`.

### Диагноз жалобы «подключаюсь — всё перестаёт грузить» (2026-12-27)

- На Linux подтверждено: активный Cloudflare WARP (`warp-svc`, интерфейс
  `CloudflareWARP`, table 65743, `Always On: true`, MASQUE). При первом
  запуске TUN (20:48) WARP увидел смену интерфейсов/DNS, его MASQUE-туннель
  умер по `idle timeout expired` с `InternalTunnelError`, systemd-resolved не
  откатился, а `sing-box` не мог достучаться до `127.0.0.1:1080` (timeout) —
  сеть пропала целиком. После стабилизации WARP (20:54) TUN работал:
  `ifconfig.me` → `5.42.199.236`, DNS через `lifeless0`, HTTP 200/204,
  `errors:0`. Значит, конфликт WARP↔TUN недетерминированный (гонка).
- На Windows, скорее всего, то же самое (WARP/другой TUN), плюс возможная
  петля `direct` → TUN на адрес 172.19.0.2 (исправлено в sing-box 1.13.20+,
  у нас 1.14.11, но reject-правило добавлено для надёжности).
- Что сделано в этой итерации:
  1. `VpnController.cs`: `LogNetworkState` до/после запуска TUN; preflight
     `PrepareNetworkForTunAsync` до старта `lifeless.exe`: активный WARP →
     `warp-cli --accept-tos disconnect` (ждёт до 8 с), маркер `_warpPaused`;
     при ошибке/отключении/выходе — `warp-cli --accept-tos connect`; если
     WARP не отключается или найден другой VPN/TUN — понятная ошибка без
     запуска TUN. Сообщение «TUN lifeless» вместо `lifeless0`.
  2. `config/sing-box.json`: reject/drop для `172.19.0.0/30` после
     `hijack-dns` и до `ip_is_private`.
  3. Linux: helper `lifeless-tun-ctl.sh` получил `prestart` (пауза WARP до
     старта lifeless), авто-паузу/возврат WARP в `start`/`stop`, проверку
     чужих tun/wireguard; `install-root.sh` добавляет `prestart` в sudoers;
     `deploy/systemd/*.service` и `~/.config/systemd/user/*.service` —
     `ExecStartPre=-... lifeless-tun-ctl prestart`; `deploy/tun/sing-box.json`
     — reject-правило.
  4. Пересобраны `Lifeless.exe`, `dist/windows/`, zip (через обновлённый
     `Lifeless.exe`; `lifeless.exe`/`sing-box.exe` не менялись).

План проверки на Windows 11:
1. Распаковать `dist/lifeless-windows-x64.zip` (или скопировать папку).
2. PowerShell от администратора:
   `powershell -ExecutionPolicy Bypass -File .\install.ps1`.
3. Запустить «Lifeless VPN» из меню «Пуск», подтвердить UAC, при
   необходимости разрешить SmartScreen («Подробнее» → «Выполнить в любом
   случае»).
4. Проверить в панели: статус «ПОДКЛЮЧЕНО», PING не «—», метрики растут.
5. В консоли: `curl.exe https://ifconfig.me` → IP сервера
   (`5.42.199.236`), `ipconfig` → адаптер `lifeless`, `nslookup example.com`
   работает; открыть сайт.
6. «ОТКЛЮЧИТЬСЯ» → интернет вернулся, адаптер исчез; «ПРОВЕРИТЬ» → OK для
   QUIC; проверить TCP (может быть `early eof`, пока сервер не поднял TCP).
7. Проверить трей: левый клик, правый клик (меню), «Выход» останавливает
   VPN; закрытие панели прячет в трей.
8. Перезагрузка/выход-вход: приложение поднимается в трее и подключается
   (если `AutoConnect=true`); тумблер автозапуска создаёт/удаляет задачу.
9. Логи при ошибках: `%LOCALAPPDATA%\Lifeless\logs\lifeless-tray.log`,
   `lifeless.log`, `sing-box.log`.

## Возможные следующие задачи (после проверки на Windows)

1. Починить найденные на Windows 11 баги запуска/TUN/трея.
2. Сделать генерацию runtime `sing-box.json` из шаблона с IP сервера,
   взятым из профиля (сейчас IP захардкожен в двух местах).
3. Отдельный ключ/профиль под Windows (`client.conf`/`client-quic.conf`
   на сервере не менять без миграции; выпускать новым профилем).
4. Split tunneling по приложениям/сайтам (отложено пользователем):
   `process_name`/`process_path` правила в sing-box или отдельный
   `route.rules` — только после явной просьбы.
5. Подпись exe (если появится сертификат) и установщик (Inno Setup/MSI)
   вместо PowerShell-скриптов — по желанию.
6. Проверить и при необходимости поправить `libcronet.dll`/sing-box
   обновление (сейчас 1.14.11).

## Полезные команды (Linux-хост, где собран пакет)

```bash
cd ~/lifelessproto
bash deploy/windows/build.sh          # всё: Rust + WPF + dist + zip
```
