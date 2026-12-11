# Native Swift V1 Shell Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A native macOS SwiftUI app in Xcode that opens and creates Code Particles projects, shows the file tree, and renders markdown previews — same look as the Tauri build, same on-disk format.

**Architecture:** XcodeGen-generated `.xcodeproj` (spec committed at `native/CodeParticles/project.yml`) with a single app target, Apple frameworks only. SwiftUI shell mirrors the Tauri layout (icon sidebar + optional file-tree column + content, standalone views full-width). Project model ports the Rust create/validate/migrate behavior; markdown renders with a small native block parser over AttributedString inline markup.

**Tech Stack:** Swift 6, SwiftUI/AppKit, Foundation, PDFKit (later), XcodeGen, xcodebuild, JetBrains Mono variable font (bundled, OFL).

**Spec:** `plans/native-swift-rewrite-design.md`

## Global Constraints

- Bundle id `com.labsbytir.codeparticles`, product name `Code Particles`, macOS 14+ deployment target.
- Same on-disk format as Tauri build: `.code-particles/project.json` UUID, legacy `.llm-wiki/` renamed on open (both-dirs-exist → new wins), `schema.md` + `wiki/` validation.
- App font is JetBrains Mono everywhere (sans + mono), matching the Tauri build.
- New code lives in `native/CodeParticles/`; Tauri trees (`src/`, `src-tauri/`) are read-only reference. GPL-3.0 headers not required per-file; repo license unchanged.
- Work on branch `sandbox`, one commit per task, push after each. Verify with `xcodebuild build` on every task (incremental, fast once scaffolded).

## Review Focus

- Window at small sizes: sidebar + file tree must collapse sensibly, no clipped controls (screenshot at default and narrow widths in Task 8).
- Legacy-only project (`.llm-wiki/` present): opens with data intact, dir renamed exactly once, second open is a no-op.
- Project created natively then opened in the Tauri build (and vice versa): same layout valid.
- Markdown edge cases: tables, fenced code, wikilinks, images with relative paths — no crashes, no raw `|`/`#` soup in normal pages.
- Dark + light appearance: tokens switch without hardcoded black/white leaks (screenshot both in Task 8).

---

### Task 1: Xcode project scaffold + assets

**Files:**
- Create: `native/CodeParticles/project.yml` (XcodeGen spec: app target `CodeParticles`, macOS 14, bundle id above, sources `Sources/`, resources `Resources/`)
- Create: `native/CodeParticles/Sources/App/CodeParticlesApp.swift` (`@main` App, single WindowGroup, placeholder content)
- Create: `native/CodeParticles/Resources/Assets.xcassets/AppIcon.appiconset/` (Contents.json + PNGs generated from `assets/brand/particles-source.png` at 16/32/64/128/256/512/1024)
- Create: `native/CodeParticles/Resources/Fonts/JetBrainsMono-wght.ttf` (copy from `src/assets/fonts/`) + `JETBRAINS-MONO-OFL.txt` (copy)
- Create: `native/CodeParticles/script/generate-icon.py` (Pillow; regenerates the iconset from the source art)
- Generate: `native/CodeParticles/CodeParticles.xcodeproj` via `xcodegen generate` (committed)

**Interfaces:**
- Produces: scheme `CodeParticles` buildable by `xcodebuild -project native/CodeParticles/CodeParticles.xcodeproj -scheme CodeParticles build`.

- [ ] **Step 1: Write the icon generator + project.yml + minimal app**, run generator, run `xcodegen generate`.
- [ ] **Step 2: Build**: `xcodebuild -project native/CodeParticles/CodeParticles.xcodeproj -scheme CodeParticles build` — expect `** BUILD SUCCEEDED **`.
- [ ] **Step 3: Commit** `feat(native): scaffold Xcode project with brand assets`, push.

### Task 2: Theme tokens + font registration

**Files:**
- Create: `native/CodeParticles/Sources/App/Theme.swift` (color tokens ported from `src/index.css` `:root` and `.dark` variables: background, foreground, card, primary, secondary, muted, accent, border, sidebar shades; `ThemeMode` system/light/dark persisted in UserDefaults)
- Modify: `CodeParticlesApp.swift` (register JetBrains Mono via `CTFontManagerRegisterFontsForURL` at launch; apply preferredColorScheme from settings)
- Test: `native/CodeParticles/Tests/CodeParticlesTests/ThemeTests.swift` (token presence for both schemes — assert light/dark background differ and match ported hex values)

**Interfaces:**
- Produces: `enum AppTheme { background, foreground, card, primary, secondary, muted, accent, border, ... }` as SwiftUI `Color` computed from `ColorScheme`; `extension Font { static func appFont(size:weight:) }` resolving JetBrains Mono.

- [ ] **Step 1: Write failing test** (tokens exist + differ per scheme).
- [ ] **Step 2: Harvest values** from `src/index.css` (both `:root` and `.dark` blocks) into Theme.swift; register font at launch; add `UIAppFonts`-equivalent bundle registration (font file in Resources + CTFontManager call).
- [ ] **Step 3: Build + test** (`xcodebuild test -only-testing:CodeParticlesTests` or scheme test action) — expect PASS. Commit `feat(native): port theme tokens and JetBrains Mono`, push.

### Task 3: Shell layout + navigation

**Files:**
- Create: `native/CodeParticles/Sources/App/ShellView.swift` (HStack: `IconSidebar` 52pt + content; standalone views hide file-tree column)
- Create: `native/CodeParticles/Sources/App/IconSidebar.swift` (views: chat, wiki, sources, search, graph, lint, review, opencode, skills(custom button), settings(bottom) — SF Symbols: message, doc.text, folder, magnifyingglass, network, checklist, list.clipboard, bot/cpu, sparkles, gearshape; selected state pill)
- Create: `native/CodeParticles/Sources/App/ContentViews.swift` (placeholder screens per view with SF Symbol + title, replaced in later tasks/phases)
- Test: `ShellLayoutTests` (standalone set = chat/opencode/skills/settings per `research-panel-nav.ts` port)

**Interfaces:**
- Produces: `enum AppView: String, CaseIterable { chat, wiki, sources, search, graph, lint, review, opencode, skills, settings }`; `AppView.isStandalone`; shell binds `selectedView` state.

- [ ] **Step 1: Write failing tests** for `isStandalone` set.
- [ ] **Step 2: Implement** sidebar + shell + placeholders; content shows placeholders except settings (Task 6) and wiki preview (Task 5).
- [ ] **Step 3: Build**, commit `feat(native): app shell with icon sidebar`, push.

### Task 4: Project model — create/open/migrate/recents

**Files:**
- Create: `native/CodeParticles/Sources/Core/Project.swift` (`struct WikiProject { name, path }`, `ProjectService` with `create(name:path:template:language:)`, `validate(path:)`, `migrateLegacyDataDir(path:)`, `identityPath`)
- Create: `native/CodeParticles/Sources/Core/ProjectTemplates.swift` (purpose/schema/index/log/overview/.obsidian strings ported from `src-tauri/src/commands/project.rs` create path)
- Create: `native/CodeParticles/Tests/CodeParticlesTests/ProjectServiceTests.swift` (temp-dir tests: create skeleton files exist; validate rejects missing schema/wiki; legacy rename once; both-exist untouched, filter patched)

**Interfaces:**
- Produces: `ProjectService.createProject(name:path:template:outputLanguage:) throws -> WikiProject`; `openProject(path:) throws -> WikiProject` (validate + migrate); recents in UserDefaults key `recentProjects` (`[WikiProject]` Codable) via `ProjectStore` in same file.

- [ ] **Step 1: Write failing tests** (create skeleton, validation errors, legacy rename, both-exist filter patch — mirror the Rust migration semantics).
- [ ] **Step 2: Implement** port (template strings copied from Rust sources; English output-language default in created project identity where the Tauri format stores it).
- [ ] **Step 3: Run tests** — expect PASS. Commit `feat(native): project create/open and legacy migration`, push.

### Task 5: File tree + markdown preview

**Files:**
- Create: `native/CodeParticles/Sources/UI/FileTreeView.swift` (recursive listing of project root: root md files + `wiki/` + `raw/`; folder disclosure; SF Symbol per file kind; selection binding)
- Create: `native/CodeParticles/Sources/UI/MarkdownPreview.swift` (block parser: headings, paragraphs, lists, tables, fenced code, blockquotes, hr, images; inline via `AttributedString(markdown:)`; `[[wikilinks]]` rendered as styled links; relative image resolution)
- Create: `native/CodeParticles/Tests/CodeParticlesTests/MarkdownBlockTests.swift` (block splitting fixtures: heading/table/code/wikilink cases)
- Modify: shell wiring — file-tree column shows when view not standalone; wiki view shows preview (selected file or `wiki/index.md` default)

**Interfaces:**
- Produces: `enum MarkdownBlock { case heading(Int, String); case paragraph(String); case list([String], ordered: Bool); case code(String, language: String?); case table(headers: [String], rows: [[String]]); case quote(String); case divider; case image(path: String, alt: String) }`; `MarkdownParser.parse(_:) -> [MarkdownBlock]` (pure, tested).

- [ ] **Step 1: Write failing parser tests** from representative wiki pages (frontmatter skipped).
- [ ] **Step 2: Implement** parser + preview rendering + file tree; preview handles missing file with empty state.
- [ ] **Step 3: Build + tests PASS.** Commit `feat(native): file tree and markdown preview`, push.

### Task 6: Welcome/project picker + Settings skeleton

**Files:**
- Create: `native/CodeParticles/Sources/UI/WelcomeView.swift` (shown when no project open: recent projects list, Open…, Create… with name/path/template/language(default English) fields using Task 4 service)
- Create: `native/CodeParticles/Sources/UI/SettingsView.swift` (category list mirroring TS settings categories; Appearance functional — theme picker wired to Task 2; OpenCode section shows binary path field persisted to UserDefaults; other sections placeholder rows marked for later phases)
- Modify: shell — no project → WelcomeView replaces content; settings view reachable from sidebar gear

**Interfaces:**
- Consumes: Task 4 `ProjectService`/`ProjectStore`, Task 2 theme mode.
- Produces: `AppState` observable (`selectedProject`, `selectedView`) owned by the App scene and passed via environment.

- [ ] **Step 1: Implement** AppState + welcome (create flow validates name/path/language non-empty like the TS dialog) + settings skeleton with working Appearance and OpenCode binary-path persistence.
- [ ] **Step 2: Build.** Commit `feat(native): project picker and settings skeleton`, push.

### Task 7: Verification — build, launch, screenshot parity check

**Files:**
- Modify: small fixes only, in owning files.

- [ ] **Step 1: Full build + tests**: `xcodebuild test` (scheme CodeParticles) — expect all tests PASS, zero warnings from new code.
- [ ] **Step 2: Launch** the built app (`open` the .app in DerivedData or Xcode Run), screenshot main window at default size and one narrow size, light + dark.
- [ ] **Step 3: Cross-check** against the Tauri layout (sidebar icons/order, column widths, mono font rendering, particle icon in Dock/title) and a Tauri-created fixture project opened natively (legacy migration included). Fix mismatches in place.
- [ ] **Step 4: Commit** `feat(native): V1 verification fixes` (if any), push. Report: build result, screenshots description, remaining parity gaps for V2.
