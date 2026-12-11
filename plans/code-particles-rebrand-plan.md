# Code Particles Full Rebrand Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Fork `nashsu/llm_wiki` as `labsbytir/code-particles` and rename every external surface from LLM Wiki to Code Particles, with automatic migration of legacy `.llm-wiki` project data.

**Architecture:** Mechanical, boundary-focused rename. Display strings, package/binary names, Tauri identifier, data-dir literals, and MCP names change; internals (TS identifiers, file names, ports, REST paths) do not. Legacy-project migration lives at the Rust project-root validation chokepoint plus read-fallbacks in TS identity and MCP binding.

**Tech Stack:** Tauri v2 (Rust), React 19 + TypeScript + Vite, MCP server (TypeScript), Chrome extension (MV3), npm + package-lock (repo standard).

**Spec:** `plans/code-particles-rebrand-design.md`

## Global Constraints

- GPL-3.0: `LICENSE` file untouched; README Credits keep nashsu/Karpathy attribution.
- Brand name is exactly `Code Particles`; slug `code-particles`; data dir `.code-particles`; Tauri identifier `com.labsbytir.codeparticles`.
- Ports `19827`/`19828` and REST paths (`/api/v1/...`) unchanged.
- In-app changelog history and `assets/` screenshots unchanged.
- Work on branch `sandbox`, one commit per task, push after each commit.
- Local verification: typecheck, mocked tests, frontend build, MCP tests. `cargo`/`protoc` are not installed on this machine — Rust migration test is written for CI.

## Review Focus

- Legacy project opened first time: `.llm-wiki/` renamed to `.code-particles/`, `project.json` UUID and chats preserved (Task 3 Rust unit test + TS identity fallback test).
- Legacy project queried via MCP before the app opens it: binding finds it via legacy marker (Task 3 test in `mcp-server/test/project-binding.test.ts`).
- Both `.code-particles/` and `.llm-wiki/` exist: new dir wins, legacy untouched (Task 3 Rust unit test).
- Fresh project: `.obsidian/app.json` ignore filter contains `.code-particles`, not `.llm-wiki` (Task 3 grep audit).
- Install on a machine with the old app: new bundle id means a separate app identity; old projects still open by folder path (Task 1 identifier change; verified by design, no test).

---

### Task 1: Identity config and display names

**Files:**
- Modify: `package.json` (name), `index.html` (title), `src-tauri/tauri.conf.json` (productName, identifier, window title), `src-tauri/Cargo.toml` (package/bin/lib names, description), `src-tauri/src/main.rs` (lib call)
- Modify: `src-tauri/src/tray.rs`, `src-tauri/src/lib.rs` (user-visible strings only)
- Modify: `src/i18n/en.json`, `zh.json`, `it.json`, `ru.json` (brand display strings, not changelog history in `src/lib/changelog.ts`)
- Modify: `src/components/settings/sections/about-section.tsx`, `api-server-section.tsx`, `general-section.tsx`, `maintenance-section.tsx`, `scheduled-import-section.tsx`, `skills-section.tsx`, `src/components/layout/icon-sidebar.tsx`, `app-layout.tsx`, `src/App.tsx`, `src/components/chat/chat-panel.tsx` (only `LLM Wiki` display strings)
- Modify: `extension/manifest.json`, `extension/popup.html`, `extension/popup.js`, `extension/background.js`, `extension/clipper-core.js` (names/descriptions)
- Modify: `mcp-server/package.json` (name, bin, description, keywords), `mcp-server/src/index.ts` (server name), `mcp-server/src/version.ts` (stderr prefix), `mcp-server/src/api-client.ts` (display strings)
- Modify: `README.md` (title, header, repo links, clone/install URLs; keep Credits attribution) and titles/links in `README_CN.md`, `README_JA.md`, `README_KO.md`, `mcp-server/README.md`

**Interfaces:**
- Produces: brand constants used by later tasks — slug `code-particles`, identifier `com.labsbytir.codeparticles`, MCP server name `code-particles`.

- [ ] Step 1: Apply the renames above ("LLM Wiki" → "Code Particles", "llm-wiki" → "code-particles" only where it is a package/binary/repo name) in the listed files. Do not touch `LICENSE`, `src/lib/changelog.ts`, or Credits attribution lines.
- [ ] Step 2: Verify JSON/TOML validity: `node -e "JSON.parse(require('fs').readFileSync('src-tauri/tauri.conf.json'))"` and `python3 -c "import tomllib; tomllib.load(open('src-tauri/Cargo.toml','rb'))"`.
- [ ] Step 3: Commit: `git commit -m "feat(brand): rename product identity to Code Particles"` then push `sandbox`.

### Task 2: MCP tool rename

**Files:**
- Modify: `mcp-server/src/index.ts` (all `llm_wiki_*` tool names → `code_particles_*`), `mcp-server/src/project-binding.ts`, `mcp-server/src/api-client.ts` (references), `mcp-server/test/*.test.ts`, `mcp-server/README.md`
- Modify: `src-tauri/src/commands/claude_cli.rs`, `src-tauri/src/api_server.rs` (any `llm_wiki_` references found by grep)

**Interfaces:**
- Consumes: MCP server name `code-particles` from Task 1.
- Produces: tool names `code_particles_status`, `code_particles_projects`, `code_particles_set_project`, `code_particles_files`, `code_particles_read_file`, `code_particles_reviews`, `code_particles_search`, `code_particles_chat`, `code_particles_graph`, `code_particles_rescan_sources`, `code_particles_embed` (exact final set = whatever exists today with prefix swapped).

- [ ] Step 1: `rg -n 'llm_wiki_' mcp-server src-tauri/src src extension` and swap the prefix in code, tests, and docs (not in `Cargo.lock`).
- [ ] Step 2: `npm --prefix mcp-server test` — expect PASS.
- [ ] Step 3: Commit: `git commit -m "feat(brand): rename MCP tools to code_particles_*"` then push.

### Task 3: Data directory rename and legacy migration

**Files:**
- Modify: all `.llm-wiki` literals → `.code-particles` in `src/`, `src-tauri/src/`, `mcp-server/src/`, `mcp-server/test/`, `extension/`, `README.md` (structure diagram), `scripts/` if referenced. Mechanical replace; tests are self-consistent fixtures.
- Modify: `src-tauri/src/commands/project.rs` — add `migrate_data_dir(root: &Path)` (see Interfaces), call it in `validate_wiki_project_root` after schema/wiki checks; also rewrite `.llm-wiki` → `.code-particles` inside existing `.obsidian/app.json` during migration.
- Modify: `src/lib/project-identity.ts` — `identityPath` uses `.code-particles`; `ensureProjectId` falls back to reading legacy `.llm-wiki/project.json` when the new path is missing, before generating a new UUID.
- Modify: `mcp-server/src/project-binding.ts` — accept `project.json` under `.code-particles/` or legacy `.llm-wiki/`, preferring the new one.
- Test: `src-tauri/src/commands/project.rs` (`#[cfg(test)]` unit tests for `migrate_data_dir`), `mcp-server/test/project-binding.test.ts` (legacy-marker case), `src/lib/project-identity.test.ts` (new file; legacy fallback case, mocking `@/commands/fs` and `@tauri-apps/plugin-store` like existing lib tests)

**Interfaces:**
- Produces: `fn migrate_data_dir(root: &Path)` — if `root/.code-particles` is absent and `root/.llm-wiki` is a directory, rename legacy → new and patch `.obsidian/app.json` filter string; no-op otherwise (including both-exist). Best-effort: rename failure is ignored (legacy fallback readers still work).

- [ ] Step 1: Mechanical replace `.llm-wiki` → `.code-particles` in the listed trees; then re-add legacy strings only inside `migrate_data_dir`, the identity fallback, and the MCP binding fallback.
- [ ] Step 2: Implement `migrate_data_dir` + call site + unit tests (renames legacy, no-op when new exists, no-op when neither exists).
- [ ] Step 3: Implement TS identity fallback + test; implement MCP binding fallback + test case.
- [ ] Step 4: Run `npm run test:mocks` and `npm --prefix mcp-server test` — expect PASS. (`cargo test` for the Rust unit test runs in CI; toolchain absent locally.)
- [ ] Step 5: Grep audit: `rg -n '\.llm-wiki' src src-tauri/src mcp-server extension` returns only migration/fallback lines.
- [ ] Step 6: Commit: `git commit -m "feat(brand): rename data dir to .code-particles with legacy migration"` then push.

### Task 4: Brand icons and logo

**Files:**
- Create: `scripts/generate-brand-icons.py` (Pillow; draws dark rounded-square background with connected particle nodes/lines; writes all sizes below)
- Modify/Create: `src-tauri/icons/32x32.png`, `128x128.png`, `128x128@2x.png`, `icon.png`, `icon.icns` (via macOS `iconutil`), `icon.ico` (via Pillow multi-size save)
- Modify/Create: `extension/icon16.png`, `icon48.png`, `icon128.png`
- Create: `logo.png` (README header, particle mark + wordmark area transparent/dark); delete `logo.jpg`; update `README.md` header reference

**Interfaces:**
- Produces: icon files at the exact paths `src-tauri/tauri.conf.json` bundle.icon already lists; extension icons at manifest paths.

- [ ] Step 1: Write generator script; run it; build `.icns` with `iconutil` from a temporary `.iconset`.
- [ ] Step 2: Verify each PNG opens with Pillow and has expected dimensions (`32x32`, `128x128`, `256x256` for `@2x`/`icon.png`).
- [ ] Step 3: Commit: `git commit -m "feat(brand): add Code Particles icon set and logo"` then push.

### Task 5: Full verification

**Files:**
- Modify: none expected; fix forward in the owning task's commit style if a check fails.

- [ ] Step 1: `npm ci` (uses committed lockfile), then `npm run typecheck`, `npm run test:mocks`, `npm run build`, `npm --prefix mcp-server test` — expect all PASS.
- [ ] Step 2: Final grep audit for `LLM Wiki`, `llm-wiki`, `llm_wiki`, `.llm-wiki` across the repo (excluding `node_modules`, `.git`, lockfiles, `LICENSE`, `plans/`, changelog history); every remaining hit must be attribution, history, or migration fallback — list them in the commit/PR summary.
- [ ] Step 3: Confirm `git status` clean on `sandbox`; push. Report: repo URL, branch, commits, checks passed, and the not-run Rust build (needs Rust ≥1.88 + protoc).
