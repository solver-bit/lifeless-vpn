# AGENTS.md

Навигация для AI-агентов и контрибьюторов. Проект — **прототип** туннеля, а не
готовый VPN: часть возможностей заявлена в CLI/комментариях, но не реализована.
Перед изменениями прочитайте раздел «Известные проблемы».

## Что это

`lifeless` — один Rust-бинарник с подкомандами:

- `gen` — генерирует мастер-секрет, `server.conf`, `client.conf`, `client.master`,
  `server.key`, `nodes.db`; с `--quic` ещё `quic-cert.pem`/`quic-key.pem`;
- `serve` — сервер на VPS: TCP и (если включён) QUIC, проксирует потоки в upstream;
- `connect` — клиент: поднимает локальный SOCKS5; транспорт `tcp` или `quic`;
- `check` — проверка профиля (TCP+key confirmation или QUIC+key confirmation);
- `revoke` — ротация мастер-секрета и всех ключей; перезаписывает `auth:` в
  `server.conf`, `client.master` и `client.conf` (применить можно через
  `kill -HUP <serve>` — hot reload auth, либо перезапуском);
- `status` — читает локальный HTTP API клиента.

Стек: Rust 2021, Tokio, `anyhow`, `tracing`, `clap`; TCP-режим —
X25519 + XChaCha20-Poly1305, BLAKE3-KDF и TLS-подобная маскировка; QUIC-режим —
`quinn` + `rustls` (TLS 1.3, BBR, X25519MLKEM768), отдельный stream на каждый
SOCKS-запрос. TCP остаётся fallback'ом, но именно QUIC-режим предназначен для
плохих сетей.

Комментарии и пользовательские строки — на русском. Держите этот стиль.

## Быстрые команды

| Задача | Команда |
|---|---|
| Сборка | `cargo build --release` |
| Тесты | `cargo test` |
| Проверка типов/варнингов | `cargo check` |
| Генерация конфигов | `./target/release/lifeless gen --domain 203.0.113.10 --dir /tmp/lifeless-conf` |
| Генерация с QUIC | `./target/release/lifeless gen --domain 203.0.113.10 --dir /tmp/lifeless-conf --quic` |
| Генерация с Reality fallback | `./target/release/lifeless gen --domain 203.0.113.10 --dir /tmp/lifeless-conf --quic --fallback www.microsoft.com:443` |
| Сервер (локально) | `RUST_LOG=debug ./target/release/lifeless serve -c test/server.conf` |
| Клиент (локально) | `RUST_LOG=debug ./target/release/lifeless connect -c test/client.conf` |
| Статус клиента | `./target/release/lifeless status` |
| Проверка профиля | `./target/release/lifeless check -c test/client.conf` |
| Перечитать auth/blacklist | `kill -HUP $(pgrep -f 'lifeless serve')` |
| Отпечаток QUIC-серта | `./target/release/lifeless certfp --cert quic-cert.pem [--update client.conf]` |
| OpenCode-плагин VPN | `bash plugins/opencode-lifeless/install.sh` |
| TUN prestart/start/stop/status | `sudo -n /usr/local/sbin/lifeless-tun-ctl prestart\|start\|stop\|status` |

`gen` резолвит `--domain` **в момент генерации** и записывает в профиль уже
IP-адрес. Если IP сервера потом меняется, профиль надо перегенерировать.

`serve` требует, чтобы рядом с `server.conf` лежал мастер-файл
(`client.master`, `master.key` или `server.master`), хотя фактическая
аутентификация берётся из `auth:` в `server.conf`.

Логи управляются `RUST_LOG` (`info` по умолчанию). Для отладки протокола:
`RUST_LOG=debug`.

## Локальный e2e

Тестовые конфиги в `test/` рассчитаны на loopback `127.0.0.2:4433`, поэтому
root не нужен. На Linux адрес `127.0.0.2` работает как обычный loopback.

```bash
# 1. upstream, который будем проксировать
python3 -m http.server 8080 --bind 127.0.0.1

# 2. сервер
RUST_LOG=debug ./target/release/lifeless serve -c test/server.conf

# 3. клиент
RUST_LOG=debug ./target/release/lifeless connect -c test/client.conf

# 4. проверка именно через туннель
curl -v --noproxy '' --socks5-hostname 127.0.0.1:1080 http://127.0.0.1:8080/
./target/release/lifeless status
```

Ожидаемо: HTTP 200 и JSON со счётчиками/каналами.

**Важно:** `e2e.sh` теперь использует `--noproxy ''` и действительно идёт через
SOCKS5. Не путайте с `--noproxy '*'`: звёздочка полностью отключает прокси и
даёт ложный успех. Кроме того, `e2e.sh` делает `pkill -f "lifeless ..."` и
перезаписывает `server.log`/`client.log` — не запускайте его вслепую на машине,
где уже что-то работает.

## Архитектура

### Карта файлов

| Файл | Роль |
|---|---|
| `src/main.rs` | CLI (`clap`), выбор подкоманды, логирование, `serve`/`connect`/`check`/`revoke`/`status`, загрузка профилей |
| `src/config.rs` | формат профиля `lifeless://v2?...`, base64url, `server.conf`, реестр `NodeDb` (не используется), константы режимов |
| `src/crypto.rs` | `Master` (32-байтовый секрет + salt + epoch), BLAKE3-вывод ключей, `Cipher` на XChaCha20-Poly1305 |
| `src/obfs.rs` | запись/чтение TLS-подобных и бинарных записей, сборка/разбор ClientHello, вывод направленных ключей |
| `src/transport.rs` | TCP, рукопожатие клиента, кадры, `Channel`, пул каналов, выбор узла, maintenance |
| `src/protocol.rs` | кадрирование приложения `[cmd][u16 BE len][payload]`, команды, кодирование адреса |
| `src/server.rs` | accept-loop, рукопожатие, мультиплексор на канал, `Tunnel` к upstream, `LimitRegistry` (общие лимиты клиента) |
| `src/client.rs` | SOCKS5-сервер, `Dispatcher` (tid → локальный поток), локальный HTTP API, kill-switch |
| `src/quic.rs` | QUIC-транспорт: сертификат/пиннинг, challenge-response, stream на SOCKS-запрос, QUIC DATAGRAM UDP-релей, BBR, PQ-гибрид |
| `src/udp.rs` | UDP-датаграммы: заголовок, SOCKS5 UDP ASSOCIATE, SSRF/port policy, `UdpConfig` |
| `src/fallback.rs` | Reality-like fallback: cover-прокси, SNI allowlist, SSRF, лимиты, TLS alert |
| `src/gen.rs` | генерация всех файлов конфигурации за один запуск |
| `src/util.rs` | RNG, шейпер скорости + `ShaperPair` для общих лимитов, парсинг скорости, хелперы |

### Путь данных

1. Клиент читает профиль (`client.conf` — base64url, либо открытая строка
   `lifeless://v2?...`, либо файл).
2. Из `auth` (hex клиентского ключа) выводится `client_auth_key`:
   `BLAKE3-keyed(client_key, "lifeless/v2/auth")`.
3. TCP-соединение. В режиме `@tls` клиент отправляет ClientHello с настоящим
   случайным `random` (статичного пина там больше нет); сервер проверяет
   структуру и при ошибке отвечает malformed-записью. В `@binary` ClientHello
   нет. Реальная аутентификация — на шаге 5.
4. Обмен `CG` (client generation: флаг resume, seq, X25519 pub, при multi-auth
   ещё 8-байтовый `key_id`) и `SG` (server generation: флаг `2`, pub,
   16-байтовый `sid`). Общий секрет X25519 вместе с публичными ключами сторон,
   `sid` и `auth_key` превращается в ключи направлений (`session_dirs` →
   `obfs::dir_keys`).
5. Взаимное подтверждение ключей: обе стороны отправляют AEAD-кадр `CMD_AUTH`
   с `AUTH_CONFIRM`. Несовпадение `auth` ловится здесь, до открытия потоков.
   Сервер перебирает все `auth:` из `server.conf`; клиент без `key_id`
   (старый формат) попадает на первый ключ.
6. Поверх записей идёт AEAD (`XChaCha20-Poly1305`): nonce = 4-байтовый префикс
   направления + 8-байтовый seq, AAD = seq. Внутри — кадры протокола.
7. Клиент принимает SOCKS5 CONNECT, открывает `tid`, привязывает его к одному
   каналу и отправляет `CMD_CONNECT` (tid + адрес в SOCKS-формате), ждёт
   `CMD_OK`, затем гоняет `CMD_DATA` только по этому каналу. `FLAG_FIN`
   закрывает направление, `CMD_CLOSE` удаляет поток. При смерти канала его
   потоки получают ошибку, а не «переезжают» на другой канал.
8. `Pool` держит несколько TCP-каналов, выбирает наименее загруженный для новых
   потоков, раз в 500 мс делает maintenance: пинги, переподключение с
   экспоненциальным backoff (2/4/8/16/30 с + джиттер), масштабирование по
   `rtt`/сумме `sent+recv`; шейперы `upmbps`/`downmbps` применяются на клиенте
   и на каждом серверном туннеле.

### QUIC-режим

Если в профиле `transport=quic`, TCP-мультиплексор не используется вообще:

1. Клиент поднимает QUIC-соединение (`quinn` + `rustls`), предлагает ALPN
   `h3` + `lifeless/2` (сервер выбирает `h3`, если клиент его умеет; старые
   профили идут по legacy) и проверяет сертификат сервера по BLAKE3-отпечатку
   `certfp` из профиля. SNI по умолчанию не отправляется: для IP клиент
   использует IP как ServerName, а явный `sni` в профиле включает SNI.
2. На каждый SOCKS5-запрос открывается отдельный двунаправленный QUIC-stream.
3. В stream: `HELLO`, случайный challenge от сервера, ответ
   `BLAKE3-keyed(auth_key, challenge)` (сервер проверяет его по всем `auth:`),
   затем `OP_CONNECT` + адрес.
4. Сервер отвечает `STATUS_OK`/`STATUS_ERR` и копирует TCP-байты в upstream.
5. Потери и переупорядочивание в одном stream не блокируют остальные;
   flow control и congestion control (BBR) делает QUIC.
6. `OP_PING` используется командой `check` для проверки сертификата и ключа
   без открытия upstream-соединения.

UDP-релей (`src/udp.rs`, только QUIC):

1. Клиент принимает SOCKS5 `UDP ASSOCIATE` (CMD=3) **до** `should_tunnel`,
   биндит `127.0.0.1:0`, отдаёт `BND.ADDR/BND.PORT`.
2. На control stream после `HELLO`/challenge/tag: `OP_UDP_ASSOCIATE` +
   `assoc_id u32 BE` + flags + idle_hint; сервер отвечает
   `STATUS_OK + assoc_id + max_payload`.
3. Данные — QUIC DATAGRAM
   `[ver=1][flags][assoc_id u32 BE][seq u32 BE][atyp/addr/port][payload]`.
   Сервер держит IPv4+IPv6 UDP-сокеты на ассоциацию, target-таблицу,
   SSRF/port policy; ответы идут тем же путём.
4. Control stream: `OP_UDP_KEEPALIVE`, `OP_UDP_CLOSE`; EOF закрывает
   ассоциацию. TTL 60 с, до 64 target'ов, до 256 ассоциаций на соединение.

### Проводной формат (кратко)

- Кадр приложения: `[u8 cmd][u16 BE len][payload]`; `len` ≤ 65000.
- `CMD_DATA` payload: `tid(8 LE) + flags(1) + pad(1) + data + random pad`;
  `FRAME_HDR = 10`.
- Команды: `0x01 CONNECT`, `0x02 DATA`, `0x03 CLOSE`, `0x04 OK`, `0x05 ERR`,
  `0x11 PING`, `0x12 PONG`, `0x13 SID`, `0x8a STATS` (часть не используется).
- Адрес в CONNECT: `atyp(1) + addr + port(2 BE)`; `atyp` 1/3/4 — IPv4/домен/IPv6.
- Запись обфускации: 5-байтовый заголовок; TLS-режим — `0x17 0x03 0x03 len`,
  binary — 3 случайных байта + `len`. Payload режется на куски 1..0x4000 в TLS
  и 1..1360 в binary.
- QUIC-stream (после TLS): `HELLO(1)`, `challenge(32)`, `tag(32)`,
  `op(1)`; для `OP_CONNECT` — `addr_len(u16 BE) + addr`, затем сырые байты.
- QUIC DATAGRAM UDP: `ver(1) + flags(1) + assoc_id(u32 BE) + seq(u32 BE) +
  addr + payload`; SOCKS5 UDP header — `RSV(2) + FRAG(1) + addr + payload`.

## Конфигурация

### `server.conf`

```text
listen: 0.0.0.0:443
quic: 0.0.0.0:24443
obfs: @tls:sni=443,www.microsoft.com
auth: main,<64 hex: client key>
upmbps: 100
downmbps: 200
udp: on
# udp_allow_private: on   # только для локальных тестов
fallback: www.microsoft.com:443
fallback_sni: www.microsoft.com
fallback_allow: www.microsoft.com
blacklist: example.com,*.example.org
san: example.com
```

- `listen` — можно несколько строк; парсится как `SocketAddr`.
- `quic` — необязательный UDP-адрес. Если задан, `serve` поднимает QUIC и
  ищет `quic-cert.pem`/`quic-key.pem` рядом с `server.conf`.
- `udp` — включает UDP-релей поверх QUIC DATAGRAM. По умолчанию `off`;
  `gen --quic` пишет `udp: on`.
- `udp_allow_private` — разрешает private/loopback target'ы. Только для
  тестов; на боевом сервере не включать.
- `fallback` — `host:port` настоящего cover-сайта. Если задан, TCP/TLS
  становится Reality-like: неопознанные TLS-соединения проксируются сюда,
  а своим клиентам нужны MAC в ClientHello и early-tag в CG.
- `fallback_sni` / `fallback_allow` — ожидаемый SNI и allowlist
  (`*.example.com` поддерживается). Пустой allowlist берёт `fallback_sni`.
- `fallback_follow_sni` — идти на IP из SNI вместо фиксированного target;
  по умолчанию `off` (безопаснее).
- `fallback_max_conns`, `fallback_idle_secs`, `fallback_max_bytes`,
  `fallback_max_secs` — лимиты cover-прокси.
- `reality_skew_secs`, `reality_early_timeout_ms`,
  `reality_ch_timeout_ms` — окно timestamp, ожидание early-tag и первой
  записи ClientHello.
- `obfs` относится только к TCP-fallback: `@tls`, `@binary`, `@gen`;
  фактический SNI в ClientHello всё равно `www.microsoft.com`, `san:`/`sni=`
  на трафик не влияют.
- `auth` — пары `имя,hex`; сервер принимает **все** записи (TCP — по `key_id`
  в CG, QUIC — перебором challenge-response). Клиенты без `key_id` попадают
  на первый ключ. `SIGHUP` перечитывает `auth:` и `blacklist:` без разрыва
  активных каналов; битый конфиг не затирает старые ключи.
- `upmbps`/`downmbps` — **общий лимит на клиента** (по auth key id): все TCP-
  туннели и все QUIC-stream'ы одного ключа делят один шейпер. Ноль — без
  лимита. Старые клиенты без key id попадают на первый ключ и его лимит.
  Профиль клиента включает такой же общий шейпер, если CLI-флаги не заданы.
- `max_tunnels` — общий лимит одновременных TCP-туннелей/QUIC-stream'ов на
  клиента (сейчас 512, задаётся в коде); UDP-ассоциации в него не входят.
- `blacklist` — домены/шаблоны (`*.example.com`) и IP; проверяется в TCP
  (`Tunnel::start`) и QUIC (`OP_CONNECT`) до соединения с upstream.
  `rewrite`/`direct`/`socks5` по-прежнему не реализованы.
- `san` парсится в `TLS_SAN`, но не используется.

### Профиль клиента

```text
lifeless://v2?v=2&tag=node&addr=203.0.113.10:443&obfs=%40tls%3Asni%3D443%2Cwww.microsoft.com&auth=<hex>&upmbps=0&downmbps=0&mode=1
```

QUIC-профиль добавляет:

```text
&transport=quic&certfp=<64 hex: BLAKE3 сертификата сервера>
```

- `client.conf` — base64url от одной или нескольких таких строк, разделённых
  символом `U+0822`. Декодер также принимает открытую строку.
- `auth` — это `client_key` из мастер-файла, а не мастер-секрет.
- `transport` по умолчанию `tcp`; `quic` включает отдельный stream на запрос
  и UDP-релей (если на сервере `udp: on`).
- `certfp` обязателен для `quic`; несовпадение отпечатка рвёт TLS-сессию.
  Посчитать/обновить отпечаток после замены сертификата:
  `lifeless certfp --cert quic-cert.pem --update client.conf` (обновляет все
  профили в файле).
- `sni` (необязательно) — SNI для QUIC. Если не задан, используется IP сервера
  и SNI в ClientHello не отправляется; явный `sni` полезен с настоящим
  сертификатом/доменом. Для IP-профилей `gen` поле не пишет.
- `upmbps`/`downmbps` в профиле применяются, если в `connect` не переданы
  CLI-флаги: один общий шейпер на процесс — `Pool` для TCP, `ShaperPair` для
  QUIC; все потоки/stream'ы делят номинал.
- UDP не требует поля в профиле: клиент всегда принимает `UDP ASSOCIATE` в
  QUIC-режиме и получает `STATUS_ERR`, если сервер выключил UDP. В TCP-режиме
  `UDP ASSOCIATE` возвращает SOCKS-ошибку.
- `mode=1` — `NETMODE_BIT`; `mode=2` (`ANY_MODE_BIT`) объявлен, но не используется.

### Файлы `gen`

| Файл | Содержимое | Кому |
|---|---|---|
| `server.conf` | конфиг сервера, включая клиентский ключ | только сервер |
| `server.key` | `server_key` в hex | генерируется, но **не читается** сервером |
| `client.conf` | base64url-профили | клиент |
| `client.master` | `LFLS2<hex>`: 32 секрет + 16 salt + 4 epoch | только владелец |
| `nodes.db` | реестр профилей | генерируется, но **не используется** `connect` |
| `quic-cert.pem` | самоподписанный сертификат QUIC (`--quic`) | сервер; отпечаток — клиенту |
| `quic-key.pem` | приватный ключ QUIC (`--quic`) | только сервер |

Мастер-файл: строка `LFLS2` + hex (`32 + 16 + 4` байта). Права на файлы —
`0600` (так делает `gen`).

`test/client.conf`, `test/client.master`, `test/server.key`, `test/nodes.db` —
**тестовые секреты**. Не переиспользуйте их в реальном развёртывании и не
публикуйте.

## Правила кода

- Rust 2021, 4 пробела, стиль окружающего кода. Конфига `rustfmt` нет —
  не переформатируйте весь проект «на всякий случай».
- Ошибки — `anyhow::Result` + `.context("...")`; пользовательские сообщения
  по-русски, идентификаторы по-английски.
- Логи — `tracing::{debug, info, warn}`; не логируйте ключи, мастер-секреты и
  содержимое трафика.
- Секреты: `Master` уже имеет redacted `Debug` и `zeroize`; сохраняйте это.
  Файлы с секретами — только `0600`.
- Для секретов и эфемерных ключей используйте `getrandom`, а **не**
  `crate::util::rng_*`.
- Сравнение ключей/пиннинга — за константное время (`subtle`), не `==`.
- Сетевой код — async/tokio. Не делайте блокирующих вызовов в async-таске;
  для DNS используйте `spawn_blocking`/`lookup_host`, как в существующем коде.
- Новые зависимости добавляйте только при явной необходимости: крипто-набор
  и так минимальный.
- Тесты — inline `#[cfg(test)] mod tests` рядом с модулем, без внешних
  фикстур, где возможно.
- В проекте ~80 предупреждений (в основном dead_code). Это нормально;
  не удаляйте «неиспользуемые» функции/константы массово — часть из них
  задел на нереализованные функции.

## Как расширять

- **Новая подкоманда:** вариант в `enum Cmd` и ветка в `main()`; при необходимости
  новый модуль и `mod` в `main.rs`.
- **Новая команда протокола:** константа в `protocol.rs`, обработка в
  `server.rs` и `client.rs`, учесть `FrameDecoder` и `MAX_PAYLOAD`. Неизвестные
  команды сейчас молча игнорируются — сохраняйте совместимость.
- **Новое поле конфига:** парсинг в `config.rs`, запись в `gen.rs`, плюс тест.
  `revoke` больше не пересобирает `server.conf` целиком: он меняет только
  `auth:` через `config::replace_auth_key`, поэтому остальные поля сохраняются.
- **Изменение рукопожатия/крипты:** меняйте обе стороны одновременно;
  версии протокола в кадре нет, `PROTO_VERSION` не передаётся. Старые и новые
  клиенты несовместимы без отдельной договорённости.
- **Новый транспорт:** TCP-ветка — `transport.rs`/`server.rs`;
  QUIC-ветка — `quic.rs` + `transport=quic`; `@tls:quic` в obfs всё ещё
  не реализован (это отдельная маскировка, не путать с `transport=quic`).

Инварианты, которые легко сломать:

- `FRAME_HDR` и порядок полей DATA: `tid` little-endian, затем flags, pad.
  Клиент шлёт DATA кусками ≤16 КБ; сервер закрывает канал на большем куске
  (защита очередей от раздувания).
- AEAD seq обязателен в nonce и AAD; перестановка/повтор кадров должны падать.
- `client_auth_key` используется и в конфиге, и в рукопожатии — менять
  деривацию нельзя без миграции.
- `MAGIC`, `VERSION`, разделитель `U+0822` и base64url — формат обмена
  профилями; менять только с поддержкой старого формата.
- TCP-поток (`tid`) привязан к одному каналу на всё время жизни: новые потоки
  выбирают наименее загруженный канал, а DATA существующего идут только туда.
  Серверная таблица туннелей — на канал; глобальной таблицы нет.
- В TCP-режиме `Channel::raw_send` (клиент) и `Channel::send` (сервер) обязаны
  держать лок записи на **весь кадр**: иначе record-куски разных кадров
  перемешиваются и поток ломается.
- `ServerEvent::Data` пишется в upstream последовательно; `tokio::spawn` на
  каждый DATA-кадр ломает порядок байтов.
- В QUIC-режиме каждый SOCKS-запрос — отдельный stream; первый байт всегда
  `HELLO`, иначе сервер не увидит stream (QUIC создаёт stream только с данными).

## Проверка изменений

Минимум перед сдачей:

```bash
cargo test
cargo build --release
```

Затем локальный e2e из раздела выше с `--noproxy ''`. Проверьте:

- HTTP 200 через `--socks5-hostname 127.0.0.1:1080`;
- `lifeless status` отдаёт JSON, канал жив;
- в логах нет паники и `AEAD: пакет не прошёл проверку`;
- для `@binary` e2e тоже проходит (подмените `obfs` в обоих конфигах).

Для QUIC отдельно:

```bash
./target/release/lifeless gen --domain 127.0.0.1 --port 24444 \
  --dir /tmp/quic-conf --quic
./target/release/lifeless serve -c /tmp/quic-conf/server.conf
./target/release/lifeless connect -c /tmp/quic-conf/client.conf \
  --socks 127.0.0.1:1084 --api 127.0.0.1:9995
./target/release/lifeless check -c /tmp/quic-conf/client.conf
curl --noproxy '' --socks5-hostname 127.0.0.1:1084 https://example.com/
```

Проверяйте целостность большим файлом: скачайте 5+ МБ через SOCKS и сравните
`sha256sum` с исходником. Это ловит перестановку кадров и ошибки record-слоя,
которые не видны на маленькой странице.

Для TUN (после `sudo bash deploy/tun/install-root.sh` и `systemctl --user
daemon-reload`):

```bash
systemctl --user start lifeless-vpn.service
# ExecStartPre гаснет Cloudflare WARP, ExecStartPost сам поднимает TUN;
# вручную start нужен только если unit старый/без ExecStartPost:
# sudo -n /usr/local/sbin/lifeless-tun-ctl start
resolvectl query example.com
curl -sS --noproxy '*' https://ifconfig.me; echo          # 5.42.199.236
curl -sS --noproxy '*' -o /dev/null -w '%{http_code}\n' https://example.com
ip route get 5.42.199.236                                  # физический интерфейс
ip route get 1.1.1.1                                       # lifeless0
# 10 МБ через TUN и через SOCKS5 должны дать одинаковый sha256
sudo -n /usr/local/sbin/lifeless-tun-ctl stop              # снимает TUN и возвращает WARP
```

**Cloudflare WARP конфликтует с Lifeless TUN** (два TUN-клиента ломают друг
другу маршруты/DNS — «подключился, и интернет пропал»). Helper сам временно
отключает WARP (`warp-cli --accept-tos disconnect`) в `prestart`/`start` и
возвращает (`connect`) в `stop`; маркер — `/run/lifeless-tun.warp-paused`.
Нужен переустановленный root-helper: старый `/usr/local/sbin/lifeless-tun-ctl`
умеет только `start|stop|status`, из-за чего `prestart` в юните молча
игнорируется (префикс `-`), а авто-пауза WARP не работает. Другие
VPN/TUN (WireGuard/Tailscale/OpenVPN и т.п.) helper не отключает —
ошибка со списком интерфейсов.

Если в `/run/lifeless-tun.log` есть `loopback connection to TUN range`,
значит в `route.rules` нет `{"action":"sniff"}` перед
`{"protocol":"dns","action":"hijack-dns"}`, либо `/etc/lifeless-tun.json`
не переустановлен после правки `deploy/tun/sing-box.json`.

UDP-релей (QUIC, `udp: on` на сервере):

```bash
# SOCKS5 UDP ASSOCIATE на 127.0.0.1:1080, затем:
#   DNS-запрос к 1.1.1.1:53
#   STUN binding к stun.l.google.com:19302
#   echo на 127.0.0.1:19090 (сервер: udp_allow_private: on)
curl -s http://127.0.0.1:9999/    # udp_datagrams/udp_assoc растут
```

Проверьте, что IPv4, IPv6, domain targets и несколько target'ов в одной
ассоциации работают, oversize (> ~1385) дропается, а TCP/stream не ломается.
Для локального сервера добавьте `udp_allow_private: on`; на боевом — не надо.

Reality-like fallback (TCP с `fallback:` в `server.conf`):

```bash
# зонд с правильным SNI должен увидеть настоящий сертификат cover-сайта
openssl s_client -connect 5.42.199.236:24443 -servername www.microsoft.com -brief </dev/null
# чужой SNI — TLS alert 112 (unrecognized_name), без SG/malformed
openssl s_client -connect 5.42.199.236:24443 -servername example.com -brief </dev/null
# свой TCP-клиент:
lifeless check -c client.conf
curl --noproxy '' --socks5-hostname 127.0.0.1:1080 https://example.com/
```

Полезно проверить негативные сценарии: неверный `auth` должен давать
ненулевой exit code у `check`, недоступный сервер — к отказу SOCKS, а не к
утечке напрямую.

Общий лимит на клиента: два параллельных скачивания по 5 МБ при
`downmbps: 10` должны занять ~8 с суммарно (а не ~4 с каждое). Так же
проверяется клиентский профиль с `downmbps=10` для TCP и QUIC.

Backpressure TCP: скачивание 200 МБ через `curl --limit-rate 20k` и загрузка
200 МБ в target, который не читает, не должны раздувать RSS клиента/сервера
(ориентир — единицы/десятки МБ). После kill медленного потребителя обычный
поток должен работать и давать совпадающий sha256.

Hot reload auth/blacklist на запущенном сервере:

```bash
kill -HUP <pid lifeless serve>
# в логе: «конфиг перечитан по SIGHUP: ключей N, blacklist-записей M»
./target/release/lifeless check -c client.conf       # новый ключ проходит
# активные каналы при этом не рвутся; битый server.conf оставляет старые ключи
```

## Что уже исправлено

- **RNG.** `util::BlakeRng` теперь сеется из `getrandom`; эфемерные
  X25519-ключи, ClientHello и паддинг больше не детерминированы.
- **Key confirmation.** После X25519 обе стороны отправляют AEAD-кадр
  `CMD_AUTH` с `AUTH_CONFIRM`. `check` проверяет подтверждение и возвращает
  ненулевой код при неверном ключе.
- **Честный `check`.** Ошибка хотя бы одного профиля — ошибка команды.
- **TCP-порядок.** `Channel::raw_send` и серверный `Channel::send` держат лок
  записи на весь кадр; сервер пишет `ServerEvent::Data` в upstream
  последовательно. Это убирает порчу байтов при больших потоках.
- **TCP-мультиплексор и привязка потоков.** `Pool` хранит `tid → канал`:
  `CMD_CONNECT` и все последующие DATA/FIN/CLOSE идут в один канал. Новые
  потоки распределяются по наименее загруженному, а при смерти канала его
  потоки закрываются с `CMD_ERR` (без «переезда» DATA в чужой канал).
  Масштабирование учитывает и `sent`, и `recv`; проверено 4 параллельными
  загрузками: 2–3 канала, sha256 всех файлов совпал.
- **`revoke` действительно отзывает.** `Master::rotate` меняет secret/salt/epoch,
  `revoke` переписывает `auth:` в `server.conf`, `client.master` и
  `client.conf` (остальные поля и комментарии сохраняются). После перезапуска
  `serve` старый профиль не проходит `check`, новый проходит.
- **Multi-auth (TCP и QUIC).** Сервер принимает все `auth:` из `server.conf`:
  TCP-клиент шлёт 8-байтовый `key_id` в CG, QUIC — перебор challenge-response.
  Старые клиенты без `key_id` работают по первому ключу. Проверено двумя
  ключами (`main`, `phone`) на TCP и QUIC.
- **Hot reload auth/blacklist.** `SIGHUP` перечитывает `auth:` и `blacklist:`
  из `server.conf` и подменяет их атомарно: активные каналы не рвутся, новые
  рукопожатия видят новый набор. Битый конфиг логируется и не затирает старые
  ключи. Проверено на TCP и QUIC: добавление и удаление ключа, живой
  blacklist, отказ от невалидного конфига.
- **Лимиты скорости — общие на клиента.** Сервер держит `LimitRegistry` по
  auth key id: TCP-туннели и QUIC-stream'ы одного ключа делят пару шейперов
  up/down. Клиентский профиль включает такой же общий шейпер (`Pool` для TCP,
  `ShaperPair` для QUIC), если CLI-флаги не заданы. Шейпер компенсирует
  дребезг таймера по дедлайну. Проверено: два параллельных потока по 5 МБ при
  10 Мбит/с на клиента — ~8.0 с суммарно, sha256 обоих совпал (TCP и QUIC,
  серверный и клиентский лимит).
- **Blacklist.** Домены, `*.example.com` и IP проверяются до upstream в TCP и
  QUIC; заблокированный target даёт SOCKS5 error 5. Проверено на обоих
  транспортах.
- **Reconnect backoff.** Неудачные `open_channel` не крутятся каждые 500 мс:
  задержка 2/4/8/16/30 с + джиттер, успех сбрасывает счётчик. Проверено:
  клиент поднялся сам через несколько секунд после старта сервера.
- **`max_tunnels` — общий на клиента.** `LimitRegistry` считает туннели по
  auth key id через RAII-guard (уменьшается при закрытии/ошибке), поэтому
  лимит 512 действует на все TCP-каналы и QUIC-stream'ы клиента, а не на
  каждый канал отдельно. Лимит TCP-соединений на listener — `max_tunnels * 4`.
- **Bounded backpressure для TCP.** Очереди `ServerEvent`/`TunnelEvent` и
  клиентского sink ограничены (64/64/256 кадров), DATA от клиента > 16 КБ
  считается нарушением и закрывает канал. Запись в локальный сокет и upstream
  ограничена таймаутом; при закрытии туннеля abort'ится задача чтения
  upstream, чтобы не лить orphan-DATA. Проверено: медленный получатель и
  медленный target держат RSS клиента/сервера в пределах ~13 МБ вместо роста
  на сотни МБ; после снятия «тормоза» обычный поток работает и sha совпадает.
- **Метрики.** `Pool::maintenance` больше не обнуляет `sent`; счётчики `up`/
  `down` в HTTP API растут и не сбрасываются каждые 500 мс.
- **Статичный пин убран.** ClientHello использует настоящий случайный
  `random`; аутентификация — key confirmation (TCP) или challenge-response
  (QUIC), а не константа в random.
- **QUIC-режим.** Отдельный stream на SOCKS-запрос, TLS 1.3, пиннинг
  сертификата по `certfp`, BBR congestion control, flow control силами QUIC.
- **PQ-гибрид в QUIC.** `rustls` собран с `prefer-post-quantum` + `aws_lc_rs`;
  в TLS 1.3 доступен `X25519MLKEM768`, это проверяет unit-тест
  `post_quantum_hybrid_enabled`.
- **QUIC: меньше явных маркеров.** ALPN теперь `h3` с fallback на старый
  `lifeless/2` (совместимость в обе стороны), SNI по умолчанию не
  отправляется, а профиль может задать `sni` явно. `gen` больше не пишет
  `lifeless.local` в сертификат: CN случайный, клиент всё равно пиннит по
  `certfp`; `lifeless certfp --update client.conf` пересчитывает пин после
  замены сертификата. Проверено: QUIC с IP-профилем (без SNI) и с
  `sni=cdn.example.net` проходит `check` и скачивание. Активное зондирование
  всё ещё видит self-signed сертификат — это не полноценный QUIC-Reality.
- **DNS.** И TCP-, и QUIC-сервер используют асинхронный
  `tokio::net::lookup_host` с таймаутом, без ручного `spawn_blocking`.
- **e2e-команда.** В `AGENTS.md` и `e2e.sh` используется `--noproxy ''`;
  `--noproxy '*'` полностью отключал прокси и давал ложный успех.
- **TUN-режим (весь IPv4 TCP и UDP).** `deploy/tun/` поднимает sing-box TUN
  `lifeless0`, policy routing 9000–9010 и заворачивает трафик системы в
  SOCKS5 `127.0.0.1:1080`. DNS перехватывается (`sniff` + `hijack-dns`) и
  резолвится через DoH внутри туннеля; IP сервера исключён из TUN
  (`route_exclude_address`); не-DNS UDP идёт в UDP-релей, IPv6 отклоняется.
  Проверено: `ifconfig.me` → `5.42.199.236`, 10 МБ через TUN и через SOCKS5
  дают одинаковый `sha256`, UDP STUN и HTTP/3 (QUIC, UDP 443) через TUN
  работают, echo/DNS через SOCKS5 работают, после `stop` сеть
  восстанавливается. Управление — `SYSTEM TUN` в поповере через scoped
  helper; при остановке VPN TUN снимается автоматически.
- **WARP-конфликт и петля TUN (2026-12-27).** Причина «подключаюсь — всё
  перестаёт грузить»: Cloudflare WARP (`CloudflareWARP`, Always On, MASQUE)
  и sing-box TUN одновременно ломают маршруты/DNS (на Linux WARP падал с
  `InternalTunnelError` / `idle timeout expired`). Исправление: в
  `deploy/tun/lifeless-tun-ctl.sh` добавлены `prestart`, авто-пауза/возврат
  WARP (`warp-cli --accept-tos disconnect|connect`, маркер
  `/run/lifeless-tun.warp-paused`), проверка чужих TUN/WireGuard; sudoers
  `install-root.sh` разрешает `prestart`; user-юниты получили
  `ExecStartPre=-... prestart`. В оба `sing-box.json` добавлено
  `ip_cidr 172.19.0.0/30 → reject/drop` (защита от петли к адресу TUN,
  SagerNet/sing-box#4455). На Windows то же самое сделано в
  `VpnController.cs`. На Linux helper на машине ещё не переустановлен
  (`sudo bash deploy/tun/install-root.sh`), поэтому авто-пауза WARP там пока
  не активна.
- **UDP-релей в QUIC.** SOCKS5 `UDP ASSOCIATE` + QUIC DATAGRAM
  (`src/udp.rs`, `src/quic.rs`): IPv4/IPv6/domain targets, несколько target'ов
  в одной ассоциации, keepalive/TTL, лимит 64 target'а и 256 ассоциаций на
  соединение, SSRF-блокировка private/loopback/CGNAT/multicast, порты
  53/123/443/>=1024. Проверено: echo IPv4/IPv6/domain, 10 пакетов, DNS к
  `1.1.1.1:53`, STUN к `stun.l.google.com:19302`, oversize drop. UDP только
  через QUIC; TCP-fallback его не умеет.
- **Reality-like fallback для TCP.** Клиент кладёт `ts/nonce/mac` в
  `session_id` ClientHello и `early_tag` в конец `CG`; сервер проверяет MAC,
  replay-кэш и early-tag до `SG`. Неопознанный TLS уходит на cover-сайт
  (`fallback:`), а не получает `malformed`/`SG`. Проверено на боевом
  `5.42.199.236:24443`: `openssl s_client -servername www.microsoft.com`
  видит валидный TLS 1.3-сертификат Microsoft; чужой SNI получает
  `unrecognized_name` (alert 112); свой TCP-клиент проходит `check` и HTTP
  200. Ограничения: cover на другом IP, это не Xray Reality; replay/украденный
  ключ всё ещё возможны.

## UI / Serpantinum

- `ui/lifeless/` — самостоятельный Quickshell-прототип (Obsidian-стиль,
  реальные systemd-сервисы и API, запуск `quickshell -c lifeless`).
- `ui/serpantinum/` — интеграция в установленный Serpantinum:
  `VpnFace.qml` (pill в баре), `VpnPopup.qml` (поповер), `Theme.qml`
  (адаптер к `ThemeBackend`), `install.sh` с бэкапами.
- `VpnState.qml` в интеграции — singleton, общий для bar pill и popup;
  управляет systemd user units `lifeless-vpn.service` (QUIC) и
  `lifeless-vpn-tcp.service` (TCP), статус/ping/байты читает из
  `http://127.0.0.1:9999/`.
- `install.sh` патчит `BarModuleRegistry.qml`, `WindowRegistry.js`,
  `bar/BarModule.qml`, `bar/TopBar.qml`, корневой `qmldir` и
  `~/.config/serpantinum/settings.json`. Все изменённые файлы получают
  бэкап `*.bak.lifeless.<timestamp>`.
- Serpantinum — AGPL-3.0; изменения локальные, не коммить их в наш репозиторий
  как часть протокола.
- Реальный клиент запускается как systemd user units:
  `deploy/systemd/lifeless-vpn.service` (QUIC) и
  `deploy/systemd/lifeless-vpn-tcp.service` (TCP). Бинарник —
  `~/.local/bin/lifeless`, конфиги — `~/.config/lifeless-proto/`.
- `VpnState` опрашивает `127.0.0.1:9999`, показывает реальные ping/bytes,
  а `autoConnect` делает `systemctl --user enable/disable`.
- `SYSTEM TUN` в поповере управляет `deploy/tun/lifeless-tun-ctl` через
  `sudo -n` (NOPASSWD только на `start|stop|status`); статус читается без
  sudo из `/run/lifeless-tun.pid` и `/proc/<pid>/comm`. При остановке VPN
  TUN снимается автоматически, иначе система останется без сети.
- VPN-виджет имеет 6 bar-стилей (`ui/serpantinum/bar/faces/vpn/`:
  Pill/Dot/Status/Traffic/Signal/Badge) и 4 desktop-виджета
  (`ui/serpantinum/widgets/faces/vpn/`: Card/Compact/Orb/Traffic).
  `VpnFace.qml` — диспетчер bar-варианта; `guide/bar/modules/BarVpnCard.qml`
  добавляет карточку в редактор панели. `patch_widgets.py` идемпотентно
  патчит `BarModuleRegistry`, `WidgetRegistry`, `BarModulesSettings`,
  `BarModulesTab` и `qmldir`; `install.sh` вызывает его после копирования
  файлов и восстанавливает интеграцию после обновления Serpantinum.
- VPN-ветка в штатном **Network Settings**: `ui/serpantinum/patch_network.py`.
  Вкладка VPN стоит рядом с Ethernet/Wi-Fi/Bluetooth и использует тот же
  `VpnState`. VPN добавлен как pseudo-device/info-nodes в штатные
  `NetworkCoreLayer`/`NetworkCardLayer`, поэтому наследует их анимации:
  орбиту карточек, волнистые лучи, пульсацию, morph power-кнопки. Карточки:
  QUIC/TCP, IP, PING, TUN, ↓/↑; TUN и транспорт переключаются кликом,
  удержание на щите отключает VPN. `patch_network.py` идемпотентно патчит
  `NetworkPopup.qml`, `NetworkControls.qml`, `NetworkCoreLayer.qml`,
  `NetworkCardLayer.qml`; `install.sh` делает бэкапы и вызывает его.
  Превью — `ui/serpantinum/preview-network-vpn.png`.
- **Уведомления о завершении задач OpenCode.** `ui/opencode-notify/`:
  серверный плагин слушает `experimental.idle` любого верхнеуровневого
  session, GUI-плагин разбирает `opencode://` deep link и открывает чат через
  `ctx.tabs.open`, а `OpenCodeNotify.qml` рисует отдельный `PanelWindow` в
  Serpantinum. Попап не использует `NotificationManager`, поэтому виден при
  `notifications.dnd=true`; тема — `ThemeBackend`, звук — `Progress.wav`,
  клик фокусирует окно `ai.opencode.desktop` и открывает сессию. Тост
  занимает место карточки OpenCode (1660,136,240×182) и повторяет её сетку,
  поэтому не перекрывает шапку; при перемещении карточки обновите
  `cardX/Y/W/H` в `OpenCodeNotify.qml`. Установка:
  `bash ui/opencode-notify/install.sh`; после установки один раз перезапустить
  OpenCode Desktop. Суб-агенты по умолчанию не уведомляют
  (`notifySubagents: true` включает).
- **Виджет OpenCode.** `ui/opencode-widget/`: desktop-виджет Serpantinum со
  статусом локального сервера, активной сессией, проектом, агентом/моделью,
  числом чатов/агентов и выходными токенами. Варианты: **Карточка**, **Компакт**,
  **Орб**, **Консоль** (`OpenCodeFace*.qml`), общая логика — в
  `OpenCodeWidgetBase.qml`. `install.sh` копирует фейсы, `qmldir`, иконку и
  `opencode-widget-state.py`, добавляет тип `opencode` с четырьмя вариантами
  в `WidgetRegistry.qml` и один экземпляр в `layout.json` справа. Helper раз
  в 2 с читает `~/.local/state/opencode/service.json`, ходит с Basic auth в
  `/api/info` и `/api/session`, пароль не печатает; клик фокусирует OpenCode
  и открывает активный чат через `opencode://server/sidecar/session/<id>`.
  Там же мини-модуль бара `opencode` (`bar/faces/opencode/`): стили
  **Пилюля** и **Статус**, карточка в редакторе бара, `bar.opencodeStyle`;
  ставится в `bar.modules.left` после `vpn`. Превью —
  `ui/opencode-widget/preview.png`, `preview-variants.png`,
  `preview-bar.png`, `preview-bar-pill.png`.
- **Мини-игра в баре.** `ui/minigame-widget/`: bar-модуль `minigame`
  (`bar/faces/minigame/StackFace.qml`) открывает `PopupWindow` под иконкой.
  Сначала экран выбора: **«Змейка»** (первая, приоритетная) и **«Башня»**.
  Змейка — сетка 16×16, стрелки/WASD/свайп/D-pad; башня — блок ходит,
  клик/кнопка ставит, точное попадание даёт бонус и **ИДЕАЛЬНО**, промах —
  **ПРОМАХ**. В шапке игры **‹** возвращает к выбору. Рекорды:
  `~/.local/state/serpantinum/minigame/snake.json` и `state.json`.
  `install.sh` удаляет старый `rattle`, добавляет `minigame` в
  `BarModuleRegistry.qml` и `bar.modules.right` после `opencode`.
  IPC: `minigame open|snake|tower|back|close|toggle|drop|reset`.
  Превью — `ui/minigame-widget/preview.png`.
- **Цвет desktop-виджетов.** `ui/serpantinum/patch_widget_colors.py`
  добавляет во все типы настройку `Color`: `WidgetColorPicker.qml` с
  круглым HSV-выбором, ползунком яркости, hex-полем и палитрой в
  поповере редактора. Цвет хранится в `widgetColor`; visualizer
  перекрашивает бары/волну, часы — цифры/стрелки, weather/VPN — accent;
  у остальных цвет применяется через `accentColor`, если он есть, иначе
  только сохраняется.
  Там же патчится
  `MusicFaceRound.qml`: винил крутится, пока трек загружен, даже на паузе.
  `install.sh` копирует picker и делает бэкапы `WidgetRegistry.qml`,
  `Widget.qml`, `WidgetProxy.qml`, обоих visualizer-face, всех clock-face и
  `MusicFaceRound.qml`.
- **Мини-эквалайзер в баре.** `ui/serpantinum/patch_vis_equalizer.py`
  правит `bar/faces/vis/VisFace.qml`: бары шире и плотнее (зазор 2 px),
  визуализатор занимает почти всю высоту бара, спектр интерполируется,
  gamma < 1 поднимает тихие полосы, подъём быстрый, спад плавный,
  пики подсвечиваются. `install.sh` делает бэкап `VisFace.qml` и вызывает
  патч; скрипт идемпотентен и не трогает чужие версии файла.
- `install.sh` не дублирует `vpn` в `bar.modules`: если модуль уже есть
  слева/в центре, запись в `right` удаляется.
- **Не трогать `lifeless games`** (`/home/lifeless`, `lifeless.service`,
  `lifeless-support.service`) — это отдельный проект.

## Windows-приложение

Подробный handoff для агента, который продолжает работу на Windows:
`deploy/windows/AGENTS.md` (статус, проверки, план, ограничения).

`deploy/windows/` — отдельная оболочка под Windows 10/11 x64: трей + тёмная
панель-виджет (WPF, self-contained .NET 10) поверх того же `lifeless.exe`
(SOCKS5 `127.0.0.1:1080`, API `127.0.0.1:9999`) и `sing-box.exe` 1.14.11
(TUN/Wintun на весь компьютер). Сервер, протокол и Linux-клиент не меняются.

- Исходники оболочки: `deploy/windows/app/LifelessTray/` (`MainWindow.xaml`
  — панель, `VpnController.cs` — запуск/остановка `lifeless.exe` и
  `sing-box.exe`, опрос API, `check`, задача автозапуска `schtasks`,
  `AppSettings.cs`, `AppLog.cs`, `ProfileInfo.cs`, `app.manifest` с
  `requireAdministrator`).
- Конфиг: `deploy/windows/config/sing-box.json` — TUN `lifeless`,
  `172.19.0.1/30`, `mtu 1400`, `strict_route`, DNS DoH через `lifeless`,
  `172.19.0.0/30 → reject/drop` (петля к TUN), `ip_is_private → direct`,
  `ip_version 6 → reject`, IP сервера `5.42.199.236/32` исключён
  (`route_exclude_address` и правило `ip_cidr`). При смене IP сервера
  править оба места.
- Preflight сети (`VpnController.cs`): до запуска `lifeless.exe` проверяет
  адаптеры и логирует их в `lifeless-tray.log` (`Сеть до запуска TUN`,
  `Сеть после запуска TUN`). Активный Cloudflare WARP временно отключается
  через `warp-cli.exe --accept-tos disconnect` (ищется в
  `Program Files\Cloudflare\Cloudflare WARP`, `Program Files (x86)`, PATH),
  ожидание до 8 с; после остановки/ошибки/выхода — `warp-cli.exe --accept-tos
  connect`. Если WARP не отключается или активен другой VPN/TUN
  (WireGuard/Tailscale/OpenVPN/…) — понятная ошибка, TUN не запускается,
  сеть остаётся рабочей.
- Профили `deploy/windows/config/client-quic.conf` и `client.conf` —
  копии рабочих профилей с этой машины (содержат ключи; не публиковать).
- Установка: `install.ps1` (администратор) копирует всё в
  `%ProgramFiles%\Lifeless`, создаёт ярлык в общем меню «Пуск» и задачу
  планировщика `Lifeless VPN` (ONLOGON, HIGHEST, `--minimized`).
  `uninstall.ps1` удаляет задачу, ярлык и каталог (настройки/журналы —
  только с `-PurgeSettings`). Настройки и журналы —
  `%LOCALAPPDATA%\Lifeless\` (`settings.json`, `logs/*.log`).
- Сборка: `bash deploy/windows/build.sh` — кросс-сборка
  `lifeless.exe` (`x86_64-pc-windows-gnu`, llvm-mingw + nasm),
  `dotnet publish` `Lifeless.exe`, сборка `dist/windows/` и
  `dist/lifeless-windows-x64.zip`. В `src/util.rs` `try_clone_stream`
  закрыт `#[cfg(unix)]`, для non-unix — заглушка `Unsupported`.
- Проверено: `cargo test` (35) и Linux release не сломаны; Windows
  `lifeless.exe` собирается; `sing-box check` для Windows-конфига проходит
  на 1.14.11 (под Wine) и 1.13.21; `Lifeless.exe --minimized` стартует под
  Wine; preflight WARP под Wine ловит `CloudflareWARP[Up]` и корректно
  отказывается поднимать TUN без `warp-cli.exe`. Реальный TUN/Wintun, UAC,
  планировщик, трей, сеть и `warp-cli.exe` на Windows 11 ещё не проверялись
  (Wine: QUIC `OS Error 10045`, TCP-сервер сейчас даёт `early eof` даже с
  Linux). Split tunneling по приложениям отложен.
- Пересборка WPF-оболочки без Rust-тулчейна (.NET SDK 10 ставится в
  `/tmp/opencode/dotnet`): `DOTNET_ROOT=/tmp/opencode/dotnet
  /tmp/opencode/dotnet/dotnet publish deploy/windows/app/LifelessTray/LifelessTray.csproj
  -c Release -r win-x64 --self-contained true -p:PublishSingleFile=true
  -p:IncludeNativeLibrariesForSelfExtract=true -p:EnableCompressionInSingleFile=true
  -o target/winapp-publish`, затем скопировать `Lifeless.exe` в
  `dist/windows/` и перепаковать `dist/lifeless-windows-x64.zip`.

## OpenCode-плагин

`plugins/opencode-lifeless/` — самостоятельный open-source server-плагин
OpenCode для локального клиента Lifeless. Не трогает сервер и протокол,
работает поверх `lifeless`, systemd user units, TUN-helper и
`http://127.0.0.1:9999/`.

- Tools (namespace `lifeless`): `status`, `profiles`, `check`, `doctor`,
  `logs`, `service`, `tun`, `switch`.
- Команды: `/lifeless` (краткий статус + разбор агентом),
  `/lifeless-doctor` (полная диагностика).
- GUI (OpenCode Desktop): боковая панель «VPN» со статусом и живым графиком
  ↓/↑ за 60 с (отдельный RPC `sample` раз в 300 мс, отрисовка на 60 fps,
  сглаженные кривые и заливка, лог/лин-шкала с пиком за минуту),
  профилями и кнопками QUIC/TCP/TUN/check; пункт в меню
  `+`, команда `/vpn`, `mod+shift+l` и пилюля **VPN** в titlebar. Слева и
  справа от поля ввода, на его высоте — два canvas-эквалайзера cava:
  позиция считается по DOM-геометрии composer'а, поэтому они остаются у
  ввода при ресайзе/боковой панели. Один stereo-процесс, RPC-события
  `spectrum`, 60–120 fps без искусственного лимита 30 fps, левый/правый
  канал; отключается `cava: false`.
  Кнопка **cava ⚙** в верхней строке сессии и `/cava` открывают анимированную
  модалку: левый и правый
  каналы настраиваются отдельно (позиция сбоку/сверху/снизу/сверху и снизу,
  размер авто/190×36/300×150, основной бит
  слева/центр/справа, направление снизу вверх/сверху вниз (верхняя
  позиция всегда сверху вниз), рамка, цвет).
  Размеры адаптируются к колонке чата: при нехватке места метры сжимаются,
  а нижние/боковые, не поместившиеся рядом с composer'ом, переносятся над
  полем ввода; большой/малый — предпочтительные, а не жёсткие. Позиция
  пересчитывается при ресайзе/перетаскивании панелей. Настройки в
  `localStorage` (v2, миграция из v1). Превью —
  `plugins/opencode-lifeless/preview.png`. Собирается `npm run build` в
  `dist/gui-experimental.cjs`; после первого появления GUI-экспорта нужен
  один перезапуск Desktop, дальше пересборка подхватывается окном.
  Проверено на живом VPN: панель открывается из `+ → VPN`, показывает RTT,
  каналы/потоки, ошибки, трафик, график, профили и read-only-кнопки.
- Read-only по умолчанию. `start/stop/restart` юнитов, TUN и переключение
  транспорта требуют `allowControl: true` и проходят через
  `ctx.permission.assert` (action `lifeless.control`).
- `auth`/мастер-ключи не возвращаются; `profiles` показывает только tag,
  addr, transport, SNI, обрезанный `certfp`, лимиты и права файла.
- `doctor` проверяет бинарник, профили, API, порты, DNS, маршрут к серверу,
  egress через SOCKS и HTTP; внешние проверки отключаются `{full:false}`.
- Установка: `bash plugins/opencode-lifeless/install.sh` (копирует в
  `~/.config/opencode/plugins/`, добавляет в `opencode.json` с бэкапом;
  `allowControl: false`). Разработка: `npm test` (13 node-тестов), `npm run
  typecheck`, `npm run build`.
- Плагин уже установлен на этой машине; после правок исходников запускать
  `install.sh` повторно (он идемпотентен).

## Известные проблемы

Это не «TODO на будущее», а реальные ограничения текущего кода. Учитывайте их,
прежде чем обещать функциональность.

### P0 — корректность

Закрыто: привязка TCP-потока к каналу и честный `revoke` реализованы и
проверены, подробности — в «Что уже исправлено». `revoke` применяется через
`SIGHUP` или перезапуск `serve`; серверная таблица туннелей по-прежнему
локальна для канала.

### P1 — функциональность заявлена, но не работает

- **TUN: DNS-утечка, AAAA и логи.** Без `auto_redirect` правило
  `dport 53 lookup main` уводило `dig @1.1.1.1` мимо TUN; DNS продолжал
  отдавать AAAA при запрещённом IPv6; `/run/lifeless-tun.log` был
  `0644` и писал домены на уровне `info`. В `deploy/tun/` уже добавлены
  `auto_redirect`, `dns.strategy=ipv4_only`, `log.level=warn`, `umask 077`
  и проверка SOCKS-порта перед стартом. На машине нужен повторный
  `install-root.sh`; подробности — `docs/TUN-HARDENING.md`.
- **TUN-watchdog живёт только в QML.** Если Quickshell упал, TUN остаётся
  при мёртвом VPN; нужен root-watchdog. `lifeless-vpn.service` сейчас
  `disabled`, автозапуска VPN и TUN после ребута нет.
- **Авто-пауза WARP на Linux требует переустановки helper'а.** На машине
  установлен старый `/usr/local/sbin/lifeless-tun-ctl` (без `prestart` и
  WARP), поэтому конфликт WARP↔TUN на Linux остаётся до
  `sudo bash deploy/tun/install-root.sh`. После установки helper'а цикл
  `start`/`stop` с реальным WARP ещё не проверялся; `warp-cli disconnect`
  вручную тоже не гонялся из осторожности.
- **Resume/миграция — заглушка.** `ResumeInfo` всегда `default`, клиент не
  сохраняет `session`; сервер игнорирует `has_resume` и `resume_tag`;
  `SessionStore` не используется. Счётчики seq передаются, но продолжить
  старую сессию нельзя.
- **Hot reload только для `auth:` и `blacklist:`.** `SIGHUP` не перечитывает
  `listen`/`quic`/`obfs`/`upmbps`/`downmbps`/`udp` и Reality-настройки — для
  них нужен перезапуск. `revoke` сам не шлёт сигнал: это делает оператор.
  Старые ключи не имеют отдельного TTL/окна перекрытия.
- **`routing.rewrite/direct/socks5` не реализованы.** Проверяется только
  `blacklist`; `Routing::headers`, rewrite и direct-маршруты по-прежнему
  игнорируются.
- **Встроенного TUN в `lifeless` нет.** Флаг `--vpn` только разрешает обход
  loopback в SOCKS-режиме; пользователь сам настраивает приложения на SOCKS5.
  Обход всех приложений (IPv4 TCP и UDP) сделан отдельно через `deploy/tun/`
  (sing-box TUN), но встроенного в бинарник TUN по-прежнему нет, а IPv6
  в TUN не покрыт.
- **TCP-fallback: нет per-stream flow control/fairness.** Очереди теперь
  ограничены и backpressure идёт до приложения, но окон на `tid` нет: один
  медленный локальный потребитель или target блокирует свой канал/диспетчер
  (до таймаута 30 с), остальные потоки на этом канале ждут. В QUIC это решает
  QUIC.
- **UDP-релей работает только через QUIC.** SOCKS5 UDP ASSOCIATE + QUIC
  DATAGRAM есть в QUIC-режиме; TCP-fallback UDP не умеет. Нет FEC/повторов
  (доставка негарантированная), нет `udp_accept_any` (ответ должен прийти с
  того же IP:port), нет rate-limit pps/байты и глобального лимита ассоциаций
  между соединениями. Payload > ~1385 байт дропается. Для игр/VoIP этого
  достаточно на нормальной сети, но lossy-каналы и P2P/STUN с другим source
  IP могут не работать.
- **TCP-fallback: нет своего congestion control/pacing.** Он полагается на TCP;
  QUIC-режим использует BBR. На плохих каналах выбирайте `transport=quic`.
- **`rtt_ms` в TCP-режиме** появляется только после первого PING (раз в 10 с);
  остальные счётчики `up`/`down` больше не сбрасываются.
- **Reality-like fallback есть только для TCP, и это не Xray Reality.**
  Неопознанный TLS уходит на cover-сайт; активный зонд видит настоящий
  сертификат `www.microsoft.com`. Но cover стоит на другом IP, а свой клиент
  после аутентификации получает `SG`, а не TLS ServerHello. QUIC-сервер
  по-прежнему с самоподписанным сертификатом (CN случайный, не `lifeless`);
  SNI по умолчанию отсутствует, ALPN маскируется под `h3`, но активное
  зондирование всё ещё видит self-signed сертификат и не-HTTP/3 поведение
  stream'а. Украденный `client.conf` или перехваченный свежий полёт всё ещё
  позволяют отличить сервер. Cover
  `www.microsoft.com` — демонстрационный: для боевого использования нужен
  свой сайт/nginx на этом VPS с валидным сертификатом или домен, которым
  вы владеете; чужие домены — юридический/abuse-риск.
- **TCP-fallback остаётся классическим.** TCP использует X25519; PQ-гибрид
  `X25519MLKEM768` есть только в QUIC/TLS 1.3. Для PQ на TCP нужен отдельный
  ML-KEM в рукопожатии или полный переход на QUIC.
- **`nodes.db` и мультиузловая логика не подключены.** `NodeDb::load_or_create`
  и `merge_export` не вызываются; `connect` берёт первый профиль.
  `gen` создаёт второй профиль `standby` с тем же адресом и без `group`,
  поэтому `siblings()` пуст и переключения узлов нет.
- **`server.key` и мастер-файл не нужны серверу по существу.**
  `serve` требует мастер-файл только из-за `find_master`, а `server_key`
  нигде не читается. Аутентификация идёт по `auth:` из `server.conf`.
- **TCP SNI/`san`/`deobfs_sni` не влияют на трафик.** TCP ClientHello всегда
  использует `www.microsoft.com`; `TLS_SAN` и `deobfs_sni` — мёртвый код.
  В QUIC работает необязательное поле профиля `sni` (см. выше).
- **`@tls:quic` в obfs не реализован.** `Layer` знает только `Tls`/`Binary`,
  а `@gen` попадает в `Tls`. Это не мешает `transport=quic`: QUIC включается
  полем профиля, а не через `obfs`.
- **Границы клиентских лимитов.** Лимиты и `max_tunnels` считаются по auth
  key id, а не по IP/устройству: разные ключи — разные клиенты, а старые
  клиенты без key id делят лимит первого ключа. `max_tunnels` (512) зашит в
  коде и не читается из `server.conf`; UDP-ассоциации в него не входят.
  Клиентский шейпер один на процесс и берёт лимиты из первого профиля.
- **Backoff не имеет потолка по времени и не логируется.** Серия неудач
  доходит до 30 с + джиттер и продолжается бесконечно; отдельной записи о
  каждой неудачной попытке в логе нет.
- **`CMD_SID`, `CMD_STATS`, `CMD_TASKS`, `SecureChannel`, `Frame::encode`,
  `parse_any`, `Profile::encode` и др.** — мёртвый код. Не считайте наличие
  константы доказательством реализации.

## Чего не делать

- Не коммитить реальные `client.master`, `server.key`, `server.conf` и
  `client.conf`; в `test/` лежат только тестовые, но и их не публикуйте.
- Не использовать `util::rng_*` для ключей, nonce, паролей и пиннинга.
- Не заявлять как работающие resume/миграцию, мультиузловой failover,
  IPv6 в TUN, UDP FEC и встроенный TUN — этого нет. Ротация ключей,
  мульти-auth, hot reload auth/blacklist, лимиты и blacklist реализованы и
  проверены; не ломайте их, откатывая привязку `tid` к каналу или возвращая
  `auth.first()`.
- Не запускать `e2e.sh` на общей машине без понимания, что он делает `pkill`.
- Не делать `cargo fix`/`cargo fmt` на весь репозиторий в рамках несвязанной
  задачи: получится шумный дифф. Исправляйте только затронутые участки.
- Не логировать секреты и не возвращать их в HTTP API (`/` отдаёт только
  счётчики, это правильно).
- Не менять `MAGIC`/`VERSION`/`DELIM`/`client_auth_key` без миграции:
  это ломает совместимость профилей и уже выданных конфигов.

## Полезные ориентиры

- `Cargo.toml`: release — LTO, `codegen-units=1`, `panic=abort`,
  `strip=symbols`; dev — `opt-level=1`.
- `cargo test` — 35 unit-тестов (config, crypto, protocol, transport, util, udp, fallback, obfs, quic/PQ/ALPN/SNI, revoke, hot reload, лимиты клиента).
- `cargo check` — около 80 предупреждений, в основном `dead_code`.
- Тестовые порты: TCP-сервер `127.0.0.2:4433`; QUIC-пример `24444/udp`;
  SOCKS `127.0.0.1:1080` (или 1083/1084 при параллельных тестах),
  API `127.0.0.1:9999`, upstream `127.0.0.1:8080`.
- Боевой изолированный деплой: `5.42.199.236:24443` (TCP и UDP), юнит
  `lifeless-proto.service`, каталог `/opt/lifeless-proto`.
- Клиентские артефакты: `deploy/systemd/` (user units), `deploy/tun/`
  (sing-box TUN, root helper, scoped sudoers), `packaging/arch/`
  (AUR PKGBUILD + `.SRCINFO` + примеры), `bench/` (netem/run/collect),
  `docs/` (Reality/UDP планы), `ui/serpantinum/` (bar pill + popup +
  system panel quick action).
- `docs/TOOLING.md` — установленные Rust/VPN/backend-инструменты, LSP
  `rust-analyzer`, `rust-src`, команды `/rust-check`, `/rust-audit`,
  `/vpn-status` и известные ограничения tooling.
- `docs/TUN-HARDENING.md` — найденные баги TUN (DNS-утечка, AAAA, права
  лога, старт без VPN), исправления в `deploy/tun/` и проверка после
  `install-root.sh`.
- `.opencode/skills/rust-vpn-backend/` — skill с рабочим циклом сборки,
  тестов, аудита, профилирования, fuzzing и проверки VPN/TUN.
- `target/`, `server.log`, `client.log` — артефакты; не редактировать и не
  считать источником истины.

P0 закрыт (привязка TCP-потоков к каналу, честный `revoke`), из P1 сделаны
multi-auth, hot reload auth/blacklist, общие на клиента лимиты скорости и
`max_tunnels`, bounded backpressure для TCP, blacklist, reconnect backoff и
метрики. TUN для IPv4 TCP и UDP
работает, UDP-релей проверен на DNS/STUN/echo, Reality-like fallback для TCP
проверен активным зондом.
Следующий приоритет — QUIC-устойчивость к активному зондированию (сейчас
self-signed сертификат и не-HTTP/3 stream; без своего домена нужен
obfs/cover-слой), IPv6 в TUN, UDP-лимиты/FEC, per-stream flow control для
TCP-fallback и полноценный Reality-тикет. Hot reload ограничен
`auth:`/`blacklist:`; остальные поля требуют перезапуска. Глобальный
мультиплексор TCP не нужен, пока `tid` жёстко привязан к каналу; resume и
`nodes.db` по-прежнему заглушки.
