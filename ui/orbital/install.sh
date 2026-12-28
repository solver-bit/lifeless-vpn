#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)"
SERP_DIR="${SERP_DIR:-$HOME/.local/share/serpantinum/src/quickshell}"
SERP_ROOT="${SERP_ROOT:-$(dirname "$SERP_DIR")}"
ORBITAL_DIR="${ORBITAL_DIR:-$HOME/.local/share/orbital}"
CONFIG="${CONFIG:-$HOME/.config/serpantinum/settings.json}"
UNIT_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"
STAMP="$(date +%Y%m%d-%H%M%S)"
SRC="$ROOT/ui/orbital"

if [[ ! -f "$SERP_DIR/Shell.qml" ]]; then
    echo "Не найден Serpantinum: $SERP_DIR/Shell.qml" >&2
    echo "Укажи SERP_DIR=/path/to/serpantinum/src/quickshell" >&2
    exit 1
fi
if [[ ! -f "$SRC/shell.qml" ]]; then
    echo "Не найден исходник ORBITAL: $SRC/shell.qml" >&2
    exit 1
fi

backup() {
    local f="$1"
    [[ -f "$f" ]] || return 0
    cp -a "$f" "$f.bak.lifeless.$STAMP"
}

copy_tree() {
    local name="$1"
    mkdir -p "$ORBITAL_DIR/$name"
    cp -a "$SRC/$name/." "$ORBITAL_DIR/$name/"
}

echo "==> backups ($STAMP)"
backup "$SERP_DIR/guide/GuidePopup.qml"
backup "$SERP_DIR/bar/BarModuleRegistry.qml"
backup "$CONFIG"
backup "$SERP_DIR/guide/orbital/OrbitalTab.qml"
for face in OrbitalBarBase.qml OrbitalBar.qml OrbitalPill.qml OrbitalStatus.qml qmldir; do
    backup "$SERP_DIR/bar/faces/orbital/$face"
done
backup "$UNIT_DIR/orbital.service"

echo "==> ORBITAL -> $ORBITAL_DIR"
mkdir -p "$ORBITAL_DIR"
cp -a "$SRC/shell.qml" "$SRC/OrbitalLauncher.qml" "$ORBITAL_DIR/"
for dir in Configuration Materials Scene Services Shaders; do
    copy_tree "$dir"
done
chmod 0644 "$ORBITAL_DIR/Configuration/settings.json" 2>/dev/null || true

echo "==> Serpantinum tab + bar face"
mkdir -p "$SERP_DIR/guide/orbital" "$SERP_DIR/bar/faces/orbital"
cp -a "$SRC/guide/OrbitalTab.qml" "$SERP_DIR/guide/orbital/OrbitalTab.qml"
cp -a "$SRC/bar/faces/orbital/." "$SERP_DIR/bar/faces/orbital/"

echo "==> settings + registry"
python3 "$SRC/patch_orbital.py" "$SERP_DIR" "$CONFIG"

echo "==> systemd user unit"
mkdir -p "$UNIT_DIR"
cp -a "$SRC/orbital.service" "$UNIT_DIR/orbital.service"
systemctl --user daemon-reload

AUTOSTART=1
if [[ -f "$CONFIG" ]]; then
    AUTOSTART="$(python3 - "$CONFIG" <<'PY'
import json, sys
try:
    data = json.load(open(sys.argv[1], encoding="utf-8"))
    print(1 if data.get("orbital", {}).get("autostart", True) else 0)
except Exception:
    print(1)
PY
)"
fi
if [[ "$AUTOSTART" == "1" ]]; then
    systemctl --user enable orbital.service >/dev/null 2>&1 || true
else
    systemctl --user disable orbital.service >/dev/null 2>&1 || true
fi

# Снимаем ранее запущенный вручную экземпляр, чтобы не было двух окон.
if pgrep -f "^qs -p ${ORBITAL_DIR}$" >/dev/null 2>&1; then
    pkill -f "^qs -p ${ORBITAL_DIR}$" || true
    sleep 0.4
fi

systemctl --user restart orbital.service
sleep 0.6

echo "==> reload Serpantinum"
if [[ -f "$SERP_ROOT/scripts/reload.sh" ]]; then
    bash "$SERP_ROOT/scripts/reload.sh" >/dev/null 2>&1 || true
else
    quickshell -p "$SERP_DIR/Shell.qml" ipc call main forceReload >/dev/null 2>&1 || true
fi

if systemctl --user is-active --quiet orbital.service; then
    echo "ORBITAL запущен: systemctl --user status orbital.service"
else
    echo "ORBITAL не поднялся. Логи: journalctl --user -u orbital.service -n 80" >&2
fi

echo "Готово. Вкладка: Настройки → ORBITAL. Пилюля в баре — по желанию: редактор бара → ORBITAL."
