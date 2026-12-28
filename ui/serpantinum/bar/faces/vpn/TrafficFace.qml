import QtQuick
import "../../../"
import "."

// Капсула с трафиком: щит + down/up Mbps.
VpnBarBase {
    id: face

    readonly property real pad: s(isCompact ? 8 : 9)
    readonly property bool live: connected && showSpeed
    targetLength: Math.max(s(40), row.implicitWidth + pad * 2)
    implicitWidth: targetLength
    implicitHeight: s(26)

    function fmt(v) {
        let n = Number(v || 0);
        if (n >= 100) return n.toFixed(0);
        if (n >= 10) return n.toFixed(1);
        return n.toFixed(1);
    }

    Rectangle {
        anchors.fill: parent
        radius: height / 2
        color: Qt.alpha(ThemeBackend.surface0, face.connected ? 0.72 : 0.46)
        border.width: 1
        border.color: Qt.alpha(ThemeBackend.text, face.connected ? 0.14 : 0.07)
        Behavior on color { ColorAnimation { duration: 220 } }
        Behavior on border.color { ColorAnimation { duration: 220 } }
    }

    Row {
        id: row
        anchors.centerIn: parent
        spacing: face.s(5)

        Text {
            anchors.verticalCenter: parent.verticalCenter
            text: "󰒃"
            color: face.ink
            font.family: ThemeBackend.iconFont
            font.pixelSize: face.s(12)
        }

        Row {
            anchors.verticalCenter: parent.verticalCenter
            visible: face.live
            spacing: face.s(3)

            Text {
                text: "󰇚"
                color: ThemeBackend.green
                font.family: ThemeBackend.iconFont
                font.pixelSize: face.s(9)
                anchors.verticalCenter: parent.verticalCenter
            }
            Text {
                text: face.fmt(VpnState.down)
                color: face.ink
                font.family: ThemeBackend.fontFamily
                font.pixelSize: face.s(8)
                font.letterSpacing: 0.2
                anchors.verticalCenter: parent.verticalCenter
            }
            Text {
                text: "󰕒"
                color: ThemeBackend.blue
                font.family: ThemeBackend.iconFont
                font.pixelSize: face.s(9)
                anchors.verticalCenter: parent.verticalCenter
            }
            Text {
                text: face.fmt(VpnState.up)
                color: face.ink
                font.family: ThemeBackend.fontFamily
                font.pixelSize: face.s(8)
                font.letterSpacing: 0.2
                anchors.verticalCenter: parent.verticalCenter
            }
        }

        Text {
            anchors.verticalCenter: parent.verticalCenter
            visible: !face.live
            text: face.stateLabel
            color: face.ink
            font.family: ThemeBackend.fontFamily
            font.pixelSize: face.s(8)
            font.letterSpacing: 1.1
            font.weight: Font.Bold
        }

        Rectangle {
            anchors.verticalCenter: parent.verticalCenter
            width: face.s(5)
            height: width
            radius: width / 2
            color: face.accent

            SequentialAnimation on opacity {
                running: face.busy
                loops: Animation.Infinite
                NumberAnimation { to: 0.25; duration: 420; easing.type: Easing.InOutSine }
                NumberAnimation { to: 1.0; duration: 420; easing.type: Easing.InOutSine }
            }
        }
    }
}
