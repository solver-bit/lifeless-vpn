# Бенчмарк-стенд Lifeless

Стенд для сравнения TCP-fallback и QUIC-режима `lifeless` на одной машине.
Это не аттестация VPN: проект — прототип, а часть заявленных возможностей
(лимиты скорости, UDP-релей, глобальный мультиплексор TCP) не реализована.
Стенд нужен для воспроизводимых замеров в контролируемых условиях.

## Что меряем

| Метрика | Откуда | Что означает |
|---|---|---|
| **Goodput, Мбит/с** | `curl` через SOCKS: `bytes_total * 8 / elapsed` | Полезная нагрузка приложения. Не путать с байтами API: там есть заголовки, паддинг и крипто-обвязка. |
| **Handshake, мс** | `lifeless check`, медиана нескольких запусков | TCP: X25519 + AEAD key confirmation. QUIC: TLS 1.3 + пиннинг сертификата + challenge-response. `check` открывает **отдельное** соединение, а не переиспользует соединение уже запущенного клиента. |
| **RTT, мс** | `rtt_ms` из локального API | TCP: после первого PING (раз в ~10 с). QUIC: при открытии первого SOCKS-потока (`conn.rtt()`), поэтому до трафика там 0. На loopback `as_millis()` может дать 0 даже при наличии трафика — это нормально; под netem значение должно стать ненулевым. |
| **CPU, %** | `/proc/<pid>/stat` в `collect.py` | Процент одного ядра; многопоточный процесс может показывать >100 %. Рядом пишется RSS. |
| **Потери** | netem + `failed`/`errors`/`curl-errors.log` | В API нет счётчика ретрансмиссий. Реальные потери оцениваются по ошибкам curl, `api_errors`, обрывам потоков; для TCP можно смотреть `ss -ti` (retrans) вручную. |
| **Каналы/потоки/ошибки** | API: `channels`, `streams`, `errors` | `streams` в TCP — текущее число потоков, в QUIC — счётчик открытых stream'ов. `errors` инкрементируется при ошибках CONNECT/потока. |

### Важно про метрики API

- **QUIC**: `up` и `down` — накопительные счётчики, `channels` = 1 при живом
  соединении. Они считаются после аутентификации и трафика; `rtt_ms`
  появляется только после первого SOCKS-потока.
- **TCP**: `down` накопительный, а `up` каждые ~500 мс сбрасывается в
  `Pool::maintenance`. Поэтому `up` в TCP — это байты за последнее окно, а не
  сумма. В `collect.py` для TCP `up_is_cumulative=false`, а
  `api_up_mbps_est` оценивает скорость как `up * 2 * 8 / 1e6` Мбит/с.
  `api_down_mbps_est` считается по дельте накопительного `down`.
- API считает байты протокола, а не только тело HTTP. Goodput по `curl` и
  скорость по API не обязаны совпадать.

## Файлы

| Файл | Назначение |
|---|---|
| `bench/run.sh` | Поднимает upstream, TCP- и QUIC-стек, гоняет `curl` через SOCKS, проверяет sha256, собирает метрики и аккуратно всё останавливает. |
| `bench/netem.sh` | `tc`-обвязка для RTT/потерь. Меняет qdisc только по явному `apply`, только root, только выбранные порты. |
| `bench/collect.py` | Опрос API (`http://127.0.0.1:9999/` по умолчанию) в JSONL/CSV + CPU/RSS процессов. |
| `bench/README.md` | Этот файл. |

Результаты пишутся в `bench/results/<время>-<mode>/` (или `--outdir`).
Там есть `summary.csv`, `summary.jsonl`, сырые `curl-w*.tsv`, `metrics.jsonl`,
`metrics.csv`, логи, `run/pids.tsv` с PID/starttime и сгенерированный
QUIC-профиль. **В results лежат тестовые секреты** (`client.conf`,
`client.master`, `quic-key.pem`) — не публикуйте и не коммитьте этот каталог.

## Безопасность и изоляция

- `netem.sh` требует root и **ничего не делает без `apply`** (плюс
  подтверждение; для неинтерактивного запуска нужен `--yes`). Перед
  изменением он печатает предупреждение и показывает текущий qdisc.
- На `lo` скрипт ставит `prio` + `netem` и фильтры **только на указанные
  порты**. SOCKS, локальный API и HTTP-upstream на других портах не
  замедляются. Но root qdisc на интерфейсе всё равно заменяется: не
  запускайте на общем/боевом хосте. Если работает боевой клиент Lifeless
  (systemd user unit, Serpantinum), остановите его или используйте отдельную
  тестовую машину/network namespace; `netem.sh` это не проверяет.
- `netem.sh del` удаляет только qdisc, который похож на наш (`prio 1:` +
  `netem 40:`), и только при наличии marker-файла. Для чужих qdisc нужно
  явное `--force`, и скрипт предупреждает, что исходная конфигурация не
  восстанавливается. `apply` работает только на интерфейсе с текущим
  `noqueue` (обычный `lo`/`veth`); нестандартный root qdisc он не перезапишет.
- `run.sh` не использует `pkill`. Он хранит PID и `starttime` из
  `/proc/<pid>/stat` и завершает только процессы, которые запустил сам;
  при несовпадении `starttime` процесс не трогается.
- Порты стенда по умолчанию отдельные: upstream `18080`, TCP SOCKS/API
  `11080/19999`, QUIC SOCKS/API `11084/19995`. Это сделано, чтобы не
  пересечься с боевым systemd user unit на `1080/9999`. Если порты заняты,
  `run.sh` падает до старта и показывает владельца.
- Не трогайте `/home/lifeless`, `lifeless games`, боевой сервер
  `5.42.199.236` и запущенный Serpantinum.

## Быстрый старт

```bash
# 1. собрать release-бинарник
cargo build --release

# 2. посмотреть, нет ли уже чужого netem
./bench/netem.sh show

# 3. базовый прогон без эмуляции сети
./bench/run.sh --mode both --duration 20 --parallel 1 --limit-rate 3M

# 4. результат
column -s, -t < bench/results/<...>/summary.csv
```

`run.sh` сам:
1. кладёт `payload.bin` (по умолчанию 8 MiB) и `hello.txt` в upstream;
2. поднимает `python3 -m http.server` на `127.0.0.1:18080`;
3. поднимает TCP-сервер по `test/server.conf` (`127.0.0.2:4433`);
4. генерирует временный QUIC-профиль на `127.0.0.3:24444` и поднимает
   второй сервер (TCP+UDP);
5. поднимает два клиента (`11080/19999` и `11084/19995`);
6. меряет handshake через `check`, делает warmup и полную проверку sha256;
7. гоняет `curl --noproxy '' --socks5-hostname ...` и пишет summary;
8. при штатном завершении и по Ctrl-C останавливает только свои процессы.

### Почему QUIC-сервер на `127.0.0.3`

`client::should_tunnel` не отправляет в туннель адрес самого сервера (иначе
петля). Если QUIC-сервер и upstream оказались бы на одном `127.0.0.1`,
curl пошёл бы напрямую, а API показывал бы `streams`, но нулевые байты.
Поэтому в стенде upstream — `127.0.0.1`, TCP-сервер — `127.0.0.2`,
QUIC-сервер — `127.0.0.3`. Для TCP-профиля из `test/` это уже так.

## Эмуляция RTT и потерь

Скрипт делит RTT пополам между направлениями и ставит потери **в каждую
сторону**. Например, `--rtt 100 --loss 1` даёт задержку 50 мс на каждом
направлении и ~1,99 % потерь на полный RTT (`1 - (1-0.01)^2`).

Сначала посмотрите состояние (ничего не меняет):

```bash
./bench/netem.sh show
```

Стандартная матрица — 20/100/300 мс и 0/1/5 %. Перед каждым новым
`apply` снимайте предыдущий `del`.

```bash
# RTT 20 мс
sudo ./bench/netem.sh apply --rtt 20 --loss 0 --ports 4433,24444 --yes
sudo ./bench/netem.sh del --yes
sudo ./bench/netem.sh apply --rtt 20 --loss 1 --ports 4433,24444 --yes
sudo ./bench/netem.sh del --yes
sudo ./bench/netem.sh apply --rtt 20 --loss 5 --ports 4433,24444 --yes
sudo ./bench/netem.sh del --yes

# RTT 100 мс
sudo ./bench/netem.sh apply --rtt 100 --loss 0 --ports 4433,24444 --yes
sudo ./bench/netem.sh del --yes
sudo ./bench/netem.sh apply --rtt 100 --loss 1 --ports 4433,24444 --yes
sudo ./bench/netem.sh del --yes
sudo ./bench/netem.sh apply --rtt 100 --loss 5 --ports 4433,24444 --yes
sudo ./bench/netem.sh del --yes

# RTT 300 мс
sudo ./bench/netem.sh apply --rtt 300 --loss 0 --ports 4433,24444 --yes
sudo ./bench/netem.sh del --yes
sudo ./bench/netem.sh apply --rtt 300 --loss 1 --ports 4433,24444 --yes
sudo ./bench/netem.sh del --yes
sudo ./bench/netem.sh apply --rtt 300 --loss 5 --ports 4433,24444 --yes
sudo ./bench/netem.sh del --yes
```

Применить задержку/потери и сразу прогнать стенд:

```bash
sudo ./bench/netem.sh apply --rtt 100 --loss 1 --ports 4433,24444 --yes
./bench/run.sh --mode both --duration 30 --parallel 1 --limit-rate 3M
sudo ./bench/netem.sh del --yes
./bench/netem.sh show   # должно быть qdisc noqueue
```

Порты `4433` — TCP-сервер из `test/server.conf`, `24444` — временный
QUIC-сервер. Если вы меняете `--quic-port`, поменяйте и список в
`--ports`. Фильтры учитывают и `dport`, и `sport`, то есть задержка
действует в обе стороны.

Посмотреть счётчики самого netem (сколько пакетов попало в qdisc и сколько
отброшено) можно так:

```bash
tc -s qdisc show dev lo
```

Это полезно для проверки, что потери действительно применяются: в строке
`netem` будут `Sent`/`dropped`. Для TCP-ретрансмиссий на живом сокете можно
посмотреть `ss -ti` (если установлен `iproute2`), но это уже точечная
диагностика, а не агрегированная метрика.

## Методика

1. **Один фактор за раз.** Меняйте RTT или потери, но не оба сразу, если
   сравниваете прогоны.
2. **Повторяемость.** Делайте 3–5 прогонов на точку, берите медиану
   `goodput_mbps` и `handshake_ms`. Первый прогон может быть холодным.
3. **Достаточная длительность.** `--duration 20`–`60`, payload 8 MiB,
   `--parallel 1` для базовой точки и `4` для проверки параллельной
   нагрузки. Для TCP при `--parallel 4` либо снизьте `--limit-rate` до
   `0.75M` на воркер (суммарно < 4 MiB/s), либо ожидайте срабатывания P0
   из раздела ниже.
4. **Не смешивайте режимы.** `run.sh` гоняет TCP и QUIC последовательно на
   одном upstream, но при параллельном запуске других тестов результаты
   несравнимы.
5. **CPU.** Для честного CPU-профиля закрепите процессы на разных ядрах
   (`taskset -c 2 ./target/release/lifeless ...`) и запускайте стенд на
   машине без другой нагрузки. На одном хосте сервер и клиент делят CPU и
   кэши; для «сетевых» выводов лучше разнести их по машинам/namespace.
6. **Логи.** Для бенча ставьте `--rust-log warn` (или
   `RUST_LOG=warn`), иначе `tracing` сам добавляет overhead.
7. **Целостность.** `run.sh` скачивает `payload.bin` целиком и сверяет
   `sha256`. Если `integrity != ok`, прогон не считается валидным.
8. **Сеть.** `netem` на loopback — модель задержки/потерь, но не модель
   реального WAN (нет очередей в бутылочном горлышке, MTU, джиттера).
   Добавляйте `--jitter 5` для проверки чувствительности.

### TCP: обязательно учитывайте P0

В текущем TCP-fallback есть известный дефект: таблица потоков живёт внутри
TCP-канала, а `Pool::send` выбирает канал на каждый кадр. При масштабировании
(`rtt > 400 ms` или `> 4 MiB/s`) DATA существующего потока может уйти в
другой канал, сервер ответит `CMD_ERR`, поток оборвётся.

Практические следствия:

- По умолчанию `run.sh` использует `--parallel 1 --limit-rate 3M`: это
  стабильная single-channel точка ниже порога масштабирования TCP.
- Для **стабильного** TCP-замера держите один канал: `--parallel 1` и
  `--limit-rate 3M` (3 MiB/s < 4 MiB/s). Это измеряет single-channel
  goodput, а не максимум.
- Для замера «на максимум» запускайте с `--limit-rate 0` (без лимита), но
  смотрите на `failed`/`errors`: обрывы — это дефект мультиплексора, а не
  свойство протокола. Не выдавайте такие цифры за чистый TCP-goodput.
- При RTT 300 мс и потерях TCP может упереться в head-of-line blocking и
  переподключения; QUIC в тех же условиях должен выигрывать за счёт
  отдельных stream'ов и BBR. Это и есть основной сценарий сравнения.

QUIC в текущем коде — это TCP-байты внутри QUIC-stream'ов. UDP-релея,
игр и VoIP здесь нет.

## Как сравнивать TCP и QUIC

Сравнивайте только прогоны с одинаковыми:

- `payload_mib`, `duration`, `parallel`, `limit_rate`;
- RTT/потерями netem и списком портов;
- upstream URL (это один и тот же локальный `payload.bin`);
- состоянием машины (CPU, фон, температура/троттлинг).

Рекомендуемая серия:

```bash
# одна точка: 100 мс, 1 % потерь, один поток, 3 MiB/s
sudo ./bench/netem.sh apply --rtt 100 --loss 1 --ports 4433,24444 --yes
./bench/run.sh --mode both --duration 30 --parallel 1 --limit-rate 3M
sudo ./bench/netem.sh del --yes
```

Затем повторите для RTT 20/300 и потерь 0/1/5. В `summary.csv` смотрите:

- `goodput_mbps` — сколько полезных данных прошло;
- `handshake_ms`, `handshake_attempts`, `handshake_failures` — цена и
  стабильность установления соединения;
- `failed`, `api_errors`, `metrics_api_errors` — стабильность;
- `cpu_client_avg_pct`, `cpu_server_avg_pct` — цена за Мбит/с (сравнивайте
  CPU на одинаковом goodput, а не абсолютные проценты);
- `p50_time_s`, `p95_time_s` — хвосты задержки;
- `api_rtt_ms`, `api_rtt_max_ms` — RTT на конец прогона и максимум по
  собранным замерам (второе заполняется только при работающем `collect.py`).

Ожидаемая картина на плохой сети: QUIC не страдает от head-of-line
blocking одного TCP-канала за счёт отдельных stream'ов; TCP на loopback
может быть быстрее по голому goodput из-за меньшего overhead, но на
RTT/потерях и при нескольких потоках деградирует. Handshake — отдельная
метрика: QUIC делает TLS 1.3 + challenge, TCP — X25519 + key confirmation,
поэтому сравнивайте измеренные значения, а не предполагаемые. Если цифры
противоречат этому — сначала проверьте `integrity`, `failed`, `api_errors` и
не сработал ли многоканальный дефект TCP.

## Сбор метрик вручную (`collect.py`)

`run.sh` запускает `collect.py` автоматически (`--no-collect` отключает).
Отдельный запуск нужен, если стенд поднят вручную или вы хотите свой
интервал/период.

```bash
# 30 секунд, API TCP-клиента из run.sh, JSONL + CSV + сводка
python3 bench/collect.py \
  --api 127.0.0.1:19999 \
  --interval 0.5 --duration 30 \
  --out bench/results/manual/tcp-metrics.jsonl \
  --csv bench/results/manual/tcp-metrics.csv \
  --summary-json bench/results/manual/tcp-summary.json \
  --pid client=<PID> --pid server=<PID>

# один замер
python3 bench/collect.py --once --api 127.0.0.1:19995 --out /tmp/quic.jsonl

# файл из run.sh: name<TAB>pid<TAB>starttime
python3 bench/collect.py --api 127.0.0.1:19995 --duration 60 \
  --out /tmp/quic.jsonl --pids-file bench/results/<...>/run/pids.tsv
```

По умолчанию `--api 127.0.0.1:9999` — это порт боевого клиента. Если он
занят systemd-юнитом, используйте API стенда (`19999`/`19995`) или
остановите боевой клиент сами; `collect.py` только читает HTTP, но не
должен случайно смешивать метрики разных процессов.

Поля JSONL/CSV:

- `up`, `down` — сырые значения API; `up_is_cumulative`/`down_is_cumulative`
  объясняют, можно ли их суммировать;
- `api_up_mbps_est`, `api_down_mbps_est` — оценка по окну/дельте, см. выше;
- `rtt_ms` — 0 до трафика/пинга; фильтруйте `rtt_ms > 0` при анализе;
- `channels`, `streams`, `errors` — состояние клиента;
- `proc_<label>_cpu_pct`, `proc_<label>_rss_kb` — CPU/RSS процесса;
- `ok`, `error` — удался ли опрос API.

Примеры анализа:

```bash
# только ненулевые RTT
jq -c 'select(.rtt_ms > 0)' bench/results/<...>/quic/metrics.jsonl | head

# средний CPU клиента за прогон
jq -s '[.[].procs.client.cpu_pct // empty] | add/length' \
  bench/results/<...>/tcp/metrics.jsonl

# сводка
column -s, -t < bench/results/<...>/summary.csv
```

## Baseline: Hysteria2 / Shadowsocks / Xray

Скрипты `bench/` **не устанавливают и не запускают** baseline. Если Hysteria2,
Shadowsocks, Xray или sing-box уже установлены и настроены — используйте их
существующий SOCKS5-порт. Ничего в их конфигах не меняйте.

Сначала проверьте, что вообще есть (только чтение):

```bash
for c in hysteria hysteria2 sing-box xray sslocal ss-local ss-server; do
  command -v "$c" 2>/dev/null && "$c" version 2>/dev/null | head -1
done
ss -ltnp 2>/dev/null | grep -E ':(1086|1087|1088|2080|2081)\b' || true
systemctl --user list-units --type=service --no-pager 2>/dev/null | grep -Ei 'hysteria|xray|sing|shadow' || true
```

Что искать в уже готовом конфиге (не создавайте новый):

- **Hysteria2**: клиентский YAML, секция `socks5: { listen: 127.0.0.1:1086 }`.
  Запуск — `hysteria client -c <существующий.yaml>` (или уже запущенный
  systemd-юнит).
- **Xray**: inbound с `"protocol": "socks"` и `"port": 1086` в существующем
  `config.json`; запуск — `xray run -c <существующий.json>`.
- **Shadowsocks**: `sslocal`/`ss-local` с `-b 127.0.0.1:1086` и параметрами
  сервера; если процесс уже запущен, просто узнайте порт через `ss`.
- **sing-box**: inbound `type: socks`, `listen: 127.0.0.1`, `listen_port`.

Проверка, что SOCKS baseline жив (запрос пойдёт через него):

```bash
curl --noproxy '' --socks5-hostname 127.0.0.1:1086 \
  -o /dev/null -w 'http=%{http_code} bytes=%{size_download} time=%{time_total} speed=%{speed_download}\n' \
  http://<URL-доступный-из-baseline>/payload.bin
```

### Как честно сравнивать с baseline

1. **Один и тот же upstream URL.** Для локального baseline это может быть
   `http://127.0.0.1:18080/payload.bin`, но только если baseline-сервер
   работает на этой же машине. Для удалённого Hysteria2/Xray `127.0.0.1`
   указывает на loopback *сервера*, а не вашего клиента — используйте
   внешний URL, доступный и baseline-серверу, и локальному Lifeless-серверу.
2. **Одинаковая нагрузка.** Тот же размер файла, `duration`, число
   параллельных curl и (если задан) `--limit-rate`. Запускайте по очереди,
   не одновременно.
3. **Одинаковая сеть.** Если baseline-сервер удалённый, netem на локальном
   `lo` не моделирует его путь. Либо поднимите baseline-сервер локально на
   отдельном loopback-адресе/порту и добавьте его порт в `netem.sh
   --ports`, либо используйте реальный WAN и не применяйте локальный netem.
   Сравнение «локальный Lifeless под netem» с «удалённый Hysteria2 без
   netem» недействительно.
4. **CPU baseline** снимайте тем же способом: PID из `ss -ltnp`/systemd,
   затем `/proc/<pid>/stat` (можно адаптировать `collect.py` или
   использовать `pidstat`, если он уже установлен). Не устанавливайте
   пакеты ради этого.
5. **Что именно сравниваете.** Hysteria2 — QUIC-транспорт; Xray/Shadowsocks
   в типовой конфигурации — TCP. Сравнивайте их с соответствующим режимом
   Lifeless и явно указывайте это в отчёте.

Простейший baseline-нагрузчик без `run.sh` (один поток, 30 секунд):

```bash
URL=http://<upstream>/payload.bin
end=$(( $(date +%s) + 30 ))
while (( $(date +%s) < end )); do
  curl --noproxy '' --socks5-hostname 127.0.0.1:1086 \
    -o /dev/null -w '%{http_code}\t%{size_download}\t%{time_total}\t%{speed_download}\n' \
    "$URL"
done
```

Для параллельного варианта запустите несколько таких циклов в фоне и
считайте `sum(size_download)*8 / wall_time`, как в `summary.csv`.

## Ручной стенд без `run.sh`

Если нужен полный контроль, поднимите компоненты вручную. Порты взяты из
дефолтов `run.sh`; можно заменить на `1080/9999`, если они свободны.

```bash
# 1. upstream
mkdir -p /tmp/lifeless-bench/www
dd if=/dev/urandom of=/tmp/lifeless-bench/www/payload.bin bs=1M count=8 status=none
python3 -m http.server 18080 --bind 127.0.0.1 --directory /tmp/lifeless-bench/www

# 2. TCP-сервер и клиент (терминал 2, 3)
RUST_LOG=warn ./target/release/lifeless serve -c test/server.conf
RUST_LOG=warn ./target/release/lifeless connect -c test/client.conf \
  --socks 127.0.0.1:11080 --api 127.0.0.1:19999

# 3. проверка и метрики
./target/release/lifeless check -c test/client.conf
curl --noproxy '' --socks5-hostname 127.0.0.1:11080 \
  -o /dev/null -w '%{http_code} %{size_download} %{time_total} %{speed_download}\n' \
  http://127.0.0.1:18080/payload.bin
python3 bench/collect.py --api 127.0.0.1:19999 --duration 30 \
  --out /tmp/lifeless-bench/tcp.jsonl --csv /tmp/lifeless-bench/tcp.csv
```

Для QUIC (важно: адрес сервера не должен совпадать с upstream):

```bash
mkdir -p /tmp/lifeless-bench/quic
./target/release/lifeless gen --domain 127.0.0.3 --port 24444 \
  --listen 127.0.0.3 --dir /tmp/lifeless-bench/quic --quic
sed -i -E 's|^quic: .*|quic: 127.0.0.3:24444|' /tmp/lifeless-bench/quic/server.conf
RUST_LOG=warn ./target/release/lifeless serve -c /tmp/lifeless-bench/quic/server.conf
RUST_LOG=warn ./target/release/lifeless connect -c /tmp/lifeless-bench/quic/client.conf \
  --socks 127.0.0.1:11084 --api 127.0.0.1:19995
./target/release/lifeless check -c /tmp/lifeless-bench/quic/client.conf
curl --noproxy '' --socks5-hostname 127.0.0.1:11084 \
  -o /dev/null -w '%{http_code} %{size_download} %{time_total} %{speed_download}\n' \
  http://127.0.0.1:18080/payload.bin
```

## Ограничения и типичные ошибки

- **`--noproxy '*'`** полностью отключает прокси и даёт ложный успех. В
  стенде везде `--noproxy ''` для туннельных запросов; `--noproxy '*'`
  используется только для прямых health-check'ов upstream/API.
- **`test/client.conf` не содержит QUIC.** Поэтому `run.sh` генерирует
  отдельный профиль в `run/quic/`. Не перезаписывайте `test/`.
- **QUIC-сервер на `127.0.0.1` вместе с upstream** приведёт к обходу
  туннеля (`should_tunnel`). В стенде используется `127.0.0.3`.
- **RTT = 0** в первые секунды — нормально: в TCP PING раз в 10 с, в QUIC
  нужно открыть stream. `run.sh` делает warmup до сбора метрик, но на
  loopback значение всё равно может округлиться до 0.
- **`up` в TCP** нельзя суммировать: это окно ~500 мс, а не счётчик.
- **netem** меняет весь root qdisc интерфейса, хотя фильтры задевают только
  порты. Фильтры `u32` в `netem.sh` рассчитаны на IPv4; стенд использует
  IPv4-loopback. Не применяйте на общем хосте; после теста проверьте
  `./bench/netem.sh show`.
- **Результаты зависят от машины**: CPU, loopback, версия ядра, компилятор,
  фоновые процессы. Для сравнения протоколов важны относительные цифры в
  одинаковых условиях, а не абсолютные Мбит/с.
- **Потери в API не видны напрямую.** Смотрите `failed`, `api_errors`,
  `curl-errors.log`, а также `ss -ti` для TCP-ретрансмиссий, если он есть.
- **QUIC-метрики не включают UDP-релей**, потому что его нет: внутри
  stream'ов идут только TCP-байты.

## Команды, которые нужно запускать руками

```bash
cargo build --release
./bench/netem.sh show

# без эмуляции
./bench/run.sh --mode both --duration 20 --parallel 1 --limit-rate 3M

# с RTT/потерями
sudo ./bench/netem.sh apply --rtt 100 --loss 1 --ports 4433,24444 --yes
./bench/run.sh --mode both --duration 30 --parallel 1 --limit-rate 3M
sudo ./bench/netem.sh del --yes

# отдельный сбор метрик, если стенд уже поднят
python3 bench/collect.py --api 127.0.0.1:19999 --interval 0.5 --duration 30 \
  --out /tmp/lifeless-bench/tcp.jsonl --csv /tmp/lifeless-bench/tcp.csv

# только smoke QUIC без нагрузки
./bench/run.sh --mode quic --duration 0 --no-collect
```
