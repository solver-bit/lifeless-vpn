import { Rpc } from "@opencode/plugin/rpc"

const empty = {
  type: "object",
  properties: {},
  additionalProperties: false,
} as const

const action = {
  type: "string",
  enum: ["status", "start", "stop", "restart"],
} as const

const transport = {
  type: "string",
  enum: ["quic", "tcp"],
} as const

export const Lifeless = Rpc.define({
  id: "opencode-lifeless.rpc",
  methods: {
    snapshot: {
      input: empty,
      output: {},
    },
    sample: {
      input: empty,
      output: {},
    },
    service: {
      input: {
        type: "object",
        properties: { action, transport },
        required: ["action"],
        additionalProperties: false,
      },
      output: {},
    },
    switch: {
      input: {
        type: "object",
        properties: { transport },
        required: ["transport"],
        additionalProperties: false,
      },
      output: {},
    },
    tun: {
      input: {
        type: "object",
        properties: { action: { type: "string", enum: ["status", "start", "stop"] } },
        required: ["action"],
        additionalProperties: false,
      },
      output: {},
    },
    check: {
      input: {
        type: "object",
        properties: { profile: { type: "string" } },
        additionalProperties: false,
      },
      output: {},
    },
  },
  events: {
    spectrum: {
      schema: {
        type: "object",
        properties: {
          at: { type: "number" },
          left: { type: "array", items: { type: "number" } },
          right: { type: "array", items: { type: "number" } },
        },
        required: ["at", "left", "right"],
        additionalProperties: false,
      },
    },
  },
})

export type SnapshotProfile = {
  tag: string
  addr: string
  transport: string
  sni: string | null
  certfp: string | null
  group: string | null
  upMbps: number
  downMbps: number
}

export type SnapshotProfileFile = {
  file: string
  mode: string | null
  profiles: SnapshotProfile[]
  errors: string[]
}

export type SnapshotApi = {
  ok: boolean
  error?: string
  node?: string
  up?: number
  down?: number
  channels?: number
  rttMs?: number
  streams?: number
  errors?: number
  udpAssoc?: number
  udpDatagrams?: number
}

export type Snapshot = {
  at: number
  binary: string
  version?: string
  quic: string
  tcp: string
  tun: string
  allowControl: boolean
  api: SnapshotApi
  profiles: SnapshotProfileFile[]
}

export type Sample = {
  at: number
  api: SnapshotApi
}

/** Нормализованные полосы cava: 0..1, левый и правый каналы. */
export type Spectrum = {
  at: number
  left: number[]
  right: number[]
}

export type ActionResult = {
  ok: boolean
  content: string
}
