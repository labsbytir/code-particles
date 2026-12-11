# Code Particles Rebrand — Design

Date: 2026-12-11
Status: Approved approach (full rename, labsbytir/code-particles)

## Intent

Fork `nashsu/llm_wiki` as `labsbytir/code-particles`, rename the product to
**Code Particles** on every external surface, and rebuild from source.
Upstream stays as the `upstream` git remote for future merges.

## Decisions made by the owner

- Brand name: **Code Particles**
- GitHub home: `labsbytir/code-particles` (fork of `nashsu/llm_wiki`, renamed)
- Depth: **full rename**, not surface-only — display names, package and
  binary names, Tauri bundle identifier, per-project data directory, and
  MCP server/tool names all change.

## Scope

1. **Display names** — "LLM Wiki" → "Code Particles" in the app UI (i18n
   en/zh/it/ru strings where the brand is meant, not historical changelog
   entries), window/tray/about text, `index.html` title, Tauri
   `productName`/window title, Chrome extension manifest/popup, MCP server
   display name, and README headers.
2. **Package identity** — root `package.json` name `code-particles`; Cargo
   package/bin `code-particles`, lib `code_particles_lib`; Tauri
   `identifier` → `com.labsbytir.codeparticles`; MCP package
   `code-particles-mcp-server`, bin `code-particles-mcp`, server name
   `code-particles`; MCP tools `llm_wiki_*` → `code_particles_*`.
3. **Data directory** — `.llm-wiki` → `.code-particles` in `src/`,
   `src-tauri/src/`, `mcp-server/`, `extension/`, and docs. Legacy projects
   keep working: opening a project whose `.llm-wiki/` exists and
   `.code-particles/` does not renames it (chats, settings, `project.json`
   UUID preserved). The TS identity reader and the MCP project binding
   fall back to the legacy marker so a project works even before the app
   migrates it.
4. **Brand assets** — generated particle-nodes icon set (Tauri PNG/ICNS/ICO,
   extension PNGs) from a committed generator script; README logo replaced.
5. **Repo links** — README install/clone/release links point at
   `labsbytir/code-particles`.

## Non-goals / builder calls

- **GPL-3.0 stays.** `LICENSE` untouched; README Credits keep attribution
  to nashsu (original author) and Karpathy's pattern. Distributed builds
  must remain GPL with source available.
- **Ports unchanged** (`19827` clipper, `19828` API). Changing them breaks
  the extension/app pairing and external agent-skill configs for no
  branding gain; REST API paths unchanged.
- Internal TS identifiers and file names stay (e.g. `project-identity.ts`);
  only boundaries users/tooling see are renamed.
- Upstream screenshots in `assets/` and the in-app changelog history stay
  as-is (feature demos / history, not brand chrome).
- `llm-wiki.md` (Karpathy pattern doc shipped as project template input)
  keeps its file name; internal references still resolve.
- CN/JA/KO READMEs get title/link rebranding only, not re-translation.
- npm stays the package manager: the repo's lockfile and Tauri
  `beforeBuildCommand` are npm-based; a pnpm migration is separate work.
- No feature changes. This is identity + migration only.

## Verification

- `npm run typecheck`, `npm run test:mocks`, `npm run build`
- `npm --prefix mcp-server test`
- Grep audit: remaining `LLM Wiki` / `.llm-wiki` only in `LICENSE`,
  changelog history, Credits, and the migration/fallback code.
- Rust compile (`cargo check` / `tauri build`) needs Rust ≥1.88 + protoc,
  not present on this machine; Rust changes are kept mechanical and the
  new migration unit test runs in CI or on a dev machine with the toolchain.
