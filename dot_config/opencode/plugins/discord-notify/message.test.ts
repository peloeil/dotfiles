import assert from "node:assert/strict"
import { hostname, userInfo } from "node:os"
import { afterEach, beforeEach, describe, test } from "node:test"
import { lastPrompt, parseSettings, remove, send } from "./message.ts"

const config = { bot_token: "test-secret", channel_id: "123", mention_user_id: "456", delete_after_seconds: 60 }
const settings = parseSettings(JSON.stringify(config))

type Call = { readonly url: string; readonly method: string; readonly headers: Record<string, string>; readonly body: any }
let calls: Call[]
let reply: () => Response
const realFetch = globalThis.fetch

beforeEach(() => {
  calls = []
  reply = () => Response.json({ id: "999" })
  globalThis.fetch = (async (url: string, init: RequestInit) => {
    calls.push({
      url,
      method: init.method ?? "GET",
      headers: init.headers as Record<string, string>,
      body: init.body === undefined ? undefined : JSON.parse(init.body as string),
    })
    return reply()
  }) as typeof fetch
})

afterEach(() => {
  globalThis.fetch = realFetch
})

async function notify(prompt: string): Promise<string> {
  await send(settings, "/workspace/project", "通知機能の追加", 75, prompt)
  return calls[0].body.content
}

describe("notification message", () => {
  test("mentions only the configured user", async () => {
    const content = await notify("@everyone <@789> 直前の指示")
    assert.ok(content.startsWith("<@456>"))
    assert.deepEqual(calls[0].body.allowed_mentions, { parse: [], users: ["456"] })
  })

  test("shows where the answer ran as user@host:path, the session and the elapsed time", async () => {
    const lines = (await notify("直前の指示")).split("\n")
    assert.equal(lines[1], `${userInfo().username}@${hostname()}:/workspace/project`)
    assert.equal(lines[2], "セッション: 通知機能の追加")
    assert.equal(lines[3], "所要時間: 1 分 15 秒")
  })

  test("puts the prompt in a code block", async () => {
    assert.ok((await notify("直前の指示")).endsWith("直前のプロンプト:\n```\n直前の指示\n```"))
  })

  test("a prompt with backticks cannot close the code block", async () => {
    assert.ok((await notify("before\n`````\nafter")).endsWith("\n``````\nbefore\n`````\nafter\n``````"))
  })

  test("a long prompt is truncated inside the code block within 2,000 characters", async () => {
    const content = await notify("😀".repeat(3000))
    assert.ok(Array.from(content).length <= 2000)
    assert.ok(content.endsWith("…\n```"))
  })

  test("does not contain the bot token", async () => {
    assert.ok(!(await notify("直前の指示")).includes("test-secret"))
  })
})

describe("posting", () => {
  test("posts to the channel with the bot token and returns the message id", async () => {
    assert.equal(await send(settings, "/w", "t", 0, "p"), "999")
    assert.equal(calls[0].method, "POST")
    assert.equal(calls[0].url, "https://discord.com/api/v10/channels/123/messages")
    assert.equal(calls[0].headers.Authorization, "Bot test-secret")
  })

  test("a rejected post is an error that does not leak the bot token", async () => {
    reply = () => new Response(null, { status: 403 })
    await assert.rejects(send(settings, "/w", "t", 0, "p"), (error: Error) => {
      assert.match(error.message, /403/)
      assert.doesNotMatch(error.message, /test-secret/)
      return true
    })
  })
})

describe("deletion", () => {
  test("deletes the posted message", async () => {
    await remove(settings, "999")
    assert.equal(calls[0].method, "DELETE")
    assert.equal(calls[0].url, "https://discord.com/api/v10/channels/123/messages/999")
  })

  test("a message already deleted by hand is not an error", async () => {
    reply = () => new Response(null, { status: 404 })
    await remove(settings, "999")
  })

  test("other failures are errors", async () => {
    reply = () => new Response(null, { status: 403 })
    await assert.rejects(remove(settings, "999"), /403/)
  })
})

describe("settings", () => {
  test("deletes after 600 seconds by default", () => {
    const { delete_after_seconds: _, ...rest } = config
    assert.equal(parseSettings(JSON.stringify(rest)).delete_after_seconds, 600)
  })

  for (const [key, value] of [
    ["channel_id", "../123"],
    ["mention_user_id", "@everyone"],
    ["mention_user_id", "１２３"],
    ["delete_after_seconds", true],
    ["delete_after_seconds", 0],
    // Beyond setTimeout's range the deletion would fire immediately.
    ["delete_after_seconds", 2_147_484],
    ["bot_token", "secret\nheader"],
  ] as const) {
    test(`rejects ${key} = ${JSON.stringify(value)}`, () => {
      assert.throws(() => parseSettings(JSON.stringify({ ...config, [key]: value })))
    })
  }
})

describe("last prompt", () => {
  test("is the latest nonblank user message", () => {
    const messages = [
      { type: "user", text: "最初の指示" },
      { type: "user", text: "直前の指示" },
      { type: "assistant", text: "回答" },
      { type: "user", text: "  " },
    ]
    assert.equal(lastPrompt(messages), "直前の指示")
  })

  test("falls back to a placeholder without text", () => {
    assert.equal(lastPrompt([]), "テキストなし")
  })
})
