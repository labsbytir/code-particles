import { describe, it, expect } from "vitest"
import {
  applyOpencodeEvent,
  sessionIdOf,
  isTerminalEvent,
  permissionOf,
  type OpencodeLocalMessage,
} from "./opencode-events"

const msg = (id: string): OpencodeLocalMessage => ({
  id,
  type: "assistant",
  parts: [],
  content: [],
})

describe("applyOpencodeEvent demux", () => {
  it("routes text deltas to the owning session only", () => {
    const state: Record<string, OpencodeLocalMessage[]> = {
      ses_a: [msg("m1")],
      ses_b: [msg("m2")],
    }
    const next = applyOpencodeEvent(state, {
      type: "session.next.text.delta",
      data: { sessionID: "ses_a", messageID: "m1", partID: "p1", delta: "Hello" },
    })
    const aPart = next.ses_a[0].content[0] as Record<string, unknown>
    expect(aPart.text).toBe("Hello")
    expect(next.ses_b[0].content).toEqual([])
    // untouched session keeps identity
    expect(next.ses_b).toBe(state.ses_b)
  })

  it("appends reasoning deltas to a reasoning part", () => {
    const state = { ses_a: [msg("m1")] }
    const next = applyOpencodeEvent(state, {
      type: "session.reasoning.delta",
      data: { sessionID: "ses_a", messageID: "m1", partID: "r1", delta: "thinking " },
    })
    const note = applyOpencodeEvent(next, {
      type: "session.next.reasoning.delta",
      data: { sessionID: "ses_a", messageID: "m1", partID: "r1", delta: "more" },
    })
    const part = note.ses_a[0].content[0] as Record<string, unknown>
    expect(part.type).toBe("reasoning")
    expect(part.text).toBe("thinking more")
  })

  it("returns the same reference for unknown or session-less events", () => {
    const state = { ses_a: [msg("m1")] }
    expect(applyOpencodeEvent(state, { type: "something.unknown", data: { sessionID: "ses_a" } })).toBe(state)
    expect(applyOpencodeEvent(state, { type: "server.connected", data: {} })).toBe(state)
    expect(applyOpencodeEvent(state, null)).toBe(state)
  })
})

describe("event classification helpers", () => {
  it("extracts sessionID from data or durable aggregate", () => {
    expect(sessionIdOf({ data: { sessionID: "ses_x" } })).toBe("ses_x")
    expect(sessionIdOf({ durable: { aggregateID: "ses_y" } })).toBe("ses_y")
    expect(sessionIdOf({ data: {} })).toBeNull()
  })

  it("flags terminal events for refetch", () => {
    expect(isTerminalEvent({ type: "session.next.step.ended" })).toBe(true)
    expect(isTerminalEvent({ type: "session.idle" })).toBe(true)
    expect(isTerminalEvent({ type: "session.next.step.failed" })).toBe(true)
    expect(isTerminalEvent({ type: "session.next.text.delta" })).toBe(false)
  })

  it("extracts permission requests", () => {
    const p = permissionOf({
      type: "permission.asked",
      data: { sessionID: "ses_a", id: "req_1", permission: "bash", patterns: ["ls"] },
    })
    expect(p?.sessionID).toBe("ses_a")
    expect(p?.requestID).toBe("req_1")
    expect(permissionOf({ type: "session.idle", data: {} })).toBeNull()
  })
})
