import QtQuick
import Quickshell
import Quickshell.Io
import "../../../"
import "../../../reusables"

// Общая база мини-пилюли ORBITAL в баре Serpantinum.
// Следит за systemd user unit `orbital.service`, по левому клику открывает
// компактное меню, по правому — сразу вкладку «ORBITAL» в настройках.
Item {
    id: base

    property var module: null
    property var widget: null
    readonly property var activeTarget: widget || module

    property string orientation: (activeTarget && activeTarget.orientation !== undefined)
        ? activeTarget.orientation : "horizontal"
    readonly property bool isVertical: orientation === "vertical"
    readonly property bool isCompact: activeTarget ? activeTarget.isCompact : false
    readonly property var barWindow: activeTarget ? activeTarget.barWindow : null
    readonly property bool isPreview: activeTarget ? Boolean(activeTarget.isPreview) : false

    property int configRevision: 0
    property real targetLength: s(36)
    property bool hovered: false
    property bool menuOpen: false

    readonly property bool serviceActive: activeProbe.serviceActive
    readonly property color accent: serviceActive ? ThemeBackend.green : ThemeBackend.overlay0

    readonly property var menuActions: [
        {
            glyph: base.serviceActive ? "■" : "▶",
            label: base.serviceActive ? "Остановить" : "Запустить",
            action: "toggle"
        },
        { glyph: "↻", label: "Перезапустить", action: "restart" },
        { glyph: "⚙", label: "Настройки ORBITAL", action: "settings" }
    ]

    function s(val) {
        if (barWindow && typeof barWindow.cs === "function") return barWindow.cs(val);
        if (barWindow && typeof barWindow.s === "function") return barWindow.s(val);
        if (typeof Scaler !== "undefined" && typeof Scaler.s === "function") return Math.round(Scaler.s(val));
        return val;
    }

    function settingsScript() {
        return (Quickshell.env("HOME") || "") + "/.local/share/serpantinum/src/scripts/settings.sh";
    }

    function openSettings() {
        if (base.isPreview) return;
        Quickshell.execDetached(["bash", base.settingsScript(), "open", "orbital"]);
    }

    function writeEnabled(on) {
        if (typeof Config === "undefined" || typeof Config.getSetting !== "function")
            return;
        var current = Config.getSetting("orbital", {});
        if (!current || typeof current !== "object")
            current = {};
        var next = JSON.parse(JSON.stringify(current));
        next.enabled = Boolean(on);
        Config.setSetting("orbital", next);
    }

    function toggle() {
        if (base.isPreview) return;
        var next = !base.serviceActive;
        base.writeEnabled(next);
        Quickshell.execDetached(["systemctl", "--user", next ? "start" : "stop", "orbital.service"]);
        refreshTimer.restart();
        activeProbe.running = true;
    }

    function restart() {
        if (base.isPreview) return;
        base.writeEnabled(true);
        Quickshell.execDetached(["systemctl", "--user", "restart", "orbital.service"]);
        refreshTimer.restart();
        activeProbe.running = true;
    }

    function refresh() {
        activeProbe.running = true;
    }

    function toggleMenu() {
        if (base.isPreview) return;
        base.menuOpen = !base.menuOpen;
        if (base.menuOpen)
            base.refresh();
    }

    function closeMenu() {
        base.menuOpen = false;
    }

    function runMenuAction(action) {
        if (action === "toggle") base.toggle();
        else if (action === "restart") base.restart();
        else if (action === "settings") base.openSettings();
        base.closeMenu();
    }

    Process {
        id: activeProbe
        property bool serviceActive: false
        command: ["systemctl", "--user", "is-active", "orbital.service"]
        stdout: SplitParser {
            onRead: data => {
                var text = String(data).trim();
                activeProbe.serviceActive = (text === "active" || text === "activating" || text === "reloading");
            }
        }
        onExited: function(code) {
            if (code !== 0) activeProbe.serviceActive = false;
        }
        onRunningChanged: if (!running) refreshTimer.restart()
    }

    Timer {
        id: refreshTimer
        interval: 2600
        repeat: true
        running: !base.isPreview
        triggeredOnStart: true
        onTriggered: base.refresh()
    }

    Connections {
        target: (typeof Config !== "undefined") ? Config : null
        function onSettingsLoaded() { base.configRevision++; }
        function onRawSettingsChanged() { base.configRevision++; }
    }

    MouseArea {
        anchors.fill: parent
        z: 50
        acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
        enabled: !base.isPreview
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onEntered: base.hovered = true
        onExited: base.hovered = false
        onClicked: function(mouse) {
            if (mouse.button === Qt.RightButton) base.openSettings();
            else if (mouse.button === Qt.MiddleButton) base.restart();
            else base.toggleMenu();
        }
    }

    PopupWindow {
        id: menu
        anchor.item: base
        anchor.edges: Edges.Bottom
        anchor.gravity: Edges.Bottom
        anchor.adjustment: PopupAdjustment.Slide
        anchor.rect.x: Math.round((base.width - width) / 2)
        anchor.rect.y: base.height + base.s(8)
        anchor.rect.height: 1
        implicitWidth: base.s(248)
        implicitHeight: base.s(206)
        visible: base.menuOpen
        grabFocus: true
        color: "transparent"

        onVisibleChanged: {
            if (!visible)
                base.menuOpen = false;
        }

        Rectangle {
            id: card
            anchors.fill: parent
            anchors.margins: base.s(5)
            radius: base.s(15)
            color: Qt.alpha(ThemeBackend.surface0, 0.97)
            border.width: 1
            border.color: Qt.alpha(ThemeBackend.text, 0.14)

            Shortcut {
                sequence: "Escape"
                context: Qt.WindowShortcut
                onActivated: base.closeMenu()
            }

            Column {
                id: content
                anchors.fill: parent
                anchors.margins: base.s(10)
                spacing: base.s(2)

                Item {
                    width: content.width
                    height: base.s(30)

                    Text {
                        anchors.left: parent.left
                        anchors.verticalCenter: parent.verticalCenter
                        text: "ORBITAL"
                        color: ThemeBackend.text
                        font.family: ThemeBackend.fontFamily
                        font.pixelSize: base.s(10)
                        font.weight: Font.DemiBold
                        font.letterSpacing: base.s(1.6)
                    }

                    Row {
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: base.s(6)

                        Rectangle {
                            anchors.verticalCenter: parent.verticalCenter
                            width: base.s(6)
                            height: width
                            radius: width / 2
                            color: base.accent
                        }

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: base.serviceActive ? "LIVE" : "OFF"
                            color: base.serviceActive ? base.accent : Qt.alpha(ThemeBackend.text, 0.5)
                            font.family: ThemeBackend.fontFamily
                            font.pixelSize: base.s(9)
                            font.weight: Font.Bold
                            font.letterSpacing: base.s(0.9)
                        }
                    }
                }

                Rectangle {
                    width: content.width
                    height: 1
                    color: Qt.alpha(ThemeBackend.text, 0.10)
                }

                Repeater {
                    model: base.menuActions

                    delegate: Rectangle {
                        required property var modelData

                        width: content.width
                        height: base.s(36)
                        radius: base.s(9)
                        color: rowMouse.containsMouse
                            ? Qt.alpha(ThemeBackend.surface1, 0.92)
                            : "transparent"

                        Row {
                            anchors.fill: parent
                            anchors.leftMargin: base.s(10)
                            anchors.rightMargin: base.s(8)
                            spacing: base.s(10)

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                width: base.s(18)
                                horizontalAlignment: Text.AlignHCenter
                                text: modelData.glyph
                                color: base.serviceActive
                                    ? ThemeBackend.text
                                    : Qt.alpha(ThemeBackend.text, 0.75)
                                font.family: ThemeBackend.fontFamily
                                font.pixelSize: base.s(13)
                            }

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: modelData.label
                                color: ThemeBackend.text
                                font.family: ThemeBackend.fontFamily
                                font.pixelSize: base.s(11)
                            }
                        }

                        MouseArea {
                            id: rowMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: base.runMenuAction(modelData.action)
                        }
                    }
                }

                Rectangle {
                    width: content.width
                    height: 1
                    color: Qt.alpha(ThemeBackend.text, 0.10)
                }

                Item {
                    width: content.width
                    height: base.s(20)

                    Text {
                        anchors.left: parent.left
                        anchors.verticalCenter: parent.verticalCenter
                        text: "ПКМ — настройки · СКМ — перезапуск"
                        color: Qt.alpha(ThemeBackend.subtext0, 0.85)
                        font.family: ThemeBackend.fontFamily
                        font.pixelSize: base.s(8)
                    }
                }
            }
        }
    }

    Component.onCompleted: activeProbe.running = true
}
