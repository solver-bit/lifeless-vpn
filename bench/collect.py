#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Сборщик метрик локального API Lifeless.

Опрашивает `http://127.0.0.1:9999/` (или другой --api), пишет JSONL и,
опционально, CSV. Дополнительно может снимать CPU/RSS процессов клиента и
сервера по /proc/<pid>/stat и /proc/<pid>/status.

Особенности метрик Lifeless:
  * TCP: `down` — накопительный счётчик, а `up` каждые ~500 мс сбрасывается
    в Pool::maintenance. Поэтому для TCP `up` — это байты за последнее окно,
    а не сумма. CSV-поле `up_is_cumulative=false`, `api_up_mbps_est`
    оценивает скорость как up*2 байт/с.
  * QUIC: `up` и `down` накопительные; скорость считается по дельте.
  * `rtt_ms` появляется только после трафика: в TCP — после очередного PING
    (раз в ~10 с), в QUIC — после первого SOCKS-потока. До этого там 0.
  * API считает байты протокола (с заголовками/паддингом), а не только
    полезную нагрузку.

Примеры:
  python3 bench/collect.py --duration 30 --interval 0.5 \
      --out bench/results/run/tcp/metrics.jsonl \
      --csv bench/results/run/tcp/metrics.csv \
      --pid client=1234 --pid server=1233

  python3 bench/collect.py --once --api 127.0.0.1:9995
"""

from __future__ import annotations

import argparse
import csv
import http.client
import json
import os
import signal
import sys
import time
from datetime import datetime, timezone
from typing import Any

STOP = False


def _on_signal(_signum: int, _frame: Any) -> None:
    global STOP
    STOP = True


def now_iso(ts: float) -> str:
    return (
        datetime.fromtimestamp(ts, timezone.utc)
        .isoformat(timespec="milliseconds")
        .replace("+00:00", "Z")
    )


def parse_api(value: str) -> tuple[str, int]:
    if value.startswith("["):
        # [::1]:9999
        host, _, port = value.rpartition("]:")
        return host.lstrip("["), int(port)
    host, sep, port = value.rpartition(":")
    if not sep:
        return "127.0.0.1", int(value)
    return host or "127.0.0.1", int(port)


def parse_pid_arg(value: str) -> tuple[str, int, int | None]:
    """Принимает label=pid или label=pid:starttime."""
    label, sep, rest = value.partition("=")
    if not sep or not label:
        raise argparse.ArgumentTypeError("ожидается label=pid")
    pid_text, _, start_text = rest.partition(":")
    try:
        pid = int(pid_text)
    except ValueError as exc:
        raise argparse.ArgumentTypeError(f"pid не число: {pid_text!r}") from exc
    if pid <= 0:
        raise argparse.ArgumentTypeError("pid должен быть > 0")
    start = int(start_text) if start_text else None
    return label, pid, start


def load_pids_file(path: str) -> dict[str, dict[str, int | None]]:
    specs: dict[str, dict[str, int | None]] = {}
    with open(path, "r", encoding="utf-8") as fh:
        for line in fh:
            line = line.strip()
            if not line or line.startswith("#"):
                continue
            parts = line.replace(",", "\t").split()
            if len(parts) < 2:
                continue
            label = parts[0]
            try:
                pid = int(parts[1])
            except ValueError:
                continue
            start = int(parts[2]) if len(parts) > 2 else None
            specs[label] = {"pid": pid, "starttime": start}
    return specs


def read_proc(pid: int) -> dict[str, Any] | None:
    try:
        with open(f"/proc/{pid}/stat", "r", encoding="utf-8", errors="replace") as fh:
            stat = fh.read()
        # comm может содержать пробелы и скобки — режем по последней ')'.
        rest = stat[stat.rfind(")") + 1 :].split()
        # rest[0] — state (поле 3), rest[11] — utime (14), rest[12] — stime (15),
        # rest[19] — starttime (22).
        ticks = int(rest[11]) + int(rest[12])
        starttime = int(rest[19])
        rss_kb = None
        try:
            with open(f"/proc/{pid}/status", "r", encoding="utf-8") as fh:
                for line in fh:
                    if line.startswith("VmRSS:"):
                        rss_kb = int(line.split()[1])
                        break
        except OSError:
            pass
        return {"ticks": ticks, "starttime": starttime, "rss_kb": rss_kb}
    except (OSError, ValueError, IndexError):
        return None


def sample_procs(
    specs: dict[str, dict[str, int | None]],
    prev: dict[str, tuple[int, float]],
    ts: float,
) -> dict[str, dict[str, Any]]:
    clk_tck = os.sysconf("SC_CLK_TCK")
    out: dict[str, dict[str, Any]] = {}
    for label, spec in specs.items():
        pid = int(spec["pid"])
        expected_start = spec.get("starttime")
        data = read_proc(pid)
        if data is None:
            out[label] = {"pid": pid, "alive": False, "cpu_pct": None, "rss_kb": None}
            prev.pop(label, None)
            continue
        if expected_start is not None and data["starttime"] != expected_start:
            # PID переиспользован — не трогаем чужой процесс.
            out[label] = {"pid": pid, "alive": False, "cpu_pct": None, "rss_kb": None}
            prev.pop(label, None)
            continue
        if expected_start is None:
            spec["starttime"] = data["starttime"]
        cpu_pct = None
        last = prev.get(label)
        if last is not None:
            dticks = data["ticks"] - last[0]
            dt = ts - last[1]
            if dticks >= 0 and dt > 0:
                cpu_pct = dticks / clk_tck / dt * 100.0
        prev[label] = (data["ticks"], ts)
        out[label] = {
            "pid": pid,
            "alive": True,
            "cpu_pct": cpu_pct,
            "rss_kb": data["rss_kb"],
        }
    return out


def fetch_api(host: str, port: int, timeout: float) -> dict[str, Any]:
    conn = http.client.HTTPConnection(host, port, timeout=timeout)
    try:
        conn.request("GET", "/", headers={"Host": "localhost", "Connection": "close"})
        resp = conn.getresponse()
        body = resp.read()
        if resp.status != 200:
            raise RuntimeError(f"HTTP {resp.status}")
        data = json.loads(body.decode("utf-8"))
        if not isinstance(data, dict):
            raise RuntimeError("ответ API не объект JSON")
        return data
    finally:
        conn.close()


def as_int(data: dict[str, Any], key: str) -> int | None:
    value = data.get(key)
    if isinstance(value, bool):
        return int(value)
    if isinstance(value, (int, float)):
        return int(value)
    try:
        return int(str(value))
    except (TypeError, ValueError):
        return None


def fmt(value: Any) -> Any:
    if value is None:
        return ""
    if isinstance(value, bool):
        return int(value)
    if isinstance(value, float):
        return f"{value:.3f}"
    return value


def main() -> int:
    ap = argparse.ArgumentParser(
        description="Сбор метрик Lifeless API в JSONL/CSV",
        formatter_class=argparse.RawDescriptionHelpFormatter,
    )
    ap.add_argument("--api", default="127.0.0.1:9999", help="адрес API (по умолчанию 127.0.0.1:9999)")
    ap.add_argument("--interval", type=float, default=0.5, help="интервал опроса, секунды (0.5)")
    ap.add_argument("--duration", type=float, default=0.0, help="сколько секунд собирать; 0 — до Ctrl-C")
    ap.add_argument("--out", required=True, help="куда писать JSONL")
    ap.add_argument("--csv", help="куда дополнительно писать CSV")
    ap.add_argument("--summary-json", help="куда записать итоговую сводку")
    ap.add_argument("--append", action="store_true", help="дописывать, а не перезаписывать")
    ap.add_argument("--once", action="store_true", help="сделать один замер и выйти")
    ap.add_argument("--pid", action="append", type=parse_pid_arg, default=[], metavar="LABEL=PID",
                    help="процесс для замера CPU/RSS (можно повторять)")
    ap.add_argument("--pids-file", help="файл вида: name<TAB>pid[<TAB>starttime]")
    ap.add_argument("--quiet", action="store_true", help="не печатать сводку в stderr")
    args = ap.parse_args()

    if args.interval <= 0:
        ap.error("--interval должен быть > 0")
    if args.duration < 0:
        ap.error("--duration должен быть >= 0")
    host, port = parse_api(args.api)

    specs: dict[str, dict[str, int | None]] = {}
    if args.pids_file:
        specs.update(load_pids_file(args.pids_file))
    for label, pid, start in args.pid:
        specs[label] = {"pid": pid, "starttime": start}

    signal.signal(signal.SIGINT, _on_signal)
    signal.signal(signal.SIGTERM, _on_signal)

    out_dir = os.path.dirname(os.path.abspath(args.out))
    if out_dir:
        os.makedirs(out_dir, exist_ok=True)
    csv_path = args.csv
    if csv_path:
        csv_dir = os.path.dirname(os.path.abspath(csv_path))
        if csv_dir:
            os.makedirs(csv_dir, exist_ok=True)

    mode = "a" if args.append else "w"
    jsonl = open(args.out, mode, encoding="utf-8")
    csv_fh = None
    csv_writer = None
    csv_header: list[str] | None = None
    csv_needs_header = True
    if csv_path:
        file_exists = os.path.exists(csv_path) and os.path.getsize(csv_path) > 0
        csv_fh = open(csv_path, mode, encoding="utf-8", newline="")
        csv_writer = csv.writer(csv_fh)
        csv_needs_header = not (args.append and file_exists)

    base_cols = [
        "ts", "ts_unix", "seq", "transport", "node", "up", "down", "channels",
        "rtt_ms", "streams", "errors", "up_is_cumulative", "down_is_cumulative",
        "api_up_mbps_est", "api_down_mbps_est", "ok", "error",
    ]
    proc_cols: list[str] = []
    for label in specs:
        proc_cols.extend([f"proc_{label}_pid", f"proc_{label}_alive",
                          f"proc_{label}_cpu_pct", f"proc_{label}_rss_kb"])
    header = base_cols + proc_cols

    prev_api: dict[str, Any] | None = None
    prev_proc: dict[str, tuple[int, float]] = {}
    samples = 0
    api_errors = 0
    started = time.monotonic()
    rtt_values: list[float] = []
    proc_hist: dict[str, dict[str, list[float]]] = {
        label: {"cpu": [], "rss": []} for label in specs
    }
    first_row: dict[str, Any] | None = None
    last_row: dict[str, Any] | None = None

    try:
        while not STOP:
            ts = time.time()
            api_error = ""
            data: dict[str, Any] = {}
            try:
                data = fetch_api(host, port, timeout=max(0.2, min(args.interval, 2.0)))
            except Exception as exc:  # API может briefly отсутствовать при рестарте
                api_error = f"{type(exc).__name__}: {exc}"
                api_errors += 1

            procs = sample_procs(specs, prev_proc, ts)
            for label, info in procs.items():
                if info.get("alive"):
                    if info.get("cpu_pct") is not None:
                        proc_hist[label]["cpu"].append(float(info["cpu_pct"]))
                    if info.get("rss_kb") is not None:
                        proc_hist[label]["rss"].append(float(info["rss_kb"]))

            up = as_int(data, "up") if data else None
            down = as_int(data, "down") if data else None
            channels = as_int(data, "channels") if data else None
            rtt_ms = as_int(data, "rtt_ms") if data else None
            streams = as_int(data, "streams") if data else None
            errors = as_int(data, "errors") if data else None
            node = data.get("node") if data else None
            transport = "quic" if node == "quic" else ("tcp" if data else "")
            up_is_cumulative = transport == "quic"
            down_is_cumulative = transport in ("tcp", "quic")

            api_up_mbps = None
            api_down_mbps = None
            if data and prev_api is not None:
                dt = ts - float(prev_api["ts"])
                if dt > 0:
                    prev_up = prev_api.get("up")
                    prev_down = prev_api.get("down")
                    if up_is_cumulative and up is not None and prev_up is not None and up >= prev_up:
                        api_up_mbps = (up - prev_up) * 8.0 / dt / 1e6
                    if down_is_cumulative and down is not None and prev_down is not None and down >= prev_down:
                        api_down_mbps = (down - prev_down) * 8.0 / dt / 1e6
            if data and transport == "tcp" and up is not None:
                # Pool::sent сбрасывается каждые ~500 мс -> up ≈ байты за 0.5 с.
                api_up_mbps = up * 8.0 * 2.0 / 1e6
            if data:
                prev_api = {"ts": ts, "up": up, "down": down}
                if rtt_ms is not None and rtt_ms > 0:
                    rtt_values.append(float(rtt_ms))

            row: dict[str, Any] = {
                "ts": now_iso(ts),
                "ts_unix": round(ts, 3),
                "seq": samples,
                "transport": transport,
                "node": node,
                "up": up,
                "down": down,
                "channels": channels,
                "rtt_ms": rtt_ms,
                "streams": streams,
                "errors": errors,
                "up_is_cumulative": up_is_cumulative,
                "down_is_cumulative": down_is_cumulative,
                "api_up_mbps_est": api_up_mbps,
                "api_down_mbps_est": api_down_mbps,
                "ok": not api_error,
                "error": api_error,
                "procs": procs,
            }
            jsonl.write(json.dumps(row, ensure_ascii=False, separators=(",", ":")) + "\n")
            jsonl.flush()

            if csv_writer is not None:
                if csv_needs_header:
                    csv_writer.writerow(header)
                    csv_needs_header = False
                values: list[Any] = []
                for col in base_cols:
                    values.append(fmt(row.get(col)))
                for label in specs:
                    info = procs.get(label, {})
                    values.extend([
                        info.get("pid", ""),
                        int(bool(info.get("alive"))),
                        fmt(info.get("cpu_pct")),
                        fmt(info.get("rss_kb")),
                    ])
                csv_writer.writerow(values)
                csv_fh.flush()

            if first_row is None:
                first_row = row
            last_row = row
            samples += 1

            if args.once:
                break
            if args.duration and (time.monotonic() - started) >= args.duration:
                break
            # Следующий замер — в started + samples*interval; опрос API не
            # должен накапливать дрейф.
            next_sample = started + samples * args.interval
            sleep_for = min(args.interval, next_sample - time.monotonic())
            if sleep_for > 0:
                time.sleep(sleep_for)
    finally:
        jsonl.close()
        if csv_fh is not None:
            csv_fh.close()

    duration_s = time.monotonic() - started
    proc_summary: dict[str, Any] = {}
    for label, hist in proc_hist.items():
        cpu = hist["cpu"]
        rss = hist["rss"]
        proc_summary[label] = {
            "pid": specs[label]["pid"],
            "starttime": specs[label].get("starttime"),
            "samples": len(cpu),
            "cpu_pct_avg": round(sum(cpu) / len(cpu), 3) if cpu else None,
            "cpu_pct_max": round(max(cpu), 3) if cpu else None,
            "rss_kb_max": int(max(rss)) if rss else None,
        }

    summary = {
        "samples": samples,
        "duration_s": round(duration_s, 3),
        "api": f"{host}:{port}",
        "api_errors": api_errors,
        "transport": (last_row or {}).get("transport", ""),
        "rtt_ms_min": min(rtt_values) if rtt_values else None,
        "rtt_ms_max": max(rtt_values) if rtt_values else None,
        "rtt_ms_last": rtt_values[-1] if rtt_values else None,
        "first": None if first_row is None else {
            "up": first_row.get("up"), "down": first_row.get("down"),
            "channels": first_row.get("channels"), "streams": first_row.get("streams"),
            "errors": first_row.get("errors"), "rtt_ms": first_row.get("rtt_ms"),
        },
        "last": None if last_row is None else {
            "up": last_row.get("up"), "down": last_row.get("down"),
            "channels": last_row.get("channels"), "streams": last_row.get("streams"),
            "errors": last_row.get("errors"), "rtt_ms": last_row.get("rtt_ms"),
        },
        "proc": proc_summary,
    }
    if args.summary_json:
        summary_dir = os.path.dirname(os.path.abspath(args.summary_json))
        if summary_dir:
            os.makedirs(summary_dir, exist_ok=True)
        with open(args.summary_json, "w", encoding="utf-8") as fh:
            json.dump(summary, fh, ensure_ascii=False, indent=2)
            fh.write("\n")

    if not args.quiet:
        print(
            f"собрано {samples} замеров за {duration_s:.1f} с; "
            f"ошибок API: {api_errors}; "
            f"rtt_ms: {summary['rtt_ms_min']}..{summary['rtt_ms_max']}",
            file=sys.stderr,
        )
        for label, info in proc_summary.items():
            if info["samples"]:
                print(
                    f"  {label}: CPU avg {info['cpu_pct_avg']}%, max {info['cpu_pct_max']}%, "
                    f"RSS max {info['rss_kb_max']} KiB",
                    file=sys.stderr,
                )
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except BrokenPipeError:
        raise SystemExit(1)
