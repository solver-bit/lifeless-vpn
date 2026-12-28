import QtQuick
import Quickshell
import "../../../"
import "../../../reusables"
import "../../"
import "."

// Диспетчер bar-вариантов VPN. BarModule загружает этот файл,
// а он — конкретный вариант из BarModuleRegistry.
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
    property int configRevision: 0

    Connections {
        target: (typeof Config !== "undefined") ? Config : null
        function onSettingsLoaded() { root.configRevision++; }
        function onRawSettingsChanged() { root.configRevision++; }
    }

    readonly property string vpnStyle: {
        let dummy = root.configRevision;
        if (activeTarget && activeTarget.variant) return activeTarget.variant;
        return BarModuleRegistry.getModuleVariant("vpn");
    }

    readonly property real targetLength: inner.item
        ? (inner.item.targetLength !== undefined
            ? inner.item.targetLength
            : (isVertical ? inner.item.implicitHeight : inner.item.implicitWidth))
        : s(36)

    implicitWidth: isVertical ? (parent ? parent.width : 0) : targetLength
    implicitHeight: isVertical ? targetLength : (parent ? parent.height : 0)

    function s(val) {
        if (barWindow && typeof barWindow.cs === "function") return barWindow.cs(val);
        if (barWindow && typeof barWindow.s === "function") return barWindow.s(val);
        if (typeof Scaler !== "undefined" && typeof Scaler.s === "function") return Math.round(Scaler.s(val));
        return val;
    }

    Loader {
        id: inner
        anchors.fill: parent
        source: BarModuleRegistry.variantFaceFile("vpn", root.vpnStyle)
        onLoaded: {
            if (item) {
                item.widget = root;
                item.module = root.module;
            }
        }
    }

    Binding {
        target: inner.item
        property: "widget"
        value: root
    }
    Binding {
        target: inner.item
        property: "module"
        value: root.module
    }
}
