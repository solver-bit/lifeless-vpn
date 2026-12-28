# TUN / VPN hardening

Проверка 2026-11-17 после обновления системы. Ниже — реальные баги,
найденные на работающем TUN, и что исправлено в `deploy/tun/`.

## Что проверялось

- `lifeless check -c ~/.config/lifeless-proto/client-quic.conf` — OK;
- SOCKS5 `127.0.0.1:1080` — HTTP 200;
- TUN `lifeless0` — HTTP 200, IPv4 идёт через `172.19.0.2`;
- IPv6 — `curl -6` не проходит (ожидаемо);
- LAN `192.168.0.1` — HTTP 200 (идёт через TUN, но sing-box отправляет
  private-трафик в `direct`);
- DNS `resolvectl` — через `172.19.0.2`;
- Tor Browser — Tor 0.4.9.16, bootstrap 100%, `IsTor:true`, exit
  `23.191.200.80`; багов не найдено.

## Баги

### 1. DNS уходит мимо TUN (high)

`ip rule` содержит:

```text
9002: not from all dport 53 lookup main suppress_prefixlength 0
```

`dig @1.1.1.1 example.com` не появляется в `/run/lifeless-tun.log`, то есть
запрос уходит через `enp3s0`, а не через TUN. Приложения, которые не
используют systemd-resolved (hardcoded DNS, `dig @8.8.8.8`, некоторые
клиенты), раскрывают DNS-запросы провайдеру.

Причина: `auto_route` без `auto_redirect` оставляет `dport 53` в `main`
таблице. В `deploy/tun/sing-box.json` добавлено:

```json
"auto_redirect": true
```

Это включает nftables-путь sing-box и заставляет DNS-трафик идти через TUN.
Проверено в одноразовом network namespace: sing-box 1.13.21 создаёт
`nft`-правило `dnat ip to 172.30.0.2` для `dport 53`, а в `ip rule`
больше нет `dport 53 lookup main`.

### 2. AAAA-ответы при запрещённом IPv6 (medium)

TUN отклоняет IPv6, но DNS продолжает отдавать AAAA. `resolvectl query
example.com` возвращает `2606:4700:...`. Приложения с Happy Eyeballs
тратят время на попытку IPv6, а IPv6-only клиенты падают.

Исправление:

```json
"dns": {
  "strategy": "ipv4_only"
}
```

### 3. TUN-лог раскрывает DNS и адреса (medium)

`/run/lifeless-tun.log` был `root:root 0644` и писался на уровне `info`:
в нём видны `opencode.ai`, `example.com`, `ifconfig.me`, IP-адреса
назначения. Любой локальный пользователь мог читать журнал.

Исправление в `lifeless-tun-ctl.sh`:

- `umask 077`;
- `chmod 600 /run/lifeless-tun.log` перед запуском;
- `log.level` в `sing-box.json` — `warn`.

### 4. TUN можно поднять без VPN (high)

`lifeless-tun-ctl start` проверял только наличие интерфейса и PID, но не
SOCKS-порт. Если VPN-клиент не запущен, sing-box поднимал TUN и весь трафик
уходил в несуществующий `127.0.0.1:1080` — сеть полностью пропадала.

Исправление: перед запуском проверяется, что `127.0.0.1:1080` слушает;
иначе helper завершается с ошибкой.

### 5. Watchdog TUN живёт только в QML (medium)

`VpnState.qml` снимает TUN через два неудачных опроса VPN. Но если
Quickshell/Serpantinum не запущен или упал, TUN остаётся висеть. Это
fail-closed (сеть пропадает), а не утечка, но пользователь остаётся без
сети. Нужен root-watchdog или systemd-юнит, который проверяет
`127.0.0.1:1080` и сам останавливает sing-box. Пока не реализовано.

### 6. VPN не стартует после ребута (medium)

`systemctl --user is-enabled lifeless-vpn.service` → `disabled`.
`VpnState.autoConnect` по умолчанию `false` и не читает фактическое
состояние `is-enabled`. Даже если включить autoConnect, TUN после ребута
сам не поднимется: `VpnState` не запускает TUN автоматически.

Текущее состояние: VPN и TUN были подняты вручную после ребута. Если нужен
always-on, это отдельная задача: включить сервис, добавить автозапуск TUN
и watchdog.

### 7. ICMP-пинг врёт (low)

`ping 8.8.8.8` и `ping example.com` возвращают `0.06–0.09 ms` — sing-box
отвечает на ICMP локально, не проверяя туннель. Для проверки связи
используйте `curl`/`lifeless check`, а не ping.

## Как применить

```bash
sudo bash /home/solver/lifelessproto/deploy/tun/install-root.sh
sudo -n /usr/local/sbin/lifeless-tun-ctl stop
sudo -n /usr/local/sbin/lifeless-tun-ctl start
```

`install-root.sh` заменит `/etc/lifeless-tun.json`,
`/usr/local/sbin/lifeless-tun-ctl` и sudoers-правило. VPN-клиент при этом
не перезапускается; SOCKS-порт уже слушает.

## Как проверить

```bash
stat -c '%a %U:%G %n' /run/lifeless-tun.log     # 600 root:root
ip rule show | grep 9002                          # dport 53 main не должно быть
resolvectl query example.com                      # только A, без AAAA
dig @1.1.1.1 example.com                          # должен идти через TUN
nft list ruleset | grep -i sing                   # nft-правила auto_redirect
```

С `auto_redirect` команда `ip route get 1.1.1.1` может показывать
`dev enp3s0` — это нормально: маршрут выбирается до nft-перенаправления.
Проверяйте реальный путь по счётчикам `lifeless0` или по egress:

```bash
r0=$(cat /sys/class/net/lifeless0/statistics/rx_bytes)
dig @1.1.1.1 example.com >/dev/null
r1=$(cat /sys/class/net/lifeless0/statistics/rx_bytes)
echo "TUN rx: $((r1-r0))"
curl -sS --noproxy '*' https://ifconfig.me; echo   # 5.42.199.236
```

Для проверки DNS через TUN можно временно поставить `log.level=info`,
сделать `dig @1.1.1.1 <уникальный>.example.com` и убедиться, что запрос
появился в `/run/lifeless-tun.log`. После проверки вернуть `warn`.

## Не включать

`lifeless-tun.service` — отдельный systemd-юнит, который запускает второй
sing-box. Сейчас helper запускает процесс сам, юнит `disabled/inactive`.
Не включайте его, пока helper используется: будет два TUN-процесса.
