/**
 * cava -> RPC events.
 *
 * Запускаем один stereo-процесс cava в raw/ascii режиме: первые N полос —
 * левый канал, вторые N — правый. Наружу отдаём только уровни 0..1, без
 * содержимого аудио.
 */

import { spawn, type ChildProcess } from "node:child_process"
import { readFile, readdir, unlink, writeFile } from "node:fs/promises"
import { tmpdir } from "node:os"
import { join } from "node:path"
import type { Spectrum } from "./rpc.ts"

export type CavaOptions = {
  enabled: boolean
  binary: string
  bars: number
  framerate: number
  emit: (frame: Spectrum) => void
}

export type CavaHandle = {
  stop: () => void
}

type CavaRegistry = {
  stops: Set<() => void>
}

const REGISTRY_KEY = Symbol.for("opencode-lifeless.cava.registry")
const MAX_RANGE = 1000

/** Один cava на процесс OpenCode, даже если плагин перезагружают. */
function registry(): CavaRegistry {
  const global = globalThis as typeof globalThis & { [REGISTRY_KEY]?: CavaRegistry }
  return (global[REGISTRY_KEY] ??= { stops: new Set() })
}

/** Убить cava, оставшиеся от предыдущих версий плагина с тем же PID. */
async function killStale(configPath: string): Promise<void> {
  if (process.platform !== "linux") return
  let entries: string[] = []
  try {
    entries = await readdir("/proc")
  } catch {
    return
  }
  await Promise.all(
    entries
      .filter((entry) => /^\d+$/.test(entry))
      .map(async (entry) => {
        const pid = Number(entry)
        if (pid === process.pid) return
        try {
          const cmdline = (await readFile(`/proc/${pid}/cmdline`)).toString("utf8").replace(/\0/g, " ")
          if (!cmdline.includes(configPath)) return
          process.kill(pid, "SIGTERM")
        } catch {
          // процесс уже умер/нет прав — не страшно
        }
      }),
  )
}

function configFor(bars: number, framerate: number): string {
  return `[general]
framerate = ${framerate}
bars = ${bars * 2}
bar_width = 3
bar_spacing = 1
sensitivity = 75
autosens = 1

[smoothing]
integral = 80
monstercat = 1
gravity = 120
ignore = 0
noise_reduction = 77

[output]
method = raw
raw_target = /dev/stdout
data_format = ascii
ascii_max_range = ${MAX_RANGE}
bar_delimiter = 59
frame_delimiter = 10
channels = stereo
`
}

function parseFrame(line: string, bars: number): Spectrum | undefined {
  const values = line
    .trim()
    .split(";")
    .filter(Boolean)
    .map((value) => Number(value))
  if (values.length < bars * 2) return undefined
  const normalized = values.slice(0, bars * 2).map((value) => Math.max(0, Math.min(1, value / MAX_RANGE)))
  return {
    at: Date.now(),
    left: normalized.slice(0, bars),
    right: normalized.slice(bars, bars * 2),
  }
}

export function startCava(options: CavaOptions): CavaHandle {
  const active = registry()
  for (const stop of active.stops) stop()
  active.stops.clear()

  if (!options.enabled) return { stop: () => {} }

  const bars = Math.max(4, Math.min(40, Math.floor(options.bars)))
  const framerate = Math.max(20, Math.min(120, Math.floor(options.framerate)))
  const configPath = join(tmpdir(), `opencode-lifeless-cava-${process.pid}.conf`)
  let child: ChildProcess | undefined
  let stopped = false
  let retry: ReturnType<typeof setTimeout> | undefined
  let failures = 0
  let stdout = ""
  let written = false

  const stop = () => {
    if (stopped) return
    stopped = true
    active.stops.delete(stop)
    if (retry) clearTimeout(retry)
    if (child) {
      child.kill("SIGTERM")
      child = undefined
    }
    process.off("exit", stop)
    void unlink(configPath).catch(() => {})
  }

  const start = () => {
    if (stopped) return
    if (!written) return
    let proc
    try {
      proc = spawn(options.binary, ["-p", configPath], {
        stdio: ["ignore", "pipe", "ignore"],
      })
      child = proc
    } catch {
      return
    }
    proc.on("error", () => {
      child = undefined
      if (!stopped) {
        retry = setTimeout(start, 30_000)
      }
    })
    proc.on("exit", () => {
      child = undefined
      if (stopped) return
      failures = Math.min(failures + 1, 5)
      retry = setTimeout(start, Math.min(2_000 * 2 ** (failures - 1), 30_000))
    })
    proc.stdout.setEncoding("utf8")
    proc.stdout.on("data", (chunk: string) => {
      failures = 0
      stdout += chunk
      let newline = stdout.indexOf("\n")
      while (newline >= 0) {
        const line = stdout.slice(0, newline)
        stdout = stdout.slice(newline + 1)
        const frame = parseFrame(line, bars)
        if (frame) options.emit(frame)
        newline = stdout.indexOf("\n")
      }
      // Битый/огромный поток не должен копить память.
      if (stdout.length > 16 * 1024) stdout = stdout.slice(-4096)
    })
  }

  active.stops.add(stop)
  void killStale(configPath)
    .then(() => writeFile(configPath, configFor(bars, framerate), { mode: 0o600 }))
    .then(() => {
      written = true
      process.once("exit", stop)
      start()
    })
    .catch(() => {
      // Нет временного каталога/прав — просто не запускаем визуализатор.
      stopped = true
    })

  return { stop }
}
