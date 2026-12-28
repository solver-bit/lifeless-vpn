#!/usr/bin/env bash
# Управление задержкой/потерями для локального бенчмарка Lifeless.
#
# Скрипт НИЧЕГО не меняет без явного действия `apply` (и подтверждения).
# Задержка и потери навешиваются только на выбранные TCP/UDP-порты через
# prio + u32-фильтры, а не на весь интерфейс. Это важно для loopback: иначе
# netem замедлил бы ещё и SOCKS, локальный API и HTTP-upstream.
#
# Типовые значения:
#   RTT 20/100/300 мс, потери 0/1/5 %.
#
# Примеры:
#   sudo bench/netem.sh show
#   sudo bench/netem.sh apply --rtt 100 --loss 1 --ports 4433,24444 --yes
#   sudo bench/netem.sh del --yes
#
# ВНИМАНИЕ: скрипт предназначен только для выделенной тестовой машины.
# Он требует root (CAP_NET_ADMIN) и меняет root qdisc на указанном интерфейсе.

set -Eeuo pipefail

PROG=$(basename "$0")
DEV=lo
RTT_MS=100
LOSS_PCT=1
JITTER_MS=0
PORTS_CSV=4433,24444
ASSUME_YES=0
FORCE=0
ACTION="${1:-help}"
if [[ $# -gt 0 ]]; then
    shift
fi

die() {
    echo "❌ $*" >&2
    exit 1
}

warn() {
    echo "⚠️  $*" >&2
}

usage() {
    cat <<EOF
Использование:
  $PROG show [--dev lo]
  $PROG apply --rtt 100 --loss 1 [--ports 4433,24444] [--dev lo] [--jitter 0] [--yes]
  $PROG del [--dev lo] [--yes] [--force]

Действия:
  show    показать текущие qdisc/filter на интерфейсе (ничего не меняет)
  apply   добавить задержку и/или потери на порты (нужен root)
  del     удалить только наш qdisc (нужен root)

Параметры:
  --rtt MS       желаемый RTT в миллисекундах (задержка в каждую сторону = MS/2)
  --loss PCT     потери в процентах в каждую сторону (итог за RTT выше заявленного)
  --jitter MS    джиттер netem (по умолчанию 0)
  --ports LIST   TCP/UDP-порты через запятую (по умолчанию 4433,24444; только IPv4)
  --dev NAME     интерфейс (по умолчанию lo)
  --yes          не спрашивать подтверждение (нужно для неинтерактивного запуска)
  --force        для del: удалить root qdisc, даже если нет marker-файла

Стандартная матрица:
  RTT 20:  --rtt 20  --loss 0|1|5
  RTT 100: --rtt 100 --loss 0|1|5
  RTT 300: --rtt 300 --loss 0|1|5

Затрагивайте только те порты, которые реально использует стенд:
  TCP-сервер test/server.conf: 4433
  сгенерированный QUIC-сервер: 24444 (TCP и UDP)
EOF
}

require_root() {
    [[ $(id -u) -eq 0 ]] || die "нужен root: sudo $0 $ACTION ..."
}

require_tc() {
    command -v tc >/dev/null 2>&1 || die "не найден tc (пакет iproute2)"
    command -v ip >/dev/null 2>&1 || die "не найден ip (пакет iproute2)"
}

validate_number() {
    local value=$1 name=$2
    [[ $value =~ ^[0-9]+([.][0-9]+)?$ ]] || die "$name: ожидается число, получено «$value»"
}

check_device() {
    ip link show dev "$DEV" >/dev/null 2>&1 || die "нет интерфейса $DEV"
}

marker_path() {
    echo "/run/lifeless-bench-netem-${DEV//\//_}.state"
}

root_qdisc_line() {
    tc qdisc show dev "$DEV" | head -n 1
}

is_ours() {
    local dump
    dump=$(tc qdisc show dev "$DEV")
    grep -q 'qdisc prio 1: root' <<<"$dump" &&
        grep -q 'qdisc netem 40: parent 1:4' <<<"$dump"
}

confirm() {
    [[ $ASSUME_YES -eq 1 ]] && return 0
    if [[ -t 0 ]]; then
        echo
        read -r -p "Продолжить? Введите yes: " answer
        [[ $answer == "yes" ]] || die "отменено пользователем"
    else
        die "нет TTY для подтверждения; добавьте --yes, если действительно хотите это сделать"
    fi
}

print_warning() {
    cat >&2 <<EOF

================================ ВНИМАНИЕ ================================
Скрипт изменит root qdisc на интерфейсе «$DEV» и добавит netem:
  RTT ............. ${RTT_MS} мс (задержка ${HALF_MS} мс в каждую сторону)
  потери .......... ${LOSS_PCT} % в каждую сторону
  джиттер ......... ${JITTER_MS} мс
  порты ........... ${PORTS_CSV} (TCP и UDP)

Затрагиваются только пакеты, у которых src или dst port входит в список.
Фильтры u32 рассчитаны на IPv4. Тем не менее root qdisc на интерфейсе
заменяется на prio. Не запускайте это на общем/боевом хосте. На loopback
(lo) фильтр спасает SOCKS/API/upstream от задержки, но любые другие сервисы
на этих же портах тоже попадут под netem.

Если на машине работает боевой клиент Lifeless (systemd user unit,
Serpantinum) — остановите его или используйте отдельную тестовую машину /
network namespace. Скрипт не проверяет это автоматически.

Откат: sudo $0 del --yes
==========================================================================
EOF
}

show_state() {
    echo "Интерфейс: $DEV"
    echo
    echo "--- qdisc ---"
    tc qdisc show dev "$DEV"
    echo
    echo "--- filters ---"
    tc filter show dev "$DEV" 2>/dev/null || true
    local marker
    marker=$(marker_path)
    if [[ -f $marker ]]; then
        echo
        echo "--- marker $marker ---"
        cat "$marker" 2>/dev/null || echo "(нет доступа; запустите с sudo)"
    fi
}

do_apply() {
    require_root
    require_tc
    check_device

    validate_number "$RTT_MS" "--rtt"
    validate_number "$LOSS_PCT" "--loss"
    validate_number "$JITTER_MS" "--jitter"
    (( $(awk -v v="$RTT_MS" 'BEGIN { print (v >= 0 && v <= 10000) ? 1 : 0 }') )) ||
        die "--rtt должен быть от 0 до 10000"
    (( $(awk -v v="$LOSS_PCT" 'BEGIN { print (v >= 0 && v <= 100) ? 1 : 0 }') )) ||
        die "--loss должен быть от 0 до 100"
    (( $(awk -v v="$JITTER_MS" 'BEGIN { print (v >= 0 && v <= 10000) ? 1 : 0 }') )) ||
        die "--jitter должен быть от 0 до 10000"
    if (( $(awk -v r="$RTT_MS" -v l="$LOSS_PCT" 'BEGIN { print (r == 0 && l == 0) ? 1 : 0 }') )); then
        die "RTT=0 и loss=0 — нечего применять"
    fi

    local p
    IFS=',' read -r -a ports <<<"$PORTS_CSV"
    ((${#ports[@]} > 0)) || die "--ports пуст"
    for p in "${ports[@]}"; do
        [[ $p =~ ^[0-9]+$ ]] || die "порт «$p» не число"
        ((p >= 1 && p <= 65535)) || die "порт $p вне диапазона 1..65535"
    done

    local marker
    marker=$(marker_path)
    if [[ -f $marker ]] || is_ours; then
        die "netem уже применён на $DEV; сначала выполните: sudo $PROG del --yes"
    fi
    local root
    root=$(root_qdisc_line)
    if [[ $root != *"qdisc noqueue 0: root"* ]]; then
        die "на $DEV уже есть нестандартный root qdisc: $root
   Скрипт не будет его перезаписывать. Уберите qdisc вручную или используйте
   отдельный loopback/veth для теста."
    fi

    HALF_MS=$(awk -v r="$RTT_MS" 'BEGIN { printf "%.3f", r / 2 }')
    print_warning
    confirm

    local netem_args=(limit 100000)
    if (( $(awk -v r="$RTT_MS" 'BEGIN { print (r > 0) ? 1 : 0 }') )); then
        netem_args+=(delay "${HALF_MS}ms")
        if (( $(awk -v j="$JITTER_MS" 'BEGIN { print (j > 0) ? 1 : 0 }') )); then
            netem_args+=("${JITTER_MS}ms")
        fi
    fi
    if (( $(awk -v l="$LOSS_PCT" 'BEGIN { print (l > 0) ? 1 : 0 }') )); then
        netem_args+=(loss "${LOSS_PCT}%")
    fi

    local modified=0
    cleanup_partial() {
        if [[ $modified -eq 1 ]]; then
            tc qdisc del dev "$DEV" root >/dev/null 2>&1 || true
        fi
    }
    trap cleanup_partial EXIT

    echo "→ добавляю root qdisc prio на $DEV"
    tc qdisc add dev "$DEV" root handle 1: prio bands 4
    modified=1

    echo "→ добавляю netem ${netem_args[*]} в band 1:4"
    tc qdisc add dev "$DEV" parent 1:4 handle 40: netem "${netem_args[@]}"

    for p in "${ports[@]}"; do
        echo "→ фильтр для порта $p (dport/sport)"
        tc filter add dev "$DEV" parent 1: protocol ip prio 1 u32 \
            match ip dport "$p" 0xffff flowid 1:4
        tc filter add dev "$DEV" parent 1: protocol ip prio 1 u32 \
            match ip sport "$p" 0xffff flowid 1:4
    done

    {
        echo "dev=$DEV"
        echo "rtt_ms=$RTT_MS"
        echo "loss_pct=$LOSS_PCT"
        echo "jitter_ms=$JITTER_MS"
        echo "ports=$PORTS_CSV"
        echo "applied_at=$(date -Is)"
        echo "original_root=$root"
    } >"$marker"

    trap - EXIT
    echo
    echo "✅ netem применён. Проверка:"
    show_state
    echo
    echo "Не забудьте откатить: sudo $0 del --yes"
}

do_del() {
    require_root
    require_tc
    check_device

    local marker
    marker=$(marker_path)
    if [[ ! -f $marker ]] && [[ $FORCE -ne 1 ]]; then
        warn "marker-файла $marker нет."
        echo "Текущее состояние:" >&2
        tc qdisc show dev "$DEV" >&2 || true
        die "не удаляю чужой/неизвестный qdisc; для явного удаления root qdisc используйте --force"
    fi
    if [[ -f $marker ]] && ! is_ours && [[ $FORCE -ne 1 ]]; then
        if tc qdisc show dev "$DEV" | grep -q 'qdisc noqueue 0: root'; then
            echo "ℹ️  marker $marker устарел: qdisc уже noqueue, удаляю только marker"
            rm -f "$marker"
            show_state
            return 0
        fi
        warn "marker есть, но qdisc не похож на наш (prio 1: + netem 40:)."
        tc qdisc show dev "$DEV" >&2 || true
        die "ничего не меняю; разберитесь вручную или используйте --force"
    fi

    if [[ $FORCE -eq 1 ]]; then
        warn "принудительное удаление root qdisc на $DEV"
    fi
    confirm

    if tc qdisc show dev "$DEV" | grep -q 'qdisc noqueue 0: root'; then
        echo "ℹ️  root qdisc уже стандартный (noqueue), удалять нечего"
    else
        echo "→ удаляю root qdisc на $DEV (вместе с дочерним netem)"
        tc qdisc del dev "$DEV" root
    fi
    rm -f "$marker"
    echo "✅ Готово. Текущее состояние:"
    show_state
}

# --- разбор аргументов -----------------------------------------------------
while [[ $# -gt 0 ]]; do
    case "$1" in
        --dev)
            DEV=${2:?--dev требует значение}
            shift 2
            ;;
        --rtt)
            RTT_MS=${2:?--rtt требует значение}
            shift 2
            ;;
        --loss)
            LOSS_PCT=${2:?--loss требует значение}
            shift 2
            ;;
        --jitter)
            JITTER_MS=${2:?--jitter требует значение}
            shift 2
            ;;
        --ports)
            PORTS_CSV=${2:?--ports требует значение}
            shift 2
            ;;
        --yes|-y)
            ASSUME_YES=1
            shift
            ;;
        --force)
            FORCE=1
            shift
            ;;
        -h|--help|help)
            ACTION=help
            shift
            ;;
        *)
            die "неизвестный аргумент: $1 (см. $PROG --help)"
            ;;
    esac
done

case "$ACTION" in
    show)
        require_tc
        check_device
        show_state
        ;;
    apply)
        do_apply
        ;;
    del)
        do_del
        ;;
    help|-h|--help)
        usage
        ;;
    *)
        usage >&2
        die "неизвестное действие: $ACTION"
        ;;
esac
