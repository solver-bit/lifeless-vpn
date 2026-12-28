import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import "reusables"

// Независимый от NotificationManager попап OpenCode: не смотрит на DND,
// живёт в отдельном слое, красится текущей темой Serpantinum.
PanelWindow {
    id: root

    property var queue: []
    property var current: null
    property bool closing: false
    property bool hovered: false
    property real reveal: 0
    property real life: 1
    property string serverKey: "c2lkZWNhcg"

    readonly property var item: current || ({})
    readonly property color accent: {
        let o = root.item.outcome || "succeeded";
        if (o === "failed") return ThemeBackend.red;
        if (o === "interrupted") return ThemeBackend.yellow;
        return ThemeBackend.mauve;
    }
    readonly property string statusText: {
        let o = root.item.outcome || "succeeded";
        if (o === "failed") return "ОШИБКА";
        if (o === "interrupted") return "ПРЕРВАНО";
        return "ЗАДАЧА ЗАВЕРШЕНА";
    }
    readonly property string titleText: root.item.title ? String(root.item.title) : "OpenCode"
    readonly property string outcomeText: {
        let o = root.item.outcome || "succeeded";
        if (o === "failed") return "ОШИБКА";
        if (o === "interrupted") return "ПРЕРВАНО";
        return "ГОТОВО";
    }
    readonly property string metaText: {
        let a = root.item.agent ? String(root.item.agent) : "agent";
        let p = root.item.project ? String(root.item.project) : "";
        return p ? (a + " · " + p) : a;
    }
    readonly property string soundFile: {
        let payloadSound = root.item.sound ? String(root.item.sound) : "";
        if (payloadSound) return payloadSound;
        let custom = Quickshell.env("OPENCODE_NOTIFY_SOUND") || "";
        if (custom) return custom;
        let base = (typeof Caching !== "undefined" && Caching.serpantinumDir)
            ? Caching.serpantinumDir
            : ((Quickshell.env("HOME") || "") + "/.local/share/serpantinum/src");
        return base + "/assets/sounds/notifications/Progress.wav";
    }

    function s(v) { return Scaler.s(v); }
    readonly property real ui: Math.max(0.78, Math.min(1.16, Math.min(width / 300, height / 190)))
    function fs(v) { return Math.max(6, Math.round(root.s(v * ui))); }

    function enqueue(payload) {
        let data;
        try {
            data = JSON.parse(String(payload || ""));
        } catch (e) {
            console.warn("opencode-notify: bad payload", e);
            return;
        }
        if (!data || !data.sessionID) return;
        let q = root.queue.slice();
        q.push(data);
        root.queue = q;
        if (root.current === null) root.next();
    }

    function next() {
        if (root.queue.length === 0) {
            root.current = null;
            return;
        }
        let q = root.queue.slice();
        let item = q.shift();
        root.queue = q;
        root.current = item;
        root.closing = false;
        root.hovered = false;
        root.reveal = 0;
        root.life = 1;
        lifeAnim.stop();
        Qt.callLater(function() {
            root.reveal = 1;
            root.life = 1;
            lifeAnim.restart();
            iconPulse.restart();
        });
        root.playSound();
    }

    function dismiss() {
        if (root.current === null || root.closing) return;
        root.closing = true;
        lifeAnim.stop();
        iconPulse.stop();
        if (root.reveal <= 0.01) root.finishClose();
        else root.reveal = 0;
    }

    function finishClose() {
        root.current = null;
        root.closing = false;
        Qt.callLater(function() { root.next(); });
    }

    function playSound() {
        if (root.soundFile) Quickshell.execDetached(["paplay", root.soundFile]);
    }

    function openCurrent() {
        if (!root.current) return;
        let item = root.current;
        let url = item.deepLink ? String(item.deepLink) : "";
        if (!url && item.sessionID) {
            let key = item.serverKey ? String(item.serverKey) : root.serverKey;
            url = "opencode://server/" + key + "/session/" + String(item.sessionID);
        }
        if (url) {
            Quickshell.execDetached([
                "hyprctl", "repl",
                "local w=hl.get_window(\"class:ai.opencode.desktop\"); if w then hl.dispatch(hl.dsp.focus({window=w})) end; return \"ok\""
            ]);
            Quickshell.execDetached(["xdg-open", url]);
        }
        root.dismiss();
    }

    readonly property var targetScreen: {
        let name = Quickshell.env("OPENCODE_NOTIFY_MONITOR") || "";
        let list = Quickshell.screens || [];
        if (name) {
            for (let i = 0; i < list.length; i++) {
                if (list[i] && list[i].name === name) return list[i];
            }
        }
        return list.length > 0 ? list[0] : null;
    }

    screen: targetScreen
    visible: current !== null
    color: "transparent"
    anchors.top: true
    anchors.right: true
    // Тост занимает ровно место карточки OpenCode: так уведомление не
    // закрывает её шапку, а заменяет содержимое на время показа. Прямоугольник
    // берём из layout.json текущего монитора, поэтому тост следует за
    // карточкой, если её переставить в редакторе.
    property var cardRect: null

    function readCardRect() {
        try {
            let data = JSON.parse(layoutFile.text() || "[]");
            for (let i = 0; i < data.length; i++) {
                let w = data[i];
                if (!w) continue;
                if ((w.type || w.wType) === "opencode") {
                    root.cardRect = { x: w.wX, y: w.wY, w: w.wWidth, h: w.wHeight };
                    return;
                }
            }
        } catch (e) {
            // Нет layout.json или он ещё пишется — оставляем запасную геометрию.
        }
        root.cardRect = null;
    }

    FileView {
        id: layoutFile
        path: (typeof Caching !== "undefined" && Caching.getStateDir && root.screen)
            ? Caching.getStateDir("widgets/" + root.screen.name) + "/layout.json"
            : ""
        watchChanges: true
        onLoaded: root.readCardRect()
        onFileChanged: root.readCardRect()
    }

    readonly property real cardX: cardRect ? cardRect.x : (screen ? screen.width - 260 : 1660)
    readonly property real cardY: cardRect ? cardRect.y : 56
    readonly property real cardW: cardRect ? cardRect.w : 240
    readonly property real cardH: cardRect ? cardRect.h : 182

    margins.top: cardY
    margins.right: (screen ? screen.width : 1920) - cardX - cardW
    implicitWidth: cardW
    implicitHeight: cardH
    exclusionMode: ExclusionMode.Ignore
    focusable: false
    WlrLayershell.namespace: "opencode-notify"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
    mask: Region { item: card }

    IpcHandler {
        target: "opencode-notify"

        function notify(payload: string): void { root.enqueue(payload); }
        function hide(): void { root.dismiss(); }
        function ping(): string { return "ok"; }
    }

    Behavior on reveal {
        NumberAnimation {
            duration: root.closing ? 260 : 420
            easing.type: root.closing ? Easing.InCubic : Easing.OutCubic
        }
    }

    onRevealChanged: {
        if (root.closing && root.reveal <= 0.001) root.finishClose();
    }

    onHoveredChanged: {
        if (root.current === null || root.closing) return;
        if (root.hovered) lifeAnim.pause();
        else if (root.life > 0) lifeAnim.resume();
    }

    NumberAnimation {
        id: lifeAnim
        target: root
        property: "life"
        from: 1
        to: 0
        duration: 9000
        easing.type: Easing.Linear
        onFinished: root.dismiss()
    }

    SequentialAnimation {
        id: iconPulse
        loops: Animation.Infinite
        NumberAnimation {
            target: iconBox
            property: "scale"
            from: 1
            to: 1.045
            duration: 800
            easing.type: Easing.InOutQuad
        }
        NumberAnimation {
            target: iconBox
            property: "scale"
            from: 1.045
            to: 1
            duration: 800
            easing.type: Easing.InOutQuad
        }
    }

    Item {
        id: card
        width: root.width
        height: root.height
        x: (1 - root.reveal) * (root.width + root.s(18))
        opacity: root.reveal
        scale: 0.94 + 0.06 * root.reveal
        transformOrigin: Item.Right

        Rectangle {
            id: bg
            anchors.fill: parent
            radius: Math.max(root.s(10), ThemeBackend.clampedBorderRadius)
            color: Qt.alpha(ThemeBackend.surface0, ThemeBackend.elementOpacity)
            border.width: 1
            border.color: root.hovered
                ? Qt.alpha(root.accent, 0.48)
                : Qt.alpha(ThemeBackend.text, 0.10)
            clip: true
            Behavior on border.color { ColorAnimation { duration: 180 } }

            WallpaperBlur {
                anchors.fill: parent
                radius: bg.radius
                z: -1
            }
        }

        Rectangle {
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.top: parent.top
            anchors.topMargin: root.s(10)
            width: parent.width - root.s(28)
            height: root.s(1)
            radius: height / 2
            color: Qt.alpha(root.accent, 0.28)
        }

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: root.s(12)
            spacing: root.s(7)

            RowLayout {
                Layout.fillWidth: true
                Layout.preferredHeight: root.s(28)
                spacing: root.s(8)

                Rectangle {
                    id: iconBox
                    Layout.preferredWidth: root.s(28)
                    Layout.preferredHeight: root.s(28)
                    radius: Math.max(0, bg.radius - root.s(7))
                    color: Qt.alpha(root.accent, 0.10)
                    border.width: 1
                    border.color: Qt.alpha(root.accent, 0.30)

                    Image {
                        anchors.fill: parent
                        anchors.margins: root.s(4)
                        source: Qt.resolvedUrl("opencode-notify/opencode.png")
                        sourceSize.width: root.s(64)
                        sourceSize.height: root.s(64)
                        fillMode: Image.PreserveAspectFit
                        smooth: true
                        asynchronous: true
                    }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: root.s(1)

                    Text {
                        Layout.fillWidth: true
                        text: "OPENCODE"
                        color: ThemeBackend.text
                        font.family: ThemeBackend.fontFamily || "sans-serif"
                        font.pixelSize: root.fs(8.5)
                        font.letterSpacing: 1.6
                        font.weight: Font.Bold
                        elide: Text.ElideRight
                    }

                    Text {
                        Layout.fillWidth: true
                        text: root.statusText
                        color: root.accent
                        font.family: ThemeBackend.fontFamily || "sans-serif"
                        font.pixelSize: root.fs(5.8)
                        font.letterSpacing: 1.0
                        font.weight: Font.Bold
                        elide: Text.ElideRight
                    }
                }

                Text {
                    id: closeButton
                    Layout.alignment: Qt.AlignTop
                    text: "×"
                    color: closeArea.containsMouse ? ThemeBackend.text : ThemeBackend.subtext0
                    font.family: ThemeBackend.fontFamily || "sans-serif"
                    font.pixelSize: root.s(14)
                    z: 4

                    MouseArea {
                        id: closeArea
                        anchors.fill: parent
                        anchors.margins: -root.s(6)
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.dismiss()
                    }
                }
            }

            Text {
                Layout.fillWidth: true
                text: root.titleText
                textFormat: Text.PlainText
                color: ThemeBackend.text
                font.family: ThemeBackend.fontFamily || "sans-serif"
                font.pixelSize: root.fs(12)
                font.weight: Font.Bold
                wrapMode: Text.Wrap
                maximumLineCount: 2
                elide: Text.ElideRight
            }

            Item { Layout.fillHeight: true }

            // Нижний блок повторяет сетку карточки: три колонки с подписями,
            // поэтому тост читается как та же панель, а не пустая плашка.
            RowLayout {
                Layout.fillWidth: true
                Layout.preferredHeight: root.s(27)
                spacing: root.s(10)

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: root.s(1)
                    Text {
                        text: "ПРОЕКТ"
                        color: ThemeBackend.overlay1
                        font.family: ThemeBackend.fontFamily || "sans-serif"
                        font.pixelSize: root.fs(5.6)
                        font.letterSpacing: 1.1
                    }
                    Text {
                        Layout.fillWidth: true
                        text: root.item.project ? String(root.item.project) : "—"
                        textFormat: Text.PlainText
                        color: ThemeBackend.text
                        font.family: ThemeBackend.fontFamily || "sans-serif"
                        font.pixelSize: root.fs(11)
                        font.weight: Font.Medium
                        elide: Text.ElideRight
                    }
                }

                Rectangle { width: 1; height: root.s(20); color: ThemeBackend.line }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: root.s(1)
                    Text {
                        text: "АГЕНТ"
                        color: ThemeBackend.overlay1
                        font.family: ThemeBackend.fontFamily || "sans-serif"
                        font.pixelSize: root.fs(5.6)
                        font.letterSpacing: 1.1
                    }
                    Text {
                        Layout.fillWidth: true
                        text: root.item.agent ? String(root.item.agent) : "—"
                        textFormat: Text.PlainText
                        color: ThemeBackend.text
                        font.family: ThemeBackend.fontFamily || "sans-serif"
                        font.pixelSize: root.fs(11)
                        font.weight: Font.Medium
                        elide: Text.ElideRight
                    }
                }

                Rectangle { width: 1; height: root.s(20); color: ThemeBackend.line }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: root.s(1)
                    Text {
                        text: "СТАТУС"
                        color: ThemeBackend.overlay1
                        font.family: ThemeBackend.fontFamily || "sans-serif"
                        font.pixelSize: root.fs(5.6)
                        font.letterSpacing: 1.1
                    }
                    Text {
                        Layout.fillWidth: true
                        text: root.outcomeText
                        color: root.accent
                        font.family: ThemeBackend.fontFamily || "sans-serif"
                        font.pixelSize: root.fs(11)
                        font.weight: Font.Medium
                        elide: Text.ElideRight
                    }
                }
            }

            RowLayout {
                Layout.fillWidth: true
                Layout.preferredHeight: root.s(11)
                spacing: root.s(6)

                Text {
                    Layout.fillWidth: true
                    text: "ТОЛЬКО ЧТО"
                    color: ThemeBackend.overlay1
                    font.family: ThemeBackend.fontFamily || "sans-serif"
                    font.pixelSize: root.fs(6.2)
                    elide: Text.ElideRight
                }

                Text {
                    text: "ОТКРЫТЬ →"
                    color: root.hovered ? root.accent : ThemeBackend.subtext0
                    font.family: ThemeBackend.fontFamily || "sans-serif"
                    font.pixelSize: root.fs(6.2)
                    font.letterSpacing: 0.6
                    font.weight: Font.Bold
                    Behavior on color { ColorAnimation { duration: 160 } }
                }
            }
        }

        Rectangle {
            id: progressLine
            anchors.left: parent.left
            anchors.bottom: parent.bottom
            anchors.leftMargin: root.s(12)
            width: (parent.width - root.s(24)) * root.life
            height: root.s(2)
            radius: height / 2
            color: root.accent
            opacity: 0.55
        }

        MouseArea {
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            z: 1
            onEntered: root.hovered = true
            onExited: root.hovered = false
            onClicked: root.openCurrent()
        }
    }
}
