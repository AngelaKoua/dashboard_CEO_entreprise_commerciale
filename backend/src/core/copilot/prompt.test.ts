import { describe, expect, it } from "vitest";
import { buildSystemPrompt } from "./prompt";

describe("buildSystemPrompt", () => {
  const snapshot = { current: { revenue: 1000 }, bottlenecks: [{ kind: "delivery" }] };

  it("embeds the deterministic snapshot and the no-invention rule", () => {
    const p = buildSystemPrompt({ locale: "fr", companyName: "Test SARL", canSeeFinancials: true, snapshot });
    expect(p).toContain("Test SARL");
    expect(p).toContain(JSON.stringify(snapshot));
    expect(p).toContain("SEULE source de vérité");
    expect(p).toContain("réponds en français");
  });

  it("tells the model that financial data was withheld for restricted roles", () => {
    const fr = buildSystemPrompt({ locale: "fr", companyName: "X", canSeeFinancials: false, snapshot });
    expect(fr).toContain("n'inclut PAS les données financières");
    const en = buildSystemPrompt({ locale: "en", companyName: "X", canSeeFinancials: false, snapshot });
    expect(en).toContain("does NOT include financial data");
    expect(en).toContain("answer in English");
    expect(en).not.toMatch(/{(currency|days)}/);
  });
});
