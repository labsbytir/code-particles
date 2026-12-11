import { useEffect, useRef } from "react"
import { useTranslation } from "react-i18next"
import ReactMarkdown from "react-markdown"
import remarkGfm from "remark-gfm"
import remarkMath from "remark-math"
import rehypeKatex from "rehype-katex"
import "katex/dist/katex.min.css"
import { ChevronDown, Wrench } from "lucide-react"
import { useOpencodeStore } from "@/stores/opencode-store"
import { modelRefLabel, type OpencodeMessage } from "@/lib/opencode"
import type { OpencodePartRecord } from "@/lib/opencode-events"

function MarkdownText({ text }: { text: string }) {
  return (
    <div className="chat-markdown">
      <ReactMarkdown remarkPlugins={[remarkGfm, remarkMath]} rehypePlugins={[rehypeKatex]}>
        {text}
      </ReactMarkdown>
    </div>
  )
}

function stringifyCap(value: unknown): string {
  if (value == null) return ""
  if (typeof value === "string") return value.slice(0, 2000)
  try {
    return JSON.stringify(value, null, 2).slice(0, 2000)
  } catch {
    return String(value).slice(0, 2000)
  }
}

function toolName(part: OpencodePartRecord): string {
  if (typeof part.tool === "string") return part.tool
  const tool = part.tool as { name?: unknown } | undefined
  return typeof tool?.name === "string" ? tool.name : "tool"
}

function toolState(part: OpencodePartRecord): string {
  const state = part.state as { status?: unknown } | string | undefined
  if (typeof state === "string") return state
  return typeof state?.status === "string" ? state.status : ""
}

function PartView({ part }: { part: OpencodePartRecord }) {
  const { t } = useTranslation()
  const type = part.type ?? ""
  const text = typeof part.text === "string" ? part.text : ""

  if (type === "text") {
    return text ? <MarkdownText text={text} /> : null
  }
  if (type === "reasoning") {
    if (!text) return null
    return (
      <details className="group rounded-md border bg-muted/40 px-3 py-2">
        <summary className="flex cursor-pointer list-none items-center gap-1 text-xs font-medium text-muted-foreground [&::-webkit-details-marker]:hidden">
          <ChevronDown className="h-3.5 w-3.5 transition-transform group-open:rotate-180" />
          {t("opencode.thinking")}
        </summary>
        <div className="mt-2 whitespace-pre-wrap text-sm text-muted-foreground">{text}</div>
      </details>
    )
  }
  if (type === "tool") {
    const state = toolState(part)
    const input = stringifyCap(part.input)
    const output = stringifyCap(part.output ?? part.result)
    return (
      <div className="rounded-md border px-3 py-2">
        <div className="flex items-center gap-2 text-xs font-medium">
          <Wrench className="h-3.5 w-3.5 text-muted-foreground" />
          <span className="font-mono">{toolName(part)}</span>
          {state && (
            <span className="rounded-full bg-muted px-2 py-0.5 text-[10px] text-muted-foreground">
              {state}
            </span>
          )}
        </div>
        {input && (
          <div className="mt-2">
            <p className="text-[11px] font-medium text-muted-foreground">{t("opencode.input")}</p>
            <pre className="mt-0.5 max-h-40 overflow-auto whitespace-pre-wrap font-mono text-xs">{input}</pre>
          </div>
        )}
        {output && (
          <div className="mt-2">
            <p className="text-[11px] font-medium text-muted-foreground">{t("opencode.output")}</p>
            <pre className="mt-0.5 max-h-40 overflow-auto whitespace-pre-wrap font-mono text-xs">{output}</pre>
          </div>
        )}
      </div>
    )
  }
  if (type.startsWith("step-") || type === "snapshot" || type === "compaction") {
    return null
  }
  // Unknown part kinds: keep them inspectable instead of dropping silently.
  return (
    <details className="rounded-md border px-3 py-2">
      <summary className="cursor-pointer font-mono text-xs text-muted-foreground">{type || "part"}</summary>
      <pre className="mt-1 max-h-40 overflow-auto whitespace-pre-wrap font-mono text-xs">
        {stringifyCap(part)}
      </pre>
    </details>
  )
}

function messageText(message: OpencodeMessage): string {
  if (message.text) return message.text
  const source = message.parts.length > 0 ? message.parts : message.content
  return source
    .map((p) => (typeof p.text === "string" ? p.text : ""))
    .join("")
}

function MessageItem({ message }: { message: OpencodeMessage }) {
  const { t } = useTranslation()
  const models = useOpencodeStore((s) => s.models)

  if (message.type === "model-switched") {
    const ref = message.model as { id?: string; providerID?: string; variant?: string } | null | undefined
    return (
      <div className="flex justify-center py-1">
        <span className="rounded-full bg-muted px-3 py-1 text-[11px] text-muted-foreground">
          {t("opencode.modelSwitched", {
            model: modelRefLabel(ref ? { id: ref.id, providerID: ref.providerID ?? "", variant: ref.variant } : null, models),
          })}
        </span>
      </div>
    )
  }

  if (message.type === "user") {
    return (
      <div className="flex justify-end">
        <div className="max-w-[80%] whitespace-pre-wrap rounded-2xl bg-secondary px-4 py-2.5 text-sm">
          {messageText(message)}
        </div>
      </div>
    )
  }

  const parts = message.content.length > 0 ? message.content : message.parts
  const errorMessage =
    message.error && typeof message.error === "object" && "message" in (message.error as object)
      ? String((message.error as { message?: unknown }).message ?? "")
      : message.error
        ? stringifyCap(message.error)
        : ""

  return (
    <div className="space-y-2">
      {parts.map((part, i) => (
        <PartView key={part.id ?? `${message.id}-${i}`} part={part} />
      ))}
      {errorMessage && (
        <div className="rounded-md border border-destructive/40 bg-destructive/10 px-3 py-2 text-sm text-destructive">
          {errorMessage}
        </div>
      )}
    </div>
  )
}

export function MessageList({ sessionId }: { sessionId: string }) {
  const messages = useOpencodeStore((s) => s.messagesBySession[sessionId])
  const streaming = useOpencodeStore((s) => s.streamingBySession[sessionId])
  const containerRef = useRef<HTMLDivElement>(null)
  const nearBottomRef = useRef(true)

  const lastTextLength = (() => {
    const last = messages?.[messages.length - 1]
    if (!last) return 0
    const parts = last.content.length > 0 ? last.content : last.parts
    return parts.reduce((acc, p) => acc + (typeof p.text === "string" ? p.text.length : 0), 0)
  })()

  useEffect(() => {
    const el = containerRef.current
    if (el && nearBottomRef.current) {
      el.scrollTop = el.scrollHeight
    }
  }, [messages?.length, lastTextLength, streaming])

  const showTyping =
    streaming &&
    (messages?.length ?? 0) > 0 &&
    (messages?.[messages.length - 1]?.type === "user" ||
      ((messages?.[messages.length - 1]?.content.length ?? 0) === 0 &&
        (messages?.[messages.length - 1]?.parts.length ?? 0) === 0))

  return (
    <div
      ref={containerRef}
      onScroll={(e) => {
        const el = e.currentTarget
        nearBottomRef.current = el.scrollHeight - el.scrollTop - el.clientHeight < 120
      }}
      className="min-h-0 flex-1 overflow-y-auto px-4 py-4"
    >
      <div className="mx-auto w-full max-w-3xl space-y-4">
        {(messages ?? []).map((message) => (
          <MessageItem key={message.id} message={message} />
        ))}
        {streaming && showTyping && (
          <div className="flex gap-1 px-1 py-2" aria-hidden>
            <span className="h-2 w-2 animate-bounce rounded-full bg-muted-foreground/60" />
            <span className="h-2 w-2 animate-bounce rounded-full bg-muted-foreground/60 [animation-delay:150ms]" />
            <span className="h-2 w-2 animate-bounce rounded-full bg-muted-foreground/60 [animation-delay:300ms]" />
          </div>
        )}
      </div>
    </div>
  )
}
