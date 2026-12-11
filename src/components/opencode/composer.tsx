import { useEffect, useMemo, useRef, useState } from "react"
import { useTranslation } from "react-i18next"
import { ArrowUp, ChevronDown, Search, ShieldAlert, Square } from "lucide-react"
import { useOpencodeStore } from "@/stores/opencode-store"
import {
  groupModelsByProvider,
  modelRefLabel,
  variantOptionsFor,
  type OpencodeModel,
  type OpencodeModelRef,
} from "@/lib/opencode"
import type { OpencodePermissionRequest } from "@/lib/opencode-events"

function formatContext(limit: unknown): string {
  const ctx = (limit as { context?: unknown } | undefined)?.context
  if (typeof ctx !== "number" || ctx <= 0) return ""
  return ctx >= 1000 ? `${Math.round(ctx / 1000)}k ctx` : `${ctx} ctx`
}

function ModelPicker() {
  const { t } = useTranslation()
  const models = useOpencodeStore((s) => s.models)
  const providers = useOpencodeStore((s) => s.providers)
  const selection = useOpencodeStore((s) => s.selection)
  const switchActiveModel = useOpencodeStore((s) => s.switchActiveModel)
  const [open, setOpen] = useState(false)
  const [query, setQuery] = useState("")

  const groups = useMemo(() => {
    const q = query.trim().toLowerCase()
    const filtered = q
      ? models.filter(
          (m) =>
            m.name.toLowerCase().includes(q) ||
            m.id.toLowerCase().includes(q) ||
            m.providerId.toLowerCase().includes(q),
        )
      : models
    return groupModelsByProvider(filtered, providers)
  }, [models, providers, query])

  const currentRef: OpencodeModelRef | null = selection?.providerID
    ? { id: selection.modelID, providerID: selection.providerID, variant: selection.variant }
    : null

  function pick(model: OpencodeModel) {
    const keepVariant = selection?.modelID === model.id ? selection.variant : undefined
    const ref: OpencodeModelRef = {
      id: model.id,
      providerID: model.providerId,
      ...(keepVariant ? { variant: keepVariant } : {}),
    }
    setOpen(false)
    void switchActiveModel(ref)
  }

  return (
    <div className="relative">
      <button
        type="button"
        onClick={() => setOpen((v) => !v)}
        className="inline-flex max-w-64 items-center gap-1.5 rounded-full border px-3 py-1.5 text-xs font-medium hover:bg-accent"
      >
        <span className="truncate">{modelRefLabel(currentRef, models)}</span>
        <ChevronDown className="h-3.5 w-3.5 shrink-0 text-muted-foreground" />
      </button>
      {open && (
        <>
          <div className="fixed inset-0 z-10" onClick={() => setOpen(false)} />
          <div className="absolute bottom-full left-0 z-20 mb-2 w-80 rounded-xl border bg-popover p-2 shadow-lg">
            <div className="relative mb-2">
              <Search className="pointer-events-none absolute left-2 top-1/2 h-3.5 w-3.5 -translate-y-1/2 text-muted-foreground" />
              <input
                autoFocus
                value={query}
                onChange={(e) => setQuery(e.target.value)}
                placeholder={t("opencode.searchModels")}
                className="w-full rounded-md border bg-background py-1.5 pl-7 pr-2 text-sm outline-none focus:ring-1 focus:ring-ring"
              />
            </div>
            <div className="max-h-72 overflow-y-auto">
              {groups.length === 0 && (
                <p className="px-2 py-3 text-center text-xs text-muted-foreground">
                  {t("opencode.noModelSelected")}
                </p>
              )}
              {groups.map((group) => (
                <div key={group.providerId} className="mb-1">
                  <p className="px-2 pb-1 pt-2 text-[11px] font-semibold text-muted-foreground">
                    {group.providerName}
                  </p>
                  {group.models.map((model) => (
                    <button
                      key={`${model.providerId}/${model.id}`}
                      type="button"
                      onClick={() => pick(model)}
                      className="flex w-full items-baseline gap-2 rounded-md px-2 py-1.5 text-left hover:bg-accent"
                    >
                      <span className="min-w-0 flex-1 truncate text-sm">{model.name}</span>
                      <span className="shrink-0 text-[11px] text-muted-foreground">
                        {formatContext(model.limit)}
                      </span>
                    </button>
                  ))}
                </div>
              ))}
            </div>
          </div>
        </>
      )}
    </div>
  )
}

function ReasoningPicker() {
  const { t } = useTranslation()
  const models = useOpencodeStore((s) => s.models)
  const selection = useOpencodeStore((s) => s.selection)
  const switchActiveModel = useOpencodeStore((s) => s.switchActiveModel)
  const [open, setOpen] = useState(false)

  const selectedModel = models.find(
    (m) => m.providerId === selection?.providerID && m.id === selection?.modelID,
  )
  const options = variantOptionsFor(selectedModel)
  const currentLabel = selection?.variant ?? t("opencode.defaultReasoning")

  function pick(variantId?: string) {
    setOpen(false)
    if (!selection?.providerID || !selection?.modelID) return
    void switchActiveModel({
      id: selection.modelID,
      providerID: selection.providerID,
      ...(variantId ? { variant: variantId } : {}),
    })
  }

  return (
    <div className="relative">
      <button
        type="button"
        onClick={() => setOpen((v) => !v)}
        className="inline-flex items-center gap-1.5 rounded-full border px-3 py-1.5 text-xs font-medium hover:bg-accent"
        title={t("opencode.reasoning")}
      >
        {currentLabel}
        <ChevronDown className="h-3.5 w-3.5 text-muted-foreground" />
      </button>
      {open && (
        <>
          <div className="fixed inset-0 z-10" onClick={() => setOpen(false)} />
          <div className="absolute bottom-full left-0 z-20 mb-2 w-44 rounded-xl border bg-popover p-1.5 shadow-lg">
            {options.map((opt) => (
              <button
                key={opt.id ?? "__default"}
                type="button"
                onClick={() => pick(opt.id)}
                className="block w-full rounded-md px-2 py-1.5 text-left text-sm hover:bg-accent"
              >
                {opt.id === undefined ? t("opencode.defaultReasoning") : opt.label}
              </button>
            ))}
          </div>
        </>
      )}
    </div>
  )
}

function AgentPicker() {
  const { t } = useTranslation()
  const agents = useOpencodeStore((s) => s.agents)
  const selection = useOpencodeStore((s) => s.selection)
  const setSelection = useOpencodeStore((s) => s.setSelection)
  const visible = agents.filter((a) => !a.hidden)

  return (
    <select
      value={selection?.agentID ?? ""}
      onChange={(e) =>
        setSelection({
          providerID: selection?.providerID ?? "",
          modelID: selection?.modelID ?? "",
          variant: selection?.variant,
          agentID: e.target.value || undefined,
        })
      }
      title={t("opencode.agent")}
      className="max-w-40 rounded-full border bg-transparent px-2.5 py-1.5 text-xs font-medium outline-none hover:bg-accent"
    >
      <option value="">{t("opencode.agent")}</option>
      {visible.map((agent) => (
        <option key={agent.id} value={agent.id}>
          {agent.name}
        </option>
      ))}
    </select>
  )
}

function PermissionCards({ sessionId }: { sessionId: string }) {
  const { t } = useTranslation()
  const permissions = useOpencodeStore((s) =>
    s.pendingPermissions.filter((p) => p.sessionID === sessionId),
  )
  const replyPermission = useOpencodeStore((s) => s.replyPermission)
  if (permissions.length === 0) return null

  function describe(p: OpencodePermissionRequest): string {
    const parts: string[] = []
    if (typeof p.raw.permission === "string") parts.push(p.raw.permission)
    if (Array.isArray(p.raw.patterns)) parts.push(p.raw.patterns.join(", "))
    const meta = p.raw.metadata as { description?: unknown } | undefined
    if (typeof meta?.description === "string") parts.push(meta.description)
    return parts.filter(Boolean).join(" — ")
  }

  return (
    <div className="mb-2 space-y-2">
      {permissions.map((p) => (
        <div key={p.requestID} className="rounded-lg border border-amber-500/40 bg-amber-500/10 px-3 py-2.5">
          <p className="inline-flex items-center gap-1.5 text-sm font-medium">
            <ShieldAlert className="h-4 w-4 text-amber-600" />
            {t("opencode.permissionTitle")}
          </p>
          {describe(p) && <p className="mt-1 font-mono text-xs text-muted-foreground">{describe(p)}</p>}
          <div className="mt-2 flex gap-2">
            <button
              type="button"
              onClick={() => void replyPermission(sessionId, p.requestID, "once")}
              className="rounded-md bg-primary px-3 py-1.5 text-xs font-medium text-primary-foreground"
            >
              {t("opencode.allowOnce")}
            </button>
            <button
              type="button"
              onClick={() => void replyPermission(sessionId, p.requestID, "always")}
              className="rounded-md border px-3 py-1.5 text-xs font-medium"
            >
              {t("opencode.allowAlways")}
            </button>
            <button
              type="button"
              onClick={() => void replyPermission(sessionId, p.requestID, "reject")}
              className="rounded-md border px-3 py-1.5 text-xs font-medium text-destructive"
            >
              {t("opencode.deny")}
            </button>
          </div>
        </div>
      ))}
    </div>
  )
}

export function Composer() {
  const { t } = useTranslation()
  const activeSessionId = useOpencodeStore((s) => s.activeSessionId)
  const streaming = useOpencodeStore((s) =>
    s.activeSessionId ? s.streamingBySession[s.activeSessionId] : false,
  )
  const serverReady = useOpencodeStore((s) => s.server?.state === "ready")
  const sendPrompt = useOpencodeStore((s) => s.sendPrompt)
  const stopSession = useOpencodeStore((s) => s.stopSession)
  const [text, setText] = useState("")
  const textareaRef = useRef<HTMLTextAreaElement>(null)

  useEffect(() => {
    const el = textareaRef.current
    if (!el) return
    el.style.height = "auto"
    el.style.height = `${Math.min(el.scrollHeight, 160)}px`
  }, [text])

  const canSend = Boolean(activeSessionId && serverReady && text.trim())

  function submit() {
    if (!canSend) return
    const value = text
    setText("")
    void sendPrompt(value)
  }

  return (
    <div className="border-t px-4 py-3">
      <div className="mx-auto w-full max-w-3xl">
        {activeSessionId && <PermissionCards sessionId={activeSessionId} />}
        <div className="rounded-2xl border bg-background p-2 shadow-sm">
          <textarea
            ref={textareaRef}
            value={text}
            onChange={(e) => setText(e.target.value)}
            onKeyDown={(e) => {
              if (e.key === "Enter" && !e.shiftKey) {
                e.preventDefault()
                submit()
              }
            }}
            rows={1}
            disabled={!activeSessionId || !serverReady}
            placeholder={
              activeSessionId ? t("opencode.placeholder") : t("opencode.createFirst")
            }
            className="max-h-40 w-full resize-none bg-transparent px-2 py-1.5 text-sm outline-none placeholder:text-muted-foreground disabled:opacity-50"
          />
          <div className="flex items-center gap-2 px-1 pb-0.5">
            <ModelPicker />
            <ReasoningPicker />
            <AgentPicker />
            <span className="flex-1" />
            {streaming && activeSessionId ? (
              <button
                type="button"
                onClick={() => void stopSession(activeSessionId)}
                className="inline-flex h-8 w-8 items-center justify-center rounded-full border hover:bg-accent"
                title={t("opencode.stop")}
              >
                <Square className="h-3.5 w-3.5" />
              </button>
            ) : (
              <button
                type="button"
                disabled={!canSend}
                onClick={submit}
                className="inline-flex h-8 w-8 items-center justify-center rounded-full bg-primary text-primary-foreground disabled:opacity-40"
                title={t("opencode.send")}
              >
                <ArrowUp className="h-4 w-4" />
              </button>
            )}
          </div>
        </div>
      </div>
    </div>
  )
}
