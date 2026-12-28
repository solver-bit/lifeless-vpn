#!/usr/bin/env python3
"""Идемпотентно добавляет VPN-ветку в Network Settings Serpantinum.

VPN использует штатные NetworkCoreLayer/NetworkCardLayer, поэтому получает
те же орбиты карточек, лучи, пульсации и переходы, что Ethernet/Wi-Fi.

Патчит upstream-файлы:
  network/NetworkPopup.qml
  network/NetworkControls.qml
  network/NetworkCoreLayer.qml
  network/NetworkCardLayer.qml

Запускается из install.sh после копирования VPN-файлов.
"""
from __future__ import annotations

import re
import sys
from pathlib import Path


def read(path: Path) -> str:
    return path.read_text(encoding="utf-8")


def write(path: Path, text: str) -> None:
    path.write_text(text, encoding="utf-8")


def replace_once(text: str, old: str, new: str, what: str) -> str:
    count = text.count(old)
    if count != 1:
        raise RuntimeError(f"{what}: ожидалось 1 совпадение, найдено {count}")
    return text.replace(old, new, 1)


def replace_first(text: str, old: str, new: str, what: str) -> str:
    if old not in text:
        raise RuntimeError(f"{what}: совпадение не найдено")
    return text.replace(old, new, 1)


def patch_popup(path: Path) -> None:
    s = read(path)
    if "property bool vpnPresent: true" in s:
        print("network popup: уже пропатчен")
        return

    s = replace_once(
        s,
        "    property bool btPresent: false\n",
        "    property bool btPresent: false\n"
        "    property bool vpnPresent: true\n"
        "    readonly property var vpnPseudo: ({\n"
        '        id: "vpn",\n'
        '        name: "LIFELESS",\n'
        '        icon: "󰒃",\n'
        '        ssid: "",\n'
        '        mac: "",\n'
        "        signal: 0,\n"
        '        security: VpnState.transport === "quic" ? "QUIC · BBR" : "TCP · REALITY"\n'
        "    })\n",
        "vpnPresent/vpnPseudo",
    )
    s = replace_once(
        s,
        '        else if (t === "eth" || t === "ethernet" || t === "wired") t = "eth";\n',
        '        else if (t === "eth" || t === "ethernet" || t === "wired") t = "eth";\n'
        '        else if (t === "vpn") t = "vpn";\n',
        "gotoTab alias",
    )
    s = replace_once(
        s,
        '        else if (t === "eth" && popupWindowRoot.ethPresent) popupWindowRoot.activeMode = "eth";\n',
        '        else if (t === "eth" && popupWindowRoot.ethPresent) popupWindowRoot.activeMode = "eth";\n'
        '        else if (t === "vpn" && popupWindowRoot.vpnPresent) popupWindowRoot.activeMode = "vpn";\n',
        "gotoTab vpn",
    )
    s, n = re.subn(
        r'(\n\s*)if \(popupWindowRoot\.btPresent\) validModes\.push\("bt"\);',
        lambda m: m.group(0) + m.group(1) + 'if (popupWindowRoot.vpnPresent) validModes.push("vpn");',
        s,
    )
    if n != 2:
        raise RuntimeError(f"validModes: ожидалось 2 блока, найдено {n}")

    s = replace_once(
        s,
        'if ((mode === "wifi" || mode === "bt" || mode === "eth") && popupWindowRoot.activeMode !== mode) {',
        'if ((mode === "wifi" || mode === "bt" || mode === "eth" || mode === "vpn") && popupWindowRoot.activeMode !== mode) {',
        "mode file condition",
    )
    s = replace_once(
        s,
        '                    (mode === "bt" && popupWindowRoot.btPresent)) {',
        '                    (mode === "bt" && popupWindowRoot.btPresent) ||\n'
        '                    (mode === "vpn" && popupWindowRoot.vpnPresent)) {',
        "mode file presence",
    )

    s = replace_once(
        s,
        '    readonly property color activeColor: activeMode === "bt" ? popupWindowRoot.btAccent : popupWindowRoot.sharedAccent\n',
        '    readonly property color activeColor: activeMode === "vpn"\n'
        '        ? (VpnState.connected ? ThemeBackend.green : (VpnState.busy ? ThemeBackend.peach : popupWindowRoot.sharedAccent))\n'
        '        : (activeMode === "bt" ? popupWindowRoot.btAccent : popupWindowRoot.sharedAccent)\n',
        "activeColor",
    )
    s = replace_once(
        s,
        "    readonly property color activeGradientSecondary: Qt.darker(popupWindowRoot.activeColor, 1.25)\n",
        "    readonly property color activeGradientSecondary: Qt.darker(popupWindowRoot.activeColor, 1.25)\n\n"
        "    function vpnToggle() { VpnState.toggle(); }\n",
        "vpnToggle",
    )

    s = replace_once(
        s,
        '    readonly property bool currentPower: activeMode === "eth" ? popupWindowRoot.ethPower === "on" : (activeMode === "wifi" ? popupWindowRoot.wifiPower === "on" : popupWindowRoot.btPower === "on")\n',
        '    readonly property bool currentPower: activeMode === "vpn"\n'
        '        ? (VpnState.phase !== "off" && VpnState.phase !== "error")\n'
        '        : (activeMode === "eth" ? popupWindowRoot.ethPower === "on" : (activeMode === "wifi" ? popupWindowRoot.wifiPower === "on" : popupWindowRoot.btPower === "on"))\n',
        "currentPower",
    )
    s = replace_once(
        s,
        '    readonly property bool currentPowerPending: activeMode === "eth" ? popupWindowRoot.ethPowerPending : (activeMode === "wifi" ? popupWindowRoot.wifiPowerPending : popupWindowRoot.btPowerPending)\n',
        '    readonly property bool currentPowerPending: activeMode === "vpn"\n'
        '        ? VpnState.busy\n'
        '        : (activeMode === "eth" ? popupWindowRoot.ethPowerPending : (activeMode === "wifi" ? popupWindowRoot.wifiPowerPending : popupWindowRoot.btPowerPending))\n',
        "currentPowerPending",
    )
    s = replace_once(
        s,
        '    readonly property bool currentConn: activeMode === "eth" ? popupWindowRoot.isEthConn : (activeMode === "wifi" ? popupWindowRoot.isWifiConn : popupWindowRoot.isBtConn)\n',
        '    readonly property bool currentConn: activeMode === "vpn"\n'
        '        ? VpnState.connected\n'
        '        : (activeMode === "eth" ? popupWindowRoot.isEthConn : (activeMode === "wifi" ? popupWindowRoot.isWifiConn : popupWindowRoot.isBtConn))\n',
        "currentConn",
    )
    s = replace_once(
        s,
        '    readonly property var currentObjList: activeMode === "eth" ? (popupWindowRoot.isEthConn ? [popupWindowRoot.ethConnected] : []) : (activeMode === "wifi" ? (popupWindowRoot.isWifiConn ? [popupWindowRoot.wifiConnected] : []) : popupWindowRoot.btConnected)\n',
        '    readonly property var currentObjList: activeMode === "vpn"\n'
        '        ? (VpnState.connected ? [popupWindowRoot.vpnPseudo] : [])\n'
        '        : (activeMode === "eth" ? (popupWindowRoot.isEthConn ? [popupWindowRoot.ethConnected] : []) : (activeMode === "wifi" ? (popupWindowRoot.isWifiConn ? [popupWindowRoot.wifiConnected] : []) : popupWindowRoot.btConnected))\n',
        "currentObjList",
    )
    s = replace_once(
        s,
        '        : (popupWindowRoot.activeMode === "wifi" ? "wifi" : (popupWindowRoot.activeMode === "bt" ? "bt" : (popupWindowRoot.activeMode === "eth" ? "eth" : "none")))\n',
        '        : (popupWindowRoot.activeMode === "vpn" ? "vpn" : (popupWindowRoot.activeMode === "wifi" ? "wifi" : (popupWindowRoot.activeMode === "bt" ? "bt" : (popupWindowRoot.activeMode === "eth" ? "eth" : "none"))))\n',
        "orbitSourceKey",
    )

    s = replace_once(
        s,
        "    function syncCores() {\n        let list = [];\n        if (activeMode === \"eth\") {\n",
        "    function syncCores() {\n"
        "        let list = [];\n"
        '        if (activeMode === "vpn") {\n'
        "            list = VpnState.connected ? [popupWindowRoot.vpnPseudo] : [];\n"
        '        } else if (activeMode === "eth") {\n',
        "syncCores vpn branch",
    )
    s = replace_first(
        s,
        '            let id = activeMode === "wifi" ? dev.ssid : (activeMode === "eth" ? dev.id : dev.mac);\n',
        '            let id = activeMode === "wifi" ? dev.ssid : (activeMode === "eth" ? dev.id : (activeMode === "vpn" ? dev.id : dev.mac));\n',
        "syncCores id 1",
    )
    s = replace_once(
        s,
        '            let id = activeMode === "wifi" ? dev.ssid : (activeMode === "eth" ? dev.id : dev.mac);\n',
        '            let id = activeMode === "wifi" ? dev.ssid : (activeMode === "eth" ? dev.id : (activeMode === "vpn" ? dev.id : dev.mac));\n',
        "syncCores id 2",
    )
    s = replace_first(
        s,
        '                    let cId = activeMode === "wifi" ? newCores[c].ssid : (activeMode === "eth" ? newCores[c].id : newCores[c].mac);\n',
        '                    let cId = activeMode === "wifi" ? newCores[c].ssid : (activeMode === "eth" ? newCores[c].id : (activeMode === "vpn" ? newCores[c].id : newCores[c].mac));\n',
        "syncCores cId 1",
    )
    s = replace_once(
        s,
        '                    let cId = activeMode === "wifi" ? newCores[c].ssid : (activeMode === "eth" ? newCores[c].id : newCores[c].mac);\n',
        '                    let cId = activeMode === "wifi" ? newCores[c].ssid : (activeMode === "eth" ? newCores[c].id : (activeMode === "vpn" ? newCores[c].id : newCores[c].mac));\n',
        "syncCores cId 2",
    )

    s = replace_once(
        s,
        '        } else if (popupWindowRoot.activeMode === "eth") {\n'
        "            popupWindowRoot.stopWifiScan();\n"
        "            popupWindowRoot.rebuildEthData();\n"
        "        }\n",
        '        } else if (popupWindowRoot.activeMode === "eth") {\n'
        "            popupWindowRoot.stopWifiScan();\n"
        "            popupWindowRoot.rebuildEthData();\n"
        '        } else if (popupWindowRoot.activeMode === "vpn") {\n'
        "            popupWindowRoot.stopWifiScan();\n"
        "            popupWindowRoot.showInfoView = popupWindowRoot.currentConn;\n"
        "            VpnState.poll();\n"
        "        }\n",
        "onActiveModeChanged vpn",
    )

    s = replace_once(
        s,
        '        if (popupWindowRoot.activeMode === "eth") {\n'
        "            cList = popupWindowRoot.ethConnected ? [popupWindowRoot.ethConnected] : [];\n"
        '        } else if (popupWindowRoot.activeMode === "wifi") {\n',
        '        if (popupWindowRoot.activeMode === "vpn") {\n'
        "            cList = VpnState.connected ? [popupWindowRoot.vpnPseudo] : [];\n"
        '        } else if (popupWindowRoot.activeMode === "eth") {\n'
        "            cList = popupWindowRoot.ethConnected ? [popupWindowRoot.ethConnected] : [];\n"
        '        } else if (popupWindowRoot.activeMode === "wifi") {\n',
        "updateInfoNodes cList vpn",
    )

    s = replace_once(
        s,
        '                } else if (popupWindowRoot.activeMode === "wifi") {\n',
        '                } else if (popupWindowRoot.activeMode === "vpn") {\n'
        '                    nodes.push({ id: "vpn_profile", name: VpnState.transport === "quic" ? "QUIC · BBR" : "TCP · REALITY", icon: "󰒃", action: "", isInfoNode: true, isActionable: true, cmdStr: "VPN_TRANSPORT_TOGGLE", parentIndex: cIndex });\n'
        '                    nodes.push({ id: "vpn_endpoint", name: VpnState.node.split(":")[0], icon: "󰩟", action: "IP Address", isInfoNode: true, isActionable: true, cmdStr: "printf \'%s\' " + popupWindowRoot.shEsc(VpnState.node) + " | wl-copy", parentIndex: cIndex });\n'
        '                    nodes.push({ id: "vpn_ping", name: VpnState.ping > 0 ? "PING  " + VpnState.ping + " ms" : "PING  —", icon: "󰓅", action: "", isInfoNode: true, isActionable: false, parentIndex: cIndex });\n'
        '                    nodes.push({ id: "vpn_tun", name: "TUN  " + (VpnState.tunBusy ? "…" : (VpnState.tunEnabled ? "ON" : "OFF")), icon: "󰖟", action: "", isInfoNode: true, isActionable: true, cmdStr: "VPN_TUN_TOGGLE", parentIndex: cIndex });\n'
        '                    nodes.push({ id: "vpn_traffic", name: "↓ " + VpnState.down.toFixed(1) + "  ↑ " + VpnState.up.toFixed(1), icon: "󰇚", action: "", isInfoNode: true, isActionable: false, parentIndex: cIndex });\n'
        '                } else if (popupWindowRoot.activeMode === "wifi") {\n',
        "updateInfoNodes vpn nodes",
    )
    s = replace_once(
        s,
        '            if (popupWindowRoot.activeMode !== "eth") {\n'
        '                nodes.push({ id: "action_scan", name: I18n.t("network.actions.scan") || "Scan", icon: "󰍉", action: "", isInfoNode: true, isActionable: true, cmdStr: "TOGGLE_VIEW", parentIndex: -1 });\n'
        "            }\n",
        '            if (popupWindowRoot.activeMode !== "eth" && popupWindowRoot.activeMode !== "vpn") {\n'
        '                nodes.push({ id: "action_scan", name: I18n.t("network.actions.scan") || "Scan", icon: "󰍉", action: "", isInfoNode: true, isActionable: true, cmdStr: "TOGGLE_VIEW", parentIndex: -1 });\n'
        "            }\n",
        "updateInfoNodes no scan vpn",
    )

    s = replace_once(
        s,
        "    ListModel { id: wifiListModel }\n",
        "    Connections {\n"
        "        target: VpnState\n"
        '        enabled: popupWindowRoot.visible && popupWindowRoot.activeMode === "vpn" && popupWindowRoot.currentConn\n'
        "        function onPingChanged() { popupWindowRoot.updateInfoNodes(); }\n"
        "        function onDownChanged() { popupWindowRoot.updateInfoNodes(); }\n"
        "        function onUpChanged() { popupWindowRoot.updateInfoNodes(); }\n"
        "        function onTunEnabledChanged() { popupWindowRoot.updateInfoNodes(); }\n"
        "        function onTransportChanged() { popupWindowRoot.updateInfoNodes(); }\n"
        "    }\n\n"
        "    ListModel { id: wifiListModel }\n",
        "VpnState refresh",
    )

    write(path, s)
    print("network popup: VPN-ветка добавлена")


def patch_controls(path: Path) -> None:
    s = read(path)
    if 'mode: "vpn"' in s:
        print("network controls: уже пропатчен")
        return
    s = replace_once(
        s,
        '            if (window.btPresent) m.push({ mode: "bt", label: "󰂯 " + (I18n.t("network.tabs.bluetooth") || "Bluetooth") });\n',
        '            if (window.btPresent) m.push({ mode: "bt", label: "󰂯 " + (I18n.t("network.tabs.bluetooth") || "Bluetooth") });\n'
        '            if (window.vpnPresent) m.push({ mode: "vpn", label: "󰒃  VPN" });\n',
        "controls tab",
    )
    s = replace_once(
        s,
        '                text: window.currentPowerPending ? "󰑮" : ""\n',
        '                text: window.currentPowerPending ? "󰑮" : (window.activeMode === "vpn" ? (VpnState.connected ? "󰐥" : "󰐦") : "")\n',
        "controls power icon",
    )
    s = replace_once(
        s,
        '                    if (window.activeMode === "eth") {\n'
        "                        if (window.ethPowerPending) return;\n",
        '                    if (window.activeMode === "vpn") {\n'
        "                        if (window.currentPowerPending) return;\n"
        '                        if (window.currentPower) Sounds.playSfx("network/power_off.wav"); else Sounds.playSfx("network/power_on.wav");\n'
        "                        window.vpnToggle();\n"
        "                        return;\n"
        "                    }\n\n"
        '                    if (window.activeMode === "eth") {\n'
        "                        if (window.ethPowerPending) return;\n",
        "controls power click",
    )
    write(path, s)
    print("network controls: VPN-вкладка добавлена")


def patch_core(serp: Path) -> None:
    p = serp / "network" / "NetworkCoreLayer.qml"
    s = read(p)
    if 'window.activeMode === "vpn" ? "󰒃"' in s:
        print("network core layer: уже пропатчен")
        return
    s = replace_once(
        s,
        'property string myId: myDevice ? (window.activeMode === "wifi" ? (myDevice.ssid || "") : (window.activeMode === "eth" ? (myDevice.id || "") : (myDevice.mac || ""))) : "unknown"',
        'property string myId: myDevice ? (window.activeMode === "wifi" ? (myDevice.ssid || "") : (window.activeMode === "eth" ? (myDevice.id || "") : (window.activeMode === "vpn" ? (myDevice.id || "vpn") : (myDevice.mac || "")))) : "unknown"',
        "core myId",
    )
    s = replace_once(
        s,
        'text: window.activeMode === "wifi" ? "󰤨" : (window.activeMode === "eth" ? "󰈀" : "󰂯")',
        'text: window.activeMode === "wifi" ? "󰤨" : (window.activeMode === "eth" ? "󰈀" : (window.activeMode === "vpn" ? "󰒃" : "󰂯"))',
        "core scan icon",
    )
    old_icon = 'text: isMyDisconnecting ? "" : (coreMa.containsMouse ? (window.activeMode === "wifi" ? "󰖪" : (window.activeMode === "eth" ? "󰈂" : "󰂲")) : (coreContainer.myDevice ? (coreContainer.myDevice.icon || (window.activeMode === "wifi" ? "󰤨" : (window.activeMode === "eth" ? "󰈀" : "󰂯"))) : ""))'
    new_icon = 'text: isMyDisconnecting ? "" : (coreMa.containsMouse ? (window.activeMode === "wifi" ? "󰖪" : (window.activeMode === "eth" ? "󰈂" : (window.activeMode === "vpn" ? "󰒃" : "󰂲"))) : (coreContainer.myDevice ? (coreContainer.myDevice.icon || (window.activeMode === "wifi" ? "󰤨" : (window.activeMode === "eth" ? "󰈀" : (window.activeMode === "vpn" ? "󰒃" : "󰂯")))) : ""))'
    s = replace_first(s, old_icon, new_icon, "core icon 1")
    s = replace_once(s, old_icon, new_icon, "core icon 2")
    s = replace_once(
        s,
        '                        } else if (window.activeMode === "wifi") {\n'
        "                            if (window.wifiDevice) window.wifiDevice.disconnect();\n"
        "                        }\n",
        '                        } else if (window.activeMode === "wifi") {\n'
        "                            if (window.wifiDevice) window.wifiDevice.disconnect();\n"
        '                        } else if (window.activeMode === "vpn") {\n'
        "                            window.vpnToggle();\n"
        "                        }\n",
        "core hold vpn",
    )
    write(p, s)
    print("network core layer: VPN-ветка добавлена")


def patch_card(serp: Path) -> None:
    p = serp / "network" / "NetworkCardLayer.qml"
    s = read(p)
    if "VPN_TUN_TOGGLE" in s:
        print("network card layer: уже пропатчен")
        return
    s = replace_once(
        s,
        'property bool isSpecialAction: itemId === "action_scan" || itemId === "action_settings" || itemId === "ip_0" || itemId === "action_portal" || itemId.indexOf("forget_") === 0',
        'property bool isSpecialAction: itemId === "action_scan" || itemId === "action_settings" || itemId === "ip_0" || itemId === "action_portal" || itemId.indexOf("forget_") === 0 || itemId === "vpn_profile" || itemId === "vpn_tun" || itemId === "vpn_endpoint"',
        "card special action",
    )
    s = replace_once(
        s,
        "                    } else {\n"
        '                        Quickshell.execDetached(["sh", "-c", currentCmd]);\n'
        "                    }\n",
        '                    } else if (currentCmd === "VPN_TUN_TOGGLE") {\n'
        "                        VpnState.setTun(!VpnState.tunEnabled);\n"
        '                    } else if (currentCmd === "VPN_TRANSPORT_TOGGLE") {\n'
        '                        VpnState.setTransport(VpnState.transport === "quic" ? "tcp" : "quic");\n'
        "                    } else {\n"
        '                        Quickshell.execDetached(["sh", "-c", currentCmd]);\n'
        "                    }\n",
        "card vpn actions",
    )
    write(p, s)
    print("network card layer: VPN-ветка добавлена")


def main() -> int:
    serp = Path(sys.argv[1]).expanduser() if len(sys.argv) > 1 else Path(
        "~/.local/share/serpantinum/src/quickshell"
    ).expanduser()
    net = serp / "network"
    for name in ("NetworkPopup.qml", "NetworkControls.qml", "NetworkCoreLayer.qml",
                 "NetworkCardLayer.qml"):
        if not (net / name).exists():
            print(f"network: не найден {net / name}", file=sys.stderr)
            return 1

    try:
        patch_popup(net / "NetworkPopup.qml")
        patch_controls(net / "NetworkControls.qml")
        patch_core(serp)
        patch_card(serp)
    except RuntimeError as exc:
        print(f"network patch: {exc}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
