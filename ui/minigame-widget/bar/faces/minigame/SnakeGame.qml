import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import Quickshell
import Quickshell.Io
import "../../../"
import "../../../reusables"

// «Змейка»: классика на сетке 16×16. Управление — стрелки/WASD, свайп или D-pad.
Item {
    id: game

    signal closeRequested()
    signal backRequested()

    property bool showBack: true
    property bool running: false
    property bool started: false
    property bool gameOver: false
    property int score: 0
    property int best: 0
    property int speed: 150
    property bool stateReady: false

    property var snake: []
    property var food: ({ x: 10, y: 8 })
    property var dir: ({ x: 1, y: 0 })
    property var nextDir: ({ x: 1, y: 0 })

    readonly property int gridSize: 16
    readonly property real cell: board.width > 0 && board.height > 0
        ? Math.max(10, Math.floor(Math.min((board.width - s(18)) / gridSize, (board.height - s(18)) / gridSize)))
        : s(16)
    readonly property real originX: board.width > 0 ? Math.round((board.width - cell * gridSize) / 2) : 0
    readonly property real originY: board.height > 0 ? Math.round((board.height - cell * gridSize) / 2) : 0

    function s(v) {
        if (typeof Scaler !== "undefined" && typeof Scaler.s === "function") return Math.round(Scaler.s(v));
        return v;
    }

    function saveBest() {
        if (!stateReady) return;
        try { stateFile.setText(JSON.stringify({ best: game.best })); } catch (e) {}
    }

    function spawnFood() {
        let free = [];
        for (let y = 0; y < gridSize; y++) {
            for (let x = 0; x < gridSize; x++) {
                let used = false;
                for (let i = 0; i < snake.length; i++) {
                    if (snake[i].x === x && snake[i].y === y) { used = true; break; }
                }
                if (!used) free.push({ x: x, y: y });
            }
        }
        if (free.length === 0) return null;
        return free[Math.floor(Math.random() * free.length)];
    }

    function syncModel() {
        while (snakeModel.count > snake.length) snakeModel.remove(snakeModel.count - 1);
        while (snakeModel.count < snake.length) {
            let item = snake[snakeModel.count];
            snakeModel.append({ cellX: item.x, cellY: item.y });
        }
        for (let i = 0; i < snake.length; i++) {
            let item = snake[i];
            snakeModel.setProperty(i, "cellX", item.x);
            snakeModel.setProperty(i, "cellY", item.y);
        }
    }

    function reset() {
        snake = [{ x: 8, y: 8 }, { x: 7, y: 8 }, { x: 6, y: 8 }];
        dir = { x: 1, y: 0 };
        nextDir = { x: 1, y: 0 };
        score = 0;
        speed = 150;
        gameOver = false;
        started = false;
        running = false;
        snakeModel.clear();
        syncModel();
        food = spawnFood() || { x: 10, y: 8 };
        timer.interval = speed;
        timer.stop();
        forceActiveFocus();
    }

    function start() {
        if (started || gameOver) return;
        started = true;
        running = true;
        timer.start();
    }

    function endGame() {
        running = false;
        gameOver = true;
        timer.stop();
        if (score > best) best = score;
        saveBest();
        if (typeof Sounds !== "undefined") Sounds.playSfx("network/error.wav", 0.55);
    }

    function setDir(x, y) {
        if (!started) start();
        if (!running || gameOver) return;
        if (x === -dir.x && y === -dir.y) return;
        nextDir = { x: x, y: y };
    }

    function tick() {
        if (!running || gameOver) return;
        dir = nextDir;
        let head = { x: snake[0].x + dir.x, y: snake[0].y + dir.y };
        if (head.x < 0 || head.x >= gridSize || head.y < 0 || head.y >= gridSize) {
            endGame();
            return;
        }
        let eating = head.x === food.x && head.y === food.y;
        let limit = eating ? snake.length : snake.length - 1;
        for (let i = 0; i < limit; i++) {
            if (snake[i].x === head.x && snake[i].y === head.y) {
                endGame();
                return;
            }
        }
        let next = [head].concat(snake);
        if (!eating) next.pop();
        snake = next;
        if (eating) {
            score++;
            if (score > best) best = score;
            speed = Math.max(78, 150 - score * 4);
            timer.interval = speed;
            food = spawnFood() || { x: -1, y: -1 };
            if (typeof Sounds !== "undefined") Sounds.playSfx("system/quick_click.wav", 0.4);
            if (!food || food.x < 0) { endGame(); return; }
        }
        syncModel();
    }

    function stateText() {
        return JSON.stringify({
            running: running,
            gameOver: gameOver,
            started: started,
            score: score,
            best: best,
            length: snake.length,
            food: food
        });
    }

    Timer {
        id: timer
        interval: game.speed
        repeat: true
        running: game.running && !game.gameOver
        onTriggered: game.tick()
    }

    FileView {
        id: stateFile
        printErrors: false
        path: (typeof Caching !== "undefined" ? Caching.getStateDir("minigame") : "/tmp") + "/snake.json"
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

    Component.onCompleted: { reset(); forceActiveFocus(); }

    focus: true
    Keys.onPressed: event => {
        if (event.key === Qt.Key_Left || event.key === Qt.Key_A) { game.setDir(-1, 0); event.accepted = true; }
        else if (event.key === Qt.Key_Right || event.key === Qt.Key_D) { game.setDir(1, 0); event.accepted = true; }
        else if (event.key === Qt.Key_Up || event.key === Qt.Key_W) { game.setDir(0, -1); event.accepted = true; }
        else if (event.key === Qt.Key_Down || event.key === Qt.Key_S) { game.setDir(0, 1); event.accepted = true; }
    }

    Rectangle {
        id: card
        anchors.fill: parent
        radius: Math.max(s(12), ThemeBackend.clampedBorderRadius)
        color: Qt.alpha(ThemeBackend.surface0, 0.96)
        border.width: 1
        border.color: Qt.alpha(ThemeBackend.green, 0.28)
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
            color: Qt.alpha(ThemeBackend.green, 0.55)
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

            Item {
                Layout.preferredWidth: s(24)
                Layout.preferredHeight: s(26)

                Rectangle {
                    x: s(1); y: s(3); width: s(6); height: s(6); radius: s(2); color: ThemeBackend.green
                }
                Rectangle {
                    x: s(8); y: s(8); width: s(6); height: s(6); radius: s(2); color: ThemeBackend.green
                }
                Rectangle {
                    x: s(15); y: s(13); width: s(6); height: s(6); radius: s(2); color: ThemeBackend.green
                }
                Rectangle {
                    x: s(8); y: s(17); width: s(6); height: s(6); radius: s(2); color: ThemeBackend.mauve
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                spacing: s(0)
                Text {
                    Layout.fillWidth: true
                    text: "ЗМЕЙКА"
                    color: ThemeBackend.green
                    font.family: ThemeBackend.fontFamily
                    font.pixelSize: s(8.5)
                    font.letterSpacing: 1.5
                    font.weight: Font.Bold
                }
                Text {
                    Layout.fillWidth: true
                    text: "стрелки / свайп · классика"
                    color: ThemeBackend.overlay1
                    font.family: ThemeBackend.fontFamily
                    font.pixelSize: s(6.6)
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
                model: game.gridSize + 1
                Rectangle {
                    x: game.originX + index * game.cell
                    y: game.originY
                    width: s(1)
                    height: game.cell * game.gridSize
                    color: Qt.alpha(ThemeBackend.text, 0.035)
                }
            }
            Repeater {
                model: game.gridSize + 1
                Rectangle {
                    x: game.originX
                    y: game.originY + index * game.cell
                    width: game.cell * game.gridSize
                    height: s(1)
                    color: Qt.alpha(ThemeBackend.text, 0.035)
                }
            }

            ListModel { id: snakeModel }

            Repeater {
                model: snakeModel
                delegate: Rectangle {
                    required property int index
                    required property int cellX
                    required property int cellY
                    x: game.originX + cellX * game.cell
                    y: game.originY + cellY * game.cell
                    width: game.cell - s(2)
                    height: width
                    radius: s(3)
                    color: index === 0
                        ? Qt.lighter(ThemeBackend.green, 1.12)
                        : (index % 2 === 0 ? ThemeBackend.green : Qt.darker(ThemeBackend.green, 1.08))
                    Behavior on x { NumberAnimation { duration: 95; easing.type: Easing.Linear } }
                    Behavior on y { NumberAnimation { duration: 95; easing.type: Easing.Linear } }
                }
            }

            Rectangle {
                visible: game.food && game.food.x >= 0
                x: game.originX + game.food.x * game.cell + s(2)
                y: game.originY + game.food.y * game.cell + s(2)
                width: game.cell - s(4)
                height: width
                radius: width / 2
                color: ThemeBackend.peach
                border.width: 1
                border.color: Qt.lighter(ThemeBackend.peach, 1.2)
                scale: 1.0

                SequentialAnimation on scale {
                    loops: Animation.Infinite
                    running: game.running
                    NumberAnimation { to: 1.18; duration: 620; easing.type: Easing.InOutSine }
                    NumberAnimation { to: 0.92; duration: 620; easing.type: Easing.InOutSine }
                }
            }

            MouseArea {
                id: swipe
                anchors.fill: parent
                property real sx: 0
                property real sy: 0
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onPressed: mouse => { sx = mouse.x; sy = mouse.y; game.forceActiveFocus(); }
                onReleased: mouse => {
                    let dx = mouse.x - sx;
                    let dy = mouse.y - sy;
                    if (Math.abs(dx) > Math.abs(dy) && Math.abs(dx) > s(12)) game.setDir(dx > 0 ? 1 : -1, 0);
                    else if (Math.abs(dy) > s(12)) game.setDir(0, dy > 0 ? 1 : -1);
                    else if (!game.started) game.start();
                }
            }

            Rectangle {
                anchors.fill: parent
                radius: s(12)
                color: Qt.alpha(ThemeBackend.base, 0.58)
                visible: !game.started && !game.gameOver
                Column {
                    anchors.centerIn: parent
                    spacing: s(6)
                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: "ЗМЕЙКА"
                        color: ThemeBackend.green
                        font.family: ThemeBackend.fontFamily
                        font.pixelSize: s(13)
                        font.letterSpacing: 1.6
                        font.weight: Font.Bold
                    }
                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: "стрелка, свайп или D-pad — старт"
                        color: ThemeBackend.text
                        font.family: ThemeBackend.fontFamily
                        font.pixelSize: s(7)
                    }
                }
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
                        text: "ИГРА ОКОНЧЕНА"
                        color: ThemeBackend.green
                        font.family: ThemeBackend.fontFamily
                        font.pixelSize: s(12)
                        font.letterSpacing: 1.4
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
                        color: Qt.alpha(ThemeBackend.green, 0.14)
                        border.width: 1
                        border.color: Qt.alpha(ThemeBackend.green, 0.4)
                        Text {
                            anchors.centerIn: parent
                            text: "ЕЩЁ"
                            color: ThemeBackend.green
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
            spacing: s(5)

            Repeater {
                model: [
                    { icon: "←", dx: -1, dy: 0, label: "влево" },
                    { icon: "↑", dx: 0, dy: -1, label: "вверх" },
                    { icon: "↓", dx: 0, dy: 1, label: "вниз" },
                    { icon: "→", dx: 1, dy: 0, label: "вправо" }
                ]
                delegate: Rectangle {
                    required property var modelData
                    Layout.preferredWidth: s(30)
                    Layout.preferredHeight: s(34)
                    radius: s(9)
                    color: dirArea.containsMouse ? Qt.alpha(ThemeBackend.green, 0.18) : Qt.alpha(ThemeBackend.surface1, 0.32)
                    border.width: 1
                    border.color: Qt.alpha(ThemeBackend.text, 0.10)
                    Text {
                        anchors.centerIn: parent
                        text: modelData.icon
                        color: ThemeBackend.text
                        font.family: ThemeBackend.fontFamily
                        font.pixelSize: s(12)
                    }
                    MouseArea {
                        id: dirArea
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: { game.setDir(modelData.dx, modelData.dy); game.forceActiveFocus(); }
                    }
                }
            }

            Item { Layout.fillWidth: true }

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
        }
    }
}
