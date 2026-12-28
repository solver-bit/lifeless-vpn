import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import Quickshell
import Quickshell.Io
import "../../../"
import "../../../reusables"

// «Башня»: блок ходит над башней, клик ставит его. Чем точнее — тем выше.
Item {
    id: game

    signal closeRequested()
    signal backRequested()

    property bool showBack: true
    property var blocks: []
    property int score: 0
    property int best: 0
    property int perfectStreak: 0
    property bool running: false
    property bool gameOver: false
    property bool soundOn: true
    property bool stateReady: false

    property real curX: 0
    property real curW: 0
    property real scroll: 0
    property real slideDuration: 850
    property real flash: 0
    property string flashText: ""

    readonly property real blockH: s(22)
    readonly property real baseW: s(176)
    readonly property real boardW: board.width > 0 ? board.width : s(292)
    readonly property real baseY: board.height > 0 ? board.height - s(26) - blockH : s(208)

    function s(v) {
        if (typeof Scaler !== "undefined" && typeof Scaler.s === "function") return Math.round(Scaler.s(v));
        return v;
    }

    function blockColor(index) {
        let colors = [
            ThemeBackend.green,
            ThemeBackend.blue,
            ThemeBackend.mauve,
            ThemeBackend.peach,
            ThemeBackend.yellow,
            ThemeBackend.teal,
            ThemeBackend.sapphire
        ];
        return colors[index % colors.length];
    }

    function playDrop() {
        if (!soundOn) return;
        if (typeof Sounds !== "undefined") Sounds.playSfx("system/quick_click.wav", 0.45);
    }

    function saveBest() {
        if (!stateReady) return;
        try {
            stateFile.setText(JSON.stringify({ best: game.best }));
        } catch (e) {}
    }

    function reset() {
        blocks = [{ x: (boardW - baseW) / 2, w: baseW, color: blockColor(0), born: false, perfect: false }];
        score = 0;
        perfectStreak = 0;
        gameOver = false;
        running = true;
        scroll = 0;
        curW = baseW;
        curX = s(6);
        slideDuration = 850;
        flash = 0;
        flashText = "";
        Qt.callLater(function() { slide.restart(); });
    }

    function endGame() {
        running = false;
        gameOver = true;
        slide.stop();
        if (score > best) best = score;
        saveBest();
    }

    function drop() {
        if (!running || gameOver) return;
        let last = blocks[blocks.length - 1];
        if (!last) return;

        let left = Math.max(curX, last.x);
        let right = Math.min(curX + curW, last.x + last.w);
        let w = right - left;
        if (w <= 1) {
            endGame();
            return;
        }

        let perfect = Math.abs(w - curW) < 1.5;
        let next = blocks.slice();
        next.push({
            x: left,
            w: w,
            color: blockColor(next.length),
            born: true,
            perfect: perfect
        });
        blocks = next;

        if (perfect) {
            perfectStreak++;
            score += 2 + perfectStreak;
            flashText = "ИДЕАЛЬНО";
            flashAnim.restart();
        } else {
            perfectStreak = 0;
            score += 1;
        }
        if (score > best) best = score;

        let top = baseY - blocks.length * blockH + scroll;
        if (top < s(44)) scroll += blockH;

        curW = w;
        curX = (blocks.length % 2 === 0) ? s(6) : boardW - curW - s(6);
        slideDuration = Math.max(330, 860 - score * 14);
        slide.restart();
        playDrop();
    }

    function stateText() {
        return JSON.stringify({
            running: running,
            gameOver: gameOver,
            score: score,
            best: best,
            blocks: blocks.length,
            curW: Math.round(curW)
        });
    }

    SequentialAnimation {
        id: slide
        loops: Animation.Infinite
        NumberAnimation {
            target: game
            property: "curX"
            from: game.s(6)
            to: game.boardW - game.curW - game.s(6)
            duration: game.slideDuration
            easing.type: Easing.InOutSine
        }
        NumberAnimation {
            target: game
            property: "curX"
            from: game.boardW - game.curW - game.s(6)
            to: game.s(6)
            duration: game.slideDuration
            easing.type: Easing.InOutSine
        }
    }

    SequentialAnimation {
        id: flashAnim
        NumberAnimation { target: game; property: "flash"; from: 1; to: 0; duration: 620; easing.type: Easing.OutCubic }
    }

    FileView {
        id: stateFile
        printErrors: false
        path: (typeof Caching !== "undefined" ? Caching.getStateDir("minigame") : "/tmp") + "/state.json"
        onLoaded: {
            try {
                let data = JSON.parse(text());
                game.best = Math.max(game.best, Number(data.best || 0));
            } catch (e) {}
            game.stateReady = true;
        }
        onLoadFailed: game.stateReady = true
    }

    onBestChanged: saveBest()

    Component.onCompleted: reset()

    Rectangle {
        id: card
        anchors.fill: parent
        radius: Math.max(s(12), ThemeBackend.clampedBorderRadius)
        color: Qt.alpha(ThemeBackend.surface0, 0.96)
        border.width: 1
        border.color: Qt.alpha(ThemeBackend.peach, 0.28)
        clip: true

        WallpaperBlur {
            anchors.fill: parent
            radius: card.radius
            z: -1
        }

        Rectangle {
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.top: parent.top
            anchors.topMargin: s(10)
            width: parent.width - s(28)
            height: s(1)
            radius: height / 2
            color: Qt.alpha(ThemeBackend.peach, 0.55)
        }
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: s(12)
        spacing: s(5)

        RowLayout {
            Layout.fillWidth: true
            Layout.preferredHeight: s(30)
            spacing: s(8)

            Text {
                visible: game.showBack
                text: "‹"
                color: backArea.containsMouse ? ThemeBackend.text : ThemeBackend.overlay1
                font.family: ThemeBackend.fontFamily
                font.pixelSize: s(18)
                MouseArea {
                    id: backArea
                    anchors.fill: parent
                    anchors.margins: -s(6)
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: game.backRequested()
                }
            }

            // Мини-башня в заголовке.
            Item {
                Layout.preferredWidth: s(24)
                Layout.preferredHeight: s(26)

                Rectangle {
                    anchors.horizontalCenter: parent.horizontalCenter
                    y: s(1)
                    width: s(18)
                    height: s(5)
                    radius: s(2)
                    color: ThemeBackend.peach
                }
                Rectangle {
                    anchors.horizontalCenter: parent.horizontalCenter
                    y: s(9)
                    width: s(13)
                    height: s(5)
                    radius: s(2)
                    color: ThemeBackend.mauve
                }
                Rectangle {
                    anchors.horizontalCenter: parent.horizontalCenter
                    y: s(17)
                    width: s(8)
                    height: s(5)
                    radius: s(2)
                    color: ThemeBackend.green
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                spacing: s(0)
                Text {
                    Layout.fillWidth: true
                    text: "БАШНЯ"
                    color: ThemeBackend.peach
                    font.family: ThemeBackend.fontFamily
                    font.pixelSize: s(8.5)
                    font.letterSpacing: 1.5
                    font.weight: Font.Bold
                }
                Text {
                    Layout.fillWidth: true
                    text: "клик — поставить блок"
                    color: ThemeBackend.overlay1
                    font.family: ThemeBackend.fontFamily
                    font.pixelSize: s(6.8)
                    elide: Text.ElideRight
                }
            }

            Text {
                text: "×"
                color: closeArea.containsMouse ? ThemeBackend.text : ThemeBackend.overlay1
                font.family: ThemeBackend.fontFamily
                font.pixelSize: s(17)
                MouseArea {
                    id: closeArea
                    anchors.fill: parent
                    anchors.margins: -s(6)
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: game.closeRequested()
                }
            }
        }

        RowLayout {
            Layout.fillWidth: true
            Layout.preferredHeight: s(24)
            spacing: s(6)

            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: s(22)
                radius: height / 2
                color: Qt.alpha(ThemeBackend.surface1, 0.48)

                Row {
                    anchors.centerIn: parent
                    spacing: s(6)
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "СЧЁТ"
                        color: ThemeBackend.overlay1
                        font.family: ThemeBackend.fontFamily
                        font.pixelSize: s(5.5)
                        font.letterSpacing: 0.8
                    }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: String(game.score)
                        color: ThemeBackend.text
                        font.family: ThemeBackend.fontFamily
                        font.pixelSize: s(10)
                        font.weight: Font.Bold
                    }
                }
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: s(22)
                radius: height / 2
                color: Qt.alpha(ThemeBackend.surface1, 0.32)

                Row {
                    anchors.centerIn: parent
                    spacing: s(6)
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "РЕКОРД"
                        color: ThemeBackend.overlay1
                        font.family: ThemeBackend.fontFamily
                        font.pixelSize: s(5.5)
                        font.letterSpacing: 0.8
                    }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: String(game.best)
                        color: ThemeBackend.subtext0
                        font.family: ThemeBackend.fontFamily
                        font.pixelSize: s(10)
                        font.weight: Font.Bold
                    }
                }
            }
        }

        Item {
            id: board
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.minimumHeight: s(250)
            clip: true

            Rectangle {
                anchors.fill: parent
                radius: s(12)
                color: Qt.alpha(ThemeBackend.surface1, 0.32)
                border.width: 1
                border.color: Qt.alpha(ThemeBackend.text, 0.07)
            }

            Repeater {
                model: 4
                Rectangle {
                    x: s(12)
                    y: s(16) + index * (board.height - s(28)) / 4
                    width: board.width - s(24)
                    height: s(1)
                    color: Qt.alpha(ThemeBackend.text, 0.035)
                }
            }

            Rectangle {
                anchors.horizontalCenter: parent.horizontalCenter
                y: s(10)
                width: s(1)
                height: parent.height - s(20)
                color: Qt.alpha(ThemeBackend.text, 0.035)
            }

            Text {
                anchors.centerIn: parent
                text: "СТРОЙ БАШНЮ"
                color: ThemeBackend.text
                opacity: game.blocks.length <= 1 ? 0.045 : 0.0
                font.family: ThemeBackend.fontFamily
                font.pixelSize: s(11)
                font.letterSpacing: 1.6
                font.weight: Font.Bold
            }

            Repeater {
                model: game.blocks
                delegate: Rectangle {
                    required property int index
                    required property var modelData

                    x: modelData.x
                    y: game.baseY - index * game.blockH + game.scroll
                    width: modelData.w
                    height: game.blockH - s(2)
                    radius: s(4)
                    color: modelData.color
                    border.width: modelData.perfect ? 1 : 0
                    border.color: Qt.lighter(ThemeBackend.text, 1.1)
                    opacity: 0.92
                    scale: modelData.born ? 1.0 : 1.0
                    Behavior on y { NumberAnimation { duration: 130; easing.type: Easing.OutCubic } }

                    Component.onCompleted: {
                        if (modelData.born) {
                            scale = 0.78;
                            birthAnim.start();
                        }
                    }

                    SequentialAnimation {
                        id: birthAnim
                        NumberAnimation { target: parent; property: "scale"; from: 0.78; to: 1.0; duration: 180; easing.type: Easing.OutBack }
                    }
                }
            }

            Rectangle {
                id: currentGlow
                visible: game.running && !game.gameOver
                x: game.curX - s(3)
                y: game.baseY - game.blocks.length * game.blockH + game.scroll - s(3)
                width: game.curW + s(6)
                height: game.blockH + s(4)
                radius: s(6)
                color: Qt.alpha(ThemeBackend.peach, 0.18)
                Behavior on y { NumberAnimation { duration: 130; easing.type: Easing.OutCubic } }
                Behavior on width { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
            }

            Rectangle {
                id: currentBlock
                visible: game.running && !game.gameOver
                x: game.curX
                y: game.baseY - game.blocks.length * game.blockH + game.scroll
                width: game.curW
                height: game.blockH - s(2)
                radius: s(4)
                color: Qt.lighter(ThemeBackend.peach, 1.08)
                border.width: 2
                border.color: Qt.lighter(ThemeBackend.peach, 1.35)
                opacity: 1.0
                z: 3
                Behavior on y { NumberAnimation { duration: 130; easing.type: Easing.OutCubic } }
                Behavior on width { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
                Behavior on x { enabled: !slide.running; NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }
            }

            Text {
                visible: game.running && !game.gameOver
                x: game.curX + game.curW / 2 - width / 2
                y: game.baseY - game.blocks.length * game.blockH + game.scroll - s(15)
                text: "▾"
                color: ThemeBackend.peach
                font.family: ThemeBackend.fontFamily
                font.pixelSize: s(9)
                Behavior on y { NumberAnimation { duration: 130; easing.type: Easing.OutCubic } }
            }

            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                y: s(24)
                text: game.flashText
                color: ThemeBackend.peach
                opacity: game.flash
                font.family: ThemeBackend.fontFamily
                font.pixelSize: s(8)
                font.letterSpacing: 1.4
                font.weight: Font.Bold
            }

            MouseArea {
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: game.drop()
            }

            Rectangle {
                anchors.fill: parent
                radius: s(12)
                color: Qt.alpha(ThemeBackend.base, 0.72)
                visible: game.gameOver

                Column {
                    anchors.centerIn: parent
                    spacing: s(7)
                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: "ПРОМАХ"
                        color: ThemeBackend.peach
                        font.family: ThemeBackend.fontFamily
                        font.pixelSize: s(14)
                        font.letterSpacing: 1.8
                        font.weight: Font.Bold
                    }
                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: "счёт: " + game.score
                        color: ThemeBackend.text
                        font.family: ThemeBackend.fontFamily
                        font.pixelSize: s(8)
                    }
                    Rectangle {
                        anchors.horizontalCenter: parent.horizontalCenter
                        width: s(86)
                        height: s(28)
                        radius: height / 2
                        color: Qt.alpha(ThemeBackend.peach, 0.14)
                        border.width: 1
                        border.color: Qt.alpha(ThemeBackend.peach, 0.4)
                        Text {
                            anchors.centerIn: parent
                            text: "ЕЩЁ"
                            color: ThemeBackend.peach
                            font.family: ThemeBackend.fontFamily
                            font.pixelSize: s(7)
                            font.letterSpacing: 1.0
                            font.weight: Font.Bold
                        }
                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: game.reset()
                        }
                    }
                }
            }
        }

        RowLayout {
            Layout.fillWidth: true
            Layout.preferredHeight: s(34)
            spacing: s(7)

            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: s(34)
                radius: height / 2
                color: dropArea.containsMouse ? Qt.alpha(ThemeBackend.peach, 0.22) : Qt.alpha(ThemeBackend.peach, 0.11)
                border.width: 1
                border.color: Qt.alpha(ThemeBackend.peach, 0.36)
                Behavior on color { ColorAnimation { duration: 150 } }

                Text {
                    anchors.centerIn: parent
                    text: game.gameOver ? "ЗАНОВО" : "ПОСТАВИТЬ"
                    color: ThemeBackend.peach
                    font.family: ThemeBackend.fontFamily
                    font.pixelSize: s(7)
                    font.letterSpacing: 0.9
                    font.weight: Font.Bold
                }
                MouseArea {
                    id: dropArea
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: game.gameOver ? game.reset() : game.drop()
                }
            }

            Rectangle {
                Layout.preferredWidth: s(34)
                Layout.preferredHeight: s(34)
                radius: s(10)
                color: resetArea.containsMouse ? Qt.alpha(ThemeBackend.text, 0.10) : "transparent"
                border.width: 1
                border.color: Qt.alpha(ThemeBackend.text, 0.12)

                Text {
                    anchors.centerIn: parent
                    text: "󰑐"
                    color: resetArea.containsMouse ? ThemeBackend.text : ThemeBackend.subtext0
                    font.family: ThemeBackend.iconFont
                    font.pixelSize: s(13)
                }
                MouseArea {
                    id: resetArea
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: game.reset()
                }
            }

            Rectangle {
                Layout.preferredWidth: s(30)
                Layout.preferredHeight: s(34)
                radius: s(10)
                color: soundArea.containsMouse ? Qt.alpha(ThemeBackend.text, 0.10) : "transparent"
                border.width: 1
                border.color: Qt.alpha(ThemeBackend.text, 0.12)

                Text {
                    anchors.centerIn: parent
                    text: "♪"
                    opacity: game.soundOn ? 1.0 : 0.28
                    color: game.soundOn ? ThemeBackend.peach : ThemeBackend.overlay1
                    font.family: ThemeBackend.fontFamily
                    font.pixelSize: s(12)
                }
                MouseArea {
                    id: soundArea
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: game.soundOn = !game.soundOn
                }
            }
        }
    }
}
