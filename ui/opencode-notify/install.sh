#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)"
SERP_DIR="${SERP_DIR:-$HOME/.local/share/serpantinum/src/quickshell}"
OPENCODE_CONFIG="${OPENCODE_CONFIG:-$HOME/.config/opencode/opencode.json}"
PLUGIN_HOME="${PLUGIN_HOME:-$HOME/.config/opencode/plugins}"
PLUGIN_DIR="$PLUGIN_HOME/opencode-notify"
QS_BIN="${QS_BIN:-/usr/bin/qs}"
STAMP="$(date +%Y%m%d-%H%M%S)"

backup() {
    local f="$1"
    [[ -f "$f" ]] || return 0
    cp -a "$f" "$f.bak.lifeless.$STAMP"
}

if [[ ! -f "$SERP_DIR/Shell.qml" ]]; then
    echo "Не найден Serpantinum: $SERP_DIR/Shell.qml" >&2
    exit 1
fi
if [[ ! -x "$QS_BIN" ]]; then
    echo "Не найден qs: $QS_BIN" >&2
    exit 1
fi

echo "==> backups ($STAMP)"
backup "$SERP_DIR/Shell.qml"
backup "$SERP_DIR/qmldir"
backup "$OPENCODE_CONFIG"

echo "==> notification window"
install -d -m 0755 "$SERP_DIR/opencode-notify"
install -m 0644 "$ROOT/ui/opencode-notify/OpenCodeNotify.qml" "$SERP_DIR/OpenCodeNotify.qml"
install -m 0644 "$ROOT/ui/opencode-notify/opencode.png" "$SERP_DIR/opencode-notify/opencode.png"

python3 - "$SERP_DIR/Shell.qml" "$SERP_DIR/qmldir" <<'PY'
from pathlib import Path
import sys

shell = Path(sys.argv[1])
qmldir = Path(sys.argv[2])

s = shell.read_text()
if "\n    OpenCodeNotify {}\n" not in s:
    if "\n    Main {}\n" not in s:
        raise SystemExit("Shell.qml: не найден Main {}")
    s = s.replace("\n    Main {}\n", "\n    Main {}\n    OpenCodeNotify {}\n", 1)
    shell.write_text(s)
    print("Shell.qml: OpenCodeNotify добавлен")
else:
    print("Shell.qml: уже пропатчен")

q = qmldir.read_text()
if "\nOpenCodeNotify 1.0 OpenCodeNotify.qml\n" not in q:
    if "\nMain 1.0 Main.qml\n" not in q:
        raise SystemExit("qmldir: не найден Main")
    q = q.replace("\nMain 1.0 Main.qml\n", "\nMain 1.0 Main.qml\nOpenCodeNotify 1.0 OpenCodeNotify.qml\n", 1)
    qmldir.write_text(q)
    print("qmldir: OpenCodeNotify добавлен")
else:
    print("qmldir: уже пропатчен")
PY

echo "==> opencode plugin"
install -d -m 0755 "$PLUGIN_DIR/src" "$PLUGIN_DIR/dist" "$PLUGIN_DIR/node_modules"
install -m 0644 "$ROOT/ui/opencode-notify/plugin/package.json" "$PLUGIN_DIR/package.json"
install -m 0644 "$ROOT/ui/opencode-notify/plugin/src/index.ts" "$PLUGIN_DIR/src/index.ts"
install -m 0644 "$ROOT/ui/opencode-notify/plugin/dist/gui-experimental.cjs" "$PLUGIN_DIR/dist/gui-experimental.cjs"

AGENT_TREE_MODULES="$PLUGIN_HOME/agent-tree/node_modules/@opencode"
if [[ -d "$AGENT_TREE_MODULES" ]]; then
    ln -sfn ../../agent-tree/node_modules/@opencode "$PLUGIN_DIR/node_modules/@opencode"
    echo "node_modules/@opencode -> agent-tree"
else
    echo "Внимание: не найден $AGENT_TREE_MODULES; @opencode/plugin должен быть доступен серверу" >&2
fi

python3 - "$OPENCODE_CONFIG" "$PLUGIN_DIR" "$SERP_DIR/Shell.qml" "$QS_BIN" <<'PY'
from pathlib import Path
import json
import sys

config = Path(sys.argv[1])
plugin_dir = sys.argv[2]
shell = sys.argv[3]
qs = sys.argv[4]

data = json.loads(config.read_text())
plugins = data.setdefault("plugins", [])
if not isinstance(plugins, list):
    raise SystemExit("opencode.json: plugins должен быть массивом")

def package_of(item):
    if isinstance(item, str):
        return item
    if isinstance(item, dict):
        return item.get("package")
    return None

if any(package_of(item) == plugin_dir for item in plugins):
    print("opencode.json: плагин уже подключён")
else:
    plugins.append({
        "package": plugin_dir,
        "options": {
            "shell": shell,
            "qs": qs,
        },
    })
    config.write_text(json.dumps(data, ensure_ascii=False, indent=2) + "\n")
    print("opencode.json: плагин добавлен")
PY

echo "==> reload Serpantinum"
if "$QS_BIN" -p "$SERP_DIR/Shell.qml" ipc call main forceReload >/dev/null 2>&1; then
    echo "Serpantinum reloaded"
else
    echo "Автоreload не сработал. Перезапусти Serpantinum." >&2
fi

echo
echo "Готово. Уведомление: $SERP_DIR/OpenCodeNotify.qml"
echo "Плагин:        $PLUGIN_DIR"
echo "Проверка:      $QS_BIN -p \"$SERP_DIR/Shell.qml\" ipc call opencode-notify ping"
echo "Конфиг:        $OPENCODE_CONFIG"
echo "Если OpenCode Desktop уже был запущен, перезапусти его один раз — GUI-плагин читается при старте окна."
