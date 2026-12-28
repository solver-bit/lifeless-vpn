#!/usr/bin/env bash
# Локальный воспроизводимый стенд для TCP- и QUIC-режимов Lifeless.
#
# Что делает:
#   1. поднимает HTTP-upstream на 127.0.0.1:18080;
#   2. поднимает `lifeless serve` по test/server.conf (TCP 127.0.0.2:4433);
#   3. генерирует отдельный QUIC-профиль в каталоге результатов и поднимает
#      для него второй `lifeless serve` (TCP+UDP 127.0.0.3:24444);
#   4. поднимает два `lifeless connect` с разными SOCKS/API-портами;
#   5. измеряет рукопожатие через `lifeless check`, гоняет curl через SOCKS с
#      `--noproxy ''`, проверяет sha256 скачанного файла;
#   6. при желании параллельно собирает метрики API и CPU через collect.py;
#   7. пишет summary.csv/summary.jsonl и завершает ТОЛЬКО свои процессы.
#
# Скрипт не вызывает pkill и не трогает чужие процессы. Каждый PID хранится
# вместе с starttime из /proc, чтобы не убить процесс после переиспользования PID.
#
# Пример:
#   ./bench/run.sh --mode both --duration 30 --parallel 1 --limit-rate 3M
#   ./bench/run.sh --mode quic --duration 0 --no-collect   # только smoke
#
# Перед запуском при необходимости примените задержку/потери:
#   sudo ./bench/netem.sh apply --rtt 100 --loss 1 --ports 4433,24444 --yes

set -Eeuo pipefail
umask 077

BENCH_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
ROOT_DIR=$(cd -- "$BENCH_DIR/.." && pwd -P)
BIN=${LIFELESS_BIN:-"$ROOT_DIR/target/release/lifeless"}
TEST_SERVER="$ROOT_DIR/test/server.conf"
TEST_CLIENT="$ROOT_DIR/test/client.conf"

MODE=both
DURATION=20
PARALLEL=1
PAYLOAD_MIB=8
LIMIT_RATE=3M
HANDSHAKE_RUNS=3
UPSTREAM_PORT=18080
TCP_SOCKS_PORT=11080
TCP_API_PORT=19999
QUIC_SOCKS_PORT=11084
QUIC_API_PORT=19995
QUIC_PORT=24444
# Важно: QUIC-сервер не должен делить IP с upstream (127.0.0.1), иначе
# client::should_tunnel обходит туннель для адреса самого сервера.
QUIC_HOST=127.0.0.3
COLLECT=1
COLLECT_INTERVAL=0.5
RUST_LOG_LEVEL=${BENCH_RUST_LOG:-info}
OUTDIR=""

CURL_FMT=$'%{http_code}\t%{size_download}\t%{time_namelookup}\t%{time_connect}\t%{time_starttransfer}\t%{time_total}\t%{speed_download}\t%{num_connects}\t%{url_effective}'

WORKER_PIDS=()
LAST_PID=""
PID_FILE=""
RESULT_DIR=""
RUN_DIR=""
LOG_DIR=""
WWW_DIR=""
CLEANED=0

die() {
    echo "❌ $*" >&2
    exit 1
}

warn() {
    echo "⚠️  $*" >&2
}

info() {
    echo "▶ $*"
}

usage() {
    cat <<EOF
Использование: $0 [опции]

  --mode tcp|quic|both     какие транспорты мерить (по умолчанию both)
  --duration SEC           длительность нагрузки на каждый транспорт (20; 0 = без нагрузки)
  --parallel N             параллельных curl-воркеров (1)
  --payload-mib N          размер файла для скачивания, MiB (8)
  --limit-rate RATE        ограничение curl на воркер, например 3M (3M; 0 = без лимита)
  --handshake-runs N       сколько раз запускать \`lifeless check\` (3)
  --upstream-port PORT     HTTP-upstream (18080)
  --tcp-socks PORT         SOCKS5 TCP-клиента (11080)
  --tcp-api PORT           API TCP-клиента (19999)
  --quic-socks PORT        SOCKS5 QUIC-клиента (11084)
  --quic-api PORT          API QUIC-клиента (19995)
  --quic-port PORT         TCP+UDP порт временного QUIC-сервера (24444)
  --collect-interval SEC   интервал collect.py (0.5)
  --no-collect             не запускать collect.py
  --rust-log LEVEL         RUST_LOG для serve/connect (info; для бенча лучше warn)
  --outdir DIR             каталог результатов (по умолчанию bench/results/<время>-<mode>)
  -h, --help               эта справка

Порты проверяются до старта. По умолчанию стенд использует отдельные порты
(11080/19999, 11084/19995, upstream 18080), чтобы не пересечься с боевым
systemd user unit на 1080/9999. Конфиги test/ не изменяются: QUIC-профиль
генерируется заново в каталоге результатов (это тестовые секреты, не
публикуйте results/).

Перед запуском:
  cargo build --release
  sudo $BENCH_DIR/netem.sh show
EOF
}

require_cmd() {
    command -v "$1" >/dev/null 2>&1 || die "не найдена команда $1"
}

validate_uint() {
    local value=$1 name=$2 min=$3
    [[ $value =~ ^[0-9]+$ ]] || die "$name: нужно целое число, получено «$value»"
    ((value >= min)) || die "$name: должно быть >= $min"
}

validate_float() {
    local value=$1 name=$2
    [[ $value =~ ^[0-9]+([.][0-9]+)?$ ]] || die "$name: нужно число, получено «$value»"
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --mode) MODE=${2:?--mode требует значение}; shift 2 ;;
        --duration) DURATION=${2:?--duration требует значение}; shift 2 ;;
        --parallel) PARALLEL=${2:?--parallel требует значение}; shift 2 ;;
        --payload-mib) PAYLOAD_MIB=${2:?--payload-mib требует значение}; shift 2 ;;
        --limit-rate) LIMIT_RATE=${2:?--limit-rate требует значение}; shift 2 ;;
        --handshake-runs) HANDSHAKE_RUNS=${2:?--handshake-runs требует значение}; shift 2 ;;
        --upstream-port) UPSTREAM_PORT=${2:?--upstream-port требует значение}; shift 2 ;;
        --tcp-socks) TCP_SOCKS_PORT=${2:?--tcp-socks требует значение}; shift 2 ;;
        --tcp-api) TCP_API_PORT=${2:?--tcp-api требует значение}; shift 2 ;;
        --quic-socks) QUIC_SOCKS_PORT=${2:?--quic-socks требует значение}; shift 2 ;;
        --quic-api) QUIC_API_PORT=${2:?--quic-api требует значение}; shift 2 ;;
        --quic-port) QUIC_PORT=${2:?--quic-port требует значение}; shift 2 ;;
        --collect-interval) COLLECT_INTERVAL=${2:?--collect-interval требует значение}; shift 2 ;;
        --no-collect) COLLECT=0; shift ;;
        --rust-log) RUST_LOG_LEVEL=${2:?--rust-log требует значение}; shift 2 ;;
        --outdir) OUTDIR=${2:?--outdir требует значение}; shift 2 ;;
        -h|--help) usage; exit 0 ;;
        *) die "неизвестная опция: $1 (см. --help)" ;;
    esac
done

case "$MODE" in
    tcp|quic|both) ;;
    *) die "--mode: ожидается tcp, quic или both" ;;
esac
validate_uint "$DURATION" "--duration" 0
validate_uint "$PARALLEL" "--parallel" 1
validate_uint "$PAYLOAD_MIB" "--payload-mib" 1
validate_uint "$HANDSHAKE_RUNS" "--handshake-runs" 1
if [[ -n $LIMIT_RATE ]]; then
    [[ $LIMIT_RATE =~ ^[0-9]+([.][0-9]+)?[kKmMgG]?$ ]] ||
        die "--limit-rate: ожидается число с необязательным суффиксом k/M/G, например 3M"
fi
validate_uint "$UPSTREAM_PORT" "--upstream-port" 1
validate_uint "$TCP_SOCKS_PORT" "--tcp-socks" 1
validate_uint "$TCP_API_PORT" "--tcp-api" 1
validate_uint "$QUIC_SOCKS_PORT" "--quic-socks" 1
validate_uint "$QUIC_API_PORT" "--quic-api" 1
validate_uint "$QUIC_PORT" "--quic-port" 1
validate_float "$COLLECT_INTERVAL" "--collect-interval"
(( $(awk -v v="$COLLECT_INTERVAL" 'BEGIN { print (v > 0) ? 1 : 0 }') )) ||
    die "--collect-interval должен быть > 0"
for p in "$UPSTREAM_PORT" "$TCP_SOCKS_PORT" "$TCP_API_PORT" "$QUIC_SOCKS_PORT" "$QUIC_API_PORT" "$QUIC_PORT"; do
    ((p <= 65535)) || die "порт $p вне диапазона 1..65535"
done

[[ -x $BIN ]] || die "нет исполняемого бинарника $BIN; сначала: cargo build --release"
[[ -r $TEST_SERVER ]] || die "нет $TEST_SERVER"
[[ -r $TEST_CLIENT ]] || die "нет $TEST_CLIENT"
for cmd in curl python3 ss sha256sum awk sed; do
    require_cmd "$cmd"
done

# Адрес TCP-сервера берём из test/server.conf, чтобы не разъезжаться с тестом.
TCP_LISTEN=$(awk '/^[[:space:]]*listen:/{sub(/^[[:space:]]*listen:[[:space:]]*/, ""); gsub(/[[:space:]]/, ""); print; exit}' "$TEST_SERVER")
[[ $TCP_LISTEN =~ ^[^:]+:[0-9]+$ ]] || die "не смог разобрать listen в $TEST_SERVER: «$TCP_LISTEN»"
TCP_PORT=${TCP_LISTEN##*:}
validate_uint "$TCP_PORT" "listen из server.conf" 1

tcp_busy() {
    ss -H -ltn "sport = :$1" 2>/dev/null | grep -q .
}

udp_busy() {
    ss -H -lun "sport = :$1" 2>/dev/null | grep -q .
}

ensure_free_tcp() {
    local port=$1 label=$2
    if tcp_busy "$port"; then
        echo "Занятый TCP-порт $port ($label):" >&2
        ss -H -ltnp "sport = :$port" >&2 2>/dev/null || true
        die "освободите порт или задайте другой через опцию"
    fi
}

ensure_free_udp() {
    local port=$1 label=$2
    if udp_busy "$port"; then
        echo "Занятый UDP-порт $port ($label):" >&2
        ss -H -lunp "sport = :$port" >&2 2>/dev/null || true
        die "освободите порт или задайте другой через опцию"
    fi
}

# Проверяем и занятость, и случайные дубликаты портов между сервисами.
declare -a TCP_PORTS=("$UPSTREAM_PORT")
declare -a UDP_PORTS=()
[[ $MODE == tcp || $MODE == both ]] && TCP_PORTS+=("$TCP_SOCKS_PORT" "$TCP_API_PORT")
[[ $MODE == quic || $MODE == both ]] && TCP_PORTS+=("$QUIC_SOCKS_PORT" "$QUIC_API_PORT" "$QUIC_PORT")
[[ $MODE == tcp || $MODE == both ]] && TCP_PORTS+=("$TCP_PORT")
[[ $MODE == quic || $MODE == both ]] && UDP_PORTS+=("$QUIC_PORT")

dup_tcp=$(printf '%s\n' "${TCP_PORTS[@]}" | sort -n | uniq -d | head -n 1)
[[ -z $dup_tcp ]] || die "TCP-порт $dup_tcp используется несколькими сервисами стенда"
dup_udp=$(printf '%s\n' "${UDP_PORTS[@]}" | sort -n | uniq -d | head -n 1)
[[ -z $dup_udp ]] || die "UDP-порт $dup_udp используется несколькими сервисами стенда"

for p in "${TCP_PORTS[@]}"; do
    ensure_free_tcp "$p" "стенд"
done
for p in "${UDP_PORTS[@]}"; do
    ensure_free_udp "$p" "QUIC"
done

STAMP=$(date +%Y%m%d-%H%M%S)
if [[ -z $OUTDIR ]]; then
    OUTDIR="$BENCH_DIR/results/$STAMP-$MODE"
fi
mkdir -p "$OUTDIR"
RESULT_DIR=$(cd -- "$OUTDIR" && pwd -P)
chmod 700 "$RESULT_DIR" 2>/dev/null || true
RUN_DIR="$RESULT_DIR/run"
if [[ -d $RUN_DIR ]] && [[ -n $(find "$RUN_DIR" -mindepth 1 -maxdepth 1 -print -quit 2>/dev/null) ]]; then
    die "$RUN_DIR уже не пуст; выберите новый --outdir, чтобы не перезаписать результаты"
fi
LOG_DIR="$RUN_DIR/logs"
WWW_DIR="$RUN_DIR/www"
PID_FILE="$RUN_DIR/pids.tsv"
mkdir -p "$LOG_DIR" "$WWW_DIR"
: >"$PID_FILE"

{
    echo "started_at=$(date -Is)"
    echo "mode=$MODE"
    echo "duration=$DURATION"
    echo "parallel=$PARALLEL"
    echo "payload_mib=$PAYLOAD_MIB"
    echo "limit_rate=${LIMIT_RATE:-none}"
    echo "handshake_runs=$HANDSHAKE_RUNS"
    echo "tcp_server=$TCP_LISTEN"
    echo "quic_server=$QUIC_HOST:$QUIC_PORT"
    echo "upstream=127.0.0.1:$UPSTREAM_PORT"
    echo "tcp_socks=127.0.0.1:$TCP_SOCKS_PORT"
    echo "tcp_api=127.0.0.1:$TCP_API_PORT"
    echo "quic_socks=127.0.0.1:$QUIC_SOCKS_PORT"
    echo "quic_api=127.0.0.1:$QUIC_API_PORT"
    echo "binary=$BIN"
    echo "binary_sha256=$(sha256sum "$BIN" | awk '{print $1}')"
    echo "kernel=$(uname -r)"
    echo "nproc=$(nproc)"
} >"$RESULT_DIR/manifest.txt"

show_log() {
    local name=$1 lines=${2:-40} log="$LOG_DIR/$1.log"
    if [[ -f $log ]]; then
        echo "--- последние $lines строк $log ---" >&2
        tail -n "$lines" "$log" >&2 || true
    fi
}

proc_starttime() {
    local pid=$1
    [[ -r /proc/$pid/stat ]] || return 1
    awk '{ sub(/^.*\) /, ""); print $20 }' "/proc/$pid/stat"
}

start_proc() {
    local name=$1 log=$2
    shift 2
    LAST_PID=""
    "$@" >>"$log" 2>&1 &
    local pid=$!
    local st
    if ! st=$(proc_starttime "$pid"); then
        die "не удалось прочитать starttime для $name (pid $pid)"
    fi
    printf '%s\t%s\t%s\n' "$name" "$pid" "$st" >>"$PID_FILE"
    LAST_PID=$pid
}

pid_of() {
    awk -F'\t' -v n="$1" '$1==n{print $2; exit}' "$PID_FILE"
}

starttime_of() {
    awk -F'\t' -v n="$1" '$1==n{print $3; exit}' "$PID_FILE"
}

stop_pid_checked() {
    local name=$1 pid=$2 expected=$3
    [[ -n $pid ]] || return 0
    if ! kill -0 "$pid" 2>/dev/null; then
        wait "$pid" 2>/dev/null || true
        return 0
    fi
    local current
    current=$(proc_starttime "$pid" 2>/dev/null || true)
    if [[ -n $current && -n $expected && $current != "$expected" ]]; then
        warn "$name: PID $pid уже принадлежит другому процессу (starttime изменился); не трогаю"
        return 0
    fi
    kill -TERM "$pid" 2>/dev/null || true
    local i
    for ((i = 0; i < 50; i++)); do
        if ! kill -0 "$pid" 2>/dev/null; then
            wait "$pid" 2>/dev/null || true
            return 0
        fi
        sleep 0.1
    done
    current=$(proc_starttime "$pid" 2>/dev/null || true)
    if [[ -n $current && -n $expected && $current == "$expected" ]]; then
        warn "$name (pid $pid) не завершился по TERM, отправляю KILL"
        kill -KILL "$pid" 2>/dev/null || true
    fi
    wait "$pid" 2>/dev/null || true
}

stop_named() {
    local name=$1
    local pid st
    pid=$(pid_of "$name")
    st=$(starttime_of "$name")
    [[ -n $pid ]] || return 0
    stop_pid_checked "$name" "$pid" "$st"
}

cleanup() {
    local rc=$?
    [[ $CLEANED -eq 1 ]] && return 0
    CLEANED=1
    trap - EXIT INT TERM
    if ((${#WORKER_PIDS[@]})); then
        local entry pid st current
        for entry in "${WORKER_PIDS[@]}"; do
            pid=${entry%%:*}
            st=${entry#*:}
            current=$(proc_starttime "$pid" 2>/dev/null || true)
            if [[ -n $st && $current == "$st" ]]; then
                kill -TERM "$pid" 2>/dev/null || true
            fi
        done
        sleep 0.2
        for entry in "${WORKER_PIDS[@]}"; do
            pid=${entry%%:*}
            st=${entry#*:}
            current=$(proc_starttime "$pid" 2>/dev/null || true)
            if [[ -n $st && $current == "$st" ]]; then
                kill -KILL "$pid" 2>/dev/null || true
            fi
            wait "$pid" 2>/dev/null || true
        done
    fi
    if [[ -n $PID_FILE && -f $PID_FILE ]]; then
        local -a lines=()
        mapfile -t lines <"$PID_FILE"
        local i name pid st
        for ((i = ${#lines[@]} - 1; i >= 0; i--)); do
            [[ -n ${lines[$i]:-} ]] || continue
            IFS=$'\t' read -r name pid st <<<"${lines[$i]}"
            stop_pid_checked "$name" "$pid" "$st"
        done
    fi
    exit "$rc"
}

trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

wait_tcp_listen() {
    local port=$1 timeout=${2:-15} i
    for ((i = 0; i < timeout * 10; i++)); do
        if tcp_busy "$port"; then
            return 0
        fi
        sleep 0.1
    done
    return 1
}

wait_udp_listen() {
    local port=$1 timeout=${2:-15} i
    for ((i = 0; i < timeout * 10; i++)); do
        if udp_busy "$port"; then
            return 0
        fi
        sleep 0.1
    done
    return 1
}

api_channels() {
    local port=$1 body
    body=$(curl --noproxy '*' -fsS --max-time 2 "http://127.0.0.1:$port/" 2>/dev/null) || return 1
    printf '%s' "$body" | python3 -c 'import json,sys; print(int(json.load(sys.stdin).get("channels", 0)))' 2>/dev/null
}

wait_client_ready() {
    local api_port=$1 name=$2 timeout=${3:-25} i ch
    for ((i = 0; i < timeout * 5; i++)); do
        if ! kill -0 "$(pid_of "$name")" 2>/dev/null; then
            show_log "$name" 50
            return 1
        fi
        if ch=$(api_channels "$api_port") && ((ch > 0)); then
            return 0
        fi
        sleep 0.2
    done
    show_log "$name" 50
    return 1
}

generate_quic_config() {
    local dir=$1
    info "генерирую временный QUIC-профиль в $dir"
    if ! "$BIN" gen --domain "$QUIC_HOST" --port "$QUIC_PORT" --listen "$QUIC_HOST" \
        --dir "$dir" --quic >>"$LOG_DIR/gen-quic.log" 2>&1; then
        show_log gen-quic 60
        die "lifeless gen --quic завершился ошибкой"
    fi
    # gen всегда пишет QUIC на 0.0.0.0; для стенда ограничиваем loopback-адресом.
    sed -i -E "s|^quic: .*|quic: ${QUIC_HOST}:${QUIC_PORT}|" "$dir/server.conf"
    grep -q "^quic: ${QUIC_HOST}:${QUIC_PORT}$" "$dir/server.conf" ||
        die "не удалось поправить quic: в сгенерированном server.conf"
}

prepare_payload() {
    info "готовлю upstream-файлы ($PAYLOAD_MIB MiB)"
    dd if=/dev/urandom of="$WWW_DIR/payload.bin" bs=1M count="$PAYLOAD_MIB" status=none
    printf 'lifeless bench hello\n' >"$WWW_DIR/hello.txt"
    sha256sum "$WWW_DIR/payload.bin" | awk '{print $1}' >"$RUN_DIR/payload.sha256"
}

start_upstream() {
    info "запускаю HTTP-upstream на 127.0.0.1:$UPSTREAM_PORT"
    start_proc upstream "$LOG_DIR/upstream.log" \
        python3 -m http.server "$UPSTREAM_PORT" --bind 127.0.0.1 --directory "$WWW_DIR"
    wait_tcp_listen "$UPSTREAM_PORT" 10 || {
        show_log upstream 40
        die "upstream не занял порт $UPSTREAM_PORT"
    }
    curl --noproxy '*' -fsS --max-time 3 "http://127.0.0.1:$UPSTREAM_PORT/hello.txt" >/dev/null ||
        die "upstream не отвечает на 127.0.0.1:$UPSTREAM_PORT"
}

start_tcp_stack() {
    info "запускаю TCP-сервер: $TEST_SERVER"
    start_proc tcp-server "$LOG_DIR/tcp-server.log" \
        env RUST_LOG="$RUST_LOG_LEVEL" "$BIN" serve -c "$TEST_SERVER"
    wait_tcp_listen "$TCP_PORT" 15 || {
        show_log tcp-server 60
        die "TCP-сервер не слушает порт $TCP_PORT"
    }
    info "запускаю TCP-клиент: SOCKS 127.0.0.1:$TCP_SOCKS_PORT, API 127.0.0.1:$TCP_API_PORT"
    start_proc tcp-client "$LOG_DIR/tcp-client.log" \
        env RUST_LOG="$RUST_LOG_LEVEL" "$BIN" connect -c "$TEST_CLIENT" \
        --socks "127.0.0.1:$TCP_SOCKS_PORT" --api "127.0.0.1:$TCP_API_PORT"
    wait_tcp_listen "$TCP_SOCKS_PORT" 15 || {
        show_log tcp-client 60
        die "TCP-клиент не занял SOCKS-порт $TCP_SOCKS_PORT"
    }
    wait_client_ready "$TCP_API_PORT" tcp-client 25 || die "TCP-клиент не установил канал"
}

start_quic_stack() {
    local qdir="$RUN_DIR/quic"
    generate_quic_config "$qdir"
    info "запускаю QUIC-сервер: $QUIC_HOST:$QUIC_PORT (TCP+UDP)"
    start_proc quic-server "$LOG_DIR/quic-server.log" \
        env RUST_LOG="$RUST_LOG_LEVEL" "$BIN" serve -c "$qdir/server.conf"
    wait_tcp_listen "$QUIC_PORT" 15 || {
        show_log quic-server 60
        die "QUIC-сервер не слушает TCP-порт $QUIC_PORT"
    }
    wait_udp_listen "$QUIC_PORT" 15 || {
        show_log quic-server 60
        die "QUIC-сервер не слушает UDP-порт $QUIC_PORT"
    }
    info "запускаю QUIC-клиент: SOCKS 127.0.0.1:$QUIC_SOCKS_PORT, API 127.0.0.1:$QUIC_API_PORT"
    start_proc quic-client "$LOG_DIR/quic-client.log" \
        env RUST_LOG="$RUST_LOG_LEVEL" "$BIN" connect -c "$qdir/client.conf" \
        --socks "127.0.0.1:$QUIC_SOCKS_PORT" --api "127.0.0.1:$QUIC_API_PORT"
    wait_tcp_listen "$QUIC_SOCKS_PORT" 20 || {
        show_log quic-client 60
        die "QUIC-клиент не занял SOCKS-порт $QUIC_SOCKS_PORT"
    }
    wait_client_ready "$QUIC_API_PORT" quic-client 30 || die "QUIC-клиент не установил канал"
}

measure_handshake() {
    local label=$1 config=$2 dir=$3
    local log="$dir/handshake.log"
    : >"$log"
    printf '%s\n' "$HANDSHAKE_RUNS" >"$dir/handshake-runs.txt"
    local failures=0 i
    for ((i = 1; i <= HANDSHAKE_RUNS; i++)); do
        if ! "$BIN" check -c "$config" >>"$log" 2>&1; then
            failures=$((failures + 1))
            warn "[$label] lifeless check не прошёл (попытка $i из $HANDSHAKE_RUNS); см. $log"
        fi
    done
    printf '%s\n' "$failures" >"$dir/handshake-failures.txt"
    local vals
    vals=$(grep -oE '[0-9]+ мс' "$log" | awk '{print $1}' || true)
    if [[ -z $vals ]]; then
        warn "в выводе check для $label нет времени рукопожатия (ошибок: $failures/$HANDSHAKE_RUNS)"
        printf ''
        return 0
    fi
    python3 -c 'import statistics,sys; v=[int(x) for x in sys.stdin.read().split() if x]; print(round(statistics.median(v)))' <<<"$vals"
}

curl_tunnel() {
    local socks_port=$1 url=$2
    shift 2
    local rate_args=()
    [[ -n $LIMIT_RATE ]] && rate_args=(--limit-rate "$LIMIT_RATE")
    curl --noproxy '' --socks5-hostname "127.0.0.1:$socks_port" \
        --connect-timeout 15 --max-time 300 --retry 2 --retry-delay 1 \
        --retry-connrefused -sS "${rate_args[@]}" "$@" "$url"
}

run_target() {
    local label=$1 transport=$2 socks_port=$3 api_port=$4 config=$5
    local client_name=$6 server_name=$7
    local dir="$RESULT_DIR/$label"
    mkdir -p "$dir"
    WORKER_PIDS=()

    local handshake=""
    if [[ -n $config ]]; then
        info "[$label] измеряю рукопожатие ($HANDSHAKE_RUNS x lifeless check)"
        handshake=$(measure_handshake "$label" "$config" "$dir")
        [[ -n $handshake ]] && echo "   median handshake: ${handshake} мс" || true
    fi

    info "[$label] warmup через SOCKS 127.0.0.1:$socks_port"
    if ! curl_tunnel "$socks_port" "http://127.0.0.1:$UPSTREAM_PORT/hello.txt" \
        -o /dev/null -w "$CURL_FMT" >"$dir/warmup.tsv" 2>"$dir/warmup.err"; then
        cat "$dir/warmup.err" >&2 || true
        die "[$label] warmup не прошёл через SOCKS"
    fi

    info "[$label] проверяю целостность: скачиваю payload.bin"
    local dl="$dir/payload-download.bin" integrity=bad
    if curl_tunnel "$socks_port" "http://127.0.0.1:$UPSTREAM_PORT/payload.bin" \
        -o "$dl" -w "$CURL_FMT" >"$dir/single.tsv" 2>"$dir/single.err"; then
        local got want
        got=$(sha256sum "$dl" | awk '{print $1}')
        want=$(cat "$RUN_DIR/payload.sha256")
        if [[ $got == "$want" ]]; then
            integrity=ok
        else
            warn "[$label] sha256 не совпал: got=$got want=$want"
        fi
    else
        cat "$dir/single.err" >&2 || true
    fi
    rm -f "$dl"
    printf '%s\n' "$integrity" >"$dir/integrity.txt"
    [[ $integrity == ok ]] || die "[$label] целостность payload не подтверждена"

    local collector_name=""
    local collector_pids="$dir/collect.pids"
    if [[ $COLLECT -eq 1 && -n $api_port ]]; then
        awk -F'\t' -v c="$client_name" -v s="$server_name" '
            $1==c {print "client\t"$2"\t"$3}
            $1==s {print "server\t"$2"\t"$3}
        ' "$PID_FILE" >"$collector_pids"
        if [[ -s $collector_pids ]]; then
            collector_name="collector-$label"
            info "[$label] запускаю collect.py (API :$api_port, CPU/RSS)"
            start_proc "$collector_name" "$LOG_DIR/$collector_name.log" \
                python3 "$BENCH_DIR/collect.py" \
                --api "127.0.0.1:$api_port" --interval "$COLLECT_INTERVAL" \
                --out "$dir/metrics.jsonl" --csv "$dir/metrics.csv" \
                --summary-json "$dir/metrics-summary.json" \
                --pids-file "$collector_pids" --quiet
            sleep 0.2
            if ! kill -0 "$LAST_PID" 2>/dev/null; then
                warn "[$label] collect.py сразу завершился; смотрите $LOG_DIR/$collector_name.log"
                show_log "$collector_name" 20
                collector_name=""
            fi
        fi
    fi

    local load_start_ns=0 load_end_ns=0
    if ((DURATION > 0)); then
        info "[$label] нагрузка: ${DURATION}s, ${PARALLEL} параллельных curl, $PAYLOAD_MIB MiB"
        load_start_ns=$(date +%s%N)
        local end_ns=$(( $(date +%s%N) + DURATION * 1000000000 ))
        local w
        for ((w = 1; w <= PARALLEL; w++)); do
            local wfile="$dir/curl-w${w}.tsv"
            : >"$wfile"
            (
                trap '[[ -n ${cur_pid:-} ]] && kill "$cur_pid" 2>/dev/null; exit 143' TERM INT
                local cur_pid="" out_file rc out
                local rate_args=()
                [[ -n $LIMIT_RATE ]] && rate_args=(--limit-rate "$LIMIT_RATE")
                while (( $(date +%s%N) < end_ns )); do
                    out_file="$dir/.curl-out-$w.$$"
                    cur_pid=""
                    curl --noproxy '' --socks5-hostname "127.0.0.1:$socks_port" \
                        --connect-timeout 15 --max-time 300 -sS "${rate_args[@]}" \
                        -o /dev/null -w "$CURL_FMT" \
                        "http://127.0.0.1:$UPSTREAM_PORT/payload.bin" \
                        >"$out_file" 2>>"$dir/curl-errors.log" &
                    cur_pid=$!
                    if wait "$cur_pid"; then rc=0; else rc=$?; fi
                    out=$(cat "$out_file" 2>/dev/null || true)
                    rm -f "$out_file"
                    # Если curl не успел напечатать write-out, сохраняем
                    # строку с http_code=000, чтобы ошибка попала в failed.
                    if [[ -z $out ]]; then
                        out=$'000\t0\t0\t0\t0\t0\t0\t0\t'
                    fi
                    printf '%s\t%s\t%s\n' "$(date +%s%N)" "$rc" "$out" >>"$wfile"
                done
            ) &
            local wpid=$!
            local wstart
            wstart=$(proc_starttime "$wpid" 2>/dev/null || true)
            WORKER_PIDS+=("$wpid:$wstart")
        done
        local p
        for p in "${WORKER_PIDS[@]}"; do
            local wpid=${p%%:*}
            wait "$wpid" 2>/dev/null || true
        done
        load_end_ns=$(date +%s%N)
        if ! grep -q . "$dir"/curl-w*.tsv 2>/dev/null; then
            warn "[$label] за время нагрузки не было ни одного curl-замера"
        fi
    else
        info "[$label] нагрузка пропущена (--duration 0)"
    fi

    if [[ -n $collector_name ]]; then
        stop_named "$collector_name"
    fi
    if [[ -n $api_port ]]; then
        curl --noproxy '*' -fsS --max-time 3 "http://127.0.0.1:$api_port/" \
            >"$dir/api-final.json" 2>/dev/null || true
    fi

    python3 - "$dir" "$label" "$transport" "$handshake" "$load_start_ns" "$load_end_ns" \
        "$PARALLEL" "$DURATION" "$PAYLOAD_MIB" "$LIMIT_RATE" <<'PY'
import glob
import json
import math
import os
import sys
(directory, label, transport, handshake, load_start, load_end,
 parallel, duration, payload_mib, limit_rate) = sys.argv[1:11]
load_start = int(load_start)
load_end = int(load_end)

rows = []
for path in sorted(glob.glob(os.path.join(directory, "curl-w*.tsv"))):
    with open(path, "r", encoding="utf-8", errors="replace") as fh:
        for line in fh:
            parts = line.rstrip("\n").split("\t")
            if len(parts) < 11:
                continue
            ts, rc, http_code, size, t_namelookup, t_connect, t_starttransfer, t_total, speed, num_connects, url = parts[:11]
            try:
                row = {
                    "ts_ns": int(ts),
                    "rc": int(rc),
                    "http_code": int(http_code or 0),
                    "size": int(float(size or 0)),
                    "time_namelookup": float(t_namelookup or 0),
                    "time_connect": float(t_connect or 0),
                    "time_starttransfer": float(t_starttransfer or 0),
                    "time_total": float(t_total or 0),
                    "speed": float(speed or 0),
                    "num_connects": int(float(num_connects or 0)),
                    "url": url,
                }
            except ValueError:
                continue
            rows.append(row)

success = [r for r in rows if r["rc"] == 0 and r["http_code"] == 200]
bytes_total = sum(r["size"] for r in rows)
failed = sum(1 for r in rows if r["rc"] != 0 or r["http_code"] != 200)
elapsed = (load_end - load_start) / 1e9 if load_end > load_start else 0.0
goodput = bytes_total * 8.0 / elapsed / 1e6 if elapsed > 0 else None

def pct(values, p):
    if not values:
        return None
    values = sorted(values)
    idx = max(0, min(len(values) - 1, math.ceil(len(values) * p / 100.0) - 1))
    return values[idx]

def speed_mbps(value):
    return None if value is None else value * 8.0 / 1e6

p50_time = pct([r["time_total"] for r in success], 50)
p95_time = pct([r["time_total"] for r in success], 95)
p50_speed = pct([r["speed"] for r in success], 50)
p95_speed = pct([r["speed"] for r in success], 95)

integrity = ""
integrity_path = os.path.join(directory, "integrity.txt")
if os.path.exists(integrity_path):
    with open(integrity_path, "r", encoding="utf-8") as fh:
        integrity = fh.read().strip()

handshake_failures = None
hf_path = os.path.join(directory, "handshake-failures.txt")
if os.path.exists(hf_path):
    try:
        with open(hf_path, "r", encoding="utf-8") as fh:
            handshake_failures = int(fh.read().strip())
    except ValueError:
        handshake_failures = None

handshake_attempts = None
ha_path = os.path.join(directory, "handshake-runs.txt")
if os.path.exists(ha_path):
    try:
        with open(ha_path, "r", encoding="utf-8") as fh:
            handshake_attempts = int(fh.read().strip())
    except ValueError:
        handshake_attempts = None

api = {}
api_path = os.path.join(directory, "api-final.json")
if os.path.exists(api_path):
    try:
        with open(api_path, "r", encoding="utf-8") as fh:
            api = json.load(fh)
    except Exception:
        api = {}
if not isinstance(api, dict):
    api = {}

metrics = {}
metrics_path = os.path.join(directory, "metrics-summary.json")
if os.path.exists(metrics_path):
    try:
        with open(metrics_path, "r", encoding="utf-8") as fh:
            metrics = json.load(fh)
    except Exception:
        metrics = {}
if not isinstance(metrics, dict):
    metrics = {}

proc = metrics.get("proc", {}) if isinstance(metrics, dict) else {}
client_proc = proc.get("client", {}) if isinstance(proc, dict) else {}
server_proc = proc.get("server", {}) if isinstance(proc, dict) else {}

summary = {
    "label": label,
    "transport": transport,
    "handshake_ms": int(handshake) if handshake else None,
    "handshake_attempts": handshake_attempts,
    "handshake_failures": handshake_failures,
    "requests": len(rows),
    "success": len(success),
    "failed": failed,
    "bytes_total": bytes_total,
    "elapsed_s": round(elapsed, 3),
    "goodput_mbps": round(goodput, 3) if goodput is not None else None,
    "p50_time_s": round(p50_time, 6) if p50_time is not None else None,
    "p95_time_s": round(p95_time, 6) if p95_time is not None else None,
    "p50_speed_mbps": round(speed_mbps(p50_speed), 3) if p50_speed is not None else None,
    "p95_speed_mbps": round(speed_mbps(p95_speed), 3) if p95_speed is not None else None,
    "integrity": integrity,
    "api_channels": api.get("channels"),
    "api_rtt_ms": api.get("rtt_ms"),
    "api_rtt_max_ms": metrics.get("rtt_ms_max") if isinstance(metrics, dict) else None,
    "metrics_samples": metrics.get("samples") if isinstance(metrics, dict) else None,
    "metrics_api_errors": metrics.get("api_errors") if isinstance(metrics, dict) else None,
    "api_errors": api.get("errors"),
    "api_up_raw": api.get("up"),
    "api_down_raw": api.get("down"),
    "cpu_client_avg_pct": client_proc.get("cpu_pct_avg"),
    "cpu_client_max_pct": client_proc.get("cpu_pct_max"),
    "cpu_server_avg_pct": server_proc.get("cpu_pct_avg"),
    "cpu_server_max_pct": server_proc.get("cpu_pct_max"),
    "rss_client_max_kb": client_proc.get("rss_kb_max"),
    "rss_server_max_kb": server_proc.get("rss_kb_max"),
    "duration_target_s": int(duration),
    "parallel": int(parallel),
    "payload_mib": int(payload_mib),
    "limit_rate": limit_rate or "none",
}

with open(os.path.join(directory, "summary.json"), "w", encoding="utf-8") as fh:
    json.dump(summary, fh, ensure_ascii=False, indent=2)
    fh.write("\n")

print(f"   [{label}] requests={len(rows)} failed={failed} "
      f"bytes={bytes_total} goodput={summary['goodput_mbps'] or 'n/a'} Mbps "
      f"integrity={integrity or 'n/a'} rtt={summary['api_rtt_ms']}")
PY
}

aggregate_summaries() {
    python3 - "$RESULT_DIR" <<'PY'
import csv
import glob
import json
import os
import sys

root = sys.argv[1]
rows = []
for path in sorted(glob.glob(os.path.join(root, "*", "summary.json"))):
    try:
        with open(path, "r", encoding="utf-8") as fh:
            rows.append(json.load(fh))
    except Exception as exc:
        print(f"warning: {path}: {exc}", file=sys.stderr)

fields = [
    "label", "transport", "handshake_ms", "handshake_attempts",
    "handshake_failures", "requests", "success", "failed",
    "bytes_total", "elapsed_s", "goodput_mbps", "p50_time_s", "p95_time_s",
    "p50_speed_mbps", "p95_speed_mbps", "integrity", "api_channels",
    "api_rtt_ms", "api_rtt_max_ms", "metrics_samples", "metrics_api_errors",
    "api_errors", "api_up_raw", "api_down_raw",
    "cpu_client_avg_pct", "cpu_client_max_pct", "cpu_server_avg_pct",
    "cpu_server_max_pct", "rss_client_max_kb", "rss_server_max_kb",
    "duration_target_s", "parallel", "payload_mib", "limit_rate",
]
with open(os.path.join(root, "summary.csv"), "w", encoding="utf-8", newline="") as fh:
    writer = csv.DictWriter(fh, fieldnames=fields, extrasaction="ignore")
    writer.writeheader()
    for row in rows:
        writer.writerow(row)

with open(os.path.join(root, "summary.jsonl"), "w", encoding="utf-8") as fh:
    for row in rows:
        fh.write(json.dumps(row, ensure_ascii=False, separators=(",", ":")) + "\n")

print()
print("=== ИТОГ ===")
if not rows:
    print("нет ни одного summary.json")
else:
    print(f"{'label':10} {'handshake':>9} {'goodput':>10} {'p50':>8} {'p95':>8} "
          f"{'fail':>5} {'cpu_c':>7} {'cpu_s':>7} {'integrity':>9}")
    for row in rows:
        def show(key):
            value = row.get(key, "")
            return "" if value is None else str(value)
        print(f"{show('label'):10} "
              f"{show('handshake_ms'):>9} "
              f"{show('goodput_mbps'):>10} "
              f"{show('p50_time_s'):>8} "
              f"{show('p95_time_s'):>8} "
              f"{show('failed'):>5} "
              f"{show('cpu_client_avg_pct'):>7} "
              f"{show('cpu_server_avg_pct'):>7} "
              f"{show('integrity'):>9}")
print(f"\nCSV:  {os.path.join(root, 'summary.csv')}")
print(f"JSONL: {os.path.join(root, 'summary.jsonl')}")
PY
}

main() {
    info "результаты: $RESULT_DIR"
    prepare_payload
    start_upstream

    if [[ $MODE == tcp || $MODE == both ]]; then
        start_tcp_stack
    fi
    if [[ $MODE == quic || $MODE == both ]]; then
        start_quic_stack
    fi

    if [[ $MODE == tcp || $MODE == both ]]; then
        run_target tcp tcp "$TCP_SOCKS_PORT" "$TCP_API_PORT" "$TEST_CLIENT" tcp-client tcp-server
    fi
    if [[ $MODE == quic || $MODE == both ]]; then
        run_target quic quic "$QUIC_SOCKS_PORT" "$QUIC_API_PORT" \
            "$RUN_DIR/quic/client.conf" quic-client quic-server
    fi

    aggregate_summaries
    echo
    echo "Проверьте, что netem снят: sudo $BENCH_DIR/netem.sh show"
}

main "$@"
