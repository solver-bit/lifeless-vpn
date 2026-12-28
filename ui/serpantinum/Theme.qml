pragma Singleton
import QtQuick
import ".."

// Adapter: inside Serpantinum uses the live ThemeBackend (Obsidian/Matugen),
// so the widget follows the shell theme automatically.
QtObject {
    id: root

    readonly property color base: ThemeBackend.base
    readonly property color mantle: ThemeBackend.mantle
    readonly property color crust: ThemeBackend.crust
    readonly property color surface0: ThemeBackend.surface0
    readonly property color surface1: ThemeBackend.surface1
    readonly property color surface2: ThemeBackend.surface2
    readonly property color overlay0: ThemeBackend.overlay0
    readonly property color overlay1: ThemeBackend.overlay1
    readonly property color overlay2: ThemeBackend.overlay2
    readonly property color text: ThemeBackend.text
    readonly property color subtext0: ThemeBackend.subtext0
    readonly property color subtext1: ThemeBackend.subtext1

    readonly property color accent: ThemeBackend.blue
    readonly property color success: ThemeBackend.green
    readonly property color warning: ThemeBackend.peach
    readonly property color danger: ThemeBackend.red

    readonly property color line: Qt.rgba(ThemeBackend.text.r, ThemeBackend.text.g, ThemeBackend.text.b, 0.14)
    readonly property color lineStrong: Qt.rgba(ThemeBackend.text.r, ThemeBackend.text.g, ThemeBackend.text.b, 0.26)
    readonly property color panel: Qt.rgba(ThemeBackend.base.r, ThemeBackend.base.g, ThemeBackend.base.b, 0.90)

    readonly property int radius: ThemeBackend.borderRadius
    readonly property int smallRadius: Math.max(8, ThemeBackend.borderRadius - 6)

    readonly property string fontFamily: ThemeBackend.fontFamily
    readonly property string iconFont: ThemeBackend.iconFont

    readonly property int labelSize: 9
    readonly property int bodySize: 12
    readonly property int titleSize: 14
    readonly property int heroSize: 52

    function alpha(c, a) {
        return Qt.rgba(c.r, c.g, c.b, a);
    }
}
