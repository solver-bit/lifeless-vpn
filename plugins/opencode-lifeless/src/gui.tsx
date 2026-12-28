import { For, Index, Show, batch, createEffect, createMemo, createSignal, onCleanup, onMount, type JSX } from "solid-js"
import {
  Command,
  MenuItem,
  Panel,
  Plugin,
  Slot,
  Style,
  TitlebarItem,
  usePlugin,
  type PanelTab,
} from "@opencode/plugin/gui"
import {
  Lifeless,
  type ActionResult,
  type Sample,
  type Snapshot,
  type SnapshotApi,
  type Spectrum,
} from "./rpc.ts"

type RateSample = { at: number; down: number; up: number }

const RATE_ALPHA = 0.45
const SAMPLE_INTERVAL_MS = 300
const RATE_WINDOW_MS = 60_000

type CavaPosition = "side" | "top" | "bottom" | "both"
type CavaSize = "auto" | "small" | "large"
type CavaBeat = "left" | "center" | "right"
type CavaDirection = "up" | "down"
type CavaSide = "left" | "right"

type CavaSidePrefs = {
  position: CavaPosition
  size: CavaSize
  beat: CavaBeat
  direction: CavaDirection
  frame: boolean
  color: string
}

type CavaPrefs = {
  enabled: boolean
  left: CavaSidePrefs
  right: CavaSidePrefs
}

const CAVA_DEFAULTS: CavaPrefs = {
  enabled: true,
  left: {
    position: "bottom",
    size: "auto",
    beat: "center",
    direction: "up",
    frame: true,
    color: "#6ea8fe",
  },
  right: {
    position: "bottom",
    size: "auto",
    beat: "center",
    direction: "up",
    frame: true,
    color: "#5fd38d",
  },
}
const CAVA_KEY = "opencode-lifeless.cava.prefs.v3"
const CAVA_KEY_V2 = "opencode-lifeless.cava.prefs.v2"
const CAVA_KEY_V1 = "opencode-lifeless.cava.prefs.v1"

/** Старый `side` был привязан к composer'у; переводим его в нижний угол. */
function migrateCavaPosition(position: CavaPosition): CavaPosition {
  return position === "side" ? "bottom" : position
}

function validColor(value: unknown, fallback: string): string {
  return typeof value === "string" && /^#[0-9a-f]{6}$/i.test(value) ? value : fallback
}

function validPosition(value: unknown, fallback: CavaPosition): CavaPosition {
  return value === "side" || value === "top" || value === "bottom" || value === "both" ? value : fallback
}

function validSize(value: unknown, fallback: CavaSize): CavaSize {
  return value === "auto" || value === "small" || value === "large" ? value : fallback
}

function validBeat(value: unknown, fallback: CavaBeat): CavaBeat {
  return value === "left" || value === "center" || value === "right" ? value : fallback
}

function validDirection(value: unknown, fallback: CavaDirection): CavaDirection {
  return value === "up" || value === "down" ? value : fallback
}

function normalizeCavaSide(raw: unknown, fallback: CavaSidePrefs): CavaSidePrefs {
  const value = raw && typeof raw === "object" ? (raw as Partial<CavaSidePrefs>) : {}
  return {
    position: validPosition(value.position, fallback.position),
    size: validSize(value.size, fallback.size),
    beat: validBeat(value.beat, fallback.beat),
    direction: validDirection(value.direction, fallback.direction),
    frame: typeof value.frame === "boolean" ? value.frame : fallback.frame,
    color: validColor(value.color, fallback.color),
  }
}

function cloneCavaPrefs(value: CavaPrefs): CavaPrefs {
  return { enabled: value.enabled, left: { ...value.left }, right: { ...value.right } }
}

function loadCavaPrefs(): CavaPrefs {
  if (typeof localStorage === "undefined") return cloneCavaPrefs(CAVA_DEFAULTS)
  try {
    const raw = localStorage.getItem(CAVA_KEY)
    if (raw) {
      const value = JSON.parse(raw) as Partial<CavaPrefs>
      return {
        enabled: typeof value.enabled === "boolean" ? value.enabled : CAVA_DEFAULTS.enabled,
        left: normalizeCavaSide(value.left, CAVA_DEFAULTS.left),
        right: normalizeCavaSide(value.right, CAVA_DEFAULTS.right),
      }
    }

    // v2: мигрируем старый side (у composer'а) в нижний угол панели чата.
    const v2Raw = localStorage.getItem(CAVA_KEY_V2)
    if (v2Raw) {
      const value = JSON.parse(v2Raw) as Partial<CavaPrefs>
      const migrated: CavaPrefs = {
        enabled: typeof value.enabled === "boolean" ? value.enabled : CAVA_DEFAULTS.enabled,
        left: {
          ...normalizeCavaSide(value.left, CAVA_DEFAULTS.left),
          position: migrateCavaPosition(normalizeCavaSide(value.left, CAVA_DEFAULTS.left).position),
        },
        right: {
          ...normalizeCavaSide(value.right, CAVA_DEFAULTS.right),
          position: migrateCavaPosition(normalizeCavaSide(value.right, CAVA_DEFAULTS.right).position),
        },
      }
      try {
        localStorage.setItem(CAVA_KEY, JSON.stringify(migrated))
      } catch {
        // storage может быть запрещён — миграция останется в памяти
      }
      return migrated
    }

    // v1: один общий набор настроек на оба канала.
    const legacyRaw = localStorage.getItem(CAVA_KEY_V1)
    if (legacyRaw) {
      const value = JSON.parse(legacyRaw) as Record<string, unknown>
      const position = migrateCavaPosition(validPosition(value.position, "bottom"))
      const migrated: CavaPrefs = {
        enabled: typeof value.enabled === "boolean" ? value.enabled : true,
        left: {
          position,
          size: validSize(value.size, "small"),
          beat: validBeat(value.beat, "center"),
          direction: "up",
          frame: true,
          color: validColor(value.leftColor, CAVA_DEFAULTS.left.color),
        },
        right: {
          position,
          size: validSize(value.size, "small"),
          beat: validBeat(value.beat, "center"),
          direction: "up",
          frame: true,
          color: validColor(value.rightColor, CAVA_DEFAULTS.right.color),
        },
      }
      try {
        localStorage.setItem(CAVA_KEY, JSON.stringify(migrated))
      } catch {
        // storage может быть запрещён — миграция останется в памяти
      }
      return migrated
    }
  } catch {
    // битый JSON — начинаем с дефолтов
  }
  return cloneCavaPrefs(CAVA_DEFAULTS)
}

let cavaPrefsState = loadCavaPrefs()
const cavaPrefsListeners = new Set<() => void>()

function setCavaPrefs(next: CavaPrefs) {
  cavaPrefsState = next
  if (typeof localStorage !== "undefined") {
    try {
      localStorage.setItem(CAVA_KEY, JSON.stringify(next))
    } catch {
      // приватный режим/запрет storage — настройки останутся на сессию
    }
  }
  for (const listener of cavaPrefsListeners) listener()
}

function patchCavaPrefs(patch: Partial<CavaPrefs>) {
  setCavaPrefs({ ...cavaPrefsState, ...patch })
}

function patchCavaSide(side: CavaSide, patch: Partial<CavaSidePrefs>) {
  setCavaPrefs({
    ...cavaPrefsState,
    [side]: { ...cavaPrefsState[side], ...patch },
  })
}

function useCavaPrefs() {
  const [value, setValue] = createSignal<CavaPrefs>(cavaPrefsState)
  onMount(() => {
    const listener = () => setValue(cloneCavaPrefs(cavaPrefsState))
    cavaPrefsListeners.add(listener)
    onCleanup(() => cavaPrefsListeners.delete(listener))
  })
  return value
}

const styles = `
.lv-root {
  --lv-text: var(--v2-text-text-base, currentColor);
  --lv-muted: var(--v2-text-text-muted, currentColor);
  --lv-border: var(--v2-border-border-base, currentColor);
  --lv-surface: var(--v2-background-bg-contrast, transparent);
  --lv-green: var(--v2-green-500, #5fd38d);
  --lv-blue: var(--v2-blue-500, #6ea8fe);
  --lv-orange: var(--v2-orange-500, #f5a623);
  --lv-red: var(--v2-red-500, #ff6b6b);
  display: flex;
  flex-direction: column;
  height: 100%;
  min-height: 0;
  overflow: hidden;
  color: var(--lv-text);
  font-family: inherit;
  font-size: 12px;
  line-height: 1.45;
}
.lv-root *, .lv-root *::before, .lv-root *::after { box-sizing: border-box; }
.lv-head {
  display: flex;
  align-items: center;
  gap: 8px;
  min-height: 42px;
  padding: 10px 12px;
  border-bottom: 1px solid color-mix(in srgb, var(--lv-border) 55%, transparent);
}
.lv-dot { flex: none; width: 8px; height: 8px; border-radius: 50%; background: var(--lv-muted); }
.lv-dot.is-ok { background: var(--lv-green); }
.lv-dot.is-warn { background: var(--lv-orange); }
.lv-dot.is-bad { background: var(--lv-red); }
.lv-title { flex: 1; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; font-size: 13px; font-weight: 600; }
.lv-sub { color: var(--lv-muted); font-size: 10.5px; font-variant-numeric: tabular-nums; }
.lv-icon {
  appearance: none; border: 0; background: transparent; color: var(--lv-muted);
  padding: 2px 5px; border-radius: 4px; cursor: pointer; font: inherit;
}
.lv-icon:hover { color: var(--lv-text); background: color-mix(in srgb, currentColor 10%, transparent); }
.lv-body {
  display: flex; flex-direction: column; gap: 10px;
  flex: 1; min-height: 0; padding: 10px 12px; overflow-y: auto;
  scrollbar-width: thin;
}
.lv-error { color: var(--lv-red); padding: 8px 12px; border-bottom: 1px solid color-mix(in srgb, var(--lv-red) 30%, transparent); }
.lv-section {
  border: 1px solid color-mix(in srgb, var(--lv-border) 45%, transparent);
  border-radius: 7px; background: color-mix(in srgb, var(--lv-surface) 40%, transparent);
  padding: 8px 10px;
}
.lv-section-title { color: var(--lv-muted); font-size: 10.5px; text-transform: uppercase; letter-spacing: .06em; margin-bottom: 6px; }
.lv-row { display: flex; align-items: center; gap: 7px; min-width: 0; }
.lv-row + .lv-row { margin-top: 4px; }
.lv-row .lv-label { color: var(--lv-muted); }
.lv-row .lv-value { margin-left: auto; font-variant-numeric: tabular-nums; white-space: nowrap; }
.lv-pill {
  display: inline-flex; align-items: center; gap: 5px;
  border: 1px solid color-mix(in srgb, var(--lv-border) 55%, transparent);
  border-radius: 999px; padding: 2px 7px; color: var(--lv-muted); font-size: 10.5px;
}
.lv-pill.is-on { color: var(--lv-text); border-color: color-mix(in srgb, var(--lv-green) 55%, transparent); }
.lv-pill.is-off { opacity: .65; }
.lv-cards { display: grid; grid-template-columns: repeat(3, minmax(0, 1fr)); gap: 6px; }
.lv-card { border: 1px solid color-mix(in srgb, var(--lv-border) 45%, transparent); border-radius: 7px; padding: 7px 8px; min-width: 0; }
.lv-card-label { color: var(--lv-muted); font-size: 10px; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.lv-card-value { font-size: 14px; font-variant-numeric: tabular-nums; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.lv-card-sub { color: var(--lv-muted); font-size: 10px; font-variant-numeric: tabular-nums; }
.lv-chart-wrap { position: relative; margin-top: 6px; }
.lv-chart-wrap svg { width: 100%; height: 118px; display: block; overflow: visible; }
.lv-chart-scale {
  position: absolute; top: 0; right: 0; z-index: 1;
  display: flex; align-items: center; gap: 5px;
  color: var(--lv-muted); font-size: 9.5px; font-variant-numeric: tabular-nums;
  background: color-mix(in srgb, var(--lv-surface) 70%, transparent); padding: 0 3px; border-radius: 3px;
}
.lv-chart-mode {
  appearance: none; border: 1px solid color-mix(in srgb, var(--lv-border) 55%, transparent);
  background: transparent; color: var(--lv-muted); border-radius: 3px;
  padding: 0 3px; font: inherit; font-size: 9px; line-height: 14px; cursor: pointer;
}
.lv-chart-mode:hover { color: var(--lv-text); }
.lv-chart-peaks { color: var(--lv-muted); font-size: 9.5px; margin-top: 2px; font-variant-numeric: tabular-nums; }
.lv-chart-axis {
  display: flex; justify-content: space-between; color: var(--lv-muted);
  font-size: 9.5px; font-variant-numeric: tabular-nums; margin-top: 2px;
}
.lv-chart-grid { stroke: color-mix(in srgb, var(--lv-border) 42%, transparent); stroke-width: 1; vector-effect: non-scaling-stroke; }
.lv-chart-empty {
  position: absolute; inset: 0; display: flex; align-items: center; justify-content: center;
  color: var(--lv-muted); font-size: 10.5px; pointer-events: none;
}
.lv-legend { display: flex; gap: 12px; color: var(--lv-muted); font-size: 10px; margin-top: 6px; }
.lv-legend i { display: inline-block; width: 7px; height: 7px; border-radius: 2px; margin-right: 4px; }
.lv-actions { display: flex; flex-wrap: wrap; gap: 6px; }
.lv-btn {
  appearance: none; border: 1px solid color-mix(in srgb, var(--lv-border) 55%, transparent);
  background: transparent; color: var(--lv-text); border-radius: 5px;
  padding: 4px 8px; font: inherit; font-size: 11px; cursor: pointer;
}
.lv-btn:hover:not(:disabled) { background: color-mix(in srgb, currentColor 9%, transparent); }
.lv-btn:disabled { opacity: .45; cursor: not-allowed; }
.lv-btn.is-active { border-color: var(--lv-blue); color: var(--lv-blue); }
.lv-btn.is-danger { border-color: color-mix(in srgb, var(--lv-red) 55%, transparent); color: var(--lv-red); }
.lv-notice { margin: 0; padding: 7px 8px; border-radius: 6px; background: color-mix(in srgb, currentColor 6%, transparent); white-space: pre-wrap; word-break: break-word; font-size: 10.5px; max-height: 160px; overflow: auto; }
.lv-file { border-top: 1px solid color-mix(in srgb, var(--lv-border) 30%, transparent); padding-top: 6px; margin-top: 6px; }
.lv-file:first-of-type { border-top: 0; padding-top: 0; margin-top: 0; }
.lv-file-head { display: flex; gap: 6px; align-items: baseline; min-width: 0; }
.lv-file-name { font-weight: 600; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.lv-file-mode { color: var(--lv-muted); font-size: 10px; margin-left: auto; }
.lv-profile { display: flex; align-items: baseline; gap: 6px; padding: 2px 0 0 2px; min-width: 0; }
.lv-profile-tag { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.lv-profile-meta { color: var(--lv-muted); font-size: 10px; margin-left: auto; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.lv-empty { color: var(--lv-muted); padding: 18px 12px; text-align: center; }

.lv-cava {
  position: fixed; z-index: 40; pointer-events: none;
  box-sizing: border-box;
  border: 1px solid color-mix(in srgb, currentColor 22%, transparent);
  border-radius: 8px;
  background: color-mix(in srgb, currentColor 6%, transparent);
  box-shadow: inset 0 0 18px color-mix(in srgb, currentColor 4%, transparent);
  padding: 3px 5px;
  opacity: .94;
  overflow: hidden;
}
.lv-cava.no-frame {
  border: 0;
  border-radius: 0;
  background: transparent;
  box-shadow: none;
  padding: 0;
}
.lv-cava-canvas { width: 100%; height: 100%; display: block; }
.lv-cava-open {
  appearance: none; cursor: pointer; display: inline-flex; align-items: center;
  margin-left: 8px; vertical-align: middle;
  border: 1px solid color-mix(in srgb, #6ea8fe 48%, transparent);
  border-radius: 999px;
  background: color-mix(in srgb, currentColor 9%, #6ea8fe 12%);
  color: inherit; font: inherit; font-size: 10px; line-height: 16px;
  padding: 0 8px; letter-spacing: .04em;
  opacity: .9;
}
.lv-cava-open:hover { opacity: 1; border-color: color-mix(in srgb, #6ea8fe 78%, transparent); }

.lv-cava-settings {
  display: flex; flex-direction: column; gap: 14px;
  animation: lv-cava-settings-in .32s cubic-bezier(.2, .8, .2, 1);
}
.lv-cava-tabs {
  display: flex; gap: 4px; padding: 3px;
  border: 1px solid color-mix(in srgb, currentColor 14%, transparent);
  border-radius: 8px; background: color-mix(in srgb, currentColor 4%, transparent);
}
.lv-cava-tab {
  flex: 1; appearance: none; cursor: pointer; font: inherit; font-size: 11.5px;
  border: 1px solid transparent; border-radius: 6px; padding: 6px 10px;
  color: color-mix(in srgb, currentColor 60%, transparent); background: transparent;
}
.lv-cava-tab:hover { color: inherit; }
.lv-cava-tab.is-active {
  color: inherit;
  border-color: color-mix(in srgb, currentColor 18%, transparent);
  background: color-mix(in srgb, currentColor 9%, transparent);
}
.lv-cava-setting-row {
  display: flex; align-items: center; justify-content: space-between; gap: 18px;
}
.lv-cava-setting-row + .lv-cava-setting-row {
  padding-top: 14px;
  border-top: 1px solid color-mix(in srgb, currentColor 12%, transparent);
}
.lv-cava-setting-title { font-size: 12.5px; font-weight: 600; }
.lv-cava-setting-hint { color: color-mix(in srgb, currentColor 55%, transparent); font-size: 10.5px; margin-top: 2px; max-width: 280px; }
.lv-cava-color { display: flex; align-items: center; gap: 8px; font-size: 11.5px; }
.lv-cava-color input[type="color"] {
  width: 36px; height: 26px; padding: 1px; border-radius: 6px;
  border: 1px solid color-mix(in srgb, currentColor 25%, transparent);
  background: transparent; cursor: pointer;
}
.lv-cava-settings-foot { display: flex; align-items: center; justify-content: space-between; gap: 14px; flex-wrap: wrap; }
@keyframes lv-cava-settings-in {
  from { opacity: 0; transform: translateY(10px) scale(.985); }
  to { opacity: 1; transform: translateY(0) scale(1); }
}

/* Строка состояния под composer'ом. Резервируем под неё место в доке,
   только пока она реально показана, чтобы не оставлять пустоту. */
body.lv-status-active [data-slot="session-chat-panel"] [data-component="session-composer-dock"] {
  padding-bottom: 32px !important;
}
.lv-status {
  position: fixed; z-index: 39; height: 18px;
  box-sizing: border-box; padding: 0 2px;
  align-items: center; gap: 6px;
  pointer-events: none; user-select: none;
  overflow: hidden; white-space: nowrap;
  color: color-mix(in srgb, currentColor 52%, transparent);
  font-size: 10.5px; line-height: 1;
  font-variant-numeric: tabular-nums; letter-spacing: .01em;
}
.lv-status-right { display: flex; align-items: center; gap: 6px; margin-left: auto; }
.lv-status-sep { opacity: .45; }
.lv-status-divider { opacity: .3; padding: 0 2px; }
`

function fmtBytes(value: number | undefined): string {
  if (value === undefined || !Number.isFinite(value)) return "—"
  const abs = Math.abs(value)
  if (abs < 1024) return `${Math.round(value)} B`
  const units = ["KiB", "MiB", "GiB", "TiB"]
  let out = value / 1024
  let unit = 0
  while (Math.abs(out) >= 1024 && unit < units.length - 1) {
    out /= 1024
    unit++
  }
  return `${out.toFixed(out >= 100 ? 0 : out >= 10 ? 1 : 2)} ${units[unit]}`
}

function fmtRate(value: number | undefined): string {
  return value === undefined ? "—" : `${fmtBytes(value)}/s`
}

function fmtCompactTokens(value: number): string {
  if (!Number.isFinite(value) || value <= 0) return "0"
  const units: Array<[number, string]> = [
    [1_000_000_000, "B"],
    [1_000_000, "M"],
    [1_000, "K"],
  ]
  for (const [size, suffix] of units) {
    if (value < size) continue
    const scaled = value / size
    const digits = scaled >= 100 ? 0 : 1
    return `${scaled.toFixed(digits).replace(/\.0$/, "")}${suffix}`
  }
  return String(Math.round(value))
}

function plural(count: number, one: string, few: string, many: string): string {
  const mod10 = count % 10
  const mod100 = count % 100
  if (mod10 === 1 && mod100 !== 11) return one
  if (mod10 >= 2 && mod10 <= 4 && (mod100 < 12 || mod100 > 14)) return few
  return many
}

function timeOf(at: number): string {
  return new Date(at).toLocaleTimeString("ru-RU", { hour: "2-digit", minute: "2-digit", second: "2-digit" })
}

function isOn(value: string | undefined): boolean {
  return value === "active" || value === "on" || value === "yes" || value === "true"
}

type Point = { x: number; y: number }

/** Catmull-Rom -> кубические Безье: без «пилы» между сэмплами. */
function curvePath(points: Point[]): string {
  if (points.length === 0) return ""
  if (points.length === 1) return `M${points[0].x.toFixed(2)} ${points[0].y.toFixed(2)}`
  let path = `M${points[0].x.toFixed(2)} ${points[0].y.toFixed(2)}`
  for (let i = 0; i < points.length - 1; i++) {
    const p0 = points[i - 1] ?? points[i]
    const p1 = points[i]
    const p2 = points[i + 1]
    const p3 = points[i + 2] ?? p2
    const c1x = p1.x + (p2.x - p0.x) / 6
    const c1y = p1.y + (p2.y - p0.y) / 6
    const c2x = p2.x - (p3.x - p1.x) / 6
    const c2y = p2.y - (p3.y - p1.y) / 6
    path += ` C${c1x.toFixed(2)} ${c1y.toFixed(2)} ${c2x.toFixed(2)} ${c2y.toFixed(2)} ${p2.x.toFixed(2)} ${p2.y.toFixed(2)}`
  }
  return path
}

function TrafficChart(props: { samples: RateSample[] }) {
  const [clock, setClock] = createSignal(Date.now())
  const [scale, setScale] = createSignal(1)
  const [logScale, setLogScale] = createSignal(true)
  const peak = createMemo(() =>
    Math.max(1, ...props.samples.flatMap((sample) => [sample.down, sample.up])),
  )
  let raf = 0
  let stopped = false

  const frame = () => {
    if (stopped) return
    setClock(Date.now())
    const target = peak()
    const current = scale()
    // Вверх — сразу, вниз — плавно, чтобы шкала не дёргалась на каждом сэмпле.
    setScale(target > current ? target : current + (target - current) * 0.07)
    raf = requestAnimationFrame(frame)
  }

  onMount(() => {
    raf = requestAnimationFrame(frame)
  })
  onCleanup(() => {
    stopped = true
    cancelAnimationFrame(raf)
  })

  const geometry = createMemo(() => {
    const now = clock()
    const max = scale()
    const logarithmic = logScale()
    const start = now - RATE_WINDOW_MS
    const visible = props.samples.filter((sample) => sample.at >= start - 1_000)
    if (visible.length < 2) return undefined

    const xOf = (at: number) => Math.max(0, Math.min(100, ((at - start) / RATE_WINDOW_MS) * 100))
    const yOf = (value: number) => {
      const ratio = logarithmic
        ? Math.log1p(Math.max(0, value)) / Math.log1p(max)
        : Math.max(0, value) / max
      return 40 - Math.max(0, Math.min(1, ratio)) * 34
    }

    const series = (key: "down" | "up") => {
      const points = visible.map((sample) => ({ x: xOf(sample.at), y: yOf(sample[key]) }))
      const last = points[points.length - 1]
      if (last && last.x < 99.9) points.push({ x: 100, y: last.y })
      const line = curvePath(points)
      const first = points[0]
      const area = line ? `${line} L100 40 L${first.x.toFixed(2)} 40 Z` : ""
      return { line, area, head: points[points.length - 1] }
    }

    return { down: series("down"), up: series("up") }
  })

  return (
    <div class="lv-chart-wrap">
      <div class="lv-chart-scale">
        {fmtRate(scale())}
        <button
          class="lv-chart-mode"
          title={logScale() ? "Логарифмическая шкала" : "Линейная шкала"}
          onClick={() => setLogScale((value) => !value)}
        >
          {logScale() ? "лог" : "лин"}
        </button>
      </div>
      <svg viewBox="0 0 100 44" preserveAspectRatio="none" role="img" aria-label="Скорость трафика за последнюю минуту">
        <defs>
          <linearGradient id="lv-down-fill" x1="0" y1="0" x2="0" y2="1">
            <stop offset="0%" stop-color="var(--lv-blue)" stop-opacity="0.32" />
            <stop offset="100%" stop-color="var(--lv-blue)" stop-opacity="0" />
          </linearGradient>
          <linearGradient id="lv-up-fill" x1="0" y1="0" x2="0" y2="1">
            <stop offset="0%" stop-color="var(--lv-green)" stop-opacity="0.24" />
            <stop offset="100%" stop-color="var(--lv-green)" stop-opacity="0" />
          </linearGradient>
        </defs>
        <line class="lv-chart-grid" x1="0" y1="6" x2="100" y2="6" />
        <line class="lv-chart-grid" x1="0" y1="23" x2="100" y2="23" />
        <line class="lv-chart-grid" x1="0" y1="40" x2="100" y2="40" />
        <Show when={geometry()}>
          {(shape) => (
            <>
              <path d={shape().down.area} fill="url(#lv-down-fill)" />
              <path d={shape().up.area} fill="url(#lv-up-fill)" />
              <path
                d={shape().down.line}
                fill="none"
                style={{ stroke: "var(--lv-blue)" }}
                stroke-width="1.6"
                stroke-linecap="round"
                stroke-linejoin="round"
                vector-effect="non-scaling-stroke"
              />
              <path
                d={shape().up.line}
                fill="none"
                style={{ stroke: "var(--lv-green)" }}
                stroke-width="1.3"
                stroke-linecap="round"
                stroke-linejoin="round"
                vector-effect="non-scaling-stroke"
              />
              <circle cx={shape().down.head.x} cy={shape().down.head.y} r="1.5" fill="var(--lv-blue)" />
              <circle cx={shape().up.head.x} cy={shape().up.head.y} r="1.2" fill="var(--lv-green)" />
            </>
          )}
        </Show>
      </svg>
      <Show when={!geometry()}>
        <div class="lv-chart-empty">накапливаю данные…</div>
      </Show>
      <div class="lv-chart-axis">
        <span>−60 с</span>
        <span>сейчас</span>
      </div>
    </div>
  )
}

function CavaMeter(props: {
  values: number[]
  color: string
  label: string
  direction: CavaDirection
  frame: boolean
  style?: JSX.CSSProperties
}) {
  let canvas: HTMLCanvasElement | undefined
  let ctx2d: CanvasRenderingContext2D | null = null
  let raf = 0
  let stopped = false
  let observer: ResizeObserver | undefined
  let dpr = 1
  let width = 1
  let height = 1
  let bars = 22
  let gradient: CanvasGradient | undefined
  let gradientKey = ""
  let lastDraw = 0
  let nextDraw = 0
  const target = new Float32Array(40)
  const current = new Float32Array(40)

  createEffect(() => {
    const values = props.values
    bars = Math.max(4, Math.min(40, values.length || 22))
    target.fill(0)
    for (let i = 0; i < bars; i++) target[i] = Math.max(0, Math.min(1, values[i] ?? 0))
  })

  const resize = () => {
    if (!canvas) return
    const rect = canvas.getBoundingClientRect()
    dpr = Math.max(1, Math.min(3, window.devicePixelRatio || 1))
    width = Math.max(1, Math.floor(rect.width * dpr))
    height = Math.max(1, Math.floor(rect.height * dpr))
    canvas.width = width
    canvas.height = height
    gradient = undefined
  }

  const draw = (now: number) => {
    if (!canvas || !ctx2d) return
    const dt = lastDraw ? Math.min(0.05, Math.max(0.001, (now - lastDraw) / 1000)) : 1 / 60
    lastDraw = now
    // Спад сглаживаем, а рост отдаём сразу — пики не отстают от музыки.
    const alpha = 1 - Math.exp(-dt * 40)

    ctx2d.clearRect(0, 0, width, height)
    const gap = 1.5 * dpr
    const barWidth = Math.max(1, (width - gap * (bars - 1)) / bars)
    const down = props.direction === "down"
    const key = `${props.color}|${height}|${dpr}|${down ? 1 : 0}`
    if (!gradient || key !== gradientKey) {
      gradient = down
        ? ctx2d.createLinearGradient(0, 0, 0, height)
        : ctx2d.createLinearGradient(0, height, 0, 0)
      gradient.addColorStop(0, `${props.color}33`)
      gradient.addColorStop(0.65, `${props.color}bb`)
      gradient.addColorStop(1, props.color)
      gradientKey = key
    }
    ctx2d.fillStyle = gradient
    ctx2d.beginPath()
    for (let i = 0; i < bars; i++) {
      if (target[i] > current[i]) current[i] = target[i]
      else current[i] += (target[i] - current[i]) * alpha
      const value = current[i] < 0.015 ? 0 : current[i]
      const barHeight = Math.max(1, value * (height - 3 * dpr))
      const x = i * (barWidth + gap)
      const y = down ? dpr : height - dpr - barHeight
      ctx2d.roundRect(
        x,
        y,
        Math.max(1, barWidth),
        barHeight,
        down ? [0, 0, 2 * dpr, 2 * dpr] : [2 * dpr, 2 * dpr, 0, 0],
      )
    }
    ctx2d.fill()
  }

  const frame = (now: number) => {
    if (stopped) return
    if (!nextDraw) nextDraw = now
    // На 144/180 Гц не рисуем чаще 120 fps — так меньше нагрузка без потери плавности.
    if (now >= nextDraw) {
      draw(now)
      nextDraw += 1000 / 120
      if (nextDraw < now) nextDraw = now + 1000 / 120
    }
    raf = requestAnimationFrame(frame)
  }

  onMount(() => {
    if (!canvas) return
    ctx2d = canvas.getContext("2d", { alpha: true, desynchronized: true })
    resize()
    observer = new ResizeObserver(resize)
    observer.observe(canvas)
    raf = requestAnimationFrame(frame)
  })

  onCleanup(() => {
    stopped = true
    cancelAnimationFrame(raf)
    observer?.disconnect()
  })

  return (
    <div class={`lv-cava ${props.frame ? "" : "no-frame"}`} style={props.style} title={props.label}>
      <canvas
        ref={(element) => {
          canvas = element
        }}
        class="lv-cava-canvas"
        role="img"
        aria-label={props.label}
      />
    </div>
  )
}

function CavaHeaderButton() {
  const ctx = usePlugin()
  return (
    <button class="lv-cava-open" title="Настройки cava" onClick={() => openCavaSettings(ctx)}>
      cava ⚙
    </button>
  )
}

type StatusUsage = {
  input: number
  output: number
  reasoning: number
  cache: { read: number; write: number }
}

type StatusAssistant = {
  tokens?: StatusUsage
  time: { created: number; firstToken?: number; streamed?: number; completed?: number }
  model: { id: string; providerID: string }
}

type StatusMetrics = {
  steps: number
  actions: number
  rate: number
  total: number
  cache: number
  context: number
  running: boolean
}

type StatusPlacement = { left: number; top: number; width: number }

function statusUsageTotal(tokens: StatusUsage | undefined): number {
  if (!tokens) return 0
  return tokens.input + tokens.output + tokens.reasoning + tokens.cache.read + tokens.cache.write
}

/**
 * Строка под composer'ом в стиле DeepSeek: шаги, действия, скорость,
 * суммарные токены, кэш и заполнение контекста. Живёт отдельно от cava.
 */
function SessionStatusDock() {
  const ctx = usePlugin()
  const [clock, setClock] = createSignal(Date.now())
  const [placement, setPlacement] = createSignal<StatusPlacement | undefined>()
  let lastPlacement: StatusPlacement | undefined

  const metrics = createMemo(() => {
    const now = clock()
    const session = ctx.sessions.current()
    if (!session) return undefined

    const data = session.server.data
    const info = data.session.get(session.id)
    if (!info) return undefined
    const messages = data.session.message.list(session.id)

    let steps = 0
    let actions = 0
    for (const message of messages) {
      if (message.type !== "assistant") continue
      steps++
      for (const part of message.content) {
        if (part.type === "tool") actions++
      }
    }

    // Последний assistant с токенами после последнего завершённого сжатия:
    // он отражает текущее заполнение контекста, а не всю историю сессии.
    let boundary = messages.length
    for (let index = messages.length - 1; index >= 0; index--) {
      const message = messages[index]
      if (message.type === "compaction" && message.status === "completed") {
        boundary = index
        break
      }
    }
    let usage: StatusAssistant | undefined
    for (let index = boundary - 1; index >= 0; index--) {
      const message = messages[index]
      if (message.type === "assistant" && message.tokens) {
        usage = message as StatusAssistant
        break
      }
    }

    const tokens = info.tokens
    const cacheBase = tokens.input + tokens.cache.read + tokens.cache.write
    const cachePercent = cacheBase > 0 ? Math.round((tokens.cache.read / cacheBase) * 100) : 0

    let rate = 0
    if (usage?.tokens) {
      const generated = usage.tokens.output + usage.tokens.reasoning
      const started = usage.time.firstToken ?? usage.time.streamed ?? usage.time.created
      const ended = usage.time.completed ?? now
      const seconds = Math.max(0.25, (ended - started) / 1000)
      if (generated > 0) rate = generated / seconds
    }

    const modelRef = usage?.model ?? info.model
    const models = data.location.model.list(session.location)
    const model = modelRef
      ? models?.find(
          (entry) =>
            entry.providerID === modelRef.providerID &&
            (entry.modelID === modelRef.id || entry.id === modelRef.id),
        )
      : undefined
    const contextTotal = statusUsageTotal(usage?.tokens)
    const contextLimit = model?.limit.context ?? 0
    const contextPercent = contextLimit > 0 ? Math.round((contextTotal / contextLimit) * 100) : 0

    return {
      steps,
      actions,
      rate,
      total: statusUsageTotal(tokens),
      cache: cachePercent,
      context: contextPercent,
      running: data.session.status(session.id) === "running",
    } satisfies StatusMetrics
  })

  const measure = () => {
    const session = ctx.sessions.current()
    const editor = [...document.querySelectorAll<HTMLElement>('[contenteditable="true"]')].find((element) => {
      const rect = element.getBoundingClientRect()
      return rect.width > 280 && rect.height > 20 && rect.bottom > innerHeight * 0.7
    })
    const form = editor?.closest("form")
    const active = !!session && !!form

    // Резерв под строку включаем только когда есть composer и сессия.
    document.body.classList.toggle("lv-status-active", active)
    if (!active || !form) {
      lastPlacement = undefined
      setPlacement(undefined)
      return
    }

    const panel = document.querySelector('[data-slot="session-chat-panel"]')?.getBoundingClientRect()
    const rect = form.getBoundingClientRect()
    if (!panel || panel.width < 200 || rect.width < 200) {
      lastPlacement = undefined
      setPlacement(undefined)
      return
    }

    const height = 18
    const width = Math.round(Math.min(rect.width, panel.width - 16))
    const left = Math.round(Math.max(panel.left + 8, Math.min(panel.right - width - 8, rect.left)))
    const preferred = rect.bottom + 8
    const top = Math.round(
      preferred + height <= panel.bottom - 4 ? preferred : panel.bottom - height - 4,
    )
    const next = { left, top, width }
    if (
      lastPlacement &&
      lastPlacement.left === next.left &&
      lastPlacement.top === next.top &&
      lastPlacement.width === next.width
    ) {
      return
    }
    lastPlacement = next
    setPlacement(next)
  }

  onMount(() => {
    measure()
    const measureTimer = setInterval(measure, 250)
    const clockTimer = setInterval(() => setClock(Date.now()), 1000)
    const observer = new ResizeObserver(() => measure())
    observer.observe(document.documentElement)
    window.addEventListener("resize", measure)
    onCleanup(() => {
      clearInterval(measureTimer)
      clearInterval(clockTimer)
      window.removeEventListener("resize", measure)
      observer.disconnect()
      document.body.classList.remove("lv-status-active")
    })
  })

  const steps = () => metrics()?.steps ?? 0
  const actions = () => metrics()?.actions ?? 0
  const rate = () => Math.round(metrics()?.rate ?? 0)
  const total = () => fmtCompactTokens(metrics()?.total ?? 0)
  const cache = () => metrics()?.cache ?? 0
  const context = () => metrics()?.context ?? 0
  const running = () => metrics()?.running ?? false

  const style = (): JSX.CSSProperties => {
    const spot = placement()
    if (!spot) return { display: "none" }
    return {
      display: "flex",
      left: `${spot.left}px`,
      top: `${spot.top}px`,
      width: `${spot.width}px`,
    }
  }

  return (
    <div class="lv-status" style={style()} aria-hidden="true">
      <span>{steps()} {plural(steps(), "шаг", "шага", "шагов")}</span>
      <span class="lv-status-sep">•</span>
      <span>{actions()} {plural(actions(), "действие", "действия", "действий")}</span>
      <span class="lv-status-sep">•</span>
      <span classList={{ "lv-status-live": running() }}>{rate()} ток./с</span>
      <span class="lv-status-right">
        <span>{total()} ток.</span>
        <span class="lv-status-sep">•</span>
        <span>Кэш {cache()}%</span>
        <span class="lv-status-divider">|</span>
        <span>{context()}%</span>
      </span>
    </div>
  )
}

type CavaPlacement = {
  key: string
  side: CavaSide
  position: Exclude<CavaPosition, "both">
  left: number
  top: number
  width: number
  height: number
}

function CavaDock() {
  const ctx = usePlugin()
  const prefs = useCavaPrefs()
  const [left, setLeft] = createSignal<number[]>([])
  const [right, setRight] = createSignal<number[]>([])
  const [visible, setVisible] = createSignal(false)
  const [placements, setPlacements] = createSignal<CavaPlacement[]>([])
  let lastPlacements: CavaPlacement[] = []
  let lastPanel: DOMRect | undefined
  let unsubscribe: (() => void) | undefined
  let resizeObserver: ResizeObserver | undefined
  let stopped = false
  let last = 0

  const measure = () => {
    const current = prefs()
    const editorElement = [...document.querySelectorAll('[contenteditable="true"]')].find((element) => {
      const rect = element.getBoundingClientRect()
      return rect.width > 280 && rect.height > 20 && rect.bottom > innerHeight * 0.7
    })

    // Основа — панель чата. Если её нет, пробуем стабильный ancestor
    // composer'а (не сам composer), а в крайнем случае — последний rect.
    const panelRect =
      document.querySelector('[data-slot="session-chat-panel"]')?.getBoundingClientRect() ??
      (() => {
        const editorWidth = editorElement?.getBoundingClientRect().width ?? 0
        let node = editorElement?.parentElement
        while (node && node !== document.body) {
          const rect = node.getBoundingClientRect()
          if (rect.width >= editorWidth + 80 && rect.height >= innerHeight * 0.35) return rect
          node = node.parentElement
        }
        return undefined
      })()
    if (panelRect && panelRect.width > 0 && panelRect.height > 0) lastPanel = panelRect
    const panel = panelRect ?? lastPanel
    if (!panel) return

    const composer =
      editorElement?.closest("form")?.getBoundingClientRect() ??
      editorElement?.getBoundingClientRect()
    const leftGap = composer ? composer.left - panel.left - 16 : panel.width / 2 - 8
    const rightGap = composer ? panel.right - composer.right - 16 : panel.width / 2 - 8

    const clampX = (value: number, width: number) =>
      Math.max(panel.left + 4, Math.min(panel.right - width - 4, value))
    const clampY = (value: number, height: number) =>
      Math.max(panel.top + 4, Math.min(panel.bottom - height - 4, value))

    const place = (
      side: CavaSide,
      sidePrefs: CavaSidePrefs,
      position: Exclude<CavaPosition, "both">,
    ): CavaPlacement => {
      const sideGap = side === "left" ? leftGap : rightGap
      const sideFits = sideGap >= 96
      const widthLimit = Math.max(48, panel.width - 24)
      let width: number
      if (sidePrefs.size === "small") {
        width = 190
      } else if (sidePrefs.size === "large") {
        width = 300
      } else {
        width = sideFits
          ? Math.max(96, Math.min(320, sideGap - 8))
          : Math.max(96, Math.min(320, panel.width * (position === "side" ? 0.2 : 0.28)))
      }
      if (sideFits) width = Math.min(width, Math.max(96, sideGap - 8))
      width = Math.round(Math.min(width, widthLimit, innerWidth - 16))

      let height: number
      if (sidePrefs.size === "small") {
        height = 36
      } else if (sidePrefs.size === "large") {
        height = 150
      } else {
        height = Math.max(30, Math.min(120, width * 0.22))
      }
      height = Math.round(Math.min(height, panel.height - 16, innerHeight - 16))

      // Углы панели чата, а не composer'а: при переключении чата/субагента
      // метры остаются на месте, даже если поле ввода исчезло.
      const x = side === "left" ? panel.left + 12 : panel.right - width - 12
      let y: number
      if (position === "top") {
        y = panel.top + 12
      } else if (position === "bottom") {
        // Нижние углы панели: если сбоку от composer'а есть место —
        // прижимаем к низу, иначе поднимаем над полем ввода.
        y = composer && !sideFits ? composer.top - height - 8 : panel.bottom - height - 12
      } else {
        y = panel.top + (panel.height - height) / 2
      }

      return {
        key: `${side}-${position}`,
        side,
        position,
        left: Math.round(clampX(x, width)),
        top: Math.round(clampY(y, height)),
        width,
        height,
      }
    }

    const build = (side: CavaSide): CavaPlacement[] => {
      const sidePrefs = current[side]
      if (sidePrefs.position === "both") {
        return [place(side, sidePrefs, "top"), place(side, sidePrefs, "bottom")]
      }
      return [place(side, sidePrefs, sidePrefs.position)]
    }

    const next = [...build("left"), ...build("right")]
    const same =
      next.length === lastPlacements.length &&
      next.every((placement, index) => {
        const previous = lastPlacements[index]
        return (
          previous.key === placement.key &&
          previous.left === placement.left &&
          previous.top === placement.top &&
          previous.width === placement.width &&
          previous.height === placement.height
        )
      })
    if (same) return
    lastPlacements = next
    setPlacements(next)
  }

  const subscribe = () => {
    if (stopped) return
    try {
      unsubscribe = ctx.client.rpc(Lifeless).events.on("spectrum", (event) => {
        const data = event.data as Spectrum
        last = Date.now()
        batch(() => {
          setLeft(data.left)
          setRight(data.right)
          setVisible(true)
        })
      })
    } catch {
      unsubscribe = undefined
    }
  }

  onMount(() => {
    subscribe()
    measure()
    resizeObserver = new ResizeObserver(() => measure())
    resizeObserver.observe(document.documentElement)
    const measureTimer = setInterval(measure, 250)
    window.addEventListener("resize", measure)
    const watchdog = setInterval(() => {
      if (stopped) return
      if (Date.now() - last < 5_000) return
      unsubscribe?.()
      unsubscribe = undefined
      last = Date.now()
      subscribe()
    }, 5_000)
    onCleanup(() => {
      stopped = true
      clearInterval(watchdog)
      clearInterval(measureTimer)
      window.removeEventListener("resize", measure)
      resizeObserver?.disconnect()
      unsubscribe?.()
    })
  })

  createEffect(() => {
    prefs()
    measure()
  })

  const ordered = (values: number[], beat: CavaBeat) => {
    if (beat === "right") return [...values].reverse()
    if (beat !== "center" || values.length < 3) return values
    // По центру: низкие частоты в середине, высокие — по краям.
    const count = values.length
    const middle = (count - 1) / 2
    const order = Array.from({ length: count }, (_, index) => index).sort(
      (a, b) => Math.abs(a - middle) - Math.abs(b - middle) || a - b,
    )
    const result = new Array<number>(count)
    order.forEach((position, band) => {
      result[position] = values[band] ?? 0
    })
    return result
  }

  return (
    <Show when={visible() && prefs().enabled}>
      <Index each={placements()}>
        {(slot) => {
          const sidePrefs = () => prefs()[slot().side]
          return (
            <CavaMeter
              values={ordered(slot().side === "left" ? left() : right(), sidePrefs().beat)}
              color={sidePrefs().color}
              direction={slot().position === "top" ? "down" : sidePrefs().direction}
              frame={sidePrefs().frame}
              label={`cava · ${slot().side === "left" ? "левый" : "правый"} канал`}
              style={{
                left: `${slot().left}px`,
                top: `${slot().top}px`,
                width: `${slot().width}px`,
                height: `${slot().height}px`,
              }}
            />
          )
        }}
      </Index>
    </Show>
  )
}

function openCavaSettings(ctx: {
  dialogs: {
    open(render: (dialog: { close: () => void }) => JSX.Element, options?: { replace?: boolean }): unknown
  }
}) {
  ctx.dialogs.open((dialog) => <CavaSettings close={() => dialog.close()} />)
}

function CavaSettings(props: { close: () => void }) {
  const ctx = usePlugin()
  const prefs = useCavaPrefs()
  const [side, setSide] = createSignal<CavaSide>("left")
  const current = () => prefs()[side()]
  const other = () => (side() === "left" ? "right" : "left")
  const update = (patch: Partial<CavaSidePrefs>) => patchCavaSide(side(), patch)

  return (
    <ctx.ui.Dialog
      title="Cava"
      description="Левый и правый эквалайзеры настраиваются отдельно. Размер «Авто» подстраивается под окно и боковые панели."
      size="fit"
      footer={
        <ctx.ui.Button variant="contrast" onClick={props.close}>
          Готово
        </ctx.ui.Button>
      }
    >
      <div class="lv-cava-settings">
        <div class="lv-cava-setting-row">
          <div>
            <div class="lv-cava-setting-title">Показывать эквалайзеры</div>
            <div class="lv-cava-setting-hint">Скрыть не останавливает фоновый процесс cava.</div>
          </div>
          <ctx.ui.Switch
            label="Показывать эквалайзеры"
            hideLabel
            checked={prefs().enabled}
            onChange={(checked) => patchCavaPrefs({ enabled: checked })}
          />
        </div>

        <div class="lv-cava-tabs" role="tablist" aria-label="Канал эквалайзера">
          <button
            class={`lv-cava-tab ${side() === "left" ? "is-active" : ""}`}
            role="tab"
            aria-selected={side() === "left"}
            onClick={() => setSide("left")}
          >
            Левый канал
          </button>
          <button
            class={`lv-cava-tab ${side() === "right" ? "is-active" : ""}`}
            role="tab"
            aria-selected={side() === "right"}
            onClick={() => setSide("right")}
          >
            Правый канал
          </button>
        </div>

        <div class="lv-cava-setting-row">
          <div>
            <div class="lv-cava-setting-title">Расположение</div>
            <div class="lv-cava-setting-hint">Сбоку — по центру боковых сторон панели чата; сверху/снизу — верхние/нижние углы панели. «Сверху и снизу» даёт два метра для этого канала.</div>
          </div>
          <ctx.ui.Select
            label="Расположение"
            options={[
              { value: "side", label: "Сбоку у ввода" },
              { value: "bottom", label: "Снизу окна" },
              { value: "top", label: "Сверху окна" },
              { value: "both", label: "Сверху и снизу" },
            ]}
            value={current().position}
            onChange={(value) => update({ position: validPosition(value, current().position) })}
          />
        </div>

        <div class="lv-cava-setting-row">
          <div>
            <div class="lv-cava-setting-title">Размер</div>
            <div class="lv-cava-setting-hint">«Авто» занимает свободное место и меняется при перетаскивании панелей; малый — 190×36, большой — 300×150.</div>
          </div>
          <ctx.ui.Select
            label="Размер"
            options={[
              { value: "auto", label: "Авто по месту" },
              { value: "small", label: "Малый 190×36" },
              { value: "large", label: "Большой 300×150" },
            ]}
            value={current().size}
            onChange={(value) => update({ size: validSize(value, current().size) })}
          />
        </div>

        <div class="lv-cava-setting-row">
          <div>
            <div class="lv-cava-setting-title">Основной бит</div>
            <div class="lv-cava-setting-hint">Где рисовать низкие частоты: слева, по центру или справа.</div>
          </div>
          <ctx.ui.Select
            label="Основной бит"
            options={[
              { value: "left", label: "Слева" },
              { value: "center", label: "По центру" },
              { value: "right", label: "Справа" },
            ]}
            value={current().beat}
            onChange={(value) => update({ beat: validBeat(value, current().beat) })}
          />
        </div>

        <div class="lv-cava-setting-row">
          <div>
            <div class="lv-cava-setting-title">Направление</div>
            <div class="lv-cava-setting-hint">
              Снизу вверх — как обычно; сверху вниз — столбики растут от верхнего края. Для позиции «Сверху окна» всегда сверху вниз.
            </div>
          </div>
          <ctx.ui.Select
            label="Направление"
            disabled={current().position === "top"}
            options={[
              { value: "up", label: "Снизу вверх" },
              { value: "down", label: "Сверху вниз" },
            ]}
            value={current().position === "top" ? "down" : current().direction}
            onChange={(value) => update({ direction: validDirection(value, current().direction) })}
          />
        </div>

        <div class="lv-cava-setting-row">
          <div>
            <div class="lv-cava-setting-title">Рамка</div>
            <div class="lv-cava-setting-hint">Фон, граница и скругление вокруг эквалайзера.</div>
          </div>
          <ctx.ui.Switch
            label="Рамка"
            hideLabel
            checked={current().frame}
            onChange={(checked) => update({ frame: checked })}
          />
        </div>

        <div class="lv-cava-setting-row">
          <div>
            <div class="lv-cava-setting-title">Цвет</div>
            <div class="lv-cava-setting-hint">Цвет столбиков этого канала.</div>
          </div>
          <label class="lv-cava-color">
            <span>{side() === "left" ? "Левый" : "Правый"}</span>
            <input
              type="color"
              value={current().color}
              onInput={(event) => update({ color: event.currentTarget.value })}
            />
          </label>
        </div>

        <div class="lv-cava-settings-foot">
          <ctx.ui.Button size="small" onClick={() => patchCavaSide(other(), current())}>
            Скопировать на {side() === "left" ? "правый" : "левый"}
          </ctx.ui.Button>
          <span class="lv-cava-setting-hint">Настройки сохраняются в localStorage этого окна.</span>
        </div>
      </div>
    </ctx.ui.Dialog>
  )
}

function VpnPanel() {
  const ctx = usePlugin()
  const [snap, setSnap] = createSignal<Snapshot>()
  const [live, setLive] = createSignal<Sample>()
  const [rates, setRates] = createSignal<RateSample[]>([])
  const [error, setError] = createSignal("")
  const [notice, setNotice] = createSignal("")
  const [busy, setBusy] = createSignal("")
  let sampleTimer: ReturnType<typeof setTimeout> | undefined
  let fullTimer: ReturnType<typeof setInterval> | undefined
  let stopped = false
  let counters = { up: 0, down: 0, at: 0, valid: false }
  let ema = { down: 0, up: 0, valid: false }

  const applySample = (sample: Sample) => {
    if (stopped) return
    setLive(sample)
    if (!sample.api.ok || typeof sample.api.up !== "number" || typeof sample.api.down !== "number") {
      counters.valid = false
      return
    }
    const up = sample.api.up
    const down = sample.api.down
    if (counters.valid && sample.at > counters.at) {
      const seconds = (sample.at - counters.at) / 1000
      if (seconds >= 0.15) {
        if (down >= counters.down && up >= counters.up) {
          const rawDown = (down - counters.down) / seconds
          const rawUp = (up - counters.up) / seconds
          if (ema.valid) {
            ema.down = ema.down * (1 - RATE_ALPHA) + rawDown * RATE_ALPHA
            ema.up = ema.up * (1 - RATE_ALPHA) + rawUp * RATE_ALPHA
          } else {
            ema = { down: rawDown, up: rawUp, valid: true }
          }
          const at = sample.at
          setRates((current) =>
            [...current.filter((row) => at - row.at <= RATE_WINDOW_MS + 5_000), { at, down: ema.down, up: ema.up }].slice(-280),
          )
        } else {
          // Счётчики сбросились (рестарт клиента/соединения) — не рисуем отрицательный всплеск.
          ema.valid = false
          setRates([])
        }
      }
    }
    counters = { up, down, at: sample.at, valid: true }
  }

  const sampleOnce = async () => {
    try {
      const sample = (await ctx.client.rpc(Lifeless).sample({})) as Sample
      if (stopped) return
      setError("")
      applySample(sample)
    } catch (cause) {
      if (!stopped) setError(cause instanceof Error ? cause.message : String(cause))
    }
  }

  const sampleLoop = async () => {
    if (stopped) return
    await sampleOnce()
    if (!stopped) sampleTimer = setTimeout(() => void sampleLoop(), SAMPLE_INTERVAL_MS)
  }

  const refreshFull = async () => {
    try {
      const next = (await ctx.client.rpc(Lifeless).snapshot({})) as Snapshot
      if (stopped) return
      setSnap(next)
      setError("")
      if (!live() && next.api.ok) setLive({ at: next.at, api: next.api })
    } catch (cause) {
      if (!stopped) setError(cause instanceof Error ? cause.message : String(cause))
    }
  }

  const refresh = async () => {
    await Promise.all([refreshFull(), sampleOnce()])
  }

  onMount(() => {
    void refreshFull()
    void sampleLoop()
    fullTimer = setInterval(() => void refreshFull(), 5_000)
  })

  onCleanup(() => {
    stopped = true
    if (sampleTimer) clearTimeout(sampleTimer)
    if (fullTimer) clearInterval(fullTimer)
  })

  const control = async (label: string, call: () => Promise<ActionResult>) => {
    if (busy()) return
    setBusy(label)
    setNotice("")
    try {
      const result = await call()
      setNotice(result.content)
      await refresh()
    } catch (cause) {
      setError(cause instanceof Error ? cause.message : String(cause))
    } finally {
      setBusy("")
    }
  }

  const status = createMemo(() => snap())
  const apiData = createMemo<SnapshotApi | undefined>(() => live()?.api ?? status()?.api)
  const updatedAt = createMemo(() => live()?.at ?? status()?.at ?? 0)
  const latest = createMemo(() => rates()[rates().length - 1])
  const peakDown = createMemo(() => Math.max(0, ...rates().map((sample) => sample.down)))
  const peakUp = createMemo(() => Math.max(0, ...rates().map((sample) => sample.up)))
  const running = createMemo(() => {
    const current = status()
    return !!current && (isOn(current.quic) || isOn(current.tcp)) && apiData()?.ok === true
  })
  const dotClass = createMemo(() => {
    const current = status()
    if (!current) return "lv-dot"
    if (running()) return "lv-dot is-ok"
    if (isOn(current.quic) || isOn(current.tcp)) return "lv-dot is-warn"
    return "lv-dot is-bad"
  })
  const allowControl = createMemo(() => status()?.allowControl === true)
  const quicActive = createMemo(() => isOn(status()?.quic))
  const tcpActive = createMemo(() => isOn(status()?.tcp))
  const tunOn = createMemo(() => isOn(status()?.tun))

  return (
    <div class="lv-root">
      <div class="lv-head">
        <span class={dotClass()} />
        <div class="lv-title">Lifeless VPN</div>
        <Show when={updatedAt()}>
          <span class="lv-sub">{timeOf(updatedAt())}</span>
        </Show>
        <button class="lv-icon" title="Обновить" onClick={() => void refresh()}>
          ↻
        </button>
      </div>

      <Show when={error()}>
        <div class="lv-error">{error()}</div>
      </Show>

      <Show
        when={status()}
        fallback={<div class="lv-empty">{error() ? "Нет данных" : "Подключаюсь к локальному API…"}</div>}
      >
        {(current) => (
          <div class="lv-body">
            <div class="lv-row">
              <span class={`lv-pill ${quicActive() ? "is-on" : "is-off"}`}>
                <span class={quicActive() ? "lv-dot is-ok" : "lv-dot"} style={{ width: "5px", height: "5px" }} />
                QUIC
              </span>
              <span class={`lv-pill ${tcpActive() ? "is-on" : "is-off"}`}>
                <span class={tcpActive() ? "lv-dot is-ok" : "lv-dot"} style={{ width: "5px", height: "5px" }} />
                TCP
              </span>
              <span class={`lv-pill ${tunOn() ? "is-on" : "is-off"}`}>TUN {current().tun}</span>
              <span class="lv-sub" style={{ "margin-left": "auto" }}>
                {current().version ?? current().binary.split("/").pop()}
              </span>
            </div>

            <Show
              when={apiData()?.ok}
              fallback={
                <div class="lv-section">
                  <div class="lv-section-title">API</div>
                  <div class="lv-error" style={{ padding: 0, border: 0 }}>
                    {apiData()?.error ?? "нет ответа"}
                  </div>
                </div>
              }
            >
              <div class="lv-cards">
                <div class="lv-card">
                  <div class="lv-card-label">RTT</div>
                  <div class="lv-card-value">{apiData()?.rttMs ?? "—"} мс</div>
                  <div class="lv-card-sub">{apiData()?.node}</div>
                </div>
                <div class="lv-card">
                  <div class="lv-card-label">Каналы</div>
                  <div class="lv-card-value">{apiData()?.channels ?? "—"}</div>
                  <div class="lv-card-sub">{apiData()?.streams ?? 0} потоков</div>
                </div>
                <div class="lv-card">
                  <div class="lv-card-label">Ошибки</div>
                  <div class="lv-card-value">{apiData()?.errors ?? 0}</div>
                  <div class="lv-card-sub">
                    UDP {apiData()?.udpAssoc ?? 0}/{apiData()?.udpDatagrams ?? 0}
                  </div>
                </div>
              </div>

              <div class="lv-cards">
                <div class="lv-card">
                  <div class="lv-card-label">↓ всего</div>
                  <div class="lv-card-value">{fmtBytes(apiData()?.down)}</div>
                </div>
                <div class="lv-card">
                  <div class="lv-card-label">↑ всего</div>
                  <div class="lv-card-value">{fmtBytes(apiData()?.up)}</div>
                </div>
                <div class="lv-card">
                  <div class="lv-card-label">сейчас</div>
                  <div class="lv-card-value">{fmtRate(latest()?.down)}</div>
                  <div class="lv-card-sub">↑ {fmtRate(latest()?.up)}</div>
                </div>
              </div>

              <div class="lv-section">
                <div class="lv-section-title">Трафик · 60 с</div>
                <TrafficChart samples={rates()} />
                <div class="lv-legend">
                  <span><i style={{ background: "var(--lv-blue)" }} />↓ {fmtRate(latest()?.down)}</span>
                  <span><i style={{ background: "var(--lv-green)" }} />↑ {fmtRate(latest()?.up)}</span>
                </div>
                <div class="lv-chart-peaks">
                  пик за минуту: ↓ {fmtRate(peakDown())} · ↑ {fmtRate(peakUp())}
                </div>
              </div>
            </Show>

            <div class="lv-section">
              <div class="lv-section-title">Управление {allowControl() ? "" : "· read-only"}</div>
              <div class="lv-actions">
                <button
                  class={`lv-btn ${quicActive() ? "is-active" : ""}`}
                  disabled={!allowControl() || !!busy()}
                  onClick={() =>
                    void control("switch", () => ctx.client.rpc(Lifeless).switch({ transport: "quic" }) as Promise<ActionResult>)
                  }
                >
                  QUIC
                </button>
                <button
                  class={`lv-btn ${tcpActive() ? "is-active" : ""}`}
                  disabled={!allowControl() || !!busy()}
                  onClick={() =>
                    void control("switch", () => ctx.client.rpc(Lifeless).switch({ transport: "tcp" }) as Promise<ActionResult>)
                  }
                >
                  TCP
                </button>
                <button
                  class={`lv-btn ${tunOn() ? "is-danger" : ""}`}
                  disabled={!allowControl() || !!busy()}
                  onClick={() =>
                    void control("tun", () =>
                      ctx.client.rpc(Lifeless).tun({ action: tunOn() ? "stop" : "start" }) as Promise<ActionResult>,
                    )
                  }
                >
                  {tunOn() ? "Выключить TUN" : "Включить TUN"}
                </button>
                <button
                  class="lv-btn"
                  disabled={!!busy()}
                  onClick={() =>
                    void control("check", () => ctx.client.rpc(Lifeless).check({}) as Promise<ActionResult>)
                  }
                >
                  check
                </button>
              </div>
              <Show when={busy()}>
                <div class="lv-sub" style={{ "margin-top": "6px" }}>выполняю: {busy()}…</div>
              </Show>
              <Show when={notice()}>
                <pre class="lv-notice" style={{ "margin-top": "6px" }}>{notice()}</pre>
              </Show>
            </div>

            <div class="lv-section">
              <div class="lv-section-title">Профили</div>
              <Show when={current().profiles.length > 0} fallback={<div class="lv-sub">профилей нет</div>}>
                <For each={current().profiles}>
                  {(file) => (
                    <div class="lv-file">
                      <div class="lv-file-head">
                        <span class="lv-file-name">{file.file.split("/").pop()}</span>
                        <span class="lv-file-mode">{file.mode ?? "?"}</span>
                      </div>
                      <For each={file.profiles}>
                        {(profile) => (
                          <div class="lv-profile">
                            <span class="lv-profile-tag">{profile.tag}</span>
                            <span class="lv-profile-meta">
                              {profile.transport} · {profile.addr}
                              {profile.sni ? ` · ${profile.sni}` : ""}
                            </span>
                          </div>
                        )}
                      </For>
                      <Show when={file.errors.length > 0}>
                        <div class="lv-error" style={{ padding: "4px 0 0", border: 0 }}>
                          {file.errors.join("; ")}
                        </div>
                      </Show>
                    </div>
                  )}
                </For>
              </Show>
            </div>
          </div>
        )}
      </Show>
    </div>
  )
}

const vpnTab: PanelTab = {
  id: "vpn",
  title: "VPN",
  closable: "compact",
}

export default Plugin.define({
  setup(ctx) {
    ctx.add(Style, styles)

    ctx.add(Panel, {
      id: "vpn",
      region: "side",
      width: 360,
      mobile: {
        title: "VPN",
        order: 35,
        kind: "menu",
        icon: "server",
      },
      list: (input) => (input.open.includes("vpn") ? [vpnTab] : []),
      render: () => <VpnPanel />,
    })

    ctx.add(Slot, {
      at: "window.bottom",
      order: 30,
      render: () => <CavaDock />,
    })

    ctx.add(Slot, {
      at: "window.bottom",
      order: 31,
      render: () => <SessionStatusDock />,
    })

    ctx.add(Slot, {
      at: "session.header",
      order: 25,
      render: () => <CavaHeaderButton />,
    })

    ctx.add(Command, (): Command => ({
      id: "cava-settings",
      title: "Настройки Cava",
      description: "Отдельные настройки левого и правого эквалайзеров cava",
      keywords: "cava эквалайзер equalizer audio звук",
      section: "general",
      slash: { name: "cava" },
      run: () => openCavaSettings(ctx),
    }))

    ctx.add(Command, (): Command => {
      const session = ctx.sessions.current()
      return {
        id: "open",
        title: "Открыть панель Lifeless VPN",
        description: "Статус, график трафика, профили и управление",
        keywords: "vpn lifeless tunnel tun quic tcp",
        section: "navigation",
        bind: "mod+shift+l",
        slash: { name: "vpn" },
        enabled: !!session,
        run: () => {
          const current = ctx.sessions.current()
          if (current) ctx.layout.open(`${ctx.id}:vpn`, current)
        },
      }
    })

    ctx.add(MenuItem, (): MenuItem => {
      const session = ctx.sessions.current()
      return {
        menu: "session.panel",
        id: "vpn",
        title: "VPN",
        description: "Статус и график Lifeless",
        icon: "server",
        order: 30,
        opened: !!session && ctx.layout.state(`${ctx.id}:vpn`, session) !== "closed",
        run: () => {
          const current = ctx.sessions.current()
          if (current) ctx.layout.open(`${ctx.id}:vpn`, current)
        },
      }
    })

    ctx.add(TitlebarItem, (): TitlebarItem | undefined => {
      const session = ctx.sessions.current()
      if (!session) return undefined
      const state = ctx.layout.state(`${ctx.id}:vpn`, session)
      const shown = state === "visible" || state === "active"
      return {
        id: "toggle",
        label: "VPN",
        title: shown ? "Скрыть панель Lifeless" : "Открыть панель Lifeless",
        icon: "server",
        pressed: shown,
        run: () => {
          const current = ctx.sessions.current()
          if (current) ctx.layout.toggle(`${ctx.id}:vpn`, current)
        },
      }
    })
  },
})
