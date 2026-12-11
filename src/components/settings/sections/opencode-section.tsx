import { useEffect, useRef } from "react"
import { useTranslation } from "react-i18next"
import { Download, Loader2, RefreshCw } from "lucide-react"
import { Label } from "@/components/ui/label"
import type { SettingsDraft, DraftSetter } from "../settings-types"
import { useOpencodeStore } from "@/stores/opencode-store"

interface Props {
  draft: SettingsDraft
  setDraft: DraftSetter
}

export function OpencodeSection({ draft, setDraft }: Props) {
  const { t } = useTranslation()
  const binary = useOpencodeStore((s) => s.binary)
  const binaryOverride = useOpencodeStore((s) => s.binaryOverride)
  const binaryBusy = useOpencodeStore((s) => s.binaryBusy)
  const binaryLog = useOpencodeStore((s) => s.binaryLog)
  const server = useOpencodeStore((s) => s.server)
  const detectBinary = useOpencodeStore((s) => s.detectBinary)
  const installBinary = useOpencodeStore((s) => s.installBinary)
  const upgradeBinary = useOpencodeStore((s) => s.upgradeBinary)
  const startServer = useOpencodeStore((s) => s.startServer)
  const stopServer = useOpencodeStore((s) => s.stopServer)
  const restartServer = useOpencodeStore((s) => s.restartServer)
  const syncedRef = useRef(false)

  // Seed the draft field from the persisted override once on mount.
  useEffect(() => {
    if (syncedRef.current) return
    syncedRef.current = true
    if (binaryOverride && !draft.opencodeBinaryPath) {
      setDraft("opencodeBinaryPath", binaryOverride)
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [binaryOverride])

  const starting = server?.state === "starting"
  const logLines = binaryBusy ? binaryLog : (server?.logTail ?? [])

  return (
    <div className="space-y-6">
      <div>
        <h2 className="text-xl font-semibold">{t("settings.sections.opencode.title")}</h2>
        <p className="mt-1 text-sm text-muted-foreground">
          {t("settings.sections.opencode.description")}
        </p>
      </div>

      <div className="space-y-2">
        <Label>{t("settings.sections.opencode.binaryPath")}</Label>
        <input
          value={draft.opencodeBinaryPath}
          onChange={(e) => setDraft("opencodeBinaryPath", e.target.value)}
          placeholder="opencode"
          className="w-full rounded-md border border-input bg-background px-3 py-2 font-mono text-sm focus:outline-none focus:ring-2 focus:ring-ring"
        />
        <p className="text-xs text-muted-foreground">
          {t("settings.sections.opencode.binaryPathHint")}
        </p>
        <p className="font-mono text-xs text-muted-foreground">
          {binary?.path
            ? t("opencode.detected", { version: binary.version ?? "?", path: binary.path })
            : t("opencode.notInstalled")}
        </p>
      </div>

      <div className="flex flex-wrap items-center gap-2">
        <button
          type="button"
          disabled={binaryBusy}
          onClick={() => void detectBinary()}
          className="inline-flex items-center gap-2 rounded-md border px-3 py-2 text-sm disabled:opacity-50"
        >
          <RefreshCw className="h-4 w-4" />
          {t("opencode.rescan")}
        </button>
        <button
          type="button"
          disabled={binaryBusy || Boolean(binary?.path)}
          onClick={() => void installBinary()}
          className="inline-flex items-center gap-2 rounded-md border px-3 py-2 text-sm disabled:opacity-50"
        >
          {binaryBusy ? <Loader2 className="h-4 w-4 animate-spin" /> : <Download className="h-4 w-4" />}
          {binaryBusy ? t("opencode.installing") : t("opencode.install")}
        </button>
        <button
          type="button"
          disabled={binaryBusy || !binary?.path}
          onClick={() => void upgradeBinary()}
          className="inline-flex items-center gap-2 rounded-md border px-3 py-2 text-sm disabled:opacity-50"
        >
          {binaryBusy ? <Loader2 className="h-4 w-4 animate-spin" /> : <Download className="h-4 w-4" />}
          {t("opencode.upgrade")}
        </button>
      </div>

      <div className="space-y-2">
        <Label>
          {t("opencode.title")} — {server?.state ?? "stopped"}
          {server?.state === "ready" ? ` · ${t("opencode.ready")}` : ""}
        </Label>
        <div className="flex flex-wrap items-center gap-2">
          <button
            type="button"
            disabled={!binary?.path || starting || server?.state === "ready"}
            onClick={() => void startServer()}
            className="inline-flex items-center gap-2 rounded-md border px-3 py-2 text-sm disabled:opacity-50"
          >
            {starting ? <Loader2 className="h-4 w-4 animate-spin" /> : null}
            {t("opencode.startServer")}
          </button>
          <button
            type="button"
            disabled={server?.state !== "ready"}
            onClick={() => void stopServer()}
            className="inline-flex items-center gap-2 rounded-md border px-3 py-2 text-sm disabled:opacity-50"
          >
            {t("opencode.stopServer")}
          </button>
          <button
            type="button"
            disabled={!binary?.path || starting}
            onClick={() => void restartServer()}
            className="inline-flex items-center gap-2 rounded-md border px-3 py-2 text-sm disabled:opacity-50"
          >
            <RefreshCw className="h-4 w-4" />
            {t("opencode.restart")}
          </button>
        </div>
        {server?.state === "error" && server.error && (
          <p className="text-sm text-destructive">{server.error}</p>
        )}
      </div>

      {logLines.length > 0 && (
        <div className="space-y-2">
          <Label>{t("opencode.logTail")}</Label>
          <pre className="max-h-64 overflow-auto rounded-md bg-muted px-3 py-2 font-mono text-xs leading-relaxed">
            {logLines.join("\n")}
          </pre>
        </div>
      )}
    </div>
  )
}
