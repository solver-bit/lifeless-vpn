# Lifeless VPN для Windows 10/11 x64

Отдельное приложение-оболочка для протокола Lifeless: трей, тёмная
панель-виджет и TUN на весь компьютер через `sing-box` (Wintun). Сервер и
протокол не меняются: приложение запускает обычный `lifeless.exe connect`
(SOCKS5 `127.0.0.1:1080` + локальный API `127.0.0.1:9999`) и `sing-box.exe`
с TUN-конфигом.

## Состав пакета

| Файл | Назначение |
|---|---|
| `Lifeless.exe` | WPF-оболочка (self-contained .NET 10, ~67 МБ) |
| `lifeless.exe` | клиент протокола Lifeless для Windows x64 (собран из `src/` проекта) |
| `sing-box.exe`, `libcronet.dll`, `LICENSE` | sing-box 1.14.11 windows-amd64 (GPLv3, Wintun встроен) |
| `config\sing-box.json` | TUN `lifeless`, DNS через туннель, IPv6 → reject, IP сервера исключён |
| `config\client-quic.conf` | рабочий QUIC-профиль (основной транспорт) |
| `config\client.conf` | TCP-профиль (fallback) |
| `install.ps1` | установка в `%ProgramFiles%\Lifeless`, ярлык, задача автозапуска |
| `uninstall.ps1` | удаление задачи, ярлыка и каталога |

**Важно:** `client-quic.conf` и `client.conf` содержат ключи доступа. Не
пересылайте архив посторонним и не публикуйте его. Для Windows лучше позже
выпустить отдельный ключ (`lifeless revoke`/`gen`), чтобы отзыв не задевал
Linux-клиент.

## Установка

1. Распакуйте архив, например в `C:\Temp\lifeless\`.
2. Нажмите `Пуск`, введите `PowerShell`, выберите **«Запуск от имени
   администратора»**.
3. Выполните:

   ```powershell
   Set-Location C:\Temp\lifeless
   powershell -ExecutionPolicy Bypass -File .\install.ps1
   ```

   Скрипт скопирует файлы в `%ProgramFiles%\Lifeless`, создаст ярлык
   «Lifeless VPN» в меню «Пуск» и задачу планировщика «Lifeless VPN»
   (запуск с `--minimized` при входе в систему, права администратора).
   Параметры: `-InstallDir <путь>`, `-OverwriteProfiles`, `-NoAutoStart`,
   `-NoLaunch`.

   Если PowerShell блокирует запуск, используйте именно
   `powershell -ExecutionPolicy Bypass -File .\install.ps1`.

4. При первом запуске Windows SmartScreen может предупредить, что
   издатель неизвестен (бинарник не подписан): **«Подробнее» → «Выполнить в
   любом случае»**. Подтвердите запрос UAC — приложение всегда работает с
   правами администратора, потому что создаёт TUN-адаптер.

Альтернатива без установки: запустить `Lifeless.exe` из распакованного
каталога (рядом должны лежать `lifeless.exe`, `sing-box.exe`, `config\...`),
но тогда не будет автозапуска и ярлыка.

## Работа

- В трее появляется иконка **Lifeless VPN**. Левый клик открывает/скрывает
  панель, правый клик — меню (открыть панель, статус, подключиться/отключиться,
  проверить соединение, автозапуск, «Подключаться при запуске», выход).
- Панель: статус, адрес сервера, переключатель **QUIC | TCP**, метрики
  (`PING`, `КАНАЛЫ`, `ПОТОКИ`, скорость и трафик из API клиента), основная
  кнопка, **ПРОВЕРИТЬ** (`lifeless check -c профиль`), **ЛОГИ**, тумблер
  автозапуска.
- **Подключиться:** сначала проверяются конфликтующие VPN/TUN (см. ниже),
  затем запускается `lifeless.exe connect -c config\<профиль>
  --socks 127.0.0.1:1080 --api 127.0.0.1:9999`, ожидаются API и порт SOCKS,
  затем `sing-box.exe run -c config\sing-box.json`. Весь трафик системы идёт
  через адаптер `lifeless`; IP сервера (`5.42.199.236`) исключён из туннеля,
  чтобы не было петли. DNS перехватывается sing-box и уходит через DoH внутри
  туннеля; IPv6 отклоняется. Пакеты к адресу самого TUN (`172.19.0.0/30`)
  отклоняются, чтобы не было петли обратно в TUN.
- **Cloudflare WARP и другие VPN/TUN:** одновременно с Lifeless TUN их
  запускать нельзя — два TUN-клиента ломают друг другу маршруты/DNS, и
  интернет пропадает целиком. Перед запуском `lifeless.exe` приложение
  проверяет сетевые адаптеры. Если активен WARP и найден
  `warp-cli.exe` (`C:\Program Files\Cloudflare\Cloudflare WARP\warp-cli.exe`),
  приложение выполняет `warp-cli --accept-tos disconnect`, ждёт отключения
  (до 8 с) и запоминает это; после «ОТКЛЮЧИТЬСЯ» (а также при ошибке
  подключения или выходе) возвращает WARP через `warp-cli --accept-tos
  connect`. Если отключить WARP не удалось (Always On/политика), показывается
  ошибка, TUN не поднимается, а сеть остаётся через WARP. Если найден
  другой VPN/TUN (WireGuard, Tailscale, OpenVPN и т.п.) — подключение
  прерывается с сообщением, какой адаптер выключить.
  Если приложение аварийно завершили, пока WARP был приостановлен, включите
  WARP вручную (`warp-cli --accept-tos connect` или из окна WARP).
- **Отключиться:** сначала завершается sing-box (снимается TUN), затем
  `lifeless.exe`. Если процесс неожиданно упал, приложение показывает ошибку
  и убирает остатки.
- Панель скрывается в трей по `×`, `Esc`, клику вне окна или `Alt+F4`.
  Полный выход — только через меню трея «Выход» (он останавливает VPN).
- Настройки: `%LOCALAPPDATA%\Lifeless\settings.json` (`Transport`:
  `quic`/`tcp`, `AutoConnect`: подключаться при запуске).
- Журналы: `%LOCALAPPDATA%\Lifeless\logs\` (`lifeless-tray.log`,
  `lifeless.log`, `sing-box.log`). Кнопка «ЛОГИ» показывает хвост, «ОТКРЫТЬ
  ПАПКУ» открывает проводник. В `lifeless-tray.log` перед запуском TUN и
  после него пишется список сетевых адаптеров (`Сеть до запуска TUN`,
  `Сеть после запуска TUN`: имя, статус, IPv4, шлюз, DNS), а также действия
  с WARP (`warp-cli disconnect/connect`).

## Замена профилей и сервера

- Профили лежат в `%ProgramFiles%\Lifeless\config\`. Чтобы заменить их,
  скопируйте свои `client-quic.conf` и `client.conf` туда с правами
  администратора (или переустановите с `-OverwriteProfiles`) и нажмите
  «ПРОВЕРИТЬ». Формат прежний: `lifeless://v2?...` или base64url-файл.
- В `config\sing-box.json` IP сервера прописан в двух местах:
  `inbounds[0].route_exclude_address` и `route.rules` (`ip_cidr`). Если
  сервер переедет на другой IP, обновите оба места и перезапустите VPN.
  Адрес в панели читается из профиля автоматически.
- Отдельный ключ под Windows: позже можно сгенерировать новый профиль на
  сервере и заменить только `client-quic.conf`/`client.conf` на Windows.

## Если после подключения пропал интернет

1. Посмотрите `%LOCALAPPDATA%\Lifeless\logs\lifeless-tray.log`:
   - есть ли `Обнаружен активный Cloudflare WARP` и строки
     `warp-cli disconnect` / `warp-cli connect`;
   - какие адаптеры и DNS были до/после запуска TUN (`Сеть до запуска TUN`,
     `Сеть после запуска TUN`).
2. Проверьте `%LOCALAPPDATA%\Lifeless\logs\sing-box.log` и `lifeless.log`
   (ошибки TUN/Wintun, `dns: exchange failed`, `i/o timeout`).
3. Выключите другие VPN/TUN (WARP, WireGuard, Tailscale, OpenVPN, Hyper-V
   VPN и т.п.) и повторите подключение. Если WARP не отключается сам
   (Always On/Zero Trust), отключите его вручную.
4. Убедитесь, что приложение запущено от администратора (UAC) — без этого
   Wintun не создаст адаптер `lifeless`.
5. Для диагностики пришлите три файла из `%LOCALAPPDATA%\Lifeless\logs\`
   (в них нет ключей профиля) и вывод
   `ipconfig /all` / `warp-cli --accept-tos status`.

## Удаление

Запустите из PowerShell от администратора:

```powershell
powershell -ExecutionPolicy Bypass -File .\uninstall.ps1
```

Скрипт удалит задачу «Lifeless VPN», ярлык и `%ProgramFiles%\Lifeless`.
Настройки и журналы в `%LOCALAPPDATA%\Lifeless` остаются; для их удаления
добавьте `-PurgeSettings`.

## Сборка из исходников

Кросс-сборка с Linux (нужны Rust с target `x86_64-pc-windows-gnu`,
llvm-mingw (clang/lld), nasm, .NET SDK 10 с `EnableWindowsTargeting`):

```bash
bash deploy/windows/build.sh
```

Скрипт собирает `target/x86_64-pc-windows-gnu/release/lifeless.exe`,
публикует `Lifeless.exe` (`dotnet publish -r win-x64 --self-contained
-p:PublishSingleFile=true`) и собирает `dist/windows/` и
`dist/lifeless-windows-x64.zip`. Пути к тулчейну можно переопределить
переменными `RUSTUP_HOME`, `CARGO_HOME`, `DOTNET`, `LLVM_MINGW`, `NASM_DIR`,
`SING_BOX_WIN_DIR`.

Исходники оболочки — `deploy/windows/app/LifelessTray/`. Единственная правка
Rust-кода для Windows — заглушка `try_clone_stream` под `#[cfg(not(unix))]` в
`src/util.rs` (на Linux функция не используется).

## Что проверено, а что нет

- Собраны `lifeless.exe` (Windows x64, 5.4 МБ) и `Lifeless.exe` (self-contained
  WPF, 67 МБ) с проверкой конфликтующих VPN/TUN и авто-паузой WARP;
  `sing-box check` для `config\sing-box.json` (с reject-правилом на
  `172.19.0.0/30`) проходит на sing-box 1.14.11 (Windows-бинарник под Wine)
  и 1.13.21 (Linux).
- Под Wine `Lifeless.exe --minimized` стартует, создаёт журнал и не падает;
  `lifeless.exe --help` работает.
- **Не проверено на реальной Windows 11:** создание TUN/Wintun, права UAC,
  задача планировщика, трей/панель, сетевой QUIC через Windows-бинарник,
  авто-отключение/возврат Cloudflare WARP через `warp-cli.exe`. Wine не
  подходит для сетевой проверки (QUIC даёт `OS Error 10045`), а TCP-порт
  сервера сейчас не проходит рукопожатие даже с Linux (`early eof`),
  поэтому основной транспорт — QUIC.
- На Windows 11 при первом запуске проверьте: статус «ПОДКЛЮЧЕНО», `PING`
  не `—`, `curl.exe https://ifconfig.me` (или сайт) показывает IP сервера,
  `ipconfig` показывает адаптер `lifeless`, после «ОТКЛЮЧИТЬСЯ» интернет
  возвращается.

## Ограничения первой версии

- Раздельного туннелирования по приложениям/сайтам нет (отложено): весь
  трафик IPv4 TCP/UDP идёт в VPN, IPv6 отклоняется.
- TLS-сертификат сервера самоподписанный (пиннинг по `certfp` в профиле);
  это свойство текущего QUIC-транспорта Lifeless, не оболочки.
- Приложение не подписано сертификатом — SmartScreen предупредит один раз.
- `lifeless.exe` для Windows собран без установщика и без проверки на
  Windows; при проблемах смотрите `%LOCALAPPDATA%\Lifeless\logs\`.
