#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)"
SERP_DIR="${SERP_DIR:-$HOME/.local/share/serpantinum/src/quickshell}"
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
backup "$SERP_DIR/bar/BarModuleRegistry.qml"
backup "$SERP_DIR/WindowRegistry.js"
backup "$SERP_DIR/bar/BarModule.qml"
backup "$SERP_DIR/bar/TopBar.qml"
backup "$SERP_DIR/widgets/WidgetRegistry.qml"
backup "$SERP_DIR/widgets/redactor/WidgetProxy.qml"
backup "$SERP_DIR/widgets/Widget.qml"
backup "$SERP_DIR/widgets/faces/visualizer/VisualizerFace.qml"
backup "$SERP_DIR/widgets/faces/visualizer/VisualizerFaceContinuous.qml"
backup "$SERP_DIR/bar/faces/vis/VisFace.qml"
backup "$SERP_DIR/widgets/faces/music/MusicFaceRound.qml"
backup "$SERP_DIR/widgets/redactor/WidgetColorPicker.qml"
backup "$SERP_DIR/widgets/faces/clock/ClockFaceAnalog.qml"
backup "$SERP_DIR/widgets/faces/clock/ClockFaceDigital.qml"
backup "$SERP_DIR/widgets/faces/clock/ClockFaceLockscreen.qml"
backup "$SERP_DIR/widgets/faces/clock/ClockFaceMaterial.qml"
backup "$SERP_DIR/widgets/faces/clock/ClockFaceMaterialAnalog.qml"
backup "$SERP_DIR/widgets/faces/clock/ClockFaceMaterialLumen.qml"
backup "$SERP_DIR/widgets/faces/clock/ClockFaceMinimal.qml"
backup "$SERP_DIR/widgets/faces/clock/ClockFaceStretched.qml"
backup "$SERP_DIR/network/NetworkPopup.qml"
backup "$SERP_DIR/network/NetworkControls.qml"
backup "$SERP_DIR/network/NetworkCoreLayer.qml"
backup "$SERP_DIR/network/NetworkCardLayer.qml"
backup "$SERP_DIR/network/qmldir"
backup "$SERP_DIR/guide/bar/modules/BarModulesSettings.qml"
backup "$SERP_DIR/guide/bar/BarModulesTab.qml"
backup "$SERP_DIR/guide/bar/modules/qmldir"
backup "$SERP_DIR/qmldir"
backup "$CONFIG"
if [[ -d "$SERP_DIR/syspanel" ]]; then
    backup "$SERP_DIR/syspanel/qmldir"
    backup "$SERP_DIR/syspanel/SystemPanelQuickActions.qml"
fi

echo "==> files"
install -d -m 0755 "$SERP_DIR/vpn" "$SERP_DIR/bar/faces/vpn"
for f in GlassCard IconButton PowerOrb StatTile Sparkline ProfileRow ToggleRow Segmented VpnState; do
    install -m 0644 "$ROOT/ui/lifeless/$f.qml" "$SERP_DIR/vpn/$f.qml"
done
install -m 0644 "$ROOT/ui/serpantinum/Theme.qml" "$SERP_DIR/vpn/Theme.qml"
install -m 0644 "$ROOT/ui/serpantinum/PowerButton.qml" "$SERP_DIR/vpn/PowerButton.qml"
install -m 0644 "$ROOT/ui/serpantinum/VpnPopup.qml" "$SERP_DIR/vpn/VpnPopup.qml"
# Bar-варианты + desktop-виджеты + карточка редактора.
install -d -m 0755 "$SERP_DIR/bar/faces/vpn" "$SERP_DIR/widgets/faces/vpn" "$SERP_DIR/guide/bar/modules"
for f in "$ROOT/ui/serpantinum/bar/faces/vpn/"*; do
    install -m 0644 "$f" "$SERP_DIR/bar/faces/vpn/$(basename "$f")"
done
for f in "$ROOT/ui/serpantinum/widgets/faces/vpn/"*; do
    install -m 0644 "$f" "$SERP_DIR/widgets/faces/vpn/$(basename "$f")"
done
install -m 0644 "$ROOT/ui/serpantinum/guide/bar/modules/BarVpnCard.qml" \
    "$SERP_DIR/guide/bar/modules/BarVpnCard.qml"

# Круговой color picker для редактора desktop-виджетов.
install -d -m 0755 "$SERP_DIR/widgets/redactor"
install -m 0644 "$ROOT/ui/serpantinum/widgets/redactor/WidgetColorPicker.qml" \
    "$SERP_DIR/widgets/redactor/WidgetColorPicker.qml"

# Системная панель: квадратная quick-action кнопка рядом с night light/wifi/bt.
if [[ -d "$SERP_DIR/syspanel" && -f "$ROOT/ui/serpantinum/lab/SystemPanelVpnAction.qml" ]]; then
    install -m 0644 "$ROOT/ui/serpantinum/lab/SystemPanelVpnAction.qml" \
        "$SERP_DIR/syspanel/SystemPanelVpnAction.qml"
    if ! grep -q '^SystemPanelVpnAction ' "$SERP_DIR/syspanel/qmldir"; then
        printf '\nSystemPanelVpnAction 1.0 SystemPanelVpnAction.qml\n' >> "$SERP_DIR/syspanel/qmldir"
    fi
fi

cat > "$SERP_DIR/vpn/qmldir" <<'EOF'
singleton Theme 1.0 Theme.qml
GlassCard 1.0 GlassCard.qml
IconButton 1.0 IconButton.qml
PowerOrb 1.0 PowerOrb.qml
PowerButton 1.0 PowerButton.qml
StatTile 1.0 StatTile.qml
Sparkline 1.0 Sparkline.qml
ProfileRow 1.0 ProfileRow.qml
ToggleRow 1.0 ToggleRow.qml
Segmented 1.0 Segmented.qml
EOF

echo "==> qmldir singleton"
if ! grep -q '^singleton VpnState ' "$SERP_DIR/qmldir"; then
    printf '\nsingleton VpnState 1.0 vpn/VpnState.qml\n' >> "$SERP_DIR/qmldir"
fi

echo "==> syspanel quick action"
if [[ -d "$SERP_DIR/syspanel" ]]; then
python3 - "$SERP_DIR" <<'PY'
import sys
from pathlib import Path

serp = Path(sys.argv[1])
qml = serp / "syspanel" / "SystemPanelQuickActions.qml"
if qml.exists():
    s = qml.read_text()
    if "SystemPanelVpnAction" not in s:
        idx = s.find("QuickActionBtn {")
        if idx != -1:
            line_start = s.rfind("\n", 0, idx) + 1
            indent = s[line_start:idx]
            block = (
                f"{indent}SystemPanelVpnAction {{\n"
                f"{indent}    id: vpnAction\n"
                f"{indent}    panel: view.panel\n"
                f"{indent}}}\n\n"
            )
            s = s[:line_start] + block + s[line_start:]
            qml.write_text(s)
            print("syspanel: SystemPanelVpnAction добавлен")
        else:
            print("syspanel: QuickActionBtn не найден, пропускаю")
    else:
        print("syspanel: SystemPanelVpnAction уже есть")
PY
fi

echo "==> registry + layout"
python3 - "$SERP_DIR" "$CONFIG" <<'PY'
import json
import sys
from pathlib import Path

serp = Path(sys.argv[1])
config = Path(sys.argv[2])

registry = serp / "bar" / "BarModuleRegistry.qml"
s = registry.read_text()
if '"vpn": {' not in s:
    entry = '''        "vpn": {
            name: "VPN",
            icon: "󰖂",
            defaultVariant: "button",
            face: "faces/vpn/VpnFace.qml",
            variants: {
                "button": {
                    id: "button",
                    name: "VPN",
                    desc: "Lifeless tunnel status and controls",
                    icon: "󰖂",
                    face: "faces/vpn/VpnFace.qml"
                }
            }
        },
'''
    marker = '        "wifi": {'
    if marker not in s:
        raise SystemExit("BarModuleRegistry: marker not found")
    s = s.replace(marker, entry + marker, 1)
    registry.write_text(s)

window = serp / "WindowRegistry.js"
s = window.read_text()
if '"vpn":' not in s:
    entry = '''        "vpn": {
            w: 430, h: 800, comp: "vpn/VpnPopup.qml",
            pos: {
                "top": { anchor: "top-right", mt: 52, mr: 4 },
                "bottom": { anchor: "bottom-right", mb: 52, mr: 4 },
                "left": { anchor: "bottom-left", ml: 52, mb: 4 },
                "right": { anchor: "bottom-right", mr: 52, mb: 4 }
            }
        },
'''
    marker = '        "network": {'
    if marker not in s:
        raise SystemExit("WindowRegistry: marker not found")
    s = s.replace(marker, entry + marker, 1)
    window.write_text(s)

if config.exists():
    data = json.loads(config.read_text())
    bar = data.setdefault("bar", {})
    modules = bar.setdefault("modules", {})
    left = modules.setdefault("left", [])
    center = modules.setdefault("center", [])
    right = modules.setdefault("right", [])

    def has_vpn(lst):
        for item in lst:
            if isinstance(item, list):
                if "vpn" in item:
                    return True
            elif item == "vpn":
                return True
        return False

    def remove_vpn(lst):
        out = []
        for item in lst:
            if isinstance(item, list):
                sub = [x for x in item if x != "vpn"]
                if sub:
                    out.append(sub)
            elif item != "vpn":
                out.append(item)
        return out

    new_center = center
    if has_vpn(left):
        new_right = remove_vpn(right)
        new_center = remove_vpn(center)
    elif has_vpn(center):
        new_right = remove_vpn(right)
    elif not has_vpn(right):
        new_right = ["vpn"] + right
    else:
        new_right = right

    if new_right != right or new_center != center:
        modules["right"] = new_right
        modules["center"] = new_center
        config.write_text(json.dumps(data, indent=4, ensure_ascii=False) + "\n")
else:
    print(f"warning: {config} not found, bar entry not added")

# Late-loading faces in this Serpantinum version don't become visible if
# isFaceVisible flips after BarModule's first layout pass.
bar_module = serp / "bar" / "BarModule.qml"
s = bar_module.read_text()
old = "readonly property bool effectiveVisible: moduleActive && isFaceVisible && (isVertical ? targetHeight : targetWidth) > 0"
new = "readonly property bool effectiveVisible: moduleActive && (isFaceVisible || moduleId === \"vpn\") && (isVertical ? targetHeight : targetWidth) > 0"
if old in s:
    bar_module.write_text(s.replace(old, new, 1))

# Give the late-loading vpn module a stable width before its face exists,
# otherwise TopBar lays out tray/wifi/bat without it and the pill overlaps.
s = bar_module.read_text()
old_tw = "property real targetWidth: isVertical ? width : effectiveTargetLength"
new_tw = 'property real targetWidth: isVertical ? width : (moduleId === "vpn" ? s(36) : effectiveTargetLength)'
if old_tw in s:
    bar_module.write_text(s.replace(old_tw, new_tw, 1))

# Expose vpn width to TopBar's layout and give it a default slot, otherwise
# the new module has no position before its face finishes loading.
topbar = serp / "bar" / "TopBar.qml"
s = topbar.read_text()
if "readonly property var vpnWidget" not in s:
    s = s.replace(
        '    readonly property var batWidget: getModuleItem("bat")',
        '    readonly property var batWidget: getModuleItem("bat")\n    readonly property var vpnWidget: getModuleItem("vpn")',
        1,
    )
if "property real wVpn:" not in s:
    s = s.replace(
        "    property real wBat: (isModuleActive(\"bat\") && batWidget) ? (batWidget.targetWidth !== undefined ? batWidget.targetWidth : batWidget.width) : 0",
        "    property real wBat: (isModuleActive(\"bat\") && batWidget) ? (batWidget.targetWidth !== undefined ? batWidget.targetWidth : batWidget.width) : 0\n    property real wVpn: (isModuleActive(\"vpn\") && vpnWidget) ? (vpnWidget.targetWidth !== undefined ? vpnWidget.targetWidth : vpnWidget.width) : 0",
        1,
    )
if 'if (norm === "vpn") return wVpn;' not in s:
    s = s.replace(
        '        if (norm === "bat") return wBat;',
        '        if (norm === "bat") return wBat;\n        if (norm === "vpn") return wVpn;',
        1,
    )
s = s.replace(
    '"right": ["tray", "sysmon", "kb", "wifi", "bt", "vol", "bat"]',
    '"right": ["vpn", "tray", "sysmon", "kb", "wifi", "bt", "vol", "bat"]',
    1,
)
topbar.write_text(s)
PY

echo "==> vpn registry/widgets"
python3 "$ROOT/ui/serpantinum/patch_network.py" "$SERP_DIR"
python3 "$ROOT/ui/serpantinum/patch_widgets.py" "$SERP_DIR" "$CONFIG"
python3 "$ROOT/ui/serpantinum/patch_widget_colors.py" "$SERP_DIR"
python3 "$ROOT/ui/serpantinum/patch_vis_equalizer.py" "$SERP_DIR"

echo "==> reload"
if [[ "${RELOAD:-1}" == "1" ]]; then
    if qs -p "$SERP_DIR/Shell.qml" ipc call main forceReload >/dev/null 2>&1; then
        echo "Serpantinum reloaded"
    else
        echo "Автоreload не сработал. Перезапусти Serpantinum: serpantinumd restart"
    fi
fi

echo
echo "Готово. В баре должен появиться щит VPN."
echo "Проверка:  qs -p \"$SERP_DIR/Shell.qml\" ipc call main forceReload"
echo "Бэкапы:    *.bak.lifeless.$STAMP"
