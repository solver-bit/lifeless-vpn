#!/usr/bin/env python3
"""Идемпотентно делает мини-эквалайзер в баре Serpantinum живее.

Проблема: 23 тонких бара с зазорами 4 px и gamma > 1 выглядели как ряд
точек, а центральная шкала занимала только 24 px из 32. Патч:

- бары шире, зазоры 2 px — полоски читаются как эквалайзер;
- визуализатор занимает почти всю высоту бара;
- спектр интерполируется, gamma < 1 поднимает тихие полосы;
- подъём быстрый, спад плавный, пики подсвечиваются к белому.

Патч трогает только bar/faces/vis/VisFace.qml. Если в установленной версии
Serpantinum этот файл уже другой, шаблон не найдётся — скрипт предупредит и
оставит файл как есть.
"""
from __future__ import annotations

import sys
from pathlib import Path


def patch(text: str, old: str, new: str, what: str, marker: str | None = None) -> tuple[str, bool]:
    if (marker and marker in text) or new in text:
        print(f"vis equalizer: {what}: уже применено")
        return text, False
    if old not in text:
        print(f"vis equalizer: {what}: шаблон не найден, пропускаю", file=sys.stderr)
        return text, False
    print(f"vis equalizer: {what}")
    return text.replace(old, new, 1), True


def main() -> int:
    serp = Path(sys.argv[1]).expanduser() if len(sys.argv) > 1 else Path(
        "~/.local/share/serpantinum/src/quickshell"
    ).expanduser()
    path = serp / "bar" / "faces" / "vis" / "VisFace.qml"
    if not path.exists():
        print(f"vis equalizer: нет {path}", file=sys.stderr)
        return 1

    s = path.read_text(encoding="utf-8")
    changed = False

    s, did = patch(
        s,
        "    readonly property real barThickness: isVertical ? (barWindow ? barWindow.cs(root.isCompact ? 3 : 4) : (root.isCompact ? 3 : 4)) : (barWindow ? barWindow.cs(root.isCompact ? 4 : 5) : (root.isCompact ? 4 : 5))\n"
        "    readonly property real barSp: barWindow ? barWindow.cs(root.isCompact ? 3 : 4) : (root.isCompact ? 3 : 4)\n",
        "    readonly property real barThickness: isVertical ? (barWindow ? barWindow.cs(root.isCompact ? 3 : 4) : (root.isCompact ? 3 : 4)) : (barWindow ? barWindow.cs(root.isCompact ? 4 : 6) : (root.isCompact ? 4 : 6))\n"
        "    // Tight gaps: thin bars with 4 px gaps read as a row of dots, not an EQ.\n"
        "    readonly property real barSp: barWindow ? barWindow.cs(2) : 2\n",
        "ширина и зазор баров",
        marker="readonly property real barSp: barWindow ? barWindow.cs(2) : 2",
    )
    changed |= did

    s, did = patch(
        s,
        "        width: root.isVertical ? Math.max(14, root.width - (root.barWindow ? root.barWindow.cs(8) : 8)) : root.contentLength\n"
        "        height: root.isVertical ? root.contentLength : Math.max(14, root.height - (root.barWindow ? root.barWindow.cs(8) : 8))\n",
        "        width: root.isVertical ? Math.max(14, root.width - (root.barWindow ? root.barWindow.cs(3) : 3)) : root.contentLength\n"
        "        height: root.isVertical ? root.contentLength : Math.max(14, root.height - (root.barWindow ? root.barWindow.cs(2) : 2))\n",
        "высота визуализатора",
    )
    changed |= did

    s, did = patch(
        s,
        "        // Bars: low frequencies first. Wave: low frequencies in the middle, mirrored\n"
        "        mirrored: root.visContinuous\n"
        "        curve: root.visContinuous ? 1.25 : 1.4\n"
        "        interpolate: root.visContinuous\n"
        "        threshold: root.visContinuous ? 0.03 : 0.04\n"
        "        gamma: root.visContinuous ? 1.15 : 1.25\n"
        "        rise: root.visContinuous ? 0.25 : 0.5\n"
        "        fall: root.visContinuous ? 0.12 : 0.5\n",
        "        // Bars: low frequencies first. Wave: low frequencies in the middle, mirrored.\n"
        "        // The bar spectrum is sampled with interpolation so narrow peaks do not\n"
        "        // fall between the bars, and gamma < 1 lifts quiet bands instead of\n"
        "        // leaving a flat row of minimum-height dots.\n"
        "        mirrored: root.visContinuous\n"
        "        curve: root.visContinuous ? 1.25 : 1.12\n"
        "        interpolate: true\n"
        "        threshold: root.visContinuous ? 0.02 : 0.008\n"
        "        gamma: root.visContinuous ? 1.05 : 0.60\n"
        "        rise: root.visContinuous ? 0.40 : 0.72\n"
        "        fall: root.visContinuous ? 0.18 : 0.34\n",
        "маппинг и сглаживание спектра",
    )
    changed |= did

    s, did = patch(
        s,
        "        spacing: root.barSp\n"
        "        minLength: root.barWindow ? root.barWindow.cs(root.isCompact ? 3 : 4) : (root.isCompact ? 3 : 4)\n"
        "        opacityBase: 0.45\n"
        "        opacityRange: 0.55\n",
        "        spacing: root.barSp\n"
        "        minLength: root.barWindow ? root.barWindow.cs(2) : 2\n"
        "        opacityBase: root.visContinuous ? 0.55 : 0.62\n"
        "        opacityRange: root.visContinuous ? 0.45 : 0.38\n"
        "        tintStrength: root.visContinuous ? 0.0 : 0.32\n",
        "минимальная высота и яркость",
    )
    changed |= did

    if changed:
        path.write_text(s, encoding="utf-8")
        print(f"vis equalizer: обновлён {path}")
    else:
        print("vis equalizer: изменений нет")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
