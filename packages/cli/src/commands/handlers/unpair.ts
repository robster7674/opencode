import { cancel, confirm, isCancel, log } from "@clack/prompts"
import { randomBytes } from "node:crypto"
import { EOL } from "os"
import { Effect } from "effect"
import { Service } from "@opencode/client/effect/service"
import { Commands } from "../commands"
import { Runtime } from "../../framework/runtime"
import { ServiceConfig } from "../../services/service-config"

// Paired sessions are signed with a key derived from the server password, so a new password revokes all of them.
// Per-device revocation would need server-side session state; see anomalyco/opencode#63142.
export default Runtime.handler(
  Commands.commands.unpair,
  Effect.fn("cli.unpair")(function* (input: Runtime.Input<typeof Commands.commands.unpair>) {
    if (!(yield* unpairConsent(input))) return
    const options = yield* ServiceConfig.options()
    const running = (yield* Service.discover({ file: options.file })) !== undefined
    // Write first, so a client that respawns the service while it stops already gets the new password.
    const password = yield* ServiceConfig.password(randomBytes(32).toString("base64url"))
    if (!running) {
      process.stdout.write(
        "Rotated the server password. The background service is not running; paired devices are signed out when it next starts." +
          EOL,
      )
      return
    }
    yield* Service.stop({ file: options.file, pty: "handoff" })
    const endpoint = yield* Service.ensure(options)
    if (endpoint.auth?.password !== password)
      return yield* Effect.fail(
        new Error("The background service restarted with the old password; run `opencode service restart`"),
      )
    process.stdout.write(
      "Rotated the server password. Every paired browser and device is signed out; run `opencode pair` to connect again." +
        EOL,
    )
  }),
)

export const unpairWarning = [
  "This rotates the background service password and restarts the service if it is running.",
  "Every paired browser and device is signed out, not just one. Local opencode commands pick up the new password.",
].join(EOL)

export interface UnpairPrompt {
  readonly interactive: () => boolean
  readonly confirm: () => Promise<boolean | symbol>
}

const terminalPrompt: UnpairPrompt = {
  interactive: () => Boolean(process.stdin.isTTY && process.stdout.isTTY),
  confirm: () => confirm({ message: "Sign out every paired device?", initialValue: false }),
}

export const unpairConsent = Effect.fn("cli.unpair.consent")(function* (
  input: { readonly yes: boolean },
  terminal: UnpairPrompt = terminalPrompt,
) {
  if (input.yes) return true
  if (!terminal.interactive()) {
    process.stderr.write([unpairWarning, "Run interactively or pass --yes to continue."].join(EOL) + EOL)
    process.exitCode = 1
    return false
  }
  log.warn(unpairWarning)
  const accepted = yield* Effect.promise(terminal.confirm)
  if (isCancel(accepted)) {
    cancel("Paired devices were not signed out.")
    process.exitCode = 130
    return false
  }
  if (accepted !== true) {
    log.info("Paired devices were not signed out.")
    return false
  }
  return true
})
