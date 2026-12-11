import { useMemo, useState } from "react"
import { useTranslation } from "react-i18next"
import { Loader2, Plus, Search } from "lucide-react"
import { useOpencodeStore } from "@/stores/opencode-store"
import { modelRefLabel } from "@/lib/opencode"

function sessionTime(session: { time?: unknown }): string {
  const time = session.time as { updated?: number; created?: number } | undefined
  const ts = time?.updated ?? time?.created
  if (typeof ts !== "number") return ""
  return new Date(ts).toLocaleString(undefined, {
    month: "short",
    day: "numeric",
    hour: "numeric",
    minute: "2-digit",
  })
}

export function SessionList() {
  const { t } = useTranslation()
  const sessions = useOpencodeStore((s) => s.sessions)
  const activeSessionId = useOpencodeStore((s) => s.activeSessionId)
  const models = useOpencodeStore((s) => s.models)
  const streamingBySession = useOpencodeStore((s) => s.streamingBySession)
  const pendingPermissions = useOpencodeStore((s) => s.pendingPermissions)
  const serverReady = useOpencodeStore((s) => s.server?.state === "ready")
  const createSession = useOpencodeStore((s) => s.createSession)
  const openSession = useOpencodeStore((s) => s.openSession)
  const [query, setQuery] = useState("")

  const filtered = useMemo(() => {
    const q = query.trim().toLowerCase()
    if (!q) return sessions
    return sessions.filter((s) => (s.title ?? "").toLowerCase().includes(q))
  }, [sessions, query])

  return (
    <div className="flex h-full w-64 shrink-0 flex-col border-r bg-muted/20">
      <div className="flex items-center gap-2 px-3 pb-2 pt-3">
        <span className="text-sm font-semibold">{t("opencode.title")}</span>
        <button
          type="button"
          disabled={!serverReady}
          onClick={() => void createSession()}
          className="ml-auto inline-flex items-center gap-1 rounded-md bg-primary px-2.5 py-1.5 text-xs font-medium text-primary-foreground disabled:opacity-50"
        >
          <Plus className="h-3.5 w-3.5" />
          {t("opencode.newChat")}
        </button>
      </div>
      <div className="px-3 pb-2">
        <div className="relative">
          <Search className="pointer-events-none absolute left-2 top-1/2 h-3.5 w-3.5 -translate-y-1/2 text-muted-foreground" />
          <input
            value={query}
            onChange={(e) => setQuery(e.target.value)}
            className="w-full rounded-md border bg-background py-1.5 pl-7 pr-2 text-sm outline-none focus:ring-1 focus:ring-ring"
          />
        </div>
      </div>
      <div className="min-h-0 flex-1 overflow-y-auto px-2 pb-2">
        {filtered.length === 0 ? (
          <p className="px-2 py-4 text-center text-xs text-muted-foreground">
            {t("opencode.noSessions")}
          </p>
        ) : (
          filtered.map((session) => {
            const active = session.id === activeSessionId
            const streaming = streamingBySession[session.id]
            const waiting = pendingPermissions.some((p) => p.sessionID === session.id)
            return (
              <button
                key={session.id}
                type="button"
                onClick={() => void openSession(session.id)}
                className={`mb-1 w-full rounded-md px-2.5 py-2 text-left transition-colors ${
                  active ? "bg-accent text-accent-foreground" : "hover:bg-accent/50"
                }`}
              >
                <span className="flex items-center gap-1.5">
                  {streaming && <Loader2 className="h-3.5 w-3.5 shrink-0 animate-spin" />}
                  {waiting && <span className="h-2 w-2 shrink-0 rounded-full bg-amber-500" />}
                  <span className="min-w-0 flex-1 truncate text-sm font-medium">
                    {session.title ?? session.id}
                  </span>
                </span>
                <span className="mt-0.5 block truncate text-xs text-muted-foreground">
                  {modelRefLabel(session.model, models)}
                  {sessionTime(session) ? ` · ${sessionTime(session)}` : ""}
                </span>
              </button>
            )
          })
        )}
      </div>
    </div>
  )
}
