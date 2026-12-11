import { afterEach, expect, test } from "bun:test"
import { Effect } from "effect"
import { unpairConsent, type UnpairPrompt } from "../src/commands/handlers/unpair"

afterEach(() => {
  process.exitCode = 0
})

function terminal(input: { readonly interactive: boolean; readonly answer?: boolean | symbol }) {
  const asked: true[] = []
  const prompt: UnpairPrompt = {
    interactive: () => input.interactive,
    confirm: async () => {
      asked.push(true)
      return input.answer ?? false
    },
  }
  return { prompt, asked }
}

const consent = (yes: boolean, prompt: UnpairPrompt) => Effect.runPromise(unpairConsent({ yes }, prompt))

test("unpair asks before signing out every device", async () => {
  const accepting = terminal({ interactive: true, answer: true })
  expect(await consent(false, accepting.prompt)).toBe(true)
  expect(accepting.asked).toHaveLength(1)

  const declining = terminal({ interactive: true, answer: false })
  expect(await consent(false, declining.prompt)).toBe(false)
  expect(declining.asked).toHaveLength(1)

  const cancelling = terminal({ interactive: true, answer: Symbol("clack:cancel") })
  expect(await consent(false, cancelling.prompt)).toBe(false)
})

test("unpair needs --yes without an interactive terminal", async () => {
  const silent = terminal({ interactive: false })
  expect(await consent(false, silent.prompt)).toBe(false)
  expect(silent.asked).toHaveLength(0)
  expect(process.exitCode).toBe(1)

  expect(await consent(true, silent.prompt)).toBe(true)
  expect(silent.asked).toHaveLength(0)
})
