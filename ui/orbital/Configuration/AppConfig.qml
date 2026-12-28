pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

// Настройки ORBITAL.
//
// Источник истины — секция "orbital" в ~/.config/Serpantinum/settings.json
// (её пишет вкладка «ORBITAL» в Serpantinum). Если секции нет — работаем
// автономно от Configuration/settings.json.
//
// FileView в Quickshell 0.3 присылает fileChanged, но не обновляет text()
// при записи файла на месте, поэтому читаем через `cat` по таймеру. Это
// надёжно ловит и атомарный rename (Serpantinum), и прямую перезапись.
QtObject {
    id: root

    readonly property string home: Quickshell.env("HOME") || ""
    readonly property string overridePath: Quickshell.env("QS_ORBITAL_SETTINGS") || ""
    readonly property string serpantinumPath: overridePath !== ""
        ? overridePath
        : (home + "/.config/serpantinum/settings.json")
    readonly property string localPath: Quickshell.shellDir + "/Configuration/settings.json"

    property var data: ({})
    property string lastError: ""
    property string serpText: ""
    property string localText: ""

    readonly property var layout: data.layout || ({})
    readonly property var planet: data.planet || ({})
    readonly property var satellites: data.satellites || ({})
    readonly property var particles: data.particles || ({})
    readonly property var motion: data.motion || ({})
    readonly property var orbits: data.orbits || []
    readonly property bool enabled: data.enabled === undefined ? true : Boolean(data.enabled)

    function clone(value) {
        if (value === null || typeof value !== "object")
            return value;
        return JSON.parse(JSON.stringify(value));
    }

    // Глубокое слияние: объекты сливаются, массивы и скаляры заменяются.
    function merge(base, over) {
        if (Array.isArray(base) || Array.isArray(over))
            return over === undefined ? clone(base) : clone(over);
        if (base === null || typeof base !== "object")
            return over === undefined ? clone(base) : clone(over);

        var out = {};
        for (var k in base)
            out[k] = clone(base[k]);
        if (over && typeof over === "object") {
            for (var j in over)
                out[j] = merge(base[j], over[j]);
        }
        return out;
    }

    function parse(text, label) {
        if (!text || !String(text).trim())
            return null;
        try {
            return JSON.parse(text);
        } catch (e) {
            lastError = label + ": " + e;
            return null;
        }
    }

    function rebuild() {
        var local = parse(root.localText, "локальные настройки");
        var serp = parse(root.serpText, "настройки Serpantinum");
        var base = local || {};

        if (serp && serp.orbital && typeof serp.orbital === "object")
            data = merge(base, serp.orbital);
        else
            data = clone(base);
    }

    function acceptSerp(text) {
        var next = String(text || "");
        if (next === root.serpText)
            return;
        root.serpText = next;
        root.rebuild();
    }

    function acceptLocal(text) {
        var next = String(text || "");
        if (next === root.localText)
            return;
        root.localText = next;
        root.rebuild();
    }

    function value(group, key, fallback) {
        var g = data[group];
        if (!g || g[key] === undefined)
            return fallback;
        return g[key];
    }

    property Process serpReader: Process {
        id: serpReader
        command: ["cat", root.serpantinumPath]
        stdout: StdioCollector {
            onStreamFinished: root.acceptSerp(text)
        }
    }

    property Process localReader: Process {
        id: localReader
        command: ["cat", root.localPath]
        stdout: StdioCollector {
            onStreamFinished: root.acceptLocal(text)
        }
    }

    // 800 мс: достаточно для «живого» применения настроек и не создаёт
    // заметной нагрузки (два коротких cat-процесса в секунду).
    property Timer pollTimer: Timer {
        interval: 800
        repeat: true
        running: true
        triggeredOnStart: true
        onTriggered: {
            if (!serpReader.running)
                serpReader.running = true;
            if (!localReader.running)
                localReader.running = true;
        }
    }
}
