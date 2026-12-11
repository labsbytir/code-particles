/**
 * OpenCode chat store: binary/server lifecycle, model catalog, sessions,
 * messages, streaming flags, and pending permission requests.
 *
 * Server state (sessions, auth, models) lives in the managed OpenCode
 * server; this store is a view over it. SSE events arrive via the Rust
 * bridge (`opencode://event`) and are demultiplexed by sessionID.
 */
import { create } from "zustand"
import { listen } from "@tauri-apps/api/event"
import {
  applyOpencodeEvent,
  isTerminalEvent,
  permissionOf,
  type OpencodeLocalMessage,
  type OpencodePermissionRequest,
} from "@/lib/opencode-events"
import {
  opencodeCreateSession,
  opencodeDetectBinary,
  opencodeInstallBinary,
  opencodeInterrupt,
  opencodeListAgents,
  opencodeListMessages,
  opencodeListModels,
  opencodeListProviders,
  opencodeListSessions,
  opencodeReplyPermission,
  opencodeSendPrompt,
  opencodeServerStart,
  opencodeServerStatus,
  opencodeServerStop,
  opencodeSwitchModel,
  opencodeUpgradeBinary,
  selectionToRef,
  type BinaryInfo,
  type OpencodeAgent,
  type OpencodeMessage,
  type OpencodeModel,
  type OpencodeModelRef,
  type OpencodeProvider,
  type OpencodeSelection,
  type OpencodeSession,
  type ServerStatus,
} from "@/lib/opencode"
import {
  loadOpencodeBinaryOverride,
  loadOpencodeSelection,
  saveOpencodeBinaryOverride,
  saveOpencodeSelection,
} from "@/lib/project-store"

interface OpencodeBinaryOutput {
  line: string
  stream: string
}

interface OpencodeState {
  projectPath: string | null
  binary: BinaryInfo | null
  binaryOverride: string | null
  binaryLog: string[]
  binaryBusy: boolean
  server: ServerStatus | null
  models: OpencodeModel[]
  providers: OpencodeProvider[]
  agents: OpencodeAgent[]
  sessions: OpencodeSession[]
  openSessionIds: string[]
  activeSessionId: string | null
  messagesBySession: Record<string, OpencodeLocalMessage[]>
  streamingBySession: Record<string, boolean>
  pendingPermissions: OpencodePermissionRequest[]
  selection: OpencodeSelection | null
  error: string | null

  init: (projectPath: string) => Promise<void>
  detectBinary: () => Promise<void>
  setBinaryOverride: (path: string | null) => Promise<void>
  installBinary: () => Promise<void>
  upgradeBinary: () => Promise<void>
  startServer: () => Promise<void>
  stopServer: () => Promise<void>
  restartServer: () => Promise<void>
  refreshStatus: () => Promise<void>
  loadCatalog: () => Promise<void>
  loadSessions: () => Promise<void>
  createSession: () => Promise<void>
  openSession: (sessionId: string) => Promise<void>
  closeTab: (sessionId: string) => void
  setActiveSession: (sessionId: string | null) => void
  fetchMessages: (sessionId: string) => Promise<void>
  sendPrompt: (text: string) => Promise<void>
  switchActiveModel: (ref: OpencodeModelRef) => Promise<void>
  setSelection: (selection: OpencodeSelection | null) => void
  stopSession: (sessionId: string) => Promise<void>
  replyPermission: (sessionId: string, requestId: string, reply: "once" | "always" | "reject") => Promise<void>
}

let listenersInstalled = false
let initInFlight: Promise<void> | null = null

function errorText(err: unknown): string {
  return err instanceof Error ? err.message : String(err)
}

function normalizeMessage(message: OpencodeMessage): OpencodeLocalMessage {
  return {
    ...message,
    parts: Array.isArray(message.parts) ? message.parts : [],
    content: Array.isArray(message.content) ? message.content : [],
  }
}

export const useOpencodeStore = create<OpencodeState>()((set, get) => {
  function installListeners() {
    if (listenersInstalled) return
    listenersInstalled = true
    void listen<unknown>("opencode://event", (event) => {
      const payload = event.payload
      const permission = permissionOf(payload)
      if (permission) {
        set((s) => ({
          pendingPermissions: s.pendingPermissions.some(
            (p) => p.requestID === permission.requestID,
          )
            ? s.pendingPermissions
            : [...s.pendingPermissions, permission],
        }))
      }
      set((s) => ({
        messagesBySession: applyOpencodeEvent(s.messagesBySession, payload),
      }))
      const rec = payload as { type?: unknown; data?: { sessionID?: unknown } } | null
      const sessionID =
        typeof rec?.data?.sessionID === "string" ? rec.data.sessionID : null
      const type = typeof rec?.type === "string" ? rec.type : ""
      if (sessionID && (type.includes("prompt.admitted") || type.includes("prompted"))) {
        set((s) => ({
          streamingBySession: { ...s.streamingBySession, [sessionID]: true },
        }))
      }
      if (sessionID && isTerminalEvent(payload)) {
        set((s) => ({
          streamingBySession: { ...s.streamingBySession, [sessionID]: false },
        }))
        void get().fetchMessages(sessionID).catch(() => undefined)
      }
    })
    void listen<OpencodeBinaryOutput>("opencode://binary-output", (event) => {
      set((s) => ({
        binaryLog: [...s.binaryLog.slice(-199), event.payload.line],
      }))
    })
  }

  return {
    projectPath: null,
    binary: null,
    binaryOverride: null,
    binaryLog: [],
    binaryBusy: false,
    server: null,
    models: [],
    providers: [],
    agents: [],
    sessions: [],
    openSessionIds: [],
    activeSessionId: null,
    messagesBySession: {},
    streamingBySession: {},
    pendingPermissions: [],
    selection: null,
    error: null,

    async init(projectPath) {
      if (get().projectPath === projectPath && get().binary) return
      if (initInFlight) return initInFlight
      initInFlight = (async () => {
        installListeners()
        set({ projectPath, messagesBySession: {}, openSessionIds: [], activeSessionId: null, streamingBySession: {}, pendingPermissions: [] })
        try {
          const [override, selection] = await Promise.all([
            loadOpencodeBinaryOverride(),
            loadOpencodeSelection(),
          ])
          set({ binaryOverride: override, selection })
        } catch {
          // defaults apply
        }
        await get().detectBinary()
        const binary = get().binary
        if (binary?.path) {
          await get().startServer()
        }
      })()
      try {
        await initInFlight
      } finally {
        initInFlight = null
      }
    },

    async detectBinary() {
      try {
        const info = await opencodeDetectBinary(get().binaryOverride)
        set({ binary: info, error: null })
      } catch (err) {
        set({ error: errorText(err) })
      }
    },

    async setBinaryOverride(path) {
      const clean = path?.trim() ? path.trim() : null
      await saveOpencodeBinaryOverride(clean).catch(() => undefined)
      set({ binaryOverride: clean, binary: null, server: null })
      await get().stopServer().catch(() => undefined)
      await get().detectBinary()
      if (get().binary?.path) await get().startServer()
    },

    async installBinary() {
      set({ binaryBusy: true, binaryLog: [], error: null })
      try {
        await opencodeInstallBinary()
        await get().detectBinary()
        if (get().binary?.path) await get().startServer()
      } catch (err) {
        set({ error: errorText(err) })
      } finally {
        set({ binaryBusy: false })
      }
    },

    async upgradeBinary() {
      const binary = get().binary?.path
      if (!binary) return
      set({ binaryBusy: true, binaryLog: [], error: null })
      try {
        await opencodeUpgradeBinary(binary)
        await get().stopServer().catch(() => undefined)
        await get().detectBinary()
        if (get().binary?.path) await get().startServer()
      } catch (err) {
        set({ error: errorText(err) })
      } finally {
        set({ binaryBusy: false })
      }
    },

    async startServer() {
      const binary = get().binary?.path
      if (!binary) return
      try {
        const status = await opencodeServerStart(binary)
        set({ server: status, error: status.state === "error" ? status.error : null })
        if (status.state === "ready") {
          await Promise.all([get().loadCatalog(), get().loadSessions()])
        }
      } catch (err) {
        set({ error: errorText(err), server: await opencodeServerStatus().catch(() => null) })
      }
    },

    async stopServer() {
      try {
        const status = await opencodeServerStop()
        set({ server: status })
      } catch (err) {
        set({ error: errorText(err) })
      }
    },

    async restartServer() {
      await get().stopServer()
      await get().startServer()
    },

    async refreshStatus() {
      try {
        const status = await opencodeServerStatus()
        set({ server: status })
        if (status.state === "ready" && get().models.length === 0) {
          await Promise.all([get().loadCatalog(), get().loadSessions()])
        }
      } catch {
        // status is best-effort; start/stop flows surface real errors
      }
    },

    async loadCatalog() {
      const directory = get().projectPath
      if (!directory) return
      try {
        const [models, providers, agents] = await Promise.all([
          opencodeListModels(directory),
          opencodeListProviders().catch(() => [] as OpencodeProvider[]),
          opencodeListAgents().catch(() => [] as OpencodeAgent[]),
        ])
        set({ models, providers, agents })
        // Seed selection from the first catalog model when unset.
        if (!get().selection && models.length > 0) {
          const first = models[0]
          get().setSelection({ providerID: first.providerId, modelID: first.id })
        }
      } catch (err) {
        set({ error: errorText(err) })
      }
    },

    async loadSessions() {
      const directory = get().projectPath
      if (!directory) return
      try {
        const sessions = await opencodeListSessions(directory)
        set({ sessions })
      } catch (err) {
        set({ error: errorText(err) })
      }
    },

    async createSession() {
      const directory = get().projectPath
      const server = get().server
      if (!directory || server?.state !== "ready") return
      try {
        const selection = get().selection
        const created = await opencodeCreateSession({
          directory,
          agentId: selection?.agentID ?? null,
          model: selectionToRef(selection),
        })
        set((s) => ({
          sessions: [created, ...s.sessions.filter((x) => x.id !== created.id)],
          openSessionIds: [...s.openSessionIds.filter((id) => id !== created.id), created.id],
          activeSessionId: created.id,
          messagesBySession: { ...s.messagesBySession, [created.id]: [] },
        }))
      } catch (err) {
        set({ error: errorText(err) })
      }
    },

    async openSession(sessionId) {
      set((s) => ({
        activeSessionId: sessionId,
        openSessionIds: s.openSessionIds.includes(sessionId)
          ? s.openSessionIds
          : [...s.openSessionIds, sessionId],
      }))
      if (!get().messagesBySession[sessionId]) {
        await get().fetchMessages(sessionId)
      }
    },

    closeTab(sessionId) {
      set((s) => {
        const openSessionIds = s.openSessionIds.filter((id) => id !== sessionId)
        return {
          openSessionIds,
          activeSessionId:
            s.activeSessionId === sessionId
              ? (openSessionIds[openSessionIds.length - 1] ?? null)
              : s.activeSessionId,
        }
      })
    },

    setActiveSession(sessionId) {
      set({ activeSessionId: sessionId })
      if (sessionId && !get().messagesBySession[sessionId]) {
        void get().fetchMessages(sessionId).catch(() => undefined)
      }
    },

    async fetchMessages(sessionId) {
      const messages = await opencodeListMessages(sessionId)
      // Server returns newest-first; display oldest-first.
      const normalized = [...messages].reverse().map(normalizeMessage)
      set((s) => ({
        messagesBySession: { ...s.messagesBySession, [sessionId]: normalized },
      }))
    },

    async sendPrompt(text) {
      const sessionId = get().activeSessionId
      const trimmed = text.trim()
      if (!sessionId || !trimmed) return
      const optimistic: OpencodeLocalMessage = {
        id: `local-${Date.now()}`,
        type: "user",
        text: trimmed,
        parts: [{ type: "text", text: trimmed }],
        content: [],
      }
      set((s) => ({
        messagesBySession: {
          ...s.messagesBySession,
          [sessionId]: [...(s.messagesBySession[sessionId] ?? []), optimistic],
        },
        streamingBySession: { ...s.streamingBySession, [sessionId]: true },
        error: null,
      }))
      try {
        await opencodeSendPrompt(sessionId, trimmed)
      } catch (err) {
        set((s) => ({
          streamingBySession: { ...s.streamingBySession, [sessionId]: false },
          error: errorText(err),
        }))
      }
    },

    async switchActiveModel(ref) {
      const sessionId = get().activeSessionId
      get().setSelection({
        providerID: ref.providerID,
        modelID: ref.id ?? "",
        variant: ref.variant,
        agentID: get().selection?.agentID,
      })
      if (!sessionId) return
      try {
        await opencodeSwitchModel(sessionId, ref)
        set((s) => ({
          sessions: s.sessions.map((x) => (x.id === sessionId ? { ...x, model: ref } : x)),
        }))
        await get().fetchMessages(sessionId).catch(() => undefined)
      } catch (err) {
        set({ error: errorText(err) })
      }
    },

    setSelection(selection) {
      set({ selection })
      if (selection) {
        void saveOpencodeSelection(selection).catch(() => undefined)
      }
    },

    async stopSession(sessionId) {
      try {
        await opencodeInterrupt(sessionId)
      } catch (err) {
        set({ error: errorText(err) })
      } finally {
        set((s) => ({
          streamingBySession: { ...s.streamingBySession, [sessionId]: false },
        }))
        await get().fetchMessages(sessionId).catch(() => undefined)
      }
    },

    async replyPermission(sessionId, requestId, reply) {
      try {
        await opencodeReplyPermission(sessionId, requestId, reply)
        set((s) => ({
          pendingPermissions: s.pendingPermissions.filter((p) => p.requestID !== requestId),
        }))
      } catch (err) {
        set({ error: errorText(err) })
      }
    },
  }
})
