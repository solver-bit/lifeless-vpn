import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import "../../"
import ".."
import "../../reusables"

// Компактный color picker для редактора виджетов: hex-поле,
// круглый HSV-выбор (hue + saturation) и палитра по клику на swatch.
Item {
    id: root

    property var settingData: null
    property var widget: null
    property var widgetData: null
    property var item: null
    property var redactor: null

    readonly property var targetWidget: root.widget || root.widgetData || root.item || null
    readonly property string fallbackColor: (typeof ThemeBackend !== "undefined" && ThemeBackend.mauve) ? String(ThemeBackend.mauve) : "#cba6f7"
    readonly property var palette: ["#cba6f7", "#89b4fa", "#74c7ec", "#94e2d5", "#a6e3a1", "#f9e2af", "#fab387", "#f38ba8", "#f5c2e7", "#cdd6f4"]
    readonly property string currentColor: {
        let w = root.targetWidget;
        if (w && w.widgetColor !== undefined && String(w.widgetColor).length > 0) return String(w.widgetColor);
        if (root.widgetData && root.widgetData.widgetColor !== undefined && String(root.widgetData.widgetColor).length > 0) return String(root.widgetData.widgetColor);
        return root.fallbackColor;
    }

    property bool wheelOpen: false
    onWheelOpenChanged: {
        if (wheelOpen) openWheel();
        else wheelPopup.close();
    }

    function openWheel() {
        let p = root.mapToItem(null, 0, 0);
        wheelPopup.y = (p && p.y > wheelPopup.height + Scaler.s(16))
            ? (-wheelPopup.height - Scaler.s(8))
            : (root.height + Scaler.s(8));
        syncWheel();
        wheelPopup.open();
    }
    property real wheelHue: 0
    property real wheelSat: 1
    property real wheelVal: 1

    implicitWidth: Scaler.s(176)
    implicitHeight: Scaler.s(34)
    z: wheelOpen ? 1000 : 0

    function hsvToRgb(h, s, v) {
        h = ((h % 360) + 360) % 360;
        s = Math.max(0, Math.min(1, s));
        v = Math.max(0, Math.min(1, v));
        let c = v * s;
        let x = c * (1 - Math.abs((h / 60) % 2 - 1));
        let m = v - c;
        let r = 0, g = 0, b = 0;
        if (h < 60) { r = c; g = x; }
        else if (h < 120) { r = x; g = c; }
        else if (h < 180) { g = c; b = x; }
        else if (h < 240) { g = x; b = c; }
        else if (h < 300) { r = x; b = c; }
        else { r = c; b = x; }
        return [Math.round((r + m) * 255), Math.round((g + m) * 255), Math.round((b + m) * 255)];
    }

    function hsvToHex(h, s, v) {
        let c = root.hsvToRgb(h, s, v);
        return "#" + c.map(n => ("0" + n.toString(16)).slice(-2)).join("");
    }

    function rgbToHsv(r, g, b) {
        r /= 255; g /= 255; b /= 255;
        let max = Math.max(r, g, b), min = Math.min(r, g, b);
        let d = max - min;
        let h = 0;
        if (d !== 0) {
            if (max === r) h = 60 * (((g - b) / d) % 6);
            else if (max === g) h = 60 * ((b - r) / d + 2);
            else h = 60 * ((r - g) / d + 4);
        }
        if (h < 0) h += 360;
        return { h: h, s: max === 0 ? 0 : d / max, v: max };
    }

    function parseHsv(value) {
        let s = String(value || "");
        if (!/^#[0-9a-fA-F]{6}$/.test(s)) return { h: 0, s: 1, v: 1 };
        return root.rgbToHsv(
            parseInt(s.substring(1, 3), 16),
            parseInt(s.substring(3, 5), 16),
            parseInt(s.substring(5, 7), 16)
        );
    }

    function sync() {
        hex.text = root.currentColor;
        swatch.color = root.currentColor;
    }

    function syncWheel() {
        let v = root.parseHsv(root.currentColor);
        root.wheelHue = v.h;
        root.wheelSat = v.s;
        root.wheelVal = v.v;
    }

    function applyColor(value) {
        let c = String(value || "").trim();
        if (!/^#[0-9a-fA-F]{6}$/.test(c)) { root.sync(); return; }
        let w = root.targetWidget;
        if (w) {
            try {
                if (w.widgetColor !== undefined) w.widgetColor = c;
                else if (w.accentColor !== undefined) w.accentColor = c;
            } catch (e) {}
        }
        if (root.widgetData) {
            try { root.widgetData.widgetColor = c; } catch (e) {}
        }
        if (root.redactor && typeof root.redactor.setWidgetProperty === "function") {
            root.redactor.setWidgetProperty("widgetColor", c);
        }
        root.sync();
        root.syncWheel();
    }

    function applyHsv() {
        root.applyColor(root.hsvToHex(root.wheelHue, root.wheelSat, root.wheelVal));
    }

    function pickWheel(x, y) {
        let c = wheelCanvas.width / 2;
        let maxR = c - 3;
        let dx = x - c;
        let dy = y - c;
        let len = Math.sqrt(dx * dx + dy * dy);
        root.wheelSat = Math.max(0, Math.min(1, len / maxR));
        root.wheelHue = (Math.atan2(dy, dx) * 180 / Math.PI + 360) % 360;
        root.applyHsv();
    }

    Component.onCompleted: { sync(); syncWheel(); }
    onTargetWidgetChanged: { sync(); syncWheel(); }
    onWidgetDataChanged: { sync(); syncWheel(); }

    Connections {
        target: root.targetWidget
        ignoreUnknownSignals: true
        function onWidgetColorChanged() { root.sync(); root.syncWheel(); }
    }

    Rectangle {
        anchors.fill: parent
        radius: ThemeBackend.borderRadius
        color: colorGlass.active ? "transparent" : ThemeBackend.surface0
        border.width: 1
        border.color: Qt.alpha(ThemeBackend.text, 0.10)

        GlassFill {
            id: colorGlass
            anchors.fill: parent
            radius: parent.radius
            tintColor: ThemeBackend.surface0
            tintAmount: 0.3
        }

        Row {
            anchors.fill: parent
            anchors.leftMargin: Scaler.s(5)
            anchors.rightMargin: Scaler.s(8)
            spacing: Scaler.s(6)

            Rectangle {
                id: swatch
                anchors.verticalCenter: parent.verticalCenter
                width: Scaler.s(22)
                height: width
                radius: width / 2
                color: root.fallbackColor
                border.width: 1
                border.color: Qt.alpha(ThemeBackend.text, 0.30)

                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        root.wheelOpen = !root.wheelOpen;
                        if (root.wheelOpen) root.syncWheel();
                    }
                }
            }

            TextInput {
                id: hex
                anchors.verticalCenter: parent.verticalCenter
                width: parent.width - swatch.width - Scaler.s(6)
                height: parent.height
                verticalAlignment: TextInput.AlignVCenter
                color: ThemeBackend.text
                selectionColor: ThemeBackend.mauve
                selectedTextColor: ThemeBackend.crust
                font.family: ThemeBackend.fontFamily
                font.pixelSize: Scaler.s(11)
                selectByMouse: true
                clip: true
                text: root.currentColor
                onAccepted: root.applyColor(text)
                onEditingFinished: root.applyColor(text)
            }
        }
    }

    Popup {
        id: wheelPopup
        parent: root
        width: Scaler.s(196)
        height: Scaler.s(248)
        padding: 0
        modal: false
        closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside
        x: 0
        y: -height - Scaler.s(8)
        onClosed: root.wheelOpen = false

        background: Rectangle {
            radius: ThemeBackend.borderRadius
            color: ThemeBackend.base
            border.width: 1
            border.color: Qt.alpha(ThemeBackend.text, 0.16)
        }

        contentItem: Item {
            Canvas {
                id: wheelCanvas
                x: Scaler.s(8)
                y: Scaler.s(8)
                width: Scaler.s(180)
                height: width

                onPaint: {
                    let ctx = getContext("2d");
                    ctx.reset();
                    let c = width / 2;
                    let r = width / 2 - 1;
                    let seg = 72;
                    for (let i = 0; i < seg; i++) {
                        let a0 = i * Math.PI * 2 / seg;
                        let a1 = (i + 1) * Math.PI * 2 / seg + 0.002;
                        ctx.beginPath();
                        ctx.moveTo(c, c);
                        ctx.arc(c, c, r, a0, a1);
                        ctx.closePath();
                        ctx.fillStyle = root.hsvToHex(i * 360 / seg, 1, 1);
                        ctx.fill();
                    }
                    let g = ctx.createRadialGradient(c, c, 0, c, c, r);
                    g.addColorStop(0, "rgba(255,255,255,1)");
                    g.addColorStop(0.45, "rgba(255,255,255,0.35)");
                    g.addColorStop(1, "rgba(255,255,255,0)");
                    ctx.fillStyle = g;
                    ctx.beginPath();
                    ctx.arc(c, c, r, 0, Math.PI * 2);
                    ctx.fill();
                    ctx.strokeStyle = "rgba(0,0,0,0.25)";
                    ctx.lineWidth = 1;
                    ctx.beginPath();
                    ctx.arc(c, c, r, 0, Math.PI * 2);
                    ctx.stroke();
                }
            }

            MouseArea {
                anchors.fill: wheelCanvas
                cursorShape: Qt.CrossCursor
                onPressed: mouse => root.pickWheel(mouse.x, mouse.y)
                onPositionChanged: mouse => { if (pressed) root.pickWheel(mouse.x, mouse.y); }
            }

            Rectangle {
                id: wheelMarker
                width: Scaler.s(10)
                height: width
                radius: width / 2
                color: "transparent"
                border.width: 2
                border.color: "#ffffff"
                x: wheelCanvas.x + wheelCanvas.width / 2
                   + Math.cos(root.wheelHue * Math.PI / 180) * root.wheelSat * (wheelCanvas.width / 2 - 4)
                   - width / 2
                y: wheelCanvas.y + wheelCanvas.height / 2
                   + Math.sin(root.wheelHue * Math.PI / 180) * root.wheelSat * (wheelCanvas.height / 2 - 4)
                   - height / 2
            }

            Rectangle {
                id: valueBar
                x: Scaler.s(8)
                y: Scaler.s(196)
                width: Scaler.s(180)
                height: Scaler.s(14)
                radius: height / 2
                border.width: 1
                border.color: Qt.alpha(ThemeBackend.text, 0.20)

                gradient: Gradient {
                    orientation: Gradient.Horizontal
                    GradientStop { position: 0.0; color: "#000000" }
                    GradientStop { position: 1.0; color: root.hsvToHex(root.wheelHue, root.wheelSat, 1.0) }
                }

                Rectangle {
                    width: Scaler.s(10)
                    height: width
                    radius: width / 2
                    x: root.wheelVal * (parent.width - width)
                    anchors.verticalCenter: parent.verticalCenter
                    color: "#ffffff"
                    border.width: 1
                    border.color: Qt.alpha(ThemeBackend.text, 0.45)
                }

                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    function setVal(mx) {
                        root.wheelVal = Math.max(0, Math.min(1, mx / width));
                        root.applyHsv();
                    }
                    onPressed: mouse => setVal(mouse.x)
                    onPositionChanged: mouse => { if (pressed) setVal(mouse.x); }
                }
            }

            Row {
                id: paletteRow
                x: Scaler.s(8)
                y: Scaler.s(220)
                spacing: Scaler.s(3)

                Repeater {
                    model: root.palette

                    delegate: Rectangle {
                        width: Scaler.s(15)
                        height: width
                        radius: width / 2
                        color: modelData
                        border.width: 1
                        border.color: Qt.alpha(ThemeBackend.text, 0.25)

                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.applyColor(modelData)
                        }
                    }
                }
            }

            Text {
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: Scaler.s(6)
                text: "×"
                color: ThemeBackend.subtext0
                font.family: ThemeBackend.fontFamily
                font.pixelSize: Scaler.s(14)
                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.wheelOpen = false
                }
            }
        }
    }
}
