export * as OllamaCloudUsage from "./ollama-cloud-usage.js"

import { Provider } from "@opencode/schema/provider"
import { Money } from "@opencode/schema/money"
import { Effect, Schema } from "effect"
import { HttpClient, HttpClientRequest, HttpClientResponse } from "effect/http"
import type { UsageAccounts } from "../../usage-accounts.js"

const providerID = Provider.ID.make("ollama-cloud")
const root = "https://ollama.com"

const Window = Schema.Struct({ remaining_percent: Schema.Finite, resets_at: Schema.String })
const Included = Schema.Struct({
  // Plans with a monthly credit pool.
  balance_usd: Schema.optional(Schema.Finite),
  allowance_usd: Schema.optional(Schema.Finite),
  period: Schema.optional(Schema.Struct({ from: Schema.String, until: Schema.String })),
  // Legacy plans with session and weekly limits.
  session: Schema.optional(Window),
  weekly: Schema.optional(Window),
})

/** `GET /api/balance`, documented at https://docs.ollama.com/api/balance. */
export const Balance = Schema.Struct({
  included: Schema.optional(Included),
  purchased: Schema.optional(Schema.Struct({ balance_usd: Schema.Finite })),
})
export type Balance = typeof Balance.Type

export const read = Effect.fn("OllamaCloudUsage.read")(function* (client: HttpClient.HttpClient, apiKey: string) {
  const request = HttpClientRequest.get(`${root}/api/balance`).pipe(
    HttpClientRequest.acceptJson,
    HttpClientRequest.bearerToken(apiKey),
  )
  const response = yield* HttpClient.filterStatusOk(client).execute(request)
  return accounts(yield* HttpClientResponse.schemaBodyJson(Balance)(response), Date.now())
})

const percent = (value: number) => Math.min(100, Math.max(0, value))
const hour = 3_600_000
// Under this share of the monthly credits left, the account is worth a warning.
const lowShare = 0.1

export function accounts(info: Balance, checkedAt: number): UsageAccounts.Account[] {
  const included = info.included
  const purchased = info.purchased?.balance_usd
  const prepaid = purchased !== undefined && purchased > 0
  const limits: UsageAccounts.Limit[] = []

  if (included?.allowance_usd !== undefined && included.balance_usd !== undefined) {
    const allowance = included.allowance_usd
    const left = Math.max(0, included.balance_usd)
    const resetsAt = included.period ? Date.parse(included.period.until) : Number.NaN
    const from = included.period ? Date.parse(included.period.from) : Number.NaN
    limits.push({
      id: "monthly",
      name: "Monthly credits",
      scope: "you",
      amount: {
        kind: "money",
        spent: Money.USD.make(Math.max(0, allowance - left)),
        limit: Money.USD.make(allowance),
      },
      // Purchased credits keep serving after the included ones run out.
      limited: left <= 0 && !prepaid,
      ...(allowance > 0 && left / allowance < lowShare ? { warning: true } : {}),
      ...(Number.isFinite(resetsAt) && Number.isFinite(from) ? { window: resetsAt - from } : {}),
      ...(Number.isFinite(resetsAt) ? { resetsAt } : {}),
    })
  }

  for (const [key, name, window] of [
    ["session", "Session", undefined],
    ["weekly", "Weekly", 168 * hour],
  ] as const) {
    const item = included?.[key]
    if (!item) continue
    const resetsAt = Date.parse(item.resets_at)
    limits.push({
      id: key,
      name,
      scope: "you",
      amount: { kind: "percent", percent: percent(100 - item.remaining_percent) },
      limited: item.remaining_percent <= 0 && !prepaid,
      ...(window ? { window } : {}),
      ...(Number.isFinite(resetsAt) ? { resetsAt } : {}),
    })
  }

  if (!limits.length && !prepaid) return []
  return [
    {
      id: "ollama-cloud",
      providers: [providerID],
      name: "Ollama Cloud",
      url: "https://ollama.com/settings",
      ...(purchased !== undefined ? { balance: Money.USD.make(purchased) } : {}),
      checkedAt,
      limits,
    },
  ]
}
