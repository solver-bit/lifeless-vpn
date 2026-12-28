#!/usr/bin/env bash
# Запускать один раз: sudo bash deploy/tun/install-root.sh
set -euo pipefail
if [[ "${EUID}" -ne 0 ]]; then
  echo "нужен root: sudo bash $0" >&2
  exit 1
fi

SRC=/home/solver/lifelessproto/deploy/tun
USER_NAME=${SUDO_USER:-solver}

if ip link show lifeless0 >/dev/null 2>&1; then
  echo "TUN уже поднят — сначала останови его: sudo -n /usr/local/sbin/lifeless-tun-ctl stop" >&2
  exit 1
fi

STAMP=$(date +%Y%m%d-%H%M%S)
for f in /usr/local/sbin/lifeless-tun-ctl /etc/lifeless-tun.json /etc/systemd/system/lifeless-tun.service; do
  if [[ -e "$f" ]]; then cp -a "$f" "$f.bak.$STAMP"; fi
done

install -o root -g root -m 0755 "$SRC/lifeless-tun-ctl.sh" /usr/local/sbin/lifeless-tun-ctl
install -o root -g root -m 0755 /home/solver/.local/bin/sing-box /usr/local/bin/sing-box
install -o root -g root -m 0644 "$SRC/sing-box.json" /etc/lifeless-tun.json
install -o root -g root -m 0644 "$SRC/lifeless-tun.service" /etc/systemd/system/lifeless-tun.service

# TUN запускается helper'ом после старта VPN, а не сам по себе при загрузке.
systemctl disable lifeless-tun.service >/dev/null 2>&1 || true

cat >/etc/sudoers.d/lifeless-tun <<SUDO
${USER_NAME} ALL=(root) NOPASSWD: /usr/local/sbin/lifeless-tun-ctl prestart, /usr/local/sbin/lifeless-tun-ctl start, /usr/local/sbin/lifeless-tun-ctl stop, /usr/local/sbin/lifeless-tun-ctl status
SUDO
chmod 0440 /etc/sudoers.d/lifeless-tun
visudo -cf /etc/sudoers.d/lifeless-tun

systemctl daemon-reload
echo "Готово: TUN helper + systemd unit + kill switch установлены"
echo "NOPASSWD только для lifeless-tun-ctl prestart|start|stop|status"
echo "TUN запускается автоматически при старте lifeless-vpn.service / lifeless-vpn-tcp.service"
