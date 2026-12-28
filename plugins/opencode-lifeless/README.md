# opencode-lifeless

Open-source плагин OpenCode для **Lifeless VPN**: статус, диагностика,
проверка профилей и осторожное управление локальным клиентом/TUN.

Плагин не заменяет `lifeless` и не трогает сервер. Он даёт агенту безопасные
инструменты вокруг уже установленного клиента и systemd user-юнитов.

## Возможности

| Инструмент | Что делает |
|---|---|
| `lifeless_status` | systemd-юниты QUIC/TCP, TUN, локальный API, каналы, RTT, счётчики, скорость с прошлого опроса |
| `lifeless_profiles` | профили `client.conf` без секретов: tag, addr, transport, SNI, обрезанный certfp, лимиты, права файла |
| `lifeless_check` | `lifeless check -c <profile>`: TCP/QUIC-рукопожатие и подтверждение ключа |
| `lifeless_doctor` | бинарник, профили, юниты, TUN, API, порты, DNS, маршрут к серверу, egress через SOCKS, HTTP |
| `lifeless_logs` | последние строки `journalctl --user -u lifeless-vpn*` |
| `lifeless_service` | `status/start/stop/restart` user-юнита (mutating — только с `allowControl`) |
| `lifeless_tun` | `status/start/stop` через `lifeless-tun-ctl` (mutating — только с `allowControl`) |
| `lifeless_switch` | переключить активный транспорт quic/tcp (только с `allowControl`) |

Команды OpenCode:

- `/lifeless` — краткий статус и разбор проблем агентом;
- `/lifeless-doctor` — полная диагностика.

## GUI в OpenCode Desktop

![Панель Lifeless VPN](preview.png)

Плагин добавляет **боковую панель «VPN»** в сессию:

- статус QUIC/TCP, TUN, RTT, каналы/потоки, ошибки;
- суммарный трафик и живой график ↓/↑ за последние 60 секунд;
- отдельный быстрый RPC `sample` (только локальный API, без systemctl)
  опрашивается каждые 300 мс, а график двигается на 60 fps с плавными
  кривыми, заливкой и мягкой шкалой;
- по умолчанию логарифмическая шкала (`лог`/`лин` переключается кнопкой),
  чтобы всплески не прижимали обычный трафик к нулю; под графиком — пик
  за минуту по ↓ и ↑;
- профили `client.conf`/`client-quic.conf` без секретов;
- кнопки `QUIC`/`TCP`, `TUN on/off`, `check` (управление — только при
  `allowControl: true`);
- результат последнего действия.

Также добавляются:

- пункт **VPN** в меню `+` боковой панели;
- пилюля **VPN** в titlebar (открыть/скрыть панель);
- команда «Открыть панель Lifeless VPN» с `mod+shift+l` и `/vpn` в GUI.

GUI-часть собирается в `dist/gui-experimental.cjs`:

```bash
cd plugins/opencode-lifeless
npm install
npm run build
```

После **первой** установки (когда у плагина впервые появляется GUI-экспорт)
один раз перезапусти OpenCode Desktop: main-процесс читает список GUI-плагинов
при старте. Дальнейшие пересборки `vite build` подхватываются окном
автоматически.

### Cava у поля ввода

![Cava у поля ввода](cava-dock.png)

Плагин запускает **один stereo-процесс `cava`** (raw/ascii, 60–120 fps) и отдаёт
уровни в окно через RPC-события `spectrum`. Два canvas-эквалайзера стоят
**слева и справа от поля ввода**: позиция считается по DOM-геометрии
composer'а, поэтому они остаются рядом с вводом при ресайзе и открытии/закрытии
боковой панели. Левый канал — синий, правый — зелёный. Это не два процесса
cava и не polling: один процесс, один поток событий, плавная интерполяция на
canvas.

- Вход по умолчанию — monitor источника по умолчанию (PipeWire/PulseAudio),
  то есть визуализируется звук системы, а не микрофон.
- Наружу уходят только уровни 0..1; содержимое аудио не читается и не
  логируется.
- Отключить: `"cava": false`; заменить бинарник: `"cavaBinary"`; количество
  полос на канал: `"cavaBars"` (по умолчанию 22); частота: `"cavaFramerate"`
  (20..120, по умолчанию 120; `60` снижает нагрузку на CPU).
- Если `cava` не установлена или не запускается, эквалайзеры просто не
  появляются, остальной плагин работает.

### Настройки cava

![Кнопка cava в верхней строке](cava-header.png)

![Настройки cava](cava-settings.png)

Кнопка **cava ⚙** в верхней строке сессии и команда `/cava` открывают
анимированную модалку. Левый и правый каналы настраиваются **отдельно** на
двух вкладках:

- показать/скрыть эквалайзеры;
- расположение: **сбоку у ввода**, **снизу окна**, **сверху окна**,
  **сверху и снизу** (для этого канала);
- размер: **авто по месту**, **малый** (190×36) или **большой** (300×150);
- основной бит: низкие частоты **слева**, **по центру** или **справа**;
- направление: **снизу вверх** или **сверху вниз**; для позиции
  «сверху окна» всегда **сверху вниз**;
- **рамка** — фон, граница и скругление вокруг метра;
- цвет канала и кнопка «скопировать на другой канал».

Размеры **адаптируются к колонке чата**: если окно сузилось или открылась
боковая панель, метры сжимаются под доступное место, а нижние/боковые метры,
которым не хватило места рядом с composer'ом, переносятся **над полем ввода**.
Поэтому они не наезжают на input и не уходят в боковые панели. Большой и
малый размеры — предпочтительные, а не жёсткие: при нехватке места они тоже
уменьшаются. Позиция пересчитывается при ресайзе, перетаскивании панелей и
каждые 250 мс. Настройки хранятся в `localStorage` окна (ключ
`opencode-lifeless.cava.prefs.v2`); старый плоский формат `v1` мигрирует
автоматически.

Фичи:

- общий rate с прошлого вызова считается через `ctx.storage` (переживает рестарт);
- `auth` и мастер-ключи **никогда** не возвращаются в tool-result;
- команды выполняются через `execFile` с argv-массивом, без shell-интерполяции;
- mutating-действия требуют `allowControl: true` и проходят через
  `ctx.permission.assert` (можно запретить правилом `lifeless.control`);
- внешние проверки (egress/HTTP) можно отключить: `doctor {full:false}`.

## Установка

```bash
bash plugins/opencode-lifeless/install.sh
```

Скрипт:

- копирует плагин в `~/.config/opencode/plugins/opencode-lifeless`;
- линкует `node_modules/@opencode` из уже установленного плагина (например
  `agent-tree`), чтобы резолвился `@opencode/plugin`;
- добавляет запись в `~/.config/opencode/opencode.json` (с бэкапом), по
  умолчанию с `"allowControl": false`.

После установки сохрани конфиг/выполни `/reload` в OpenCode. Серверные плагины
подхватываются без перезапуска приложения.

Если конфиг называется `opencode.jsonc`, `install.sh` не редактирует его
автоматически (чтобы не потерять комментарии) — добавь объект плагина вручную
по примеру ниже.

## Настройки

```jsonc
{
  "plugins": [
    {
      "package": "/home/me/.config/opencode/plugins/opencode-lifeless",
      "options": {
        "allowControl": false,
        "binary": "/home/me/.local/bin/lifeless",
        "configDir": "/home/me/.config/lifeless-proto",
        "api": "http://127.0.0.1:9999",
        "socks": "127.0.0.1:1080",
        "quicUnit": "lifeless-vpn.service",
        "tcpUnit": "lifeless-vpn-tcp.service",
        "tunCtl": "/usr/local/sbin/lifeless-tun-ctl",
        "ipEchoUrl": "https://ifconfig.me/ip",
        "cava": true,
        "cavaBinary": "cava",
        "cavaBars": 22,
        "cavaFramerate": 120
      }
    }
  ]
}
```

Включать `allowControl` стоит только если агенту разрешено поднимать/опускать
VPN и TUN. В чате перед изменением состояния плагин запросит подтверждение
через `ctx.permission.assert`; кнопки GUI выполняют действие сразу после
клика пользователя (но только при `allowControl: true`).

## Примеры

```text
/lifeless
/lifeless-doctor
```

Или просто попросить агента:

- «проверь, почему VPN активен, а egress не меняется» → `lifeless_doctor`;
- «посмотри последние логи QUIC» → `lifeless_logs`;
- «прогони check для client-quic.conf» → `lifeless_check`;
- «покажи профили без ключей» → `lifeless_profiles`.

## Требования

- Linux, systemd user-сессия;
- установленный `lifeless` и юниты из `deploy/systemd/`;
- для TUN — `deploy/tun/install-root.sh` и scoped sudoers;
- `curl`, `ss`, `resolvectl`/`getent`, `ip`, `journalctl` — по возможности;
  отсутствие необязательных утилит даёт `⚠️`, а не падение.

## Безопасность

- По умолчанию плагин **read-only**.
- `auth`, `client.master`, `server.conf` не читаются инструментами (кроме
  `client.conf`, из которого возвращаются только несекретные поля).
- `lifeless_profiles` предупреждает, если у `client.conf` права не `0600`.
- Egress-проверки ходят в `ipEchoUrl` (по умолчанию `ifconfig.me`) и напрямую,
  чтобы обнаружить утечку; отключаются через `doctor {full:false}`.
- Команды не принимают произвольный shell; пути и действия валидируются.

## Разработка

```bash
cd plugins/opencode-lifeless
node --test test/*.test.mjs
# typecheck (нужен @opencode/plugin и typescript):
ln -s ../../agent-tree/node_modules/@opencode node_modules/@opencode  # если есть
npx tsc --noEmit -p tsconfig.json
```

`src/lifeless.ts` — чистые функции без OpenCode API; `src/index.ts` — регистрация
tools/commands.

## Ограничения

- Управление только локальным клиентом; серверная часть (`serve`, `revoke`,
  auth-hot-reload) не затрагивается.
- Нет кроссплатформенности: systemd/TUN-пути рассчитаны на Linux.
- `doctor` использует внешний `ipEchoUrl`; в закрытых сетях задай свой echo или
  `full:false`.
- Плагин не публикует метрики в Prometheus — это отдельная задача.
