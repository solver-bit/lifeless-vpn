import { Plugin } from "@opencode/plugin"
import { access } from "node:fs/promises"
import { homedir } from "node:os"
import { join } from "node:path"
import { setTimeout as sleep } from "node:timers/promises"
import { startCava } from "./cava.ts"
import * as L from "./lifeless.ts"
import {
  Lifeless,
  type ActionResult,
  type Sample,
  type Snapshot,
  type SnapshotApi,
  type SnapshotProfileFile,
} from "./rpc.ts"

type Options = {
  binary?: string
  configDir?: string
  profile?: string
  api?: string
  socks?: string
  quicUnit?: string
  tcpUnit?: string
  tunCtl?: string
  ipEchoUrl?: string
  allowControl?: boolean
  cava?: boolean
  cavaBinary?: string
  cavaBars?: number
  cavaFramerate?: number
}

type Config = {
  binary: string
  configDir: string
  profile?: string
  api: string
  socks: string
  quicUnit: string
  tcpUnit: string
  tunCtl: string
  ipEchoUrl: string
  allowControl: boolean
}

type StatusResult = {
  url: string
  status?: L.ApiStatus
  error?: string
}

function text(value: unknown, fallback = ""): string {
  return typeof value === "string" && value.trim() ? value.trim() : fallback
}

function apiUrl(value?: string): string {
  const raw = text(value, DEFAULT_API)
  const withScheme = /^https?:\/\//i.test(raw) ? raw : `http://${raw}`
  return withScheme.replace(/\/+$/, "")
}

const DEFAULT_API = "http://127.0.0.1:9999"

function readConfig(ctx: { options: Record<string, unknown>; location: { directory: string } }): Config {
  const options = ctx.options as Options
  return {
    binary: text(options.binary, process.env.LIFELESS_BIN || ""),
    configDir: L.expandHome(text(options.configDir, join(homedir(), ".config", "lifeless-proto"))),
    profile: options.profile ? L.expandHome(text(options.profile)) : undefined,
    api: apiUrl(options.api),
    socks: text(options.socks, "127.0.0.1:1080"),
    quicUnit: text(options.quicUnit, "lifeless-vpn.service"),
    tcpUnit: text(options.tcpUnit, "lifeless-vpn-tcp.service"),
    tunCtl: L.expandHome(text(options.tunCtl, "/usr/local/sbin/lifeless-tun-ctl")),
    ipEchoUrl: text(options.ipEchoUrl, "https://ifconfig.me/ip"),
    allowControl: options.allowControl === true,
  }
}

async function exists(path: string): Promise<boolean> {
  try {
    await access(path)
    return true
  } catch {
    return false
  }
}

function unitLabel(state: string): string {
  switch (state) {
    case "active":
      return "active"
    case "inactive":
      return "inactive"
    case "failed":
      return "failed"
    default:
      return state || "unknown"
  }
}

async function unitState(unit: string, signal?: AbortSignal): Promise<string> {
  const result = await L.run("systemctl", ["--user", "is-active", unit], {
    timeoutMs: 3000,
    signal,
  })
  const state = result.stdout.trim().split(/\s+/)[0] || (result.ok ? "active" : "unknown")
  return unitLabel(state)
}

async function tunState(config: Config, signal?: AbortSignal): Promise<string> {
  if (!(await L.executable(config.tunCtl))) return "not installed"
  const result = await L.run(config.tunCtl, ["status"], { timeoutMs: 3000, signal })
  const output = (result.stdout || result.stderr).trim().split("\n").filter(Boolean).pop()
  return output || (result.ok ? "ok" : "unknown")
}

async function fetchStatus(url: string, signal?: AbortSignal): Promise<StatusResult> {
  const timeout = AbortSignal.timeout(2500)
  const combined = signal ? AbortSignal.any([signal, timeout]) : timeout
  try {
    const response = await fetch(url, { signal: combined, cache: "no-store" })
    if (!response.ok) return { url, error: `HTTP ${response.status} ${response.statusText}`.trim() }
    const body = await response.text()
    let parsed: unknown
    try {
      parsed = JSON.parse(body)
    } catch {
      return { url, error: "ответ API не JSON" }
    }
    const status = L.parseApiStatus(parsed)
    return status ? { url, status } : { url, error: "некорректная схема ответа API" }
  } catch (error) {
    return { url, error: error instanceof Error ? error.message : String(error) }
  }
}

async function recordDelta(
  ctx: { storage: { get(key: string): Promise<unknown>; set(key: string, value: unknown): Promise<void> } },
  url: string,
  status: L.ApiStatus,
): Promise<string> {
  const key = `status:${url}`
  const now = Date.now()
  let previous: { up?: unknown; down?: unknown; at?: unknown } | undefined
  try {
    previous = (await ctx.storage.get(key)) as typeof previous
  } catch {
    previous = undefined
  }
  let delta = ""
  if (
    previous &&
    typeof previous.up === "number" &&
    typeof previous.down === "number" &&
    typeof previous.at === "number" &&
    now > previous.at
  ) {
    const seconds = (now - previous.at) / 1000
    if (seconds >= 0.5) {
      const up = Math.max(0, status.up - previous.up)
      const down = Math.max(0, status.down - previous.down)
      delta = `↑ ${L.formatRate(up / seconds)} · ↓ ${L.formatRate(down / seconds)} (за ${seconds.toFixed(1)} с)`
    }
  }
  try {
    await ctx.storage.set(key, { up: status.up, down: status.down, at: now })
  } catch {
    // storage — не критичный путь
  }
  return delta
}

type StatusData = {
  url: string
  quic: string
  tcp: string
  tun: string
  api: StatusResult
}

async function statusData(
  config: Config,
  signal?: AbortSignal,
  apiOverride?: string,
): Promise<StatusData> {
  const url = apiUrl(apiOverride || config.api)
  const [quic, tcp, tun, api] = await Promise.all([
    unitState(config.quicUnit, signal),
    unitState(config.tcpUnit, signal),
    tunState(config, signal),
    fetchStatus(url, signal),
  ])
  return { url, quic, tcp, tun, api }
}

async function statusReport(
  ctx: {
    storage: { get(key: string): Promise<unknown>; set(key: string, value: unknown): Promise<void> }
  },
  config: Config,
  signal?: AbortSignal,
  apiOverride?: string,
): Promise<string> {
  const data = await statusData(config, signal, apiOverride)
  const { url, quic, tcp, tun, api } = data
  const lines = [
    "### Lifeless VPN",
    "",
    "| Проверка | Состояние |",
    "|---|---|",
    `| QUIC unit (\`${config.quicUnit}\`) | ${quic} |`,
    `| TCP unit (\`${config.tcpUnit}\`) | ${tcp} |`,
    `| TUN | ${tun} |`,
  ]
  if (!api.status) {
    lines.push(`| API \`${url}\` | ❌ ${api.error} |`)
    return lines.join("\n")
  }
  const status = api.status
  const delta = await recordDelta(ctx, url, status)
  lines.push(
    `| API \`${url}\` | ✅ ${status.node} |`,
    `| Каналы / потоки | ${status.channels} / ${status.streams} |`,
    `| RTT | ${status.rttMs} мс |`,
    `| Ошибки | ${status.errors} |`,
    `| Трафик | ↑ ${L.formatBytes(status.up)} · ↓ ${L.formatBytes(status.down)} |`,
  )
  if (status.udpAssoc || status.udpDatagrams) {
    lines.push(`| UDP | ${status.udpAssoc} ассоциаций, ${status.udpDatagrams} датаграмм |`)
  }
  if (delta) lines.push(`| Скорость с прошлого опроса | ${delta} |`)
  lines.push("", "```json", JSON.stringify(status.raw), "```")
  return lines.join("\n")
}

function profilesTable(report: L.ProfileFileReport): string {
  const lines = [`### Профили`, "", `Файл: \`${report.path}\``]
  if (report.mode && report.mode !== "600") {
    lines.push(`⚠️ Права \`${report.mode}\`; ожидаются \`600\` — профиль содержит ключ.`)
  } else if (report.mode) {
    lines.push(`Права: \`${report.mode}\` ✅`)
  }
  if (report.profiles.length > 0) {
    lines.push(
      "",
      "| # | tag | transport | addr | SNI | certfp | group | лимиты |",
      "|---|---|---|---|---|---|---|---|",
    )
    for (const profile of report.profiles) {
      const limits =
        profile.upMbps || profile.downMbps ? `${profile.upMbps}/${profile.downMbps} Мбит/с` : "—"
      lines.push(
        `| ${profile.index} | ${profile.tag} | ${profile.transport} | ${profile.addr} | ${
          profile.sni ?? "—"
        } | ${profile.certfp ?? "—"} | ${profile.group ?? "—"} | ${limits} |`,
      )
    }
  } else {
    lines.push("", "Профилей нет.")
  }
  if (report.errors.length > 0) {
    lines.push("", "Ошибки:", ...report.errors.map((error) => `- ${error}`))
  }
  lines.push("", "Секреты (`auth`, мастер-ключи) в вывод не попадают.")
  return lines.join("\n")
}

async function profilesReport(config: Config, file?: string): Promise<string> {
  if (file) {
    try {
      return profilesTable(await L.readProfileFile(L.expandHome(file)))
    } catch (error) {
      return `### Профили\n\n❌ ${error instanceof Error ? error.message : String(error)}`
    }
  }
  const candidates = ["client.conf", "client-quic.conf"].map((name) => join(config.configDir, name))
  const reports: string[] = []
  for (const path of candidates) {
    if (!(await exists(path))) continue
    try {
      reports.push(profilesTable(await L.readProfileFile(path)))
    } catch (error) {
      reports.push(`### Профили\n\n❌ ${error instanceof Error ? error.message : String(error)}`)
    }
  }
  return reports.length > 0
    ? reports.join("\n\n")
    : `### Профили\n\n❌ В ${config.configDir} нет client.conf/client-quic.conf`
}

async function defaultProfilePath(config: Config): Promise<string> {
  if (config.profile) return config.profile
  for (const name of ["client-quic.conf", "client.conf"]) {
    const path = join(config.configDir, name)
    if (await exists(path)) return path
  }
  return join(config.configDir, "client.conf")
}

async function checkReport(config: Config, profileInput?: string, signal?: AbortSignal): Promise<string> {
  const profile = profileInput ? L.expandHome(profileInput) : await defaultProfilePath(config)
  const result = await L.run(config.binary, ["check", "-c", profile], {
    timeoutMs: 45_000,
    signal,
  })
  const output = [result.stdout.trim(), result.stderr.trim()].filter(Boolean).join("\n")
  const verdict = result.ok ? "✅ профиль прошёл проверку" : "❌ проверка не прошла"
  return [
    `### check`,
    "",
    `Бинарник: \`${config.binary}\``,
    `Профиль: \`${profile}\``,
    `Результат: ${verdict}${result.timedOut ? " (таймаут)" : ""}`,
    "",
    "```text",
    output || "(пустой вывод)",
    "```",
  ].join("\n")
}

function snapshotProfiles(report: L.ProfileFileReport): SnapshotProfileFile {
  return {
    file: report.path,
    mode: report.mode,
    profiles: report.profiles.map((profile) => ({
      tag: profile.tag,
      addr: profile.addr,
      transport: profile.transport,
      sni: profile.sni,
      certfp: profile.certfp,
      group: profile.group,
      upMbps: profile.upMbps,
      downMbps: profile.downMbps,
    })),
    errors: report.errors,
  }
}

function apiSnapshot(api: StatusResult): SnapshotApi {
  return api.status
    ? {
        ok: true,
        node: api.status.node,
        up: api.status.up,
        down: api.status.down,
        channels: api.status.channels,
        rttMs: api.status.rttMs,
        streams: api.status.streams,
        errors: api.status.errors,
        udpAssoc: api.status.udpAssoc,
        udpDatagrams: api.status.udpDatagrams,
      }
    : { ok: false, error: api.error }
}

let versionCache = ""

/** Быстрый сэмпл только из локального HTTP API, без systemctl/профилей. */
async function sampleData(
  config: Config,
  signal?: AbortSignal,
  apiOverride?: string,
): Promise<Sample> {
  const api = await fetchStatus(apiUrl(apiOverride || config.api), signal)
  return { at: Date.now(), api: apiSnapshot(api) }
}

async function snapshotData(
  config: Config,
  signal?: AbortSignal,
  apiOverride?: string,
): Promise<Snapshot> {
  const data = await statusData(config, signal, apiOverride)
  if (!versionCache) {
    const version = await L.run(config.binary, ["--version"], { timeoutMs: 5000, signal })
    versionCache = version.ok ? version.stdout.trim() : ""
  }
  const profiles: SnapshotProfileFile[] = []
  for (const name of ["client.conf", "client-quic.conf"]) {
    const path = join(config.configDir, name)
    if (!(await exists(path))) continue
    try {
      profiles.push(snapshotProfiles(await L.readProfileFile(path)))
    } catch (error) {
      profiles.push({
        file: path,
        mode: null,
        profiles: [],
        errors: [error instanceof Error ? error.message : String(error)],
      })
    }
  }
  return {
    at: Date.now(),
    binary: config.binary,
    version: versionCache || undefined,
    quic: data.quic,
    tcp: data.tcp,
    tun: data.tun,
    allowControl: config.allowControl,
    api: apiSnapshot(data.api),
    profiles,
  }
}

async function serviceRpc(
  config: Config,
  raw: unknown,
  signal?: AbortSignal,
): Promise<ActionResult> {
  const input = (raw ?? {}) as { action?: string; transport?: string }
  const action = input.action
  if (action !== "status" && action !== "start" && action !== "stop" && action !== "restart") {
    return { ok: false, content: "некорректное действие" }
  }
  const unit = input.transport === "tcp" ? config.tcpUnit : config.quicUnit
  if (action !== "status" && !config.allowControl) {
    return {
      ok: false,
      content: "Управление выключено: включи allowControl: true в options плагина opencode-lifeless.",
    }
  }
  const result = await L.run("systemctl", ["--user", action, unit], {
    timeoutMs: 15_000,
    signal,
  })
  if (action !== "status") await sleep(700)
  const state = await unitState(unit, signal)
  return {
    ok: result.ok,
    content: [
      `${unit}: ${state}`,
      [result.stdout.trim(), result.stderr.trim()].filter(Boolean).join("\n"),
    ]
      .filter(Boolean)
      .join("\n"),
  }
}

async function switchRpc(
  config: Config,
  raw: unknown,
  signal?: AbortSignal,
): Promise<ActionResult> {
  const input = (raw ?? {}) as { transport?: string }
  if (input.transport !== "quic" && input.transport !== "tcp") {
    return { ok: false, content: "некорректный транспорт" }
  }
  if (!config.allowControl) {
    return {
      ok: false,
      content: "Переключение выключено: включи allowControl: true в options плагина opencode-lifeless.",
    }
  }
  const target = input.transport === "tcp" ? config.tcpUnit : config.quicUnit
  const other = input.transport === "tcp" ? config.quicUnit : config.tcpUnit
  await L.run("systemctl", ["--user", "stop", other], { timeoutMs: 15_000, signal })
  const result = await L.run("systemctl", ["--user", "start", target], {
    timeoutMs: 15_000,
    signal,
  })
  await sleep(900)
  const [targetState, otherState] = await Promise.all([
    unitState(target, signal),
    unitState(other, signal),
  ])
  return {
    ok: result.ok && targetState === "active",
    content: `${target}: ${targetState}; ${other}: ${otherState}`,
  }
}

async function tunRpc(config: Config, raw: unknown, signal?: AbortSignal): Promise<ActionResult> {
  const input = (raw ?? {}) as { action?: string }
  const action = input.action
  if (action !== "status" && action !== "start" && action !== "stop") {
    return { ok: false, content: "некорректное действие TUN" }
  }
  if (!(await L.executable(config.tunCtl))) {
    return { ok: false, content: `TUN helper не найден: ${config.tunCtl}` }
  }
  if (action !== "status" && !config.allowControl) {
    return {
      ok: false,
      content: "Управление TUN выключено: включи allowControl: true в options плагина opencode-lifeless.",
    }
  }
  const result = await L.run("sudo", ["-n", config.tunCtl, action], {
    timeoutMs: 20_000,
    signal,
  })
  const output = [result.stdout.trim(), result.stderr.trim()].filter(Boolean).join("\n")
  return { ok: result.ok, content: output || `TUN ${action}` }
}

async function checkRpc(
  config: Config,
  raw: unknown,
  signal?: AbortSignal,
): Promise<ActionResult> {
  const input = (raw ?? {}) as { profile?: string }
  const profile = input.profile ? L.expandHome(input.profile) : await defaultProfilePath(config)
  const result = await L.run(config.binary, ["check", "-c", profile], {
    timeoutMs: 45_000,
    signal,
  })
  const output = [result.stdout.trim(), result.stderr.trim()].filter(Boolean).join("\n")
  return { ok: result.ok, content: `${profile}\n${output || "(пустой вывод)"}` }
}

async function doctorReport(
  ctx: {
    storage: { get(key: string): Promise<unknown>; set(key: string, value: unknown): Promise<void> }
  },
  config: Config,
  full: boolean,
  signal?: AbortSignal,
): Promise<string> {
  const checks: string[] = []
  const details: string[] = []
  const add = (state: "✅" | "⚠️" | "❌" | "ℹ️", name: string, value: string): void => {
    checks.push(`| ${state} | ${name} | ${value} |`)
  }

  const version = await L.run(config.binary, ["--version"], { timeoutMs: 5000, signal })
  if (version.ok) add("✅", "binary", version.stdout.trim() || config.binary)
  else add("❌", "binary", `${config.binary}: ${version.error || version.stderr || "не найден"}`)

  const profileReports: L.ProfileFileReport[] = []
  for (const name of ["client.conf", "client-quic.conf"]) {
    const path = join(config.configDir, name)
    if (!(await exists(path))) continue
    try {
      const report = await L.readProfileFile(path)
      profileReports.push(report)
      add(
        report.mode === "600" ? "✅" : "⚠️",
        name,
        `${report.profiles.length} профилей, права ${report.mode ?? "?"}`,
      )
      details.push(profilesTable(report))
    } catch (error) {
      add("❌", name, error instanceof Error ? error.message : String(error))
    }
  }
  if (profileReports.length === 0) {
    add("❌", "profiles", `в ${config.configDir} нет client.conf/client-quic.conf`)
  }

  const status = await statusReport(ctx, config, signal)
  details.push(status)
  const statusLine = status.split("\n").find((line) => line.includes("API `")) || "см. статус"
  add(statusLine.includes("✅") ? "✅" : "❌", "API", statusLine.replace(/\|/g, "").trim())

  const socksParts = L.splitHostPort(config.socks)
  const apiParts = L.splitHostPort(config.api.replace(/^https?:\/\//, ""))
  const listeners = await L.run("ss", ["-ltn"], { timeoutMs: 5000, signal })
  if (listeners.ok) {
    if (socksParts) {
      add(
        L.ssListeningOn(listeners.stdout, socksParts.port) ? "✅" : "❌",
        "SOCKS listener",
        `${config.socks} ${L.ssListeningOn(listeners.stdout, socksParts.port) ? "слушает" : "не найден"}`,
      )
    }
    if (apiParts) {
      add(
        L.ssListeningOn(listeners.stdout, apiParts.port) ? "✅" : "❌",
        "API listener",
        `${config.api} ${L.ssListeningOn(listeners.stdout, apiParts.port) ? "слушает" : "не найден"}`,
      )
    }
  } else {
    add("⚠️", "ss", listeners.error || "не удалось получить список портов")
  }

  let dns = await L.run("resolvectl", ["query", "example.com"], { timeoutMs: 4000, signal })
  if (!dns.ok && /ENOENT|not found/i.test(dns.error || dns.stderr)) {
    dns = await L.run("getent", ["ahosts", "example.com"], { timeoutMs: 4000, signal })
  }
  add(L.firstIp(dns.stdout) ? "✅" : "⚠️", "DNS", L.firstIp(dns.stdout) ? "example.com резолвится" : "нет ответа")

  try {
    const firstAddr = profileReports
      .flatMap((report) => report.profiles.map((profile) => profile.addr))[0]
    const target = firstAddr ? L.splitHostPort(firstAddr) : undefined
    if (target && /^[0-9a-f:.]+$/i.test(target.host)) {
      const route = await L.run("ip", ["route", "get", target.host], { timeoutMs: 4000, signal })
      const iface = L.routeInterface(route.stdout)
      add(
        iface && !L.isLoopbackInterface(iface) ? "✅" : "❌",
        "Маршрут к серверу",
        iface ? `${target.host} через ${iface}` : route.error || "не определён",
      )
    } else {
      add("ℹ️", "Маршрут к серверу", "в профиле нет IP/host:port")
    }
  } catch (error) {
    add("⚠️", "Маршрут к серверу", error instanceof Error ? error.message : String(error))
  }

  if (full) {
    const through = await L.run(
      "curl",
      [
        "-sS",
        "--max-time",
        "8",
        "--noproxy",
        "",
        "--socks5-hostname",
        config.socks,
        config.ipEchoUrl,
      ],
      { timeoutMs: 12_000, signal },
    )
    const direct = await L.run(
      "curl",
      ["-sS", "--max-time", "8", "--noproxy", "*", config.ipEchoUrl],
      { timeoutMs: 12_000, signal },
    )
    const throughIp = L.firstIp(through.stdout)
    const directIp = L.firstIp(direct.stdout)
    add(
      throughIp ? "✅" : "❌",
      "Egress через SOCKS",
      throughIp ?? through.error ?? through.stderr.trim() ?? "нет ответа",
    )
    add(
      directIp ? "ℹ️" : "⚠️",
      "Egress напрямую",
      directIp ? `${directIp} (в обход VPN)` : direct.error ?? "нет ответа",
    )
    if (throughIp && directIp) {
      add(
        throughIp === directIp ? "❌" : "✅",
        "Смена egress",
        throughIp === directIp ? "IP не изменился — возможна утечка" : "IP отличается",
      )
    }

    const http = await L.run(
      "curl",
      [
        "-sS",
        "--max-time",
        "8",
        "--noproxy",
        "",
        "--socks5-hostname",
        config.socks,
        "-o",
        "/dev/null",
        "-w",
        "%{http_code}",
        "https://example.com",
      ],
      { timeoutMs: 12_000, signal },
    )
    const code = http.stdout.trim()
    add(/^[23]\d\d$/.test(code) ? "✅" : "⚠️", "HTTP через SOCKS", code || http.error || "нет ответа")
  }

  return [
    "### Lifeless doctor",
    "",
    "| | Проверка | Значение |",
    "|---|---|---|",
    ...checks,
    "",
    ...details,
    "",
    full ? "" : "_Быстрый режим: внешние egress-проверки пропущены._",
  ]
    .filter((line) => line !== "")
    .join("\n")
}

export default Plugin.define({
  id: "opencode-lifeless",
  async setup(ctx) {
    const config = readConfig(ctx)
    const resolvedBinary = await L.resolveBinary(config.binary)
    config.binary = resolvedBinary
    const toolOptions = { namespace: "lifeless", codemode: true as const }

    await ctx.tool.transform((editor) => {
      editor.namespace({
        name: "lifeless",
        description: "Диагностика и управление Lifeless VPN (локальный клиент, TUN, API)",
      })

      editor.add({
        name: "status",
        description:
          "Показать состояние Lifeless VPN: systemd-юниты QUIC/TCP, TUN, локальный API, счётчики и скорость с прошлого вызова.",
        input: {
          type: "object",
          properties: {
            api: { type: "string", description: "Переопределить URL локального API" },
          },
          additionalProperties: false,
        },
        options: toolOptions,
        execute: async (raw, context) => {
          const input = (raw ?? {}) as { api?: string }
          return {
            content: await statusReport(ctx, config, context.signal, input.api),
          }
        },
      })

      editor.add({
        name: "profiles",
        description:
          "Показать профили клиента без секретов: tag, addr, transport, SNI, certfp (обрезанный), лимиты и права файла.",
        input: {
          type: "object",
          properties: {
            file: { type: "string", description: "Путь к client.conf (по умолчанию из настроек)" },
          },
          additionalProperties: false,
        },
        options: toolOptions,
        execute: async (raw, context) => {
          const input = (raw ?? {}) as { file?: string }
          return { content: await profilesReport(config, input.file) }
        },
      })

      editor.add({
        name: "check",
        description:
          "Запустить `lifeless check -c <profile>`: TCP/QUIC-рукопожатие, сертификат и подтверждение ключа.",
        input: {
          type: "object",
          properties: {
            profile: { type: "string", description: "Путь к профилю (client.conf/client-quic.conf)" },
          },
          additionalProperties: false,
        },
        options: toolOptions,
        execute: async (raw, context) => {
          const input = (raw ?? {}) as { profile?: string }
          return { content: await checkReport(config, input.profile, context.signal) }
        },
      })

      editor.add({
        name: "doctor",
        description:
          "Диагностика Lifeless: бинарник, профили, юниты, TUN, API, порты, DNS, маршрут к серверу, egress через SOCKS и HTTP.",
        input: {
          type: "object",
          properties: {
            full: {
              type: "boolean",
              description: "Проверять внешний egress и HTTP (по умолчанию true)",
            },
          },
          additionalProperties: false,
        },
        options: toolOptions,
        execute: async (raw, context) => {
          const input = (raw ?? {}) as { full?: boolean }
          return {
            content: await doctorReport(ctx, config, input.full !== false, context.signal),
          }
        },
      })

      editor.add({
        name: "logs",
        description: "Показать последние строки journalctl для user-юнита клиента Lifeless.",
        input: {
          type: "object",
          properties: {
            transport: { type: "string", enum: ["quic", "tcp"] },
            lines: { type: "number", description: "Сколько строк (1–500)" },
          },
          additionalProperties: false,
        },
        options: toolOptions,
        execute: async (raw, context) => {
          const input = (raw ?? {}) as { transport?: "quic" | "tcp"; lines?: number }
          const unit = input.transport === "tcp" ? config.tcpUnit : config.quicUnit
          const lines = Math.max(1, Math.min(500, Math.floor(input.lines ?? 80)))
          const result = await L.run(
            "journalctl",
            ["--user", "-u", unit, "-n", String(lines), "--no-pager", "-o", "cat"],
            { timeoutMs: 10_000, signal: context.signal },
          )
          return {
            content: [
              `### Логи ${unit}`,
              "",
              "```text",
              (result.stdout || result.stderr || "(пусто)").trim(),
              "```",
            ].join("\n"),
          }
        },
      })

      editor.add({
        name: "service",
        description:
          "Управление systemd user-юнитами Lifeless (quic/tcp). Mutating-действия требуют allowControl: true и подтверждения.",
        input: {
          type: "object",
          properties: {
            action: { type: "string", enum: ["status", "start", "stop", "restart"] },
            transport: { type: "string", enum: ["quic", "tcp"] },
          },
          required: ["action"],
          additionalProperties: false,
        },
        options: toolOptions,
        execute: async (raw, context) => {
          const input = (raw ?? {}) as { action: "status" | "start" | "stop" | "restart"; transport?: "quic" | "tcp" }
          const unit = input.transport === "tcp" ? config.tcpUnit : config.quicUnit
          if (input.action !== "status") {
            if (!config.allowControl) {
              return {
                content:
                  "Управление выключено. Включи `allowControl: true` в options плагина opencode-lifeless и перезагрузи конфиг OpenCode.",
              }
            }
            await ctx.permission.assert({
              sessionID: context.sessionID,
              agent: context.agent,
              source: { type: "tool", messageID: context.messageID, id: context.id },
              action: "lifeless.control",
              resources: [`systemd:${unit}`],
              save: [`systemd:${unit}`],
            })
          }
          const result = await L.run("systemctl", ["--user", input.action, unit], {
            timeoutMs: 15_000,
            signal: context.signal,
          })
          if (input.action !== "status") await sleep(700)
          const state = await unitState(unit, context.signal)
          return {
            content: [
              `### ${unit}: ${state}`,
              "",
              "```text",
              [result.stdout.trim(), result.stderr.trim()].filter(Boolean).join("\n") || `systemctl --user ${input.action} ${unit}`,
              "```",
            ].join("\n"),
          }
        },
      })

      editor.add({
        name: "tun",
        description:
          "Управление системным TUN через lifeless-tun-ctl. start/stop требуют allowControl: true и подтверждения.",
        input: {
          type: "object",
          properties: {
            action: { type: "string", enum: ["status", "start", "stop"] },
          },
          required: ["action"],
          additionalProperties: false,
        },
        options: toolOptions,
        execute: async (raw, context) => {
          const input = (raw ?? {}) as { action: "status" | "start" | "stop" }
          if (!(await L.executable(config.tunCtl))) {
            return { content: `TUN helper не найден: \`${config.tunCtl}\`` }
          }
          if (input.action !== "status") {
            if (!config.allowControl) {
              return {
                content:
                  "Управление TUN выключено. Включи `allowControl: true` в options плагина opencode-lifeless и перезапусти конфиг OpenCode.",
              }
            }
            await ctx.permission.assert({
              sessionID: context.sessionID,
              agent: context.agent,
              source: { type: "tool", messageID: context.messageID, id: context.id },
              action: "lifeless.control",
              resources: [`tun:${input.action}`],
              save: [`tun:${input.action}`],
            })
          }
          const result = await L.run("sudo", ["-n", config.tunCtl, input.action], {
            timeoutMs: 20_000,
            signal: context.signal,
          })
          return {
            content: [
              `### TUN ${input.action}`,
              "",
              "```text",
              [result.stdout.trim(), result.stderr.trim()].filter(Boolean).join("\n") || "(пусто)",
              "```",
            ].join("\n"),
          }
        },
      })

      editor.add({
        name: "switch",
        description:
          "Переключить активный транспорт: остановить оба юнита и запустить quic или tcp. Требует allowControl: true.",
        input: {
          type: "object",
          properties: {
            transport: { type: "string", enum: ["quic", "tcp"] },
          },
          required: ["transport"],
          additionalProperties: false,
        },
        options: toolOptions,
        execute: async (raw, context) => {
          const input = (raw ?? {}) as { transport: "quic" | "tcp" }
          if (!config.allowControl) {
            return {
              content:
                "Переключение выключено. Включи `allowControl: true` в options плагина opencode-lifeless и перезапусти конфиг OpenCode.",
            }
          }
          await ctx.permission.assert({
            sessionID: context.sessionID,
            agent: context.agent,
            source: { type: "tool", messageID: context.messageID, id: context.id },
            action: "lifeless.control",
            resources: [`systemd:${config.quicUnit}`, `systemd:${config.tcpUnit}`],
            save: [`systemd:${config.quicUnit}`, `systemd:${config.tcpUnit}`],
          })
          const target = input.transport === "tcp" ? config.tcpUnit : config.quicUnit
          const other = input.transport === "tcp" ? config.quicUnit : config.tcpUnit
          await L.run("systemctl", ["--user", "stop", other], { timeoutMs: 15_000, signal: context.signal })
          const result = await L.run("systemctl", ["--user", "start", target], {
            timeoutMs: 15_000,
            signal: context.signal,
          })
          await sleep(900)
          const [targetState, otherState] = await Promise.all([
            unitState(target, context.signal),
            unitState(other, context.signal),
          ])
          return {
            content: [
              `### Транспорт: ${input.transport}`,
              "",
              `- \`${target}\`: ${targetState}`,
              `- \`${other}\`: ${otherState}`,
              "",
              "```text",
              [result.stdout.trim(), result.stderr.trim()].filter(Boolean).join("\n") || "(пусто)",
              "```",
            ].join("\n"),
          }
        },
      })
    })

    const rpcRegistration = await ctx.rpc.register(Lifeless, {
      snapshot: async (_input, context) => snapshotData(config, context.signal),
      sample: async (_input, context) => sampleData(config, context.signal),
      service: async (input, context) => serviceRpc(config, input, context.signal),
      switch: async (input, context) => switchRpc(config, input, context.signal),
      tun: async (input, context) => tunRpc(config, input, context.signal),
      check: async (input, context) => checkRpc(config, input, context.signal),
    })

    await ctx.command.transform((editor) => {
      editor.add({
        name: "lifeless",
        description: "Краткий статус Lifeless VPN и разбор проблем агентом",
        execute: async ({ sessionID, prompt, delivery }) => {
          const report = await statusReport(ctx, config, AbortSignal.timeout(15_000))
          const ask =
            prompt.text?.trim() ||
            "Проверь состояние Lifeless VPN, объясни отклонения и предложи следующий шаг. Не включай TUN без необходимости."
          await ctx.session.prompt({
            ...prompt,
            sessionID,
            text: `${report}\n\n${ask}`,
            delivery,
          })
        },
      })

      editor.add({
        name: "lifeless-doctor",
        description: "Полная диагностика Lifeless VPN: порты, DNS, маршрут, egress, HTTP",
        execute: async ({ sessionID, prompt, delivery }) => {
          const report = await doctorReport(ctx, config, true, AbortSignal.timeout(60_000))
          const ask =
            prompt.text?.trim() ||
            "Разбери отчёт doctor: что сломано, что опасно, какие команды выполнить. Не меняй конфигурацию без явного согласия."
          await ctx.session.prompt({
            ...prompt,
            sessionID,
            text: `${report}\n\n${ask}`,
            delivery,
          })
        },
      })
    })

    const options = ctx.options as Options
    const cava = startCava({
      enabled: options.cava !== false,
      binary: text(options.cavaBinary, process.env.CAVA_BIN || "cava"),
      bars: typeof options.cavaBars === "number" ? options.cavaBars : 22,
      framerate: typeof options.cavaFramerate === "number" ? options.cavaFramerate : 120,
      emit: (frame) => {
        void rpcRegistration.events.emit("spectrum", frame)
      },
    })

    return () => cava.stop()
  },
})
