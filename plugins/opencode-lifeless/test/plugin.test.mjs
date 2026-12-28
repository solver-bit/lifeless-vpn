import assert from "node:assert/strict"
import { createServer } from "node:http"
import { mkdtemp, rm, writeFile } from "node:fs/promises"
import { tmpdir } from "node:os"
import { join } from "node:path"
import { after, before, test } from "node:test"
import plugin from "../src/index.ts"

let server
let apiPort = 0
let temp = ""
const tools = new Map()
const commands = new Map()
const storage = new Map()
let rpcImpl

const PROFILE =
  "lifeless://v2?v=2&tag=test&addr=203.0.113.10:443&obfs=%40tls%3Asni%3D443%2Cwww.microsoft.com" +
  `&auth=${"ab".repeat(32)}&upmbps=10&downmbps=20&mode=1`

function fakeContext() {
  return {
    sessionID: "ses_test",
    agent: "build",
    messageID: "msg_test",
    id: "call_test",
    signal: new AbortController().signal,
    progress: async () => {},
  }
}

before(async () => {
  temp = await mkdtemp(join(tmpdir(), "opencode-lifeless-test-"))
  await writeFile(
    join(temp, "client.conf"),
    Buffer.from(`${PROFILE}\u0822${PROFILE}`).toString("base64url"),
    "utf8",
  )
  server = createServer((_request, response) => {
    response.setHeader("content-type", "application/json")
    response.end(
      JSON.stringify({
        node: "quic",
        up: 1024,
        down: 2048,
        channels: 2,
        rtt_ms: 11,
        streams: 1,
        errors: 0,
        udp_assoc: 0,
        udp_datagrams: 0,
      }),
    )
  })
  await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve))
  const address = server.address()
  assert.ok(address && typeof address === "object")
  apiPort = address.port
})

after(async () => {
  await new Promise((resolve) => server.close(() => resolve()))
  if (temp) await rm(temp, { recursive: true, force: true })
})

test("registers tools and commands", async () => {
  const ctx = {
    options: {
      binary: "/bin/true",
      configDir: temp,
      api: `http://127.0.0.1:${apiPort}`,
      socks: "127.0.0.1:1080",
      quicUnit: "lifeless-test-quic.service",
      tcpUnit: "lifeless-test-tcp.service",
      tunCtl: join(temp, "no-tun-ctl"),
      allowControl: false,
      cava: false,
    },
    location: { directory: temp },
    storage: {
      async get(key) {
        return storage.get(key)
      },
      async set(key, value) {
        storage.set(key, value)
      },
    },
    permission: {
      async assert() {
        throw new Error("permission.assert не должен вызываться при allowControl=false")
      },
    },
    session: { async prompt() {} },
    rpc: {
      async register(_contract, impl) {
        rpcImpl = impl
        return { async dispose() {}, events: { async emit() {} } }
      },
    },
    tool: {
      async transform(callback) {
        callback({
          namespace() {},
          add(tool) {
            tools.set(tool.name, tool)
          },
        })
      },
    },
    command: {
      async transform(callback) {
        callback({
          add(command) {
            commands.set(command.name, command)
          },
        })
      },
    },
  }
  await plugin.setup(ctx)

  const expected = ["status", "profiles", "check", "doctor", "logs", "service", "tun", "switch"]
  for (const name of expected) assert.ok(tools.has(name), `нет tool ${name}`)
  assert.ok(commands.has("lifeless"))
  assert.ok(commands.has("lifeless-doctor"))
})

test("status reads the API and hides nothing secret", async () => {
  const result = await tools.get("status").execute({}, fakeContext())
  assert.match(result.content ?? "", /Lifeless VPN/)
  assert.match(result.content ?? "", /quic/)
  assert.match(result.content ?? "", /Каналы \/ потоки/)
  assert.ok(!(result.content ?? "").includes("ab".repeat(32)))
})

test("profiles never leak auth", async () => {
  const result = await tools.get("profiles").execute({}, fakeContext())
  const content = result.content ?? ""
  assert.match(content, /Профили/)
  assert.match(content, /test/)
  assert.match(content, /203\.0\.113\.10:443/)
  assert.ok(!content.includes("ab".repeat(32)))
  assert.ok(!content.includes("auth="))
})

test("rpc snapshot returns safe data", async () => {
  assert.ok(rpcImpl)
  const snapshot = await rpcImpl.snapshot({}, { signal: new AbortController().signal })
  assert.equal(snapshot.allowControl, false)
  assert.equal(snapshot.api.ok, true)
  assert.equal(snapshot.api.node, "quic")
  assert.ok(snapshot.profiles.length >= 1)
  assert.ok(!JSON.stringify(snapshot).includes("ab".repeat(32)))
})

test("rpc sample returns API-only data", async () => {
  assert.ok(rpcImpl)
  const sample = await rpcImpl.sample({}, { signal: new AbortController().signal })
  assert.equal(typeof sample.at, "number")
  assert.equal(sample.api.ok, true)
  assert.equal(sample.api.node, "quic")
  assert.equal(typeof sample.api.down, "number")
})

test("rpc control is refused without allowControl", async () => {
  const result = await rpcImpl.service({ action: "start", transport: "quic" }, { signal: new AbortController().signal })
  assert.equal(result.ok, false)
  assert.match(result.content, /Управление выключено/)
})

test("mutating service call is refused without allowControl", async () => {
  const result = await tools.get("service").execute(
    { action: "start", transport: "quic" },
    fakeContext(),
  )
  assert.match(result.content ?? "", /Управление выключено/)
})
