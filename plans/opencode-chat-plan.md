# OpenCode Chat Phase 1 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add a ChatGPT-style OpenCode chat view to Code Particles powered by the user's on-device OpenCode CLI: scan/install the binary, spawn a managed `opencode serve`, list its models, and chat in parallel sessions with per-session model + reasoning level.

**Architecture:** Rust owns everything process-shaped — binary discovery/install and the managed server child, an HTTP proxy to the OpenCode V2 API, and one SSE subscription bridged to Tauri events. The frontend is a new `opencode` view (session list + chat window + composer pickers) driven by a zustand store; OpenCode holds all sessions, auth, and model state server-side. The existing wiki chat is untouched.

**Tech Stack:** Tauri v2 (Rust, reqwest, which), React 19 + TypeScript + zustand, OpenCode V2 HTTP API (`/api/model`, `/api/session`, `/api/event`, `/api/agent`, `/api/provider`), SSE via reqwest byte streams.

**Spec:** `plans/opencode-chat-design.md`

## Global Constraints

- Models and provider auth come only from the user's OpenCode CLI/config. Code Particles must not collect, store, or send provider API keys for this feature.
- Binary discovery order: Settings override → `PATH` → `~/.opencode/bin/opencode` → `/opt/homebrew/bin/opencode` → `/usr/local/bin/opencode` → `~/.bun/bin/opencode` → `~/.local/bin/opencode`.
- Install runs only from an explicit button click showing the exact command first: `curl -fsSL https://opencode.ai/v2/install | bash` (macOS/Linux); Windows shows manual commands (npm `@opencode/cli`, direct downloads). Upgrade runs `opencode upgrade`.
- Managed server: one `opencode serve --hostname 127.0.0.1 --port 0` per app run, random `OPENCODE_SERVER_PASSWORD` per spawn, killed on app quit. Health probe is `GET /api/model?types=chat`, never `/api/info`.
- All OpenCode API calls go through Rust (no webview-direct calls): commands `opencode_*`, events `opencode://event` (server events) and `opencode://binary-output` (install/upgrade log lines).
- Sessions are location-scoped to the current wiki project path (`location[directory]` query param / `location.directory` in create body).
- Work on branch `sandbox`, one commit per task, push after each commit. Rust cannot be compiled on the dev machine (no cargo) — Rust unit tests are written per task and run in CI/on a toolchain machine; every Rust commit body notes this.

## Review Focus

- Binary present but API-incompatible (probe fails): setup card shows detected version + log tail and offers Upgrade; the view must not spin or crash-loop.
- Server dies mid-chat: composer disables, header shows error state, Restart brings sessions back (they persist server-side) — no silent hang.
- Two sessions streaming at once: events demux strictly by `sessionID`; no text/tool cross-talk between tabs (pinned by reducer test in Task 5).
- Model with zero variants or catalog-only entries: picker shows only enabled chat models (`types=chat`, `enabled=true`); reasoning picker degrades to just "Default".
- Permission asked in an inactive tab: tab shows a waiting badge; reply (once/always/deny) still works after switching to it.
- Project folder deleted/moved while sessions open: API errors surface in that session's pane; other sessions keep working.

---

### Task 0: Spike — pin the live API contracts

**Files:**
- Create: `plans/opencode-spike-notes.md`

**Interfaces:**
- Produces: verified answers for — Basic auth header form with `OPENCODE_SERVER_PASSWORD` set; `Model.Ref` field carrying the model id in switch-model body; one server serving two `location.directory` values; one captured SSE event sample per kind (text delta, reasoning delta, tool called/success, permission asked, session idle); prompt response shape.

- [ ] **Step 1: Start an isolated server** (avoids the dev machine's broken default DB/config):
  `XDG_CONFIG_HOME=$(mktemp -d) XDG_DATA_HOME=$(mktemp -d) OPENCODE_SERVER_PASSWORD=testpw opencode serve --hostname 127.0.0.1 --port 4099` in background; read the port from the log line.
- [ ] **Step 2: Verify auth** — `curl -u opencode:testpw .../api/model?types=chat` (expect 200 with `data[]`, at least one entry with non-empty `variants`) and no-auth (expect 401).
- [ ] **Step 3: Verify session flow** — create session with `location.directory` = repo path, second session with a different directory; switch model on the first using each candidate body (`{"model":{"id":...,"providerID":...,"variant":...}}` vs `modelID`), record which the server accepts (inspect response/error); send a tiny prompt; capture `/api/event` stream with `curl -N` for ~20s into a file.
- [ ] **Step 4: Write findings** to `plans/opencode-spike-notes.md` (exact bodies/headers/event JSON samples). Every later task cites this file instead of guessing.
- [ ] **Step 5: Commit** `docs: pin OpenCode API contracts from live spike`, push.

### Task 1: Rust binary discovery, install, upgrade

**Files:**
- Create: `src-tauri/src/opencode/binary.rs` (candidate paths, probe, install plan, streamed runner)
- Modify: `src-tauri/src/lib.rs` (module registration, `generate_handler!` entries, `OpencodeBinaryState` if needed)
- Test: unit tests in `binary.rs` (`#[cfg(test)]`)

**Interfaces:**
- Produces: `pub fn candidate_paths(override_path: Option<&str>, home: &Path) -> Vec<PathBuf>` (pure, ordered per Global Constraints, override first when set); `pub struct BinaryInfo { path: Option<String>, version: Option<String>, checked: Vec<String> }`; commands `opencode_detect_binary(override_path: Option<String>) -> Result<BinaryInfo, String>`, `opencode_install_binary() -> Result<(), String>`, `opencode_upgrade_binary(binary: String) -> Result<(), String>` emitting `opencode://binary-output` `{line: String}` per output line; `pub fn install_plan() -> InstallPlan` with variants `CurlScript { command: String }` / `Manual { commands: Vec<String> }` (Windows).

- [ ] **Step 1: Write failing tests** for `candidate_paths` ordering/override and `install_plan` platform selection.
- [ ] **Step 2: Implement** discovery (`which::which("opencode")` then candidate existence checks), `--version` probe with 5s timeout (tokio process, kill on timeout), install runner (`/bin/bash -c` curl script on macOS/Linux; on Windows return `Manual` plan error the UI renders as commands), upgrade runner (`<binary> upgrade`). Stream stdout+stderr lines as events; non-zero exit → `Err` with last lines.
- [ ] **Step 3: Register commands** in `generate_handler!`; run `cargo test` where available (CI).
- [ ] **Step 4: Commit** `feat(opencode): detect and install the opencode CLI`, push.

### Task 2: Rust managed server lifecycle

**Files:**
- Create: `src-tauri/src/opencode/server.rs` (`OpencodeServerState`, spawn/stop/status, log tail)
- Create: `src-tauri/src/opencode/mod.rs` (module wiring)
- Modify: `src-tauri/src/lib.rs` (`app.manage(...)` in setup, kill-on-quit already handled by existing quit paths — stop child in the same place servers stop today; handler entries)
- Test: unit tests in `server.rs`

**Interfaces:**
- Consumes: binary path from Task 1.
- Produces: `pub struct ServerStatus { state: String /* "stopped"|"starting"|"ready"|"error" */, base_url: Option<String>, error: Option<String>, log_tail: Vec<String> }`; commands `opencode_server_start(binary: String)`, `opencode_server_stop()`, `opencode_server_status()`; `pub fn parse_listen_url(line: &str) -> Option<String>` (pure); `pub fn basic_auth_header(password: &str) -> String` (pure).

- [ ] **Step 1: Write failing tests** for `parse_listen_url` (matches the verified log line, ignores noise) and `basic_auth_header` (matches the auth form Task 0 verified).
- [ ] **Step 2: Implement spawn**: `opencode serve --hostname 127.0.0.1 --port 0`, env `OPENCODE_SERVER_PASSWORD=<32 random hex>` (generate via `uuid` crate already in deps, strip dashes), inherit user env, drain stdout+stderr into the log tail (ring buffer, 80 lines), detect listen URL, then poll `GET {base}/api/model?types=chat` with auth every 500ms up to 30s → `ready` or `error` with tail. Stop = kill child + clear state. Start while running = return current status.
- [ ] **Step 3: Register commands + state.** Commit `feat(opencode): manage a local opencode server process`, push.

### Task 3: Rust OpenCode API proxy commands

**Files:**
- Create: `src-tauri/src/opencode/api.rs` (reqwest client from `OpencodeServerState`, typed request/response structs)
- Modify: `src-tauri/src/opencode/mod.rs`, `src-tauri/src/lib.rs` (handler entries)
- Test: unit tests in `api.rs` for the pure helpers

**Interfaces:**
- Consumes: `ServerStatus.base_url` + password from Task 2 state; contracts from Task 0 notes.
- Produces commands (all `Result<T, String>`, `Err` carries server status + body excerpt):
  `opencode_list_models(directory: String) -> Vec<ModelInfo>`,
  `opencode_list_providers() -> Vec<ProviderInfo>`,
  `opencode_list_agents() -> Vec<AgentInfo>`,
  `opencode_list_sessions(directory: String) -> Vec<SessionInfo>`,
  `opencode_create_session(directory: String, title: Option<String>, agent_id: Option<String>, model: Option<ModelRef>) -> SessionInfo`,
  `opencode_send_prompt(session_id: String, text: String) -> serde_json::Value`,
  `opencode_switch_model(session_id: String, model: ModelRef) -> serde_json::Value`,
  `opencode_interrupt(session_id: String) -> serde_json::Value`,
  `opencode_list_messages(session_id: String) -> Vec<MessageInfo>`,
  `opencode_reply_permission(session_id: String, request_id: String, reply: String) -> serde_json::Value`.
  Structs (serde camelCase): `ModelInfo { id, model_id(serde "modelID"), provider_id, name, variants: Vec<ModelVariant{id}>, capabilities: Option<Value>, cost: Option<Value>, limit: Option<Value>, enabled: bool, status: String }`, `ModelRef { id: Option<String>, provider_id: String, variant: Option<String> }` (exact id field per Task 0), `ProviderInfo { id, name }`, `AgentInfo { id, name, description: Option<String>, hidden: Option<bool> }`, `SessionInfo { id, title: Option<String>, model: Option<ModelRef>, time: Option<Value> }`, `MessageInfo { id, role: Option<String>, parts: Vec<Value> }` (parts passthrough — frontend renders by `type`).
- Pure helpers: `pub fn location_query(directory: &str) -> String` returns `location[directory]=<urlencoded>`; `pub fn auth_header(state) -> String` reuses Task 2.

- [ ] **Step 1: Write failing tests** for `location_query` encoding and model filtering (`enabled && status == "active"` helper `is_selectable_model`).
- [ ] **Step 2: Implement** client (basic auth on every request, 30s timeout except none needed for prompt), each command mapping to the Task 0-verified endpoint/body. Filter models to selectable in `opencode_list_models` (keep field `type` check server-side via `types=chat`).
- [ ] **Step 3: Register commands.** Commit `feat(opencode): proxy the opencode API from Rust`, push.

### Task 4: Rust SSE event bridge

**Files:**
- Create: `src-tauri/src/opencode/events.rs`
- Modify: `src-tauri/src/opencode/server.rs` (start bridge on ready, stop with server), `src-tauri/src/opencode/mod.rs`, `src-tauri/src/lib.rs` (handler not needed; event emission only)
- Test: unit tests for the pure line-parser

**Interfaces:**
- Consumes: base_url/auth from Task 2 state; abort handle stored in state.
- Produces: on server ready, a tokio task streaming `GET /api/event` (SSE `data:` lines), each parsed JSON payload emitted as Tauri event `opencode://event` with the payload unchanged; reconnect with 1s→8s backoff while state is `ready`; pure `pub fn parse_sse_data_lines(buffer: &str) -> (Vec<String>, String)` (complete payloads + remainder).

- [ ] **Step 1: Write failing tests** for `parse_sse_data_lines` (split lines, multi-line data, trailing partial).
- [ ] **Step 2: Implement** bridge task tied to server lifecycle (spawn on Start success, abort on Stop). Log bridge errors into the Task 2 log tail.
- [ ] **Step 3: Commit** `feat(opencode): bridge server events to the frontend`, push.

### Task 5: Frontend API wrappers, store, pure helpers

**Files:**
- Create: `src/lib/opencode.ts` (invoke wrappers + types mirroring Task 3 structs, `groupModelsByProvider`, `variantOptionsFor`, `modelRefLabel`)
- Create: `src/lib/opencode-events.ts` (pure reducer `applyOpencodeEvent(state, payload)`)
- Create: `src/stores/opencode-store.ts` (zustand: binary info, server status, models/providers/agents, sessions, open tabs, messages by session, pending permissions by session, selection)
- Modify: `src/lib/project-store.ts` (persist `opencodeBinaryPath`, `opencodeLastSelection` via existing store helpers)
- Test: `src/lib/opencode.test.ts`, `src/lib/opencode-events.test.ts`

**Interfaces:**
- Consumes: Tauri commands from Tasks 1–4; event payloads from Task 4.
- Produces: `applyOpencodeEvent(messagesBySession: Record<string, OpencodeMessage[]>, payload: unknown): Record<...>` handling (per Task 0 samples) text/reasoning deltas keyed by part id, tool states, `session.idle` (mark finished), `permission.asked` (append to pending list, shape defined here: `{sessionID, requestID, ...}`); store actions `ensureServer()`, `loadCatalog()`, `openSession(id)`, `sendPrompt(sessionId, text)`, `switchModel(sessionId, ref)`, `stopSession(sessionId)`, `replyPermission(sessionId, requestId, reply)`; message type `{ id, role, parts: OpencodePart[] }` with part discriminated by `type` (`text`|`reasoning`|`tool`|`step-*`|passthrough).

- [ ] **Step 1: Write failing tests** — reducer: two sessions interleaved deltas stay separated (Review Focus #3); reasoning delta appends to its part; unknown event is a no-op. Helpers: grouping preserves provider order, excludes non-selectable, variant list passes through with Default first handled by UI.
- [ ] **Step 2: Implement** wrappers (invoke names exactly as Tasks 1–4), reducer (defensive: missing ids → ignore; idle → refetch flag consumed by store), store with event subscription to `opencode://event` and `opencode://binary-output` (append lines to `binaryLog`).
- [ ] **Step 3: Run** `npx vitest run src/lib/opencode.test.ts src/lib/opencode-events.test.ts` — expect PASS. Commit `feat(opencode): frontend store and event reducer`, push.

### Task 6: OpenCode view (sessions, chat window, composer)

**Files:**
- Create: `src/components/opencode/opencode-view.tsx` (layout, setup-card gating, tabs strip)
- Create: `src/components/opencode/setup-card.tsx` (detect/install/upgrade/status/log tail)
- Create: `src/components/opencode/session-list.tsx`
- Create: `src/components/opencode/message-list.tsx` (part renderers; reuse markdown from chat panel — extract to `src/components/chat/markdown-message.tsx` only if not already exported)
- Create: `src/components/opencode/composer.tsx` (model picker, reasoning picker, agent picker, textarea, send/stop)
- Create: `src/components/opencode/permission-card.tsx`
- Modify: `src/stores/wiki-store.ts` (`activeView` union += `"opencode"`), `src/components/layout/icon-sidebar.tsx` (`NAV_ITEMS` entry, Bot icon), `src/components/layout/app-layout.tsx` (render branch following existing views), `src/i18n/en.json` + `zh.json` + `it.json` + `ru.json` (`nav.opencode` + `opencode.*` keys — parity test enforces all locales)
- Test: no new component tests (pure logic already covered in Task 5); i18n parity test must pass

**Interfaces:**
- Consumes: store from Task 5; current project path from `useWikiStore` (same source the wiki views use).
- Produces: view behavior per spec — setup card when binary missing / server not ready (with log tail + Rescan/Install/Upgrade/Restart); session list for current project (create via New Chat, select opens tab); tabs for open sessions with running/waiting-permission indicators; chat column (user bubble, assistant markdown, collapsible reasoning, tool cards with status/input/output summary); composer pickers (grouped searchable model menu showing name + provider + context limit; reasoning menu = `Default` + variant ids of selected model; agent menu from loaded agents); Enter sends, Shift+Enter newline; Stop while streaming; permission cards inline above composer.

- [ ] **Step 1: Wire navigation** (union, NAV_ITEMS, layout branch, i18n keys in all 4 locales with real translations).
- [ ] **Step 2: Build setup card** on store binary/server state (detect on mount; Install/Upgrade buttons show exact command text before running via store actions from Tasks 1/5; binary-output lines rendered in a scrollable log).
- [ ] **Step 3: Build session list + tabs + chat window** (message parts rendering; loading states; error pane per session from store errors).
- [ ] **Step 4: Build composer** (pickers bound to store selection; switching model calls `switchModel` on the active session and updates its tab label; send/stop states from streaming flags).
- [ ] **Step 5: Run** `npm run typecheck` and `npx vitest run src/i18n/i18n-parity.test.ts` — expect PASS. Commit `feat(opencode): add the OpenCode chat view`, push.

### Task 7: Settings section

**Files:**
- Create: `src/components/settings/sections/opencode-section.tsx`
- Modify: `src/components/settings/settings-view.tsx` (register section following the existing sections array/pattern)

**Interfaces:**
- Consumes: store binary/server state + actions from Task 5.
- Produces: fields — binary path override (text + Rescan), detected path/version (read-only), Install/Upgrade buttons (same confirm-then-run as setup card), server Start/Stop/Restart, last ~80 server log lines (read-only, copy button optional).

- [ ] **Step 1: Implement section** mirroring an existing simple section's layout/draft-save pattern; override path persists via Task 5's `opencodeBinaryPath` store helpers and re-detects on save.
- [ ] **Step 2: Run** `npm run typecheck` — expect PASS. Commit `feat(opencode): settings section for binary and server`, push.

### Task 8: Verification

**Files:**
- Modify: none expected; fixes land in the owning task's style with their own commits.

- [ ] **Step 1: Automated** — `npm run typecheck`, `npm run test:mocks`, `npm --prefix mcp-server test`, `npm run build` — expect all PASS.
- [ ] **Step 2: Manual spike checklist** (isolated XDG dirs if the dev machine's default dirs fail server start, per Task 0 notes): binary missing → setup card → install path shown; server start → ready; models listed with variants; send prompt → streamed text + reasoning; switch model and reasoning mid-session; second session in parallel tab streams independently; permission card reply; Stop interrupts; restart server → sessions reload from list.
- [ ] **Step 3: Audit** — `rg -n 'apiKey|API_KEY' src/components/opencode src/lib/opencode*.ts src/stores/opencode-store.ts` returns nothing (no provider keys in this feature); `git status` clean; push final state. Report cargo-not-run status honestly if still no toolchain.
