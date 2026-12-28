#!/usr/bin/env bash
# Управление TUN-слоем Lifeless (sing-box) через systemd.
# Запускается через sudo -n только для start|stop|status|prestart.
#
# Конфликт с Cloudflare WARP: WARP тоже поднимает TUN и меняет маршруты/DNS,
# поэтому одновременно с Lifeless TUN он ломает сеть. На время VPN WARP
# временно отключается через warp-cli и включается обратно в stop.
set -euo pipefail
umask 077

CONFIG=/etc/lifeless-tun.json
BIN=/usr/local/bin/sing-box
SERVICE=lifeless-tun.service
SOCKS=127.0.0.1:1080
PIDFILE=/run/lifeless-tun.pid
LOG=/run/lifeless-tun.log
WARP_MARKER=/run/lifeless-tun.warp-paused

need_root() {
  if [[ "${EUID}" -ne 0 ]]; then
    echo "нужен root" >&2
    exit 1
  fi
}

socks_ready() {
  ss -ltn 2>/dev/null | awk '{print $4}' | grep -qx "${SOCKS}"
}

check_config() {
  if [[ ! -r "${CONFIG}" ]]; then
    echo "нет ${CONFIG}" >&2
    return 1
  fi
  if ! command -v jq >/dev/null 2>&1; then
    echo "нет jq — не могу проверить конфиг" >&2
    return 1
  fi
  if ! jq empty "${CONFIG}" >/dev/null 2>&1; then
    echo "битый JSON: ${CONFIG}" >&2
    return 1
  fi
  if ! "${BIN}" check -c "${CONFIG}" >/dev/null 2>&1; then
    echo "sing-box не принял ${CONFIG}" >&2
    return 1
  fi
}

# --- конфликтующие VPN/TUN -------------------------------------------------

warp_connected() {
  if command -v warp-cli >/dev/null 2>&1; then
    local out
    out="$(timeout 5 warp-cli --accept-tos status 2>/dev/null || true)"
    if grep -qiE '^Status update:[[:space:]]*Connected' <<<"${out}"; then
      return 0
    fi
    if grep -qiE '^Status update:[[:space:]]*Disconnected' <<<"${out}"; then
      return 1
    fi
  fi
  ip -o link show up type tun 2>/dev/null |
    awk -F': ' '{print $2}' | cut -d@ -f1 | grep -qx 'CloudflareWARP'
}

foreign_vpn_interfaces() {
  {
    ip -o link show up type tun 2>/dev/null || true
    ip -o link show up type wireguard 2>/dev/null || true
  } | awk -F': ' '{print $2}' | cut -d@ -f1 |
    grep -Ev '^(lifeless0|CloudflareWARP)$' | sort -u | tr '\n' ' ' |
    sed 's/ $//'
}

check_foreign_vpn() {
  local list
  list="$(foreign_vpn_interfaces)"
  if [[ -n "${list}" ]]; then
    echo "Обнаружен другой VPN/TUN: ${list} — отключите его перед запуском Lifeless TUN" >&2
    return 1
  fi
}

pause_warp() {
  if [[ -f "${WARP_MARKER}" ]]; then
    return 0
  fi
  if ! warp_connected; then
    return 0
  fi
  if ! command -v warp-cli >/dev/null 2>&1; then
    echo "Обнаружен активный Cloudflare WARP, но нет warp-cli — отключите WARP вручную" >&2
    return 1
  fi
  echo "Обнаружен активный Cloudflare WARP — временно отключаю его на время VPN" >&2
  if ! timeout 8 warp-cli --accept-tos disconnect >/dev/null 2>&1; then
    if warp_connected; then
      echo "не удалось отключить Cloudflare WARP (warp-cli disconnect) — отключите его вручную" >&2
      return 1
    fi
  fi
  : >"${WARP_MARKER}"
  chmod 600 "${WARP_MARKER}"
  for _ in $(seq 1 32); do
    if ! warp_connected; then
      return 0
    fi
    sleep 0.25
  done
  echo "Cloudflare WARP не отключился за 8 с (Always On/политика?) — отключите его вручную: warp-cli --accept-tos disconnect" >&2
  return 1
}

restore_warp_if_paused() {
  [[ -f "${WARP_MARKER}" ]] || return 0
  rm -f "${WARP_MARKER}"
  if command -v warp-cli >/dev/null 2>&1; then
    if timeout 8 warp-cli --accept-tos connect >/dev/null 2>&1; then
      echo "Cloudflare WARP снова включён" >&2
    else
      echo "не удалось вернуть Cloudflare WARP — включите его вручную: warp-cli --accept-tos connect" >&2
    fi
  fi
}

# Вызывается из ExecStartPre до старта lifeless connect: если WARP активен,
# его нужно погасить до того, как клиент установит QUIC-соединение, иначе
# при последующем отключении WARP соединение оборвётся.
prestart() {
  need_root
  check_foreign_vpn || return 1
  if ! pause_warp; then
    restore_warp_if_paused
    return 1
  fi
}

start() {
  need_root
  if systemctl is-active --quiet "${SERVICE}"; then
    exit 0
  fi
  if ip link show lifeless0 >/dev/null 2>&1; then
    # TUN уже поднят вручную/старым helper'ом — не плодим второй.
    exit 0
  fi
  for _ in $(seq 1 50); do
    if socks_ready; then
      break
    fi
    sleep 0.1
  done
  if ! socks_ready; then
    echo "VPN SOCKS ${SOCKS} не слушает — TUN не запускаю" >&2
    exit 1
  fi
  check_config
  if ! check_foreign_vpn; then
    exit 1
  fi
  if ! pause_warp; then
    restore_warp_if_paused
    exit 1
  fi
  : >"${LOG}"
  chmod 600 "${LOG}"
  if ! systemctl start "${SERVICE}"; then
    systemctl stop "${SERVICE}" >/dev/null 2>&1 || true
    restore_warp_if_paused
    echo "не удалось запустить ${SERVICE}" >&2
    exit 1
  fi
  for _ in $(seq 1 50); do
    if ip link show lifeless0 >/dev/null 2>&1; then
      exit 0
    fi
    sleep 0.1
  done
  systemctl status "${SERVICE}" --no-pager >&2 || true
  systemctl stop "${SERVICE}" >/dev/null 2>&1 || true
  restore_warp_if_paused
  echo "TUN не появился за 5 секунд" >&2
  exit 1
}

stop() {
  need_root
  systemctl stop "${SERVICE}" >/dev/null 2>&1 || true
  if [[ -f "${PIDFILE}" ]]; then
    kill "$(cat "${PIDFILE}")" 2>/dev/null || true
    rm -f "${PIDFILE}"
  fi
  restore_warp_if_paused
}

case "${1:-}" in
  prestart)
    prestart
    ;;
  start)
    start
    ;;
  stop)
    stop
    ;;
  status)
    if ip link show lifeless0 >/dev/null 2>&1; then
      echo on
    else
      echo off
    fi
    ;;
  check)
    need_root
    check_config
    socks_ready
    ;;
  *)
    echo "usage: $0 prestart|start|stop|status" >&2
    exit 2
    ;;
esac
