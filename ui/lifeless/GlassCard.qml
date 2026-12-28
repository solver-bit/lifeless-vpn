import QtQuick
import QtQuick.Effects
import "."

Rectangle {
    id: root

    radius: Theme.radius
    color: Qt.rgba(Theme.base.r, Theme.base.g, Theme.base.b, 0.86)
    border.width: 1
    border.color: Theme.line
    clip: false

    gradient: Gradient {
        GradientStop { position: 0.0; color: Theme.surface0 }
        GradientStop { position: 0.18; color: Theme.mantle }
        GradientStop { position: 1.0; color: Theme.base }
    }

    layer.enabled: true
    layer.effect: MultiEffect {
        shadowEnabled: true
        shadowColor: "#000000"
        shadowBlur: 1.0
        shadowOpacity: 0.85
        shadowVerticalOffset: 18
        shadowHorizontalOffset: 0
    }

    Rectangle {
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.margins: 1
        height: 1
        radius: parent.radius
        color: Theme.lineStrong
        opacity: 0.7
    }

    Rectangle {
        anchors.fill: parent
        anchors.margins: 1
        radius: parent.radius - 1
        color: "transparent"
        border.width: 1
        border.color: Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.05)
    }
}
