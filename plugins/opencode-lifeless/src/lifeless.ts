/**
 * Чистые helper-функции плагина opencode-lifeless.
 *
 * Здесь нет доступа к OpenCode API: только файлы, процессы, разбор профилей
 * и форматирование. Благодаря этому helpers можно тестировать обычным
 * `node --test` без запуска сервера OpenCode.
 */

import { execFile } from "node:child_process"
import { constants as fsConstants } from "node:fs"
import { access, readFile, stat } from "node:fs/promises"
import { isIP } from "node:net"
import { homedir } from "node:os"
import { join } from "node:path"

export const MAX_OUTPUT = 64 * 1024
export const PROFILE_MAGIC = "lifeless://v2"

export type ExecResult = {
  ok: boolean
  code: number | null
  stdout: string
  stderr: string
  timedOut: boolean
  error?: string
}

export type RunOptions = {
  timeoutMs?: number
  signal?: AbortSignal
  env?: NodeJS.ProcessEnv
}

/** Обрезает вывод процесса, чтобы tool-result не раздувал контекст модели. */
export function truncate(text: string, limit = MAX_OUTPUT): string {
  if (text.length <= limit) return text
  return `${text.slice(0, limit)}\n… обрезано ${text.length - limit} символов`
}

function asText(value: unknown): string {
  if (typeof value === "string") return value
  if (value == null) return ""
  return String(value)
}

/**
 * Запуск команды без shell. Никакой интерполяции строк: только argv.
 * Таймаут и AbortSignal пробрасываются в child_process.
 */
export function run(bin: string, args: readonly string[], options: RunOptions = {}): Promise<ExecResult> {
  const { timeoutMs = 15_000, signal, env } = options
  return new Promise((resolve) => {
    execFile(
      bin,
      [...args],
      {
        timeout: timeoutMs,
        maxBuffer: MAX_OUTPUT * 2,
        signal,
        env,
        encoding: "utf8",
      },
      (error, stdout, stderr) => {
        const err = error as (NodeJS.ErrnoException & { killed?: boolean; signal?: string }) | null
        resolve({
          ok: !error,
          code: typeof err?.code === "number" ? err.code : null,
          stdout: truncate(asText(stdout)),
          stderr: truncate(asText(stderr)),
          timedOut: Boolean(err?.killed),
          ...(error ? { error: error.message } : {}),
        })
      },
    )
  })
}

export async function executable(path: string): Promise<boolean> {
  try {
    await access(path, fsConstants.X_OK)
    return true
  } catch {
    return false
  }
}

export function expandHome(path: string): string {
  if (path === "~") return homedir()
  if (path.startsWith("~/")) return join(homedir(), path.slice(2))
  return path
}

/** Ищет бинарник lifeless: option → LIFELESS_BIN → ~/.local/bin → PATH. */
export async function resolveBinary(candidate?: string): Promise<string> {
  const explicit = candidate?.trim()
  if (explicit) return expandHome(explicit)
  const env = process.env.LIFELESS_BIN?.trim()
  if (env) return expandHome(env)
  const local = join(homedir(), ".local", "bin", "lifeless")
  if (await executable(local)) return local
  return "lifeless"
}

export function decodeProfileText(raw: string): string[] {
  const text = raw.trim()
  if (!text) throw new Error("пустой файл профиля")
  const decoded = text.startsWith("lifeless://")
    ? text
    : Buffer.from(text.replace(/-/g, "+").replace(/_/g, "/"), "base64").toString("utf8")
  const lines = decoded
    .split("\u0822")
    .map((line) => line.trim())
    .filter(Boolean)
  if (lines.length === 0) throw new Error("в профиле нет ни одной строки")
  return lines
}

export type ProfileFields = Record<string, string>

/** Разбор одной строки lifeless://v2?... без проверки секретов. */
export function parseProfileLine(line: string): ProfileFields {
  const rest = line.startsWith(PROFILE_MAGIC) ? line.slice(PROFILE_MAGIC.length) : line
  const query = rest.startsWith("?") ? rest.slice(1) : rest
  const fields: ProfileFields = {}
  for (const segment of query.split("&")) {
    if (!segment) continue
    const eq = segment.indexOf("=")
    if (eq < 0) throw new Error("поле профиля без `=`")
    const key = decodeURIComponent(segment.slice(0, eq))
    const value = decodeURIComponent(segment.slice(eq + 1))
    fields[key] = value
  }
  if (!fields.tag || !fields.addr || !fields.auth) {
    throw new Error("в профиле нет tag/addr/auth")
  }
  return fields
}

export type ProfileView = {
  index: number
  tag: string
  addr: string
  transport: string
  sni: string | null
  certfp: string | null
  group: string | null
  upMbps: number
  downMbps: number
  mode: string
  obfs: string
  auth: "<redacted>"
}

function numberOrZero(value: string | undefined): number {
  const parsed = Number(value ?? 0)
  return Number.isFinite(parsed) && parsed > 0 ? parsed : 0
}

/** Представление профиля для модели: auth никогда не попадает в вывод. */
export function redactProfile(fields: ProfileFields, index = 0): ProfileView {
  const certfp = fields.certfp?.trim()
  return {
    index,
    tag: fields.tag || "?",
    addr: fields.addr || "?",
    transport: fields.transport || "tcp",
    sni: fields.sni?.trim() || null,
    certfp: certfp ? `${certfp.slice(0, 12)}…` : null,
    group: fields.group?.trim() || null,
    upMbps: numberOrZero(fields.upmbps),
    downMbps: numberOrZero(fields.downmbps),
    mode: fields.mode || "1",
    obfs: fields.obfs || "",
    auth: "<redacted>",
  }
}

export type ProfileFileReport = {
  path: string
  mode: string | null
  profiles: ProfileView[]
  errors: string[]
}

export async function readProfileFile(path: string): Promise<ProfileFileReport> {
  let raw: string
  try {
    raw = await readFile(path, "utf8")
  } catch (error) {
    throw new Error(`не могу прочитать ${path}: ${error instanceof Error ? error.message : String(error)}`)
  }
  let mode: string | null = null
  try {
    mode = ((await stat(path)).mode & 0o777).toString(8).padStart(3, "0")
  } catch {
    mode = null
  }
  const profiles: ProfileView[] = []
  const errors: string[] = []
  const lines = decodeProfileText(raw)
  lines.forEach((line, index) => {
    try {
      profiles.push(redactProfile(parseProfileLine(line), index))
    } catch (error) {
      errors.push(`профиль #${index}: ${error instanceof Error ? error.message : String(error)}`)
    }
  })
  return { path, mode, profiles, errors }
}

/** Только адреса server host:port — без auth и прочих секретов. */
export async function profileAddresses(path: string): Promise<string[]> {
  const lines = decodeProfileText(await readFile(path, "utf8"))
  return lines
    .map((line) => {
      try {
        return parseProfileLine(line).addr
      } catch {
        return ""
      }
    })
    .filter(Boolean)
}

export function splitHostPort(addr: string): { host: string; port: number } | undefined {
  const trimmed = addr.trim()
  if (trimmed.startsWith("[")) {
    const end = trimmed.indexOf("]")
    if (end < 0 || trimmed[end + 1] !== ":") return undefined
    const host = trimmed.slice(1, end)
    const port = Number(trimmed.slice(end + 2))
    return Number.isInteger(port) && port > 0 ? { host, port } : undefined
  }
  const at = trimmed.lastIndexOf(":")
  if (at <= 0) return undefined
  const host = trimmed.slice(0, at)
  const port = Number(trimmed.slice(at + 1))
  return Number.isInteger(port) && port > 0 ? { host, port } : undefined
}

export type ApiStatus = {
  node: string
  up: number
  down: number
  channels: number
  rttMs: number
  streams: number
  errors: number
  udpAssoc: number
  udpDatagrams: number
  raw: Record<string, unknown>
}

function finiteNumber(value: unknown): number | undefined {
  return typeof value === "number" && Number.isFinite(value) ? value : undefined
}

export function parseApiStatus(value: unknown): ApiStatus | undefined {
  if (typeof value !== "object" || value === null || Array.isArray(value)) return undefined
  const object = value as Record<string, unknown>
  if (typeof object.node !== "string") return undefined
  const up = finiteNumber(object.up)
  const down = finiteNumber(object.down)
  if (up === undefined || down === undefined) return undefined
  return {
    node: object.node,
    up,
    down,
    channels: finiteNumber(object.channels) ?? 0,
    rttMs: finiteNumber(object.rtt_ms) ?? 0,
    streams: finiteNumber(object.streams) ?? 0,
    errors: finiteNumber(object.errors) ?? 0,
    udpAssoc: finiteNumber(object.udp_assoc) ?? 0,
    udpDatagrams: finiteNumber(object.udp_datagrams) ?? 0,
    raw: object,
  }
}

export function formatBytes(bytes: number): string {
  const abs = Math.abs(bytes)
  if (abs < 1024) return `${bytes} B`
  const units = ["KiB", "MiB", "GiB", "TiB"]
  let value = bytes / 1024
  let unit = 0
  while (Math.abs(value) >= 1024 && unit < units.length - 1) {
    value /= 1024
    unit += 1
  }
  return `${value.toFixed(value >= 100 ? 0 : value >= 10 ? 1 : 2)} ${units[unit]}`
}

export function formatRate(bytesPerSecond: number): string {
  if (!Number.isFinite(bytesPerSecond) || bytesPerSecond < 0) return "?"
  return `${formatBytes(bytesPerSecond)}/s`
}

export function firstIp(text: string): string | undefined {
  for (const token of text.trim().split(/\s+/)) {
    const cleaned = token.replace(/^\[|\]$/g, "").replace(/[),;]+$/, "")
    if (isIP(cleaned)) return cleaned
  }
  return undefined
}

export function routeInterface(text: string): string | undefined {
  const match = /\bdev\s+(\S+)/.exec(text)
  return match?.[1]
}

export function ssListeningOn(text: string, port: number): boolean {
  return new RegExp(`:${port}(?:\\s|$)`).test(text)
}

export function isLoopbackInterface(name: string | undefined): boolean {
  if (!name) return false
  return name === "lo" || name.startsWith("lifeless")
}
