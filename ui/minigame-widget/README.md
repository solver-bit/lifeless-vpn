# Мини-игра в баре Serpantinum

Компактный поповер в баре: сначала выбор игры, **«Змейка»** стоит первой и
помечена как приоритетная, ниже — **«Башня»**. Можно занять паузу, пока
OpenCode думает.

Превью: `preview.png` (выбор / змейка / башня).

## Экран выбора

- **Змейка** — первый и приоритетный вариант. Классика на сетке 16×16:
  стрелки, WASD, свайп по полю или D-pad.
- **Башня** — блок ходит над башней, клик или **ПОСТАВИТЬ** ставит его.
  Точное попадание даёт бонус и вспышку **ИДЕАЛЬНО**.
- Закрыть — **×**, `Esc` или повторный клик по иконке в баре.
- Из игры — **‹** в шапке возвращает к выбору.

Рекорды сохраняются отдельно:

- `~/.local/state/serpantinum/minigame/snake.json`
- `~/.local/state/serpantinum/minigame/state.json`

## Установка

```bash
bash ui/minigame-widget/install.sh
```

Скрипт:

- копирует `StackFace.qml`, `MinigameRoot.qml`, `GameChooser.qml`,
  `SnakeGame.qml` и `StackGame.qml` в `bar/faces/minigame/`;
- добавляет тип `minigame` в `BarModuleRegistry.qml`;
- добавляет `minigame` в `bar.modules.right` после `opencode`;
- убирает старый модуль `rattle`, если он остался;
- перезагружает Serpantinum через `qs ... ipc call main forceReload`.

## IPC

```bash
SERP=~/.local/share/serpantinum/src/quickshell
qs -p "$SERP/Shell.qml" ipc call minigame open
qs -p "$SERP/Shell.qml" ipc call minigame snake
qs -p "$SERP/Shell.qml" ipc call minigame tower
qs -p "$SERP/Shell.qml" ipc call minigame back
qs -p "$SERP/Shell.qml" ipc call minigame drop     # для «Башни»
qs -p "$SERP/Shell.qml" ipc call minigame reset
qs -p "$SERP/Shell.qml" ipc call minigame close
```

`drop`/`reset` работают с активной игрой; `back` возвращает к выбору.

## Файлы

- `bar/faces/minigame/StackFace.qml` — иконка в баре и `PopupWindow`.
- `bar/faces/minigame/MinigameRoot.qml` — переключение выбора и игр.
- `bar/faces/minigame/GameChooser.qml` — экран выбора.
- `bar/faces/minigame/SnakeGame.qml` — змейка.
- `bar/faces/minigame/StackGame.qml` — башня.
- `bar/faces/minigame/qmldir` — типы для QML.
