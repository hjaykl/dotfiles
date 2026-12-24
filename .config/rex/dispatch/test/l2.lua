-- Tests for the Claude Code adapter and ~/.bin/dispatch-hook that need no live
-- harness. Run on a throwaway Rex server (~/Dev/dispatch/lanes/README.md):
--   rex do .config/rex/dispatch/test/run.lua only=l2
-- The cases are the contracts' ($DISPATCH_CONTRACTS, default
-- ~/Dev/dispatch/contracts); their checker's ajv is found beside them.

---@diagnostic disable: undefined-global

local HERE = debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*)/[^/]*$")
local HOME = os.getenv("HOME")
local CONTRACTS = os.getenv("DISPATCH_CONTRACTS") or (HOME .. "/Dev/dispatch/contracts")
local HOOK = HERE .. "/../../../../.bin/dispatch-hook"
local claude = dofile(HERE .. "/../adapters/claude.lua")
local reduce = dofile(HERE .. "/../reduce.lua")
local store = dofile(HERE .. "/../store.lua")

-- A value as text with its keys in order, so two can be compared.
local function show(v)
  if type(v) ~= "table" then return type(v) == "string" and string.format("%q", v) or tostring(v) end
  local keys = {}
  for k in pairs(v) do keys[#keys + 1] = k end
  table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
  for i, k in ipairs(keys) do keys[i] = tostring(k) .. "=" .. show(v[k]) end
  return "{" .. table.concat(keys, ", ") .. "}"
end
local count = check -- run.lua's
local function check(name, got, want) return count("l2: " .. name, show(got), show(want)) end

local function sh(script, ...)
  local r, err = rex.exec({ "/bin/sh", "-c", script, "sh", ... }, { timeout = 25 })
  if not r then error("could not run sh: " .. tostring(err), 0) end
  return r
end
local function read(path)
  local f = io.open(path)
  if not f then return nil end
  local s = f:read("*a")
  f:close()
  return s
end
local function write(path, text)
  sh('mkdir -p "${1%/*}"', path)
  local f = assert(io.open(path, "w"))
  f:write(text)
  f:close()
end

-- Not $TMPDIR: with hundreds of thousands of files in it (this mini, 2026-12-19)
-- each new one there takes seconds.
local TMP = sh('mktemp -d "${DISPATCH_TEST_TMP:-/tmp}/dispatch-l2.XXXXXX"').stdout:gsub("%s+$", "")
local RUN = "1218-0900-ab12"
local scratch = { n = 0 }

-- A state folder holding one run.
local function state_with_run()
  scratch.n = scratch.n + 1
  local root = TMP .. "/state-" .. scratch.n
  sh('mkdir -p "$1/runs/$2" "$1/index/block" "$1/index/open"', root, RUN)
  return root, root .. "/runs/" .. RUN
end

-- Call the hook as Claude Code does. `env` values: false leaves one unset.
local function hook(root, env, stdin, path)
  local input = TMP .. "/stdin"
  write(input, type(stdin) == "table" and rex.json.encode(stdin) or stdin)
  return sh([[in=$1 hook=$2 root=$3 run=$4 block=$5 path=$6 entry=$7
    unset DISPATCH_RUN REX_BLOCK CLAUDE_CODE_ENTRYPOINT
    [ -n "$entry" ] && export CLAUDE_CODE_ENTRYPOINT="$entry"
    [ -n "$run" ] && export DISPATCH_RUN="$run"
    [ -n "$block" ] && export REX_BLOCK="$block"
    [ -n "$path" ] && PATH=$path
    DISPATCH_STATE=$root "$hook" < "$in"]],
    input, HOOK, root, env.run or "", env.block or "", path or "", env.entry or "cli")
end

local journals = {}
local function lines(dir)
  local out = {}
  for l in (read(dir .. "/events.jsonl") or ""):gmatch("[^\n]+") do
    journals[#journals + 1] = l
    local ok, line = pcall(rex.json.decode, l)
    out[#out + 1] = ok and line or { not_json = l }
  end
  return out
end
-- What a case compares: everything but t and run, with src checked once.
local function strip(line)
  check("src", line.src, "hook")
  check("run", line.run, RUN)
  check("t", line.t:match("^%d%d%d%d%-%d%d%-%d%dT%d%d:%d%d:%d%d%.%d%d%dZ$") ~= nil, true)
  line.t, line.run, line.src = nil, nil, nil
  return line
end
local function files(root)
  return sh('cd "$1" && find . -type f | sort', root).stdout
end

-- ---- 1. the recorded hook calls ----------------------------------------------

-- The stdin of each case is cut out by jq, so it reaches the hook as recorded
-- (rex.json would turn its empty lists into {}).
local path = CONTRACTS .. "/fixtures/reporters/claude.json"
local cases = rex.json.decode(assert(read(path), "no " .. path))
check("34 recorded cases", #cases, 34)
for i, case in ipairs(cases) do
  local root, dir = state_with_run()
  local stdin = sh('jq -c --argjson i "$2" ".[\\$i].stdin" "$1"', path, tostring(i - 1)).stdout
  local r = hook(root, { run = RUN, block = case.env.REX_BLOCK }, stdin)
  check(case.name .. ": exit and output", { r.code, r.stdout, r.stderr }, { 0, "", "" })
  local got = lines(dir)
  for _, line in ipairs(got) do strip(line) end
  check(case.name .. ": lines", got, case.lines)
  for name, content in pairs(case.files) do check(case.name .. ": " .. name, read(dir .. "/" .. name), content) end
  if not case.files["answer.md"] then check(case.name .. ": no answer.md", read(dir .. "/answer.md"), nil) end
  local started = case.stdin.hook_event_name == "SessionStart"
  check(case.name .. ": conversation", read(dir .. "/conversation"), started and case.stdin.session_id .. "\n" or nil)
  check(case.name .. ": index/open", read(root .. "/index/open/" .. RUN) ~= nil, #case.lines > 0)
  local saved = sh('cd "$1/hook" && ls -A && cat *', dir).stdout
  local name = saved:match("^(%d+%-(%a+)%.json)\n")
  check(case.name .. ": hook/ file", name and name:match("%-(%a+)%."), case.stdin.hook_event_name)
  check(case.name .. ": hook/ content", saved:sub(#(name or "") + 2) .. "\n", stdin)
end

-- The hash and the preview, to the character.
local vectors = rex.json.decode(read(CONTRACTS .. "/fixtures/text-vectors.json"))
for i, v in ipairs(vectors) do
  local root, dir = state_with_run()
  hook(root, { run = RUN }, { hook_event_name = "UserPromptSubmit", session_id = "s", prompt = v.text })
  local line = lines(dir)[1] or {}
  check("text vector " .. i, { line.hash, line.bytes, line.preview }, { v.hash, v.bytes, v.preview })
end

-- `queued`: the messages Claude Code still holds when a turn ends, by its transcript.
do
  local function op(what, content) return rex.json.encode{ type = "queue-operation", operation = what, content = content } end
  local function queued(...)
    local root, dir = state_with_run()
    local transcript = root .. "/it's a transcript.jsonl"
    hook(root, { run = RUN }, { hook_event_name = "SessionStart", session_id = "s", source = "startup", transcript_path = transcript })
    if ... then write(transcript, table.concat({ ... }, "\n") .. "\n") end
    hook(root, { run = RUN }, { hook_event_name = "Stop", session_id = "s", last_assistant_message = "Done.", transcript_path = transcript })
    local line = lines(dir)[2] or {}
    check("queued: the rest of the line is there", { line.type, line.preview }, { "turn_ended", "Done." })
    return line.queued
  end
  check("queued: taken into the turn", queued(op("enqueue", "a"), op("remove", "a")), 0)
  check("queued: two held, one taken in", queued(op("enqueue", "a"), op("enqueue", "b"), op("remove", "a"), op("enqueue", "c")), 2)
  check("queued: had a turn of its own", queued(op("enqueue", "a"), op("dequeue")), 0)
  check("queued: an entry quoted in a message is not one", queued(op("enqueue", op("enqueue", "x") .. op("remove", "x"))), 1)
  check("queued: no entry says nothing", queued(rex.json.encode{ type = "user", text = op("enqueue", "x") }), nil)
  check("queued: no transcript says nothing", queued(), nil)

  -- An exit with something in the background leaves entries that nothing takes off,
  -- and a resume goes on in the same file. What a compaction finds is still held.
  local function after(source, ...)
    local root, dir = state_with_run()
    local transcript = root .. "/transcript.jsonl"
    local before = op("enqueue", "<task-notification>") .. "\n" .. op("enqueue", "é 🙂") .. "\n"
    local function start(how) hook(root, { run = RUN }, { hook_event_name = "SessionStart", session_id = "s", source = how, transcript_path = transcript }) end
    start("startup") -- the file isn't there yet
    write(transcript, before)
    start(source)
    write(transcript, before .. table.concat({ ... }, "\n") .. "\n")
    hook(root, { run = RUN }, { hook_event_name = "Stop", session_id = "s", last_assistant_message = "Done.", transcript_path = transcript })
    local all = lines(dir)
    return all[#all].queued
  end
  check("queued: left by an exit, none since", after("resume"), nil)
  check("queued: left by an exit, one taken in since", after("resume", op("enqueue", "a"), op("remove", "a")), 0)
  check("queued: left by an exit, one held since", after("resume", op("enqueue", "a")), 1)
  check("queued: held over a compaction", after("compact", op("remove", "a")), 1)

  -- An adopted run is up already, so no start was seen: its first Stop is the mark.
  do
    local root, dir = state_with_run()
    local transcript, text = root .. "/transcript.jsonl", ""
    local function stop(...)
      text = text .. table.concat({ ... }, "\n") .. "\n"
      write(transcript, text)
      hook(root, { run = RUN }, { hook_event_name = "Stop", session_id = "s", last_assistant_message = "Done.", transcript_path = transcript })
      local all = lines(dir)
      return { #all, all[#all].type, all[#all].queued }
    end
    check("queued: no start seen, nothing said", stop(op("enqueue", "left"), op("enqueue", "held")), { 1, "turn_ended" })
    check("queued: then what was held had its turn", stop(op("dequeue")), { 2, "turn_ended", 0 })
    check("queued: then one held since", stop(op("enqueue", "a")), { 3, "turn_ended", 1 })
  end
end

-- What Claude Code 2.1.357 makes of a long paste, and of its tag in a text: a
-- message is still known by its hash. Through the reducer, as the daemon does it.
do
  local function wrap(text) return '<pasted_content id="88e9">\n' .. text .. '\n</pasted_content id="88e9">' end
  local LONG = "A reviewer approved your work, with a note:\n\n✓ c1: `test/hook`\n"
    .. ("- a line of it, é 🙂\n"):rep(150) .. "\nThen reply in a line."
  -- The run after the hook reported `prompt`, with `sent` as its first message
  -- or as one typed later.
  local function after(prompt, sent, first)
    local root, dir = state_with_run()
    hook(root, { run = RUN }, { hook_event_name = "UserPromptSubmit", session_id = "s", prompt = prompt })
    local t, hash, snap = "2026-12-23T15:57:34Z", store.hash(sent), nil
    local journal = { { type = "created", kind = "session", harness = "claude", cwd = "/", access = "write", keep_tab = "always" },
      { type = "started", block = "block:b", session = "session:s", prompt_hash = first and hash or "0" } }
    if not first then
      journal[3] = { type = "msg_queued", msg = "m-1", hash = hash }
      journal[4] = { type = "msg_typed", msg = "m-1", how = "typed" }
    end
    journal[#journal + 1] = lines(dir)[1]
    for _, l in ipairs(journal) do
      l.t, l.run = t, RUN
      snap = reduce.fold(snap, l)
    end
    return snap
  end
  local function message(name, prompt, sent, want)
    local snap = after(prompt, sent)
    check("pasted: " .. name, { snap.messages[1].status, snap.attended }, { want, want ~= "delivered" })
  end
  message("wrapped", "\n\n" .. wrap(LONG) .. "\n", LONG, "delivered")
  message("wrapped, no blank lines round it", wrap(LONG), LONG, "delivered")
  message("wrapped, CRLF", (wrap(LONG):gsub("\n", "\r\n")), LONG, "delivered")
  message("wrapped, blanks round the text", "\n\n" .. wrap("\n\n  " .. LONG .. "\n\n  ") .. "\n", "\n\n  " .. LONG .. "\n\n  ", "delivered")
  message("text before it", "Look:\n\n\n" .. wrap(LONG) .. "\n", LONG, "typed")
  message("text after it", "\n\n" .. wrap(LONG) .. "\n\n\nand this", LONG, "typed")
  message("another's text in it", "\n\n" .. wrap(LONG .. " No.") .. "\n", LONG, "typed")
  message("two of them", "\n\n" .. wrap(LONG) .. "\n\n\n" .. wrap("more") .. "\n", LONG, "typed")
  message("two of them, sent as one text", wrap("one") .. "\n\n\n" .. wrap("two"),
    'one\n</pasted_content id="88e9">\n\n\n<pasted_content id="88e9">\ntwo', "typed")
  message("the ends differ", (wrap(LONG):gsub('88e9">$', '88ea">')), LONG, "typed")
  message("its tag in the text", 'It says <\\pasted_content id="…">…<\\/pasted_content> there',
    'It says <pasted_content id="…">…</pasted_content> there', "delivered")
  message("a text that is a wrapped one", (wrap("hi"):gsub("<", "<\\")), wrap("hi"), "delivered")
  message("wrapped, its tag in the text", wrap('<\\pasted_content id="1">, <\\PASTED_CONTENT>, <pasted_contents>\n' .. LONG),
    '<pasted_content id="1">, <PASTED_CONTENT>, <pasted_contents>\n' .. LONG, "delivered")

  local snap = after("\n\n" .. wrap(LONG) .. "\n", LONG, true)
  check("pasted: a run's first message", { snap._.first_seen, snap.attended }, { true, false })
  snap = after("\n\n" .. wrap(LONG .. " No.") .. "\n", LONG, true)
  check("pasted: not a run's first message", { snap._.first_seen, snap.attended }, { false, true })
end

-- Seen live and in no fixture (test/l2-live.sh): a question, and the turn that
-- starts by itself when something in the background finishes.
do
  local root, dir = state_with_run()
  hook(root, { run = RUN }, { hook_event_name = "PermissionRequest", session_id = "s", tool_name = "AskUserQuestion",
    tool_input = { questions = { { question = "Tea or coffee?", header = "Drink" } } } })
  hook(root, { run = RUN }, { hook_event_name = "UserPromptSubmit", session_id = "s",
    prompt = "<task-notification>\n<status>completed</status>\n</task-notification>" })
  local got = lines(dir)
  check("a question", strip(got[1]), { type = "waiting", kind = "question", text = "Tea or coffee?", via = "request" })
  check("a background task's turn", strip(got[2]), { type = "working" })
end

-- A turn that an API error ended: the snapshot has the error's name (`error.code`), which is how a
-- usage limit (`rate_limit`) is told from any other. Made by the docs' fields, not recorded.
-- Through the reducer, as the daemon does it.
do
  local function fold(snap, ...)
    for _, l in ipairs{ ... } do
      l.t, l.run = "2026-12-24T09:00:00Z", RUN
      snap = reduce.fold(snap, l)
    end
    return snap
  end
  local function failed(kind, name)
    local root, dir = state_with_run()
    hook(root, { run = RUN }, { hook_event_name = "StopFailure", session_id = "s", error = name, last_assistant_message = "It stopped." })
    local snap = fold(nil, { type = "created", kind = kind, harness = "claude", cwd = "/", access = "write", keep_tab = "always" },
      { type = "started", block = "block:b", session = "session:s", prompt_hash = "0" }, { type = "prompt", hash = "0" }, lines(dir)[1])
    -- Rex says it too, without the name.
    return fold(snap, { type = "status", state = "error", text = "It stopped." })
  end
  local function next_prompt()
    local root, dir = state_with_run()
    hook(root, { run = RUN }, { hook_event_name = "UserPromptSubmit", session_id = "s", prompt = "Go on." })
    return lines(dir)[1]
  end
  for _, kind in ipairs{ "task", "session" } do
    for _, name in ipairs{ "rate_limit", "server_error", "unknown", "a_name_of_a_later_version" } do
      local what = "an error, " .. kind .. ", " .. name
      local snap = failed(kind, name)
      check(what, { snap.state, snap.reason, snap.error.code, snap.error.message, snap.error.final },
        { "failed", "error", name, "It stopped.", true })
      check(what .. ": in state.json", rex.json.decode(store.encode(snap, reduce.FIELDS)).error.code, name)
      snap = fold(snap, next_prompt())
      check(what .. ": the next turn", { snap.state, snap.error }, { "working" })
      snap = fold(failed(kind, name), { type = "resumed", block = "block:c" }, next_prompt())
      check(what .. ": the next turn, resumed", { snap.state, snap.error }, { "working" })
    end
    local snap = failed(kind, nil)
    check("an error, " .. kind .. ", no name", { snap.state, snap.reason, snap.error.code, snap.error.message }, { "failed", "error", nil, "It stopped." })
  end
end

-- ---- 2. which run ------------------------------------------------------------

local BLOCK = "01a28b66-6b69-75b8-9446-d9fa4f341403"
local PROMPT = { hook_event_name = "UserPromptSubmit", session_id = "conv-1", prompt = "hi" }
-- Every command the hook could start, replaced by one that leaves a mark.
local STUBS, MARK = TMP .. "/stubs", TMP .. "/started"
for _, name in ipairs{ "cat", "jq", "shasum", "mv", "mkdir", "rm", "date", "sed" } do
  write(STUBS .. "/" .. name, "#!/bin/sh\necho " .. name .. " >> '" .. MARK .. "'\n")
end
sh('chmod +x "$1"/*', STUBS)
local function started() return sh('[ -e "$1" ] && rm -f "$1" && echo yes', MARK).stdout ~= "" end

do
  local root, dir = state_with_run()
  hook(root, { run = RUN, block = "block:" .. BLOCK }, PROMPT)
  check("by DISPATCH_RUN", #lines(dir), 1)

  root, dir = state_with_run()
  write(root .. "/index/block/" .. BLOCK, RUN .. "\n")
  write(dir .. "/conversation", "conv-1\n")
  hook(root, { block = "block:" .. BLOCK }, PROMPT)
  check("by the pane", #lines(dir), 1)

  root, dir = state_with_run()
  write(root .. "/index/block/" .. BLOCK, RUN .. "\n")
  write(dir .. "/conversation", "conv-other\n")
  local before = files(root)
  hook(root, { block = "block:" .. BLOCK }, PROMPT)
  check("the pane, another conversation: nothing written", files(root), before)
  hook(root, { block = "block:" .. BLOCK },
    { hook_event_name = "SessionStart", session_id = "conv-1", source = "startup" })
  check("a new conversation in the pane: nothing written", files(root), before)
  check("and the run keeps its own", read(dir .. "/conversation"), "conv-other\n")

  root, dir = state_with_run()
  write(root .. "/index/block/" .. BLOCK, RUN .. "\n")
  before = files(root)
  hook(root, { block = "block:" .. BLOCK }, PROMPT)
  check("the pane, no conversation yet: nothing written", files(root), before)

  root = state_with_run()
  before = files(root)
  for name, env in pairs{ ["no run, no pane"] = {}, ["a pane in no index"] = { block = "block:" .. BLOCK },
    ["a run with no folder"] = { run = "1218-0900-none" }, ["a run that is a path"] = { run = "../runs/" .. RUN } } do
    local r = hook(root, env, PROMPT, STUBS)
    check(name .. ": quiet", { r.code, r.stdout, r.stderr }, { 0, "", "" })
    check(name .. ": nothing written", files(root), before)
    check(name .. ": nothing started", started(), false)
  end
  -- `claude -p` started by the run's own agent: the run is not its.
  root = state_with_run()
  before = files(root)
  local r = hook(root, { run = RUN, entry = "sdk-cli" }, PROMPT, STUBS)
  check("claude -p in a run", { r.code, r.stdout, files(root), started() }, { 0, "", before, false })

  sh('PATH=$1; cat', STUBS)
  check("the stand-in commands do leave a mark", started(), true)
end

-- A broken payload must not break a session.
for _, bad in ipairs{ "", "not json", "[]", '"x"', "{}" } do
  local root, dir = state_with_run()
  local r = hook(root, { run = RUN }, bad)
  check("payload " .. bad .. ": quiet", { r.code, r.stdout, r.stderr }, { 0, "", "" })
  check("payload " .. bad .. ": no line", #lines(dir), 0)
end

-- Twenty hooks at once, long lines: every line whole, every payload kept.
do
  local root, dir = state_with_run()
  local long = ("\1"):rep(400) -- six bytes each in JSON
  write(TMP .. "/stdin-many", rex.json.encode{ hook_event_name = "StopFailure", session_id = "s",
    error = "x", last_assistant_message = long })
  sh([[export DISPATCH_STATE="$1" DISPATCH_RUN="$2"
    for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do "$3" < "$4" & done; wait]],
    root, RUN, HOOK, TMP .. "/stdin-many")
  local n = 0
  for l in read(dir .. "/events.jsonl"):gmatch("[^\n]+") do
    local ok, line = pcall(rex.json.decode, l)
    if ok and line.type == "error" and #l > 1800 and #l < 4096 then n = n + 1 end
  end
  check("twenty at once: lines", n, 20)
  check("twenty at once: payloads", sh('ls "$1" | wc -l', dir .. "/hook").stdout:match("%d+"), "20")
end

-- ---- 3. the adapter ----------------------------------------------------------

local function spec(o)
  local s = { run = RUN, kind = "task", harness = "claude", cwd = "/tmp", prompt_file = "prompt.md",
    access = "read-only", keep_tab = "on-failure", owner = "test", report = "none" }
  for k, v in pairs(o or {}) do s[k] = v end
  return s
end
local ENV = { DISPATCH_RUN = RUN, DISPATCH_STATE = os.getenv("DISPATCH_STATE") }
local MODES = { ["read-only"] = "dontAsk", write = "auto", ["write+push"] = "auto" }
local DENY = {
  ["read-only"] = { "Edit", "Write", "NotebookEdit", "Bash(git push *)", "Bash(git -* push)", "Bash(git -* push *)" },
  write = { "Bash(git push *)", "Bash(git -* push)", "Bash(git -* push *)", "Bash(gh pr merge *)" },
}
local function settings(dir) return rex.json.decode(read(dir .. "/claude-settings.json") or "null") end

for access, mode in pairs(MODES) do
  for _, kind in ipairs{ "task", "session" } do
    local _, dir = state_with_run()
    local s = spec{ access = access, kind = kind, model = "haiku", effort = "low" }
    local name = access .. " " .. kind
    local file = dir .. "/claude-settings.json"
    check(name .. ": command", claude.command(s, dir), { env = ENV, argv = { "claude", "--model", "haiku",
      "--effort", "low", "--permission-mode", mode, "--settings", file, "--", "{prompt}" } })
    check(name .. ": resume", claude.resume(s, { conversation = "c1" }, dir, dir .. "/queue/m-1.md"),
      { env = ENV, argv = { "claude", "--resume", "c1", "--model", "haiku", "--effort", "low",
        "--permission-mode", mode, "--settings", file, "--", "{prompt}" } })
    check(name .. ": prepare", { claude.prepare(s, dir) }, {})
    local want = { permissions = { allow = { "Bash(dispatch done *)" }, deny = DENY[access] } }
    if kind == "task" then
      want.preferredNotifChannel = "notifications_disabled"
      want.inputNeededNotifEnabled = false
      want.agentPushNotifEnabled = false
    end
    check(name .. ": settings", settings(dir), want)
  end
end

do
  local _, dir = state_with_run()
  check("no model, no effort", claude.command(spec(), dir).argv, { "claude", "--permission-mode", "dontAsk",
    "--settings", dir .. "/claude-settings.json", "--", "{prompt}" })
  check("resume with nothing to say", claude.resume(spec(), { conversation = "c1" }, dir).argv,
    { "claude", "--resume", "c1", "--permission-mode", "dontAsk", "--settings", dir .. "/claude-settings.json" })
  check("no conversation", { claude.resume(spec(), {}, dir) }, { [2] = "no_conversation" })

  local extra = TMP .. "/extra.json"
  write(extra, '{"hooks":{"Stop":[]},"permissions":{"deny":["WebFetch"]},"agentPushNotifEnabled":true}')
  check("prepare with more", { claude.prepare(spec{ allow = { "docker ps *" },
    extra = { claude = { settings = extra } } }, dir) }, {})
  check("allow patterns", settings(dir).permissions.allow, { "Bash(dispatch done *)", "Bash(docker ps *)" })
  check("extra settings: lists append", settings(dir).permissions.deny,
    { "Edit", "Write", "NotebookEdit", "Bash(git push *)", "Bash(git -* push)", "Bash(git -* push *)", "WebFetch" })
  check("extra settings: values win", settings(dir).agentPushNotifEnabled, true)
  check("extra settings: an empty list stays one", read(dir .. "/claude-settings.json"):find('"Stop":%s*%[%]') ~= nil, true)
  for name, text in pairs{ ["not JSON"] = "{", ["a list"] = "[]" } do
    write(extra, text)
    local ok, why = claude.prepare(spec{ extra = { claude = { settings = extra } } }, dir)
    check("extra settings that are " .. name, { ok, type(why) }, { [2] = "string" })
  end
  local ok, why = claude.prepare(spec{ extra = { claude = { settings = TMP .. "/none.json" } } }, dir)
  check("extra settings that are missing", { ok, type(why) }, { [2] = "string" })
  check("an unknown level", select("#", claude.prepare(spec{ access = "root" }, dir)), 2)
end

check("detect", { claude.detect{ argv0 = "/x/bin/claude", name = "2.1.353" }, claude.detect{ argv0 = "-zsh", name = "zsh" },
  claude.detect(nil) }, { true, false, false })

for _, k in ipairs(claude.exit_keys{}) do -- nothing that could answer a prompt
  check("exit keys", k.key == "ctrl+c" or k.wait ~= nil, true)
end

local AGENTS = HERE .. "/../../agents/test/fixtures/"
check("draft: an empty box", claude.draft(read(AGENTS .. "claude-empty.vt")), "")
check("draft: a draft", claude.draft(read(AGENTS .. "claude-draft.vt")), read(AGENTS .. "claude-draft.expected"))
check("draft: a shell", claude.draft(read(AGENTS .. "shell.vt")), nil)
check("draft: no screen", claude.draft(nil), nil)

local RULE = ("─"):rep(80)
-- A message that is still in the box (as Claude Code 2.1.357 shows it), and only that.
local function box(text) return "⏺ OK\n\n" .. RULE .. "\n❯ " .. text .. "\n" .. RULE .. "\n  ⏵⏵ auto mode on\n" end
local LONG = "one\n" .. ("a line\n"):rep(88) .. "end"
local TALL = ("word "):rep(150) .. "end"
for _, c in ipairs{
  { "a short one", "Reply with\n    exactly: HI", "Reply with\n  exactly: HI", true },
  { "a long one", "[Pasted text #3 +89 lines]", LONG, true },
  { "a long one on one line", "[Pasted text #1]", ("word "):rep(400), true },
  { "a tall box, scrolled", ("word "):rep(60) .. "end", TALL, true },
  { "sent: an empty box", "", "HI", false },
  { "someone's draft", "I was typing", "HI", false },
  { "a draft after it", "HI and", "HI", false },
  { "a draft after a long one", "[Pasted text #3 +89 lines] and", LONG, false },
  { "someone's own paste", "[Pasted text #3 +12 lines]", LONG, false },
  { "a draft like its end", "word end", TALL, false },
} do check("unsent: " .. c[1], claude.unsent(box(c[2]), c[3]), c[4]) end
check("unsent: no box to read", { claude.unsent(read(AGENTS .. "shell.vt"), "HI"), claude.unsent(nil, "HI") }, { false, false })

-- As captured: a space is written as "cursor right", and a long path wraps.
local TRUST = "~ $ claude\n" .. RULE .. "\n\27[1CTrust\27[1Cthis\27[1Cfolder?\r\n\r\n\27[1C\27[1m/tmp/some\27[1Crep\r\n"
  .. "\27[1Co\27[0m\r\n\r\n Files here can run code without asking."
  .. " Learn more\n\n ❯ No, exit\n   Yes,\27[1CI\27[1Ctrust this folder\n\n enter to confirm · esc to cancel\n"
check("trust prompt", { claude.screen_wait(TRUST) }, { "trust", "Trust this folder? /tmp/some repo" })
check("trust prompt: no draft to read", claude.draft(TRUST), nil)
check("no trust prompt", { claude.screen_wait(read(AGENTS .. "claude-empty.vt")) }, {})
check("no trust prompt on no screen", { claude.screen_wait(nil) }, {})

do
  local t = TMP .. "/transcript.jsonl"
  write(t, '{"type":"user","message":{"role":"user","content":"do it"}}\n'
    .. '{"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"Done."}]}}\n')
  check("answer", claude.answer{ transcript = t }, "Done.")
  check("answer: no transcript", claude.answer{}, nil)
  check("answer: file gone", claude.answer{ transcript = TMP .. "/none" }, nil)
end

-- ---- 4. every line against the schema ----------------------------------------

write(TMP .. "/lines.jsonl", table.concat(journals, "\n") .. "\n")
local v = sh([[node -e '
  const fs = require("fs"), [c, file] = process.argv.slice(1);
  const Ajv = require(c + "/../node_modules/ajv/dist/2020.js").default;
  const ok = new Ajv({ strict: false, allErrors: false }).compile(JSON.parse(fs.readFileSync(c + "/journal.schema.json")));
  let n = 0;
  for (const l of fs.readFileSync(file, "utf8").split("\n").filter(Boolean))
    if (ok(JSON.parse(l))) n++; else console.log(l, JSON.stringify(ok.errors));
  console.log("valid " + n);' "$1" "$2"]], CONTRACTS, TMP .. "/lines.jsonl")
check("every line fits journal.schema.json", (v.stdout .. v.stderr), "valid " .. #journals .. "\n")

-- The block for ~/.claude/settings.json names the eight hooks, one way.
do
  local block, events = rex.json.decode(read(HERE .. "/../install/claude-hooks.json")).hooks, {}
  for event, entries in pairs(block) do
    events[#events + 1] = event
    check("install: " .. event, entries, { { hooks = { { type = "command", command = "$HOME/.bin/dispatch-hook" } } } })
  end
  table.sort(events)
  check("install: events", events, { "Interrupt", "Notification", "PermissionRequest", "SessionEnd", "SessionStart",
    "Stop", "StopFailure", "UserPromptSubmit" })
end

sh('rm -rf "$1"', TMP)
