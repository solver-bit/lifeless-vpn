---
description: Полная проверка Rust-проекта: check, clippy, nextest, audit, machete
---

Проверь вывод команд ниже и исправь только реальные ошибки, не делая
массовый `cargo fix`/`cargo fmt`. Сначала перечисли падения и их причины,
затем внеси минимальные правки. Не трогай `target/` и не коммить секреты.

## cargo check

!`cargo check 2>&1 | tail -40`

## cargo clippy --all-targets

!`cargo clippy --all-targets 2>&1 | tail -80`

## cargo nextest run

!`cargo nextest run 2>&1 | tail -50`

## cargo audit

!`cargo audit 2>&1 | tail -30`

## cargo machete

!`cargo machete 2>&1 | tail -30`
