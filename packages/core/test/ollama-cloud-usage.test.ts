import { OllamaCloudUsage } from "@opencode/core/plugin/provider/ollama-cloud-usage"
import { describe, expect, test } from "bun:test"

const now = Date.parse("2026-10-01T00:00:00Z")

describe("Ollama Cloud usage", () => {
  test("a monthly credit plan reports spent and total credits, and the purchased balance", () => {
    const [account] = OllamaCloudUsage.accounts(
      {
        included: {
          balance_usd: 72.5,
          allowance_usd: 100,
          period: { from: "2026-09-15T09:30:00Z", until: "2026-10-15T09:30:00Z" },
        },
        purchased: { balance_usd: 25 },
      },
      now,
    )
    expect(account).toMatchObject({
      id: "ollama-cloud",
      providers: ["ollama-cloud"],
      name: "Ollama Cloud",
      balance: 25,
    })
    expect<unknown>(account.limits).toEqual([
      {
        id: "monthly",
        name: "Monthly credits",
        scope: "you",
        amount: { kind: "money", spent: 27.5, limit: 100 },
        limited: false,
        window: Date.parse("2026-10-15T09:30:00Z") - Date.parse("2026-09-15T09:30:00Z"),
        resetsAt: Date.parse("2026-10-15T09:30:00Z"),
      },
    ])
  })

  test("limits only once the included and purchased credits are both gone, and warns when little is left", () => {
    const period = { from: "2026-09-15T09:30:00Z", until: "2026-10-15T09:30:00Z" }
    const empty = { balance_usd: 0, allowance_usd: 100, period }
    expect(
      OllamaCloudUsage.accounts({ included: empty, purchased: { balance_usd: 0 } }, now)[0].limits[0].limited,
    ).toBe(true)
    expect(
      OllamaCloudUsage.accounts({ included: empty, purchased: { balance_usd: 5 } }, now)[0].limits[0].limited,
    ).toBe(false)
    expect(OllamaCloudUsage.accounts({ included: { ...empty, balance_usd: 4 } }, now)[0].limits[0]).toMatchObject({
      limited: false,
      warning: true,
    })
  })

  test("a legacy plan reports its session and weekly windows as used percent", () => {
    const [account] = OllamaCloudUsage.accounts(
      {
        included: {
          session: { remaining_percent: 75, resets_at: "2026-10-01T07:00:00Z" },
          weekly: { remaining_percent: 40, resets_at: "2026-10-05T00:00:00Z" },
        },
        purchased: { balance_usd: 25 },
      },
      now,
    )
    expect(account.limits).toMatchObject([
      { name: "Session", amount: { kind: "percent", percent: 25 }, resetsAt: Date.parse("2026-10-01T07:00:00Z") },
      { name: "Weekly", amount: { kind: "percent", percent: 60 }, window: 604_800_000, limited: false },
    ])
  })

  test("a reached legacy window is limited, and an empty response reports nothing", () => {
    const [account] = OllamaCloudUsage.accounts(
      { included: { weekly: { remaining_percent: 0, resets_at: "2026-10-05T00:00:00Z" } } },
      now,
    )
    expect(account.limits[0].limited).toBe(true)
    expect(OllamaCloudUsage.accounts({}, now)).toEqual([])
  })

  test("reads a real Pro-plan response: credits only, no purchased balance reported", () => {
    // Captured from GET https://ollama.com/api/balance on a monthly plan.
    const [account] = OllamaCloudUsage.accounts(
      {
        included: {
          balance_usd: 24.78554,
          allowance_usd: 60,
          period: { from: "2026-12-20T06:33:01Z", until: "2027-01-20T06:33:01Z" },
        },
        purchased: { balance_usd: 0 },
      },
      now,
    )
    expect(account.balance).toBeUndefined()
    expect(account.limits).toMatchObject([
      { amount: { kind: "money", limit: 60 }, limited: false, resetsAt: Date.parse("2027-01-20T06:33:01Z") },
    ])
  })
})
