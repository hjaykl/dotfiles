-- The pi adapter, and the pure half of its reporter (~/.pi/agent/extensions/
-- dispatch.ts), with no pi running. The live checks are in l3-live.sh.
--
--   rex do test/l3.lua        (any server: it only needs rex.exec and rex.json)
--
-- DISPATCH_CONTRACTS names the contracts folder, DISPATCH_BUN the bun to use.

---@diagnostic disable: undefined-global

local HERE = debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*)/[^/]*$")
local ROOT = HERE .. "/../../../.."
local APP = os.getenv("HOME") .. "/Dev/dispatch"
local CONTRACTS = os.getenv("DISPATCH_CONTRACTS") or (APP .. "/contracts")
local BUN = os.getenv("DISPATCH_BUN") or (APP .. "/node_modules/.bin/bun")
local pi = dofile(HERE .. "/../adapters/pi.lua")

local passed, failures = 0, {}
local function show(v) return type(v) == "table" and rex.json.encode(v) or tostring(v) end
local function same(a, b)
  if type(a) ~= "table" or type(b) ~= "table" then return a == b end
  for k, v in pairs(a) do if not same(v, b[k]) then return false end end
  for k in pairs(b) do if a[k] == nil then return false end end
  return true
end
local function check(name, got, want)
  if same(got, want) then passed = passed + 1
  else failures[#failures + 1] = name .. "\n    want " .. show(want) .. "\n    got  " .. show(got) end
end
local function write(path, text)
  local f = assert(io.open(path, "w"))
  f:write(text)
  f:close()
end
local function read(path)
  local f = io.open(path)
  if not f then return nil end
  local s = f:read("*a")
  f:close()
  return s
end

local made = rex.exec({ "mktemp", "-d", "/tmp/dispatch-l3.XXXXXX" })
local TMP = made.stdout:gsub("%s+$", "")
rex.exec({ "mkdir", "-p", TMP .. "/handoff/handed", TMP .. "/queue" })

-- ---- the adapter ------------------------------------------------------------------

write(TMP .. "/prompt.md", "Do it")
local RUN = "1219-0900-aaaa"
local function spec(t)
  local s = { run = RUN, kind = "task", access = "read-only", cwd = "/tmp", allow = {} }
  for k, v in pairs(t or {}) do s[k] = v end
  return s
end
local M = "some-provider/some/model"

check("command", pi.command(spec{ model = M, effort = "low" }, TMP).argv,
  { "pi", "--model", M, "--thinking", "low", "{prompt}" })
check("command with pi's own defaults", pi.command(spec(), TMP).argv, { "pi", "{prompt}" })
check("env", pi.command(spec(), TMP).env, { DISPATCH_RUN = RUN, DISPATCH_STATE = os.getenv("DISPATCH_STATE") })
for _, text in ipairs{ "- a list", "--flag", "@someone" } do
  write(TMP .. "/prompt.md", text)
  check("a prompt pi would misread: " .. text, pi.command(spec(), TMP).argv, { "pi", " {prompt}" })
end

write(TMP .. "/talk.jsonl", '{"type":"message","message":{"role":"user","content":"hi"}}\n'
  .. '{"type":"message","message":{"role":"assistant","content":[{"type":"text","text":"hello"}]}}\n')
write(TMP .. "/message.md", "More")
local snap = { conversation = "abc", transcript = TMP .. "/talk.jsonl" }
check("resume with a message", pi.resume(spec{ model = M }, snap, TMP, TMP .. "/message.md").argv,
  { "pi", "--session", "abc", "--model", M, "{prompt}" })
check("resume with nothing to say", pi.resume(spec(), snap, TMP, nil).argv, { "pi", "--session", "abc" })
check("resume, no conversation", { select(2, pi.resume(spec(), {}, TMP, nil)) }, { "no_conversation" })
check("resume, a conversation pi never saved",
  { select(2, pi.resume(spec(), { conversation = "abc", transcript = TMP .. "/none" }, TMP, nil)) }, { "no_conversation" })

for _, level in ipairs{ "read-only", "write", "write+push" } do
  for _, kind in ipairs{ "task", "session" } do
    check("prepare " .. level .. " " .. kind, { pi.prepare(spec{ access = level, kind = kind, allow = { "df *" } }, TMP) }, {})
    check("pi-access.json", rex.json.decode(read(TMP .. "/pi-access.json")), { level = level, kind = kind, allow = { "df *" } })
    check("access_for " .. level .. " " .. kind, pi.access_for(spec{ access = level, kind = kind }),
      kind == "session" or level == "read-only")
  end
end
pi.prepare(spec(), TMP)
check("no patterns", rex.json.decode(read(TMP .. "/pi-access.json")), { level = "read-only", kind = "task" })
check("prepare says what went wrong", type(select(2, pi.prepare(spec(), TMP .. "/none"))), "string")

check("detect", { pi.detect{ name = "pi" }, pi.detect{ name = "node", argv0 = "/x/bin/pi" }, pi.detect{ name = "zsh" }, pi.detect(nil) },
  { true, true, false, false })
check("exit keys", pi.exit_keys({}), { { key = "ctrl+c" }, { wait = 0.3 }, { key = "ctrl+d" } })
check("the trust prompt", { pi.screen_wait("\27[1m Trust project\27[0m folder?\n /tmp/x") }, { "trust", "Trust project folder?" })
check("another screen", { pi.screen_wait("Trust me") }, {})
check("a draft", pi.draft("──────\r\n one two\r\n──────\r\n~/x"), "onetwo")
check("no screen", pi.draft(nil), nil)
check("answer", pi.answer(snap), "hello")

write(TMP .. "/queue/m-abc123.md", "Hello\n")
check("deliver, nobody watching", { pi.deliver({}, TMP, "m-abc123") }, { nil, "not_watching" })
write(TMP .. "/handoff/.watching", "1\n")
check("deliver", { pi.deliver({}, TMP, "m-abc123") }, { true })
check("the message, exactly", read(TMP .. "/handoff/m-abc123.md"), "Hello\n")
os.rename(TMP .. "/handoff/m-abc123.md", TMP .. "/handoff/handed/m-abc123.md")
check("deliver again", { pi.deliver({}, TMP, "m-abc123") }, { true })
check("is not handed over twice", read(TMP .. "/handoff/m-abc123.md"), nil)

-- ---- the reporter, in bun ------------------------------------------------------------

write(TMP .. "/reporter.ts", [==[
import { deepStrictEqual } from "node:assert";
import { existsSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
const [ext, contracts, app, tmp] = process.argv.slice(2);
const x = await import(ext);
const { default: Ajv } = await import(`${app}/node_modules/ajv/dist/2020.js`);
const json = (f: string) => JSON.parse(readFileSync(`${contracts}/${f}`, "utf8"));
const valid = new Ajv({ strict: false }).compile(json("journal.schema.json"));
let passed = 0;
const failed: string[] = [];
const check = (name: string, got: unknown, want: unknown) => {
  try { deepStrictEqual(got, want); passed++; }
  catch { failed.push(`${name}\n    want ${JSON.stringify(want)}\n    got  ${JSON.stringify(got)}`); }
};

// 1. The recorded events; the text rules.
const cases = json("fixtures/reporters/pi.json");
check("12 recorded events", cases.length, 12);
const extra = [
  { ev: "agent_end", stopReason: "error", error: "x".repeat(9000) },
  { ev: "agent_end", stopReason: "aborted", error: "Request was aborted" },
  { ev: "input", text: "\u0001".repeat(9000) },
];
for (const c of cases) check(c.name, x.report(c.event), { lines: c.lines, files: c.files });
for (const v of json("fixtures/text-vectors.json"))
  check(`text ${JSON.stringify(v.text).slice(0, 30)}`, [x.norm(v.text), x.hash(v.text), x.bytes(v.text), x.preview(v.text)], [v.norm, v.hash, v.bytes, v.preview]);
check("an error", x.report(extra[0]).lines, [{ type: "error", message: "x".repeat(300), final: false }]);
check("Escape", x.report(extra[1]).lines, [{ type: "interrupted", by: "user", reason: "aborted" }]);
for (const reason of ["reload", "new", "resume", "fork"])
  check(`shutdown: ${reason}`, x.report({ ev: "session_shutdown", reason }).lines, []);

// The journal: every line valid, under 4096 bytes, files written, index/open made.
const state = `${tmp}/state`, run = "1219-0900-aaaa", dir = `${state}/runs/${run}`;
mkdirSync(dir, { recursive: true });
for (const e of [...cases.map((c: any) => c.event), ...extra]) x.save({ run, dir, state }, x.report(e));
const lines = readFileSync(`${dir}/events.jsonl`, "utf8").trimEnd().split("\n");
check("every line written", lines.length, cases.flatMap((c: any) => c.lines).length + extra.length);
for (const l of lines) {
  check(`valid: ${l.slice(0, 80)}`, [valid(JSON.parse(l)), valid.errors], [true, null]);
  check("under 4096 bytes", Buffer.byteLength(l) < 4095, true);
}
check("answer.md", readFileSync(`${dir}/answer.md`, "utf8"), "QUEUED-OK");
check("index/open", existsSync(`${state}/index/open/${run}`), true);

// 2. Which run.
mkdirSync(`${state}/index/block`, { recursive: true });
writeFileSync(`${state}/index/block/b1`, `${run}\n`);
writeFileSync(`${dir}/conversation`, "c1\n");
const find = (env: object, id = "c1") => x.findRun({ DISPATCH_STATE: state, ...env }, () => id)?.run;
check("by DISPATCH_RUN", find({ DISPATCH_RUN: run }, "another"), run);
check("by DISPATCH_RUN, no such folder", find({ DISPATCH_RUN: "1219-0900-zzzz" }), undefined);
check("by the block", find({ REX_BLOCK: "block:b1" }), run);
check("neither", [find({}), find({ REX_BLOCK: "block:b2" })], [undefined, undefined]);
check("the block, another conversation", find({ REX_BLOCK: "block:b1" }, "c2"), undefined);

// 4. Access.
const may = (level: string, command: string, allow?: string[]) => !x.decide({ level, allow }, "bash", { command });
const yes = (level: string, cs: string[], allow?: string[]) => cs.forEach((c) => check(`${level} allows: ${c}`, may(level, c, allow), true));
const no = (level: string, cs: string[], allow?: string[]) => cs.forEach((c) => check(`${level} refuses: ${c}`, may(level, c, allow), false));
yes("read-only", [
  "ls", "ls -la /tmp", "cat 'a b.txt'", "head -5 f", "tail f", "wc -l f", "pwd", "date", "date -u +%H:%M", "grep -E 'a|b>c' f", "rg 'foo$' src",
  "find . -name '*.ts'", "git status", "git log --oneline -5", "git --no-pager diff", "git -C /x show HEAD",
  'dispatch done --ok "x; y"', "dispatch done --problem 'a `b` $(c) | d'", "dispatch done",
]);
no("read-only", [
  "", "rm x", "echo x > f", "ls; rm x", "ls && rm x", "ls | sh", "ls & rm x", "ls\nrm x", "ls `rm x`", "ls $(rm x)", 'ls "$(rm x)"', 'ls "`rm x`"', "ls <(rm x)",
  "ls # '\nrm x #'", "ls $'a\\'; rm x #'", "ls 'unfinished", "X=1 ls", "git push", "git commit -m x", "git -c a=b status", "git diff --output=f", "git diff --ext-diff",
  "find . -delete", "find . -exec rm {} +", "find . -{delete,x}", "find . ${X:--delete}", 'find . -de""lete', "rg --pre sh x", "date 0101", "constructor", "toString",
  "dispatch done --ok x; rm y", 'dispatch done --ok "$(rm y)"', "dispatch start", "dispatch done > f",
]);
yes("read-only", ["docker ps", "docker ps -a", "df -h | head -3", "docker ps --filter 'a;b'"], ["docker ps *", "df -h | head *"]);
no("read-only", ["docker psx", "docker rm x", "docker ps; rm x", "docker ps -a && rm x", "df -h | head -3 | sh", "docker ps $(rm x)", "docker ps > f"], ["docker ps *", "df -h | head *"]);
yes("write", ["echo x > f", "git commit -m 'push it'", "git stash push", "git log --grep push", "gh pr view 3", "echo git push", "rm x; ls"]);
no("write", ["git push", "git push origin main", "git -C /x push", "git add . && git push", "ls\ngit push", "X=1 git push", "sudo git push", "sh -c 'git push'", 'echo "$(git push)"', "(git push)", "gh pr merge 3", "gh -R a/b pr merge 3"]);
yes("write+push", ["git push", "gh pr merge 3"]);
no("what is this", ["rm x"]);
for (const tool of ["write", "edit"]) {
  check(`read-only: ${tool}`, typeof x.decide({ level: "read-only" }, tool, { path: "f" }), "string");
  check(`write: ${tool}`, x.decide({ level: "write" }, tool, { path: "f" }), undefined);
}
check("read-only: read", x.decide({ level: "read-only" }, "read", { path: "f" }), undefined);

console.log(JSON.stringify({ passed, failed }));
]==])
local r, err = rex.exec({ BUN, TMP .. "/reporter.ts", ROOT .. "/.pi/agent/extensions/dispatch.ts", CONTRACTS, APP, TMP }, { timeout = 60 })
local ok, said = pcall(function() return rex.json.decode(r.stdout) end)
if ok and said and said.passed then
  passed = passed + said.passed
  for _, f in ipairs(said.failed) do failures[#failures + 1] = f end
else
  failures[#failures + 1] = "the reporter's checks did not run: " .. tostring(err or (r and r.stderr))
end

if TMP:match("^/tmp/dispatch%-l3%.%w+$") then rex.exec({ "rm", "-rf", TMP }) end
print(string.format("l3: %d passed, %d failed", passed, #failures))
if #failures > 0 then error(table.concat(failures, "\n"), 0) end
