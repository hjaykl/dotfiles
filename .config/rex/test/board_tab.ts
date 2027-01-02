// A stand-in for the Rex app, and the tests of board_tab.lua with it: run by board_tab.sh, which starts two
// throwaway servers, `a` (this computer's) and `b` (another machine's).
//
// As the real app: it is connected to both, sends a key's action to `a` with the server of the session he is in,
// passes on what the action asks of `b`, and moves only when it is sent session.select by the server that holds
// the session.
import { spawnSync } from "node:child_process"
import { existsSync, readFileSync, rmSync, writeFileSync } from "node:fs"

const T = process.env.T!
const COMPUTER = process.env.COMPUTER!
type Any = any
const wait = (ms: number) => new Promise((r) => setTimeout(r, ms))

class Server {
  ws!: WebSocket
  id = ""
  n = 0
  waiting = new Map<string, { no: (e: Error) => void; yes: (v: Any) => void }>()
  onEvent: (type: string, p: Any) => void = () => {}
  constructor(readonly name: string) {}
  open(kind: string) {
    return new Promise<void>((yes, no) => {
      this.ws = new WebSocket(`ws+unix://${T}/${this.name}/sock:/api/control`, "rex.control.v1")
      this.ws.onerror = (e: Any) => no(new Error(`${this.name}: ${e.message}`))
      this.ws.onopen = () => this.ws.send(JSON.stringify({ type: "hello", client: { kind, label: COMPUTER, name: "Rex", platform: "macos", version: "0" }, api_revision: 31 }))
      this.ws.onmessage = (e) => {
        const m = JSON.parse(String(e.data))
        if (m.type === "welcome") return void ((this.id = m.client.id), yes())
        if (m.type === "event") return this.onEvent(m.payload.type, m.payload.payload)
        const w = this.waiting.get(m.id)
        this.waiting.delete(m.id)
        if (m.error ?? m.type === "error") w?.no(new Error(m.error?.message ?? JSON.stringify(m)))
        else w?.yes(m.payload)
      }
    })
  }
  attached = new Set<string>()
  /** A connection may ask only of the sessions it is attached to: the app is, to all of them. */
  async call(method: string, payload?: Any): Promise<Any> {
    const s = payload?.session_id
    if (s && !payload.server && !this.attached.has(s)) {
      await this.send("session.attach", { session_id: s })
      this.attached.add(s)
    }
    return this.send(method, payload)
  }
  private send(method: string, payload?: Any): Promise<Any> {
    const id = `t-${++this.n}`
    return new Promise((yes, no) => {
      this.waiting.set(id, { no, yes })
      this.ws.send(JSON.stringify({ type: "request", id, method, payload }))
    })
  }
}

const servers = { a: new Server("a"), b: new Server("b") }
/** Where the app is. */
let at: { block: string; server: "a" | "b"; session: string; window: string }

async function show(server: "a" | "b", session: string, window?: string) {
  const view = await servers[server].call("session.view", { session_id: session }) // throws where it isn't
  const w = view.windows.find((x: Any) => x.window_id === (window ?? view.active_window_id))
  if (!w) throw new Error(`no window ${window} in ${session}`)
  at = { block: w.focused_block_id, server, session, window: w.window_id }
}

for (const name of ["a", "b"] as const) {
  const s = servers[name]
  s.onEvent = async (type, p) => {
    if (type !== "client_call_requested" && type !== "client_perform_requested") return
    const answer = type === "client_call_requested" ? servers[p.server as "a" | "b"].call(p.method, p.args) : show(name, p.args.session_id, p.args.window_id).then(() => null)
    await s.call("client.reply", await answer.then((result) => ({ call_id: p.call_id, result: result ?? null }), (e: Error) => ({ call_id: p.call_id, error: { code: "not_found", message: e.message } })))
  }
  await s.open("app")
}

/** A key's action. What went wrong, as the app would say it, or null. */
async function press(action: string): Promise<string | null> {
  const far = at.server === "b"
  try {
    const r = await servers.a.call("client.action", { action, block_id: at.block, origin: "key", session_id: at.session, ...(far && { server: "b", servers: [{ id: "b", name: "b" }] }) })
    for (const c of r.client_actions ?? []) if (c.action === "session.select") await show("a", c.args.session_id, c.args.window_id)
    return null
  } catch (e) {
    return (e as Error).message
  }
}

let bad = 0
function check(what: string, got: unknown, want: unknown) {
  const ok = JSON.stringify(got) === JSON.stringify(want)
  if (!ok) bad++
  console.log(`${ok ? "ok  " : "FAIL"} ${what}${ok ? "" : `\n       want ${JSON.stringify(want)}\n       got  ${JSON.stringify(got)}`}`)
}
const shell = (label: string, command?: string[]) => ({ block: { flavor: "com.superlogical.terminal.shell", label, options: { cwd: "/tmp", ...(command && { command }) } } })
const create = async (server: "a" | "b", label: string, windows: string[]) => {
  const r = await servers[server].call("session.create", { label, initial_windows: windows.map((w) => ({ window_label: w, layout: shell(w) })) })
  return { server, session: r.session_id as string, blocks: r.initial_windows.map((w: Any) => w.block_ids[0]) as string[], windows: r.initial_windows.map((w: Any) => w.window_id) as string[] }
}
const here = () => [at.server, at.window]
/** Every tab called "board" on `a`. */
async function boards() {
  const { sessions } = await servers.a.call("session.list")
  const views = await Promise.all(sessions.map((s: Any) => servers.a.call("session.view", { session_id: s.session_id })))
  return views.flatMap((v: Any) => v.windows.filter((w: Any) => w.label === "board").map((w: Any) => ({ block: w.focused_block_id, in: v.label, session: v.session_id, window: w.window_id })))
}
const until = async (what: () => Promise<boolean>) => {
  for (let i = 0; i < 100 && !(await what()); i++) await wait(50)
}
const claim = (labels: Record<string, string> | null, deleted = false) =>
  writeFileSync(`${T}/threads.json`, JSON.stringify({ threads: labels ? [{ message: { id: "7", labels: { kind: "machines" }, deleted: false }, last: { id: "9", labels, deleted } }] : [] }))
const key = (b: { block: string; session: string }, text: string) => spawnSync(`${T}/rex`, ["send", "-b", b.block, "-s", b.session, text])

// ---- cmd+j
const work = await create("a", "work", ["one", "two"])
const other = await create("a", "other", ["three"])
const far = await create("b", "far", ["four", "five"])

await show("a", work.session, work.windows[0])
check("cmd+j, no session `board`: no error", await press("board"), null)
let b = await boards()
check("one tab, in a session it made", b.map((x) => x.in), ["board"])
check("he is in it", here(), ["a", b[0].window])
await until(async () => existsSync(`${T}/started`))
check("the screen has BOARD_APP, and no BOARD_FROM", readFileSync(`${T}/started`, "utf8"), `app=${COMPUTER} from=\n`)
await press("board")
check("cmd+j there: back to the tab he came from", here(), ["a", work.windows[0]])

const runner = await servers.a.call("session.new_window", { session_id: b[0].session, window_label: "board runner", layout: shell("board runner") })
await show("a", other.session)
await press("board")
check("from another session: the same tab", [here(), (await boards()).length], [["a", b[0].window], 1])
await press("board")
check("and back to that session", here(), ["a", other.windows[0]])
await show("a", b[0].session, runner.window_id)
await press("board")
check("from the runner's tab: the board", here(), ["a", b[0].window])
await press("board")
check("and back to the runner's", here(), ["a", runner.window_id])

await show("b", far.session, far.windows[1])
check("from another machine's session: no error", await press("board"), null)
check("the board on this computer", [here(), (await boards()).length], [["a", b[0].window], 1])
check("none on the other machine", (await servers.b.call("session.list")).sessions.length, 1)
await press("board")
check("and back to the other machine's tab", here(), ["b", far.windows[1]])

await show("a", work.session, work.windows[1])
await press("board")
await servers.a.call("session.close_window", { session_id: work.session, window_id: work.windows[1] })
check("the tab he came from is gone: he stays", [await press("board"), here()], [null, ["a", b[0].window]])

key(b[0], "q")
await until(async () => (await boards()).length === 0)
check("`q` closes the tab, and no other", [(await boards()).length, (await servers.a.call("session.view", { session_id: b[0].session })).windows.map((w: Any) => w.label)], [0, ["board runner"]])
await show("b", far.session, far.windows[0])
await press("board")
const second = await boards()
check("the next cmd+j starts a new one, from another machine's session too", [second.length, second[0].window !== b[0].window, second[0].session === b[0].session, here()], [1, true, true, ["a", second[0].window]])

key(second[0], "q")
await until(async () => (await boards()).length === 0)
await show("a", work.session, work.windows[0])
await Promise.all([press("board"), press("board"), press("board")])
b = await boards()
check("three presses at once with none open: one tab, and he is in it", [b.length, here()], [1, ["a", b[0]?.window]])

// What a restart of Rex leaves: a login shell with the screen's label.
key(b[0], "q")
await until(async () => (await boards()).length === 0)
const left = await servers.a.call("session.new_window", { session_id: b[0].session, window_label: "board", focus: false, layout: shell("board") })
await wait(1500)
await show("a", work.session, work.windows[0])
await press("board")
b = await boards()
check("a shell left by a restart is replaced", [b.length, b[0].window !== left.window_id, here()], [1, true, ["a", b[0].window]])
await press("board")
check("and back still goes", here(), ["a", work.windows[0]])


// The same, in a tab he has split: what runs beside it is his.
key(b[0], "q")
await until(async () => (await boards()).length === 0)
const split = await servers.a.call("session.new_window", { session_id: b[0].session, window_label: "board", focus: false, layout: { split: { direction: "horizontal", before: shell("board"), after: shell("his", ["/bin/sleep", "500"]) } } })
await wait(1500)
await press("board")
b = await boards()
const kept = (await servers.a.call("session.view", { session_id: b[0].session })).windows.find((w: Any) => w.window_id === split.window_id)
check("one he has split stays, with both its panes, and is the board no more", [kept?.label, kept?.layers.flatMap((l: Any) => l.blocks.map((x: Any) => x.block_id))], ["shell", split.block_ids])
check("and the board is in a new tab", [b.length, b[0].window !== split.window_id, here()], [1, true, ["a", b[0].window]])

// A popup over a tab: he is in that tab.
const popup = async (session: string, window: string) => {
  const was = new Set((await servers.a.call("session.list_blocks", { session_id: session })).blocks.map((x: Any) => x.block_id))
  await servers.a.call("session.focus_window", { session_id: session, window_id: window })
  const { layer_id } = await servers.a.call("session.new_layer", { session_id: session, bounds: { x: 0.1, y: 0.1, w: 0.8, h: 0.8 }, focus: true, layout: shell("lazygit") })
  at.block = (await servers.a.call("session.list_blocks", { session_id: session })).blocks.find((x: Any) => !was.has(x.block_id)).block_id
  return layer_id
}
await popup(b[0].session, b[0].window)
await press("board")
check("cmd+j in a popup over the board: back to the tab he came from", here(), ["a", work.windows[0]])
await press("board")
await press("board")
check("and that tab is still the way back", here(), ["a", work.windows[0]])
const over = await popup(work.session, work.windows[0])
await press("board")
await servers.a.call("session.close_layer", { session_id: work.session, layer_id: over })
await press("board")
check("from a popup over another tab: there, and back to that tab", here(), ["a", work.windows[0]])

// ---- cmd+l
await show("a", work.session, work.windows[0])
claim({ kind: "lead", "rex.block": other.blocks[0], machine: "/a" })
check("cmd+l, the coordinator on this server", [await press("coordinator"), here()], [null, ["a", other.windows[0]]])
await show("b", far.session, far.windows[0])
check("the same from another machine's session", [await press("coordinator"), here()], [null, ["a", other.windows[0]]])
claim({ kind: "lead", "rex.block": far.blocks[1], machine: "/b" })
let t = performance.now()
check("the coordinator on another machine", [await press("coordinator"), here()], [null, ["b", far.windows[1]]])
t = performance.now() - t
check("without waiting for the host that is away", t < 2000, true)
console.log(`     (${Math.round(t)} ms, the board's answer a stand-in's)`)
claim({ kind: "lead", "rex.block": far.blocks[0] })
await show("a", work.session, work.windows[0])
check("a claim that names no machine is found on the one that has it", [await press("coordinator"), here()], [null, ["b", far.windows[0]]])

await show("a", work.session, work.windows[0])
const stays = async (what: string, said: RegExp) => {
  const why = (await press("coordinator")) ?? "nothing"
  check(what, [said.test(why), why.includes("\n"), here()], [true, false, ["a", work.windows[0]]])
  console.log(`     "${why}"`)
}
claim({ kind: "lead", "rex.block": far.blocks[0], machine: "/asleep" })
await stays("a machine that doesn't answer: a line, and he stays", /is on asleep, which doesn't answer/)
claim({ kind: "lead", "rex.block": "block:01a2d3d5-0000-7000-8000-000000000000", machine: "/nowhere" })
await stays("a machine this one doesn't know", /is on nowhere, which isn't one of/)
claim({ kind: "lead", "rex.block": "block:01a2d3d5-0000-7000-8000-000000000000", machine: "/b" })
await stays("its tab is gone there", /tab is gone/)
claim({ kind: "lead", "rex.block": "block:01a2d3d5-0000-7000-8000-000000000000", machine: "/a" })
await stays("and here", /tab is gone/)
claim({ author: "lead", kind: "lead" })
await stays("the role given up", /there is no coordinator/)
claim(null)
await stays("no list of machines", /there is no coordinator/)
rmSync(`${T}/threads.json`)
await stays("the board doesn't answer", /couldn't ask the board/)
// Something else was said last in that thread: the claim is found in the whole of it.
claim({ kind: "note" })
writeFileSync(`${T}/thread.json`, JSON.stringify({ replies: [{ labels: { kind: "lead", "rex.block": "old", machine: "/b" }, deleted: false }, { labels: { kind: "lead", "rex.block": other.blocks[0], machine: "/a" }, deleted: false }, { labels: { kind: "note" }, deleted: false }] }))
check("the newest claim, under a later reply", [await press("coordinator"), here()], [null, ["a", other.windows[0]]])

console.log(bad ? `${bad} failed` : "all passed")
process.exit(bad ? 1 : 0)
