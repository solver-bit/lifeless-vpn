---
description: Статус VPN, TUN, локального API и внешнего egress
---

Проверь состояние VPN по выводу ниже. Если сервис `active`, а TUN `off`,
объясни риск и предложи включить TUN. Если egress не равен адресу VPS,
не делай вид, что туннель работает: найди причину (TUN, DNS, маршрут,
SOCKS-порт, сервис).

## systemd

!`systemctl --user is-active lifeless-vpn.service 2>&1`

## TUN

!`sudo -n /usr/local/sbin/lifeless-tun-ctl status 2>&1`

## API

!`curl -s --max-time 2 http://127.0.0.1:9999/ 2>&1`

## Egress

!`curl -sS --max-time 8 --noproxy '*' https://ifconfig.me 2>&1; echo`

## HTTP через TUN

!`curl -sS --max-time 8 --noproxy '*' -o /dev/null -w 'example=%{http_code}\n' https://example.com 2>&1`
