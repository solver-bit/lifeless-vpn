#!/usr/bin/env python3
"""Печатает для виджета Serpantinum состояние локального сервера OpenCode.

Одна строка JSON на итерацию: активная сессия, статус, проект, модель,
токены и число суб-агентов. Пароль сервера читается из service.json и
никуда не выводится.
"""
from __future__ import annotations

import base64
import json
import os
import sys
import time
import urllib.error
import urllib.request
from collections import defaultdict
from pathlib import Path


def state_dir() -> Path:
    base = os.environ.get("XDG_STATE_HOME") or str(Path.home() / ".local" / "state")
    return Path(base)


def service_files() -> list[Path]:
    return [
        state_dir() / "opencode" / "service.json",
        Path.home() / ".config" / "opencode" / "service.json",
    ]


def load_service() -> tuple[str, str] | None:
    url = ""
    password = ""
    for path in service_files():
        try:
            data = json.loads(path.read_text(encoding="utf-8"))
        except Exception:
            continue
        if isinstance(data, dict):
            url = str(data.get("url") or url)
            password = str(data.get("password") or password)
    if not url or not password:
        return None
    return url.rstrip("/"), password


def api(url: str, password: str, path: str) -> dict:
    token = base64.b64encode(f"opencode:{password}".encode()).decode()
    request = urllib.request.Request(
        url + path,
        headers={"Authorization": "Basic " + token, "Accept": "application/json"},
    )
    with urllib.request.urlopen(request, timeout=2.5) as response:
        payload = json.loads(response.read().decode("utf-8"))
    return payload if isinstance(payload, dict) else {}


def is_busy(session: dict) -> bool:
    t = session.get("time") or {}
    return int(t.get("busy") or 0) > int(t.get("idle") or 0)


def compact(value: int) -> str:
    if value >= 1_000_000_000:
        return f"{value / 1_000_000_000:.1f}B"
    if value >= 1_000_000:
        return f"{value / 1_000_000:.1f}M"
    if value >= 1_000:
        return f"{value / 1_000:.0f}K"
    return str(value)


def ago(ms: int) -> str:
    if ms <= 0:
        return ""
    seconds = max(0, int(time.time() - ms / 1000))
    if seconds < 45:
        return "только что"
    if seconds < 3600:
        return f"{max(1, round(seconds / 60))} мин назад"
    if seconds < 86_400:
        return f"{round(seconds / 3600)} ч назад"
    return f"{round(seconds / 86_400)} дн назад"


def project_name(session: dict) -> str:
    location = session.get("location") or {}
    directory = str(location.get("directory") or "").rstrip("/")
    if not directory:
        return ""
    if directory == str(Path.home()):
        return "~"
    return Path(directory).name or directory


def collect() -> dict:
    service = load_service()
    if service is None:
        return {"available": False, "status": "offline", "reason": "service.json not found"}
    url, password = service
    try:
        info = api(url, password, "/api/info")
        listing = api(url, password, "/api/session")
    except urllib.error.HTTPError as exc:
        return {"available": False, "status": "offline", "reason": f"HTTP {exc.code}"}
    except Exception as exc:
        return {"available": False, "status": "offline", "reason": type(exc).__name__}

    sessions = listing.get("data")
    if not isinstance(sessions, list):
        sessions = []
    sessions = [s for s in sessions if isinstance(s, dict) and s.get("id")]

    children: dict[str, list[dict]] = defaultdict(list)
    by_id: dict[str, dict] = {}
    for session in sessions:
        session_id = str(session.get("id"))
        by_id[session_id] = session
        parent = session.get("parentID")
        if parent:
            children[str(parent)].append(session)

    roots = [s for s in sessions if not s.get("parentID")]
    running = [s for s in sessions if is_busy(s)]

    if running:
        active = max(running, key=lambda s: int((s.get("time") or {}).get("busy") or 0))
    elif sessions:
        active = max(sessions, key=lambda s: int((s.get("time") or {}).get("updated") or 0))
    else:
        active = None

    if active is None:
        return {
            "available": True,
            "status": "empty",
            "version": str(info.get("version") or ""),
            "sessions": len(roots),
            "agents": 0,
            "runningAgents": 0,
            "running": 0,
            "sessionId": "",
            "title": "",
            "project": "",
            "agent": "",
            "model": "",
            "outTokens": "0",
            "cacheTokens": "0",
            "cost": 0,
            "age": "",
        }

    # Поднимаемся к корню дерева, чтобы показать агентов всего графа,
    # даже если сервер выбрал активным суб-агента.
    root = active
    guard = 0
    while root.get("parentID") and str(root.get("parentID")) in by_id and guard < 64:
        root = by_id[str(root.get("parentID"))]
        guard += 1

    descendants: list[dict] = []
    stack = [str(root.get("id"))]
    seen: set[str] = set()
    while stack:
        current = stack.pop()
        if current in seen:
            continue
        seen.add(current)
        for child in children.get(current, []):
            descendants.append(child)
            stack.append(str(child.get("id")))

    tokens = active.get("tokens") or {}
    output = int(tokens.get("output") or 0)
    reasoning = int(tokens.get("reasoning") or 0)
    cache = tokens.get("cache") or {}
    cache_read = int(cache.get("read") or 0)
    cost = float(active.get("cost") or 0)
    updated = int((active.get("time") or {}).get("updated") or 0)
    model = active.get("model") or {}

    return {
        "available": True,
        "status": "busy" if running else "idle",
        "version": str(info.get("version") or ""),
        "sessions": len(roots),
        "agents": len(descendants) + 1,
        "runningAgents": len(running),
        "running": len(running),
        "sessionId": str(active.get("id") or ""),
        "title": str(active.get("title") or "Без названия").strip(),
        "project": project_name(active),
        "agent": str(active.get("agent") or ""),
        "model": str(model.get("id") or ""),
        "provider": str(model.get("providerID") or ""),
        "outTokens": compact(output + reasoning),
        "cacheTokens": compact(cache_read),
        "cost": round(cost, 4),
        "age": ago(updated),
        "serverKey": "c2lkZWNhcg",
    }


def main() -> int:
    try:
        while True:
            payload = collect()
            print(json.dumps(payload, ensure_ascii=False), flush=True)
            time.sleep(2.0 if payload.get("available") else 4.0)
    except (BrokenPipeError, KeyboardInterrupt):
        return 0


if __name__ == "__main__":
    raise SystemExit(main())
