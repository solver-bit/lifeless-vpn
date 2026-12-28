import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import Quickshell
import Quickshell.Io
import "../"
import "../../"
import "../../reusables"

// Вкладка «ORBITAL» в настройках Serpantinum.
//
// Настройки пишутся в Config под ключом "orbital". Отдельный процесс ORBITAL
// читает ~/.config/serpantinum/settings.json и применяет изменения на лету,
// поэтому перезапуск нужен только для смены самого бинарника/каталога.
GuideTab {
    id: tabRoot
    deferredStages: 2

    property var defaults: ({
        "enabled": true,
        "autostart": true,
        "layout": {
            "panelWidth": 600,
            "planetDiameter": 268,
            "centerOffsetX": 36,
            "centerOffsetY": 18,
            "bottomClearance": 118
        },
        "planet": {
            "detail": 1.0,
            "rotationSeconds": 210,
            "atmosphere": 1.0,
            "glow": 0.72
        },
        "orbits": [
            { "radius": 1.40, "eccentricity": 0.10, "inclination": 17, "node": 16, "speed": 0.085, "phase": 0.55 },
            { "radius": 1.64, "eccentricity": 0.16, "inclination": -33, "node": 61, "speed": 0.062, "phase": 2.40 },
            { "radius": 1.88, "eccentricity": 0.07, "inclination": 51, "node": -22, "speed": 0.046, "phase": 4.15 }
        ],
        "satellites": {
            "size": 40,
            "iconSize": 21,
            "pageAllApps": true,
            "applications": [
                "firefox",
                "kitty",
                "org.gnome.Nautilus",
                "code",
                "discord",
                "steam",
                "org.telegram.desktop"
            ]
        },
        "particles": { "density": 1.0, "opacity": 0.42 },
        "motion": { "intensity": 1.0, "focusSpeedFactor": 0.45, "systemYawOnFocus": 9.0 }
    })

    property var orbital: ({})
    property bool serviceActive: false
    property bool serviceEnabled: false
    property int addAppIndex: 0
    property var pending: ({})

    readonly property var lay: (orbital.layout && typeof orbital.layout === "object") ? orbital.layout : defaults.layout
    readonly property var world: (orbital.planet && typeof orbital.planet === "object") ? orbital.planet : defaults.planet
    readonly property var sats: (orbital.satellites && typeof orbital.satellites === "object") ? orbital.satellites : defaults.satellites
    readonly property var parts: (orbital.particles && typeof orbital.particles === "object") ? orbital.particles : defaults.particles
    readonly property var mot: (orbital.motion && typeof orbital.motion === "object") ? orbital.motion : defaults.motion
    readonly property var orbitList: (orbital.orbits && orbital.orbits.length > 0) ? orbital.orbits : defaults.orbits
    readonly property var appsList: (sats.applications && sats.applications.length > 0) ? sats.applications : defaults.satellites.applications

    readonly property bool liveEnabled: orbital.enabled === undefined ? true : Boolean(orbital.enabled)
    readonly property bool liveAutostart: orbital.autostart === undefined ? true : Boolean(orbital.autostart)

    readonly property var appEntries: (typeof DesktopEntries !== "undefined"
        && DesktopEntries.applications && DesktopEntries.applications.values)
        ? DesktopEntries.applications.values : []
    readonly property var appOptions: {
        var out = [];
        for (var i = 0; i < appEntries.length; i++)
            out.push(appEntries[i].name ? appEntries[i].name : appEntries[i].id);
        return out;
    }

    function s(value) {
        return tabRoot.rootObj ? tabRoot.rootObj.s(value) : value;
    }

    function clone(value) {
        return (value === null || typeof value !== "object") ? value : JSON.parse(JSON.stringify(value));
    }

    function deepMerge(target, source) {
        if (!source || typeof source !== "object")
            return target;
        for (var k in source) {
            var v = source[k];
            if (v && typeof v === "object" && !Array.isArray(v)
                && target[k] && typeof target[k] === "object" && !Array.isArray(target[k])) {
                tabRoot.deepMerge(target[k], v);
            } else {
                target[k] = clone(v);
            }
        }
        return target;
    }

    function compose() {
        var out = clone(defaults);
        if (orbital && typeof orbital === "object")
            deepMerge(out, orbital);
        return out;
    }

    function setIn(obj, parts, value) {
        var cur = obj;
        for (var i = 0; i < parts.length - 1; i++) {
            var p = parts[i];
            if (cur[p] === undefined || cur[p] === null || typeof cur[p] !== "object") {
                cur[p] = /^\d+$/.test(parts[i + 1]) ? [] : {};
            }
            cur = cur[p];
        }
        cur[parts[parts.length - 1]] = value;
    }

    function putNow(path, value) {
        var cur = compose();
        setIn(cur, String(path).split("."), value);
        orbital = cur;
        Config.setSetting("orbital", cur);
    }

    function put(path, value) {
        pending[String(path)] = value;
        flushTimer.restart();
    }

    function sync() {
        var s = (typeof Config !== "undefined" && Config.getSetting)
            ? Config.getSetting("orbital", defaults) : defaults;
        if (!s || typeof s !== "object")
            s = defaults;
        orbital = s;
    }

    function refreshStatus() {
        activeProbe.running = false;
        enabledProbe.running = false;
        activeProbe.running = true;
        enabledProbe.running = true;
    }

    function setRunning(on) {
        putNow("enabled", Boolean(on));
        Quickshell.execDetached(["systemctl", "--user", on ? "start" : "stop", "orbital.service"]);
        refreshStatus();
    }

    function restart() {
        putNow("enabled", true);
        Quickshell.execDetached(["systemctl", "--user", "restart", "orbital.service"]);
        refreshStatus();
    }

    function setAutostart(on) {
        putNow("autostart", Boolean(on));
        Quickshell.execDetached(["systemctl", "--user", on ? "enable" : "disable", "orbital.service"]);
        refreshStatus();
    }

    function addApp() {
        var e = tabRoot.appEntries[tabRoot.addAppIndex];
        if (!e)
            return;
        var id = String(e.id || "").replace(/\.desktop$/, "");
        if (id === "")
            return;
        var list = clone(tabRoot.appsList);
        if (list.indexOf(id) !== -1 || list.length >= 7)
            return;
        list.push(id);
        tabRoot.putNow("satellites.applications", list);
    }

    function removeApp(index) {
        var list = clone(tabRoot.appsList);
        if (list.length <= 5 || index < 0 || index >= list.length)
            return;
        list.splice(index, 1);
        tabRoot.putNow("satellites.applications", list);
    }

    function appEntry(id) {
        if (typeof DesktopEntries === "undefined")
            return null;
        return DesktopEntries.byId(id) || DesktopEntries.byId(String(id).replace(/\.desktop$/, "")) || null;
    }

    function appName(id) {
        var e = appEntry(id);
        return e && e.name ? e.name : id;
    }

    function appIcon(id) {
        var e = appEntry(id);
        if (!e || !e.icon || typeof Quickshell.iconPath !== "function")
            return "";
        return Quickshell.iconPath(e.icon, true) || "";
    }

    function addOrbit() {
        var list = clone(tabRoot.orbitList);
        if (list.length >= 4)
            return;
        list.push({ radius: 2.10, eccentricity: 0.05, inclination: 0, node: 0, speed: 0.040, phase: 1.00 });
        tabRoot.putNow("orbits", list);
    }

    function removeOrbit(index) {
        var list = clone(tabRoot.orbitList);
        if (list.length <= 1 || index < 0 || index >= list.length)
            return;
        list.splice(index, 1);
        tabRoot.putNow("orbits", list);
    }

    function resetAll() {
        putNow("layout", clone(defaults.layout));
        putNow("planet", clone(defaults.planet));
        putNow("orbits", clone(defaults.orbits));
        putNow("satellites", clone(defaults.satellites));
        putNow("particles", clone(defaults.particles));
        putNow("motion", clone(defaults.motion));
    }

    Timer {
        id: flushTimer
        interval: 140
        repeat: false
        onTriggered: {
            var cur = tabRoot.compose();
            for (var k in tabRoot.pending)
                tabRoot.setIn(cur, k.split("."), tabRoot.pending[k]);
            tabRoot.pending = ({});
            tabRoot.orbital = cur;
            Config.setSetting("orbital", cur);
        }
    }

    Process {
        id: activeProbe
        command: ["systemctl", "--user", "is-active", "orbital.service"]
        stdout: SplitParser {
            onRead: data => tabRoot.serviceActive = String(data).trim() === "active"
        }
        onExited: function(code) { tabRoot.serviceActive = (code === 0); }
    }

    Process {
        id: enabledProbe
        command: ["systemctl", "--user", "is-enabled", "orbital.service"]
        stdout: SplitParser {
            onRead: data => tabRoot.serviceEnabled = String(data).trim() === "enabled"
        }
        onExited: function(code) { tabRoot.serviceEnabled = (code === 0); }
    }

    Timer {
        interval: 2500
        repeat: true
        running: tabRoot.visible
        triggeredOnStart: true
        onTriggered: tabRoot.refreshStatus()
    }

    onVisibleChanged: if (visible) { sync(); refreshStatus(); }
    Component.onCompleted: { sync(); refreshStatus(); }

    Connections {
        target: typeof Config !== "undefined" ? Config : null
        ignoreUnknownSignals: true
        function onSettingsLoaded() { if (tabRoot.visible) tabRoot.sync(); }
    }

    Flickable {
        anchors.fill: parent
        contentWidth: width
        contentHeight: col.implicitHeight + tabRoot.s(40)
        clip: true
        boundsBehavior: Flickable.StopAtBounds

        ColumnLayout {
            id: col
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.leftMargin: tabRoot.s(24)
            anchors.rightMargin: tabRoot.s(24)
            anchors.topMargin: tabRoot.s(16)
            spacing: tabRoot.s(14)

            Item {
                Layout.fillWidth: true
                Layout.preferredHeight: head.implicitHeight + tabRoot.s(8)

                ColumnLayout {
                    id: head
                    anchors.left: parent.left
                    anchors.right: parent.right
                    spacing: tabRoot.s(4)

                    Text {
                        text: "ORBITAL"
                        color: ThemeBackend.text
                        font.family: ThemeBackend.fontFamily
                        font.pixelSize: tabRoot.s(22)
                        font.bold: true
                        font.letterSpacing: tabRoot.s(3)
                    }
                    Text {
                        Layout.fillWidth: true
                        text: I18n.t("guide.orbital.desc", "Процедурный 3D-лаунчер на левой части рабочего стола. Настройки применяются на лету.")
                        color: ThemeBackend.subtext0
                        font.family: ThemeBackend.fontFamily
                        font.pixelSize: tabRoot.s(11)
                        wrapMode: Text.WordWrap
                    }
                }
            }

            SettingsBlob {
                SettingsRow {
                    rootObj: tabRoot.rootObj
                    icon: "󰐥"
                    title: I18n.t("guide.orbital.running.title", "Запущен")
                    description: tabRoot.serviceActive
                        ? I18n.t("guide.orbital.running.on", "Слой ORBITAL активен на рабочем столе")
                        : I18n.t("guide.orbital.running.off", "Процесс остановлен, рабочий стол свободен")

                    Toggle {
                        Layout.alignment: Qt.AlignRight | Qt.AlignVCenter
                        checked: tabRoot.liveEnabled
                        accentColor: ThemeBackend.mauve
                        baseColor: ThemeBackend.surface1
                        handleColor: ThemeBackend.crust
                        handleOffColor: ThemeBackend.text
                        onToggled: function(val) { tabRoot.setRunning(val); }
                    }
                }

                SettingsRow {
                    rootObj: tabRoot.rootObj
                    icon: "󰒲"
                    title: I18n.t("guide.orbital.autostart.title", "Автозапуск")
                    description: I18n.t("guide.orbital.autostart.desc", "Поднимать ORBITAL вместе с сессией через systemd user unit")

                    Toggle {
                        Layout.alignment: Qt.AlignRight | Qt.AlignVCenter
                        checked: tabRoot.liveAutostart
                        accentColor: ThemeBackend.mauve
                        baseColor: ThemeBackend.surface1
                        handleColor: ThemeBackend.crust
                        handleOffColor: ThemeBackend.text
                        onToggled: function(val) { tabRoot.setAutostart(val); }
                    }
                }

                SettingsRow {
                    rootObj: tabRoot.rootObj
                    icon: "󰑓"
                    title: I18n.t("guide.orbital.restart.title", "Перезапустить")
                    description: I18n.t("guide.orbital.restart.desc", "Нужно после обновления файлов, не после смены настроек")

                    IconButton {
                        Layout.alignment: Qt.AlignRight | Qt.AlignVCenter
                        size: tabRoot.s(32)
                        cornerRadius: ThemeBackend.borderRadius
                        buttonIcon: "󰑓"
                        iconFontSize: tabRoot.s(16)
                        accentColor: ThemeBackend.surface1
                        textColor: ThemeBackend.text
                        onClicked: tabRoot.restart()
                    }
                }
            }

            Text {
                Layout.topMargin: tabRoot.s(6)
                text: I18n.t("guide.orbital.layout", "КОМПОЗИЦИЯ")
                color: ThemeBackend.subtext0
                font.family: ThemeBackend.fontFamily
                font.pixelSize: tabRoot.s(10)
                font.bold: true
                font.letterSpacing: tabRoot.s(1.5)
            }

            SettingsBlob {
                SettingsRow {
                    rootObj: tabRoot.rootObj
                    icon: "󰍹"
                    title: I18n.t("guide.orbital.width.title", "Ширина панели")
                    description: I18n.t("guide.orbital.width.desc", "Сколько места слева занимает система")

                    NumberSelector {
                        Layout.alignment: Qt.AlignRight | Qt.AlignVCenter
                        implicitWidth: tabRoot.s(150)
                        implicitHeight: tabRoot.s(32)
                        from: 360; to: 800; stepSize: 10; decimals: 0; suffix: "px"
                        value: tabRoot.lay.panelWidth
                        baseColor: ThemeBackend.surface0
                        accentColor: ThemeBackend.mauve
                        buttonColor: ThemeBackend.surface1
                        buttonTextColor: ThemeBackend.text
                        textColor: ThemeBackend.text
                        subTextColor: ThemeBackend.subtext0
                        borderColor: Qt.alpha(ThemeBackend.surface2, 0.6)
                        cornerRadius: ThemeBackend.borderRadius
                        fontFamily: ThemeBackend.fontFamily
                        fontPixelSize: tabRoot.s(11)
                        onTriggered: tabRoot.put("layout.panelWidth", Math.round(value))
                    }
                }

                SettingsRow {
                    rootObj: tabRoot.rootObj
                    icon: "󰀻"
                    title: I18n.t("guide.orbital.diameter.title", "Диаметр планеты")
                    description: I18n.t("guide.orbital.diameter.desc", "Размер обсидиановой планеты")

                    NumberSelector {
                        Layout.alignment: Qt.AlignRight | Qt.AlignVCenter
                        implicitWidth: tabRoot.s(150)
                        implicitHeight: tabRoot.s(32)
                        from: 180; to: 320; stepSize: 2; decimals: 0; suffix: "px"
                        value: tabRoot.lay.planetDiameter
                        baseColor: ThemeBackend.surface0
                        accentColor: ThemeBackend.mauve
                        buttonColor: ThemeBackend.surface1
                        buttonTextColor: ThemeBackend.text
                        textColor: ThemeBackend.text
                        subTextColor: ThemeBackend.subtext0
                        borderColor: Qt.alpha(ThemeBackend.surface2, 0.6)
                        cornerRadius: ThemeBackend.borderRadius
                        fontFamily: ThemeBackend.fontFamily
                        fontPixelSize: tabRoot.s(11)
                        onTriggered: tabRoot.put("layout.planetDiameter", Math.round(value))
                    }
                }

                SettingsRow {
                    rootObj: tabRoot.rootObj
                    icon: "󰁔"
                    title: I18n.t("guide.orbital.offset.title", "Смещение по вертикали")
                    description: I18n.t("guide.orbital.offset.desc", "Отрицательное значение поднимает систему выше")

                    NumberSelector {
                        Layout.alignment: Qt.AlignRight | Qt.AlignVCenter
                        implicitWidth: tabRoot.s(150)
                        implicitHeight: tabRoot.s(32)
                        from: -120; to: 120; stepSize: 2; decimals: 0; suffix: "px"
                        value: tabRoot.lay.centerOffsetY
                        baseColor: ThemeBackend.surface0
                        accentColor: ThemeBackend.mauve
                        buttonColor: ThemeBackend.surface1
                        buttonTextColor: ThemeBackend.text
                        textColor: ThemeBackend.text
                        subTextColor: ThemeBackend.subtext0
                        borderColor: Qt.alpha(ThemeBackend.surface2, 0.6)
                        cornerRadius: ThemeBackend.borderRadius
                        fontFamily: ThemeBackend.fontFamily
                        fontPixelSize: tabRoot.s(11)
                        onTriggered: tabRoot.put("layout.centerOffsetY", Math.round(value))
                    }
                }
            }

            Text {
                Layout.topMargin: tabRoot.s(6)
                text: I18n.t("guide.orbital.planet", "ПЛАНЕТА")
                color: ThemeBackend.subtext0
                font.family: ThemeBackend.fontFamily
                font.pixelSize: tabRoot.s(10)
                font.bold: true
                font.letterSpacing: tabRoot.s(1.5)
            }

            SettingsBlob {
                SettingsRow {
                    rootObj: tabRoot.rootObj
                    icon: "󰦨"
                    title: I18n.t("guide.orbital.rotation.title", "Оборот")
                    description: I18n.t("guide.orbital.rotation.desc", "Секунд на один полный оборот")

                    NumberSelector {
                        Layout.alignment: Qt.AlignRight | Qt.AlignVCenter
                        implicitWidth: tabRoot.s(150)
                        implicitHeight: tabRoot.s(32)
                        from: 30; to: 900; stepSize: 10; decimals: 0; suffix: "с"
                        value: tabRoot.world.rotationSeconds
                        baseColor: ThemeBackend.surface0
                        accentColor: ThemeBackend.mauve
                        buttonColor: ThemeBackend.surface1
                        buttonTextColor: ThemeBackend.text
                        textColor: ThemeBackend.text
                        subTextColor: ThemeBackend.subtext0
                        borderColor: Qt.alpha(ThemeBackend.surface2, 0.6)
                        cornerRadius: ThemeBackend.borderRadius
                        fontFamily: ThemeBackend.fontFamily
                        fontPixelSize: tabRoot.s(11)
                        onTriggered: tabRoot.put("planet.rotationSeconds", Math.round(value))
                    }
                }

                SettingsRow {
                    rootObj: tabRoot.rootObj
                    icon: "󰖨"
                    title: I18n.t("guide.orbital.atmosphere.title", "Атмосфера")
                    description: I18n.t("guide.orbital.atmosphere.desc", "Яркость лимба и короны")

                    NumberSelector {
                        Layout.alignment: Qt.AlignRight | Qt.AlignVCenter
                        implicitWidth: tabRoot.s(150)
                        implicitHeight: tabRoot.s(32)
                        from: 0; to: 1.6; stepSize: 0.05; decimals: 2
                        value: tabRoot.world.atmosphere
                        baseColor: ThemeBackend.surface0
                        accentColor: ThemeBackend.mauve
                        buttonColor: ThemeBackend.surface1
                        buttonTextColor: ThemeBackend.text
                        textColor: ThemeBackend.text
                        subTextColor: ThemeBackend.subtext0
                        borderColor: Qt.alpha(ThemeBackend.surface2, 0.6)
                        cornerRadius: ThemeBackend.borderRadius
                        fontFamily: ThemeBackend.fontFamily
                        fontPixelSize: tabRoot.s(11)
                        onTriggered: tabRoot.put("planet.atmosphere", value)
                    }
                }

                SettingsRow {
                    rootObj: tabRoot.rootObj
                    icon: "󰛩"
                    title: I18n.t("guide.orbital.glow.title", "Свечение")
                    description: I18n.t("guide.orbital.glow.desc", "Плотность мягкой короны за планетой")

                    NumberSelector {
                        Layout.alignment: Qt.AlignRight | Qt.AlignVCenter
                        implicitWidth: tabRoot.s(150)
                        implicitHeight: tabRoot.s(32)
                        from: 0; to: 1.6; stepSize: 0.05; decimals: 2
                        value: tabRoot.world.glow
                        baseColor: ThemeBackend.surface0
                        accentColor: ThemeBackend.mauve
                        buttonColor: ThemeBackend.surface1
                        buttonTextColor: ThemeBackend.text
                        textColor: ThemeBackend.text
                        subTextColor: ThemeBackend.subtext0
                        borderColor: Qt.alpha(ThemeBackend.surface2, 0.6)
                        cornerRadius: ThemeBackend.borderRadius
                        fontFamily: ThemeBackend.fontFamily
                        fontPixelSize: tabRoot.s(11)
                        onTriggered: tabRoot.put("planet.glow", value)
                    }
                }
            }

            Text {
                Layout.topMargin: tabRoot.s(6)
                text: I18n.t("guide.orbital.satellites", "СПУТНИКИ")
                color: ThemeBackend.subtext0
                font.family: ThemeBackend.fontFamily
                font.pixelSize: tabRoot.s(10)
                font.bold: true
                font.letterSpacing: tabRoot.s(1.5)
            }

            SettingsBlob {
                SettingsRow {
                    rootObj: tabRoot.rootObj
                    icon: "󰀻"
                    title: I18n.t("guide.orbital.satsize.title", "Размер медальона")
                    description: I18n.t("guide.orbital.satsize.desc", "Диаметр кружка с иконкой приложения")

                    NumberSelector {
                        Layout.alignment: Qt.AlignRight | Qt.AlignVCenter
                        implicitWidth: tabRoot.s(150)
                        implicitHeight: tabRoot.s(32)
                        from: 28; to: 64; stepSize: 1; decimals: 0; suffix: "px"
                        value: tabRoot.sats.size
                        baseColor: ThemeBackend.surface0
                        accentColor: ThemeBackend.mauve
                        buttonColor: ThemeBackend.surface1
                        buttonTextColor: ThemeBackend.text
                        textColor: ThemeBackend.text
                        subTextColor: ThemeBackend.subtext0
                        borderColor: Qt.alpha(ThemeBackend.surface2, 0.6)
                        cornerRadius: ThemeBackend.borderRadius
                        fontFamily: ThemeBackend.fontFamily
                        fontPixelSize: tabRoot.s(11)
                        onTriggered: tabRoot.put("satellites.size", Math.round(value))
                    }
                }

                SettingsRow {
                    rootObj: tabRoot.rootObj
                    icon: "󰙲"
                    title: I18n.t("guide.orbital.iconsize.title", "Размер иконки")
                    description: I18n.t("guide.orbital.iconsize.desc", "Иконка приложения внутри медальона")

                    NumberSelector {
                        Layout.alignment: Qt.AlignRight | Qt.AlignVCenter
                        implicitWidth: tabRoot.s(150)
                        implicitHeight: tabRoot.s(32)
                        from: 14; to: 34; stepSize: 1; decimals: 0; suffix: "px"
                        value: tabRoot.sats.iconSize
                        baseColor: ThemeBackend.surface0
                        accentColor: ThemeBackend.mauve
                        buttonColor: ThemeBackend.surface1
                        buttonTextColor: ThemeBackend.text
                        textColor: ThemeBackend.text
                        subTextColor: ThemeBackend.subtext0
                        borderColor: Qt.alpha(ThemeBackend.surface2, 0.6)
                        cornerRadius: ThemeBackend.borderRadius
                        fontFamily: ThemeBackend.fontFamily
                        fontPixelSize: tabRoot.s(11)
                        onTriggered: tabRoot.put("satellites.iconSize", Math.round(value))
                    }
                }
            }

            SettingsBlob {
                SettingsRow {
                    rootObj: tabRoot.rootObj
                    icon: "󰑃"
                    title: I18n.t("guide.orbital.pageall.title", "Листать установленные")
                    description: I18n.t("guide.orbital.pageall.desc", "Клик по планете открывает следующую страницу приложений")

                    Toggle {
                        Layout.alignment: Qt.AlignRight | Qt.AlignVCenter
                        checked: tabRoot.sats.pageAllApps === undefined ? true : Boolean(tabRoot.sats.pageAllApps)
                        accentColor: ThemeBackend.mauve
                        baseColor: ThemeBackend.surface1
                        handleColor: ThemeBackend.crust
                        handleOffColor: ThemeBackend.text
                        onToggled: function(val) { tabRoot.put("satellites.pageAllApps", Boolean(val)); }
                    }
                }
            }

            SettingsBlob {
                id: appsBlob

                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.margins: tabRoot.s(10)
                    spacing: tabRoot.s(8)

                    Text {
                        Layout.leftMargin: tabRoot.s(4)
                        text: I18n.t("guide.orbital.apps", "Приложения на орбитах (5–7)")
                        color: ThemeBackend.text
                        font.family: ThemeBackend.fontFamily
                        font.pixelSize: tabRoot.s(12)
                        font.bold: true
                    }

                    Repeater {
                        model: tabRoot.appsList

                        delegate: Rectangle {
                            required property var modelData
                            required property int index
                            Layout.fillWidth: true
                            implicitHeight: tabRoot.s(36)
                            radius: ThemeBackend.borderRadius
                            color: Qt.alpha(ThemeBackend.surface1, 0.55)

                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: tabRoot.s(10)
                                anchors.rightMargin: tabRoot.s(6)
                                spacing: tabRoot.s(8)

                                Image {
                                    Layout.preferredWidth: tabRoot.s(18)
                                    Layout.preferredHeight: tabRoot.s(18)
                                    source: tabRoot.appIcon(modelData)
                                    visible: source.toString() !== ""
                                    fillMode: Image.PreserveAspectFit
                                    sourceSize.width: tabRoot.s(36)
                                    sourceSize.height: tabRoot.s(36)
                                }

                                Text {
                                    Layout.fillWidth: true
                                    text: tabRoot.appName(modelData)
                                    color: ThemeBackend.text
                                    font.family: ThemeBackend.fontFamily
                                    font.pixelSize: tabRoot.s(11)
                                    elide: Text.ElideRight
                                }

                                IconButton {
                                    size: tabRoot.s(26)
                                    cornerRadius: ThemeBackend.borderRadius
                                    buttonIcon: "󰅖"
                                    iconFontSize: tabRoot.s(13)
                                    accentColor: Qt.alpha(ThemeBackend.red, 0.16)
                                    textColor: ThemeBackend.red
                                    enabled: tabRoot.appsList.length > 5
                                    opacity: enabled ? 1.0 : 0.35
                                    onClicked: tabRoot.removeApp(index)
                                }
                            }
                        }
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: tabRoot.s(8)

                        Dropdown {
                            id: appPicker
                            Layout.fillWidth: true
                            implicitHeight: tabRoot.s(32)
                            options: tabRoot.appOptions
                            currentIndex: tabRoot.addAppIndex
                            accentColor: ThemeBackend.mauve
                            baseColor: ThemeBackend.surface0
                            hoverColor: ThemeBackend.surface1
                            dropdownColor: ThemeBackend.surface0
                            borderColor: Qt.alpha(ThemeBackend.surface2, 0.6)
                            textColor: ThemeBackend.text
                            activeTextColor: ThemeBackend.crust
                            fontPixelSize: tabRoot.s(11)
                            onValueChanged: function(index, value) { tabRoot.addAppIndex = index; }
                        }

                        IconButton {
                            size: tabRoot.s(32)
                            cornerRadius: ThemeBackend.borderRadius
                            buttonIcon: "󰐕"
                            iconFontSize: tabRoot.s(16)
                            accentColor: ThemeBackend.surface1
                            textColor: ThemeBackend.text
                            enabled: tabRoot.appsList.length < 7
                            opacity: enabled ? 1.0 : 0.35
                            onClicked: tabRoot.addApp()
                        }
                    }
                }
            }

            Text {
                Layout.topMargin: tabRoot.s(6)
                text: I18n.t("guide.orbital.orbits", "ОРБИТЫ")
                color: ThemeBackend.subtext0
                font.family: ThemeBackend.fontFamily
                font.pixelSize: tabRoot.s(10)
                font.bold: true
                font.letterSpacing: tabRoot.s(1.5)
            }

            Repeater {
                model: tabRoot.orbitList

                delegate: SettingsBlob {
                    required property var modelData
                    required property int index

                    SettingsRow {
                        rootObj: tabRoot.rootObj
                        icon: "󰑃"
                        title: I18n.t("guide.orbital.orbit", "Орбита %1").arg(index + 1)
                        description: I18n.t("guide.orbital.orbit.desc", "Радиус, наклон и скорость обращения")

                        IconButton {
                            size: tabRoot.s(28)
                            cornerRadius: ThemeBackend.borderRadius
                            buttonIcon: "󰅖"
                            iconFontSize: tabRoot.s(13)
                            accentColor: Qt.alpha(ThemeBackend.red, 0.16)
                            textColor: ThemeBackend.red
                            enabled: tabRoot.orbitList.length > 1
                            opacity: enabled ? 1.0 : 0.35
                            onClicked: tabRoot.removeOrbit(index)
                        }
                    }

                    SettingsRow {
                        rootObj: tabRoot.rootObj
                        icon: "󰩭"
                        title: I18n.t("guide.orbital.radius", "Радиус")
                        description: I18n.t("guide.orbital.radius.desc", "В радиусах планеты")

                        NumberSelector {
                            Layout.alignment: Qt.AlignRight | Qt.AlignVCenter
                            implicitWidth: tabRoot.s(150)
                            implicitHeight: tabRoot.s(32)
                            from: 1.05; to: 2.60; stepSize: 0.02; decimals: 2
                            value: modelData.radius
                            baseColor: ThemeBackend.surface0
                            accentColor: ThemeBackend.mauve
                            buttonColor: ThemeBackend.surface1
                            buttonTextColor: ThemeBackend.text
                            textColor: ThemeBackend.text
                            subTextColor: ThemeBackend.subtext0
                            borderColor: Qt.alpha(ThemeBackend.surface2, 0.6)
                            cornerRadius: ThemeBackend.borderRadius
                            fontFamily: ThemeBackend.fontFamily
                            fontPixelSize: tabRoot.s(11)
                            onTriggered: tabRoot.put("orbits." + index + ".radius", value)
                        }
                    }

                    SettingsRow {
                        rootObj: tabRoot.rootObj
                        icon: "󰔊"
                        title: I18n.t("guide.orbital.inclination", "Наклон")
                        description: I18n.t("guide.orbital.inclination.desc", "Наклон плоскости орбиты в градусах")

                        NumberSelector {
                            Layout.alignment: Qt.AlignRight | Qt.AlignVCenter
                            implicitWidth: tabRoot.s(150)
                            implicitHeight: tabRoot.s(32)
                            from: -80; to: 80; stepSize: 1; decimals: 0; suffix: "°"
                            value: modelData.inclination
                            baseColor: ThemeBackend.surface0
                            accentColor: ThemeBackend.mauve
                            buttonColor: ThemeBackend.surface1
                            buttonTextColor: ThemeBackend.text
                            textColor: ThemeBackend.text
                            subTextColor: ThemeBackend.subtext0
                            borderColor: Qt.alpha(ThemeBackend.surface2, 0.6)
                            cornerRadius: ThemeBackend.borderRadius
                            fontFamily: ThemeBackend.fontFamily
                            fontPixelSize: tabRoot.s(11)
                            onTriggered: tabRoot.put("orbits." + index + ".inclination", Math.round(value))
                        }
                    }

                    SettingsRow {
                        rootObj: tabRoot.rootObj
                        icon: "󰓅"
                        title: I18n.t("guide.orbital.speed", "Скорость")
                        description: I18n.t("guide.orbital.speed.desc", "Радиан в секунду вокруг планеты")

                        NumberSelector {
                            Layout.alignment: Qt.AlignRight | Qt.AlignVCenter
                            implicitWidth: tabRoot.s(150)
                            implicitHeight: tabRoot.s(32)
                            from: 0.010; to: 0.200; stepSize: 0.005; decimals: 3
                            value: modelData.speed
                            baseColor: ThemeBackend.surface0
                            accentColor: ThemeBackend.mauve
                            buttonColor: ThemeBackend.surface1
                            buttonTextColor: ThemeBackend.text
                            textColor: ThemeBackend.text
                            subTextColor: ThemeBackend.subtext0
                            borderColor: Qt.alpha(ThemeBackend.surface2, 0.6)
                            cornerRadius: ThemeBackend.borderRadius
                            fontFamily: ThemeBackend.fontFamily
                            fontPixelSize: tabRoot.s(11)
                            onTriggered: tabRoot.put("orbits." + index + ".speed", value)
                        }
                    }
                }
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: tabRoot.s(8)

                IconButton {
                    size: tabRoot.s(32)
                    cornerRadius: ThemeBackend.borderRadius
                    buttonIcon: "󰐕"
                    iconFontSize: tabRoot.s(16)
                    accentColor: ThemeBackend.surface1
                    textColor: ThemeBackend.text
                    enabled: tabRoot.orbitList.length < 4
                    opacity: enabled ? 1.0 : 0.35
                    onClicked: tabRoot.addOrbit()
                }

                Text {
                    text: I18n.t("guide.orbital.addorbit", "Добавить орбиту")
                    color: ThemeBackend.subtext0
                    font.family: ThemeBackend.fontFamily
                    font.pixelSize: tabRoot.s(11)
                }

                Item { Layout.fillWidth: true }

                IconButton {
                    size: tabRoot.s(32)
                    cornerRadius: ThemeBackend.borderRadius
                    buttonIcon: "󰓦"
                    iconFontSize: tabRoot.s(16)
                    accentColor: Qt.alpha(ThemeBackend.red, 0.16)
                    textColor: ThemeBackend.red
                    onClicked: tabRoot.resetAll()
                }

                Text {
                    text: I18n.t("guide.orbital.reset", "Сбросить настройки")
                    color: ThemeBackend.subtext0
                    font.family: ThemeBackend.fontFamily
                    font.pixelSize: tabRoot.s(11)
                }
            }

            Item { Layout.preferredHeight: tabRoot.s(12) }
        }
    }
}
