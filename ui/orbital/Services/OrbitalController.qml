import QtQuick

Item {
    id: controller
    visible: false
    width: 0
    height: 0

    property bool focused: false
    property real clock: 0
    property real focusBlend: 0
    property real focusSpeed: 0.45
    property real focusYaw: 9.0
    property real motion: 1.0

    readonly property real systemYaw: focusBlend * focusYaw

    function toggleFocus() {
        focused = !focused;
    }

    function exitFocus() {
        focused = false;
    }

    onFocusedChanged: focusBlend = focused ? 1.0 : 0.0

    Behavior on focusBlend {
        NumberAnimation { duration: 1100; easing.type: Easing.InOutCubic }
    }

    // Часы сцены: 1 единица = 1 секунда. Обновляемся 30 раз в секунду,
    // а не на каждом кадре vsync — движение орбит всё равно плавное,
    // зато процесс не жжёт CPU, пока ORBITAL просто лежит на рабочем столе.
    property double epoch: Date.now()

    Timer {
        interval: 33
        repeat: true
        running: true
        triggeredOnStart: true
        onTriggered: controller.clock = (Date.now() - controller.epoch) / 1000.0
    }
}
