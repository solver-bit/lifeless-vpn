#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)"
SERP_DIR="${SERP_DIR:-$HOME/.local/share/serpantinum/src/quickshell}"
SERP_ROOT="${SERP_ROOT:-$(dirname "$SERP_DIR")}"
STATE_BASE="${XDG_STATE_HOME:-$HOME/.local/state}"
CONFIG="${CONFIG:-$HOME/.config/serpantinum/settings.json}"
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
backup "$SERP_DIR/widgets/WidgetRegistry.qml"
backup "$SERP_ROOT/scripts/opencode-widget-state.py"
for face in OpenCodeWidgetBase.qml OpenCodeFace.qml OpenCodeFaceCompact.qml OpenCodeFaceOrb.qml OpenCodeFaceConsole.qml qmldir; do
    backup "$SERP_DIR/widgets/faces/opencode/$face"
done
backup "$SERP_DIR/bar/BarModuleRegistry.qml"
backup "$SERP_DIR/guide/bar/BarModulesTab.qml"
backup "$SERP_DIR/guide/bar/modules/BarModulesSettings.qml"
backup "$SERP_DIR/guide/bar/modules/BarOpenCodeCard.qml"
backup "$SERP_DIR/guide/bar/modules/qmldir"
backup "$CONFIG"
for face in OpenCodeBarBase.qml OpenCodeBar.qml OpenCodePill.qml OpenCodeStatus.qml qmldir; do
    backup "$SERP_DIR/bar/faces/opencode/$face"
done
for layout in "$STATE_BASE"/serpantinum/widgets/*/layout.json; do
    backup "$layout"
done

echo "==> files"
install -d -m 0755 "$SERP_DIR/widgets/faces/opencode" "$SERP_ROOT/scripts"
for face in OpenCodeWidgetBase.qml OpenCodeFace.qml OpenCodeFaceCompact.qml OpenCodeFaceOrb.qml OpenCodeFaceConsole.qml qmldir; do
    install -m 0644 "$ROOT/ui/opencode-widget/$face" \
        "$SERP_DIR/widgets/faces/opencode/$face"
done
install -m 0644 "$ROOT/ui/opencode-widget/opencode.png" \
    "$SERP_DIR/widgets/faces/opencode/opencode.png"
install -m 0755 "$ROOT/ui/opencode-widget/opencode-widget-state.py" \
    "$SERP_ROOT/scripts/opencode-widget-state.py"

# Мини-виджет в баре: диспетчер, два стиля и карточка настроек.
install -d -m 0755 "$SERP_DIR/bar/faces/opencode"
for face in OpenCodeBarBase.qml OpenCodeBar.qml OpenCodePill.qml OpenCodeStatus.qml qmldir; do
    install -m 0644 "$ROOT/ui/opencode-widget/bar/faces/opencode/$face" \
        "$SERP_DIR/bar/faces/opencode/$face"
done
install -m 0644 "$ROOT/ui/opencode-widget/bar/faces/opencode/opencode.png" \
    "$SERP_DIR/bar/faces/opencode/opencode.png"
install -m 0644 "$ROOT/ui/opencode-widget/guide/bar/modules/BarOpenCodeCard.qml" \
    "$SERP_DIR/guide/bar/modules/BarOpenCodeCard.qml"
if ! grep -q '^BarOpenCodeCard ' "$SERP_DIR/guide/bar/modules/qmldir"; then
    printf '\nBarOpenCodeCard 1.0 BarOpenCodeCard.qml\n' >> "$SERP_DIR/guide/bar/modules/qmldir"
fi

echo "==> registry"
python3 - "$SERP_DIR" <<'PY'
import re
import sys
from pathlib import Path

path = Path(sys.argv[1]) / "widgets" / "WidgetRegistry.qml"
s = path.read_text(encoding="utf-8")
entry = '''        "opencode": {
            name: "OpenCode",
            icon: String.fromCodePoint(0xF120),
            category: "info",
            defaultWidth: 300,
            defaultHeight: 190,
            defaultVariant: "card",
            variants: {
                "card": { file: "faces/opencode/OpenCodeFace.qml", icon: "1", label: "Карточка" },
                "compact": { file: "faces/opencode/OpenCodeFaceCompact.qml", icon: "2", label: "Компакт" },
                "orb": { file: "faces/opencode/OpenCodeFaceOrb.qml", icon: "3", label: "Орб" },
                "console": { file: "faces/opencode/OpenCodeFaceConsole.qml", icon: "4", label: "Консоль" }
            }
        },
'''
pattern = re.compile(r'        "opencode": \{.*?\n        \},\n', re.S)
if entry in s:
    print("варианты opencode уже есть в WidgetRegistry")
elif pattern.search(s):
    path.write_text(pattern.sub(entry, s, count=1), encoding="utf-8")
    print("варианты opencode обновлены в WidgetRegistry")
elif '"opencode": {' in s:
    print("opencode есть, но шаблон не совпал — проверь WidgetRegistry вручную", file=sys.stderr)
else:
    marker = '        "vpn": {'
    if marker not in s:
        raise SystemExit("WidgetRegistry: не найден маркер вставки")
    path.write_text(s.replace(marker, entry + marker, 1), encoding="utf-8")
    print("opencode добавлен в WidgetRegistry")
PY

echo "==> bar registry"
python3 - "$SERP_DIR" <<'PY'
import re
import sys
from pathlib import Path

path = Path(sys.argv[1]) / "bar" / "BarModuleRegistry.qml"
s = path.read_text(encoding="utf-8")
entry = '''        "opencode": {
            name: "OpenCode",
            icon: "󰅬",
            defaultVariant: "pill",
            face: "faces/opencode/OpenCodeBar.qml",
            variants: {
                "pill": {
                    id: "pill",
                    name: "Пилюля",
                    desc: "Логотип, точка статуса и число агентов",
                    icon: "󰅬",
                    face: "faces/opencode/OpenCodePill.qml"
                },
                "status": {
                    id: "status",
                    name: "Статус",
                    desc: "Капсула с названием, статусом и числом агентов",
                    icon: "󰅬",
                    face: "faces/opencode/OpenCodeStatus.qml"
                }
            }
        },
'''
changed = False
pattern = re.compile(r'        "opencode": \{.*?\n        \},\n', re.S)
if entry in s:
    print("opencode уже есть в BarModuleRegistry")
elif pattern.search(s):
    s = pattern.sub(entry, s, count=1)
    changed = True
    print("opencode обновлён в BarModuleRegistry")
elif '"opencode": {' in s:
    print("opencode есть, но шаблон не совпал — проверь BarModuleRegistry вручную", file=sys.stderr)
else:
    marker = '        "wifi": {'
    if marker not in s:
        raise SystemExit("BarModuleRegistry: не найден маркер вставки")
    s = s.replace(marker, entry + marker, 1)
    changed = True
    print("opencode добавлен в BarModuleRegistry")

old = '''        if (norm === "vpn") {
            if (bs.vpnStyle) return bs.vpnStyle;
            return "pill";
        }
'''
new = old + '''
        if (norm === "opencode") {
            if (bs.opencodeStyle) return bs.opencodeStyle;
            return "pill";
        }
'''
if 'if (norm === "opencode")' not in s:
    if old in s:
        s = s.replace(old, new, 1)
        changed = True
        print("стиль opencode добавлен в getModuleVariant")
    else:
        print("getModuleVariant: шаблон vpn не найден, стиль opencode не добавлен", file=sys.stderr)

if changed:
    path.write_text(s, encoding="utf-8")
PY

echo "==> bar settings"
python3 - "$SERP_DIR" <<'PY'
import sys
from pathlib import Path

path = Path(sys.argv[1]) / "guide" / "bar" / "modules" / "BarModulesSettings.qml"
s = path.read_text(encoding="utf-8")
changed = False

if "readonly property var opencodeStyles:" not in s:
    marker = '    readonly property var vpnStyles: BarModuleRegistry.variantList("vpn")'
    if marker in s:
        s = s.replace(marker, marker + '\n    readonly property var opencodeStyles: BarModuleRegistry.variantList("opencode")', 1)
        changed = True
        print("opencodeStyles добавлен")
    else:
        print("opencodeStyles: маркер vpnStyles не найден", file=sys.stderr)

if "property string opencodeStyle:" not in s:
    marker = '''    property string vpnStyle: {
        let bs = Config.getSetting("bar", {});
        if (bs && bs.vpnStyle) return bs.vpnStyle;
        return "pill";
    }
'''
    addition = '''
    property string opencodeStyle: {
        let bs = Config.getSetting("bar", {});
        if (bs && bs.opencodeStyle) return bs.opencodeStyle;
        return "pill";
    }
'''
    if marker in s:
        s = s.replace(marker, marker + addition, 1)
        changed = True
        print("opencodeStyle добавлен")
    else:
        print("opencodeStyle: маркер vpnStyle не найден", file=sys.stderr)

if "function setOpencodeStyle(" not in s:
    marker = '''    function setVpnStyle(styleName) {
        barModulesRoot.vpnStyle = styleName;
        let current = Config.getSetting("bar", {});
        current.vpnStyle = styleName;
        Config.setSetting("bar", current);
    }
'''
    addition = '''
    function setOpencodeStyle(styleName) {
        barModulesRoot.opencodeStyle = styleName;
        let current = Config.getSetting("bar", {});
        current.opencodeStyle = styleName;
        Config.setSetting("bar", current);
    }
'''
    if marker in s:
        s = s.replace(marker, marker + addition, 1)
        changed = True
        print("setOpencodeStyle добавлен")
    else:
        print("setOpencodeStyle: маркер setVpnStyle не найден", file=sys.stderr)

if changed:
    path.write_text(s, encoding="utf-8")
PY

echo "==> bar modules tab"
python3 - "$SERP_DIR" <<'PY'
import sys
from pathlib import Path

path = Path(sys.argv[1]) / "guide" / "bar" / "BarModulesTab.qml"
s = path.read_text(encoding="utf-8")
if "BarOpenCodeCard" in s:
    print("BarOpenCodeCard уже есть")
else:
    marker = '''            Loader {
                Layout.fillWidth: true
                active: true
                sourceComponent: BarVpnCard { tab: barModulesRoot }
            }
'''
    addition = '''
            Loader {
                Layout.fillWidth: true
                active: true
                sourceComponent: BarOpenCodeCard { tab: barModulesRoot }
            }
'''
    if marker in s:
        path.write_text(s.replace(marker, marker + addition, 1), encoding="utf-8")
        print("BarOpenCodeCard добавлен")
    else:
        print("BarModulesTab: маркер BarVpnCard не найден", file=sys.stderr)
PY

echo "==> bar layout"
python3 - "$CONFIG" <<'PY'
import json
import sys
from pathlib import Path

path = Path(sys.argv[1]).expanduser()
if not path.exists():
    print(f"bar layout: нет {path}", file=sys.stderr)
    raise SystemExit(0)
data = json.loads(path.read_text(encoding="utf-8"))
bar = data.setdefault("bar", {})
modules = bar.setdefault("modules", {})

def flatten(items):
    out = []
    for item in items if isinstance(items, list) else []:
        if isinstance(item, list):
            out.extend(flatten(item))
        else:
            out.append(item)
    return out

def has_opencode():
    return any(item == "opencode" for group in modules.values() if isinstance(group, list) for item in flatten(group))

if has_opencode():
    print("opencode уже есть в bar.modules")
else:
    left = modules.get("left")
    if not isinstance(left, list):
        left = []
        modules["left"] = left
    if "vpn" in left:
        left.insert(left.index("vpn") + 1, "opencode")
    else:
        left.append("opencode")
    path.write_text(json.dumps(data, indent=4, ensure_ascii=False) + "\n", encoding="utf-8")
    print("opencode добавлен в bar.modules.left после vpn")
PY

echo "==> reload"
if qs -p "$SERP_DIR/Shell.qml" ipc call main forceReload >/dev/null 2>&1; then
    echo "Serpantinum reloaded"
else
    echo "Автоreload не сработал — перезапусти Serpantinum вручную" >&2
fi
sleep 1

echo "==> layout"
python3 - "$STATE_BASE" <<'PY'
import json
import os
import random
import subprocess
import sys
import time
from pathlib import Path

state_base = Path(sys.argv[1]).expanduser()
widgets_root = state_base / "serpantinum" / "widgets"

monitor = ""
screen_w = 1920
screen_h = 1080
try:
    raw = subprocess.run(["hyprctl", "monitors", "-j"], capture_output=True, text=True, timeout=3).stdout
    monitors = json.loads(raw)
    if isinstance(monitors, list) and monitors:
        first = monitors[0]
        monitor = str(first.get("name") or "")
        scale = float(first.get("scale") or 1) or 1.0
        screen_w = int(round(float(first.get("width") or 1920) / scale))
        screen_h = int(round(float(first.get("height") or 1080) / scale))
except Exception:
    pass

layout_dir = widgets_root / monitor if monitor else None
if layout_dir is None or not layout_dir.is_dir():
    candidates = sorted(p for p in widgets_root.glob("*/layout.json")) if widgets_root.is_dir() else []
    if candidates:
        layout_dir = candidates[0].parent
    elif monitor:
        layout_dir = widgets_root / monitor
    else:
        layout_dir = widgets_root / "default"
layout_dir.mkdir(parents=True, exist_ok=True)
layout_path = layout_dir / "layout.json"

data = []
if layout_path.exists():
    try:
        parsed = json.loads(layout_path.read_text(encoding="utf-8"))
        if isinstance(parsed, list):
            data = parsed
    except Exception:
        pass

if any(isinstance(item, dict) and (item.get("type") == "opencode" or item.get("wType") == "opencode") for item in data):
    print(f"виджет OpenCode уже есть в {layout_path}")
    raise SystemExit(0)

w, h = 240, 170
margin = 20
gap = 18
x = max(margin, screen_w - w - margin)
y = 320

def rect(item):
    try:
        ix = float(item.get("wX", item.get("x", 0)))
        iy = float(item.get("wY", item.get("y", 0)))
        iw = float(item.get("wWidth", item.get("w", 0)))
        ih = float(item.get("wHeight", item.get("h", 0)))
        return ix, iy, iw, ih
    except Exception:
        return None

def overlaps(candidate):
    cx, cy, cw, ch = candidate
    for item in data:
        if not isinstance(item, dict):
            continue
        r = rect(item)
        if r is None:
            continue
        ix, iy, iw, ih = r
        if ix < cx + cw + margin and ix + iw + margin > cx and iy < cy + ch + margin and iy + ih + margin > cy:
            return True
    return False

for _ in range(30):
    if not overlaps((x, y, w, h)):
        break
    bottoms = [rect(item)[1] + rect(item)[3] for item in data if isinstance(item, dict) and rect(item)]
    y = max(bottoms, default=y) + gap

widget = {
    "type": "opencode",
    "wType": "opencode",
    "wVariant": "card",
    "wX": x,
    "wY": y,
    "wWidth": w,
    "wHeight": h,
    "wOpacity": 1,
    "wRotation": 0,
    "wImagePath": "",
    "imagePath": "",
    "wId": f"w_{int(time.time() * 1000)}_{random.randint(100, 999)}",
    "stretchWidth": False,
    "stretchHeight": False,
}
data.append(widget)
layout_path.write_text(json.dumps(data, ensure_ascii=False, indent=4) + "\n", encoding="utf-8")
print(f"виджет OpenCode добавлен в {layout_path} ({x},{y} {w}x{h})")
PY

if qs -p "$SERP_DIR/Shell.qml" ipc call main forceReload >/dev/null 2>&1; then
    sleep 1
fi

echo
echo "Готово. Desktop-виджет OpenCode — справа, мини-виджет — в баре после VPN."
echo "Проверка: python3 $SERP_ROOT/scripts/opencode-widget-state.py"
echo "Стиль бара: bar.opencodeStyle = pill | status"
echo "Бэкапы:     *.bak.lifeless.$STAMP"
