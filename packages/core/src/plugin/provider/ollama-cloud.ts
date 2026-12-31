import { define } from "@opencode/plugin/effect/plugin"
import { Effect } from "effect"
import { HttpClient } from "effect/http"
import { UsageAccounts } from "../../usage-accounts.js"
import type { PluginInternal } from "../internal.js"
import { activeCredential } from "./credential-settings.js"
import { OllamaCloudUsage } from "./ollama-cloud-usage.js"

const integrationID = "ollama-cloud"

/** Reports the signed-in Ollama Cloud account's credit balance, or its session and weekly limits on legacy plans. */
export const OllamaCloudUsagePlugin = define({
  id: "opencode.provider.ollama-cloud-usage",
  effect: Effect.fn(function* (ctx) {
    const client = yield* HttpClient.HttpClient
    yield* UsageAccounts.subscription(
      integrationID,
      Effect.gen(function* () {
        const { credential } = yield* activeCredential(ctx, integrationID)
        if (credential?.type !== "key") return []
        return yield* OllamaCloudUsage.read(client, credential.key)
      }),
    )
  }),
} satisfies PluginInternal.InternalPlugin)
