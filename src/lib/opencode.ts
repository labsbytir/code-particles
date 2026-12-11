/**
 * Typed wrappers over the Rust `opencode_*` Tauri commands plus pure
 * catalog helpers for the model/reasoning pickers. Types mirror the
 * serde structs in src-tauri/src/opencode/api.rs and binary.rs.
 */
import { invoke } from "@tauri-apps/api/core"
import type { OpencodeLocalMessage } from "./opencode-events"

export type { OpencodeLocalMessage }

export interface OpencodeModelVariant {
  id: string
}

export interface OpencodeModel {
  id: string
  providerId: string
  name: string
  variants: OpencodeModelVariant[]
  capabilities?: unknown
  cost?: unknown
  limit?: { context?: number; output?: number } | unknown
  enabled: boolean
  status: string
}

export interface OpencodeProvider {
  id: string
  name?: string | null
}

export interface OpencodeAgent {
  id: string
  name: string
  description?: string | null
  hidden?: boolean | null
}

export interface OpencodeModelRef {
  id?: string
  providerID: string
  variant?: string
}

export interface OpencodeSession {
  id: string
  title?: string | null
  model?: OpencodeModelRef | null
  time?: unknown
}

export interface OpencodeMessage extends OpencodeLocalMessage {}

export interface BinaryInfo {
  path: string | null
  version: string | null
  checked: string[]
}

export type InstallPlan =
  | { kind: "curlScript"; command: string }
  | { kind: "manual"; commands: string[] }

export interface ServerStatus {
  state: string
  baseUrl: string | null
  error: string | null
  logTail: string[]
}

export interface OpencodeSelection {
  providerID: string
  modelID: string
  variant?: string
  agentID?: string
}

// ── Invoke wrappers ────────────────────────────────────────────────────

export const opencodeDetectBinary = (overridePath?: string | null) =>
  invoke<BinaryInfo>("opencode_detect_binary", { overridePath: overridePath ?? null })

export const opencodeInstallPlan = () => invoke<InstallPlan>("opencode_install_plan")

export const opencodeInstallBinary = () => invoke<void>("opencode_install_binary")

export const opencodeUpgradeBinary = (binary: string) =>
  invoke<void>("opencode_upgrade_binary", { binary })

export const opencodeServerStart = (binary: string) =>
  invoke<ServerStatus>("opencode_server_start", { binary })

export const opencodeServerStop = () => invoke<ServerStatus>("opencode_server_stop")

export const opencodeServerStatus = () => invoke<ServerStatus>("opencode_server_status")

export const opencodeListModels = (directory: string) =>
  invoke<OpencodeModel[]>("opencode_list_models", { directory })

export const opencodeListProviders = () => invoke<OpencodeProvider[]>("opencode_list_providers")

export const opencodeListAgents = () => invoke<OpencodeAgent[]>("opencode_list_agents")

export const opencodeListSessions = (directory: string) =>
  invoke<OpencodeSession[]>("opencode_list_sessions", { directory })

export const opencodeCreateSession = (args: {
  directory: string
  title?: string | null
  agentId?: string | null
  model?: OpencodeModelRef | null
}) =>
  invoke<OpencodeSession>("opencode_create_session", {
    directory: args.directory,
    title: args.title ?? null,
    agentId: args.agentId ?? null,
    model: args.model ?? null,
  })

export const opencodeSendPrompt = (sessionId: string, text: string) =>
  invoke<unknown>("opencode_send_prompt", { sessionId, text })

export const opencodeSwitchModel = (sessionId: string, model: OpencodeModelRef) =>
  invoke<unknown>("opencode_switch_model", { sessionId, model })

export const opencodeInterrupt = (sessionId: string) =>
  invoke<unknown>("opencode_interrupt", { sessionId })

export const opencodeListMessages = (sessionId: string) =>
  invoke<OpencodeMessage[]>("opencode_list_messages", { sessionId })

export const opencodeReplyPermission = (sessionId: string, requestId: string, reply: string) =>
  invoke<unknown>("opencode_reply_permission", { sessionId, requestId, reply })

// ── Pure catalog helpers ───────────────────────────────────────────────

export interface ModelGroup {
  providerId: string
  providerName: string
  models: OpencodeModel[]
}

export function groupModelsByProvider(
  models: OpencodeModel[],
  providers: OpencodeProvider[],
): ModelGroup[] {
  const names = new Map(providers.map((p) => [p.id, p.name ?? p.id]))
  const groups = new Map<string, OpencodeModel[]>()
  for (const model of models) {
    const list = groups.get(model.providerId) ?? []
    list.push(model)
    groups.set(model.providerId, list)
  }
  return [...groups.entries()].map(([providerId, list]) => ({
    providerId,
    providerName: names.get(providerId) ?? providerId,
    models: list,
  }))
}

export interface VariantOption {
  id?: string
  label: string
}

export function variantOptionsFor(model: OpencodeModel | null | undefined): VariantOption[] {
  if (!model) return [{ id: undefined, label: "Default" }]
  return [
    { id: undefined, label: "Default" },
    ...(model.variants ?? []).map((v) => ({ id: v.id, label: v.id })),
  ]
}

export function modelRefLabel(
  ref: OpencodeModelRef | null | undefined,
  models: OpencodeModel[],
): string {
  if (!ref) return "No model"
  const modelName = models.find((m) => m.providerId === ref.providerID && m.id === ref.id)?.name
    ?? (ref.id ? `${ref.providerID}/${ref.id}` : ref.providerID)
  return ref.variant ? `${modelName} · ${ref.variant}` : modelName
}

export function selectionToRef(selection: OpencodeSelection | null | undefined): OpencodeModelRef | null {
  if (!selection?.providerID || !selection?.modelID) return null
  return {
    id: selection.modelID,
    providerID: selection.providerID,
    ...(selection.variant ? { variant: selection.variant } : {}),
  }
}
