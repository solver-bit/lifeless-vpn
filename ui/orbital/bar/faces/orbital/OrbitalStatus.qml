import QtQuick
import "../../../"

// Статус-капсула ORBITAL: название и состояние (LIVE/OFF).
OrbitalBarBase {
    id: face

    readonly property string stateText: face.serviceActive ? "LIVE" : "OFF"

    targetLength: Math.max(s(40), row.implicitWidth + s(18))
    implicitWidth: targetLength
    implicitHeight: s(face.isCompact ? 24 : 27)

    Rectangle {
        anchors.fill: parent
        radius: height / 2
        color: face.hovered
            ? Qt.alpha(ThemeBackend.surface1, 0.92)
            : Qt.alpha(ThemeBackend.surface0, 0.72)
        border.width: 1
        border.color: face.hovered
            ? Qt.alpha(face.accent, 0.55)
            : Qt.alpha(ThemeBackend.text, 0.12)
        Behavior on color { ColorAnimation { duration: 180 } }
        Behavior on border.color { ColorAnimation { duration: 180 } }

        Row {
            id: row
            anchors.centerIn: parent
            spacing: face.s(6)

            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: face.s(7)
                height: width
                radius: width / 2
                color: face.accent

                SequentialAnimation on opacity {
                    running: face.serviceActive
                    loops: Animation.Infinite
                    NumberAnimation { to: 0.35; duration: 900; easing.type: Easing.InOutSine }
                    NumberAnimation { to: 1.0; duration: 900; easing.type: Easing.InOutSine }
                }
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: "ORBITAL"
                color: ThemeBackend.text
                font.family: ThemeBackend.fontFamily
                font.pixelSize: face.s(8)
                font.weight: Font.DemiBold
                font.letterSpacing: face.s(1.3)
            }

            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: 1
                height: face.s(10)
                color: Qt.alpha(ThemeBackend.text, 0.15)
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: face.stateText
                color: face.serviceActive
                    ? face.accent
                    : Qt.alpha(ThemeBackend.text, 0.5)
                font.family: ThemeBackend.fontFamily
                font.pixelSize: face.s(8)
                font.weight: Font.Bold
                font.letterSpacing: face.s(0.8)
                Behavior on color { ColorAnimation { duration: 180 } }
            }
        }
    }
}
