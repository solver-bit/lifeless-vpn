# Инструменты разработки

Установлено в `~/.local/bin` (без `sudo`), чтобы не менять системные пакеты.
Системный Rust — Arch Linux `rustc 1.99.1`, `rustup` не используется.

## Rust

| Инструмент | Версия | Зачем |
|---|---|---|
| `rust-analyzer` | 0.3.3121 (2026-11-16) | LSP: диагностика, переходы, автодополнение |
| `cargo-nextest` | 0.9.152 | быстрые параллельные тесты, JUnit/retries |
| `cargo-audit` | 0.23.0 | RUSTSEC-уязвимости |
| `cargo-deny` | 0.21.0 | advisories, лицензии, дубликаты, источники |
| `cargo-machete` | 0.10.1 | неиспользуемые зависимости |
| `cargo-expand` | 1.0.127 | раскрытие макросов |
| `cargo-bloat` | 0.12.1 | размер бинарника по крейтам/функциям |
| `cargo-fuzz` | 0.13.2 | фаззинг парсеров и кадров |
| `tokio-console` | 0.1.14 | задачи/каналы/waker'ы Tokio |
| `samply` | 0.13.1 | профиль CPU → Firefox Profiler |
| `cargo-flamegraph` | 0.6.15 | flamegraph через `perf` |
| `cargo-outdated` | 0.19.0 | устаревшие зависимости |
| `cargo-llvm-lines` | 0.4.48 | вклад generics в объём LLVM IR |
| `cargo-watch` | 8.5.3 | перезапуск команд на изменения |
| `bacon` | 3.26.0 | TUI с check/clippy/test на сохранение |
| `cargo-insta` | 1.49.0 | snapshot-тесты |
| `cargo-binstall` | 1.27.0 | установка крейтов готовыми бинарниками |
| `cargo-update` | 22.1.5 | обновление cargo-installed инструментов |

`cargo-flamegraph` требует `perf`; его нет в системе. `samply` работает без
`perf`, но при `perf_event_paranoid=2` профилирование ограничено
пользовательским пространством. Для полноценного профиля:

```bash
sudo pacman -S --needed perf
```

`tokio-console` требует `console-subscriber` и `cfg(tokio_unstable)` в
приложении. В текущем `lifeless` подписка не включена, чтобы не менять
поведение релизного рантайма.

### rust-src для rust-analyzer

В Arch пакет `rust` не содержит исходников стандартной библиотеки, поэтому
`rust-analyzer` не может раскрыть макросы (`cannot load standard library`).
Исходники `rust-src 1.99.1` распакованы в
`~/.local/share/rust-src/rust-src-1.99.1/`.

В `~/.config/opencode/opencode.json` LSP настроен так:

```json
"lsp": {
  "rust-analyzer": {
    "command": ["/home/solver/.local/bin/rust-analyzer"],
    "extensions": [".rs"],
    "env": {
      "RUST_SRC_PATH": "/home/solver/.local/share/rust-src/rust-src-1.99.1/rust-src/lib/rustlib/src/rust/library"
    },
    "initialization": {
      "cargo": { "allFeatures": true },
      "check": { "command": "clippy" },
      "checkOnSave": true,
      "procMacro": { "enable": true },
      "rustc": {
        "source": "/home/solver/.local/share/rust-src/rust-src-1.99.1/rust-src/lib/rustlib/src/rust"
      }
    }
  }
}
```

После обновления системного Rust нужно скачать `rust-src` той же версии:

```bash
curl -fLO https://static.rust-lang.org/dist/rust-src-<version>.tar.xz
tar xf rust-src-<version>.tar.xz -C ~/.local/share/rust-src
```

и обновить оба пути в конфиге OpenCode. Проверка без редактора:

```bash
RUST_SRC_PATH=~/.local/share/rust-src/rust-src-1.99.1/rust-src/lib/rustlib/src/rust/library \
  ~/.local/bin/rust-analyzer diagnostics .
```

## OpenCode

- Глобальные плагины `lifeless-analytics` и `agent-tree` не тронуты.
- LSP `rust-analyzer` добавлен в глобальный `opencode.json`.
- Project skill: `.opencode/skills/rust-vpn-backend/SKILL.md`.
- Команды: `.opencode/commands/rust-check.md`, `rust-audit.md`,
  `vpn-status.md`. Они используют shell-блоки с фиксированными командами;
  не добавляйте туда пользовательский ввод.
- Сторонние OpenCode-плагины для Rust/VPN не устанавливались: зрелых
  специализированных плагинов нет, а непроверенный код получает доступ к
  сессии и файлам. Вместо них — локальный skill + команды.

## VPN и сеть

| Инструмент | Зачем |
|---|---|
| `trip` (trippy) | TUI traceroute |
| `gping` | график ping |
| `bandwhich` | трафик по процессам (нужен `CAP_NET_RAW`/root) |
| `btm` | мониторинг CPU/RAM/сети |
| `procs` | процессы |
| `dust` | размер каталогов |
| `usql` | универсальный SQL-клиент (PostgreSQL/MySQL/SQLite) |

Системных `iperf3`, `mtr`, `tcpdump`, `tshark`, `nc`, `psql`, `redis-cli`,
`docker`/`podman` нет. Их установка требует `sudo`:

```bash
sudo pacman -S --needed iperf3 mtr tcpdump wireshark-cli openbsd-netcat \
  postgresql valkey podman perf
```

`redis` в Arch заменён на `valkey`; пакет `valkey` предоставляет `redis`
и содержит `redis-cli`. `tcpdump`/`tshark` требуют root или `CAP_NET_RAW`;
для QUIC/UDP-отладки без root используйте `RUST_LOG=debug` и счётчики `/`
API клиента.

Если `pacman -S` падает с `breaks dependency 'libcrypto.so=3-64'`, это
partial upgrade: репозиторий уже перешёл на OpenSSL 4.1, а система — нет.
Не используйте `--ignore openssl`. Сначала полное обновление:

```bash
sudo pacman -Syu
```

В плане `-Syu` уже есть `openssl-3` 3.5.9-2 — он ставится рядом с
`openssl` 4.x и сохраняет `libcrypto.so=3-64`/`libssl.so=3-64` для старых
AUR-бинарников. Отдельно `openssl-3` нужен только если его не было в
транзакции:

```bash
sudo pacman -S --needed openssl-3
```

После обновления glibc/systemd/kernel нужна перезагрузка.

## Нагрузка и backend

| Инструмент | Зачем |
|---|---|
| `oha` | HTTP load с TUI |
| `k6` | сценарные нагрузочные тесты |
| `vegeta` | rate-based HTTP attack/report |
| `bombardier` | быстрый HTTP benchmark |
| `fortio` | load + gRPC + latency histogram |
| `grpcurl` | gRPC-запросы без IDL |
| `websocat` | WebSocket-клиент |
| `buf` | protobuf lint/breaking/generate |
| `hyperfine` | сравнение CLI-команд |
| `just` | task runner |

Примеры:

```bash
oha -z 10s -c 50 https://example.com/
k6 run script.js
vegeta attack -duration=10s -rate=100 -targets=targets.txt | vegeta report
grpcurl -plaintext 127.0.0.1:50051 list
websocat ws://127.0.0.1:8080/ws
```

Не запускайте нагрузку на боевой `5.42.199.236` без разрешения и rate-limit.

## Аудит проекта

На 2026-11-17:

- `cargo audit` — чисто;
- `cargo deny check advisories` — `advisories ok`;
- `cargo machete` — неиспользуемых зависимостей нет;
- `cargo nextest run` — 25/25;
- `cargo build --release` — успешно.

`rustls-pemfile 2.2.0` был unmaintained (RUSTSEC-2025-0134). Заменён на
`rustls-pki-types` с `PemObject` в `src/quic.rs`; зависимость
`rustls-pemfile` удалена из `Cargo.toml`.

`cargo deny check licenses` требует выбрать лицензию самого проекта: в
`Cargo.toml` нет поля `license`, поэтому проверка лицензий падает. Это
осознанно не менялось. После выбора лицензии добавьте `license = "..."` в
`Cargo.toml` и `deny.toml` с allowlist.

`cargo outdated` показывает мажорные обновления `base64 0.23`,
`chacha20poly1305 0.11`, `getrandom 0.4`, `socket2 0.6`,
`x25519-dalek 3.0`. Их нельзя обновлять вслепую: это крипто и сетевой слой;
нужны отдельные задачи и проверка совместимости.

## Обновление инструментов

```bash
cargo install-update -a          # только cargo-installed
cargo binstall <crate>@latest    # prebuilt, если есть
```

Prebuilt-бинарники (`rust-analyzer`, `nextest`, `audit`, `deny`, `sccache`,
`oha`, `k6`, `samply`, `buf` и т.д.) обновляются скачиванием нового release
с GitHub; `cargo install-update` их не видит.
