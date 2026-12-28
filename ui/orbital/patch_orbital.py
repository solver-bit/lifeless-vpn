#!/usr/bin/env python3
"""Идемпотентная интеграция ORBITAL в Serpantinum.

Патчит:
  * guide/GuidePopup.qml      — вкладка «ORBITAL» в настройках;
  * bar/BarModuleRegistry.qml — тип bar-модуля orbital (pill/status);
  * settings.json             — только секция orbital с дефолтами.

bar.modules не трогает: пилюлю ORBITAL добавляет сам пользователь в
редакторе бара, когда она ему нужна. Недостающие ключи секции orbital
добавляются, существующие значения остаются как есть.
"""

from __future__ import annotations

import json
import re
import sys
from pathlib import Path

TAB_MARKER = '        { id: "Idle", key: "idle"'
TAB_LINE = (
    '        { id: "Orbital", key: "orbital", name: "ORBITAL", icon: "󰀻", '
    'separatorBefore: true, file: "orbital/OrbitalTab.qml" },\n'
)

REGISTRY_MARKER = '        "minigame": {'
REGISTRY_ENTRY = '''        "orbital": {
            name: "ORBITAL",
            icon: "󰀻",
            defaultVariant: "pill",
            face: "faces/orbital/OrbitalBar.qml",
            variants: {
                "pill": {
                    id: "pill",
                    name: "Пилюля",
                    desc: "Планета, орбита и точка статуса",
                    icon: "󰀻",
                    face: "faces/orbital/OrbitalPill.qml"
                },
                "status": {
                    id: "status",
                    name: "Статус",
                    desc: "Капсула ORBITAL со состоянием LIVE/OFF",
                    icon: "󰀻",
                    face: "faces/orbital/OrbitalStatus.qml"
                }
            }
        },
'''

DEFAULTS = {
    "enabled": True,
    "autostart": True,
    "layout": {
        "panelWidth": 600,
        "planetDiameter": 268,
        "centerOffsetX": 36,
        "centerOffsetY": 18,
        "bottomClearance": 118,
    },
    "planet": {
        "detail": 1.0,
        "rotationSeconds": 210,
        "atmosphere": 1.0,
        "glow": 0.72,
    },
    "orbits": [
        {"radius": 1.40, "eccentricity": 0.10, "inclination": 17, "node": 16, "speed": 0.085, "phase": 0.55},
        {"radius": 1.64, "eccentricity": 0.16, "inclination": -33, "node": 61, "speed": 0.062, "phase": 2.40},
        {"radius": 1.88, "eccentricity": 0.07, "inclination": 51, "node": -22, "speed": 0.046, "phase": 4.15},
    ],
    "satellites": {
        "size": 40,
        "iconSize": 21,
        "pageAllApps": True,
        "applications": [
            "firefox",
            "kitty",
            "org.gnome.Nautilus",
            "code",
            "discord",
            "steam",
            "org.telegram.desktop",
        ],
    },
    "particles": {"density": 1.0, "opacity": 0.42},
    "motion": {"intensity": 1.0, "focusSpeedFactor": 0.45, "systemYawOnFocus": 9.0},
}


def patch_guide(serp: Path) -> None:
    path = serp / "guide" / "GuidePopup.qml"
    text = path.read_text(encoding="utf-8")
    if 'key: "orbital"' in text:
        print("GuidePopup: вкладка orbital уже есть")
        return
    if TAB_MARKER not in text:
        raise SystemExit("GuidePopup: не найден маркер для вкладки ORBITAL")
    text = text.replace(TAB_MARKER, TAB_LINE + TAB_MARKER, 1)
    path.write_text(text, encoding="utf-8")
    print("GuidePopup: вкладка ORBITAL добавлена")


def patch_registry(serp: Path) -> None:
    path = serp / "bar" / "BarModuleRegistry.qml"
    text = path.read_text(encoding="utf-8")
    if re.search(r'^\s*"orbital":\s*\{', text, re.M):
        print("BarModuleRegistry: модуль orbital уже есть")
        return
    if REGISTRY_MARKER not in text:
        raise SystemExit("BarModuleRegistry: не найден маркер minigame")
    text = text.replace(REGISTRY_MARKER, REGISTRY_ENTRY + REGISTRY_MARKER, 1)
    path.write_text(text, encoding="utf-8")
    print("BarModuleRegistry: модуль orbital добавлен")


def merge_defaults(target: dict, defaults: dict) -> dict:
    for key, value in defaults.items():
        if key not in target:
            target[key] = value
        elif isinstance(value, dict) and isinstance(target.get(key), dict):
            merge_defaults(target[key], value)
    return target


def patch_settings(config_path: Path) -> None:
    if not config_path.exists():
        print(f"settings.json: нет {config_path}, пропускаю")
        return

    data = json.loads(config_path.read_text(encoding="utf-8"))
    orbital = data.setdefault("orbital", {})
    if not isinstance(orbital, dict):
        orbital = {}
        data["orbital"] = orbital
    merge_defaults(orbital, json.loads(json.dumps(DEFAULTS)))

    # Намеренно не трогаем bar.modules: модуль в баре — по желанию
    # пользователя, а не часть установки.
    config_path.write_text(json.dumps(data, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print("settings.json: секция orbital готова")


def main() -> None:
    if len(sys.argv) < 3:
        raise SystemExit("usage: patch_orbital.py <serpantinum/quickshell> <settings.json>")
    serp = Path(sys.argv[1]).expanduser().resolve()
    config = Path(sys.argv[2]).expanduser().resolve()

    if not (serp / "Shell.qml").exists():
        raise SystemExit(f"не найден Serpantinum: {serp}/Shell.qml")

    patch_guide(serp)
    patch_registry(serp)
    patch_settings(config)


if __name__ == "__main__":
    main()
