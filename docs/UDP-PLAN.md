# UDP-датаграммы для игр и VoIP: проектный план

Статус: **этапы 0–2 реализованы** в `src/udp.rs` и `src/quic.rs`.
SOCKS5 `UDP ASSOCIATE` + QUIC DATAGRAM работают, сервер включается через
`udp: on` (по умолчанию `off`). Проверено: IPv4/IPv6/domain echo,
несколько target'ов в одной ассоциации, DNS к `1.1.1.1:53`, STUN через
`stun.l.google.com:19302`, HTTP/3 (QUIC, UDP 443) через TUN, oversize drop.
Не реализованы: FEC/dup, `udp_accept_any`, rate-limit pps/байты,
`udp_symmetric`, IPv6 в TUN. TCP-fallback UDP не умеет — это осознанно.

Ниже — исходный план; часть полей (`udp_idle_secs`, `udp_max_pps`,
`udp_fec` и т.п.) пока не вынесена в `server.conf`, используются константы
`UdpConfig` по умолчанию. Затрагиваются `src/quic.rs`, `src/client.rs`,
`src/config.rs`, `src/gen.rs`, `src/udp.rs`; TCP-мультиплексор
(`src/transport.rs`, `src/server.rs`) не меняется.

---

## 1. Коротко

- Сейчас QUIC-режим умеет только `OP_PING` и `OP_CONNECT`
  (`src/quic.rs:30-38`, `227-279`). `OP_CONNECT` открывает **TCP**
  upstream (`connect_upstream`, `src/quic.rs:281-294`) и копирует байты
  через `tokio::io::copy` (`src/quic.rs:296-312`). UDP там нет вообще.
- QUIC-stream — это надёжный упорядоченный поток байт, а не UDP-релей.
  Если положить UDP-датаграммы в stream с длиной, QUIC будет
  **переотправлять** потерянные датаграммы и **блокировать** последующие
  (head-of-line blocking). Для игр/VoIP это худший из возможных режимов.
- В `quinn` 0.11 уже есть QUIC DATAGRAM: `Connection::send_datagram`,
  `read_datagram`, `max_datagram_size`. Это unreliable/unordered
  примитив, который и нужен. Новых зависимостей для базовой версии не
  требуется.
- Архитектура: SOCKS5 `UDP ASSOCIATE` на клиенте → QUIC DATAGRAM с
  заголовком `assoc_id/seq/адрес` → UDP-сокет на сервере → обратно.
  Один общий QUIC-connection, много ассоциаций; TTL, лимиты, SSRF-защита
  и MTU-политика обязательны.
- PQ уже есть в QUIC (`X25519MLKEM768`, тест
  `post_quantum_hybrid_enabled`, `src/quic.rs:559-573`), но **не в TCP**;
  для TCP нужен отдельный ML-KEM в рукопожатии или переход на настоящий
  TLS 1.3. Подробности — в §11.

---

## 2. Почему QUIC-stream — не UDP-релей

| Свойство | QUIC bidi stream | UDP-датаграмма | Что будет, если гнать UDP через stream |
|---|---|---|---|
| Доставка | надёжная, retransmit | негарантированная | потеря пакета вызывает retransmit; для позиции игрока старый пакет уже бесполезен |
| Порядок | строгий | не гарантирован | опоздавший пакет задерживает все следующие (HOL blocking) |
| Границы | поток байт | сообщение | нужен length-prefix; всё равно остаётся надёжным |
| Flow control | окно stream | нет (только буфер datagram) | медленный получатель душит весь stream |
| Размер | любой | должен влезть в один QUIC-пакет (~1.2 КБ) | большие UDP-пакеты нельзя дробить на уровне QUIC |
| Потери | восстанавливаются | теряются | для VoIP/game latency spike; для DNS — лишние задержки |
| Назначение | файлы, HTTP, TCP-подобные потоки | игры, VoIP, STUN, DNS | семантика не совпадает |

Отдельно: «QUIC работает поверх UDP» не значит, что он релеит UDP.
Внутри stream у нас сейчас идут **TCP-байты**; QUIC — просто транспорт
для туннеля. UDP-релей — это новая прикладная функция, а не «включить
UDP в QUIC».

---

## 3. Что даёт quinn 0.11 (факты по текущей версии)

В `Cargo.lock` — `quinn 0.11.12` / `quinn-proto 0.11.19`;
`Cargo.toml:27-28` включает `runtime-tokio`, `rustls-aws-lc-rs`, `log`.
DATAGRAM не является отдельной feature: API доступен всегда.

| API | Смысл |
|---|---|
| `Connection::send_datagram(Bytes)` | отправить unreliable/unordered датаграмму; при полном send-буфере старые датаграммы могут быть выброшены |
| `Connection::send_datagram_wait(Bytes)` | подождать место в буфере (всё равно без гарантии доставки); не использовать в игровом цикле |
| `Connection::read_datagram()` | принять следующую датаграмму; один reader на соединение |
| `Connection::max_datagram_size() -> Option<usize>` | максимум payload для текущего path MTU и лимита peer'а; `None` — peer не поддерживает/выключено |
| `Connection::datagram_send_buffer_space()` | сколько байт можно отправить без выброса старых |
| `TransportConfig::datagram_receive_buffer_size(Option<usize>)` | размер приёмного буфера; `None` выключает приём |
| `TransportConfig::datagram_send_buffer_size(usize)` | размер отправного буфера |

Значения по умолчанию в `quinn-proto`: `datagram_receive_buffer_size:
Some(STREAM_RWND)`, `datagram_send_buffer_size: 1 MiB`. То есть на
текущих `client_config`/`server_config` (`src/quic.rs:95-163`) datagrams
уже разрешены, но мы их не используем. При необходимости буферы
настраиваются в `TransportConfig` рядом с `keep_alive_interval` и
`BbrConfig`.

Важно:

- `max_datagram_size()` зависит от path MTU и может меняться; типичный
  payload — около 1.2 КБ, но не надо hardcode 1500. Проверять перед
  отправкой/кэшировать и обновлять при изменении.
- `send_datagram` не делает retransmit. Это не «UDP с потерями как в
  интернете», это ровно то, что нужно для игр, но приложение должно
  само решать, повторять ли запрос (DNS) или слать более свежий пакет
  (game state).
- Надёжность/порядок при необходимости даёт stream; для UDP-релея он
  не используется.

---

## 4. Архитектура

### 4.1. SOCKS5 UDP ASSOCIATE на клиенте

Сейчас `socks_handshake` (`src/client.rs:219-260`) принимает только
`CMD=1` (CONNECT) и возвращает `(host, port, atyp)`; `handle_socks`
(`src/client.rs:310-380`) после ответа копирует TCP. Для UDP нужно:

1. Принять `CMD=3` (UDP ASSOCIATE). В запросе `DST.ADDR/PORT` — адрес,
   с которого клиент будет присылать UDP (часто `0.0.0.0:0`).
   **Важно:** ветка UDP ASSOCIATE должна стоять в `handle_socks` до
   `should_tunnel`/`direct_pipe`: иначе при `--vpn` адрес `0.0.0.0`
   считается локальным (`is_local`, `src/client.rs:97-105`), и запрос
   уйдёт в `direct_pipe` вместо туннеля.
2. Создать локальный `UdpSocket` (например, `127.0.0.1:0`), получить
   его адрес.
3. Ответить `REP=0`, `BND.ADDR/BND.PORT` = адрес этого UDP-сокета
   (сейчас `socks_reply`, `src/client.rs:262-265`, всегда пишет
   `0.0.0.0:0` — нужен вариант с реальным адресом).
4. Держать TCP control-соединение открытым: пока оно живо, живёт
   ассоциация. Закрытие control → закрыть UDP-сокет и ассоциацию.
5. Читать UDP-датаграммы в формате RFC 1928:
   ```text
   [RSV 2 = 0][FRAG 1][ATYP 1][DST.ADDR][DST.PORT 2][DATA]
   ```
   `FRAG=0` — единственный поддерживаемый; `FRAG!=0` — дропать со
   счётчиком (фрагментация SOCKS почти не используется).
6. Отправлять payload в QUIC DATAGRAM с заголовком (см. §4.2); ответы
   сервера оборачивать обратно в SOCKS UDP header и отправлять на
   source-адрес локального UDP-сокета.

Ограничение: это SOCKS5 UDP, а не TUN. Приложения, которые не умеют
SOCKS5 UDP (многие игры), всё ещё требуют TUN-стека; `--vpn` сейчас
только разрешает loopback, TUN нет (`AGENTS.md`, P1). UDP-релей — первый
шаг для UDP-совместимых приложений (Mumble/TeamSpeak, часть игр,
WebRTC-клиенты с SOCKS UDP, DNS-клиенты).

### 4.2. Протокол поверх QUIC

Один `quinn::Connection` на клиента, внутри — control stream на каждую
ассоциацию и общие QUIC DATAGRAM.

Control stream (надёжный, после существующего `HELLO`/challenge/tag):

```text
op = OP_UDP_ASSOCIATE (0x02)
req:  assoc_id u32 BE | flags u8 | idle_hint_secs u16 BE
resp: STATUS_OK | assoc_id u32 BE | max_payload u16 BE
```

- `assoc_id` — случайный `u32` в пределах соединения (не глобальный);
  при коллизии клиент обязан выбрать другой.
- `flags` — резерв (FEC/dup/symmetric), пока 0.
- `idle_hint_secs` — желаемый TTL; сервер ограничивает своим максимумом.
- `max_payload` — сколько байт payload можно класть в одну датаграмму с
  учётом текущего `max_datagram_size()` и заголовка.
- Дальше control stream используется для keepalive/close:
  `OP_UDP_KEEPALIVE (0x03)`, `OP_UDP_CLOSE (0x04)`; EOF тоже закрывает
  ассоциацию.

Data datagram (unreliable, обе стороны):

```text
[ver u8 = 1][flags u8][assoc_id u32 BE][seq u32 BE]
[atyp u8][addr...][port u16 BE][payload]
```

`OP_DATAGRAM` — это **не** отдельная команда control stream и не
stream-op: QUIC DATAGRAM не имеет op-кода на проводе. Для единообразия
в `src/udp.rs` можно завести константу `OP_DATAGRAM = 0x05` (или
`DATAGRAM_V1`), которая используется в логах, метриках и тестах; версия
на проводе — первый байт заголовка (`ver = 1`). Control stream остаётся
для `OP_UDP_ASSOCIATE/KEEPALIVE/CLOSE`.
- `atyp/addr/port` — для client→server это target, для server→client это
  source (чтобы клиент собрал SOCKS UDP header при нескольких target'ах
  в одной ассоциации). Формат совместим с
  `protocol::encode_addr/decode_addr` (`src/protocol.rs:98-158`), только
  без SOCKS `RSV/FRAG`.
- `seq` — для диагностики потерь и будущего FEC; доставка всё равно
  неупорядоченная, reorder-буфера нет (он добавляет latency).
- Полный заголовок: 10 байт + адресная часть — 7 байт для IPv4,
  19 для IPv6, `1+1+N+2` для домена (`N ≤ 253`).
  `max_payload` из control stream уже учитывает это.
- Неизвестный `assoc_id`, `ver != 1`, неверный адрес — молча дропать,
  инкрементить счётчик. Никаких ответов на мусор.

### 4.3. Mapping 5-tuple, NAT, TTL

**Клиент:**

- Логический 5-tuple: `(proto=UDP, local_udp_src, target_ip, target_port,
  assoc_id)`. `local_udp_src` — адрес, с которого приложение шлёт в
  SOCKS UDP listener; `target_addr` — из SOCKS-заголовка.
- Практический ключ локального потока: `(local_udp_addr, target_addr,
  assoc_id)`; `local_udp_addr` — адрес источника UDP-датаграммы
  приложения.
- Один `UDP ASSOCIATE` = один control stream + один локальный UDP-сокет.
  Один сокет может слать нескольким target'ам; ответы различаются по
  `source` в заголовке.
- Если приложение открывает несколько локальных UDP-сокетов, проще
  сделать несколько ассоциаций (каждая со своим control stream).
- NAT на клиенте: обычно приложение и SOCKS listener на одном хосте
  (loopback), поэтому клиентского NAT в этой схеме нет. Если SOCKS
  слушает не loopback и клиент удалённый, NAT находится на стороне
  клиента и не влияет на серверную таблицу. Для будущего TUN
  понадобится таблица `(src_ip, src_port, dst_ip, dst_port, proto)` с
  TTL — отдельная задача.

**Сервер:**

- Логический 5-tuple: `(proto=UDP, client_assoc, server_udp_addr,
  target_ip, target_port)`. При одном сокете на ассоциацию `server_udp_addr`
  фиксирован для всех target'ов, поэтому таблица сводится к
  `(assoc_id, target_addr)`; при `udp_symmetric=on` — к
  `(assoc_id, target_addr, server_socket)`.
- Один `UdpSocket` на ассоциацию (`bind 0.0.0.0:0` или `[::]:0`).
  Это даёт endpoint-independent mapping: для всех target'ов один
  server IP:port (cone-like). Для игр/VoIP это обычно лучше, чем
  symmetric NAT.
- Таблица target'ов: `HashMap<SocketAddr, TargetState>`; запись
  создаётся при первом `send_to`, удаляется по `udp_target_idle_secs`
  (например 120 с) или при переполнении `udp_max_targets`.
- Входящие `recv_from` принимаются **только** от адресов из таблицы
  (если не включён явный `udp_accept_any`, по умолчанию off). Это
  защищает от unsolicited UDP и reflection.
- `send_to` — без `connect()`, чтобы один сокет мог говорить с
  несколькими target'ами. `connect()` допустим только в режиме
  `udp_symmetric=on`, где на каждый target создаётся отдельный сокет.
- TTL ассоциации: `udp_idle_secs` (по умолчанию 60, максимум 300).
  Любая датаграмма/keepalive продлевает. По истечении — закрыть сокет,
  удалить ассоциацию, отправить `OP_UDP_CLOSE`/закрыть control stream.
- Лимиты: `udp_max_assoc` (глобально/на клиента), `udp_max_targets` на
  ассоциацию, `udp_max_pps`, `udp_max_bytes_per_sec`, максимум
  одновременных UDP-сокетов. Без них — port exhaustion и open relay.
- DNS: если `atyp=domain`, сервер резолвит через `lookup_host` с
  таймаутом и кэшем (TTL 60 с), проверяет **все** полученные IP на
  private/loopback/link-local/ULA/multicast и только потом `send_to`.
  Кэш ограничен (например 1024 записи). Не резолвить на каждую
  датаграмму.

Почему не один общий UDP-сокет на всех? Тогда нужна глобальная таблица
`(client, target)` → source port и сложная демультиплексация; для первой
версии проще один сокет на ассоциацию, с жёстким лимитом. Позже можно
сделать общий сокет с `recv_from` и таблицей 5-tuple.

### 4.4. MTU и большие датаграммы

- `max_payload = max_datagram_size() - header_len`; если
  `max_datagram_size()` вернул `None` — UDP в этом соединении недоступен,
  `OP_UDP_ASSOCIATE` возвращает `STATUS_ERR`, клиент отдаёт SOCKS-ошибку.
- Не полагаться на 1500: QUIC учитывает path MTU, IPv6 минимум 1280,
  оверхед QUIC/UDP/IP. Безопасный ориентир — payload 1100–1200 байт;
  точное значение — из `max_datagram_size()`.
- Если UDP payload больше лимита:
  - по умолчанию **дропать** и считать `udp_oversize_dropped`;
  - опционально `udp_oversize=fragment` — прикладная фрагментация с
    `frag_id/frag_idx/frag_count`, таймаут сборки 2–5 с, лимит буфера;
    это добавляет задержку и риск abuse, поэтому не по умолчанию;
  - для DNS > MTU и подобных лучше использовать TCP/stream, а не
    фрагментировать UDP.
- Внешнюю IP-фрагментацию не использовать: QUIC делает PMTUD, а
  фрагментированные UDP-пакеты часто режутся/дропаются.
- `send_datagram` может вернуть `TooLarge`; обрабатывать, обновлять
  `max_payload`, не паниковать.

### 4.5. FEC, повторы, дублирование

- **Retransmit по умолчанию нет.** Для game state повтор старого пакета
  бесполезен; для DNS/VoIP приложение само повторит запрос.
- **FEC (фаза 3, опционально):** XOR-группа из K data-датаграмм + 1
  parity. Заголовок расширяется `group_id/idx/count`; получатель
  буферизует группу и восстанавливает одну потерю. Плюс: работает без
  RTT. Минус: +1/K трафика и задержка на группу; при congestion loss
  FEC только усугубляет. Начинать с K=4, включать вручную
  (`udp_fec=xor:4`), не по умолчанию. Reed-Solomon/RaptorQ — новая
  зависимость и сложность, только если измерения покажут пользу.
- **Дублирование (фаза 3):** отправить каждый пакет дважды
  (`udp_dup=1`) — помогает VoIP в lossy-сетях, но удваивает трафик; не
  включать глобально.
- **Reorder-буфер:** не делать. Игры/VoIP сами обрабатывают
  неупорядоченность; буфер добавляет latency. `seq` — только для
  метрик/FEC.

### 4.6. Congestion control и backpressure

- QUIC congestion controller (BBR, `src/quic.rs:114`, `160`) управляет и
  stream, и datagram. Отдельного «UDP congestion control» нет.
- `send_datagram` при полном send-буфере выбрасывает старые
  датаграммы; это нормальное поведение для реального времени, но нужно
  считать `udp_send_dropped` и не блокировать async-таск.
- `send_datagram_wait` использовать только для редких control-пакетов,
  не для игрового цикла: иначе один медленный поток задержит остальные.
- Проверять `datagram_send_buffer_space()` и `max_datagram_size()`;
  тюнить `datagram_send_buffer_size`/`datagram_receive_buffer_size` в
  `TransportConfig`.
- UDP-трафик и TCP-потоки делят один congestion window. Если UDP-бурст
  душит stream, варианты: лимит `udp_max_bytes_per_sec` на ассоциацию,
  отдельный QUIC connection для UDP (дороже), или приоритет на уровне
  приложения (quinn не даёт per-stream priority).
- `upmbps/downmbps` сейчас **не применяются** (`AGENTS.md`, P1); не
  заявлять, что UDP-лимиты работают, пока не добавлен token bucket на
  datagram-слое.

### 4.7. Безопасность

- **Аутентификация:** только после `HELLO` + challenge-response
  (`src/quic.rs:227-248`), на том же `quinn::Connection`. `assoc_id`
  сам по себе не аутентифицирует; датаграмма с чужим `assoc_id`
  дропается. Не принимать UDP-датаграммы до создания ассоциации.
- **SSRF/open relay:** клиент может попросить сервер отправить UDP на
  произвольный IP:port. Блокировать private/loopback/link-local/ULA/
  multicast/broadcast/unspecified, CGNAT, metadata (`169.254.169.254`),
  а также порты < 1024 (кроме явно разрешённых 53/123). Проверять
  каждый target, а не только первый. Резолвить домены с проверкой IP;
  не разрешать DNS rebinding.
- **Amplification/DDoS:** UDP-релей — это исходящий трафик с вашего IP.
  Ограничивать pps/байты на ассоциацию и на клиента, число target'ов,
  размер ответа; не релеить broadcast/multicast; логировать счётчики,
  не payload.
- **Чужие ответы:** принимать `recv_from` только от известных target'ов;
  иначе любой может прислать пакет на серверный UDP-порт и получить
  отражение клиенту.
- **Приватность:** не логировать payload и, по возможности, target на
  `info`; только `debug` и агрегированные метрики.
- **Replay:** QUIC packet protection + packet numbers; в пределах
  соединения replay закрыт. Между соединениями ключи новые; `assoc_id`
  не переиспользовать после закрытия (или использовать случайный).
- **DoS на ассоциации:** cap на количество, TTL, лимит буфера
  `mpsc` (например 256 датаграмм), дроп при переполнении, не
  неограниченный `Vec`.

---

## 5. Конфигурация (предложение)

`server.conf`:

```text
quic: 0.0.0.0:24443
udp: on
udp_idle_secs: 60
udp_target_idle_secs: 120
udp_max_assoc: 256
udp_max_targets: 64
udp_max_pps: 500
udp_max_bytes_per_sec: 2000000
udp_allow_ports: 1024-65535,53,123
udp_block_private: true
udp_symmetric: off
udp_accept_any: off
udp_fec: off
udp_oversize: drop
```

- `udp: on` — явный выключатель; по умолчанию **off** до готовности.
  Существующее поле `disable_udp` (`src/config.rs:229`) наконец
  используется (инверсия).
- `udp_allow_ports` — диапазоны; игры обычно используют high ports,
  DNS 53, NTP 123. Если allowlist пуст — разрешены только 1024–65535
  (без системных портов).
- `udp_block_private` — по умолчанию true; false только для
  тестового/доверенного окружения.
- `udp_symmetric` — per-target сокеты (symmetric NAT), дороже по портам;
  по умолчанию off (cone-like).
- `udp_accept_any` — принимать ответы с произвольного source port/адреса;
  по умолчанию off, включать только для протоколов, которые отвечают не
  с target-порта (STUN/peer-to-peer), и вместе с rate-limit.
- `udp_fec`/`udp_oversize` — фаза 3; по умолчанию off/drop.

Профиль клиента:

```text
lifeless://v2?...&transport=quic&certfp=...&udp=1
```

`udp=1` — необязательный capability-флаг; если сервер `udp: off` или
`max_datagram_size() = None`, клиент не поднимает UDP ASSOCIATE и
возвращает SOCKS-ошибку. `--socks` остаётся TCP-адресом SOCKS; UDP
bind-адрес сообщается в `BND.ADDR/BND.PORT` (по умолчанию loopback).

`gen` (если добавляем CLI): `--udp` включает `udp: on`, `udp=1` в
профиле и печатает предупреждение, что UDP работает только через QUIC.
`main::revoke` (`src/main.rs:264-292`) снова должен сохранять новые
поля при пересборке `server.conf` — иначе `udp:`/`udp_*` потеряются
(та же проблема, что уже есть с `blacklist`/`san`).

---

## 6. Изменения по файлам

| Файл | Что менять |
|---|---|
| `src/quic.rs` | Константы `OP_UDP_ASSOCIATE/KEEPALIVE/CLOSE`; `handle_connection` запускает один `datagram_loop` на connection и держит `Arc<Mutex<HashMap<u32, mpsc::Sender<Bytes>>>>`; `handle_stream` принимает `conn.clone()` и для UDP-ассоциации не завершается после `proxy`, а держит control stream; новый `udp_assoc_task` с `UdpSocket`, target map, TTL, лимитами; `send_datagram`/`read_datagram`; клиентский `handle_socks` ветвится на `CMD=3`, создаёт локальный UDP-сокет и регистрирует ассоциацию; клиентский datagram-reader демультиплексирует ответы по `assoc_id`. |
| `src/udp.rs` (новый) | Заголовок датаграммы (`encode/decode`), `UdpAssocId`, лимиты, SSRF-проверки target'ов, опционально XOR-FEC; общий код клиента/сервера. `mod udp;` в `src/main.rs`. |
| `src/client.rs` | `socks_handshake` возвращает команду (`CONNECT`/`UDP ASSOCIATE`) и адрес; `socks_reply` умеет отдавать реальный `BND.ADDR/BND.PORT`; `handle_socks` для UDP держит control TCP и читает локальный UDP; ветка UDP ASSOCIATE — **до** `should_tunnel`/`direct_pipe`; для CONNECT поведение не меняется. |
| `src/config.rs` | `ServerConf`: `udp_enabled`, `udp_idle_secs`, `udp_target_idle_secs`, `udp_max_assoc`, `udp_max_targets`, `udp_max_pps`, `udp_max_bytes_per_sec`, `udp_allow_ports`, `udp_block_private`, `udp_symmetric`, `udp_accept_any`, `udp_fec`, `udp_oversize`; `Profile`: optional `udp`; парсинг/тесты. |
| `src/gen.rs` | писать `udp:`/`udp_*` и `udp=1` в профиль при `--udp`; обновить `write_server_conf`. |
| `src/main.rs` | `revoke` — сохранять новые поля; `check` — опционально `check --udp` (ассоциация + loopback echo); не ломать TCP/QUIC check. |
| `src/protocol.rs` | Не добавлять `CMD_UDP` в TCP-протокол в первой версии: UDP только через QUIC. Если позже понадобится TCP-fallback UDP — отдельный `CMD_UDP` с length-prefix, но это вернёт HOL blocking и не рекомендуется. |
| `src/transport.rs`, `src/server.rs` | Не трогать в первой версии. |
| `Cargo.toml` | Для базовой версии зависимостей не добавлять. FEC XOR — без зависимостей; Reed-Solomon/RaptorQ — только по результатам измерений, новая зависимость. `socket2` уже есть, если понадобится тюнить `SO_RCVBUF/SO_SNDBUF`. |

### 6.1. Совместимость

- `transport=quic` без `udp=1` работает как раньше: только stream.
- Старый сервер не знает `OP_UDP_ASSOCIATE` и вернёт ошибку/закроет
  stream (`handle_stream` `_ => bail!`); клиент должен показать
  SOCKS-ошибку, а не падать.
- Старый клиент не отправляет UDP — сервер просто не создаёт ассоциаций.
- `PROTO_VERSION` в кадре не передаётся; для UDP используем новый
  `op`/capability в профиле, не меняя `MAGIC`/`VERSION`.

---

## 7. Тесты

### 7.1. Unit

- `udp::DatagramHeader` encode/decode для IPv4/IPv6/domain; битые
  длины/atyp → ошибка, без паники; `max_payload`/oversize.
- `UdpAssocTable`: вставка/поиск/удаление по TTL; лимит
  `udp_max_targets`; чужой `assoc_id` → drop; конкурентные вставки.
- SSRF: `127.0.0.1`, `10.0.0.1`, `172.16.0.1`, `192.168.0.1`,
  `169.254.169.254`, `::1`, `fc00::1`, `fe80::1`, `224.0.0.1`,
  `ff02::1`; allowlist портов; DNS-кэш с истёкшим TTL.
- FEC (если включён): XOR-группа, одна потеря → восстановление, две →
  дроп; таймаут сборки; лимит буфера.
- `config`: старый `server.conf` без `udp:` работает (UDP off);
  парсинг диапазонов портов; `udp=1` в профиле.

### 7.2. Интеграционные (локально)

Подготовка UDP echo:

```python
# /tmp/udp_echo.py
import socket
s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
s.bind(("127.0.0.1", 9090))
while True:
    d, a = s.recvfrom(65535)
    s.sendto(d, a)
```

```bash
python3 /tmp/udp_echo.py &
# сервер и клиент QUIC — как в AGENTS.md, например:
./target/release/lifeless gen --domain 127.0.0.1 --port 24444 \
  --dir /tmp/quic-conf --quic
# в /tmp/quic-conf/server.conf добавить udp: on (или gen --udp, когда появится)
RUST_LOG=debug ./target/release/lifeless serve -c /tmp/quic-conf/server.conf &
RUST_LOG=debug ./target/release/lifeless connect -c /tmp/quic-conf/client.conf \
  --socks 127.0.0.1:1084 --api 127.0.0.1:9995 &
```

SOCKS5 UDP ASSOCIATE + echo (Python, без внешних зависимостей):

```python
import socket, struct

def recvn(s, n):
    out = b""
    while len(out) < n:
        chunk = s.recv(n - len(out))
        if not chunk:
            raise EOFError("short read")
        out += chunk
    return out

t = socket.create_connection(("127.0.0.1", 1084))
t.sendall(b"\x05\x01\x00")
assert recvn(t, 2) == b"\x05\x00"
# UDP ASSOCIATE, DST 0.0.0.0:0
t.sendall(b"\x05\x03\x00\x01\x00\x00\x00\x00\x00\x00")
rep = recvn(t, 10)
assert rep[0] == 5 and rep[1] == 0, rep
bnd_ip = socket.inet_ntoa(rep[4:8])
bnd_port = struct.unpack("!H", rep[8:10])[0]
print("BND", bnd_ip, bnd_port)

u = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
pkt = (b"\x00\x00\x00\x01" +
       socket.inet_aton("127.0.0.1") +
       struct.pack("!H", 9090) + b"hello-udp")
u.sendto(pkt, ("127.0.0.1", bnd_port))
data, _ = u.recvfrom(65535)
print("reply", data)  # ожидаем SOCKS UDP header + hello-udp
```

Проверить:

1. IPv4 echo, IPv6 echo (`::1`), domain target (`localhost`) — ответ
   приходит, SOCKS header корректный.
2. Несколько target'ов в одной ассоциации (два echo-порта) — ответы
   различаются по source-адресу.
3. 1000 датаграмм подряд, размеры 64/512/1100/1400 — 1400 при лимите
   ~1200 должна дропаться и считаться, не рвать ассоциацию.
4. Пауза > `udp_idle_secs` — ассоциация закрывается, сокет освобождён;
   следующий пакет требует нового ASSOCIATE.
5. Два клиента одновременно — ассоциации не пересекаются; лимит
   `udp_max_assoc` соблюдается.
6. Неверный `assoc_id`/мусор в датаграмме — дроп, без паники.
7. `FRAG=1` в SOCKS header — дроп/ошибка, без падения.
8. `max_datagram_size() = None` (эмулировать выключенным
   `datagram_receive_buffer_size`) — `OP_UDP_ASSOCIATE` возвращает
   ошибку, клиент не виснет.
9. TCP/QUIC-stream e2e не сломан: `lifeless check`, curl через SOCKS,
   5+ МБ sha256; `status` показывает stream-метрики.
10. Потери: на отдельной машине/в netns `tc qdisc add dev lo root netem
    loss 5%` (нужен root; **не запускать на общей машине**). Ожидаемо:
    UDP-echo теряет часть пакетов, stream остаётся целым, задержки не
    растут из-за retransmit. Без root можно добавить test-only drop в
    тестовом коде/прокси.

### 7.3. Критерии готовности

- [ ] SOCKS5 `UDP ASSOCIATE` работает для IPv4/IPv6/domain; echo
      проходит; ответы имеют корректный SOCKS UDP header.
- [ ] Один QUIC connection, несколько ассоциаций; `assoc_id` не
      пересекаются, чужие датаграммы дропаются.
- [ ] `max_datagram_size()`/`TooLarge`/oversize обрабатываются
      предсказуемо (drop + счётчик), без паник.
- [ ] TTL ассоциации/цели, `udp_max_assoc`, `udp_max_targets`, pps/bytes
      лимиты работают; после закрытия сокеты освобождаются.
- [ ] SSRF: private/loopback/metadata/multicast/broadcast запрещены;
      allowlist портов; DNS-кэш с проверкой IP.
- [ ] Нет открытого релея: без аутентификации/ассоциации датаграммы не
      принимаются; ответы только от известных target'ов.
- [ ] UDP-трафик не ломает TCP/QUIC-stream: `check`, curl, 5+ МБ
      sha256, `status`.
- [ ] `cargo test`, `cargo build --release`.
- [ ] Метрики `udp_assoc`, `udp_datagrams`, `udp_dropped`,
      `udp_oversize`, `udp_bytes` видны в локальном API/логах; секреты и
      payload не логируются.
- [ ] Документация и примеры конфигов обновлены; `revoke` сохраняет
      `udp*`.

---

## 8. Ограничения и риски

1. **Unreliable by design.** Потери/переупорядочивание — норма. Для
   протоколов, которые ждут надёжности (большой DNS, QUIC/HTTP3 внутри
   туннеля), нужен TCP/stream или прикладные повторы; UDP-релей их не
   заменяет.
2. **MTU ~1.2 КБ.** Большие UDP-датаграммы дропаются (или требуют
   прикладной фрагментации). Игры обычно малы, но DNS 4 КБ, QUIC
   Initial и некоторые VoIP-кодеки могут не влезть.
3. **Общий congestion window.** UDP-бурст может ухудшить stream.
   Полноценного per-flow QoS в quinn нет; нужны лимиты или отдельное
   соединение.
4. **Open UDP relay / DDoS.** Без SSRF- и rate-limit'ов сервер станет
   инструментом атаки. Это главный риск; лимиты обязательны до
   включения.
5. **NAT.** Один сокет на ассоциацию — cone-like; для strict/symmetric
   NAT и peer-to-peer нужен `udp_symmetric`/hole punching, которых в
   первой версии нет. Входящие UDP от target'а без предварительного
   исходящего не принимаются.
6. **SOCKS UDP — не TUN.** Игры, которые не умеют SOCKS5 UDP, не
   получат UDP через `--vpn`; TUN-стека по-прежнему нет (`AGENTS.md`,
   P1). Это осознанно первый шаг.
7. **FRAG SOCKS не поддержан.** RFC 1928 fragmentation встречается
   редко; при `FRAG!=0` датаграмма дропается.
8. **Port exhaustion.** Один UDP-сокет на ассоциацию — до
   `udp_max_assoc` портов; при большом числе клиентов нужен общий сокет
   с 5-tuple-таблицей (следующая итерация).
9. **FEC не бесплатен.** +25% трафика и задержка группы; при
   congestion loss только ухудшает. Начинать без FEC, включать по
   измерениям.
10. **Цензура.** QUIC-сервер по-прежнему узнаваем (самоподписанный
    сертификат, ALPN `lifeless/2`, UDP-порт). UDP-релей не делает
    транспорт скрытным; для этого нужен отдельный план (Reality-like
    fallback — только TCP, см. `docs/REALITY-PLAN.md`).
11. **Метрики.** Счётчики байт в QUIC нужно проверить и дополнить
    (в `AGENTS.md` они отмечены как неполные); после добавления UDP
    считать отдельно stream и datagram, не смешивая.
12. **`upmbps`/`downmbps` не работают.** Не заявлять лимиты скорости,
    пока не добавлен token bucket на datagram-слое.
13. **Семейство адресов.** Один `UdpSocket`, привязанный к `0.0.0.0`,
    не отправит IPv6; `[::]` с dual-stack в tokio не гарантирует
    IPv4-mapped `send_to`. Нужно выбирать семейство по первому target
    или держать пару сокетов (v4/v6) на ассоциацию; это удваивает
    расход портов.
14. **Ответ с другого порта.** Некоторые UDP-протоколы (STUN,
    peer-to-peer, часть VoIP) отвечают с другого source port, чем
    target. Строгая таблица target'ов такие ответы дропнет; нужен
    явный `udp_accept_any`/endpoint-independent фильтр, иначе
    совместимость будет неполной.

---

## 9. Этапы

1. **Этап 0 — каркас.** `udp: off` по умолчанию; парсинг конфига,
   `src/udp.rs`, заголовок, тесты; SOCKS `UDP ASSOCIATE` умеет
   принимать запрос, но возвращает `STATUS_ERR` (если UDP off).
2. **Этап 1 — один target.** `OP_UDP_ASSOCIATE`, один UDP-сокет,
   echo через SOCKS; без FEC/лимитов, только на loopback.
3. **Этап 2 — продовый минимум.** TTL, лимиты, SSRF, DNS-кэш,
   multi-target, IPv6, метрики; включить `udp: on` на тестовом порту.
4. **Этап 3 — качество.** FEC/dup по желанию, тюнинг буферов,
   нагрузочные тесты (100 ассоциаций × 100 pps), проверка Fairness с
   stream, `udp_symmetric`.
5. **Этап 4 — TUN UDP (отдельно).** Системный UDP через TUN,
   таблица 5-tuple, NAT, маршруты; это уже не SOCKS-релей.

Откат: `udp: off` + перезапуск; клиенты с `udp=1` получают ошибку
UDP ASSOCIATE и продолжают работать только TCP/stream. Никаких
изменений в TCP-ветке нет.

---

## 10. Открытые вопросы

- `assoc_id` 32 или 64 бита? 32 достаточно в пределах connection при
  лимите 256 ассоциаций; 64 проще для логов/трассировки.
- Заголовок с адресом в каждой датаграмме (выбран) или отдельная
  ассоциация на target? Первый вариант гибче, второй — меньше оверхед.
- Один общий UDP-сокет с 5-tuple или сокет на ассоциацию? Начать с
  второго, перейти на первый при росте.
- `udp_allow_ports`: разрешать ли 53/123 всем или только allowlist
  доменов? DNS — частая цель abuse.
- FEC: XOR или Reed-Solomon? Только после измерений; FEC не должен
  включаться по умолчанию.
- Где резолвить домены SOCKS UDP — на клиенте или сервере? Сервер
  умеет DNS, но это лишняя нагрузка и SSRF-риск; можно требовать IP.
- Нужен ли UDP через TCP-fallback? Технически можно `CMD_UDP` с
  length-prefix, но это HOL/retransmit и противоречит цели; скорее нет.
- Как учитывать UDP в `status`/API: отдельные поля или общие
  `up/down`? Лучше отдельные `udp_*`, чтобы не смешивать.
- TUN UDP — когда? После SOCKS-релея и Reality, отдельным проектом.

---

## 11. Пост-квантовая криптография: что уже есть и что осталось

### 11.1. В QUIC уже есть PQ KEX

- `Cargo.toml:27-28`: `quinn` с `rustls-aws-lc-rs`; `rustls` с
  `aws_lc_rs` + `prefer-post-quantum`.
- `src/quic.rs:91-117` и `141-163` используют
  `rustls::crypto::aws_lc_rs::default_provider()` и
  `with_safe_default_protocol_versions()`; TLS 1.3 в QUIC выбирает
  `X25519MLKEM768`, если peer его поддерживает.
- Unit-тест `post_quantum_hybrid_enabled` (`src/quic.rs:559-573`)
  проверяет наличие `X25519MLKEM768` в `kx_groups`. Это реальная
  проверка, а не комментарий.
- Значит, QUIC-транспорт (и stream, и будущие DATAGRAM) получает
  PQ-гибридный KEX: записанный QUIC-трафик не расшифровать квантовым
  компьютером без дополнительных утечек. Сертификат при этом
  самоподписанный и пиннится по BLAKE3 `certfp` (`src/quic.rs:44-89`,
  `165-177`); это аутентификация по отпечатку, а не PQ-подпись.
  BLAKE3-256 от preimage даёт ~128-битную квантовую стойкость (Grover),
  что приемлемо, но не называется «PQ signature».

### 11.2. В TCP PQ-гибрида нет

- TCP-рукопожатие (`src/transport.rs:215-316`, `src/server.rs:86-205`)
  использует `x25519-dalek`: `StaticSecret`, `diffie_hellman`,
  `session_dirs`. ML-KEM/ML-KEM-768 там нет.
- `session_dirs` (`src/transport.rs:318-336`) смешивает X25519 shared
  secret с `auth_key` через BLAKE3. Поэтому TCP — не «чистый X25519»:
  итоговый ключ нельзя вывести без `auth_key`, даже если X25519
  сломан. Но PQ-forward-secrecy в смысле «ключ не зависит от
  долговременного секрета» здесь нет: при компрометации `auth_key`
  (или `client.master`) записанный TCP-трафик, для которого квантовый
  противник восстановил X25519 shared, станет читаемым. Для QUIC
  X25519MLKEM768 такой зависимости от `auth_key` в KEX нет.
- `util::rng_fill` используется для эфемерных X25519-секретов
  (`src/transport.rs:227-228`, `src/server.rs:145-146`) и QUIC
  challenge (`src/quic.rs:238`). По правилам `AGENTS.md` для секретов и
  эфемерных ключей нужен `getrandom`, а не `util::rng_*`; это
  отдельный hardening-пункт, который стоит закрыть до/вместе с
  PQ-работой (проверить, что `util::BlakeRng` действительно сеется из
  `getrandom`, но правило есть правило).

### 11.3. Что нужно для PQ в TCP

Вариант A — ML-KEM в текущем рукопожатии:

1. Добавить зависимость `ml-kem` (RustCrypto) или использовать
   ML-KEM из `aws-lc-rs`, если API доступен; проверить лицензии и
   размер бинарника.
2. Расширить `CG`: `[flags][seqs][x25519_pub][mlkem_ek ~1184 B][early_tag]`.
3. Расширить `SG`: `[flags][x25519_pub][sid][mlkem_ct ~1088 B]`.
4. `shared = BLAKE3("lifeless/v2/pq" || x25519_ss || mlkem_ss || transcript)`;
   далее `session_dirs` как сейчас. Transcript включает оба pub/ek/ct,
   чтобы исключить downgrade.
5. Увеличить лимиты буферов `CG`/`SG` (сейчас `got`/`sg` растут без
   жёсткого cap — добавить 4–8 КиБ); `RecordWriter` дробит на записи
   до 0x4000, так что 1.2 КБ пройдут.
6. Capability: `pq=1` в профиле и `pq: off|prefer|require` в
   `server.conf`; старый клиент без `pq` работает по X25519, новый
   клиент с `require` — только PQ. `PROTO_VERSION` в кадре нет,
   поэтому без capability-поля не обойтись.
7. Привязка к early-tag/AEAD: `early_tag` и `CMD_AUTH` должны покрывать
   `ek/ct`, иначе on-path может выкинуть PQ-поля (downgrade). Key
   confirmation уже ловит несовпадение ключей, но нужно, чтобы
   отсутствие PQ-полей не трактовалось как «старый клиент» в режиме
   `require`.
8. Тесты: `cargo test` с `pq=1`, проверка размера/фрагментации,
   negative — подмена `ek/ct`, downgrade, старый клиент.

Вариант B — перейти на настоящий TLS 1.3 (rustls) для TCP:

- Тогда PQ KEX, сертификаты и fallback можно взять из rustls/quinn-
  экосистемы; но это переписывание obfs/handshake, смена формата
  профиля и совместимости. Это стратегическая альтернатива, а не
  быстрый патч; она пересекается с `docs/REALITY-PLAN.md` (настоящий
  TLS дал бы более честный fallback).

Вариант C — оставить TCP классическим:

- Честно документировать, что PQ есть только в QUIC, и рекомендовать
  `transport=quic` для чувствительных к PQ пользователей. Это
  допустимо как временный статус, но не как «PQ везде».

### 11.4. PQ для UDP-датаграмм

- Отдельный PQ для UDP не нужен: датаграммы едут внутри QUIC 1-RTT,
  ключи которого уже получены из X25519MLKEM768. FEC/повторы — это
  целостность/задержка, а не криптография.
- Если внутри UDP-релея будет свой протокол со своей криптографией
  (например, WireGuard внутри), его PQ-свойства независимы; мы их не
  улучшаем и не ухудшаем.
- Сертификат QUIC не PQ-подписан; если нужна PQ-аутентификация
  сервера, понадобится PQ-подпись (ML-DSA) или pinning, который уже
  есть. Pinning по BLAKE3 — это не подпись, но и не классический
  RSA/ECDSA; для модели «клиент знает отпечаток» этого достаточно.
