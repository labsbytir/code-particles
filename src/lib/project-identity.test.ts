/**
 * Project identity under the Code Particles data dir.
 *
 * Legacy projects carry their UUID at `.llm-wiki/project.json`. After the
 * rename to `.code-particles`, ensureProjectId must still find that UUID
 * (read fallback) instead of minting a new one and orphaning the registry.
 */
import { describe, it, expect, beforeEach, afterEach, vi } from "vitest"
import { realFs, createTempProject, readFileRaw, writeFileRaw, fileExists } from "@/test-helpers/fs-temp"

vi.mock("@/commands/fs", () => realFs)
vi.mock("@tauri-apps/plugin-store", () => ({
  load: vi.fn(async () => ({
    get: async () => undefined,
    set: async () => undefined,
    save: vi.fn(async () => undefined),
  })),
}))

import { ensureProjectId } from "./project-identity"

let tmp: { path: string; cleanup: () => Promise<void> }

beforeEach(async () => {
  tmp = await createTempProject("identity")
})

afterEach(async () => {
  await tmp.cleanup()
})

describe("ensureProjectId", () => {
  it("returns the existing UUID from .code-particles/project.json", async () => {
    await writeFileRaw(
      `${tmp.path}/.code-particles/project.json`,
      JSON.stringify({ id: "new-uuid", createdAt: 2 }),
    )
    expect(await ensureProjectId(tmp.path)).toBe("new-uuid")
  })

  it("falls back to the legacy UUID in .llm-wiki/project.json", async () => {
    await writeFileRaw(
      `${tmp.path}/.llm-wiki/project.json`,
      JSON.stringify({ id: "legacy-uuid", createdAt: 1 }),
    )
    expect(await ensureProjectId(tmp.path)).toBe("legacy-uuid")
  })

  it("creates .code-particles/project.json when neither file exists", async () => {
    const id = await ensureProjectId(tmp.path)
    expect(id).toBeTruthy()
    expect(await fileExists(`${tmp.path}/.code-particles/project.json`)).toBe(true)
    const parsed = JSON.parse(await readFileRaw(`${tmp.path}/.code-particles/project.json`))
    expect(parsed.id).toBe(id)
  })
})
