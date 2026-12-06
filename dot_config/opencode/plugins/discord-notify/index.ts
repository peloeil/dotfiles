import { Plugin } from "@opencode/plugin"
import { readFile } from "node:fs/promises"
import path from "node:path"
import { fileURLToPath } from "node:url"
import { lastPrompt, parseSettings, remove, send, type Settings } from "./message.ts"

const configFile = path.join(path.dirname(fileURLToPath(import.meta.url)), "config.json")

// The public stream frames every event as { type, created, data }.
type ServerEvent = {
  readonly type: string
  readonly created: number
  readonly data?: { readonly sessionID?: string }
}

const started = new Map<string, number>()
let configMissing = false

async function loadSettings(): Promise<Settings | undefined> {
  try {
    return parseSettings(await readFile(configFile, "utf8"))
  } catch (error) {
    if ((error as NodeJS.ErrnoException)?.code !== "ENOENT") throw error
    if (!configMissing) {
      console.error(`OpenCode Discord notification disabled: create ${configFile}`)
      configMissing = true
    }
    return undefined
  }
}

function scheduleRemoval(settings: Settings, messageID: string): void {
  // Timers live in this process only: a message whose OpenCode exits first stays. A persistent
  // queue would outlive restarts, but leftover notifications are harmless enough not to justify it.
  const timer = setTimeout(() => {
    remove(settings, messageID).catch((error) => {
      console.error(`OpenCode Discord notification deletion failed: ${error}`)
    })
  }, settings.delete_after_seconds * 1000)
  // A pending deletion must not keep OpenCode from exiting.
  timer.unref?.()
}

export default Plugin.define({
  id: "discord-notify",
  setup(ctx) {
    const controller = new AbortController()
    void (async () => {
      try {
        for await (const raw of ctx.event.subscribe({ signal: controller.signal })) {
          const event = raw as unknown as ServerEvent
          const sessionID = event.data?.sessionID
          if (typeof sessionID !== "string") continue
          switch (event.type) {
            case "session.execution.started":
              started.set(sessionID, event.created)
              break
            case "session.execution.succeeded":
            case "session.execution.failed":
            case "session.execution.interrupted": {
              const start = started.get(sessionID)
              started.delete(sessionID)
              // Only a completed answer notifies; failures and interrupts just drop the start time.
              if (event.type !== "session.execution.succeeded" || start === undefined) break
              void (async () => {
                const settings = await loadSettings()
                if (!settings) return
                const elapsed = (event.created - start) / 1000
                const session = await ctx.session.get({ sessionID })
                // Subagent sessions are part of the parent answer; only the session the user drives notifies.
                if (session.parentID) return
                // Every location runs this plugin and sees every event, and session.execution.* has no
                // location. The session's location picks the one notifier; dedupe would need shared state.
                if (session.location.directory !== ctx.location.directory) return
                const messages = await ctx.session.context({ sessionID })
                const messageID = await send(
                  settings,
                  session.location.directory,
                  session.title ?? sessionID,
                  elapsed,
                  lastPrompt(messages),
                )
                scheduleRemoval(settings, messageID)
              })().catch((error) => {
                console.error(`OpenCode Discord notification failed: ${error}`)
              })
              break
            }
            case "session.deleted":
              started.delete(sessionID)
              break
          }
        }
      } catch (error) {
        if (!controller.signal.aborted) console.error(`OpenCode Discord notification stream failed: ${error}`)
      }
    })()
    return () => controller.abort()
  },
})
