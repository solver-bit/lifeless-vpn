import QtQuick
import "../../../"

// Пилюля ORBITAL: миниатюрная планета с орбитой, точка статуса и подпись.
OrbitalBarBase {
    id: face

    readonly property real glyph: s(face.isCompact || face.isVertical ? 20 : 22)
    readonly property bool showLabel: !face.isCompact && !face.isVertical

    targetLength: Math.max(s(34), row.implicitWidth + s(14))
    implicitWidth: targetLength
    implicitHeight: s(face.isCompact ? 24 : 28)

    Rectangle {
        id: background
        anchors.fill: parent
        radius: Math.max(0, ThemeBackend.borderRadius - face.s(8))
        color: face.hovered
            ? Qt.alpha(ThemeBackend.surface1, 0.92)
            : Qt.alpha(ThemeBackend.surface0, 0.70)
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

            Item {
                id: emblem
                anchors.verticalCenter: parent.verticalCenter
                width: face.glyph
                height: face.glyph

                Rectangle {
                    anchors.fill: parent
                    radius: width / 2
                    gradient: Gradient {
                        GradientStop { position: 0.0; color: "#26292d" }
                        GradientStop { position: 0.55; color: "#131518" }
                        GradientStop { position: 1.0; color: "#050607" }
                    }
                    border.width: 1
                    border.color: Qt.alpha(ThemeBackend.text, face.serviceActive ? 0.34 : 0.20)
                }

                // Тонкая орбита вокруг планеты.
                Rectangle {
                    anchors.centerIn: parent
                    width: Math.round(face.glyph * 1.46)
                    height: Math.round(face.glyph * 0.54)
                    radius: height / 2
                    color: "transparent"
                    border.width: 1
                    border.color: Qt.alpha(ThemeBackend.text, 0.30)
                    rotation: -22
                    opacity: face.serviceActive ? 0.9 : 0.55
                }

                Rectangle {
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.rightMargin: -face.s(1)
                    anchors.topMargin: -face.s(1)
                    width: face.s(5)
                    height: width
                    radius: width / 2
                    color: face.accent
                    border.width: 1
                    border.color: ThemeBackend.base
                    opacity: face.serviceActive ? 1.0 : 0.7
                }
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                visible: face.showLabel
                text: "ORBITAL"
                color: face.serviceActive
                    ? ThemeBackend.text
                    : Qt.alpha(ThemeBackend.text, 0.55)
                font.family: ThemeBackend.fontFamily
                font.pixelSize: face.s(8)
                font.weight: Font.DemiBold
                font.letterSpacing: face.s(1.4)
                Behavior on color { ColorAnimation { duration: 180 } }
            }
        }
    }
}
