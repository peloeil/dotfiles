// Kept apart from index.ts so it runs without the OpenCode plugin runtime and can be tested with node --test.
// OpenCode loads only index.ts (or server/tui/rpc) from a plugin directory, so this file is not a plugin.
import { hostname, userInfo } from "node:os"

export type Settings = {
  readonly bot_token: string
  readonly channel_id: string
  readonly mention_user_id: string
  readonly delete_after_seconds: number
}

// setTimeout overflows past 2^31 - 1 ms and would fire immediately.
const maxDeleteAfterSeconds = Math.floor((2 ** 31 - 1) / 1000)

function snowflake(record: Record<string, unknown>, key: string): string {
  const value = record[key]
  if (typeof value !== "string" || !/^\d{1,20}$/.test(value) || !(0n < BigInt(value) && BigInt(value) < 2n ** 64n))
    throw new Error(`${key} must be a Discord snowflake ID`)
  return value
}

export function parseSettings(text: string): Settings {
  const data: unknown = JSON.parse(text)
  if (typeof data !== "object" || data === null) throw new Error("config.json must contain an object")
  const record = data as Record<string, unknown>
  const token = record.bot_token
  if (typeof token !== "string" || !token.trim() || /\s/.test(token))
    throw new Error("bot_token must be a nonempty string without whitespace")
  const deleteAfter = record.delete_after_seconds ?? 600
  if (!Number.isInteger(deleteAfter) || (deleteAfter as number) <= 0 || (deleteAfter as number) > maxDeleteAfterSeconds)
    throw new Error(`delete_after_seconds must be an integer from 1 to ${maxDeleteAfterSeconds}`)
  return {
    bot_token: token,
    channel_id: snowflake(record, "channel_id"),
    mention_user_id: snowflake(record, "mention_user_id"),
    delete_after_seconds: deleteAfter as number,
  }
}

function truncate(text: string, limit: number): string {
  const points = Array.from(text)
  return points.length <= limit ? text : points.slice(0, limit - 1).join("") + "…"
}

export function lastPrompt(messages: readonly { readonly type?: string; readonly text?: unknown }[]): string {
  for (let index = messages.length - 1; index >= 0; index -= 1) {
    const message = messages[index]
    if (message?.type === "user" && typeof message.text === "string" && message.text.trim()) return message.text
  }
  return "テキストなし"
}

function discord(settings: Settings, path: string, init: RequestInit = {}): Promise<Response> {
  return fetch(`https://discord.com/api/v10/channels/${settings.channel_id}/messages${path}`, {
    ...init,
    headers: {
      Authorization: `Bot ${settings.bot_token}`,
      "Content-Type": "application/json; charset=utf-8",
      "User-Agent": "OpenCodeDiscordNotify/1.0",
    },
    signal: AbortSignal.timeout(10_000),
  })
}

export async function remove(settings: Settings, messageID: string): Promise<void> {
  const response = await discord(settings, `/${messageID}`, { method: "DELETE" })
  await response.body?.cancel()
  // 404 means the user already deleted it by hand.
  if (!response.ok && response.status !== 404) throw new Error(`Discord returned HTTP ${response.status}`)
}

export async function send(
  settings: Settings,
  cwd: string,
  title: string,
  elapsed: number,
  prompt: string,
): Promise<string> {
  const header = [
    `<@${settings.mention_user_id}> OpenCode の回答が完了した。`,
    truncate(`${userInfo().username}@${hostname()}:${cwd}`, 400),
    `セッション: ${truncate(title, 160)}`,
    `所要時間: ${Math.floor(elapsed / 60)} 分 ${Math.floor(elapsed % 60)} 秒`,
    "",
    "直前のプロンプト:",
  ].join("\n")
  // A fence longer than any backtick run in the prompt cannot be closed by the prompt itself.
  const longestRun = Math.max(0, ...Array.from(prompt.matchAll(/`+/g), (match) => match[0].length))
  const fence = "`".repeat(Math.max(3, longestRun + 1))
  // Truncate the prompt, not the whole message, so the closing fence survives Discord's 2,000-character limit.
  const budget = 2000 - Array.from(header).length - 2 * (fence.length + 1) - 1
  const content = [header, fence, truncate(prompt, budget), fence].join("\n")
  const response = await discord(settings, "", {
    method: "POST",
    body: JSON.stringify({
      content,
      allowed_mentions: { parse: [], users: [settings.mention_user_id] },
    }),
  })
  if (!response.ok) {
    await response.body?.cancel()
    throw new Error(`Discord returned HTTP ${response.status}`)
  }
  const message = (await response.json()) as { readonly id?: unknown }
  if (typeof message.id !== "string") throw new Error("Discord response has no message id")
  return message.id
}
