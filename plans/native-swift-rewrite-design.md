# Code Particles — Native macOS (Swift) Rewrite Design

Date: 2026-12-11
Status: Draft for owner approval
Fork: labsbytir/code-particles, branch `sandbox`

## Intent

Rebuild Code Particles as an absolute native macOS app in Swift (SwiftUI +
AppKit), managed and buildable in Xcode, with the same visual design and
the same features as the current Tauri app — including everything added in
this fork: Code Particles branding + particle icon, JetBrains Mono as the
app font, English-by-default LLM output, and the OpenCode chat.

The owner chose the full rewrite over a hybrid (Rust core retained),
knowing the cost: roughly 37k lines of Rust backend and 57k lines of
TypeScript UI are being reimplemented phase by phase. The Tauri build
stays in the repo untouched until native parity is reached, and both apps
share the same on-disk project format so projects interchange freely
during the transition.

## Architecture

- **App**: SwiftPM package `native/CodeParticles` (executable macOS 14+
  app), opened directly in Xcode via `Package.swift`. No third-party
  dependencies for V1; Apple frameworks only (SwiftUI, AppKit, Foundation,
  PDFKit, Network). Copyright/header conventions follow the repo GPL-3.0.
- **Bundled assets**: supplied particle artwork (`assets/brand/particles-source.png`)
  as AppIcon (asset catalog), JetBrains Mono variable font
  (`src/assets/fonts/JetBrainsMono-wght.ttf`, OFL notice retained)
  registered as the app-wide font family (sans + mono, matching the Tauri
  build's `--font-sans`/`--font-mono`).
- **Visual parity**: same layout system as the Tauri UI — icon sidebar,
  three-column workspace, dark/light themes driven by the same color
  tokens (ported from `src/index.css`), centered chat column, cards and
  panels. SF Symbols replace Lucide icons; layout metrics follow the
  current TS views (measured from `icon-sidebar.tsx` / `app-layout.tsx`).
- **Data compatibility (hard requirement)**: identical project layout —
  `purpose.md`, `schema.md`, `raw/sources/`, `wiki/…`, `.obsidian/`,
  `.code-particles/` (project.json UUID, chats, ingest cache/queue,
  scheduled-import DB). Settings migrate by reading the Tauri
  `app-state.json` shape where practical (JSON, same keys).
- **Modules** (SwiftPM targets or grouped folders):
  - `App` — entry point, window/scene management, theme.
  - `Core/Project` — project create/open/validate, templates (ported
    strings), identity/registry.
  - `Core/LLM` — provider streaming client (OpenAI / Anthropic / Google /
    Ollama / custom), per-task routing, output-language directive
    (English default), timeouts.
  - `Core/Ingest` — queue (serial, persisted, retry/cancel), two-step
    CoT ingest, multi-format parsers (PDF via PDFKit, DOCX/PPTX/XLSX via
    ZIP+XML, EPUB/MOBI via XML, images + vision captions, web clips),
    dedup cache, cascade delete, folder watch.
  - `Core/SearchGraph` — tokenized search (EN + CJK bigrams), 4-signal
    relevance, Louvain communities, graph insights; vector search via a
    local cosine store over embeddings (SQLite through system sqlite3),
    replacing LanceDB (no Swift SDK) — optional feature, as upstream.
  - `Core/Chat` — wiki-grounded chat (retrieval pipeline, references),
    agent runtime (tools: wiki/source/graph/web/file/shell-with-approval,
    skills via SKILL.md, generated-outputs preview), thinking display.
  - `Core/Research` — Deep Research (Tavily/SerpApi/SearXNG), lint,
    review queue.
  - `Core/Servers` — local APIs on the same ports so existing companions
    keep working: clipper HTTP `:19827`, JSON+MCP API `:19828`
    (Network framework `NWListener`); the TS `mcp-server/` can be reused
    as-is during transition.
  - `Core/OpenCode` — binary scan/install, managed `opencode serve`,
    model/reasoning pickers, SSE sessions (contracts in
    `plans/opencode-spike-notes.md`), auto-routing/workflow phases later.
  - `UI/*` — one folder per view mirroring the TS views: Chat, Wiki
    (preview; editor parity last), Sources, Search, Graph, Lint, Review,
    Research, Skills, Settings, OpenCode.

## Phases (each shippable in Xcode via `xcodebuild` / Run)

- **V1 Shell**: app skeleton, icon + font assets, theme tokens, icon
  sidebar + three-column layout, project open/create/switch, file tree,
  markdown read-only preview (native AttributedString + code/table
  blocks), settings skeleton. Verified by building and launching the
  `.app` and screenshotting it.
- **V2 Wiki chat**: LLM settings (providers/presets), streaming chat with
  retrieval + references, output-language (English default), thinking
  display, save-to-wiki.
- **V3 Ingest**: sources import (PDF/MD/DOCX/images/web), two-step
  pipeline, activity panel + persistent queue, cascade delete, folder
  auto-watch, dedup cache.
- **V4 Search + Graph**: tokenized + vector search, graph view (SwiftUI
  Canvas force layout), Louvain communities, graph insights.
- **V5 Agent + Research**: tool-using chat agent, skills, Deep Research,
  lint, review system, generated outputs.
- **V6 OpenCode chat**: binary scan/install, managed server, model +
  reasoning pickers, parallel sessions, permissions; then auto-routing.
- **V7 Servers + polish**: clipper/API servers in Swift, Git panel +
  GitHub via `gh`, workflows, voice, editor parity (native text editing
  replacing Milkdown), export/import.

Known native-parity gaps to close deliberately: KaTeX math and Mermaid
rendering (no native equivalents — custom render or accept degraded
until a dedicated phase), WYSIWYG Milkdown editor (→ NSTextView-based
editor in V7), LanceDB (→ embedded cosine store in V4).

## Non-goals

- Touching the Tauri build (`src-tauri/`, `src/`) except reading it as
  the reference implementation. It remains the fallback until parity.
- Windows/Linux native builds (macOS only, per owner direction).
- Pixel-identical WebKit quirks; visual parity targets layout, tokens,
  and interactions, implemented with native controls.

## Verification

- Every phase: `xcodebuild build` (or `swift build`) green, unit tests
  for pure logic (tokenizer, relevance, queue state machine, dedup,
  parsers against fixture files), app launched and screenshot-checked
  against the Tauri build's layout.
- Cross-compat check per phase: open a project created by the Tauri
  build in the native app and vice versa (same `.code-particles/`).

## Open builder checks

- Exact theme token values and layout metrics harvested from
  `src/index.css` / TS views during V1.
- DOCX/PPTX/XLSX XML schemas as implemented in the Rust parsers
  (`src-tauri/src/commands/extract_images.rs`, `fs.rs` parse paths) —
  port behavior, not code.
- Whether `NWListener` can serve both `:19827` and `:19828` HTTP APIs
  with the existing token auth semantics (planned V7; clipper/MCP TS
  servers remain the fallback).
