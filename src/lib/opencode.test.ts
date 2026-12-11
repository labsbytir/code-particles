import { describe, it, expect } from "vitest"
import { groupModelsByProvider, variantOptionsFor, modelRefLabel, type OpencodeModel } from "./opencode"

const model = (over: Partial<OpencodeModel>): OpencodeModel => ({
  id: "m1",
  providerId: "anthropic",
  name: "Claude X",
  variants: [],
  enabled: true,
  status: "active",
  ...over,
})

describe("groupModelsByProvider", () => {
  it("groups by provider preserving provider then model order", () => {
    const models = [
      model({ id: "a1", providerId: "anthropic", name: "A1" }),
      model({ id: "o1", providerId: "openai", name: "O1" }),
      model({ id: "a2", providerId: "anthropic", name: "A2" }),
    ]
    const groups = groupModelsByProvider(models, [
      { id: "anthropic", name: "Anthropic" },
      { id: "openai", name: "OpenAI" },
    ])
    expect(groups.map((g) => g.providerId)).toEqual(["anthropic", "openai"])
    expect(groups[0].providerName).toBe("Anthropic")
    expect(groups[0].models.map((m) => m.id)).toEqual(["a1", "a2"])
  })

  it("falls back to provider id as name when unknown", () => {
    const groups = groupModelsByProvider([model({ providerId: "mystery" })], [])
    expect(groups[0].providerName).toBe("mystery")
  })
})

describe("variantOptionsFor", () => {
  it("offers Default first, then the model variants", () => {
    const opts = variantOptionsFor(model({ variants: [{ id: "high" }, { id: "max" }] }))
    expect(opts.map((o) => o.label)).toEqual(["Default", "high", "max"])
    expect(opts[0].id).toBeUndefined()
  })

  it("offers only Default for a model without variants", () => {
    expect(variantOptionsFor(model({}))).toEqual([{ id: undefined, label: "Default" }])
  })
})

describe("modelRefLabel", () => {
  it("resolves model display name and appends variant", () => {
    const models = [model({ id: "m1", providerId: "anthropic", name: "Claude X" })]
    expect(modelRefLabel({ id: "m1", providerID: "anthropic" }, models)).toBe("Claude X")
    expect(modelRefLabel({ id: "m1", providerID: "anthropic", variant: "high" }, models)).toBe("Claude X · high")
    expect(modelRefLabel({ id: "gone", providerID: "anthropic" }, models)).toBe("anthropic/gone")
    expect(modelRefLabel(null, models)).toBe("No model")
  })
})
