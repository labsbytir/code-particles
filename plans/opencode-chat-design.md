# OpenCode Chat (Phase 1) — Design

Date: 2026-12-11
Status: Draft for owner approval
Fork: labsbytir/code-particles, branch `sandbox`

## Intent

Code Particles gets a ChatGPT-style chat window powered by the OpenCode CLI
already installed on the user's device. The models come from the user's own
OpenCode setup — its providers and auth, exactly as configured for the TUI —
so Code Particles stores no provider keys for this feature. The user picks a
model and a reasoning level, and can run several models at the same time in
parallel sessions.

## Owner decisions

- Model source: the on-device OpenCode CLI binary and its configuration.
- Detection first: scan for the binary; if missing, offer one-click install
  of the official build (no silent execution — the exact command is shown
  and the user clicks Install).
- Phased build. Phase 1 (this design) is the chat core. Later phases, in
  order: (2) rich chat input — `$` skills, `/` commands, `@` file/agent
  mentions, attachments, `!` shell mode; (3) auto model routing with a
  classifier + fallback model; (4) Git panel + GitHub (via `gh`); (5)
  workflows engine; (6) voice (dictation + read-aloud).
- New dedicated view; the existing wiki-grounded chat is unchanged.

## How it works (Phase 1)

1. **Find the binary.** Rust backend scans, in order: user override from
   Settings → `PATH` lookup (`which` crate, already a dependency) →
   `~/.opencode/bin/opencode` → `/opt/homebrew/bin/opencode` →
   `/usr/local/bin/opencode` → `~/.bun/bin/opencode` → `~/.local/bin/opencode`.
   It runs `--version` (5s timeout) and records path + version.
2. **Install if missing.** The OpenCode view shows a setup card: scan
   result, and an **Install OpenCode** button running the official
   installer `curl -fsSL https://opencode.ai/v2/install | bash` with
   streamed output in the card. Fallback commands are shown as text
   (`npm install -g @opencode/cli`, `brew install anomalyco/tap/opencode-v2`)
   for Windows / curl-less environments. After install the app rescans
   automatically. If a binary exists but the API probe fails, the card
   offers **Upgrade** (`opencode upgrade`, streamed the same way).
3. **Managed server.** Rust spawns `opencode serve --hostname 127.0.0.1
   --port 0` once per app run (lazy, on first OpenCode view open), with a
   random `OPENCODE_SERVER_PASSWORD` in the child env and the user's
   environment inherited (OpenCode loads its own provider auth/config).
   The listen URL is parsed from the server log line
   `opencode server listening on http://127.0.0.1:<port>`. Health is
   probed with `GET /api/model?types=chat` until 200 (30s budget); the
   last ~80 log lines are kept in Rust state and shown on failure.
   The child is killed on app quit; Settings/view offer Stop/Restart.
4. **Models from OpenCode.** `GET /api/model?types=chat&location[directory]=<project>`
   returns `{data: Model.Info[]}` — each with `providerID`, `name`,
   `variants[]` (reasoning levels), `capabilities`, `cost`, `limit`,
   `enabled`. The picker groups enabled chat models by provider (names
   from `GET /api/provider`). Code Particles never sees provider keys.
5. **Sessions.** `POST /api/session {title, agent?, model?, location:
   {directory: <wiki project path>}}` creates a server-side session bound
   to the project folder. Switching model/reasoning calls
   `POST /api/session/{id}/model {model: {providerID, variant}}`.
   Sending is `POST /api/session/{id}/prompt {text}` (files/agents/skills
   arrays reserved for Phase 2). Stop is `POST .../interrupt`.
6. **Streaming.** One Rust-held SSE subscription to `GET /api/event`
   (basic auth `opencode:<password>`), demultiplexed by `sessionID` and
   re-emitted to the frontend as Tauri events. Events used: text/reasoning
   deltas, tool call/success/failure, permission asked, session idle/
   error. Multiple sessions stream concurrently — that is the
   multi-model story: open tabs, each pinned to its own model + reasoning
   level, all running at once.
7. **Permissions.** `permission.asked` renders an inline card in that
   session (Allow once / Always / Deny) → `POST .../permission/{id}/reply`.
8. **Frontend.** New `activeView: "opencode"` (extend the union in
   `wiki-store.ts`, add `NAV_ITEMS` entry in `icon-sidebar.tsx`, i18n key
   `nav.opencode` in en/zh/it/ru). Layout: session list (left) + chat
  column (centered, ChatGPT-style: user bubble right, assistant markdown
   full width, reasoning collapsible, tool calls as compact status cards)
   + composer (model picker, reasoning picker, agent picker from
   `GET /api/agent`, textarea Enter-to-send). Open sessions appear as
   tabs above the chat with running indicators. Last selection
   (model/variant/agent) persists via the existing Tauri-store pattern.
   Markdown rendering reuses the app's existing react-markdown setup.
9. **Settings.** New Settings section "OpenCode": binary path override,
   detected path/version, Install/Upgrade/Rescan buttons, server
   Start/Stop/Restart, log tail. Minimal in Phase 1; the view's setup
   card covers the first-run path.

## Verified facts (local binary 1.17.18, isolated XDG dirs)

- `GET /api/model?types=chat` returns models with `variants`, `cost`,
  `limit`, `capabilities` (shape above). Location scoping is a
  `location[directory]` deepObject query param; session create takes
  `location: {directory}`; session list takes `?directory=`.
- Server log line on listen: `opencode server listening on http://127.0.0.1:<port>`.
- `GET /api/info` is not a reliable probe across versions (served the web
  UI in this build) — probe `/api/model` instead.
- On this dev machine the default XDG dirs fail server start (legacy DB
  schema; global config keys the binary rejects). Isolated
  `XDG_CONFIG_HOME`/`XDG_DATA_HOME` dirs work. The design surfaces server
  failure logs in-app rather than hiding this class of problem; dev
  verification uses isolated dirs.

## Non-goals (later phases)

- Auto-routing/classifier (Phase 3) — `POST /api/experimental/generate/decisions`
  is the intended classifier call through the user's own providers, with a
  fallback model on low confidence/timeout. No external Jev dependency.
- Workflows engine (Phase 5) — saved `.code-particles/workflows/*.js`
  scripts with `agent()`/`step()`/`ask()`, resume, triggers. Largest phase.
- Git/GitHub (Phase 4) — OpenCode exposes `/api/vcs/*` (status/branches/
  diff); GitHub via the user's `gh` CLI auth.
- Voice (Phase 6) — TTS via browser voices/`say`, dictation via Web Speech
  or OpenCode's experimental voice routes.
- Replacing or altering the existing wiki chat, its providers, or RAG.
- Connecting to a remote/shared OpenCode server by URL (possible later;
  managed local binary only in Phase 1).

## Risks / builder checks

- Auth header form when `OPENCODE_SERVER_PASSWORD` is set (expected:
  HTTP Basic `opencode:<password>`) — verify against the local binary in
  the plan's first spike task before building the proxy on it.
- `Model.Ref` field carrying the model id (`id` vs `modelID`) in the
  model-switch body — confirm from a live server response.
- SSE event payload shapes (`V2Event` union in the OpenAPI doc) — code
  defensively: unknown events ignored, messages refetched on
  `session.idle` as ground truth.
- One managed server serving multiple project locations via the
  `location` param — verify in spike; fallback is one server per project.
- Rust changes cannot be compile-checked on this machine (no cargo);
  first `cargo check` happens on a toolchain machine or CI (see deferred
  CI cargo-test item from the rebrand review).

## Verification

- Unit: binary candidate ordering (pure fn), model grouping/filtering
  (pure fn), SSE demux/reducer (pure fn), message part rendering states.
- Existing suite stays green (typecheck, test:mocks, MCP tests).
- Manual spike checklist against a locally spawned server (isolated XDG
  dirs): list models with variants, create session, send prompt, stream
  text+reasoning, switch model/variant mid-session, parallel second
  session, permission reply, stop.
