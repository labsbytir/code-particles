import { useEffect } from "react"
import { useTranslation } from "react-i18next"
import { Loader2, X } from "lucide-react"
import { useWikiStore } from "@/stores/wiki-store"
import { useOpencodeStore } from "@/stores/opencode-store"
import { SessionList } from "./session-list"
import { SetupCard } from "./setup-card"
import { MessageList } from "./message-list"
import { Composer } from "./composer"

function TabsStrip() {
  const { t } = useTranslation()
  const openSessionIds = useOpencodeStore((s) => s.openSessionIds)
  const activeSessionId = useOpencodeStore((s) => s.activeSessionId)
  const sessions = useOpencodeStore((s) => s.sessions)
  const streamingBySession = useOpencodeStore((s) => s.streamingBySession)
  const pendingPermissions = useOpencodeStore((s) => s.pendingPermissions)
  const setActiveSession = useOpencodeStore((s) => s.setActiveSession)
  const closeTab = useOpencodeStore((s) => s.closeTab)

  if (openSessionIds.length === 0) return null

  return (
    <div className="flex items-center gap-1 overflow-x-auto border-b px-3 py-1.5">
      {openSessionIds.map((id) => {
        const session = sessions.find((s) => s.id === id)
        const active = id === activeSessionId
        const waiting = pendingPermissions.some((p) => p.sessionID === id)
        return (
          <span
            key={id}
            className={`group inline-flex shrink-0 items-center gap-1.5 rounded-md px-2.5 py-1 text-xs ${
              active ? "bg-accent text-accent-foreground" : "text-muted-foreground hover:bg-accent/60"
            }`}
          >
            <button
              type="button"
              onClick={() => setActiveSession(id)}
              className="inline-flex max-w-44 items-center gap-1.5"
            >
              {streamingBySession[id] && <Loader2 className="h-3 w-3 animate-spin" />}
              {waiting && <span className="h-2 w-2 rounded-full bg-amber-500" />}
              <span className="truncate">{session?.title ?? id}</span>
            </button>
            <button
              type="button"
              onClick={() => closeTab(id)}
              className="rounded p-0.5 opacity-0 hover:bg-muted group-hover:opacity-100"
              title={t("opencode.stop")}
            >
              <X className="h-3 w-3" />
            </button>
          </span>
        )
      })}
    </div>
  )
}

export function OpencodeView() {
  const { t } = useTranslation()
  const projectPath = useWikiStore((s) => s.project?.path ?? null)
  const activeSessionId = useOpencodeStore((s) => s.activeSessionId)
  const serverState = useOpencodeStore((s) => s.server?.state ?? null)
  const error = useOpencodeStore((s) => s.error)
  const init = useOpencodeStore((s) => s.init)

  useEffect(() => {
    if (projectPath) {
      void init(projectPath)
    }
  }, [projectPath, init])

  const ready = serverState === "ready"

  return (
    <div className="flex h-full">
      <SessionList />
      <div className="flex min-w-0 flex-1 flex-col">
        {error && ready && (
          <div className="border-b border-destructive/40 bg-destructive/10 px-4 py-2 text-sm text-destructive">
            {error}
          </div>
        )}
        {ready ? (
          <>
            <TabsStrip />
            {activeSessionId ? (
              <>
                <MessageList sessionId={activeSessionId} />
                <Composer />
              </>
            ) : (
              <>
                <div className="flex flex-1 items-center justify-center px-6">
                  <p className="text-center text-sm text-muted-foreground">
                    {t("opencode.createFirst")}
                  </p>
                </div>
                <Composer />
              </>
            )}
          </>
        ) : (
          <SetupCard />
        )}
      </div>
    </div>
  )
}
