import assert from "node:assert/strict"
import { test } from "node:test"
import {
  PROFILE_MAGIC,
  decodeProfileText,
  firstIp,
  formatBytes,
  formatRate,
  isLoopbackInterface,
  parseApiStatus,
  parseProfileLine,
  redactProfile,
  routeInterface,
  splitHostPort,
  ssListeningOn,
  truncate,
} from "../src/lifeless.ts"

const AUTH = "ab".repeat(32)
const CERTFP = "cd".repeat(32)
const PROFILE =
  `${PROFILE_MAGIC}?v=2&tag=%D1%83%D0%B7%D0%B5%D0%BB&addr=203.0.113.10:443` +
  `&obfs=%40tls%3Asni%3D443%2Cwww.microsoft.com&auth=${AUTH}` +
  `&upmbps=10&downmbps=20&mode=1&transport=quic&certfp=${CERTFP}&sni=cdn.example.net`

test("profile line decodes URL-encoded fields", () => {
  const fields = parseProfileLine(PROFILE)
  assert.equal(fields.tag, "узел")
  assert.equal(fields.addr, "203.0.113.10:443")
  assert.equal(fields.obfs, "@tls:sni=443,www.microsoft.com")
  assert.equal(fields.sni, "cdn.example.net")
})

test("base64url export decodes to the same profile", () => {
  const encoded = Buffer.from(`${PROFILE}\u0822${PROFILE}`, "utf8").toString("base64url")
  const lines = decodeProfileText(encoded)
  assert.equal(lines.length, 2)
  assert.equal(lines[0], PROFILE)
})

test("redacted profile never leaks auth or full certfp", () => {
  const view = redactProfile(parseProfileLine(PROFILE), 3)
  const json = JSON.stringify(view)
  assert.equal(view.index, 3)
  assert.equal(view.transport, "quic")
  assert.equal(view.upMbps, 10)
  assert.equal(view.downMbps, 20)
  assert.equal(view.auth, "<redacted>")
  assert.ok(!json.includes(AUTH))
  assert.ok(!json.includes(CERTFP))
  assert.ok(view.certfp?.endsWith("…"))
})

test("parseApiStatus validates required counters", () => {
  const status = parseApiStatus({
    node: "quic",
    up: 10,
    down: 20,
    channels: 1,
    rtt_ms: 12,
    streams: 2,
    errors: 0,
    udp_assoc: 3,
    udp_datagrams: 4,
  })
  assert.ok(status)
  assert.equal(status.node, "quic")
  assert.equal(status.rttMs, 12)
  assert.equal(status.udpDatagrams, 4)
  assert.equal(parseApiStatus({ node: "x", up: "10", down: 20 }), undefined)
  assert.equal(parseApiStatus(null), undefined)
})

test("formatting helpers", () => {
  assert.match(formatBytes(1536), /KiB/)
  assert.match(formatRate(125_000), /\/s$/)
  assert.match(truncate("abcdef", 3), /обрезано/)
})

test("network helpers", () => {
  assert.equal(firstIp("noise 203.0.113.7\n"), "203.0.113.7")
  assert.equal(firstIp("[2001:db8::1]"), "2001:db8::1")
  assert.equal(firstIp("nothing"), undefined)
  assert.equal(routeInterface("203.0.113.7 via 192.0.2.1 dev eth0 src 192.0.2.2"), "eth0")
  assert.equal(isLoopbackInterface("lifeless0"), true)
  assert.equal(isLoopbackInterface("eth0"), false)
  assert.deepEqual(splitHostPort("[2001:db8::1]:443"), { host: "2001:db8::1", port: 443 })
  assert.deepEqual(splitHostPort("vpn.example:24443"), { host: "vpn.example", port: 24443 })
  assert.equal(splitHostPort("bad"), undefined)
  assert.equal(ssListeningOn("LISTEN 0 4096 127.0.0.1:1080 0.0.0.0:*", 1080), true)
  assert.equal(ssListeningOn("LISTEN 0 4096 127.0.0.1:1080 0.0.0.0:*", 9999), false)
})
