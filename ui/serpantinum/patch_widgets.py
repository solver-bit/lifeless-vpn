#!/usr/bin/env python3
"""Идемпотентно встраивает VPN в реестр bar-модулей, редактор и widget registry."""

import re
import sys
from pathlib import Path

SERP = Path(sys.argv[1])
CONFIG = Path(sys.argv[2]) if len(sys.argv) > 2 else Path.home() / ".config/serpantinum/settings.json"

BAR_REGISTRY = SERP / "bar" / "BarModuleRegistry.qml"
BAR_MODULE = SERP / "bar" / "BarModule.qml"
BAR_SETTINGS = SERP / "guide" / "bar" / "modules" / "BarModulesSettings.qml"
BAR_TAB = SERP / "guide" / "bar" / "BarModulesTab.qml"
BAR_QLDIR = SERP / "guide" / "bar" / "modules" / "qmldir"
WIDGET_REGISTRY = SERP / "widgets" / "WidgetRegistry.qml"
WIDGET_PROXY = SERP / "widgets" / "redactor" / "WidgetProxy.qml"


def read(path):
    return path.read_text() if path.exists() else ""


def write(path, text):
    path.write_text(text)


def find_object_end(s, brace):
    depth = 0
    in_str = False
    esc = False
    i = brace
    while i < len(s):
        c = s[i]
        if in_str:
            if esc:
                esc = False
            elif c == "\\":
                esc = True
            elif c == '"':
                in_str = False
        else:
            if c == '"':
                in_str = True
            elif c == "{":
                depth += 1
            elif c == "}":
                depth -= 1
                if depth == 0:
                    return i
        i += 1
    return -1


VPN_BAR_ENTRY = '''        "vpn": {
            name: "VPN",
            icon: "󰖂",
            defaultVariant: "pill",
            face: "faces/vpn/VpnFace.qml",
            variants: {
                "pill": {
                    id: "pill",
                    name: "Pill",
                    desc: "Compact shield with status dot",
                    icon: "󰒃",
                    face: "faces/vpn/PillFace.qml"
                },
                "dot": {
                    id: "dot",
                    name: "Dot",
                    desc: "Minimal shield and status dot",
                    icon: "󰒃",
                    face: "faces/vpn/DotFace.qml"
                },
                "status": {
                    id: "status",
                    name: "Status",
                    desc: "Shield with PROTECTED/STANDBY label",
                    icon: "󰒃",
                    face: "faces/vpn/StatusFace.qml"
                },
                "traffic": {
                    id: "traffic",
                    name: "Traffic",
                    desc: "Shield with down/up speed",
                    icon: "󰇚",
                    face: "faces/vpn/TrafficFace.qml"
                },
                "signal": {
                    id: "signal",
                    name: "Signal",
                    desc: "Animated signal ring",
                    icon: "󰒃",
                    face: "faces/vpn/SignalFace.qml"
                },
                "badge": {
                    id: "badge",
                    name: "Badge",
                    desc: "VPN badge with status dot",
                    icon: "󰒃",
                    face: "faces/vpn/BadgeFace.qml"
                }
            }
        }'''

VPN_WIDGET_ENTRY = '''        "vpn": {
            name: "VPN",
            icon: "󰖂",
            category: "system",
            defaultWidth: 320,
            defaultHeight: 190,
            defaultVariant: "card",
            variants: {
                "card": { file: "faces/vpn/VpnWidgetCard.qml", icon: "1", label: "Card" },
                "compact": { file: "faces/vpn/VpnWidgetCompact.qml", icon: "2", label: "Compact" },
                "orb": { file: "faces/vpn/VpnWidgetOrb.qml", icon: "3", label: "Orb" },
                "traffic": { file: "faces/vpn/VpnWidgetTraffic.qml", icon: "4", label: "Traffic" }
            }
        },'''


def patch_bar_registry():
    s = read(BAR_REGISTRY)
    if not s:
        print("bar registry: не найден")
        return
    idx = s.find('"vpn": {')
    if idx != -1:
        brace = s.find("{", idx)
        end = find_object_end(s, brace)
        if end != -1:
            s = s[:idx] + VPN_BAR_ENTRY + s[end + 1:]
            print("bar registry: vpn entry обновлён")
        else:
            print("bar registry: не найден конец vpn entry")
            return
    else:
        marker = '        "wifi": {'
        if marker not in s:
            print("bar registry: marker wifi не найден")
            return
        s = s.replace(marker, VPN_BAR_ENTRY + ",\n\n" + marker, 1)
        print("bar registry: vpn entry добавлен")

    if 'if (norm === "vpn")' not in s:
        m = re.search(r"function getModuleVariant\(moduleId\) \{", s)
        if not m:
            print("bar registry: не найден getModuleVariant")
        else:
            bs = s.find("let bs =", m.end())
            end = s.find(";\n", bs)
            if bs == -1 or end == -1:
                print("bar registry: не найден let bs в getModuleVariant")
            else:
                case = '''        if (norm === "vpn") {
            if (bs.vpnStyle) return bs.vpnStyle;
            return "pill";
        }
'''
                s = s[:end + 2] + case + s[end + 2:]
                print("bar registry: getModuleVariant vpn case добавлен")
    write(BAR_REGISTRY, s)


def patch_bar_module():
    s = read(BAR_MODULE)
    if not s:
        print("bar module: не найден")
        return
    new_line = ('property real targetWidth: isVertical ? width : '
                '(moduleId === "vpn" ? (faceLoader.item ? effectiveTargetLength : s(36)) : effectiveTargetLength)')
    old1 = "property real targetWidth: isVertical ? width : effectiveTargetLength"
    old2 = "property real targetWidth: isVertical ? width : (moduleId === \"vpn\" ? s(36) : effectiveTargetLength)"
    if new_line in s:
        print("bar module: dynamic vpn width уже есть")
        return
    if old2 in s:
        s = s.replace(old2, new_line, 1)
    elif old1 in s:
        s = s.replace(old1, new_line, 1)
    else:
        print("bar module: targetWidth marker не найден")
        return
    write(BAR_MODULE, s)
    print("bar module: dynamic vpn width обновлён")


def patch_bar_settings():
    s = read(BAR_SETTINGS)
    if not s:
        print("bar settings: не найден")
        return
    if "readonly property var vpnStyles" not in s:
        marker = '    readonly property var kbStyles: BarModuleRegistry.variantList("kb")'
        if marker in s:
            s = s.replace(marker, marker + '\n    readonly property var vpnStyles: BarModuleRegistry.variantList("vpn")', 1)
            print("bar settings: vpnStyles добавлен")
        else:
            print("bar settings: marker kbStyles не найден")

    if "property string vpnStyle:" not in s:
        marker = '''    property string kbStyle: {
        let bs = Config.getSetting("bar", {});
        if (bs && bs.kbStyle) return bs.kbStyle;
        return "button";
    }'''
        block = marker + '''

    property string vpnStyle: {
        let bs = Config.getSetting("bar", {});
        if (bs && bs.vpnStyle) return bs.vpnStyle;
        return "pill";
    }

    property bool vpnShowLabel: {
        let bs = Config.getSetting("bar", {});
        return !(bs && bs.vpnShowLabel === false);
    }

    property bool vpnShowSpeed: {
        let bs = Config.getSetting("bar", {});
        return !(bs && bs.vpnShowSpeed === false);
    }

    property bool vpnShowPing: {
        let bs = Config.getSetting("bar", {});
        return !(bs && bs.vpnShowPing === false);
    }'''
        if marker in s:
            s = s.replace(marker, block, 1)
            print("bar settings: vpnStyle/toggles добавлены")
        else:
            print("bar settings: marker kbStyle не найден")

    if "barModulesRoot.vpnStyle =" not in s:
        m = re.search(r"function syncSettings\(\) \{\s*\n\s*let bs = Config\.getSetting\(\"bar\", \{\}\);\n", s)
        if m:
            init = '''        barModulesRoot.vpnStyle = (bs && bs.vpnStyle) ? bs.vpnStyle : "pill";
        barModulesRoot.vpnShowLabel = !(bs && bs.vpnShowLabel === false);
        barModulesRoot.vpnShowSpeed = !(bs && bs.vpnShowSpeed === false);
        barModulesRoot.vpnShowPing = !(bs && bs.vpnShowPing === false);
'''
            s = s[:m.end()] + init + s[m.end():]
            print("bar settings: syncSettings vpn init добавлен")
        else:
            print("bar settings: syncSettings marker не найден")

    if "function setVpnStyle" not in s:
        marker = '''    Connections {
        target: Config'''
        setters = '''    function setVpnStyle(styleName) {
        barModulesRoot.vpnStyle = styleName;
        let current = Config.getSetting("bar", {});
        current.vpnStyle = styleName;
        Config.setSetting("bar", current);
    }

    function setVpnShowLabel(val) {
        barModulesRoot.vpnShowLabel = val;
        let current = Config.getSetting("bar", {});
        current.vpnShowLabel = val;
        Config.setSetting("bar", current);
    }

    function setVpnShowSpeed(val) {
        barModulesRoot.vpnShowSpeed = val;
        let current = Config.getSetting("bar", {});
        current.vpnShowSpeed = val;
        Config.setSetting("bar", current);
    }

    function setVpnShowPing(val) {
        barModulesRoot.vpnShowPing = val;
        let current = Config.getSetting("bar", {});
        current.vpnShowPing = val;
        Config.setSetting("bar", current);
    }

'''
        if marker in s:
            s = s.replace(marker, setters + marker, 1)
            print("bar settings: vpn setters добавлены")
        else:
            print("bar settings: marker Connections не найден")

    write(BAR_SETTINGS, s)


def patch_bar_tab():
    s = read(BAR_TAB)
    if not s:
        print("bar tab: не найден")
        return
    s = s.replace("deferredStages: 10", "deferredStages: 11", 1)

    # Удалить старый VPN-loader, где бы он ни был.
    idx = s.find("sourceComponent: BarVpnCard")
    if idx != -1:
        start = s.rfind("Loader {", 0, idx)
        if start != -1:
            brace = s.find("{", start)
            end = find_object_end(s, brace)
            if end != -1:
                line_start = s.rfind("\n", 0, start) + 1
                s = s[:line_start] + s[end + 1:]
                s = s.replace("\n\n\n", "\n\n")

    # Поставить VPN сразу после меню, чтобы карточка была видна без прокрутки.
    marker = "            BarMenuCard { tab: barModulesRoot }\n"
    block = '''            BarMenuCard { tab: barModulesRoot }

            Loader {
                Layout.fillWidth: true
                active: true
                sourceComponent: BarVpnCard { tab: barModulesRoot }
            }
'''
    if marker not in s:
        print("bar tab: marker BarMenuCard не найден")
        return
    s = s.replace(marker, block, 1)
    write(BAR_TAB, s)
    print("bar tab: BarVpnCard после меню")

    q = read(BAR_QLDIR)
    if "BarVpnCard " not in q:
        if q and not q.endswith("\n"):
            q += "\n"
        q += "BarVpnCard 1.0 BarVpnCard.qml\n"
        write(BAR_QLDIR, q)
        print("bar qmldir: BarVpnCard добавлен")


def patch_widget_proxy():
    s = read(WIDGET_PROXY)
    if not s:
        print("widget proxy: не найден")
        return
    if "item.previewMode = true" in s:
        print("widget proxy: previewMode уже есть")
        return
    marker = "onLoaded: {\n                if (item) {\n"
    if marker not in s:
        print("widget proxy: marker onLoaded не найден")
        return
    s = s.replace(marker, marker + "                    if (item.previewMode !== undefined) item.previewMode = true;\n", 1)
    write(WIDGET_PROXY, s)
    print("widget proxy: previewMode добавлен")


def patch_widget_registry():
    s = read(WIDGET_REGISTRY)
    if not s:
        print("widget registry: не найден")
        return
    if '"vpn": {' in s:
        print("widget registry: vpn уже есть")
        return
    marker = '        "text": {'
    if marker not in s:
        print("widget registry: marker text не найден")
        return
    s = s.replace(marker, VPN_WIDGET_ENTRY + "\n" + marker, 1)
    write(WIDGET_REGISTRY, s)
    print("widget registry: vpn type добавлен")


if __name__ == "__main__":
    patch_bar_registry()
    patch_bar_module()
    patch_bar_settings()
    patch_bar_tab()
    patch_widget_registry()
    patch_widget_proxy()
