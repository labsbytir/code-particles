/**
 * Pure reducer for OpenCode server events (SSE bridged via Rust as
 * `opencode://event`). Defensive by design: event shapes vary across
 * server versions (`session.text.delta` vs `session.next.text.delta`),
 * so matching is by suffix/substring and unknown events are no-ops.
 * The store refetches messages on terminal events as ground truth.
 */

export interface OpencodePartRecord {
  type?: string
  id?: string
  text?: string
  [key: string]: unknown
}

export interface OpencodeLocalMessage {
  id: string
  type?: string
  role?: string | null
  text?: string | null
  parts: OpencodePartRecord[]
  content: OpencodePartRecord[]
  agent?: string | null
  model?: unknown
  finish?: string | null
  error?: unknown
  time?: unknown
}

export interface OpencodePermissionRequest {
  sessionID: string
  requestID: string
  raw: Record<string, unknown>
}

type PayloadRecord = Record<string, unknown>

function asRecord(value: unknown): PayloadRecord | null {
  return typeof value === "object" && value !== null ? (value as PayloadRecord) : null
}

function dataOf(payload: PayloadRecord): PayloadRecord {
  return asRecord(payload.data) ?? {}
}

export function eventTypeOf(payload: unknown): string {
  const rec = asRecord(payload)
  return typeof rec?.type === "string" ? rec.type : ""
}

export function sessionIdOf(payload: unknown): string | null {
  const rec = asRecord(payload)
  if (!rec) return null
  const data = dataOf(rec)
  if (typeof data.sessionID === "string") return data.sessionID
  if (typeof rec.sessionID === "string") return rec.sessionID
  const durable = asRecord(rec.durable)
  if (typeof durable?.aggregateID === "string") return durable.aggregateID
  return null
}

export function isTerminalEvent(payload: unknown): boolean {
  const type = eventTypeOf(payload)
  return (
    type.includes("step.ended") ||
    type.includes("step.failed") ||
    type.includes("execution.succeeded") ||
    type.includes("execution.failed") ||
    type.includes("execution.interrupted") ||
    type.endsWith("session.idle")
  )
}

export function permissionOf(payload: unknown): OpencodePermissionRequest | null {
  const rec = asRecord(payload)
  if (!rec || !eventTypeOf(rec).includes("permission.asked")) return null
  const sessionID = sessionIdOf(rec)
  const data = dataOf(rec)
  const requestID = data.id ?? data.requestID
  if (!sessionID || typeof requestID !== "string") return null
  return { sessionID, requestID, raw: data }
}

function appendDelta(
  messages: OpencodeLocalMessage[],
  messageID: string | undefined,
  partID: string | undefined,
  partType: string,
  delta: string,
): OpencodeLocalMessage[] | null {
  if (!delta) return null
  const index = messageID
    ? messages.findIndex((m) => m.id === messageID)
    : messages.findIndex((m) => m.type === "assistant")
  if (index < 0) return null
  const message = messages[index]
  const key = message.type === "user" ? "parts" : "content"
  const parts = [...(message[key] ?? [])]
  let partIndex = partID ? parts.findIndex((p) => p.id === partID) : -1
  if (partIndex < 0) {
    partIndex = parts.length - 1
    if (partIndex < 0 || parts[partIndex].type !== partType) {
      parts.push({ type: partType, id: partID, text: delta })
      partIndex = parts.length - 1
    } else {
      parts[partIndex] = { ...parts[partIndex], text: `${parts[partIndex].text ?? ""}${delta}` }
    }
  } else {
    parts[partIndex] = { ...parts[partIndex], text: `${parts[partIndex].text ?? ""}${delta}` }
  }
  const nextMessage: OpencodeLocalMessage = { ...message, [key]: parts }
  const next = [...messages]
  next[index] = nextMessage
  return next
}

function upsertToolPart(
  messages: OpencodeLocalMessage[],
  messageID: string | undefined,
  partID: string | undefined,
  part: OpencodePartRecord,
): OpencodeLocalMessage[] | null {
  const index = messageID
    ? messages.findIndex((m) => m.id === messageID)
    : messages.findIndex((m) => m.type === "assistant")
  if (index < 0) return null
  const message = messages[index]
  const key = message.type === "user" ? "parts" : "content"
  const parts = [...(message[key] ?? [])]
  const existing = partID ? parts.findIndex((p) => p.id === partID) : -1
  if (existing >= 0) {
    parts[existing] = { ...parts[existing], ...part }
  } else {
    parts.push(part)
  }
  const next = [...messages]
  next[index] = { ...message, [key]: parts }
  return next
}

export function applyOpencodeEvent(
  messagesBySession: Record<string, OpencodeLocalMessage[]>,
  payload: unknown,
): Record<string, OpencodeLocalMessage[]> {
  const rec = asRecord(payload)
  if (!rec) return messagesBySession
  const sessionID = sessionIdOf(rec)
  if (!sessionID) return messagesBySession
  const messages = messagesBySession[sessionID]
  if (!messages) return messagesBySession

  const type = eventTypeOf(rec)
  const data = dataOf(rec)
  const messageID =
    typeof data.messageID === "string"
      ? data.messageID
      : typeof data.assistantMessageID === "string"
        ? data.assistantMessageID
        : undefined
  const partID =
    typeof data.partID === "string" ? data.partID : typeof data.partId === "string" ? data.partId : undefined
  const delta =
    typeof data.delta === "string" ? data.delta : typeof data.text === "string" ? data.text : ""

  let nextMessages: OpencodeLocalMessage[] | null = null
  if (type.includes("reasoning.delta")) {
    nextMessages = appendDelta(messages, messageID, partID, "reasoning", delta)
  } else if (type.includes("text.delta")) {
    nextMessages = appendDelta(messages, messageID, partID, "text", delta)
  } else if (type.includes("tool.")) {
    const toolName =
      typeof data.tool === "string"
        ? data.tool
        : typeof (asRecord(data.tool)?.name) === "string"
          ? (asRecord(data.tool)?.name as string)
          : typeof data.name === "string"
            ? data.name
            : undefined
    nextMessages = upsertToolPart(messages, messageID, partID, {
      type: "tool",
      id: partID,
      tool: toolName,
      state: type.split(".").pop(),
      input: data.input,
      output: data.output,
    })
  }
  if (!nextMessages) return messagesBySession
  return { ...messagesBySession, [sessionID]: nextMessages }
}
