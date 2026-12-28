import { execFile } from "node:child_process"
import { homedir } from "node:os"
import { basename, join } from "node:path"
import { promisify } from "node:util"
import { Plugin } from "@opencode/plugin"

const exec = promisify(execFile)
const DEFAULT_SHELL = join(homedir(), ".local/share/serpantinum/src/quickshell/Shell.qml")
const DEFAULT_QS = "/usr/bin/qs"
// Base64url("sidecar") — the desktop app's own background server key.
const DEFAULT_SERVER_KEY = "c2lkZWNhcg"

type Options = {
  shell?: string
  qs?: string
  serverKey?: string
  notifySubagents?: boolean
  sound?: string
}

function trim(value: unknown): string {
  return typeof value === "string" ? value.trim() : ""
}

async function send(qs: string, shell: string, payload: Record<string, unknown>): Promise<void> {
  try {
    await exec(qs, ["-p", shell, "ipc", "call", "opencode-notify", "notify", JSON.stringify(payload)], {
      timeout: 5000,
      maxBuffer: 1024 * 1024,
    })
  } catch (error) {
    const message = error instanceof Error ? error.message : String(error)
    console.error(`[opencode-notify] cannot deliver notification: ${message}`)
  }
}

export default Plugin.define({
  id: "opencode-notify",
  async setup(ctx) {
    const options = (ctx.options || {}) as Options
    const shell = trim(options.shell) || DEFAULT_SHELL
    const qs = trim(options.qs) || DEFAULT_QS
    const serverKey = trim(options.serverKey) || DEFAULT_SERVER_KEY
    const notifySubagents = options.notifySubagents === true
    const sound = trim(options.sound)
    const lastSeen = new Map<string, string>()

    const deliver = async (sessionID: string, outcome: string): Promise<void> => {
      let info
      try {
        info = await ctx.session.get({ sessionID })
      } catch {
        return
      }
      if (!info) return
      if (info.parentID && !notifySubagents) return

      const stamp = String(info.time?.updated ?? "")
      if (stamp && lastSeen.get(sessionID) === stamp) return
      if (stamp) lastSeen.set(sessionID, stamp)

      const directory = String(info.location?.directory || ctx.location.directory || "")
      const payload: Record<string, unknown> = {
        sessionID,
        title: info.title || "OpenCode",
        agent: info.agent || "build",
        project: directory ? basename(directory) : "OpenCode",
        directory,
        outcome: info.outcome || outcome,
        serverKey,
        timestamp: Date.now(),
        deepLink: `opencode://server/${serverKey}/session/${sessionID}`,
      }
      if (sound) payload.sound = sound
      await send(qs, shell, payload)
    }

    const idleRegistration = await ctx.session.hook("experimental.idle", (event) => {
      if (event.background && event.background.length > 0) return
      void deliver(event.sessionID, "succeeded")
    })

    const controller = new AbortController()
    void (async () => {
      try {
        for await (const event of ctx.event.subscribe({
          types: ["session.execution.failed", "session.execution.interrupted"],
          signal: controller.signal,
        })) {
          const sessionID = (event as { data?: { sessionID?: string } }).data?.sessionID
          if (!sessionID) continue
          const outcome = event.type === "session.execution.failed" ? "failed" : "interrupted"
          void deliver(sessionID, outcome)
        }
      } catch (error) {
        if (!controller.signal.aborted) {
          console.error("[opencode-notify] event stream stopped:", error instanceof Error ? error.message : error)
        }
      }
    })()

    return async () => {
      controller.abort()
      await idleRegistration.dispose()
    }
  },
})
