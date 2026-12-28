#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)"
SERP_DIR="${SERP_DIR:-$HOME/.local/share/serpantinum/src/quickshell}"
SERP_ROOT="${SERP_ROOT:-$(dirname "$SERP_DIR")}"
CONFIG="${CONFIG:-$HOME/.config/serpantinum/settings.json}"
STATE_BASE="${XDG_STATE_HOME:-$HOME/.local/state}"
STAMP="$(date +%Y%m%d-%H%M%S)"

if [[ ! -f "$SERP_DIR/Shell.qml" ]]; then
    echo "Не найден Serpantinum: $SERP_DIR/Shell.qml" >&2
    echo "Укажи SERP_DIR=/path/to/serpantinum/src/quickshell" >&2
    exit 1
fi

backup() {
    local f="$1"
    [[ -f "$f" ]] || return 0
    cp -a "$f" "$f.bak.lifeless.$STAMP"
}

echo "==> backups ($STAMP)"
backup "$SERP_DIR/bar/BarModuleRegistry.qml"
backup "$CONFIG"
for face in StackFace.qml StackGame.qml SnakeGame.qml GameChooser.qml MinigameRoot.qml qmldir; do
    backup "$SERP_DIR/bar/faces/minigame/$face"
done

echo "==> files"
install -d -m 0755 "$SERP_DIR/bar/faces/minigame"
for face in StackFace.qml StackGame.qml SnakeGame.qml GameChooser.qml MinigameRoot.qml qmldir; do
    install -m 0644 "$ROOT/ui/minigame-widget/bar/faces/minigame/$face" \
        "$SERP_DIR/bar/faces/minigame/$face"
done
install -d -m 0755 "$STATE_BASE/serpantinum/minigame"
if [[ ! -f "$STATE_BASE/serpantinum/minigame/state.json" ]]; then
    printf '{"best":0}\n' > "$STATE_BASE/serpantinum/minigame/state.json"
fi
if [[ ! -f "$STATE_BASE/serpantinum/minigame/snake.json" ]]; then
    printf '{"best":0}\n' > "$STATE_BASE/serpantinum/minigame/snake.json"
fi

# Убираем старую «погремушку», если она успела установиться.
rm -rf "$SERP_DIR/bar/faces/rattle" "$SERP_ROOT/assets/sounds/rattle"

echo "==> bar registry"
python3 - "$SERP_DIR" <<'PY'
import re
import sys
from pathlib import Path

path = Path(sys.argv[1]) / "bar" / "BarModuleRegistry.qml"
s = path.read_text(encoding="utf-8")

old = re.compile(r'        "rattle": \{.*?\n        \},\n', re.S)
if old.search(s):
    s = old.sub("", s, count=1)
    print("rattle удалён из BarModuleRegistry")
    path.write_text(s, encoding="utf-8")

entry = '''        "minigame": {
            name: "Мини-игра",
            icon: "󰊗",
            defaultVariant: "stack",
            face: "faces/minigame/StackFace.qml",
            variants: {
                "stack": {
                    id: "stack",
                    name: "Змейка + Башня",
                    desc: "Выбор мини-игры: змейка или башня",
                    icon: "󰊗",
                    face: "faces/minigame/StackFace.qml"
                }
            }
        },
'''
pattern = re.compile(r'        "minigame": \{.*?\n        \},\n', re.S)
if entry in s:
    print("minigame уже есть в BarModuleRegistry")
elif pattern.search(s):
    s = pattern.sub(entry, s, count=1)
    path.write_text(s, encoding="utf-8")
    print("minigame обновлён в BarModuleRegistry")
elif '"minigame": {' in s:
    print("minigame есть, но шаблон не совпал — проверь BarModuleRegistry", file=sys.stderr)
else:
    marker = '        "wifi": {'
    if marker not in s:
        raise SystemExit("BarModuleRegistry: не найден маркер вставки")
    path.write_text(s.replace(marker, entry + marker, 1), encoding="utf-8")
    print("minigame добавлен в BarModuleRegistry")
PY

echo "==> bar layout"
python3 - "$CONFIG" <<'PY'
import json
import sys
from pathlib import Path

path = Path(sys.argv[1]).expanduser()
if not path.exists():
    print(f"minigame layout: нет {path}", file=sys.stderr)
    raise SystemExit(0)
data = json.loads(path.read_text(encoding="utf-8"))
bar = data.setdefault("bar", {})
modules = bar.setdefault("modules", {})

def scrub(items):
    out = []
    for item in items if isinstance(items, list) else []:
        if isinstance(item, list):
            sub = scrub(item)
            if sub:
                out.append(sub)
        elif item != "rattle":
            out.append(item)
    return out

for key in list(modules.keys()):
    if isinstance(modules[key], list):
        modules[key] = scrub(modules[key])

def flat(items):
    out = []
    for item in items if isinstance(items, list) else []:
        if isinstance(item, list):
            out.extend(flat(item))
        else:
            out.append(item)
    return out

if any("minigame" in flat(group) for group in modules.values() if isinstance(group, list)):
    print("minigame уже есть в bar.modules")
else:
    right = modules.get("right")
    if not isinstance(right, list):
        right = []
        modules["right"] = right
    if "opencode" in right:
        right.insert(right.index("opencode") + 1, "minigame")
    elif "tray" in right:
        right.insert(right.index("tray"), "minigame")
    else:
        right.append("minigame")
    print("minigame добавлен в bar.modules.right")

path.write_text(json.dumps(data, indent=4, ensure_ascii=False) + "\n", encoding="utf-8")
PY

echo "==> reload"
if qs -p "$SERP_DIR/Shell.qml" ipc call main forceReload >/dev/null 2>&1; then
    echo "Serpantinum reloaded"
else
    echo "Автоreload не сработал — перезапусти Serpantinum вручную" >&2
fi

echo
echo "Готово. Мини-игра с выбором «Змейка / Башня» должна появиться в баре справа."
echo "Проверка: qs -p \"$SERP_DIR/Shell.qml\" ipc call minigame open"
echo "Бэкапы: *.bak.lifeless.$STAMP"
