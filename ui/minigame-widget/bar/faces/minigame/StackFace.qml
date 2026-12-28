import QtQuick
import Quickshell
import Quickshell.Io
import "../../../"
import "../../../reusables"
import "."

// Мини-игра в баре: «Башня». Клик открывает поповер под иконкой.
Item {
    id: root

    property var module: null
    property var widget: null
    readonly property var activeTarget: widget || module
    property string orientation: (activeTarget && activeTarget.orientation !== undefined)
        ? activeTarget.orientation : "horizontal"
    readonly property bool isVertical: orientation === "vertical"
    readonly property bool isCompact: activeTarget ? activeTarget.isCompact : false
    readonly property var barWindow: activeTarget ? activeTarget.barWindow : null
    readonly property bool isPreview: activeTarget ? Boolean(activeTarget.isPreview) : false

    property bool open: false
    property bool closing: false
    property bool hovered: false

    readonly property color accent: ThemeBackend.peach

    property real targetLength: s(isCompact || isVertical ? 30 : 36)
    implicitWidth: isVertical ? s(28) : targetLength
    implicitHeight: isVertical ? targetLength : s(28)

    function s(val) {
        if (barWindow && typeof barWindow.cs === "function") return barWindow.cs(val);
        if (barWindow && typeof barWindow.s === "function") return barWindow.s(val);
        if (typeof Scaler !== "undefined" && typeof Scaler.s === "function") return Math.round(Scaler.s(val));
        return val;
    }

    function openPopup() {
        closing = false;
        mini.showChooser();
        open = true;
        closeTimer.stop();
    }

    function closePopup() {
        if (!open && !closing) return;
        if (mini) mini.showChooser();
        open = false;
        closing = true;
        closeTimer.restart();
    }

    function togglePopup() {
        if (open) closePopup();
        else openPopup();
    }

    Timer {
        id: closeTimer
        interval: 150
        repeat: false
        onTriggered: root.closing = false
    }

    Rectangle {
        id: pill
        anchors.centerIn: parent
        width: root.s(root.isCompact || root.isVertical ? 24 : 28)
        height: width
        radius: Math.max(0, ThemeBackend.borderRadius - root.s(8))
        color: root.open
            ? Qt.alpha(root.accent, 0.18)
            : (root.hovered ? Qt.alpha(ThemeBackend.surface1, 0.92) : Qt.alpha(ThemeBackend.surface0, 0.78))
        border.width: 1
        border.color: root.open
            ? Qt.alpha(root.accent, 0.55)
            : (root.hovered ? Qt.alpha(root.accent, 0.32) : Qt.alpha(ThemeBackend.text, 0.12))
        Behavior on color { ColorAnimation { duration: 160 } }
        Behavior on border.color { ColorAnimation { duration: 160 } }
    }

    Item {
        id: icon
        anchors.centerIn: parent
        width: root.s(root.isCompact || root.isVertical ? 16 : 18)
        height: root.s(root.isCompact || root.isVertical ? 19 : 22)
        scale: root.open ? 1.06 : (root.hovered ? 1.03 : 1.0)
        Behavior on scale { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }

        Rectangle {
            y: s(0)
            width: root.s(7)
            height: root.s(4)
            radius: s(1.5)
            color: root.accent
            SequentialAnimation on x {
                loops: Animation.Infinite
                NumberAnimation { from: 0; to: icon.width - root.s(7); duration: 1100; easing.type: Easing.InOutSine }
                NumberAnimation { from: icon.width - root.s(7); to: 0; duration: 1100; easing.type: Easing.InOutSine }
            }
        }

        Rectangle {
            anchors.horizontalCenter: parent.horizontalCenter
            y: s(6)
            width: root.s(15)
            height: root.s(4)
            radius: s(1.5)
            color: ThemeBackend.peach
        }
        Rectangle {
            anchors.horizontalCenter: parent.horizontalCenter
            y: s(12)
            width: root.s(11)
            height: root.s(4)
            radius: s(1.5)
            color: ThemeBackend.mauve
        }
        Rectangle {
            anchors.horizontalCenter: parent.horizontalCenter
            y: s(18)
            width: root.s(7)
            height: root.s(4)
            radius: s(1.5)
            color: ThemeBackend.green
        }
    }

    MouseArea {
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onEntered: root.hovered = true
        onExited: root.hovered = false
        onClicked: root.togglePopup()
    }

    PopupWindow {
        id: popup
        anchor.item: root
        anchor.edges: Edges.Bottom
        anchor.gravity: Edges.Bottom
        anchor.adjustment: PopupAdjustment.Slide
        anchor.rect.x: Math.round((root.width - width) / 2)
        anchor.rect.y: root.height + root.s(10)
        anchor.rect.height: 1
        implicitWidth: root.s(320)
        implicitHeight: root.s(420)
        visible: root.open || root.closing
        grabFocus: true
        color: "transparent"

        onVisibleChanged: {
            if (!visible) {
                root.open = false;
                root.closing = false;
            }
        }

        MinigameRoot {
            id: mini
            anchors.fill: parent
            opacity: root.open ? 1.0 : 0.0
            scale: root.open ? 1.0 : 0.965
            transformOrigin: Item.Top
            Behavior on opacity { NumberAnimation { duration: 170; easing.type: Easing.OutCubic } }
            Behavior on scale { NumberAnimation { duration: 220; easing.type: Easing.OutBack } }
            onCloseRequested: root.closePopup()
        }
    }

    Shortcut {
        sequence: "Escape"
        onActivated: root.closePopup()
    }

    IpcHandler {
        target: "minigame"
        function toggle() { root.togglePopup(); }
        function open() { root.openPopup(); }
        function close() { root.closePopup(); }
        function snake() { mini.choose("snake"); }
        function tower() { mini.choose("tower"); }
        function back() { mini.showChooser(); }
        function drop() { mini.drop(); }
        function reset() { mini.reset(); }
        function state() { return mini.stateText(); }
        function ping() { return "ok"; }
    }
}
