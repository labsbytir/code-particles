import { useEffect, useState } from "react"
import { useTranslation } from "react-i18next"
import { Download, Loader2, RefreshCw, Terminal } from "lucide-react"
import { useOpencodeStore } from "@/stores/opencode-store"
import { opencodeInstallPlan, type InstallPlan } from "@/lib/opencode"

export function SetupCard() {
  const { t } = useTranslation()
  const binary = useOpencodeStore((s) => s.binary)
  const binaryBusy = useOpencodeStore((s) => s.binaryBusy)
  const binaryLog = useOpencodeStore((s) => s.binaryLog)
  const server = useOpencodeStore((s) => s.server)
  const installBinary = useOpencodeStore((s) => s.installBinary)
  const upgradeBinary = useOpencodeStore((s) => s.upgradeBinary)
  const restartServer = useOpencodeStore((s) => s.restartServer)
  const startServer = useOpencodeStore((s) => s.startServer)
  const detectBinary = useOpencodeStore((s) => s.detectBinary)
  const [plan, setPlan] = useState<InstallPlan | null>(null)

  useEffect(() => {
    if (!binary?.path) {
      void opencodeInstallPlan().then(setPlan).catch(() => undefined)
    }
  }, [binary?.path])

  if (server?.state === "ready" && binary?.path) {
    return null
  }

  const starting = server?.state === "starting"
  const serverError = server?.state === "error"
  const logLines = binaryBusy ? binaryLog : (server?.logTail ?? [])

  return (
    <div className="flex h-full items-center justify-center p-6">
      <div className="w-full max-w-xl rounded-xl border bg-card p-6 shadow-sm">
        {!binary?.path ? (
          <>
            <h2 className="text-lg font-semibold">{t("opencode.noBinaryTitle")}</h2>
            <p className="mt-2 text-sm text-muted-foreground">{t("opencode.noBinaryBody")}</p>
            {binary && binary.checked.length > 0 && (
              <div className="mt-4">
                <p className="text-xs font-medium text-muted-foreground">
                  {t("opencode.checkedPaths")}
                </p>
                <ul className="mt-1 space-y-0.5 font-mono text-xs text-muted-foreground">
                  {binary.checked.map((p) => (
                    <li key={p} className="truncate">
                      {p}
                    </li>
                  ))}
                </ul>
              </div>
            )}
            {plan?.kind === "curlScript" && (
              <div className="mt-4 rounded-md bg-muted px-3 py-2 font-mono text-xs">
                {plan.command}
              </div>
            )}
            {plan?.kind === "manual" && (
              <div className="mt-4">
                <p className="text-xs font-medium text-muted-foreground">
                  {t("opencode.manualInstall")}
                </p>
                <div className="mt-1 space-y-1 rounded-md bg-muted px-3 py-2 font-mono text-xs">
                  {plan.commands.map((c) => (
                    <div key={c}>{c}</div>
                  ))}
                </div>
              </div>
            )}
            <div className="mt-5 flex items-center gap-2">
              <button
                type="button"
                disabled={binaryBusy || plan?.kind === "manual"}
                onClick={() => void installBinary()}
                className="inline-flex items-center gap-2 rounded-md bg-primary px-4 py-2 text-sm font-medium text-primary-foreground disabled:opacity-50"
              >
                {binaryBusy ? <Loader2 className="h-4 w-4 animate-spin" /> : <Download className="h-4 w-4" />}
                {binaryBusy ? t("opencode.installing") : t("opencode.install")}
              </button>
              <button
                type="button"
                disabled={binaryBusy}
                onClick={() => void detectBinary()}
                className="inline-flex items-center gap-2 rounded-md border px-4 py-2 text-sm disabled:opacity-50"
              >
                <RefreshCw className="h-4 w-4" />
                {t("opencode.rescan")}
              </button>
            </div>
          </>
        ) : (
          <>
            <p className="font-mono text-xs text-muted-foreground">
              {t("opencode.detected", { version: binary.version ?? "?", path: binary.path })}
            </p>
            {starting && (
              <p className="mt-4 inline-flex items-center gap-2 text-sm">
                <Loader2 className="h-4 w-4 animate-spin" />
                {t("opencode.serverStarting")}
              </p>
            )}
            {serverError && (
              <div className="mt-4 rounded-md border border-destructive/40 bg-destructive/10 px-3 py-2 text-sm">
                <p className="font-medium">{t("opencode.serverError")}</p>
                {server.error && <p className="mt-1 text-muted-foreground">{server.error}</p>}
              </div>
            )}
            {!starting && !serverError && server?.state !== "ready" && (
              <div className="mt-5 flex items-center gap-2">
                <button
                  type="button"
                  onClick={() => void startServer()}
                  className="inline-flex items-center gap-2 rounded-md bg-primary px-4 py-2 text-sm font-medium text-primary-foreground"
                >
                  {t("opencode.startServer")}
                </button>
              </div>
            )}
            {serverError && (
              <div className="mt-5 flex items-center gap-2">
                <button
                  type="button"
                  disabled={binaryBusy}
                  onClick={() => void upgradeBinary()}
                  className="inline-flex items-center gap-2 rounded-md bg-primary px-4 py-2 text-sm font-medium text-primary-foreground disabled:opacity-50"
                >
                  {binaryBusy ? <Loader2 className="h-4 w-4 animate-spin" /> : <Download className="h-4 w-4" />}
                  {t("opencode.upgrade")}
                </button>
                <button
                  type="button"
                  disabled={binaryBusy}
                  onClick={() => void restartServer()}
                  className="inline-flex items-center gap-2 rounded-md border px-4 py-2 text-sm disabled:opacity-50"
                >
                  <RefreshCw className="h-4 w-4" />
                  {t("opencode.restart")}
                </button>
              </div>
            )}
          </>
        )}

        {(binaryBusy || serverError) && logLines.length > 0 && (
          <div className="mt-5">
            <p className="inline-flex items-center gap-1.5 text-xs font-medium text-muted-foreground">
              <Terminal className="h-3.5 w-3.5" />
              {binaryBusy ? t("opencode.binaryBusy") : t("opencode.logTail")}
            </p>
            <pre className="mt-1 max-h-48 overflow-auto rounded-md bg-muted px-3 py-2 font-mono text-xs leading-relaxed">
              {logLines.join("\n")}
            </pre>
          </div>
        )}
      </div>
    </div>
  )
}
