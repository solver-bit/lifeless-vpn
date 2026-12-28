# Serpantinum integration

Виджет уже встроен в установленный Serpantinum:

- в баре — маленький щит **VPN** слева от tray-группы (с белой точкой статуса);
- клик открывает поповер Lifeless (430×800) справа под баром;
- тема берётся из `ThemeBackend` (Obsidian, Catppuccin, Matugen — что активно);
- клики/звук/масштаб — через `ClickButton`, как у остальных модулей;
- `Esc` и крестик закрывают поповер;
- `qs_manager.sh toggle vpn` открывает/закрывает.

Превью: `preview-integrated.png` (круглая кнопка), `preview-tun-udp.png`
(включённый `SYSTEM TUN`, QUIC: TCP+UDP), `preview-reality.png`
(TCP/FALLBACK с Reality-like fallback), `preview-variants.png`
(редактор: 6 стилей bar-виджета), `preview-bar-variants.png`
(все 6 стилей в баре), `preview-desktop-widgets.png`
(4 desktop-виджета в редакторе), `preview-system-panel.png`
(quick action в системной панели), `preview-network-vpn.png`
(VPN-ветка в Network Settings).

## Установка

```bash
/home/solver/lifelessproto/ui/serpantinum/install.sh
```

Скрипт делает бэкапы `*.bak.lifeless.<timestamp>` и:

- копирует `VpnFace.qml` в `bar/faces/vpn/`;
- копирует `VpnPopup.qml` и компоненты в `vpn/`;
- добавляет `singleton VpnState` в `qmldir`;
- добавляет модуль `vpn` в `BarModuleRegistry`;
- добавляет layout `vpn` в `WindowRegistry`;
- добавляет `vpn` в `bar.modules` (слева, если он уже там; иначе в `right`);
- копирует 6 bar-вариантов и 4 desktop-виджета;
- добавляет `BarVpnCard` в редактор панели (`Настройки → Панель → Модули`);
- регистрирует тип `vpn` в `WidgetRegistry` (редактор виджетов);
- патчит `BarModule.effectiveVisible`, `BarModule.targetWidth` и `TopBar`
  для позиции/ширины поздно загружаемого модуля;
- патчит `BarModulesSettings`, `BarModulesTab` и `qmldir` идемпотентно;
- добавляет VPN-ветку в Network Settings: патчит `NetworkPopup.qml`,
  `NetworkControls.qml`, `NetworkCoreLayer.qml`, `NetworkCardLayer.qml`
  через `patch_network.py` (с бэкапами). Отдельного слоя нет: VPN использует
  штатные анимированные core/card-слои;
- добавляет настройку **Color** во все desktop-виджеты через
  `patch_widget_colors.py`: круглый HSV-выбор, ползунок яркости, hex-поле и
  палитра в поповере редактора, цвет сохраняется в `widgetColor`; у визуализатора
  перекрашиваются бары/волна, у часов — цифры/стрелки, у weather/VPN — accent.
  Там же винил
  музыкального виджета продолжает крутиться, когда трек загружен, но стоит
  на паузе.

Повторный запуск после обновления Serpantinum восстанавливает интеграцию;
все изменённые upstream-файлы получают бэкап `*.bak.lifeless.<timestamp>`.

## Откат

```bash
cd ~/.local/share/serpantinum/src/quickshell
# восстановить файлы из *.bak.lifeless.*
```

Или просто удалить `vpn/`, `bar/faces/vpn/` и строку `vpn` из
`~/.config/serpantinum/settings.json`.

## Позиция

Модуль включён в штатную раскладку `TopBar` (первым в `bar.modules.right`) и
получает фиксированную ширину до загрузки face — поэтому tray/wifi/bat
сдвигаются правильно, без ручного `module.x`.

Если Serpantinum обновится и сломает раскладку, запусти `install.sh` ещё раз:
он заново применит патчи `BarModule`/`TopBar`.

## Большая кнопка

`PowerButton.qml` — круглая кнопка 174×174. Логика взята из
`syspanel/SystemPanelPowerActions.qml`:

- press → `fillAnim` (заливка `FluidWave` снизу вверх);
- release до 100% → `drainAnim`, действие не выполняется;
- заливка дошла до 100% → `VpnState.toggle()`, `button.wav`, затем drain;
- `charge_loop.wav` играет, пока держишь;
- при `on` кнопка белая, при `off` — surface0;
- при удержании на включённой кнопке заливка тёмная (обратная), чтобы
  подтвердить отключение.

## Варианты VPN

Bar-виджет теперь имеет 6 стилей, встроенных в редактор Serpantinum
(`Настройки → Панель → Модули → VPN`):

- **Pill** — компактная пилюля со щитом и точкой статуса;
- **Dot** — минимальный щит с точкой;
- **Status** — капсула `PROTECTED/STANDBY` + ping;
- **Traffic** — щит + down/up Mbps;
- **Signal** — щит с анимированным кольцом;
- **Badge** — капсула `VPN` + точка.

Desktop-виджет (редактор `Экран → Виджеты → Редактировать → Система → VPN`)
имеет 4 варианта:

- **Card** — статус, endpoint, ping/down/up, sparkline, сессия;
- **Compact** — компактная строка со щитом и статусом;
- **Orb** — круглая кнопка-щит с кликом toggle;
- **Traffic** — крупные down/up и график.

В редакторе виджетов drag работает: `WidgetProxy.qml` выставляет
`previewMode = true`, а desktop-варианты отключают свои MouseArea/кнопки,
поэтому перемещение забирает redactor, а не сам виджет. Без этого
full-area MouseArea блокировала drag — это и было главным багом.

Превью: `preview-desktop-widgets.png`.

### Цвет виджетов

У каждого desktop-виджета в редакторе появилась настройка **Color**:
круглый HSV-выбор (перетаскивание по кругу задаёт hue и насыщенность),
ползунок яркости, поле `#RRGGBB` и палитра в поповере. Цвет пишется в `widgetColor`
в layout-файле и применяется сразу, без закрытия редактора:

- **Visualizer** — перекрашиваются бары/волна (`Visualizer.color`);
- **Часы** — цифры и стрелки (stretched, digital, analog и material-варианты);
- **Weather** — меняется `accentColor`;
- **VPN-виджеты** — меняется accent;
- остальные face получают цвет через `accentColor`, если он у них есть;
  иначе цвет сохраняется в `widgetColor`, но искусственных полос больше
  нет.

Круг открывается кликом по swatch и закрывается по `×` или клику мимо.
Он рисуется в отдельном `Popup` над нижней панелью, поэтому не обрезается
у краёв экрана.

Превью: `preview-widget-color.png`.

`install.sh` сам регистрирует варианты в `BarModuleRegistry`,
`WidgetRegistry`, добавляет карточку в редактор панели и переживает
повторный запуск после обновления Serpantinum.

## Системная панель

В `syspanel/` установлен `SystemPanelVpnAction.qml` и добавлен первым в
`SystemPanelQuickActions.qml` (бэкапы `*.bak.lifeless.*`). Это квадратная
quick-action кнопка, как соседние (night light / coffee / wifi / bt / airplane):
левый клик реально вызывает `VpnState.toggle()`; при `on` — белая заливка.
Большая круглая кнопка с hold-анимацией находится в поповере.

## VPN в Network Settings

Отдельный поповер VPN остался, но теперь VPN есть и как полноценная ветка
в штатном окне Network Settings (`WindowRegistry: network`, 720×600) —
рядом с Ethernet, Wi-Fi и Bluetooth.

Что добавлено:

- вкладка **VPN** в нижнем переключателе, состояние сохраняется в
  `~/.cache/serpantinum/network/mode`;
- VPN встроен в **штатные** `NetworkCoreLayer`/`NetworkCardLayer`, поэтому
  наследует те же анимации, что Ethernet: orbiting-карточки, волнистые лучи,
  пульсацию центрального круга, morph нижней power-кнопки и переходы;
- в центре — щит `LIFELESS`, статус `Подключено`, hold-to-disconnect;
- карточки: `QUIC/TCP`, IP сервера, `PING`, `TUN`, `↓/↑`;
- `TUN` включается/выключается кликом по карточке;
- клик по `QUIC/TCP` переключает транспорт;
- IP-карточка копирует полный endpoint;
- нижняя power-кнопка запускает/останавливает VPN, как Ethernet/Wi-Fi;
- при выключенном VPN остаётся большая центральная power-кнопка, при
  включённом — она уезжает вправо, а ветка показывает щит и карточки;
- данные и команды берутся из того же `VpnState`, отдельного опроса нет.

Реализация: идемпотентный `patch_network.py` добавляет VPN как
pseudo-device/info-nodes в upstream `NetworkPopup.qml`, `NetworkControls.qml`,
`NetworkCoreLayer.qml`, `NetworkCardLayer.qml`. Отдельного VPN-слоя и
дублирующей анимации нет — используется готовая анимация интернет-ветки.
Повторный `install.sh` после обновления Serpantinum восстанавливает ветку.

Превью: `preview-network-vpn.png`.

## Данные и управление

`VpnState.qml` теперь реальный, не mock:

- `VpnState.toggle()` запускает/останавливает systemd user unit:
  - `lifeless-vpn.service` — QUIC;
  - `lifeless-vpn-tcp.service` — TCP fallback;
- статус, ping, потоки и байты читаются из `http://127.0.0.1:9999/`;
- `transport` переключает профиль (текущий сервис останавливается, потом
  запускается выбранный); TCP-профиль теперь использует Reality-like fallback
  (`fallback:` на сервере), а не отвечает зонду `SG`/`malformed`;
- `autoConnect` вызывает `systemctl --user enable/disable` для выбранного unit;
- большая кнопка показывает `STANDBY / CONNECTING / PROTECTED / ERROR`
  и заполняется белым по мере подключения.

Для TUN-режима (весь IPv4 TCP и UDP системы) один раз установи root-часть:

```bash
sudo bash /home/solver/lifelessproto/deploy/tun/install-root.sh
```

После этого тумблер `SYSTEM TUN` в поповере:

- вызывает `sudo -n /usr/local/sbin/lifeless-tun-ctl start|stop`;
- статус читает без sudo через `ip link show lifeless0`;
- при выключении VPN автоматически снимает TUN, чтобы не оставить машину
  без сети;
- NOPASSWD выдан только на helper `start|stop|status`, не на весь sudo.

TUN перехватывает DNS (`sniff` + `hijack-dns`) и резолвит через DoH внутри
туннеля; не-DNS UDP идёт в UDP-релей (SOCKS5 UDP ASSOCIATE + QUIC DATAGRAM),
IPv6 отклоняется. Проверено: `ifconfig.me` отдаёт `5.42.199.236`, 10 МБ
через TUN и через SOCKS5 дают одинаковый `sha256`, STUN и HTTP/3 (QUIC)
через TUN работают, echo/DNS через SOCKS5 работают. UDP доступен только в
QUIC-профиле (`transport=quic`); в TCP-fallback TUN останется TCP-only.

Требования на машине клиента:

```bash
install -m 0755 target/release/lifeless ~/.local/bin/lifeless
systemctl --user daemon-reload
```

Units лежат в `deploy/systemd/`; профили — в
`~/.config/lifeless-proto/client-quic.conf` и `client.conf`.
