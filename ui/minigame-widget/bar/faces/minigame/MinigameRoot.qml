import QtQuick
import "."

// Переключатель мини-игр: сначала выбор, «Змейка» — первый и приоритетный вариант.
Item {
    id: root

    signal closeRequested()

    property string mode: "choose"

    function showChooser() {
        mode = "choose";
    }

    function choose(id) {
        mode = (id === "snake" || id === "tower") ? id : "choose";
    }

    function drop() {
        if (gameLoader.item && typeof gameLoader.item.drop === "function") gameLoader.item.drop();
    }

    function reset() {
        if (gameLoader.item && typeof gameLoader.item.reset === "function") gameLoader.item.reset();
    }

    function stateText() {
        if (gameLoader.item && typeof gameLoader.item.stateText === "function") return gameLoader.item.stateText();
        return JSON.stringify({ mode: mode });
    }

    GameChooser {
        anchors.fill: parent
        visible: root.mode === "choose"
        onPicked: id => root.choose(id)
        onCloseRequested: root.closeRequested()
    }

    Loader {
        id: gameLoader
        anchors.fill: parent
        active: root.mode !== "choose"
        sourceComponent: root.mode === "snake" ? snakeComponent : towerComponent

        onLoaded: {
            if (!item) return;
            item.showBack = true;
            item.closeRequested.connect(function() { root.closeRequested(); });
            item.backRequested.connect(function() { root.showChooser(); });
        }
    }

    Component {
        id: snakeComponent
        SnakeGame {}
    }

    Component {
        id: towerComponent
        StackGame {}
    }
}
