---
description: Аудит зависимостей Rust: RUSTSEC, лицензии, дубликаты, неиспользуемые крейты
---

Проверь зависимости проекта по выводу ниже. Для каждой advisory укажи
крейт, версию, исправленную версию и путь обновления. Не обновляй крейты
вслепую: сначала предложи минимальный набор изменений и проверь
`cargo nextest run` после него. Не меняй `MAGIC`/`VERSION`/формат профилей.

## cargo audit

!`cargo audit 2>&1 | tail -60`

## cargo deny

!`cargo deny check advisories bans sources 2>&1 | tail -60`

## Дубликаты

!`cargo tree -d 2>&1 | head -60`

## Неиспользуемые зависимости

!`cargo machete 2>&1 | tail -40`
