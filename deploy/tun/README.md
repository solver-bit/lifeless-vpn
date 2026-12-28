# TUN-режим: весь IPv4 TCP и UDP через Lifeless

TUN + sing-box как userspace-стек, outbound — SOCKS5 `127.0.0.1:1080`
(клиент Lifeless, QUIC). Работает для браузеров, Telegram, Steam, CLI и
любых приложений, которые не умеют SOCKS5. TUN-интерфейс — `lifeless0`,
маршруты — table 2022, policy rules 9000–9010. `strict_route` работает
как kill switch: при падении TUN IPv4-трафик не уходит напрямую. IPv6
пока не заворачивается в TUN — это отдельная задача.

UDP идёт по цепочке:

```text
приложение → TUN lifeless0 → sing-box SOCKS outbound
           → SOCKS5 UDP ASSOCIATE 127.0.0.1:1080
           → Lifeless QUIC DATAGRAM → сервер → target
```

DNS перехватывается sing-box и резолвится через DoH внутри туннеля.
Не-DNS UDP (игры, VoIP, STUN, QUIC-сайты) уходит в UDP-релей.

## Что проверено

TCP:

- `resolvectl query example.com` резолвит через `172.19.0.2` (DNS hijack);
- `curl https://ifconfig.me` возвращает `5.42.199.236`;
- `curl https://example.com` → HTTP 200;
- 10 МБ через TUN и 10 МБ через SOCKS5 дают одинаковый `sha256`
  (`e5b844cc…b3e55d`);
- `ip route get 5.42.199.236` идёт через `enp3s0`, а `1.1.1.1` — через
  `lifeless0`;
- после `lifeless-tun-ctl stop` интерфейс, маршруты и правила удаляются,
  обычный интернет возвращается;
- выключение VPN из UI автоматически снимает TUN.

UDP (SOCKS5 UDP ASSOCIATE и TUN):

- IPv4 echo `127.0.0.1:19090`, второй target `127.0.0.1:19091` в одной
  ассоциации;
- IPv6 echo `[::1]:19092`;
- domain target `localhost:19090`;
- 10 датаграмм подряд, ответы приходят без потерь на loopback;
- DNS-запрос к `1.1.1.1:53` через публичный сервер — валидный ответ;
- STUN binding к `stun.l.google.com:19302` и `stun.nextcloud.com:3478`
  **через TUN** — валидные ответы (`0x0101`, magic `0x2112A442`, txid);
- `curl --http3-only https://cloudflare.com/` **через TUN** → HTTP 301,
  то есть реальный QUIC/HTTP3 через UDP-релей;
- oversize (> ~1385 байт) дропается, ассоциация не рвётся.

TCP-relay (когда QUIC недоступен) теперь с Reality-like fallback:

- `openssl s_client -connect 5.42.199.236:24443 -servername www.microsoft.com`
  видит настоящий TLS 1.3-сертификат Microsoft;
- чужой SNI получает `unrecognized_name` (alert 112);
- свой TCP-клиент проходит `check` и HTTP 200 через SOCKS;
- TUN можно переключить на `TCP / FALLBACK` в профиле, но UDP в TCP-режиме
  не работает.

**Важно:** `fallback: www.microsoft.com:443` — демонстрационный cover.
Для боевого использования поднимите свой сайт/nginx с валидным сертификатом
на этом VPS (`fallback: 127.0.0.1:8443`) или используйте домен, которым
владеете. Не используйте чужие домены без прав: это юридический и
abuse-риск, а несоответствие IP/SNI/сертификата всё равно видно зонду.

## Требования

1. Сервер собран с UDP-релеем и в `server.conf` есть `udp: on`.
2. Запущен клиент Lifeless (SOCKS5 на 1080):
   ```bash
   systemctl --user start lifeless-vpn.service
   curl -s http://127.0.0.1:9999/
   ```
3. Установлена root-часть (см. ниже).
4. root нужен только helper'у `lifeless-tun-ctl`; полный sudo не выдаётся.
5. **Cloudflare WARP не должен работать одновременно с Lifeless TUN.**
   Новый helper сам временно отключает WARP на время VPN и возвращает его
   после остановки; для этого нужен переустановленный root-helper
   (`install-root.sh`). Другие VPN/TUN (WireGuard, Tailscale, OpenVPN и
   т.п.) helper не отключает — их нужно выключить вручную, иначе будет
   ошибка запуска.

## Установка root-части

Один раз (и после каждого изменения `deploy/tun/sing-box.json`):

```bash
sudo bash /home/solver/lifelessproto/deploy/tun/install-root.sh
```

Скрипт создаёт:

- `/usr/local/bin/sing-box` — root-owned копия бинарника;
- `/etc/lifeless-tun.json` — root-owned конфиг;
- `/usr/local/sbin/lifeless-tun-ctl` — helper
  `prestart|start|stop|status`;
- `/etc/systemd/system/lifeless-tun.service` — systemd-unit с `Restart=on-failure`;
- `/etc/sudoers.d/lifeless-tun` — NOPASSWD **только** на
  `lifeless-tun-ctl prestart|start|stop|status`.

Unit **не включается в автозагрузку**: TUN запускается helper'ом после
старта `lifeless-vpn.service` или `lifeless-vpn-tcp.service` (в их
`ExecStartPost`) и снимается в `ExecStopPost`. Так TUN не остаётся
висеть без VPN.

В `deploy/systemd/lifeless-vpn.service` и `lifeless-vpn-tcp.service` есть
`ExecStartPre=-... lifeless-tun-ctl prestart`: он отключает Cloudflare WARP
**до** старта `lifeless connect`, чтобы клиент сразу поднял QUIC по
физическому интерфейсу, а не через WARP, который через секунду погаснет.
После обновления unit-файлов скопируйте их в `~/.config/systemd/user/` и
выполните `systemctl --user daemon-reload`.

## Запуск и остановка

```bash
sudo -n /usr/local/sbin/lifeless-tun-ctl prestart # проверить VPN и погасить WARP
sudo -n /usr/local/sbin/lifeless-tun-ctl start
sudo -n /usr/local/sbin/lifeless-tun-ctl status   # on
sudo -n /usr/local/sbin/lifeless-tun-ctl stop     # снять TUN и вернуть WARP
```

Helper вызывает `systemctl start|stop lifeless-tun.service`, а не плодит
фоновый sing-box. Поэтому работает `Restart=on-failure`, а статус
`systemctl status lifeless-tun.service` показывает реальное состояние.

## Конфликт с Cloudflare WARP (и другими VPN/TUN)

WARP поднимает собственный TUN (`CloudflareWARP`), меняет маршруты, DNS и
правила policy routing. При одновременном запуске с Lifeless TUN возможна
гонка: WARP видит смену интерфейсов/DNS, его туннель падает с
`InternalTunnelError`, не откатывает DNS, а `lifeless`/`sing-box` теряют
маршрут до сервера — в итоге «подключился, и интернет пропал целиком».
Поэтому helper:

1. В `prestart`/`start` проверяет `warp-cli --accept-tos status` и
   интерфейс `CloudflareWARP`. Если WARP подключён — вызывает
   `warp-cli --accept-tos disconnect`, ждёт до 8 с исчезновения
   подключения и пишет маркер `/run/lifeless-tun.warp-paused` (0600).
2. Если WARP не отключается (Always On/политика) или нет `warp-cli` —
   TUN не запускается, а сеть остаётся рабочей через WARP; в журнале
   будет понятная ошибка.
3. В `stop` после снятия `lifeless0` возвращает WARP:
   `warp-cli --accept-tos connect`.
4. Если поднят другой TUN/WireGuard-интерфейс (кроме `lifeless0` и
   `CloudflareWARP`) — запуск прерывается с перечнем интерфейсов.

Проверить вручную:

```bash
warp-cli --accept-tos status
ip -o link show up type tun
journalctl --user -u lifeless-vpn.service -b --no-pager | tail -20
```

То же самое делает тумблер `SYSTEM TUN` в поповере Serpantinum: он вызывает
тот же helper через `sudo -n`, а статус читает через `ip link show lifeless0`
без sudo.

Прямой запуск sing-box для отладки не используйте: он обойдёт helper,
оставит маршруты при падении и не будет управляться systemd.

## Проверка

```bash
ip addr show lifeless0
ip route show table 2022
ip rule
resolvectl query example.com
curl -sS --noproxy '*' https://ifconfig.me; echo
curl -sS --noproxy '*' -o /dev/null -w '%{http_code}\n' https://example.com
ip route get 5.42.199.236    # должен идти через физический интерфейс
ip route get 1.1.1.1         # должен идти через lifeless0
```

Целостность большим файлом:

```bash
curl -sS --noproxy '*' -o /tmp/tun-10mb.bin \
  https://proof.ovh.net/files/10Mb.dat
sha256sum /tmp/tun-10mb.bin
curl -sS --noproxy '' --socks5-hostname 127.0.0.1:1080 \
  -o /tmp/socks-10mb.bin https://proof.ovh.net/files/10Mb.dat
sha256sum /tmp/socks-10mb.bin
```

UDP через SOCKS5 (без TUN):

```bash
# локальный echo:
python3 - <<'PY'
import socket
s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
s.bind(("127.0.0.1", 19090))
while True:
    d, a = s.recvfrom(65535)
    s.sendto(d, a)
PY
# затем SOCKS5 UDP ASSOCIATE на 127.0.0.1:1080 и пакет на 127.0.0.1:19090
```

## Как устроена маршрутизация

- `auto_route` + `strict_route` забирают IPv4-трафик в `lifeless0`;
- `route_exclude_address: ["5.42.199.236/32"]` исключает IP сервера, чтобы
  QUIC-клиент не ходил сам в себя;
- правило `172.19.0.0/30 -> reject (drop)` после `hijack-dns` не даёт
  пакетам к адресу TUN (172.19.0.2) уйти в `direct` и зациклиться обратно
  в тот же TUN (известная петля sing-box на Windows/старых версиях);
- `ip_is_private` отправляет локальные сети в `direct`;
- DNS: `auto_route` назначает `172.19.0.2` DNS-сервером для `lifeless0`;
  правила `{"action":"sniff"}` + `{"protocol":"dns","action":"hijack-dns"}`
  перехватывают эти запросы и резолвят через DoH `1.1.1.1` с
  `detour: lifeless`;
- остальной UDP идёт в `final: lifeless` — SOCKS5 UDP ASSOCIATE;
- `ip_version: 6` отклоняет IPv6, если он всё же попадёт в TUN;
- `strict_route` ставит DROP-правила на границе TUN, это и есть kill
  switch: если sing-box упадёт, IPv4-трафик не уйдёт через `enp3s0`.

## UDP-релей: протокол и ограничения

Проводной формат (QUIC DATAGRAM, unreliable):

```text
[ver=1][flags][assoc_id u32 BE][seq u32 BE][atyp/addr/port][payload]
```

Control stream после HELLO/challenge/tag:

```text
OP_UDP_ASSOCIATE (0x02) + assoc_id + flags + idle_hint
OP_UDP_KEEPALIVE (0x03)
OP_UDP_CLOSE     (0x04)
```

Сервер:

- один UDP-сокет IPv4 и один IPv6 на ассоциацию;
- target'ы: до 64 на ассоциацию, idle timeout 60 с;
- принимает ответы только от адреса/порта из target-таблицы;
- блокирует private/loopback/link-local/CGNAT/multicast, порты кроме
  `53`, `123`, `443` и `>=1024`;
- `udp_allow_private: on` — только для локальных тестов;
- payload больше `max_datagram_size - заголовок` дропается.

Ограничения:

- UDP работает **только через QUIC**; TCP-fallback UDP не умеет.
- Нет FEC/повторов: QUIC DATAGRAM не гарантирует доставку, приложение
  само решает, повторять ли пакет.
- Нет `udp_accept_any`: ответ должен прийти с того же IP:port, куда ушёл
  запрос. STUN/P2P-серверы, отвечающие с другого адреса, могут не работать.
- IPv6 в TUN не заворачивается; UDP-релей умеет IPv6-target, но системы
  с TUN его не получат.
- Нет rate-limit на pps/байты; сервер рассчитан на доверенного клиента.

## Важные ограничения

- Это **TUN через sing-box**, а не встроенный TUN в `lifeless`.
- `strict_route`/`auto_route` требуют root и могут конфликтовать с Docker/VPN;
  с Cloudflare WARP helper разводит их по времени (см. выше), другие
  VPN/TUN нужно выключать вручную.
- Если серверный IP изменится — поправь `5.42.199.236/32` в
  `route_exclude_address` и `ip_cidr`, переустанови конфиг.
- `/usr/local/bin/sing-box` — root-owned копия; после обновления
  `~/.local/bin/sing-box` переустанови root-часть.
- TUN — systemd **system** unit (не user), потому что TUN и маршруты
  привилегированные. Управление — только через helper, чтобы не было
  второго sing-box и потерянных маршрутов.

## Обновление конфига

`/etc/lifeless-tun.json` — root-owned, поэтому после правки
`deploy/tun/sing-box.json` его нужно переустановить:

```bash
sudo bash /home/solver/lifelessproto/deploy/tun/install-root.sh
```

Скрипт также переустанавливает helper и sudoers-правило; это безопасно
повторять.

Серверная часть:

```bash
# на VPS, после сборки нового бинарника
systemctl stop lifeless-proto.service
install -m 0750 -o root -g lifeless-proto lifeless /opt/lifeless-proto/lifeless
grep -q '^udp:' /opt/lifeless-proto/server.conf || echo 'udp: on' >> /opt/lifeless-proto/server.conf
systemctl start lifeless-proto.service
journalctl -u lifeless-proto.service -n 20 --no-pager
```

## Диагностика

`connection: open connection to ... loopback connection to TUN range` в
`/run/lifeless-tun.log` означает, что в `route.rules` нет
`{"action":"sniff"}` перед `{"protocol":"dns","action":"hijack-dns"}`.
Проверка конфига:

```bash
sing-box check -c /home/solver/lifelessproto/deploy/tun/sing-box.json
```

Посмотреть, что реально установлено:

```bash
cat /etc/lifeless-tun.json
sudo -n /usr/local/sbin/lifeless-tun-ctl status
tail -50 /run/lifeless-tun.log
```

Если UDP не проходит, проверьте:

```bash
curl -s http://127.0.0.1:9999/     # udp_datagrams / udp_assoc
journalctl --user -u lifeless-vpn.service -n 50 --no-pager
journalctl -u lifeless-proto.service -n 50 --no-pager
grep -n '^udp' /opt/lifeless-proto/server.conf
```

## Постоянный режим и автозапуск

TUN не включайте через `systemctl enable lifeless-tun.service`: он должен
стартовать только после VPN-клиента. Автозапуск уже встроен в user-units:

```ini
ExecStartPost=-/usr/bin/sudo -n /usr/local/sbin/lifeless-tun-ctl start
ExecStopPost=-/usr/bin/sudo -n /usr/local/sbin/lifeless-tun-ctl stop
```

То есть `systemctl --user start lifeless-vpn.service` поднимает VPN и TUN,
а `stop` снимает оба. Если VPN упал и systemd перезапускает его, TUN
перезапустится следом.

Проверка:

```bash
systemctl --user status lifeless-vpn.service --no-pager
systemctl status lifeless-tun.service --no-pager
sudo -n /usr/local/sbin/lifeless-tun-ctl status
```
