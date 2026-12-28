#!/usr/bin/env bash
set -euo pipefail

SRC="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
PLUGIN_HOME="${PLUGIN_HOME:-$HOME/.config/opencode/plugins}"
PLUGIN_DIR="$PLUGIN_HOME/opencode-lifeless"
OPENCODE_CONFIG="${OPENCODE_CONFIG:-$HOME/.config/opencode/opencode.json}"
STAMP="$(date +%Y%m%d-%H%M%S)"

if [[ ! -f "$SRC/src/index.ts" || ! -f "$SRC/src/lifeless.ts" ]]; then
    echo "Не найден исходник плагина рядом с $SRC" >&2
    exit 1
fi

backup() {
    local file="$1"
    [[ -f "$file" ]] || return 0
    cp -a "$file" "$file.bak.lifeless.$STAMP"
}

echo "==> plugin files"
install -d -m 0755 "$PLUGIN_DIR/src" "$PLUGIN_DIR/dist"
install -m 0644 "$SRC/package.json" "$PLUGIN_DIR/package.json"
install -m 0644 "$SRC/README.md" "$PLUGIN_DIR/README.md"
for image in preview.png cava-dock.png cava-header.png cava-settings.png; do
    if [[ -f "$SRC/$image" ]]; then
        install -m 0644 "$SRC/$image" "$PLUGIN_DIR/$image"
    fi
done
install -m 0644 "$SRC"/src/*.ts "$PLUGIN_DIR/src/"
if [[ -f "$SRC/dist/gui-experimental.cjs" ]]; then
    install -m 0644 "$SRC/dist/gui-experimental.cjs" "$PLUGIN_DIR/dist/gui-experimental.cjs"
else
    echo "Внимание: нет dist/gui-experimental.cjs; GUI не загрузится." >&2
    echo "Собери его: (cd $SRC && npm install && npm run build)" >&2
fi

echo "==> @opencode/plugin runtime"
install -d -m 0755 "$PLUGIN_DIR/node_modules"
linked=""
for candidate in \
    "$PLUGIN_HOME/agent-tree/node_modules/@opencode" \
    "$PLUGIN_HOME/opencode-notify/node_modules/@opencode" \
    "$PLUGIN_HOME/lifeless-analytics/node_modules/@opencode"
do
    if [[ -d "$candidate" ]]; then
        rel="$(python3 - "$PLUGIN_DIR/node_modules" "$candidate" <<'PY'
import os, sys
print(os.path.relpath(sys.argv[2], sys.argv[1]))
PY
)"
        ln -sfn "$rel" "$PLUGIN_DIR/node_modules/@opencode"
        linked="$candidate"
        break
    fi
done
if [[ -n "$linked" ]]; then
    echo "node_modules/@opencode -> $linked"
else
    echo "Внимание: не найден @opencode/plugin у соседних плагинов." >&2
    echo "OpenCode обычно предоставляет его сам; если плагин не загрузится —" >&2
    echo "выполни 'npm install' в $PLUGIN_DIR." >&2
fi

echo "==> opencode.json"
if [[ ! -f "$OPENCODE_CONFIG" ]]; then
    mkdir -p "$(dirname -- "$OPENCODE_CONFIG")"
fi
backup "$OPENCODE_CONFIG"

python3 - "$OPENCODE_CONFIG" "$PLUGIN_DIR" <<'PY'
from pathlib import Path
import json
import os
import sys

config = Path(sys.argv[1])
plugin_dir = sys.argv[2]

if config.exists() and config.read_text().strip():
    try:
        data = json.loads(config.read_text())
    except json.JSONDecodeError as error:
        raise SystemExit(f"{config}: не JSON ({error}); добавь плагин вручную")
    if not isinstance(data, dict):
        raise SystemExit(f"{config}: корень должен быть объектом")
else:
    data = {"$schema": "https://opencode.ai/config.json"}

plugins = data.setdefault("plugins", [])
if not isinstance(plugins, list):
    raise SystemExit(f"{config}: plugins должен быть массивом")

def package_of(item):
    if isinstance(item, str):
        return item
    if isinstance(item, dict):
        return item.get("package")
    return None

existing = next((item for item in plugins if package_of(item) == plugin_dir), None)
if existing is None:
    plugins.append({"package": plugin_dir, "options": {"allowControl": False}})
    print("плагин добавлен (allowControl=false)")
elif isinstance(existing, dict):
    options = existing.setdefault("options", {})
    if not isinstance(options, dict):
        raise SystemExit("options плагина должен быть объектом")
    options.setdefault("allowControl", False)
    print("плагин уже подключён; options сохранены")
else:
    print("плагин уже подключён строкой; options не менялись")

mode = None
if config.exists():
    mode = config.stat().st_mode & 0o777
config.write_text(json.dumps(data, ensure_ascii=False, indent=2) + "\n")
if mode is not None:
    os.chmod(config, mode)
PY

echo
echo "Готово."
echo "Плагин:  $PLUGIN_DIR"
echo "Конфиг:  $OPENCODE_CONFIG"
echo "Дальше:  сохрани конфиг или выполни /reload в OpenCode."
echo "Проверка в чате: 'покажи статус Lifeless' или /lifeless"
echo "Панель:  /vpn, пункт VPN в меню + или пилюля VPN в titlebar."
echo "Если панель не появилась после первой установки — перезапусти OpenCode Desktop один раз."
echo "Управление (start/stop/TUN) включается options.allowControl=true."
