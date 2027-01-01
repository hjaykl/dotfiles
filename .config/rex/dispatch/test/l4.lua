-- Tests for rexapi.lua, ops.lua and the actions, on a throwaway Rex server with
-- a stand-in harness. They open and close tabs and move that server's view, so
-- they refuse to run anywhere else.
--
--   test/all.sh <scratch>               every Lua test, a server for each part
--
-- or, to look at the panes afterwards, one server kept running:
--   test/stand-ins/l4.sh serve <scratch>     in a tab of its own
--   test/stand-ins/l4.sh test <scratch> only=l4      (part=start or part=run for half)
--
-- Actions are called with rex.invoke, so they run in the server from the
-- config it loaded (restart it, or reload its config, after a change). The
-- operations only the listening script calls (deliver, exit) are called here
-- directly: this is a script, as daemon.lua is.

---@diagnostic disable: undefined-global

local HERE = debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*)/[^/]*$")
local ops = dofile(HERE .. "/../ops.lua")
local store, reduce, rexapi = ops.store, ops.reduce, ops.rexapi

-- Where to run. DISPATCH_TEST_ADAPTERS is only ever set for tests, and the
-- server's state folder must be this script's, not the real one.
if not os.getenv("DISPATCH_STATE") or not os.getenv("DISPATCH_CONFIG") or not os.getenv("DISPATCH_TEST_ADAPTERS") then
  TEST.skip("l4: needs the throwaway server (test/all.sh)")
  return
end
local info = rex.invoke("dispatch_info", {})
if not info or info.state ~= store.root() then error("l4: this server is not the throwaway one; not running", 0) end

local SCR = store.root():match("^(.*)/[^/]*$")
local HOME = os.getenv("HOME")
local WORK = HOME .. "/work"
local MINE = rex.session_id

local failures = {} -- waits that ran out
local count = check -- run.lua's
local function show(v) return type(v) == "table" and rex.json.encode(v) or tostring(v) end
local function check(name, got, want) return count("l4: " .. name, show(got), show(want)) end
local function act(name, args)
  local r, err = rex.invoke(name, args or {})
  return r or { raised = tostring(err) }
end
local function code(r) return r.error and r.error.code or (r.raised and ("raised: " .. r.raised)) or "no error" end
local function refused(name, action, args, want)
  local r = act(action, args)
  check(name, code(r), want)
  check(name .. ": says why", type(r.error and r.error.message), "string")
  return r
end
local function with(base, more)
  local out = {}
  for k, v in pairs(base) do out[k] = v end
  for k, v in pairs(more or {}) do out[k] = v end
  return out
end
local function start(more) return act("dispatch_start", with({ cwd = WORK, prompt = "hello", harness = "fake" }, more)) end
local function wait_for(what, fn, seconds)
  for _ = 1, (seconds or 8) * 10 do
    local v = fn()
    if v then return v end
    rex.sleep(0.1)
  end
  failures[#failures + 1] = "waited too long for " .. what
  return nil
end
-- The same command n times at once; what they all printed, a line each.
local function sh_many(n, argv)
  local dir = SCR .. "/many"
  rex.exec({ "/bin/sh", "-c", [[rm -rf "$1"; mkdir "$1"; d=$1; n=$2; shift 2
    i=0; while [ $i -lt $n ]; do i=$((i+1)); "$@" | tr -d '\n' >"$d/$i" & done; wait]], "sh", dir, tostring(n), unpack(argv) }, { timeout = 60 })
  return rex.exec({ "/bin/sh", "-c", 'for f in "$1"/*; do cat "$f"; echo; done', "sh", dir }).stdout
end
local function until_state(run, state)
  return wait_for(run .. " to be " .. state, function()
    local s = store.snapshot(run)
    return s and s.state == state and s
  end)
end
local function types(run)
  local out = {}
  for _, l in ipairs(store.lines(run)) do out[#out + 1] = l.type end
  return out
end
local function line(run, kind)
  for _, l in ipairs(store.lines(run)) do if l.type == kind then return l end end
  return {}
end
local function type_into(block, text)
  rex.block.call("com.superlogical.terminal", "write", { session_id = rexapi.session_of(block), block_id = block, data = text })
end
local function active_tab()
  local v = rex.call("session.view", { session_id = MINE })
  for _, w in ipairs(v.windows) do
    if w.window_id == v.active_window_id then return w.window_id, w.focused_block_id end
  end
end
local function label_of(window, session)
  rex.call("session.attach", { session_id = session or MINE })
  local v = rex.call("session.view", { session_id = session or MINE })
  for _, w in ipairs(v and v.windows or {}) do if w.window_id == window then return w.label end end
end
local function config(t)
  t = t or {}
  t.app = SCR .. "/app"
  store.write(os.getenv("DISPATCH_CONFIG"), rex.json.encode(t))
end
-- With times=true, how long each section took.
local clock, times = { at = os.time() }, {}
local function section(name)
  local now = tonumber(rex.exec({ "/usr/bin/perl", "-MTime::HiRes=time", "-e", "print time" }).stdout)
  if clock.name then times[#times + 1] = string.format("%s %.1fs", clock.name, now - clock.at) end
  clock.name, clock.at = name, now
end

local roomy = { limits = { active = 100, per_owner = { ["job:*"] = 100 }, per_session = 100 } }
local opened = {}
local function keep(r) if r.run then opened[#opened + 1] = r.run end return r end

config(roomy)
store.write(os.getenv("DISPATCH_PROFILES"), [[{"default":"plain","profiles":{
  "plain":{"harness":"fake","model":"small","effort":"low"},"board":{"agent":"fake"},"gone":{"harness":"absent"}}}]])
store.write(SCR .. "/p/morning check.md", "line one\nline \"two\" $HOME `date`\t'x'\n")

local part = rex.args.part
local function wanted(name) return not part or part == name end
local _, home_pane = active_tab()

if wanted("start") then -- starting, limits, reading

  -- ---- dispatch_start: what it makes -------------------------------------------
  section("dispatch_start: what it makes")

  local before = active_tab()
  local r = keep(act("dispatch_start", { cwd = "~/work/../work", prompt_file = SCR .. "/p/morning check.md", allow = '["df *"]',
    timeout = "90s", owner = "job:a", ref = "r1", budget = 2, label = "My label" }))
  check("start: state", r.state, "starting")
  check("start: no warning", r.warning, nil)
  check("start: the view did not move", active_tab(), before)
  check("start: tab label", label_of(r.window), "My label")
  check("start: in the caller's session", r.session, MINE)
  check("start: index/block", store.block_run(r.block), r.run)
  check("start: index/open", store.exists(store.root() .. "/index/open/" .. r.run), true)
  local spec = store.read_json(store.path(r.run, "run.json"))
  check("start: spec", { spec.kind, spec.harness, spec.profile, spec.model, spec.effort, spec.cwd, spec.access, spec.keep_tab,
    spec.timeout_s, spec.wait_limit_s, spec.budget_usd, spec.owner, spec.ref, spec.report, spec.prompt_file, spec.allow },
    { "task", "fake", "plain", "small", "low", WORK, "read-only", "on-failure", 90, 600, 2, "job:a", "r1", "none", "prompt.md", { "df *" } })
  until_state(r.run, "idle")
  local t = types(r.run)
  check("start: journal starts created, started", { t[1], t[2] }, { "created", "started" })
  check("start: prompt.md as given", store.read(store.path(r.run, "prompt.md")), "line one\nline \"two\" $HOME `date`\t'x'\n")
  check("start: the harness got it (the shell drops the last newline)", store.read(store.path(r.run, "received/1")),
    "line one\nline \"two\" $HOME `date`\t'x'")
  check("start: confirmed as the first message", store.snapshot(r.run).attended, false)
  check("start: the prompt's text is not on the command line", line(r.run, "started").command:find("line one", 1, true), nil)
  check("start: src", { line(r.run, "created").src, line(r.run, "started").src }, { "action", "action" })
  check("start: trusted the folder first", (store.read(SCR .. "/trusted") or ""):find(WORK, 1, true) ~= nil, true)

  local d = keep(act("dispatch_start", { cwd = WORK, prompt_file = SCR .. "/p/morning check.md" }))
  check("start: default label is the file's name", label_of(d.window), "morning check")
  local ses = keep(start{ kind = "session", profile = "board", harness = "" })
  spec = store.read_json(store.path(ses.run, "run.json"))
  check("start: a session's defaults", { spec.access, spec.keep_tab, spec.timeout_s or "none", spec.harness, spec.label },
    { "write", "always", "none", "fake", "fake" })

  -- Where it opens.
  local new = keep(start{ new_session = "made", label = "in made" })
  check("start: new_session made", new.session, rexapi.find_session("made"))
  check("start: new_session's tab", label_of(new.window, new.session), "in made")
  local again = keep(start{ new_session = "made" })
  check("start: new_session that exists is used", again.session, new.session)
  check("start: session by label", keep(start{ session = "made" }).session, new.session)
  check("start: made's tabs", rexapi.tabs(new.session), 3)
  local split = keep(start{ split = "below", anchor = r.block })
  check("start: a split is in its anchor's tab", split.window, r.window)
  check("start: still not moved", active_tab(), before)
  local focused = keep(start{ focus = true })
  check("start: focus=true moves it", active_tab(), focused.window)
  rexapi.focus(home_pane)

  -- From a file.
  store.write(SCR .. "/p/spec.json", rex.json.encode{ cwd = WORK, prompt_file = "morning check.md", harness = "fake",
    timeout_s = 60, allow = { "ls *" }, label = "from file", kind = "task" })
  local ff = keep(act("dispatch_start", { spec_file = SCR .. "/p/spec.json", label = "mine wins", wait_limit = "none" }))
  spec = ff.run and store.read_json(store.path(ff.run, "run.json")) or {}
  check("start: spec_file", { spec.label, spec.timeout_s, spec.allow, spec.wait_limit_s or "none" }, { "mine wins", 60, { "ls *" }, "none" })

  -- ---- dispatch_start: what it refuses -------------------------------------------
  section("dispatch_start: what it refuses")

  local runs_before = #store.runs{}
  for _, c in ipairs{
    { "no cwd", { cwd = "" } }, { "no prompt", { prompt = "" } },
    { "both prompts", { prompt_file = "/x" } }, { "unreadable prompt_file", { prompt = "", prompt_file = "/no/such" } },
    { "profile and harness", { profile = "plain" } }, { "kind", { kind = "job" } }, { "access", { access = "root" } },
    { "timeout", { timeout = "soon" } }, { "allow not JSON", { allow = "df *" } }, { "allow not a list", { allow = '{"a":1}' } },
    { "extra a list", { extra = "[1]" } }, { "split word", { split = "up" } }, { "ratio", { split = "right", ratio = 2 } },
    { "anchor gone", { split = "right", anchor = "block:01a28e59-0000-7d6d-bd23-351ce961fec8" } },
    { "relative cwd", { cwd = "work" } }, { "session and new_session", { session = "made", new_session = "x" } },
    { "keep_tab", { keep_tab = "maybe" } }, { "report", { report = "yes" } }, { "spec_file missing", { spec_file = "/no/such" } },
    { "budget", { budget = -1 } },
  } do
    refused("bad_args: " .. c[1], "dispatch_start", with({ cwd = WORK, prompt = "hello", harness = "fake" }, c[2]), "bad_args")
  end
  local up = refused("unknown_profile", "dispatch_start", { cwd = WORK, prompt = "x", profile = "nope" }, "unknown_profile")
  check("unknown_profile lists them", up.error.message:find("board, gone, plain", 1, true) ~= nil, true)
  refused("unknown_harness", "dispatch_start", { cwd = WORK, prompt = "x", harness = "nope" }, "unknown_harness")
  refused("unknown_harness: not a path", "dispatch_start", { cwd = WORK, prompt = "x", harness = "../fake" }, "unknown_harness")
  refused("harness_missing", "dispatch_start", { cwd = WORK, prompt = "x", harness = "absent" }, "harness_missing")
  refused("access_unsupported", "dispatch_start", { cwd = WORK, prompt = "x", harness = "fake", access = "write+push" }, "access_unsupported")
  refused("cwd_missing", "dispatch_start", { cwd = "~/nowhere", prompt = "x", harness = "fake" }, "cwd_missing")
  refused("cwd_untrusted", "dispatch_start", { cwd = SCR .. "/outside", prompt = "x", harness = "fake" }, "cwd_untrusted")
  refused("cwd_untrusted: through ..", "dispatch_start", { cwd = WORK .. "/../../outside", prompt = "x", harness = "fake" }, "cwd_untrusted")
  refused("no_session", "dispatch_start", { cwd = WORK, prompt = "x", harness = "fake", session = "nope" }, "no_session")
  check("a refusal leaves no run behind", #store.runs{}, runs_before)
  check("a session may be outside the roots", keep(start{ cwd = SCR .. "/outside", kind = "session" }).state, "starting")

  local rf = refused("rex_failed", "dispatch_start",
    { cwd = WORK, prompt = "x", harness = "fake", new_session = string.rep("x", 200) }, "rex_failed")
  check("rex_failed: the run has ended, not queued", (store.snapshot(rf.error.run or "") or {}).state, "stopped")

  -- ---- key, queue and limits -------------------------------------------------------
  section("key, queue and limits")

  local k1 = keep(start{ key = "job:a@09:00/x" })
  local k2 = start{ key = "job:a@09:00/x", cwd = "/no/such" }
  check("key: the same run", { k2.run, k2.existing, k2.block }, { k1.run, true, k1.block })
  check("key: first is not existing", k1.existing, nil)

  for _, run in ipairs(opened) do until_state(run, "idle") end
  config{ limits = { active = 1, per_owner = {}, per_session = 100 } }
  -- An idle run takes no place; one whose harness is working does.
  check("limit: idle runs take no place", (ops.room{ owner = "cli" }), true)
  local busy = keep(start{ owner = "job:b" })
  store.append(busy.run, { src = "rex", type = "status", state = "working" })
  wait_for("the first turn", function() return line(busy.run, "turn_ended").type end)
  store.append(busy.run, { src = "ext", type = "status", state = "working" })
  -- One whose tab is being opened has its place already; one in the queue has none.
  config{ limits = { active = 2, per_owner = {}, per_session = 100 } }
  for _, queued in ipairs{ false, true } do
    local half = store.create{ kind = "task", harness = "fake", owner = "cli", cwd = WORK }
    store.append(half, { src = "action", type = "created", kind = "task", harness = "fake", cwd = WORK, access = "read-only",
      keep_tab = "never", queued = queued or nil })
    check("limit: a start under way counts, a queued run does not", (ops.room{ owner = "cli" }), queued)
    check("limit: but not against itself", (ops.room{ owner = "cli", run = half }), true)
    store.append(half, { src = "action", type = "stop_requested" })
  end
  config{ limits = { active = 1, per_owner = {}, per_session = 100 } }
  local al = refused("at_limit: active", "dispatch_start", { cwd = WORK, prompt = "x", harness = "fake" }, "at_limit")
  check("at_limit: carries", { al.error.limit, al.error.active }, { "active", 1 })
  local tabs = rexapi.tabs(MINE)
  local q = start{ queue = true, owner = "job:c" }
  check("queue: queued with no tab", { q.state, q.block or "none", rexapi.tabs(MINE) }, { "queued", "none", tabs })
  check("queue: journal", types(q.run), { "created" })
  config{ limits = { active = 50, per_owner = { ["job:*"] = 1 }, per_session = 100 } }
  al = refused("at_limit: per_owner", "dispatch_start", { cwd = WORK, prompt = "x", harness = "fake", owner = "job:z" }, "at_limit")
  check("per_owner: carries", { al.error.limit, al.error.active }, { "per_owner job:*", 1 })
  check("per_owner: another owner is free", (ops.room{ owner = "board" }), true)
  local made = #rexapi.blocks(new.session)
  config{ limits = { active = 50, per_owner = {}, per_session = made } }
  al = refused("at_limit: per_session", "dispatch_start", { cwd = WORK, prompt = "x", harness = "fake", session = "made" }, "at_limit")
  check("per_session: carries", { al.error.limit, al.error.active }, { "per_session", made })
  -- Several at the same moment: the same key, then the last place.
  local function at_once(...)
    local out = sh_many(8, { os.getenv("REX_BIN") or "rex", "-S", os.getenv("REX_SERVER"), "--autostart=false", "do",
      "dispatch_start", "--json", "harness=fake", "prompt=hello", "cwd=" .. WORK, "session=made", ... })
    local runs, fresh, limited = {}, 0, 0
    for l in out:gmatch("[^\n]+") do
      local v = rex.json.decode(l) or {}
      if v.run then runs[v.run] = true if not v.existing then fresh = fresh + 1 keep(v) end end
      if v.error and v.error.code == "at_limit" then limited = limited + 1 end
    end
    local different = 0
    for _ in pairs(runs) do different = different + 1 end
    return { different = different, fresh = fresh, limited = limited }
  end
  config(roomy)
  check("eight starts at once with one key: one run", at_once("key=together"), { different = 1, fresh = 1, limited = 0 })
  config{ limits = { active = 50, per_owner = {}, per_session = #rexapi.blocks(new.session) + 1 } }
  check("eight starts at once for one place: one run", at_once(), { different = 1, fresh = 1, limited = 7 })
  check("and the lock is given back", store.exists(store.root() .. "/start.lock"), false)
  config(roomy)
  local place = ops.launch(q.run) -- what the listening script does when there is room
  check("queue: launched later", { place and store.block_run(place.block), line(q.run, "started").src }, { q.run, "daemon" })
  keep(q)

  -- ---- reading ------------------------------------------------------------------------
  section("reading")

  until_state(r.run, "idle")
  local st = act("dispatch_status", { run = r.run })
  check("status", { st.state, st.api, st.dir, st.turns }, { "idle", 1, store.dir(r.run), 1 })
  refused("status: no_such_run", "dispatch_status", { run = "1218-0900-zzzz" }, "no_such_run")
  refused("status: no run given", "dispatch_status", {}, "no_such_run")
  refused("status: not a path", "dispatch_status", { run = "../runs/" .. r.run }, "no_such_run")
  local list = act("dispatch_list", { owner = "job:*" })
  check("list: by owner", #list.runs, 3)
  check("list: no messages or _", { list.runs[1].messages == nil, list.runs[1]._ == nil, list.runs[1].dir ~= nil }, { true, true, true })
  check("list: state", #act("dispatch_list", { state = "stopped,failed" }).runs, 3)
  check("list: limit", #act("dispatch_list", { limit = 2 }).runs, 2)
  check("list: open", #act("dispatch_list", { state = "open" }).runs, #opened)
  refused("list: bad state", "dispatch_list", { state = "asleep" }, "bad_args")
  refused("list: bad since", "dispatch_list", { since = "yesterday" }, "bad_args")

  -- By pane and by issue. Runs made by hand, some of them days old: an id says when.
  local function pane(n) return string.format("block:00000000-0000-7000-8000-%012d", n) end
  local function by_hand(days, letters, n, owner, ref)
    local at = os.time() - days * 86400
    local run = os.date("%m%d-%H%M-", at) .. letters
    store.create{ run = run, kind = "task", harness = "fake", owner = owner, ref = ref, cwd = WORK }
    store.append(run, { src = "action", type = "created", t = os.date("!%Y-%m-%dT%H:%M:%SZ", at), kind = "task", harness = "fake",
      owner = owner, ref = ref, cwd = WORK, access = "read-only", keep_tab = "never" })
    store.append(run, { src = "action", type = "started", block = pane(n), session = MINE })
    store.set_block(pane(n), run)
    return run
  end
  local function listed(args)
    local out = {}
    for i, s in ipairs(act("dispatch_list", args).runs or { { run = "no answer" } }) do out[i] = s.run end
    return out
  end
  local plain = listed{ limit = 1000 }
  local old = by_hand(3, "aaaa", 1, "team:a", "X-1")
  local older = by_hand(5, "bbbb", 2, "team:b", "X-1")
  local other = by_hand(4, "cccc", 3, "team:a", "X-10")
  check("list: neither filter: a day, as before", listed{ limit = 1000 }, plain)
  check("list: a pane's run, days old", listed{ block = pane(1) }, { old })
  check("list: a pane by its bare id", listed{ block = (pane(1):gsub("^block:", "")) }, { old })
  check("list: since does not apply to a pane", listed{ block = pane(1), since = "1h" }, { old })
  check("list: several panes, newest first, each once", listed{ block = table.concat({ pane(2), pane(1), r.block, pane(1) }, ",") },
    { r.run, old, older })
  check("list: panes and owner", listed{ block = pane(1) .. "," .. pane(2), owner = "team:b" }, { older })
  check("list: panes and state", listed{ block = pane(1) .. "," .. r.block, state = "idle" }, { r.run })
  check("list: panes and limit", listed{ block = pane(2) .. "," .. pane(1), limit = 1 }, { old })
  check("list: panes and ref", listed{ block = pane(1) .. "," .. pane(3), ref = "X-10" }, { other })
  check("list: no pane named, no run", listed{ block = "" }, {})
  check("list: an issue's runs, exact, days old", listed{ ref = "X-1" }, { old, older })
  check("list: an issue and since", listed{ ref = "X-1", since = "4d" }, { old })
  check("list: an issue and owner", listed{ ref = "X-1", owner = "team:b" }, { older })
  check("list: an issue and limit", listed{ ref = "X-1", limit = 1 }, { old })
  check("list: an issue with none", listed{ ref = "X-2" }, {})
  refused("list: an issue and a bad since", "dispatch_list", { ref = "X-1", since = "yesterday" }, "bad_args")
  -- Its run went on in another pane; the old pane's index entry stays.
  store.append(other, { src = "action", type = "resumed", block = pane(4), session = MINE })
  store.set_block(pane(4), other)
  check("list: a pane its run has left", listed{ block = pane(3) .. "," .. pane(4) }, { other })
  check("list: a pane its run has left, alone", listed{ block = pane(3) }, {})
  -- A run's folder moved away: its index entry stays.
  os.rename(store.dir(old), SCR .. "/moved-away")
  check("list: a run's folder gone, a pane with no run", act("dispatch_list", { block = pane(1) .. "," .. pane(9) }), { runs = {} })
  check("list: and the other panes are answered", listed{ block = pane(1) .. "," .. pane(2) }, { older })
  check("list: an issue's run whose folder is gone", listed{ ref = "X-1" }, { older })
  for _, run in ipairs{ old, older, other } do store.done(run) end
  local res = act("dispatch_result", { run = r.run })
  check("result", { res.state, res.turns, res.answer_file, res.dir, res.summary },
    { "idle", 1, store.path(r.run, "answer.md"), store.dir(r.run), "Got it" })
  refused("result: no_such_run", "dispatch_result", { run = "x" }, "no_such_run")

  -- The stream, which the listening script writes: here by hand.
  local today = os.date("!%Y-%m-%d")
  local earlier = os.date("!%Y-%m-%d", os.time() - 2 * 86400)
  check("events: a cursor for now", act("dispatch_events"), { events = {}, next = today .. ":0" })
  store.write(store.root() .. "/events/" .. earlier .. ".jsonl", '{"run":"a","n":1}\n{"run":"b","n":2}\n')
  store.write(store.root() .. "/events/" .. today .. ".jsonl", '{"run":"a","n":3}\n{"run":"b","n"')
  local ev = act("dispatch_events", { since = earlier .. ":0", limit = 1 })
  check("events: limit", { #ev.events, ev.next }, { 1, earlier .. ":18" })
  ev = act("dispatch_events", { since = ev.next })
  check("events: over the days, and not half a line", { #ev.events, ev.events[2].n, ev.next }, { 2, 3, today .. ":18" })
  check("events: by run", #act("dispatch_events", { since = earlier .. ":0", run = "a" }).events, 2)
  check("events: nothing new", act("dispatch_events", { since = ev.next }), { events = {}, next = ev.next })
  refused("events: bad cursor", "dispatch_events", { since = "12" }, "bad_args")

  info = act("dispatch_info")
  local fake
  for _, h in ipairs(info.harnesses) do if h.name == "fake" then fake = h end end
  check("info", { info.api, info.daemon.alive, info.limits.active, fake.installed, fake.tier, info.profiles.exists },
    { 1, false, 100, true, "hooks", true })
end

if wanted("run") then -- messages, reporting, ending, adopting

  -- What this half works on.
  local r = keep(start{ label = "r" })
  local d = keep(start{ label = "d" })
  local e = keep(start{ label = "e" })
  local new = keep(start{ new_session = "made" })
  local split = keep(start{ split = "below", anchor = r.block })
  for _, run in ipairs{ r.run, d.run, e.run, split.run } do until_state(run, "idle") end

  -- ---- messages ----------------------------------------------------------------------------
  section("messages")

  local s1 = act("dispatch_send", { run = r.run, text = "first\nsecond line\n\ttabbed \"q\" é" })
  check("send", { s1.position, s1.alive, s1.state, (s1.msg or ""):match("^m%-%w%w%w%w%w%w$") ~= nil }, { 1, true, "idle", true })
  -- The stand-in makes four spaces of a pasted tab, as Claude Code does.
  check("send: file", store.read(store.path(r.run, "queue/" .. s1.msg .. ".md")), "first\nsecond line\n    tabbed \"q\" é")
  check("send: line", { line(r.run, "msg_queued").msg, line(r.run, "msg_queued").hash },
    { s1.msg, store.hash("first\nsecond line\n    tabbed \"q\" é") })
  do -- pi is handed its messages: nothing is made of their tabs
    local real = ops.adapter
    ops.adapter = function() return { deliver = function() end } end
    local handed = ops.send(d.run, "all:\n\tcc x.c")
    ops.adapter = real
    check("send: tabs kept for one that is handed it", store.read(store.path(d.run, "queue/" .. handed .. ".md")), "all:\n\tcc x.c")
    act("dispatch_cancel", { run = d.run, msg = handed })
  end
  local s2 = act("dispatch_send", { run = r.run, text = "never mind" })
  check("send: position", s2.position, 2)
  check("cancel", act("dispatch_cancel", { run = r.run, msg = s2.msg }), { cancelled = true, status = "cancelled" })
  refused("cancel: no_such_msg", "dispatch_cancel", { run = r.run, msg = "m-zzzzzz" }, "no_such_msg")
  refused("cancel: no_such_run", "dispatch_cancel", { run = "nope", msg = s1.msg }, "no_such_run")
  refused("send: bad_args", "dispatch_send", { run = r.run }, "bad_args")
  refused("send: nothing in it", "dispatch_send", { run = r.run, text = " \n" }, "bad_args")
  refused("send: no_such_run", "dispatch_send", { run = "nope", text = "x" }, "no_such_run")

  -- Delivery, as the listening script does it.
  rexapi.line(split.block, "half a tho") -- Ctrl+U is nothing to the stand-in; Enter sends it
  wait_for("a typed message", function() return store.read(store.path(split.run, "received/2")) end)
  local function type_only(block, text) rex.block.call("com.superlogical.terminal", "write",
    { session_id = rexapi.session_of(block), block_id = block, data = text }) end
  type_only(r.block, "I was typi")
  rex.sleep(0.5)
  check("deliver: a draft", ops.deliver(r.run, s1.msg), "draft")
  check("deliver: nothing typed over a draft", store.exists(store.path(r.run, "received/2")), false)
  check("deliver: still queued", ops.message_of(store.snapshot(r.run), s1.msg).status, "queued")
  type_only(r.block, string.rep("\127", 10))
  rex.sleep(0.5)
  check("deliver: typed", ops.deliver(r.run, s1.msg), "typed")
  wait_for("the message", function() return store.read(store.path(r.run, "received/2")) end)
  check("deliver: exactly the text", store.read(store.path(r.run, "received/2")), "first\nsecond line\n    tabbed \"q\" é")
  rex.sleep(0.5)
  check("deliver: once", store.exists(store.path(r.run, "received/3")), false)
  check("deliver: confirmed", ops.message_of(store.snapshot(r.run), s1.msg).status, "delivered")
  check("deliver: not twice", (ops.deliver(r.run, s1.msg)), nil)
  check("cancel: too late", act("dispatch_cancel", { run = r.run, msg = s1.msg }), { cancelled = false, status = "delivered" })
  local nasty = act("dispatch_send", { run = r.run, text = "a\27[201~\rrm -rf x\r\nb" })
  check("send: what a terminal would act on is dropped", store.read(store.path(r.run, "queue/" .. nasty.msg .. ".md")), "a[201~\nrm -rf x\nb")
  check("deliver: and it is one message", ops.deliver(r.run, nasty.msg), "typed")
  wait_for("the one message", function() return store.read(store.path(r.run, "received/3")) end)
  check("deliver: whole", store.read(store.path(r.run, "received/3")), "a[201~\nrm -rf x\nb")

  -- One that starts with "!" is a message, not a shell command, and known by its hash.
  local bang = act("dispatch_send", { run = r.run, text = "!important: read this" })
  check("deliver: a ! at the start", ops.deliver(r.run, bang.msg), "typed")
  wait_for("the ! message", function() return store.read(store.path(r.run, "received/4")) end)
  rex.sleep(0.5)
  check("deliver: not a shell command", store.read(store.path(r.run, "received/4")), " !important: read this")
  check("deliver: ! confirmed", ops.message_of(store.snapshot(r.run), bang.msg).status, "delivered")

  -- Typed, and its Enter lost: Enter alone is pressed, and only for that text.
  local lost = act("dispatch_send", { run = e.run, text = "its Enter was lost" }).msg
  check("enter: not for one still queued", ops.press_enter(e.run, lost), "not_there")
  store.append(e.run, { src = "daemon", type = "msg_typed", msg = lost, how = "typed" })
  type_only(e.block, "mine, ")
  rex.sleep(0.5)
  check("enter: not for someone's draft", ops.press_enter(e.run, lost), "not_there")
  type_only(e.block, string.rep("\127", 6) .. "its Enter was lost")
  rex.sleep(0.5)
  check("enter: pressed", ops.press_enter(e.run, lost), "pressed")
  wait_for("the message sent late", function() return store.read(store.path(e.run, "received/2")) end)
  check("enter: the text, once", store.read(store.path(e.run, "received/2")), "its Enter was lost")
  rex.sleep(0.5)
  check("enter: confirmed", ops.message_of(store.snapshot(e.run), lost).status, "delivered")
  check("enter: not again", ops.press_enter(e.run, lost), "not_there")
  check("enter: the screen is kept", store.exists(store.path(e.run, "unconfirmed-" .. lost .. ".vt")), true)

  -- The "(from …)" line: none when the caller's pane is not an agent.
  check("send: from a pane with no agent adds nothing",
    store.read(store.path(r.run, "queue/" .. act("dispatch_send", { run = r.run, text = "hi", from = true }).msg .. ".md")), "hi")
  -- A pane that says it is Claude Code, as far as Rex can tell.
  local lead = rexapi.open{ session = MINE, label = "the lead", cwd = WORK,
    input = [[printf '\033]7501;state=working:app=claude-code\033\\'; sleep 600]] }
  wait_for("the stand-in lead", function() return rexapi.agent_in(lead.block) end)
  check("from_line", ops.from_line(lead.block),
    '(from claude in tab "the lead", the lead. Do just this and end your turn with a short summary, which goes back to it)')
  local fm = ops.send(split.run, "do it", { from = lead.block })
  check("send: from", store.read(store.path(split.run, "queue/" .. fm .. ".md")), "do it\n\n" .. ops.from_line(lead.block))
  local fs = ops.resolve{ cwd = WORK, prompt = "do it", harness = "fake", from = true, caller_block = lead.block }
  check("start: from", fs and fs.from, ops.from_line(lead.block))
  rexapi.close(lead.block)

  -- ---- a message with a key -----------------------------------------------------------------
  section("a message with a key")

  local kr = keep(start{ label = "keyed" })
  until_state(kr.run, "idle")
  local function queued(run)
    local out = 0
    for _, l in ipairs(store.lines(run)) do if l.type == "msg_queued" then out = out + 1 end end
    return out
  end
  local function keyed(key, text, run) return act("dispatch_send", { run = run or kr.run, text = text or "approved", key = key }) end
  local function same(name, r, msg, status)
    check("key: " .. name, { r.msg, r.existing, r.note, r.status }, { msg, true, "already sent", status })
  end
  local k1 = keyed("note:1")
  check("key: the first is sent", { k1.existing == nil, k1.note == nil, k1.position, queued(kr.run) }, { true, true, 1, 1 })
  same("again while it waits", keyed("note:1"), k1.msg, "queued")
  check("key: typed", ops.deliver(kr.run, k1.msg), "typed")
  wait_for("the keyed message", function() return ops.message_of(store.snapshot(kr.run), k1.msg).status == "delivered" end)
  same("again once delivered", keyed("note:1"), k1.msg, "delivered")
  same("again with another text", keyed("note:1", "something else"), k1.msg, "delivered")

  local reload = rex.exec({ os.getenv("REX_BIN") or "rex", "-S", os.getenv("REX_SERVER"), "--autostart=false", "config", "reload" }, { timeout = 20 })
  check("key: the config reloads", reload and reload.ok, true)
  same("after a reload", keyed("note:1"), k1.msg, "delivered")

  -- From disk: with the state.json the listening script saves, which has no keys, and with none.
  store.save(kr.run, store.snapshot(kr.run))
  check("key: the saved snapshot has the whole journal", store.read_json(store.path(kr.run, "state.json")).lines, #store.lines(kr.run))
  same("with the record saved and read again", keyed("note:1"), k1.msg, "delivered")
  os.remove(store.path(kr.run, "state.json"))
  same("with only the journal to read", keyed("note:1"), k1.msg, "delivered")
  check("key: one message in all that", { queued(kr.run), store.exists(store.path(kr.run, "received/3")) }, { 1, false })

  local k2 = keyed("note:2")
  check("key: another key goes, with the same text", { k2.existing == nil, k2.msg ~= k1.msg, queued(kr.run) }, { true, true, 2 })
  act("dispatch_cancel", { run = kr.run, msg = k2.msg })
  local k3 = keyed("note:2")
  check("key: one taken back can be sent again", { k3.existing == nil, k3.msg ~= k2.msg }, { true, true })
  same("and that one only once", keyed("note:2"), k3.msg, "queued")
  store.append(kr.run, { src = "daemon", type = "msg_typed", msg = k3.msg, how = "typed" })
  store.append(kr.run, { src = "daemon", type = "msg_failed", msg = k3.msg, why = "unconfirmed" })
  same("one that may have arrived is not sent again", keyed("note:2"), k3.msg, "failed")

  local n1, n2, n3 = keyed(nil), keyed(nil), keyed("")
  check("key: none, or an empty one, sends each time",
    { n1.msg ~= n2.msg, n2.msg ~= n3.msg, n1.existing == nil, n2.existing == nil, n3.existing == nil, queued(kr.run) },
    { true, true, true, true, true, 6 })
  check("key: another run has its own", keyed("note:1", nil, d.run).existing, nil)
  refused("key: too long", "dispatch_send", { run = kr.run, text = "x", key = string.rep("k", 401) }, "bad_args")
  check("key: the longest, of what takes most room", keyed(string.rep("\1", 400)).existing, nil)

  local before = queued(kr.run)
  local many, fresh, ids = sh_many(8, { os.getenv("REX_BIN") or "rex", "-S", os.getenv("REX_SERVER"), "--autostart=false", "do",
    "dispatch_send", "--json", "run=" .. kr.run, "text=at once", "key=together" }), 0, {}
  for l in many:gmatch("[^\n]+") do
    local v = rex.json.decode(l) or {}
    if v.msg and not v.existing then fresh = fresh + 1 end
    ids[v.msg or "none"] = true
  end
  local first = next(ids)
  check("key: eight at once: one message", { fresh, first ~= "none", next(ids, first) == nil, queued(kr.run) - before }, { 1, true, true, 1 })
  check("key: and the lock is given back", store.exists(store.root() .. "/start.lock"), false)

  -- ---- reporting -----------------------------------------------------------------------------
  section("reporting")

  check("report", act("dispatch_report", { run = r.run, status = "ok", summary = "all\nwell " .. string.rep("x", 400) }), { ok = true, run = r.run })
  check("report: one line, cut", { #line(r.run, "report").summary, line(r.run, "report").summary:sub(1, 8) }, { 300, "all well" })
  refused("report: bad_args", "dispatch_report", { run = r.run, status = "fine" }, "bad_args")
  refused("report: no_such_run", "dispatch_report", { run = "nope", status = "ok" }, "no_such_run")
  refused("report: not in a run", "dispatch_report", { status = "ok" }, "no_such_run")
  -- From the run's own pane, with nothing but REX_BLOCK to say which.
  local own = rex.exec({ os.getenv("REX_BIN") or "rex", "-S", os.getenv("REX_SERVER"), "--autostart=false", "do", "-b", split.block,
    "dispatch_report", "status=problem", "summary=no" }, { timeout = 10 })
  check("report: the caller's pane", own.stdout:gsub("%s+$", ""), '{"ok":true,"run":"' .. split.run .. '"}')

  -- ---- stopping, closing, resuming ---------------------------------------------------------------
  section("stopping, closing, resuming")

  check("stop", act("dispatch_stop", { run = r.run, reason = "enough" }), { state = "stopped" })
  local after = types(r.run)
  check("stop: the line came before the exit", (function()
    local stop, exit
    for i, name in ipairs(after) do
      if name == "stop_requested" then stop = i end
      if name == "harness_exited" then exit = i end
    end
    return stop ~= nil and (exit == nil or stop < exit)
  end)(), true)
  wait_for("the harness to leave", function() return store.snapshot(r.run).alive == false end)
  check("stop: Escape was its own key, then /exit", { line(r.run, "note").text, line(r.run, "harness_exited").reason },
    { "escape", "prompt_input_exit" })
  check("stop: reason kept", store.snapshot(r.run).reason, "enough")
  check("stop: the tab stays", rexapi.exists(r.block), true)
  local n = #types(r.run)
  check("stop: again answers the state it is in", act("dispatch_stop", { run = r.run }), { state = "stopped" })
  check("stop: again writes nothing", #types(r.run), n)
  refused("stop: no_such_run", "dispatch_stop", { run = "nope" }, "no_such_run")
  config{ limits = { active = 0 } }
  local q2 = start{ queue = true }
  config(roomy)
  check("stop: a queued run", act("dispatch_stop", { run = q2.run }), { state = "stopped" })
  local hang = keep(start{ prompt = "hang" })
  until_state(hang.run, "idle")
  check("stop: one that will not leave is still stopped", act("dispatch_stop", { run = hang.run, close = true }), { state = "stopped" })
  check("stop: close is on the line", line(hang.run, "stop_requested").close, true)

  -- And one that ignores the keys has its process ended; the tab is kept.
  local deaf = keep(start{ prompt = "hang" })
  until_state(deaf.run, "idle")
  check("exit, force", ops.exit(deaf.run, true), true)
  check("exit, force: the pane is at its shell", rexapi.at_shell(deaf.block), true)
  check("exit, force: line", line(deaf.run, "exit_requested").force, true)

  refused("resume: still_alive", "dispatch_resume", { run = split.run }, "still_alive")
  refused("resume: no_such_run", "dispatch_resume", { run = "nope" }, "no_such_run")
  wait_for("the shell", function() return rexapi.at_shell(r.block) end)
  check("stop: the shell did not get the keys", (rexapi.screen(r.block) or ""):find("no such file", 1, true), nil)
  local rs = act("dispatch_resume", { run = r.run, text = "carry\non" })
  check("resume: in its own pane", { rs.block, rs.state, rs.run }, { r.block, "starting", r.run })
  refused("resume: not twice", "dispatch_resume", { run = r.run }, "still_alive")
  until_state(r.run, "idle")
  local rl = line(r.run, "resumed")
  check("resume: line", { rl.tab_ours == nil, ops.message_of(store.snapshot(r.run), rl.msg).status }, { true, "delivered" })
  check("resume: the harness got it, on the same conversation",
    { store.read(store.path(r.run, "received/5")), rl.command:find("--resume' 'fake-", 1, true) ~= nil }, { "carry\non", true })

  check("close", act("dispatch_close", { run = r.run }), { closed = true })
  wait_for("the tab to close", function() return not rexapi.exists(r.block) end)
  check("close: again", act("dispatch_close", { run = r.run }), { closed = false })
  refused("close: no_such_run", "dispatch_close", { run = "nope" }, "no_such_run")
  refused("open: no_tab", "dispatch_open", { run = r.run }, "no_tab")
  refused("resume: no_session", "dispatch_resume", { run = r.run, session = "nope", text = "x" }, "no_session")
  rs = act("dispatch_resume", { run = r.run, session = "made" })
  check("resume: in a new tab", { rs.session, rs.block ~= r.block, store.block_run(rs.block or "") }, { new.session, true, r.run })
  until_state(r.run, "idle")
  check("resume: the new tab is ours", store.snapshot(r.run).tab_ours, true)

  local quiet = keep(start{ prompt = "quiet" })
  until_state(quiet.run, "idle")
  act("dispatch_stop", { run = quiet.run })
  wait_for("the quiet one to leave", function() return store.snapshot(quiet.run).alive == false end)
  wait_for("its shell", function() return rexapi.at_shell(quiet.block) end)
  refused("resume: no_conversation", "dispatch_resume", { run = quiet.run, text = "x" }, "no_conversation")
  check("resume: a refusal queues nothing", line(quiet.run, "msg_queued").type, nil)
  -- Its harness is uninstalled later.
  store.write(store.path(quiet.run, "conversation"), "c\n")
  local j = store.path(quiet.run, "events.jsonl")
  local journal = store.read(j)
  store.write(j, (journal:gsub('"harness":"fake"', '"harness":"absent"')))
  refused("resume: harness_missing", "dispatch_resume", { run = quiet.run }, "harness_missing")
  store.write(j, journal)

  check("exit", ops.exit(d.run), true)
  check("exit: line", line(d.run, "exit_requested").src, "daemon")
  wait_for("it to leave", function() return store.snapshot(d.run).alive == false end)

  -- A launch that fails later, when the listening script tries it.
  config{ limits = { active = 0 } }
  local q3 = start{ queue = true, model = "broken" }
  config(roomy)
  check("launch: an adapter that fails", { select(2, ops.launch(q3.run)) }, { "bad_args", "the fake adapter was told to fail" })
  check("launch: ends failed(start)", { store.snapshot(q3.run).state, store.snapshot(q3.run).reason }, { "failed", "start" })

  -- ---- adopting and opening ---------------------------------------------------------------------------
  section("adopting and opening")

  local by_hand = rexapi.open{ session = MINE, cwd = WORK, label = "by hand", input = HERE .. "/stand-ins/adapters/fake-harness" }
  wait_for("the one started by hand", function() return (rexapi.foreground(by_hand.block) or {}).argv0 == "fake-harness" end)
  local ad = act("dispatch_adopt", { block = by_hand.block, owner = "lead:x", label = "mine" })
  check("adopt", { ad.existing == nil, store.block_run(by_hand.block) }, { true, ad.run })
  keep(ad)
  local as = store.snapshot(ad.run)
  check("adopt: snapshot", { as.state, as.kind, as.alive, as.tab_ours, as.owner, as.cwd }, { "idle", "session", true, false, "lead:x", WORK })
  check("adopt: again", act("dispatch_adopt", { block = reduce.norm(by_hand.block):gsub("^block:", "") .. "" }), { run = ad.run, existing = true })
  refused("adopt: a shell", "dispatch_adopt", { block = quiet.block }, "no_agent")
  refused("adopt: no such pane", "dispatch_adopt", { block = "block:01a28e59-0000-7d6d-bd23-351ce961fec8" }, "no_agent")
  refused("close: not_ours", "dispatch_close", { run = ad.run }, "not_ours")
  check("close: not_ours leaves it", rexapi.exists(by_hand.block), true)

  check("open: moves the view", { act("dispatch_open", { run = ad.run }), (active_tab()) }, { { focused = true }, by_hand.window })
  refused("open: no_such_run", "dispatch_open", { run = "nope" }, "no_such_run")
  rexapi.focus(home_pane)

  -- ---- a pane with a long history --------------------------------------------------------------------------
  section("a pane with a long history")

  -- Well over 1 MiB of styled scrollback, then the harness: more than Rex gives in one reply.
  local lib = dofile(HERE .. "/../../agents/lib.lua")
  local FILL = [[perl -e 'print "\e[38;2;",$_%255,";100;50mrow $_ \e[1m\xc3\xa9\xe2\x94\x80\e[0m \e[48;5;",$_%200,"mstyled \xe6\x97\xa5 ",("\e[3",$_%8,"mab")x20,"\e[0m\n" for 1..15000'; ]]
  local long = rexapi.open{ session = MINE, cwd = WORK, label = "long", input = FILL .. HERE .. "/stand-ins/adapters/fake-harness" }
  wait_for("the one with a long history", function()
    return (rexapi.foreground(long.block) or {}).argv0 == "fake-harness" and (rexapi.screen(long.block) or ""):find("0 received", 1, true)
  end, 30)
  local function whole(block)
    return rex.block.call(lib.TERMINAL, "format", { session_id = MINE, block_id = block, format = "vt" })
  end
  local all, too_large = whole(long.block)
  check("long: Rex won't give it whole", { all == nil, tostring(too_large):find("too_large", 1, true) ~= nil }, { true, true })
  local size = rex.block.call(lib.TERMINAL, "format", { session_id = MINE, block_id = long.block, format = "vt", max_bytes = 1 }).total
  check("long: well over 1 MiB", size > 1.5 * 1024 * 1024, true)

  -- Wherever the cut falls, what is read starts at a line and holds no broken character.
  local bytes, broken = lib.SCREEN_BYTES, {}
  for more = 0, 260 do -- more than a line
    lib.SCREEN_BYTES = 20000 + more
    local vt, why = lib.screen(MINE, long.block)
    if not vt or vt:find("\239\191\189", 1, true) or not lib.visible_text(vt):match("^row %d+ é─ styled 日 [ab]+\r?\n") then
      broken[#broken + 1] = more .. ": " .. tostring(why or vt:sub(1, 60))
    end
  end
  lib.SCREEN_BYTES = bytes
  check("long: a cut anywhere does no harm", broken[1], nil)

  local lad = act("dispatch_adopt", { block = long.block, owner = "lead:x", label = "long" })
  keep(lad)
  local lm = act("dispatch_send", { run = lad.run, text = "to the one with a long history" }).msg
  type_into(long.block, "half a thought")
  rex.sleep(0.5)
  check("long: a draft is seen", { lib.draft(MINE, long.block, "claude"), (ops.deliver(lad.run, lm)) }, { "halfathought", "draft" })
  type_into(long.block, string.rep("\127", 14))
  rex.sleep(0.5)
  check("long: an empty box", lib.draft(MINE, long.block, "claude"), "")

  -- A box taller than the screen: its top rule is in the scrollback, the draft is still one.
  local tall = {}
  for i = 1, 120 do tall[i] = "line " .. i end
  type_into(long.block, "\27[200~" .. table.concat(tall, "\n") .. "\27[201~")
  rex.sleep(0.5)
  local seen = lib.draft(MINE, long.block, "claude") or ""
  check("long: a box taller than the screen", { #seen > 0, seen:sub(-7) }, { true, "line120" })
  type_into(long.block, string.rep("\127", #table.concat(tall, "\n")))
  rex.sleep(0.5)

  -- A pane Rex won't give: the call as it was, which really fails here.
  local call = rex.block.call
  rex.block.call = function(interface, method, args)
    if method == "format" then args.max_bytes = nil end
    return call(interface, method, args)
  end
  local vt, unread = lib.screen(MINE, long.block)
  local draft, undrafted = lib.draft(MINE, long.block, "claude")
  local how, why, message = ops.deliver(lad.run, lm)
  local detect = lib.detect_agent
  lib.detect_agent = function() return "claude" end
  local sent, unsent = lib.send(MINE, long.block, "blind", 1)
  rex.block.call = call
  check("unreadable: no screen, and Rex's reason", { vt == nil, unread }, { true, "control response exceeds 1048576 bytes (status=413 code=too_large)" })
  check("unreadable: not an empty box", { draft == nil, undrafted }, { true, unread })
  check("unreadable: not delivered, and not a draft", { how == nil, why, message }, { true, "unreadable", "cannot read pane " .. long.block .. ": " .. unread })
  check("unreadable: agent_send says so", { sent == nil, unsent },
    { true, "Could not read the agent's pane for its prompt, so nothing was sent (tried for 1s): " .. unread })
  check("unreadable: nothing was typed", lib.draft(MINE, long.block, "claude"), "")

  check("long: delivered", ops.deliver(lad.run, lm), "typed")
  wait_for("the message in the long one", function() return (rexapi.screen(long.block) or ""):find("1 received", 1, true) end)
  check("long: agent_send delivers", lib.send(MINE, long.block, "and another", 5), true)
  wait_for("the second in the long one", function() return (rexapi.screen(long.block) or ""):find("2 received", 1, true) end)
  lib.detect_agent = detect
  check("long: its last lines", { lib.last_answer(MINE, long.block) }, { (lib.last_answer(MINE, long.block)), "screen" })
  check("long: with the box in them", (lib.last_answer(MINE, long.block)):find("2 received", 1, true) ~= nil, true)

  -- ---- a message to a pane that has closed -----------------------------------------------------------------
  section("a message to a pane that has closed")

  local shut = rexapi.open{ session = MINE, cwd = WORK, label = "shut" }
  rexapi.close(shut.block)
  wait_for("the pane to close", function() return not rexapi.exists(shut.block) end)
  local not_found = "block not found: " .. shut.block .. " (status=404 code=not_found)"
  local gone = { true, "The agent's pane is gone, so nothing was sent: " .. not_found, true }
  local function send_shut(session)
    local t0 = os.time()
    local ok, err = lib.send(session or MINE, shut.block, "anyone there?", 30)
    return { ok == nil, err, os.time() - t0 < 5 }
  end
  check("closed: agent_send fails at once", send_shut(), gone)
  check("closed: a draft says so, without the call's number", { lib.draft(MINE, shut.block) == nil, (select(2, lib.draft(MINE, shut.block))) }, { true, not_found })
  local no_session = send_shut("session:00000000-0000-7000-8000-000000000000")
  check("closed: its session went with it", { no_session[1], no_session[2]:find("^The agent's pane is gone") ~= nil, no_session[3] }, { true, true, true })
  -- Closed while the message waited: the agent was known by then.
  lib.detect_agent = function() return "claude" end
  check("closed: a Claude Code that was waited for", send_shut(), gone)
  lib.detect_agent = function() return "pi" end
  local flag = lib.DRAFT_DIR .. "/" .. lib.uuid(shut.block)
  rex.exec({ "/bin/mkdir", "-p", lib.DRAFT_DIR })
  lib.write_file(flag, "")
  check("closed: a pi that left a draft", send_shut(), gone)
  os.remove(flag)
  lib.detect_agent = detect

  -- ---- the palette: with no app connected, nobody can be asked ---------------------------------------------
  section("the palette: with no app connected, nobody can be asked")

  check("runs: returns with nobody to ask", (select(2, rex.invoke("dispatch_runs", {}))), nil)
  local _, jobs_err = rex.invoke("dispatch_jobs", {})
  check("jobs: asked the app for its jobs", tostring(jobs_err):find("dispatch", 1, true) == nil, true)
end

-- ---- only rexapi talks to Rex --------------------------------------------------------------------------------
section("only rexapi talks to Rex")

local grep = rex.exec({ "/usr/bin/grep", "-nE", "^[^-]*rex\\.(call|block|layout|session)[.({]", HERE .. "/../init.lua", HERE .. "/../ops.lua" })
check("only rexapi calls Rex", grep.stdout, "")

-- Tidy up: every tab these tests opened.
for _, run in ipairs(opened) do
  local s = store.snapshot(run)
  if s.block and rexapi.exists(s.block) then rexapi.close(s.block) end
end

check("nothing was waited for too long", table.concat(failures, "; "), "")
section("end")
if rex.args.times then print(table.concat(times, "\n")) end
