import QtQuick
import QtQuick.Layouts
import "../"
import "../reusables"

// Большая VPN-кнопка для системной панели Serpantinum.
//
// Файл кладётся рядом с SystemPanelQuickActions.qml (в syspanel/), тип
// регистрируется в syspanel/qmldir строкой
//
//     SystemPanelVpnAction 1.0 SystemPanelVpnAction.qml
//
// и вставляется в RowLayout:
//
//     SystemPanelVpnAction {
//         panel: view.panel
//     }
//
// В ряду из шести кнопок при ширине панели 500 px получается около 76×73 —
// столько же, сколько у штатных QuickActionBtn. Левый клик вызывает
// VpnState.toggle(), правый только отдаёт сигнал rightClicked().
Rectangle {
    id: vpnAction

    // panel даёт panel.s() и panel.cardRadius; без него используется Scaler.
    property var panel: null

    // Правый клик не имеет действия по умолчанию — его задаёт вызывающая
    // сторона (например, открытие VPN-поповера).
    signal rightClicked()

    function s(value) {
        if (panel && typeof panel.s === "function")
            return panel.s(value);
        if (typeof Scaler !== "undefined" && typeof Scaler.s === "function")
            return Math.round(Scaler.s(value));
        return value;
    }

    readonly property bool panelVisible: !panel || panel.visible !== false
    readonly property bool isHovered: actionMa.containsMouse

    // VpnState — singleton Serpantinum. typeof-защита нужна, чтобы файл
    // открывался и без него (изолированный просмотр, qmllint).
    readonly property string phase: (typeof VpnState !== "undefined" && VpnState.state)
                                     ? VpnState.state : "off"
    readonly property bool isOn: phase === "on"
    readonly property bool isConnecting: phase === "connecting"
    readonly property bool isDisconnecting: phase === "disconnecting"
    readonly property bool isBusy: isConnecting || isDisconnecting
    readonly property bool isError: phase === "error"

    property color activeColor: ThemeBackend.green
    property color busyColor: ThemeBackend.peach
    property color errorColor: ThemeBackend.red

    readonly property color statusColor: isError
        ? errorColor
        : (isBusy ? busyColor
                  : (isOn ? activeColor
                          : (isHovered ? ThemeBackend.surface1 : ThemeBackend.surface0)))

    // Белая заливка: 0 — выключено, 1 — включено. Behavior делает плавный
    // подъём при connect и слив при disconnect.
    property real fillLevel: isOn ? 1.0 : 0.0
    Behavior on fillLevel {
        NumberAnimation { duration: 520; easing.type: Easing.OutCubic }
    }

    // Во время connecting заливка «дышит» у нижней кромки. Это не отдельный
    // прогресс-бар: реальный статус всё равно приходит из VpnState.
    property real busyPulse: 0.0
    SequentialAnimation on busyPulse {
        running: vpnAction.isConnecting
        loops: Animation.Infinite
        NumberAnimation { to: 1.0; duration: 760; easing.type: Easing.InOutSine }
        NumberAnimation { to: 0.0; duration: 760; easing.type: Easing.InOutSine }
    }

    readonly property real visualFill: {
        let value = fillLevel;
        if (isConnecting)
            value = Math.max(value, 0.10 + 0.24 * busyPulse);
        return Math.max(0.0, Math.min(1.0, value));
    }

    // Пока белая заливка не дошла до центра, иконка остаётся светлой;
    // после — меняется на тёмную (crust), как у активной кнопки.
    readonly property bool darkInk: visualFill >= 0.55
    readonly property color inkColor: {
        if (isError)
            return errorColor;
        if (darkInk)
            return ThemeBackend.crust;
        if (isBusy)
            return ThemeBackend.text;
        return isHovered ? ThemeBackend.text : ThemeBackend.subtext0;
    }

    property real togglePulse: 0.0
    onPhaseChanged: {
        if (vpnAction.isOn || vpnAction.isError || vpnAction.isConnecting)
            togglePulseAnim.restart();
    }

    SequentialAnimation {
        id: togglePulseAnim
        NumberAnimation { target: vpnAction; property: "togglePulse"; to: 1.0; duration: 90; easing.type: Easing.OutQuad }
        NumberAnimation { target: vpnAction; property: "togglePulse"; to: 0.0; duration: 560; easing.type: Easing.OutCubic }
    }

    function activate() {
        if (typeof VpnState === "undefined" || typeof VpnState.toggle !== "function")
            return;
        if (VpnState.busy)
            return;
        if (typeof Sounds !== "undefined" && typeof Sounds.playSfx === "function")
            Sounds.playSfx("system/quick_click.wav");
        VpnState.toggle();
    }

    Layout.fillWidth: true
    Layout.fillHeight: true
    // Ноль, чтобы в RowLayout из шести кнопок ширина делилась поровну,
    // как у штатных QuickActionBtn, а не забиралась под VPN.
    Layout.preferredWidth: 0
    Layout.preferredHeight: s(73)
    Layout.maximumHeight: s(73)
    implicitWidth: s(73)
    implicitHeight: s(73)

    radius: panel && panel.cardRadius !== undefined
            ? panel.cardRadius
            : Math.min(ThemeBackend.borderRadius, s(14))
    clip: !buttonGlass.active

    color: buttonGlass.active
        ? "transparent"
        : ThemeBackend.faded(isHovered ? ThemeBackend.surface1 : Qt.darker(ThemeBackend.surface0, 1.04))

    Behavior on color {
        enabled: vpnAction.panelVisible
        ColorAnimation { duration: 150 }
    }

    // Белая заливка снизу. Радиус совпадает с кнопкой, поэтому углы
    // остаются скруглёнными на любой высоте, в том числе при полной заливке.
    Rectangle {
        id: fill
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        height: parent.height * vpnAction.visualFill
        radius: vpnAction.radius
        color: ThemeBackend.text
        opacity: 0.97
        visible: height > 0.5
    }

    GlassFill {
        id: buttonGlass
        anchors.fill: parent
        radius: vpnAction.radius
        tintColor: vpnAction.isOn ? ThemeBackend.text : vpnAction.statusColor
        tintAmount: vpnAction.isOn
            ? 0.35
            : (vpnAction.isError || vpnAction.isBusy ? 0.5
                                                     : (vpnAction.isHovered ? 0.42 : 0.3))
        shadow: 1
        press: actionMa.pressed ? 1 : (actionMa.containsMouse ? 0.25 : 0)
        pulse: vpnAction.togglePulse

        Behavior on press { NumberAnimation { duration: 250; easing.type: Easing.OutCubic } }
        Behavior on tintAmount { NumberAnimation { duration: 150 } }
    }

    // Маленькая точка статуса, как у bar-pill: зелёная/персиковая/красная.
    Rectangle {
        id: statusDot
        width: vpnAction.s(5)
        height: width
        radius: width / 2
        anchors.top: parent.top
        anchors.right: parent.right
        anchors.topMargin: vpnAction.s(8)
        anchors.rightMargin: vpnAction.s(8)
        color: vpnAction.statusColor
        border.width: 1
        border.color: ThemeBackend.base
        opacity: vpnAction.phase === "off" ? 0.0 : 1.0
        visible: opacity > 0.01
        Behavior on opacity { NumberAnimation { duration: 180 } }
        Behavior on color { ColorAnimation { duration: 220 } }
    }

    Text {
        anchors.centerIn: parent
        font.family: ThemeBackend.iconFont
        font.pixelSize: vpnAction.s(18)
        color: vpnAction.inkColor
        text: "󰒃"
        Behavior on color {
            enabled: vpnAction.panelVisible
            ColorAnimation { duration: 180 }
        }
    }

    // Рамка ошибки рисуется поверх GlassFill: иначе liquid glass может
    // перекрыть border у корневого Rectangle.
    Rectangle {
        anchors.fill: parent
        radius: vpnAction.radius
        color: "transparent"
        border.width: vpnAction.isError ? 1 : 0
        border.color: vpnAction.errorColor
        Behavior on border.color {
            enabled: vpnAction.panelVisible
            ColorAnimation { duration: 180 }
        }
    }

    scale: actionMa.pressed ? 0.95 : (actionMa.containsMouse ? 1.01 : 1.0)
    Behavior on scale {
        enabled: vpnAction.panelVisible
        NumberAnimation { duration: 250; easing.type: Easing.OutQuart }
    }

    MouseArea {
        id: actionMa
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        onClicked: (mouse) => {
            if (mouse.button === Qt.RightButton) {
                vpnAction.rightClicked();
                return;
            }
            vpnAction.activate();
        }
    }
}
