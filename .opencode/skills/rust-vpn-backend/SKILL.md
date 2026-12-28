---
name: rust-vpn-backend
description: Рабочий процесс для Rust-проекта Lifeless и похожих VPN/backend-сервисов. Используй при сборке, тестах, профилировании, аудите зависимостей, отладке async/Tokio, проверке QUIC/TUN/UDP и нагрузочном тестировании. Содержит готовые команды для rust-analyzer, cargo-nextest, cargo-audit/deny, tokio-console, samply, bacon, oha, k6, vegeta, grpcurl, websocat и сетевой диагностики.
license: MIT
compatibility: opencode
metadata:
  domain: rust, networking, vpn, backend
  triggers: rust, cargo, tokio, quinn, vpn, quic, tun, udp, socks5, backend, load test, profiling, audit
---

# Rust / VPN / Backend

Набор инструментов и порядок проверки для `lifeless` и похожих проектов.
Все команды выполняются из корня репозитория, если не указано иное.

## Быстрый цикл

```bash
cargo check                     # типы и заимствования
cargo clippy --all-targets      # линтер; не делать cargo fix на весь проект
cargo nextest run               # быстрее и информативнее cargo test
cargo build --release
```

Перед сдачей обязательны `cargo nextest run` (или `cargo test`) и
`cargo build --release`. Для сетевых изменений — локальный e2e из `AGENTS.md`
с `--noproxy ''`, а не `--noproxy '*'`.

## Инструменты

| Инструмент | Зачем | Команда |
|---|---|---|
| `rust-analyzer` | LSP, диагностика, переходы | настроен в OpenCode `lsp` |
| `cargo-nextest` | параллельные тесты, retries, JUnit | `cargo nextest run` |
| `cargo-audit` | RUSTSEC-уязвимости | `cargo audit` |
| `cargo-deny` | advisories, дубликаты, источники; лицензии — после выбора лицензии проекта | `cargo deny check advisories bans sources` |
| `cargo-machete` | неиспользуемые зависимости | `cargo machete` |
| `cargo-expand` | раскрытие макросов | `cargo expand --bin lifeless` |
| `cargo-bloat` | кто раздувает бинарник | `cargo bloat --release -n 20` |
| `cargo-fuzz` | фаззинг парсеров/кадров | `cargo fuzz run <target>` |
| `tokio-console` | живые задачи, каналы, waker'ы | см. ниже |
| `samply` | профиль CPU на flamegraph в Firefox Profiler | `samply record ./target/release/lifeless ...` |
| `bacon` | TUI с check/clippy/test на каждое сохранение | `bacon` |
| `hyperfine` | сравнение команд/бенчмарков | `hyperfine '...'` |
| `cargo-binstall` | быстрая установка крейтов готовыми бинарниками | `cargo binstall <crate>` |
| `cargo-update` | обновление cargo-installed инструментов | `cargo install-update -a` |
| `btm`, `procs`, `dust` | мониторинг ресурсов | `btm`, `procs`, `dust` |

## Async / Tokio

`tokio-console` требует, чтобы бинарник был собран с `console-subscriber`
и включённым `tokio_unstable`. В этом проекте подписка ещё не добавлена.
Не добавляй её в релизный бинарник без feature-флага.

```bash
RUSTFLAGS="--cfg tokio_unstable" cargo run --features tokio-console
tokio-console http://127.0.0.1:6669
```

Если добавляешь поддержку, делай отдельную feature и не включай её в
`--release` по умолчанию: подписка меняет поведение рантайма.

## Профилирование

```bash
samply record ./target/release/lifeless serve -c test/server.conf
samply record ./target/release/lifeless connect -c test/client.conf
```

Для коротких участков лучше `perf`/`samply`, для размера бинарника —
`cargo bloat --release --crates`. Не профилируй debug-сборку: вывод не
показателен.

## Безопасность зависимостей

```bash
cargo audit
cargo deny check advisories bans sources
cargo machete
```

Перед обновлением крейтов проверь, что `deny.toml` (если появится) не
запрещает нужную лицензию. Секреты и мастер-ключи не попадают в логи и в
HTTP API; `Debug` у `Master` уже redacted.

## Фаззинг

Парсеры кадров, ClientHello, SOCKS5-адресов и UDP-заголовков — хорошие
кандидаты. Фаззинг не должен ходить в сеть.

```bash
cargo fuzz init
cargo fuzz add parse_frame
cargo fuzz run parse_frame -- -max_total_time=60
```

## VPN / TUN

```bash
systemctl --user is-active lifeless-vpn.service
sudo -n /usr/local/sbin/lifeless-tun-ctl status
curl -s --max-time 2 http://127.0.0.1:9999/
curl -sS --max-time 8 --noproxy '*' https://ifconfig.me; echo
curl -sS --max-time 8 --noproxy '*' -o /dev/null -w '%{http_code}\n' https://example.com
```

Ожидаемо: сервис `active`, TUN `on`, API отдаёт JSON, egress — адрес VPS,
`example.com` — 200. Если TUN `off`, а VPN `active`, включи TUN и проверь,
что трафик снова идёт через туннель. Не оставляй систему с TUN без
работающего SOCKS: это отрежет сеть.

Локальный e2e:

```bash
python3 -m http.server 8080 --bind 127.0.0.1
RUST_LOG=debug ./target/release/lifeless serve -c test/server.conf
RUST_LOG=debug ./target/release/lifeless connect -c test/client.conf
curl -v --noproxy '' --socks5-hostname 127.0.0.1:1080 http://127.0.0.1:8080/
./target/release/lifeless status
```

`e2e.sh` делает `pkill -f "lifeless ..."` и перезаписывает логи. Не запускай
его на общей машине без понимания последствий.

## Сеть и нагрузка

```bash
# HTTP: latency/throughput, keep-alive, concurrency
oha -z 10s -c 50 https://example.com/
k6 run script.js
vegeta attack -duration=10s -rate=100 -targets=targets.txt | vegeta report
bombardier -c 50 -d 10s https://example.com/
fortio load -c 50 -t 10s https://example.com/

# gRPC
grpcurl -plaintext -d '{"name":"x"}' 127.0.0.1:50051 pkg.Service/Method
grpcurl -plaintext 127.0.0.1:50051 list

# WebSocket
websocat ws://127.0.0.1:8080/ws

# Сеть до/после VPN
trip 1.1.1.1            # TUI traceroute
gping 1.1.1.1
bandwhich               # по процессам, нужен CAP_NET_RAW/root
```

Нагрузку на боевой сервер запускай только с разрешения и с ограничением
rate; не забивай канал 5.42.199.236 без предупреждения.

## Протокол и крипто

- Не меняй `MAGIC`, `VERSION`, `DELIM`, `client_auth_key` без миграции.
- `FRAME_HDR`, `tid` little-endian, flags/pad — инварианты.
- AEAD seq обязателен в nonce и AAD; повтор/перестановка должны падать.
- Секреты — только `getrandom`, не `util::rng_*`.
- Сравнение ключей — `subtle`, не `==`.
- TCP: лок записи на весь кадр; сервер пишет DATA последовательно.
- QUIC: отдельный stream на SOCKS-запрос; первый байт — `HELLO`.

## Чего не делать

- Не трогать `lifeless games`: `/home/lifeless`, `lifeless.service`,
  `lifeless-support.service`.
- Не запускать `cargo fix`/`cargo fmt` на весь репозиторий ради несвязанной
  задачи.
- Не коммитить `client.master`, `server.key`, реальные `server.conf`/
  `client.conf`.
- Не заявлять нереализованное (resume, revoke, rate limits, failover) как
  работающее.
