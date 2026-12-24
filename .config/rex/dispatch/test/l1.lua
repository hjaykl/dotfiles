-- reduce.lua against the contracts' fixtures, and store.lua on a scratch state folder.
-- Run by run.lua, which gives it `check` and TEST. The reduce part also runs in a plain luajit.

---@diagnostic disable: undefined-global

local HERE = debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*)/[^/]*$")

-- ---- one of the appenders of the last test (below) runs this same file -----

if rex and rex.args.appender then
  local store = dofile(HERE .. "/../store.lua")
  local a = rex.args
  while not store.exists(a.gate) do rex.sleep(0.01) end
  for i = 1, a.count do
    assert(store.append(a.run_id, { src = "action", type = "note", text = ("x"):rep(a.size), who = a.appender, i = i }))
  end
  return
end

-- In Rex's Lua a pcall that has caught an error breaks closures that assign to an outer local, from
-- then on. The listening script will have caught some, so everything here runs in that condition.
pcall(error, "caught on purpose")

local reduce = dofile(HERE .. "/../reduce.lua")
local store = dofile(HERE .. "/../store.lua") -- needs Rex only when its functions are called
local RUNS = TEST.fixtures .. "/runs/"
local null, strict = TEST.null, TEST.strict

-- What a snapshot is once it has been written to state.json and read back.
local function again(snap) return TEST.decode(store.encode(snap, reduce.FIELDS)) end

-- ---- 1 to 4: the runs ------------------------------------------------------

local names = TEST.json(RUNS .. "index.json")
check("all the run fixtures are here", #names, 46)

for _, name in ipairs(names) do
  local dir = RUNS .. name .. "/"
  local text, lines = TEST.read(dir .. "journal.jsonl"), TEST.lines(dir .. "journal.jsonl")
  local want = strict(TEST.read(dir .. "snapshot.json"))

  -- 1 and 3: line by line, and what is due after each case's line.
  local due = {}
  for _, c in ipairs(TEST.json(dir .. "due.json")) do
    due[c.after] = due[c.after] or {}
    table.insert(due[c.after], c)
  end
  local snap
  for i, line in ipairs(lines) do
    snap = reduce.fold(snap, line)
    for _, s in ipairs{ snap, again(snap) } do
      for _, c in ipairs(due[i] or {}) do
        local got = reduce.due(s, c.now, c.up)
        local what = name .. " due after " .. i .. " at " .. c.now
        check(what .. ", lines", got.lines, c.lines)
        check(what .. ", ops", got.ops, c.ops)
        if got.next and c.next then check(what .. ", next", math.abs(got.next - c.next) < 0.001, true)
        else check(what .. ", next", got.next, c.next) end
      end
    end
  end
  snap.upto = #text
  -- Strictly: null where the contract has null, [] where it has [].
  check(name .. " snapshot", strict(store.encode(snap, reduce.FIELDS)), want)

  -- 2: stopped after any line and carried on from what was saved.
  for cut = 1, #lines - 1 do
    local s
    for i, line in ipairs(lines) do
      s = reduce.fold(s, line)
      if i == cut then s = again(s) end
    end
    s.upto = #text
    check(name .. " carried on after line " .. cut, strict(store.encode(s, reduce.FIELDS)), want)
  end

  -- 4
  local f = io.open(dir .. "result.json", "r")
  if f then
    f:close()
    check(name .. " result", strict(store.encode(reduce.result(snap), reduce.RESULT_FIELDS)), strict(TEST.read(dir .. "result.json")))
  end
end

check("nothing counts before created", reduce.fold(nil, { type = "prompt", t = "2026-12-18T09:00:00Z" }), nil)

-- What a turn left running: `background`, the turn's count until the next one starts.
do
  local function after(snap, ...)
    for _, l in ipairs{ ... } do l.t = "2026-12-24T09:00:00Z"; snap = reduce.fold(snap, l) end
    return snap
  end
  local function session(harness)
    return after(nil, { type = "created", run = "1224-0900-bgr3", kind = "session", harness = harness, cwd = "/", access = "write", keep_tab = "always" },
      { type = "started", block = "block:x", prompt_hash = "0" }, { type = "prompt", hash = "0" })
  end
  local function left(n) return { type = "turn_ended", background = n } end
  check("background: none before a turn has ended", session("claude").background, 0)
  local s = after(session("claude"), left(1))
  check("background: a turn ended with 1 running", { s.state, s.background }, { "idle", 1 })
  s = after(s, { type = "prompt", hash = "1" })
  check("background: the next turn", { s.state, s.background }, { "working", 0 })
  check("background: a resume", after(session("claude"), left(1), { type = "resumed", block = "block:y" }).background, 0)
  s = after(session("claude"), { type = "status", state = "working" }, { type = "prompt", hash = "1" }, left(1))
  check("background: straight on to an accepted message", { s.state, s.background }, { "working", 0 })
  check("background: pi", after(session("pi"), left(0)).background, 0)

  -- Saved before there was one: none until its next turn, and it is read as ever.
  local old = after(session("claude"), left(1))
  old.background = nil
  old = again(old)
  check("background: an old snapshot has none", { old.background, old.state }, { [2] = "idle" })
  check("background: an old snapshot's result", reduce.result(old).turns, 1)
  check("background: an old snapshot is judged as before", reduce.due(old, reduce.epoch("2026-12-24T10:00:00Z")).lines, {})
  check("background: an old snapshot's next turn", after(old, { type = "prompt", hash = "1" }, left(2)).background, 2)
end

-- ---- 5: Rex's records ------------------------------------------------------

for _, pane in ipairs{ "95b3", "1403", "2981", "d7a0" } do
  local case = TEST.json(TEST.fixtures .. "/rex/" .. pane .. ".json")
  local t = "2026-12-18T23:00:00Z"
  local snap = reduce.fold(nil, { t = t, run = "1218-2300-rex1", type = "created", kind = "session", harness = "claude", cwd = "/", access = "write", keep_tab = "always" })
  snap = reduce.fold(snap, { t = t, type = "started", block = case.block, session = "session:x", prompt_hash = "0" })
  check("rex " .. pane .. " has steps", #case.steps > 0, true)
  for _, step in ipairs(case.steps) do
    local line = reduce.from_rex(snap, step.event)
    check("rex " .. pane .. " step " .. step.n, line, step.line)
    if line then line.t = t; snap = reduce.fold(snap, line) end
  end
end
do
  local e = { name = "terminal.program_status_changed", payload = { record = { state = "blocked", msg = "May I?" } } }
  check("the event's full name, and a kind left out", reduce.from_rex({ _ = {} }, e), { type = "status", state = "blocked", kind = "permission", text = "May I?" })
  check("a pane that closed", reduce.from_rex({ _ = {} }, { name = "block_closed" }), { type = "pane_closed" })
end

-- ---- 6: text ---------------------------------------------------------------

local vectors = TEST.json(TEST.fixtures .. "/text-vectors.json")
check("text vectors are here", #vectors, 9)
for i, v in ipairs(vectors) do
  check("norm " .. i, reduce.norm(v.text), v.norm)
  check("preview " .. i, reduce.preview(v.text), v.preview)
  if rex then check("hash " .. i, store.hash(v.text), v.hash) end
end
check("preview counts characters", reduce.preview("é🙂 日本", 4), "é🙂 日")
check("preview may end in a space when more follows", reduce.preview("ab cd", 3), "ab ")
check("preview does not end in a trailing one", reduce.preview("ab \n", 3), "ab")
check("norm of a very long blank run", reduce.norm((" "):rep(1100000) .. "x" .. ("\n"):rep(1100000)), "x")
check("preview of a very long blank run", reduce.preview((" "):rep(1100000) .. "x"), "x")

-- ---- 7: times --------------------------------------------------------------

local function near(name, got, want) check(name, got ~= nil and math.abs(got - want) < 0.0000015, true) end
near("epoch, no fraction", reduce.epoch("2026-12-18T09:00:07Z"), 1797584407)
near("epoch, three digits", reduce.epoch("2026-12-18T09:00:07.250Z"), 1797584407.25)
near("epoch, six digits", reduce.epoch("2026-12-18T09:00:07.625139Z"), 1797584407.625139)
near("epoch, nine digits", reduce.epoch("2026-12-18T09:00:07.625139999Z"), 1797584407.625139)
near("epoch, a leap day", reduce.epoch("2028-02-29T00:00:00Z"), 1835395200)
near("epoch, the day after", reduce.epoch("2028-03-01T00:00:00Z"), 1835481600)
near("epoch, 1970", reduce.epoch("1970-01-01T00:00:00Z"), 0)
check("epoch, not a time", reduce.epoch("yesterday"), nil)

-- ---- the encoder -----------------------------------------------------------

check("encode: text", strict(store.encode("a\"b\\c\n\t\1é🙂<&>")), "a\"b\\c\n\t\1é🙂<&>")
check("encode: one line", store.encode({ a = "x\ny" }):find("\n"), nil)
check("encode: numbers", store.encode({ 1, 1.5, 1797584423.1, 0.1, -3, 1797584423.123456 }), "[1,1.5,1797584423.1,0.1,-3,1797584423.123456]")
check("encode: null and empty list", strict(store.encode({ a = {}, b = {} }, { "n", a = { list = true } })), { a = TEST.empty, b = {}, n = null })

if not rex then return TEST.skip("store.lua's tests and the twenty appenders (they need Rex)") end
if not TEST.scratch then return TEST.skip("store.lua's tests and the twenty appenders (set DISPATCH_STATE to a scratch folder)") end
if TEST.scratch:find("/.local/state/dispatch", 1, true) then error("DISPATCH_STATE is the real state folder") end

-- ---- 8: the store ----------------------------------------------------------

local function sh(script, ...)
  local r, err = rex.exec({ "/bin/sh", "-c", script, "sh", ... }, { timeout = 60 })
  if not (r and r.ok) then error("sh: " .. tostring(err or r.stderr)) end
  return r.stdout
end

check("root", store.root(), TEST.scratch)
check("now", store.now():match("^%d%d%d%d%-%d%d%-%d%dT%d%d:%d%d:%d%dZ$") ~= nil, true)
check("now is now", math.abs(reduce.epoch(store.now()) - os.time()) <= 1, true)
for text, want in pairs{ ["20m"] = 1200, ["90s"] = 90, ["2h"] = 7200, ["1d"] = 86400, ["45"] = 45 } do check("duration " .. text, store.duration(text), want) end
check("duration, a number", store.duration(90), 90)
check("duration none", { store.duration("none") }, {})
check("duration, nonsense", select(2, store.duration("soon")), "bad_args")

-- A run, made and written to.
local function created() return { src = "action", type = "created", kind = "task", harness = "claude", cwd = "/tmp", access = "read-only", keep_tab = "never" } end
local KEY = "job:nightly/2026-12-19T09:00@mini"
local run = assert(store.create({ kind = "task", harness = "claude", cwd = "/tmp", prompt_file = "prompt.md", access = "read-only", keep_tab = "never", owner = "cli", report = "none", key = KEY, allow = {} }))
check("run id", run:match("^%d%d%d%d%-%d%d%d%d%-[a-z0-9]+$") and #run, 14)
local spec = strict(TEST.read(store.path(run, "run.json")))
check("run.json: its id", spec.run, run)
check("run.json: nothing allowed is a list", spec.allow, TEST.empty)
check("run.json: no model is null", spec.model, null)
check("no snapshot before created", store.snapshot(run), nil)
check("no snapshot of no run", store.snapshot("0101-0000-none"), nil)
check("appending to no run", select(2, store.append("0101-0000-none", { type = "note" })), "no_such_run")

local line = store.append(run, created())
check("append fills in run and t", { line.run, line.t ~= nil }, { run, true })
store.append(run, { src = "action", type = "started", block = "block:b1", session = "session:s1", prompt_hash = "00" })
local lines, upto, starts = store.lines(run)
check("two lines", { #lines, lines[1].type, lines[2].type }, { 2, "created", "started" })
check("upto is the file's size", upto, #TEST.read(store.path(run, "events.jsonl")))
check("where they start", { starts[1], #TEST.read(store.path(run, "events.jsonl")):sub(starts[2] + 1) }, { 0, upto - starts[2] })
check("no state.json: the snapshot is right", { store.snapshot(run).state, store.snapshot(run).upto }, { "starting", upto })

-- From an offset, with a line half written.
sh([[printf '%s\n{"type":"prom' '{"t":"2026-12-19T09:00:00Z","type":"harness","conversation":"c1"}' >> "$1"]], store.path(run, "events.jsonl"))
local more, upto2, starts2 = store.lines(run, upto)
check("only the new whole line", { #more, more[1].type, starts2[1] }, { 1, "harness", upto })
check("the half line is left", #TEST.read(store.path(run, "events.jsonl")) - upto2, #'{"type":"prom')
sh([[printf 'pt","t":"2026-12-19T09:00:01Z","hash":"00"}\nnot json\n' >> "$1"]], store.path(run, "events.jsonl"))
more = store.lines(run, upto2)
check("finished, it is read; a line that is not JSON is passed over", { #more, more[1].type }, { 1, "prompt" })

-- With a saved snapshot, then a stale one, then ones that can't be used.
local snap = store.snapshot(run)
check("working", { snap.state, snap.conversation, snap.lines }, { "working", "c1", 4 })
store.save(run, snap)
check("no result.json while it runs", store.exists(store.path(run, "result.json")), false)
check("from state.json", store.snapshot(run), snap)
store.append(run, { src = "hook", type = "turn_ended", answer = "answer.md", preview = "ok" })
store.append(run, { src = "daemon", type = "verdict", to = "done", rule = "settled", seen = 5 })
local ended = store.snapshot(run)
check("state.json is stale: still right", { ended.state, ended.turns, ended.lines }, { "done", 1, 6 })
check("reading wrote nothing", store.read_json(store.path(run, "state.json")).state, "working")
for what, bad in pairs{ ["not JSON"] = "{", ["a later api"] = '{"api":99,"upto":1,"_":{},"messages":[]}', ["more than the journal"] = '{"api":1,"upto":99999999,"_":{},"messages":[]}' } do
  store.write(store.path(run, "state.json"), bad)
  check("state.json is " .. what .. ": from the start", store.snapshot(run), ended)
end
store.save(run, ended)
check("state.json has the nulls and lists", { strict(TEST.read(store.path(run, "state.json"))).messages, strict(TEST.read(store.path(run, "state.json"))).ref }, { TEST.empty, null })
check("result.json", { store.read_json(store.path(run, "result.json")).state, store.read_json(store.path(run, "result.json")).summary }, { "done", "ok" })
check("no .tmp left", sh('ls "$1"', store.dir(run)):find("%.tmp"), nil)

-- Too long a line is cut to fit, in whole characters.
local long = store.append(run, { src = "cli", type = "note", text = ("日"):rep(3000) })
local written = TEST.read(store.path(run, "events.jsonl")):match("([^\n]+)\n$")
check("a long line fits", #written + 1 < 4096 and #written > 2000, true)
check("and is whole", { strict(written).text, #long.text % 3 }, { long.text, 0 })

-- The indexes.
store.set_block("block:b1", run)
check("block index", { store.block_run("block:b1"), store.block_run("b1"), store.block_run("block:nope") }, { run, run })
check("no block", store.block_run(nil), nil)
check("key index, with / and @", store.key_run(KEY), run)
check("another key", store.key_run(KEY .. "x"), nil)
check("what it is called", store.exists(store.root() .. "/index/key/job_nightly_2026-12-19T09_00@mini-" .. store.hash(KEY)), true)
local function keyed(key) return assert(store.create({ kind = "task", harness = "pi", cwd = "/", key = key })) end
local long_key, plain, accents = ("k"):rep(200), keyed("plain.key_1"), keyed("é日🙂")
local long_run = keyed(long_key)
check("a key of 200 characters", { store.key_run(long_key), store.key_run(long_key:sub(1, 199)) }, { long_run })
check("a key that needs no encoding", { store.key_run("plain.key_1"), store.exists(store.root() .. "/index/key/plain.key_1") }, { plain, true })
check("one _ for each character", { store.key_run("é日🙂"), store.exists(store.root() .. "/index/key/___-" .. store.hash("é日🙂")) }, { accents, true })

-- Open runs, oldest first; done; opened again by a line. Ids from other minutes are made up.
local function id_at(seconds, tail) return os.date("%m%d-%H%M-", os.time() - seconds) .. tail end
local day_old, hour_old = assert(store.create({ run = id_at(86400, "zzzz") })), assert(store.create({ run = id_at(3600, "aaaa") }))
check("open, oldest first", store.open(), { day_old, hour_old, run, plain, accents, long_run })
store.done(run)
check("done", store.open(), { day_old, hour_old, plain, accents, long_run })
store.append(run, { src = "action", type = "note", text = "late" })
check("a late line opens it again", #store.open(), 6)
store.done("0101-0000-none") -- no error
check("runs, newest first", { store.runs()[5], store.runs()[6], #store.runs() }, { hour_old, day_old, 6 })
check("runs since", #store.runs({ since = 7200 }), 5)
check("runs limit", #store.runs({ limit = 2 }), 2)
check("a new message id", store.new_msg_id(run):match("^m%-[a-z0-9]+$") and 8, 8)

-- The stream and the heartbeat.
check("no heartbeat", { store.daemon() }, { {}, false })
store.beat({ pid = 1, started = store.now(), restarts = 0 })
local info, alive = store.daemon()
check("heartbeat", { info.pid, info.api, alive }, { 1, 1, true })
store.write_json(store.root() .. "/daemon.json", { pid = 1, beat = "2026-01-01T00:00:00Z" })
check("an old one", select(2, store.daemon()), false)
store.stream(lines[1], 0)
store.stream(lines[2], starts[2])
local stream = TEST.lines(store.root() .. "/events/" .. os.date("!%Y-%m-%d") .. ".jsonl")
check("stream", { #stream, stream[2].at, stream[2].type, lines[2].at }, { 2, starts[2], "started" })

-- Settings. Where they are is read from the environment, so each case is a file put there.
local function env_file(name, text)
  local path = os.getenv(name)
  if text then store.write(path, text) else os.remove(path) end
end
if not (os.getenv("DISPATCH_CONFIG") and os.getenv("DISPATCH_PROFILES")) then
  TEST.skip("config and profiles (set DISPATCH_CONFIG and DISPATCH_PROFILES to scratch paths)")
else
  local home = os.getenv("HOME")
  env_file("DISPATCH_CONFIG")
  local defaults = {
    limits = { active = 8, per_owner = { ["job:*"] = 4 }, per_session = 12 },
    defaults = {
      task = { timeout = "30m", wait_limit = "10m", keep_tab = "on-failure", access = "read-only" },
      session = { keep_tab = "always", access = "write" },
    },
    jobs_session = "jobs", jobs_repo = home .. "/Dev/jobs", app = home .. "/Dev/dispatch", tick = true, keep = {},
  }
  check("no config: all defaults", { store.config() }, { defaults })
  env_file("DISPATCH_CONFIG", [[{"limits":{"active":2,"per_owner":{}},"tick":false,"jobs_session":"a \"null\" one","defaults":{"task":{"timeout":null}}}]])
  local c = store.config()
  check("config: given", { c.limits.active, c.tick, c.jobs_session }, { 2, false, 'a "null" one' })
  check("config: per_owner of one's own", c.limits.per_owner, {})
  check("config: the rest filled in", { c.limits.per_session, c.defaults.task.wait_limit, c.defaults.session.access }, { 12, "10m", "write" })
  check("config: a null timeout is none, not 30m", { c.defaults.task.timeout, store.duration(c.defaults.task.timeout) }, { "none" })
  env_file("DISPATCH_CONFIG", "{ oops")
  local broken, why = store.config()
  check("broken config: defaults, and why", { broken, type(why) }, { defaults, "string" })
  env_file("DISPATCH_CONFIG")

  env_file("DISPATCH_PROFILES")
  local one = { default = "claude", profiles = { claude = { harness = "claude" } } }
  check("no profiles", { store.profiles() }, { one })
  env_file("DISPATCH_PROFILES", [[{"default":"cheap","profiles":{"cheap":{"agent":"pi","model":"m"},"big":{"harness":"claude","effort":"high"}}}]])
  check("agent is harness", store.profiles(), { default = "cheap", profiles = { cheap = { harness = "pi", model = "m" }, big = { harness = "claude", effort = "high" } } })
  env_file("DISPATCH_PROFILES")
end

-- ---- 9: twenty appenders at once -------------------------------------------

-- Ten `rex do` scripts through store.append and ten shells with >>, 200 lines each, all held at a
-- gate until every one is up. `size` is the length of each line's text.
--
-- `printf` is how the shells write. A shell's own printf and echo (sh, bash, zsh, dash) write
-- 1024 bytes at a time, so from a line of 1025 bytes up another writer's line lands in the middle
-- of theirs: measured 2026-12-19, up to half of the lines torn. /usr/bin/printf, jq and
-- `cat <file> >> journal` write a line of up to 4096 bytes at once, and so does store.append.
-- The scripts must talk to the server this test talks to: $REX_SERVER may name another.
local server = assert(rex.call("server.status", {}).listeners[1].endpoint)

local function appenders(size, printf)
  local id = assert(store.create({ kind = "task", harness = "claude", cwd = "/" }))
  store.append(id, created())
  local journal, gate = store.path(id, "events.jsonl"), store.path(id, "gate")
  sh([[
    journal=$1 gate=$2 id=$3 me=$4 server=$5 size=$6 printf=$7
    x=$(printf "%${size}s" | tr ' ' x)
    for n in 1 2 3 4 5 6 7 8 9 10; do
      "${REX_BIN:-rex}" -S "$server" --autostart=false do "$me" appender=$n run_id="$id" gate="$gate" size="$size" count=200 &
      pids="$pids $!"
    done
    for n in 11 12 13 14 15 16 17 18 19 20; do
      ( while [ ! -e "$gate" ]; do sleep 0.01; done
        i=1; while [ $i -le 200 ]; do
          $printf '{"t":"2026-12-19T09:00:00Z","run":"%s","src":"hook","type":"note","text":"%s","who":%d,"i":%d}\n' "$id" "$x" $n $i >> "$journal"
          i=$((i + 1))
        done ) &
      pids="$pids $!"
    done
    sleep 1.5; : > "$gate"
    for p in $pids; do wait $p || exit 1; done
  ]], journal, gate, id, HERE .. "/l1.lua", server, tostring(size), printf)

  local whole, torn, order, last, switches, before = 0, 0, 0, {}, 0, nil
  for text in TEST.read(journal):gmatch("[^\n]+") do
    local l = rex.json.decode(text)
    if type(l) ~= "table" then torn = torn + 1
    elseif l.who then
      if l.run == id and #l.text == size then whole = whole + 1 else torn = torn + 1 end
      if l.i ~= (last[l.who] or 0) + 1 then order = order + 1 end
      if l.who ~= before then switches = switches + 1 end
      last[l.who], before = l.i, l.who
    end
  end
  check("appenders, " .. size .. " bytes: whole, torn, out of order", { whole, torn, order }, { 4000, 0, 0 })
  -- Not a proof unless they really ran at the same time.
  check("appenders, " .. size .. " bytes: they were interleaved (" .. switches .. " switches)", switches > 400, true)
end
appenders(900, "printf") -- lines of about 1 KB
appenders(3950, "/usr/bin/printf") -- lines just under the 4096 limit
