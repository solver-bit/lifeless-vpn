# Lifeless VPN — Quickshell UI

> Основная интеграция теперь в `ui/serpantinum/`: bar pill + popup внутри
> Serpantinum. Этот каталог остаётся самостоятельным прототипом для превью
> и отладки дизайна без изменения shell.

Дизайн под **Serpantinum / Obsidian + Hyprland**: монохром, стекло,
скругления 16, ComicShannsMono Nerd Font, без цветного шума.

## Запуск

```bash
quickshell -p /home/solver/lifelessproto/ui/lifeless/shell.qml
```

## IPC

```bash
qs -c lifeless ipc call lifeless toggle
qs -c lifeless ipc call lifeless open
qs -c lifeless ipc call lifeless close
```

`Esc` закрывает панель.

## Hyprland

Пример:

```ini
exec-once = quickshell -p /home/solver/lifelessproto/ui/lifeless/shell.qml
bind = SUPER, V, exec, qs -c lifeless ipc call lifeless toggle
```

## Дизайн-токены

- фон `#000000`, панель `#e6000000`, surface `#1a1a1a` / `#2a2a2a`;
- текст `#ffffff`, subtext `#a0a0a0` / `#c0c0c0`, overlay `#5a5a5a`…;
- радиус 16, внутренние карточки 10;
- шрифт `ComicShannsMono Nerd Font`;
- состояние: `PROTECTED` / `STANDBY` / `CONNECTING`;
- транспорт: `QUIC · BBR · PQ` или `TCP · KEY CONFIRM`.

## Сейчас

Данные в `VpnState.qml` — реальный systemd user service (`lifeless-vpn.service`
/ `lifeless-vpn-tcp.service`) и API `127.0.0.1:9999`.
Управление идёт через systemd user units `lifeless-vpn.service` (QUIC) и
`lifeless-vpn-tcp.service` (TCP); статус читается из `http://127.0.0.1:9999/`.
Профили — `~/.config/lifeless-proto/client-quic.conf` и `client.conf`.
TCP-профиль использует Reality-like fallback: неопознанный TLS на сервере
уходит на cover-сайт, а свой клиент проходит MAC/early-tag. QUIC-профиль
пока сохраняет свой самоподписанный сертификат.

Тумблер `SYSTEM TUN` включает весь IPv4 TCP и UDP системы через sing-box
(`deploy/tun/`). Root-часть ставится один раз:

```bash
sudo bash /home/solver/lifelessproto/deploy/tun/install-root.sh
```

После этого UI вызывает только `sudo -n /usr/local/sbin/lifeless-tun-ctl
start|stop`; при выключении VPN TUN снимается автоматически. DNS идёт через
TUN, не-DNS UDP идёт в UDP-релей (QUIC DATAGRAM + SOCKS5 UDP ASSOCIATE),
IPv6 пока отклоняется. UDP работает только в QUIC-профиле.

Панель не трогает Serpantinum: это отдельный overlay, который можно
запускать рядом и вешать на `SUPER+V`. Интеграцию в bar pill делаем
отдельным патчем, чтобы обновление Serpantinum не ломало виджет.
