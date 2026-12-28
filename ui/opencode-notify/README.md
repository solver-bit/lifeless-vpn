# OpenCode task notifications

Отдельный попап поверх рабочего стола: появляется, когда OpenCode заканчивает
задачу, и не зависит от DND/NotificationManager Serpantinum. Работает для
любого чата/агента на общем сервере OpenCode, а не только для одного session.

## Что делает

- выезжает справа с fade/scale-анимацией и уезжает при закрытии или через 9 с;
- играет `Progress.wav` из звуков Serpantinum;
- занимает ровно место карточки OpenCode в правой колонке (1660, 136,
  240×182) и повторяет её сетку: шапка, название чата, проект/агент/статус,
  «ОТКРЫТЬ →» и полоса оставшегося времени. Пока тост виден, он заменяет
  содержимое карточки, а не висит поверх её шапки;
- если карточку переставить в редакторе, обновите `cardX`, `cardY`, `cardW`,
  `cardH` в начале `OpenCodeNotify.qml`;
- красится текущей темой Serpantinum (`ThemeBackend`);
- не смотрит на `notifications.dnd`, поэтому виден и в режиме «не беспокоить»;
- по клику фокусирует окно OpenCode и открывает нужный чат через
  `opencode://server/<sidecar>/session/<id>` и GUI-плагин;
- ставит несколько уведомлений в очередь.

Превью: `preview.png`.

## Установка

```bash
bash ui/opencode-notify/install.sh
```

Скрипт:

- копирует `OpenCodeNotify.qml` и иконку в каталог Serpantinum;
- прописывает `OpenCodeNotify` в `Shell.qml` и `qmldir` (с бэкапами);
- ставит локальный плагин в `~/.config/opencode/plugins/opencode-notify`;
- добавляет его в `~/.config/opencode/opencode.json`;
- перезагружает Serpantinum.

Если OpenCode Desktop был запущен до установки, один раз перезапусти его:
GUI-часть плагина читается при старте окна. Серверная часть подхватывается
сама после изменения `opencode.json`.

## Проверка

```bash
SERP=~/.local/share/serpantinum/src/quickshell
qs -p "$SERP/Shell.qml" ipc call opencode-notify ping
qs -p "$SERP/Shell.qml" ipc call opencode-notify notify \
  '{"sessionID":"ses_...","title":"Проверка","agent":"build","project":"lifelessproto","outcome":"succeeded","serverKey":"c2lkZWNhcg"}'
```

Последний вызов показывает попап без реального завершения задачи. Клик по
карточке откроет указанную сессию; `×` закроет анимацией.

## Настройки

Плагин добавляется в `opencode.json` так:

```jsonc
{
  "plugins": [
    {
      "package": "/home/me/.config/opencode/plugins/opencode-notify",
      "options": {
        "shell": "/home/me/.local/share/serpantinum/src/quickshell/Shell.qml",
        "qs": "/usr/bin/qs"
      }
    }
  ]
}
```

Дополнительные опции:

- `notifySubagents: true` — уведомлять и о завершении суб-агентов (по умолчанию
  только верхнеуровневые сессии, чтобы не спамить);
- `sound: "/path/to.wav"` — свой звук;
- `serverKey` — ключ sidecar-сервера, по умолчанию `c2lkZWNhcg`
  (base64url от `sidecar`).

## Как устроено

- `plugin/src/index.ts` — серверный плагин: ловит `experimental.idle`, ждёт
  окончания background-работы, берёт `session.get()` и отправляет JSON в
  `qs ... ipc call opencode-notify notify`.
- `OpenCodeNotify.qml` — отдельный `PanelWindow` в Serpantinum: не использует
  `NotificationManager`, поэтому DND его не скрывает. Тема берётся из
  `ThemeBackend`.
- `plugin/dist/gui-experimental.cjs` — GUI-плагин OpenCode Desktop: слушает
  `opencode:deep-link`, декодирует server id и вызывает `ctx.tabs.open(...)`,
  поэтому клик открывает именно нужный чат.
- Клик также переключает Hyprland на окно `class:ai.opencode.desktop`; если
  класс окна другой, поправь Lua-фокус в `OpenCodeNotify.qml`.

## Ограничения

- Звук проигрывается через `paplay`; при другом звуковом сервере замени
  команду в `OpenCodeNotify.qml`.
- Фокус окна рассчитан на Hyprland с Lua-конфигом (`hl.get_window` /
  `hl.dsp.focus`). Без этого deep link всё равно откроет чат, но окно может
  остаться на другом рабочем столе.
- Уведомления приходят только пока запущен сервер OpenCode; если сам сервер
  остановлен, завершать задачу некому.
