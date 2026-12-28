#!/usr/bin/env python3
"""Идемпотентно добавляет настройку цвета во все desktop-виджеты Serpantinum.

- В редакторе у каждого виджета появляется Color: круг HSV, ползунок
  яркости, hex и палитра.
- Visualizer (bars/continuous) реально перекрашивает бары/волну.
- Часы перекрашивают цифры/стрелки во всех вариантах.
- У остальных виджетов цвет применяется через accentColor, если он есть
  у face; иначе просто сохраняется в wProps без искусственных полос.
"""
from __future__ import annotations

import sys
from pathlib import Path


def read(path: Path) -> str:
    return path.read_text(encoding="utf-8")


def write(path: Path, text: str) -> None:
    path.write_text(text, encoding="utf-8")


WIDGET_ACCENT_BLOCK = (
    "\n    readonly property bool widgetAccentAtTop: root.screen ? (root.wY + root.wHeight + root.auraMargin + Scaler.s(4) > root.screen.height) : false\n"
    "\n"
    "    Rectangle {\n"
    "        x: faceLoader.x + (faceLoader.width - width) / 2\n"
    "        y: root.widgetAccentAtTop ? (faceLoader.y + Scaler.s(2)) : (faceLoader.y + faceLoader.height + Scaler.s(2))\n"
    "        width: Math.max(Scaler.s(18), Math.min(faceLoader.width * 0.55, Scaler.s(140)))\n"
    "        height: Scaler.s(2)\n"
    "        radius: height / 2\n"
    "        color: root.widgetColor\n"
    "        opacity: 0.9\n"
    "        visible: root.widgetColor !== \"\"\n"
    "        z: 2\n"
    "    }\n"
)

PROXY_ACCENT_BLOCK = (
    "\n        readonly property bool widgetAccentAtTop: widgetProxy.y + widgetProxy.height + widgetProxy.s(4) > redactorMode.safeHeight\n"
    "\n"
    "        Rectangle {\n"
    "            x: preview.x + (preview.width - width) / 2\n"
    "            y: widgetProxy.widgetAccentAtTop ? (preview.y + widgetProxy.s(2)) : (preview.y + preview.height + widgetProxy.s(2))\n"
    "            width: Math.max(widgetProxy.s(18), Math.min(preview.width * 0.55, widgetProxy.s(140)))\n"
    "            height: widgetProxy.s(2)\n"
    "            radius: height / 2\n"
    "            color: widgetProxy.widgetColor\n"
    "            opacity: 0.9\n"
    "            visible: widgetProxy.widgetColor !== \"\"\n"
    "            z: 2\n"
    "        }\n"
)


def replace_once(text: str, old: str, new: str, what: str) -> str:
    count = text.count(old)
    if count != 1:
        raise RuntimeError(f"{what}: ожидалось 1 совпадение, найдено {count}")
    return text.replace(old, new, 1)





def patch_registry(path: Path) -> None:
    s = read(path)
    if 'id: "widgetColor"' not in s:
        old = (
            "    function additionalSettings(type, row, variant) {\n"
            "        let t = types[type];\n"
            "        if (!t || !t.additionalSettings) return [];\n"
            "        let list = t.additionalSettings;\n"
        )
        new = (
            "    function additionalSettings(type, row, variant) {\n"
            "        let t = types[type];\n"
            "        if (!t) return [];\n"
            "        let list = t.additionalSettings ? t.additionalSettings.slice() : [];\n"
            "        if (!list.some(s => s.id === \"widgetColor\")) {\n"
            "            list.push({\n"
            "                id: \"widgetColor\",\n"
            "                name: (typeof I18n !== \"undefined\") ? I18n.t(\"widgets.settings.widgetColor\", \"Color\") : \"Color\",\n"
            "                icon: \"󰏘\",\n"
            "                iconFontSize: 16,\n"
            "                action: \"widgetColor\",\n"
            "                type: \"custom\",\n"
            "                row: \"top\",\n"
            "                property: \"widgetColor\",\n"
            "                accentColor: \"surface0\",\n"
            "                textColor: \"mauve\",\n"
            "                source: \"WidgetColorPicker.qml\"\n"
            "            });\n"
            "        }\n"
        )
        s = replace_once(s, old, new, "color setting injection")
        print("widget registry: Color добавлен во все типы")
    write(path, s)


def patch_widget(path: Path) -> None:
    s = read(path)
    cleaned = s.replace(WIDGET_ACCENT_BLOCK, "", 1)
    if "readonly property string widgetColor" in cleaned:
        if cleaned != s:
            write(path, cleaned)
            print("Widget.qml: accent-линия убрана")
        else:
            print("Widget.qml: уже пропатчен")
        return
    s = cleaned
    s = replace_once(
        s,
        "    property var customProps: ({})\n",
        "    property var customProps: ({})\n"
        "    readonly property string widgetColor: (customProps && customProps.widgetColor) ? String(customProps.widgetColor) : \"\"\n",
        "Widget widgetColor",
    )
    s = replace_once(
        s,
        "            if (ignoredProps.includes(k)) continue;\n"
        "            try {\n",
        "            if (ignoredProps.includes(k)) continue;\n"
        "            if (k === \"widgetColor\") {\n"
        "                let c = customProps[k];\n"
        "                try {\n"
        "                    if (it.widgetColor !== undefined) it.widgetColor = c;\n"
        "                    else if (it.accentColor !== undefined) it.accentColor = c;\n"
        "                } catch (e) {}\n"
        "                continue;\n"
        "            }\n"
        "            try {\n",
        "Widget apply widgetColor",
    )
    write(path, s)
    print("Widget.qml: цвет добавлен")


def patch_proxy(path: Path) -> None:
    s = read(path)
    cleaned = s.replace(PROXY_ACCENT_BLOCK, "", 1)
    if "readonly property string widgetColor" in cleaned:
        if cleaned != s:
            write(path, cleaned)
            print("WidgetProxy.qml: accent-линия убрана")
        else:
            print("WidgetProxy.qml: уже пропатчен")
        return
    s = cleaned
    s = replace_once(
        s,
        "    property real wRotation: (model.wRotation !== undefined && !isNaN(model.wRotation)) ? model.wRotation : 0\n",
        "    property real wRotation: (model.wRotation !== undefined && !isNaN(model.wRotation)) ? model.wRotation : 0\n"
        "    readonly property string widgetColor: (model && model.widgetColor !== undefined) ? String(model.widgetColor) : \"\"\n",
        "Proxy widgetColor",
    )
    s = replace_once(
        s,
        "                            if (ignoredProps.includes(k) || standardKeys.includes(k)) continue;\n"
        "                            try {\n",
        "                            if (ignoredProps.includes(k) || standardKeys.includes(k)) continue;\n"
        "                            if (k === \"widgetColor\") {\n"
        "                                let c = row[k];\n"
        "                                try {\n"
        "                                    if (item.widgetColor !== undefined) item.widgetColor = c;\n"
        "                                    else if (item.accentColor !== undefined) item.accentColor = c;\n"
        "                                } catch (e) {}\n"
        "                                continue;\n"
        "                            }\n"
        "                            try {\n",
        "Proxy apply widgetColor",
    )
    write(path, s)
    print("WidgetProxy.qml: цвет добавлен")


CLOCK_PATCHES = {
    "ClockFaceStretched.qml": [
        ("            col: ThemeBackend.text\n",
         "            col: root.widgetColor !== \"\" ? root.widgetColor : ThemeBackend.text\n"),
    ],
    "ClockFaceDigital.qml": [
        ("        color: Qt.tint(ThemeBackend.text, Qt.alpha(ThemeBackend.mauve, 0.14))\n",
         "        color: root.widgetColor !== \"\" ? root.widgetColor : Qt.tint(ThemeBackend.text, Qt.alpha(ThemeBackend.mauve, 0.14))\n"),
    ],
    "ClockFaceMinimal.qml": [
        ("        color: ThemeBackend.text\n",
         "        color: root.widgetColor !== \"\" ? root.widgetColor : ThemeBackend.text\n"),
    ],
    "ClockFaceAnalog.qml": [
        ("            color: ThemeBackend.text\n",
         "            color: root.widgetColor !== \"\" ? root.widgetColor : ThemeBackend.text\n"),
        ("            color: ThemeBackend.subtext0\n",
         "            color: root.widgetColor !== \"\" ? root.widgetColor : ThemeBackend.subtext0\n"),
        ("        Rectangle {\n"
         "            width: parent.width * 0.05\n"
         "            height: width\n"
         "            color: ThemeBackend.mauve\n",
         "        Rectangle {\n"
         "            width: parent.width * 0.05\n"
         "            height: width\n"
         "            color: root.widgetColor !== \"\" ? root.widgetColor : ThemeBackend.mauve\n"),
    ],
    "ClockFaceLockscreen.qml": [
        ("    readonly property color hourColor: ThemeBackend.mauve\n",
         "    readonly property color hourColor: root.widgetColor !== \"\" ? root.widgetColor : ThemeBackend.mauve\n"),
        ("    readonly property color minuteColor: ThemeBackend.text\n",
         "    readonly property color minuteColor: root.widgetColor !== \"\" ? root.widgetColor : ThemeBackend.text\n"),
    ],
    "ClockFaceMaterial.qml": [
        ("        colorA: ThemeBackend.onSurface ?? ThemeBackend.text\n",
         "        colorA: root.widgetColor !== \"\" ? root.widgetColor : (ThemeBackend.onSurface ?? ThemeBackend.text)\n"),
        ("        colorB: ThemeBackend.primary ?? ThemeBackend.mauve\n",
         "        colorB: root.widgetColor !== \"\" ? Qt.lighter(root.widgetColor, 1.25) : (ThemeBackend.primary ?? ThemeBackend.mauve)\n"),
    ],
    "ClockFaceMaterialAnalog.qml": [
        ("    readonly property color hourHandColor: resolveColor(\"secondary\", ThemeBackend.peach)\n",
         "    readonly property color hourHandColor: root.widgetColor !== \"\" ? root.widgetColor : resolveColor(\"secondary\", ThemeBackend.peach)\n"),
        ("    readonly property color minuteHandColor: resolveColor(\"primary\", ThemeBackend.mauve)\n",
         "    readonly property color minuteHandColor: root.widgetColor !== \"\" ? root.widgetColor : resolveColor(\"primary\", ThemeBackend.mauve)\n"),
        ("    readonly property color secondHandColor: resolveColor(\"tertiary\", ThemeBackend.teal)\n",
         "    readonly property color secondHandColor: root.widgetColor !== \"\" ? Qt.lighter(root.widgetColor, 1.2) : resolveColor(\"tertiary\", ThemeBackend.teal)\n"),
        ("    readonly property color indicatorColor: resolveColor(\"tertiary\", resolveColor(\"secondary\", ThemeBackend.peach))\n",
         "    readonly property color indicatorColor: root.widgetColor !== \"\" ? root.widgetColor : resolveColor(\"tertiary\", resolveColor(\"secondary\", ThemeBackend.peach))\n"),
    ],
    "ClockFaceMaterialLumen.qml": [
        ("    readonly property color hourHandColor: resolveColor(\"secondary\", ThemeBackend.peach)\n",
         "    readonly property color hourHandColor: root.widgetColor !== \"\" ? root.widgetColor : resolveColor(\"secondary\", ThemeBackend.peach)\n"),
        ("    readonly property color minuteHandColor: resolveColor(\"primary\", ThemeBackend.mauve)\n",
         "    readonly property color minuteHandColor: root.widgetColor !== \"\" ? root.widgetColor : resolveColor(\"primary\", ThemeBackend.mauve)\n"),
        ("    readonly property color secondHandColor: resolveColor(\"tertiary\", ThemeBackend.teal)\n",
         "    readonly property color secondHandColor: root.widgetColor !== \"\" ? Qt.lighter(root.widgetColor, 1.2) : resolveColor(\"tertiary\", ThemeBackend.teal)\n"),
        ("    readonly property color numberColor: resolveColor(\"on_primary_container\", ThemeBackend.text)\n",
         "    readonly property color numberColor: root.widgetColor !== \"\" ? root.widgetColor : resolveColor(\"on_primary_container\", ThemeBackend.text)\n"),
    ],
}


def patch_clock(path: Path, replacements) -> None:
    if not path.exists():
        print(f"{path.name}: файл не найден, пропуск")
        return
    s = read(path)
    if "property string widgetColor" in s:
        print(f"{path.name}: уже пропатчен")
        return
    s = replace_once(
        s,
        "    property bool previewMode: false\n",
        "    property bool previewMode: false\n    property string widgetColor: \"\"\n",
        f"{path.name} widgetColor",
    )
    for old, new in replacements:
        s = replace_once(s, old, new, f"{path.name} color")
    write(path, s)
    print(f"{path.name}: цвет добавлен")


def patch_visualizer(path: Path) -> None:
    s = read(path)
    if "property string widgetColor" in s:
        print(f"{path.name}: уже пропатчен")
        return
    s = replace_once(
        s,
        "    property bool previewMode: false\n",
        "    property bool previewMode: false\n"
        "    property string widgetColor: \"\"\n",
        f"{path.name} widgetColor",
    )
    s = replace_once(
        s,
        "        active: spectrumGate.active\n",
        "        active: spectrumGate.active\n"
        "        color: root.widgetColor !== \"\" ? root.widgetColor : ThemeBackend.mauve\n",
        f"{path.name} color bind",
    )
    write(path, s)
    print(f"{path.name}: цвет добавлен")


def patch_music_round(path: Path) -> None:
    s = read(path)
    old = "paused: !(root.isMediaActive && MprisController.isPlaying)"
    new = "paused: !root.isMediaActive"
    if new in s:
        print("MusicFaceRound.qml: уже пропатчен")
        return
    s = replace_once(s, old, new, "music spin")
    write(path, s)
    print("MusicFaceRound.qml: винил крутится при загруженном треке")


def main() -> int:
    serp = Path(sys.argv[1]).expanduser() if len(sys.argv) > 1 else Path(
        "~/.local/share/serpantinum/src/quickshell"
    ).expanduser()
    try:
        patch_registry(serp / "widgets" / "WidgetRegistry.qml")
        patch_widget(serp / "widgets" / "Widget.qml")
        patch_proxy(serp / "widgets" / "redactor" / "WidgetProxy.qml")
        patch_visualizer(serp / "widgets" / "faces" / "visualizer" / "VisualizerFace.qml")
        patch_visualizer(serp / "widgets" / "faces" / "visualizer" / "VisualizerFaceContinuous.qml")
        patch_music_round(serp / "widgets" / "faces" / "music" / "MusicFaceRound.qml")
        clock_dir = serp / "widgets" / "faces" / "clock"
        for name, replacements in CLOCK_PATCHES.items():
            patch_clock(clock_dir / name, replacements)
    except RuntimeError as exc:
        print(f"widget color patch: {exc}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
