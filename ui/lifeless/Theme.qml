pragma Singleton
import QtQuick

QtObject {
    id: root

    // Serpantinum "Obsidian" preset + Hyprland-friendly fallbacks.
    readonly property string fontFamily: "ComicShannsMono Nerd Font"
    readonly property string iconFont: "ComicShannsMono Nerd Font"
    readonly property int radius: 16
    readonly property int smallRadius: 10

    readonly property color base: "#000000"
    readonly property color mantle: "#050505"
    readonly property color crust: "#000000"
    readonly property color surface0: "#1a1a1a"
    readonly property color surface1: "#2a2a2a"
    readonly property color surface2: "#3a3a3a"
    readonly property color overlay0: "#5a5a5a"
    readonly property color overlay1: "#7a7a7a"
    readonly property color overlay2: "#9a9a9a"
    readonly property color text: "#ffffff"
    readonly property color subtext0: "#a0a0a0"
    readonly property color subtext1: "#c0c0c0"

    readonly property color accent: "#ffffff"
    readonly property color success: "#ffffff"
    readonly property color warning: "#cccccc"
    readonly property color danger: "#a0a0a0"

    readonly property color line: "#24ffffff"
    readonly property color lineStrong: "#42ffffff"
    readonly property color panel: "#e6000000"

    readonly property int labelSize: 9
    readonly property int bodySize: 12
    readonly property int titleSize: 14
    readonly property int heroSize: 52

    function alpha(c, a) {
        return Qt.rgba(c.r, c.g, c.b, a);
    }
}
