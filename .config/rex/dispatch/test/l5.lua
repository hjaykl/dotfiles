-- The listening script's pass, its beats and its keeper, with stand-ins for Rex
-- and for ops.lua and a clock the test moves. reduce.lua is the real one; the
-- store is a stand-in, so that the lines it writes carry the test's time. Opens
-- and reads no pane, but does start (and end) processes of its own.
--   rex do test/run.lua only=l5

---@diagnostic disable: undefined-global

local CODE = TEST.here .. "/.."
local reduce = dofile(CODE .. "/reduce.lua")
DISPATCH_DAEMON_TEST = true
local D = dofile(CODE .. "/daemon.lua")
DISPATCH_DAEMON_TEST = nil

local tally = { dirs = 0 }

local function sh(script, ...)
  local r = assert(rex.exec({ "/bin/sh", "-c", script, "sh", ... }, { timeout = 60 }))
  return (r.stdout:gsub("%s+$", "")), r
end
local TMP = sh('mktemp -d /tmp/dispatch-l5.XXXXXX')

local function read(path)
  local f = io.open(path, "rb")
  if not f then return nil end
  local s = f:read("*a")
  f:close()
  return s
end
local function write(path, text)
  local f = io.open(path, "wb")
  if not f then
    sh('mkdir -p "$(dirname "$1")"', path)
    f = assert(io.open(path, "wb"))
  end
  f:write(text)
  f:close()
  return true
end
local function lines_of(text)
  local out = {}
  for l in (text or ""):gmatch("[^\n]+") do out[#out + 1] = l end
  return out
end

-- Real processes take a moment; wait for one's effect, not for a fixed time.
local function until_(fn)
  for _ = 1, 50 do
    if fn() then return true end
    rex.sleep(0.1)
  end
  return false
end

local function iso(t) return os.date("!%Y-%m-%dT%H:%M:%SZ", math.floor(t)) end

-- A world: a state folder, a clock, and what Rex and the harness would answer.
local function world(now)
  tally.dirs = tally.dirs + 1
  local w = {
    now = now or 1797584400, root = TMP .. "/" .. tally.dirs, open = {}, calls = {}, log = {}, blocks = {},
    status = {}, gone = {}, shell = {}, screens = {}, config = { tick = false, keep = {}, app = "/nonexistent" },
    draft = false, room = 99, stream = {}, saves = 0, beats = {}, trap = function() end,
  }
  local store = {}
  function store.root() return w.root end
  function store.path(run, name) return w.root .. "/runs/" .. run .. "/" .. name end
  function store.read(p) return read(p) end
  function store.write(p, text)
    local open = p:match("/index/open/([^/]+)$")
    if open then w.open[open] = true end
    return write(p, text)
  end
  function store.exists(p) local f = io.open(p) if f then f:close() end return f ~= nil end
  function store.read_json(p) local t = read(p) return t and rex.json.decode(t) end
  function store.now() return iso(w.now) end
  function store.config() return w.config end
  function store.append(run, line)
    w.trap("append " .. line.type)
    line.t, line.run = line.t or iso(w.now), run
    local path = store.path(run, "events.jsonl")
    write(path, (read(path) or "") .. rex.json.encode(line) .. "\n")
    w.open[run] = true
    w.trap("appended " .. line.type)
    return line
  end
  function store.lines(run, from)
    local lines, starts, at = {}, {}, from
    for l in (read(store.path(run, "events.jsonl")) or ""):sub(from + 1):gmatch("[^\n]*\n") do
      lines[#lines + 1], starts[#starts + 1] = rex.json.decode(l), at
      at = at + #l
    end
    return lines, at, starts
  end
  function store.save(run, snap)
    w.trap("save")
    w.saves = w.saves + 1
    write(store.path(run, "state.json"), rex.json.encode(snap))
    w.trap("saved")
    return true
  end
  function store.stream(line, at)
    w.trap("stream")
    w.stream[#w.stream + 1] = { run = line.run, at = at, type = line.type }
  end
  function store.block_run(block) return w.blocks[block] end
  function store.open()
    local out = {}
    for run in pairs(w.open) do out[#out + 1] = run end
    table.sort(out)
    return out
  end
  function store.lock() w.locks = (w.locks or 0) + 1 return not w.locked end
  function store.unlock() w.locks = w.locks - 1 end
  function store.done(run) w.trap("done") w.open[run] = nil end
  function store.beat(t) w.beats[#w.beats + 1] = t end

  local ops = {}
  local function called(name, run, extra)
    w.trap(name)
    local c = extra or {}
    c.op, c.run = name, run
    w.calls[#w.calls + 1] = c
  end
  function ops.send(run, text, opts)
    local name = opts.carry_on and "carry_on" or "nudge"
    called(name, run)
    check("a " .. name .. " is the reducer's text, marked as one", { text, opts[name] }, { name == "nudge" and reduce.NUDGE or reduce.CARRY_ON, true })
    if w.act then store.append(run, { src = "daemon", type = "msg_queued", msg = "m-nudge0", hash = "00000000000000ff", [name] = true }) end
    return "m-nudge0"
  end
  function ops.deliver(run, msg)
    if w.draft then return "draft" end
    if w.held then return "held" end
    if w.unreadable then return nil, "unreadable", w.unreadable end
    if w.act then store.append(run, { src = "daemon", type = "msg_typed", msg = msg }) end
    called("deliver", run, { msg = msg })
    return "typed"
  end
  function ops.press_enter(run, msg)
    called("press_enter", run, { msg = msg })
    return "pressed"
  end
  function ops.resume(run, opts)
    called("resume", run, { msg = opts.msg })
    if w.resume_fails then return nil, "no_conversation", "none" end
    return {}
  end
  function ops.exit(run, force)
    called("exit", run, { force = force })
    if w.act then store.append(run, { src = "daemon", type = "exit_requested", force = force }) end
    if force and w.act then w.shell["block:" .. run] = true end
    return true
  end
  function ops.close(run)
    called("close", run)
    if w.act then store.append(run, { src = "action", type = "closed" }) end
    return true
  end
  function ops.adapter() w.adapters = (w.adapters or 0) + 1 return { report = w.report, screen_wait = function(vt) if vt:find("trust") then return "trust", "Trust this folder?" end end } end
  function ops.room() return w.room > 0, "active", 0 end
  function ops.launch(run)
    called("launch", run)
    if w.launch_fails then return nil, "no_session", "no such session" end
    w.room = w.room - 1
    store.append(run, { src = "daemon", type = "started", block = "block:" .. run, session = "session:s", prompt_hash = "aaaaaaaaaaaaaaaa" })
    return {}
  end

  local rexapi = {}
  function rexapi.exists(block) return not w.gone[block] end
  function rexapi.at_shell(block) return w.shell[block] == true end
  function rexapi.status(block) return w.status[block] end
  function rexapi.screen(block) return w.screens[block] end
  function rexapi.version() return "test" end

  w.store = store
  function w.daemon()
    return D.new({ store = store, reduce = reduce, ops = ops, rexapi = rexapi, clock = function() return w.now end,
      log = function(t) w.log[#w.log + 1] = t end, up = w.up_since, me = { pid = 1, started = iso(w.now) } })
  end
  function w.journal(run)
    local out = {}
    for _, l in ipairs(lines_of(read(store.path(run, "events.jsonl")))) do out[#out + 1] = rex.json.decode(l) end
    return out
  end
  function w.types(run, from)
    local out = {}
    for i, l in ipairs(w.journal(run)) do if i > (from or 0) then out[#out + 1] = l.type end end
    return table.concat(out, " ")
  end
  function w.add(run, line) return store.append(run, line) end
  function w.create(run, more)
    local l = { src = "action", type = "created", kind = "task", harness = "claude", cwd = "/tmp", access = "read-only", keep_tab = "on-failure", report = "none" }
    for k, v in pairs(more or {}) do l[k] = v end
    write(store.path(run, "run.json"), rex.json.encode(l))
    store.append(run, l)
    w.blocks["block:" .. run] = run
  end
  function w.start(run) store.append(run, { src = "action", type = "started", block = "block:" .. run, session = "session:s", prompt_hash = "aaaaaaaaaaaaaaaa" }) end
  function w.up(run)
    store.append(run, { src = "hook", type = "harness", conversation = "c" })
    store.append(run, { src = "hook", type = "prompt", hash = "aaaaaaaaaaaaaaaa" })
    w.status["block:" .. run] = { state = "working" }
    store.append(run, { src = "rex", type = "status", state = "working" })
  end
  return w
end

local NOTICE = { state = true, msg_delivered = true, note = true }

-- 1. Every fixture: exactly the lines and the ops of due.json.
local fixtures = TEST.fixtures .. "/runs"
local cases = 0
for _, name in ipairs(lines_of(sh('cd "$1" && for d in */; do [ -f "$d/due.json" ] && echo "${d%/}"; done', fixtures))) do
  local journal = lines_of(read(fixtures .. "/" .. name .. "/journal.jsonl"))
  for i, case in ipairs(rex.json.decode(read(fixtures .. "/" .. name .. "/due.json"))) do
    cases = cases + 1
    local w = world(case.now)
    w.up_since = case.up or 0 -- no `up` in a case: listening since long before
    local run, rex_state, block = nil, nil, nil
    for n = 1, case.after do
      local l = rex.json.decode(journal[n])
      run, block = l.run, l.block or block
      if l.type == "status" then rex_state = l.state end
    end
    write(w.store.path(run, "events.jsonl"), table.concat(journal, "\n", 1, case.after) .. "\n")
    w.open[run] = true
    if block and rex_state and rex_state ~= "none" then w.status[block] = { state = rex_state } end
    w.daemon():pass(run)
    local got = {}
    for n, l in ipairs(w.journal(run)) do
      if n > case.after and not NOTICE[l.type] then
        check(name .. " #" .. i .. ": the line is the daemon's", l.src, "daemon")
        l.t, l.run, l.src = nil, nil, nil
        got[#got + 1] = l
      end
    end
    check(name .. " #" .. i .. ": lines", got, case.lines)
    local want = {}
    for _, o in ipairs(case.ops) do want[#want + 1] = { op = o.op, msg = o.msg, force = o.force, run = run } end
    -- Looking at an unconfirmed message is the script's own, not one of due's ops.
    local did = {}
    for _, c in ipairs(w.calls) do if c.op ~= "press_enter" then did[#did + 1] = c end end
    check(name .. " #" .. i .. ": ops", did, want)
    check(name .. " #" .. i .. ": no errors", w.log, {})
  end
end
check("fixtures found", cases > 60, true)

-- 1b. A harness whose adapter reads its files for it; one without is never asked.
do
  local w = world()
  w.create("f1") w.start("f1")
  local told, lines = 0, { { type = "harness", conversation = "c9" }, { type = "prompt", hash = "aaaaaaaaaaaaaaaa" } }
  w.report = function(snap, dir, now)
    check("report is given the run, its folder and the time", { snap.run, dir, now }, { "f1", w.root .. "/runs/f1", w.now })
    return lines, function() told = told + 1; lines = {} end
  end
  local d = w.daemon()
  d:pass("f1")
  check("what it says is written", w.types("f1", 2), "harness prompt state")
  check("as the harness's own word", w.journal("f1")[3].src, "ext")
  check("and then it is told so", told, 1)
  check("the run is at work", d.runs.f1.snap.state, "working")
  d:pass("f1")
  check("nothing new writes nothing", w.types("f1", 5), "")

  local plain = world()
  plain.create("p1") plain.start("p1") plain.up("p1")
  local before = plain.types("p1")
  local p = plain.daemon()
  p:pass("p1") p:pass("p1") p:pass("p1")
  check("without a report: the same lines as before", plain.types("p1"), before .. " state")
  check("and its adapter is looked for once", plain.adapters, 1)
end

-- 1c. A command that waits for the harness to be at rest: no fault, however long it takes.
do
  local w = world()
  w.create("h1") w.start("h1") w.up("h1")
  w.add("h1", { src = "action", type = "msg_queued", msg = "m-000001", hash = "00000000000000aa" })
  w.held, w.act = true, true
  local d = w.daemon()
  d:pass("h1")
  w.now = w.now + 600
  w.add("h1", { src = "ext", type = "working" })
  d:pass("h1")
  check("held: not stuck, and nothing logged", { d.runs.h1.snap.messages[1].status, d.runs.h1.snap.messages[1].stuck, #w.log }, { "queued", nil, 0 })
  w.held = false
  d:pass("h1")
  check("and then typed", d.runs.h1.snap.messages[1].status, "typed")
end

-- 2. Rex's events.
do
  local w = world()
  w.create("r1") w.start("r1")
  local d = w.daemon()
  d:event("terminal.program_status_changed", "block:r1", { record = { state = "working" } })
  local j = w.journal("r1")
  check("an event becomes from_rex's line", { j[3].type, j[3].state, j[3].src }, { "status", "working", "rex" })
  check("and the pass runs at once", w.types("r1", 3), "state")
  d:event("terminal.program_status_changed", "block:r1", { record = { state = "working", msg = "other" } })
  check("the same state again writes nothing", #w.journal("r1"), 4)
  d:event("terminal.program_status_changed", "block:other", { record = { state = "working" } })
  check("a pane that is no run: nothing", { #w.journal("r1"), w.store.exists(w.root .. "/runs/other") }, { 4, false })
  w.blocks["block:old"] = "r1"
  d:event("block_closed", "block:old", {})
  check("a pane the run has left: nothing", #w.journal("r1"), 4)
  d:event("block_closed", "block:r1", {})
  check("its pane closed", w.types("r1", 4), "pane_closed state")
end

-- 3. Asking.
do
  local w = world()
  w.create("r1") w.start("r1") w.up("r1")
  w.status["block:r1"] = { state = "done" } -- changed while no script was listening
  local d = w.daemon()
  d:second()
  check("a missed status is picked up at start", w.journal("r1")[6].state, "done")
  w.create("r2", { kind = "session" }) w.start("r2") w.up("r2")
  w.now = w.now + 1 d:second()
  local n = #w.journal("r2")
  w.gone["block:r2"] = true
  w.now = w.now + 20 d:second()
  check("not asked again before 30 s", #w.journal("r2"), n)
  w.now = w.now + 9 d:second()
  check("gone once is not believed", #w.journal("r2"), n)
  w.now = w.now + 1 d:second()
  check("gone twice is", w.types("r2", n), "pane_closed state")
  check("and the run is", d.store.read_json(w.store.path("r2", "state.json")).state, "gone")
end

-- A harness that went down with its pane: the pane is back, at its shell.
do
  local w = world()
  w.create("r1") w.start("r1") w.up("r1")
  w.status["block:r1"], w.shell["block:r1"] = nil, true
  local d = w.daemon()
  d:second()
  w.now = w.now + 4 d:second()
  check("at the shell for a moment is not gone", w.types("r1"):find("harness_exited"), nil)
  w.now = w.now + 1 d:second()
  check("for five seconds is", w.types("r1"):match("harness_exited") ~= nil, true)
  w.now = w.now + 15 d:second()
  check("not decided yet: the script has only just begun to listen", w.journal("r1")[#w.journal("r1")].to, nil)
  w.now = w.now + 10 d:second()
  check("and the reducer has its say", w.journal("r1")[#w.journal("r1")].to, "gone")
end

-- 4. The trust prompt, with the script replaced while it stands.
do
  local w = world()
  w.create("r1") w.start("r1")
  local d = w.daemon()
  w.screens["block:r1"] = "do you trust this?"
  d:second()
  local l = w.journal("r1")[3]
  check("waiting, off the screen", { l.type, l.src, l.kind, l.via }, { "waiting", "screen", "trust", "screen" })
  w.now = w.now + 1 d:second()
  local n = #w.journal("r1")
  d = w.daemon()
  w.screens["block:r1"] = "$"
  w.now = w.now + 1 d:second()
  l = w.journal("r1")[n + 1]
  check("answered when it is gone", { l.type, l.src }, { "answered", "screen" })
  -- A permission prompt a hook reported is not the screen's to answer.
  w.add("r1", { src = "hook", type = "waiting", kind = "permission", text = "Bash: ls" })
  w.status["block:r1"] = { state = "blocked" }
  w.now = w.now + 1 d:second()
  check("a hook's waiting is left alone", w.types("r1"):match("%S+ %S+$"), "waiting state")
end

-- 5. Queued runs.
do
  local w = world()
  w.create("a1") w.now = w.now + 1 w.create("a2") w.create("a3")
  w.room = 0
  local d = w.daemon()
  w.now = w.now + 60 d:second()
  check("no room: none starts", #w.calls, 0)
  w.room = 1
  w.now = w.now + 1 d:second()
  check("room for one: the oldest", w.calls, { { op = "launch", run = "a1" } })
  w.now = w.now + 1 d:second()
  check("and only one", #w.calls, 1)
  w.room = 5 w.launch_fails = true
  w.now = w.now + 1 d:second() w.now = w.now + 1 d:second()
  check("a launch that fails is not tried each second", #w.calls, 3)
  check("and says so once", w.types("a2"), "created note")
  w.launch_fails = false
  w.now = w.now + 5 d:second()
  check("and is tried again", #w.calls, 5)
  w.create("b1") w.now = w.now + 1 d:second()
  check("a run just created is its action's to start", #w.calls, 5)
  w.create("c1", { queued = true }) w.locked = true w.now = w.now + 1 d:second()
  check("not while another start holds the lock", #w.calls, 5)
  w.locked = false w.now = w.now + 1 d:second()
  check("one put in the queue starts with no wait", #w.calls, 6)
end

-- One that can't start fails, and says why, so its job can go on.
do
  local w = world()
  w.room = 1 w.launch_fails = true
  w.create("a1", { queued = true })
  local d = w.daemon()
  for _ = 1, 60 do w.now = w.now + 1 d:second() end
  check("a start that fails is tried again for a minute", { #w.calls, w.types("a1") }, { 4, "created note" })
  for _ = 1, 60 do w.now = w.now + 1 d:second() end
  check("then the run has failed", { #w.calls, w.types("a1") }, { 5, "created note verdict state" })
  check("with the reason", w.journal("a1")[2].text, "could not start: no_session: no such session")
  check("and is wound up", w.open.a1, nil)
end

-- A task that will not leave: its process is ended, the kept tab stays.
do
  local w = world()
  w.act = true
  w.create("r1", { timeout_s = 60 }) w.start("r1") w.up("r1")
  local d = w.daemon()
  for _ = 1, 90 do w.now = w.now + 1 d:second() end
  check("asked, then made to", w.calls, { { op = "exit", run = "r1" }, { op = "exit", run = "r1", force = true } })
  check("and known to have left", w.types("r1"):match("exit_requested harness_exited") ~= nil, true)
  check("wound up", w.open.r1, nil)
end

-- Drafts and failed ops.
do
  local w = world()
  w.act = true
  w.create("r1", { kind = "session" }) w.start("r1") w.up("r1")
  w.add("r1", { src = "action", type = "msg_queued", msg = "m-000001", hash = "bbbbbbbbbbbbbbbb" })
  w.draft = true
  local d = w.daemon()
  w.now = w.now + 299 d:second()
  check("a draft: nothing typed, nothing said yet", w.types("r1"):find("msg_stuck"), nil)
  w.now = w.now + 1 d:second()
  local stuck = {}
  for _, l in ipairs(w.journal("r1")) do if l.type == "msg_stuck" then stuck = l end end
  check("after 300 s it says why", { stuck.type, stuck.why }, { "msg_stuck", "draft" })
  w.now = w.now + 1 d:second() w.now = w.now + 1 d:second()
  check("once", select(2, w.types("r1"):gsub("msg_stuck", "")), 1)
  -- A pane that can't be read is not a draft, and Rex's reason is kept.
  w.draft, w.unreadable = false, "cannot read pane block:r1: too_large"
  w.now = w.now + 1 d:second() w.now = w.now + 1 d:second()
  for _, l in ipairs(w.journal("r1")) do if l.type == "msg_stuck" then stuck = l end end
  check("unreadable: said as that", { stuck.why, stuck.text }, { "unreadable", "cannot read pane block:r1: too_large" })
  check("unreadable: once", select(2, w.types("r1"):gsub("msg_stuck", "")), 2)
  check("unreadable: in the log", table.concat(w.log, "\n"):find("unreadable: cannot read pane block:r1: too_large", 1, true) ~= nil, true)
  w.unreadable = nil
  -- The box clears in the same second as a permission prompt only Rex knows of.
  w.draft = false
  w.status["block:r1"] = { state = "blocked", kind = "permission", msg = "Bash" }
  w.now = w.now + 1 d:second()
  check("nothing is typed at a prompt", #w.calls, 0)
  w.status["block:r1"] = { state = "working" }
  d:event("terminal.program_status_changed", "block:r1", { record = { state = "working" } })
  check("typed when the prompt is gone", w.calls, { { op = "deliver", run = "r1", msg = "m-000001" } })

  w = world()
  w.resume_fails = true
  w.create("r1", { kind = "session" }) w.start("r1") w.up("r1")
  w.add("r1", { src = "hook", type = "turn_ended" }) w.add("r1", { src = "hook", type = "harness_exited" })
  w.add("r1", { src = "action", type = "msg_queued", msg = "m-000001", hash = "bbbbbbbbbbbbbbbb", resume = true })
  d = w.daemon()
  for _ = 1, 30 do w.now = w.now + 1 d:second() end
  check("a resume that fails backs off", #w.calls, 3)
end

-- Typed and not confirmed: looked at every 5 s, never typed again, and given up on as before.
do
  local function typed(how)
    local w = world()
    w.act = true
    w.create("r1", { kind = "session" }) w.start("r1") w.up("r1")
    w.add("r1", { src = "action", type = "msg_queued", msg = "m-000001", hash = "bbbbbbbbbbbbbbbb" })
    w.add("r1", { src = "daemon", type = "msg_typed", msg = "m-000001", how = how })
    return w, w.daemon()
  end
  local w, d = typed("typed")
  for _ = 1, 4 do w.now = w.now + 1 d:second() end
  check("unconfirmed for 4 s: left alone", #w.calls, 0)
  w.now = w.now + 1 d:second()
  check("for 5 s: Enter, if it is still in the box", w.calls, { { op = "press_enter", run = "r1", msg = "m-000001" } })
  for _ = 1, 4 do w.now = w.now + 1 d:second() end
  check("not each second", #w.calls, 1)
  w.now = w.now + 1 d:second()
  check("again 5 s on", #w.calls, 2)
  w.add("r1", { src = "hook", type = "prompt", hash = "bbbbbbbbbbbbbbbb" })
  for _ = 1, 20 do w.now = w.now + 1 d:second() end
  check("confirmed: no more", #w.calls, 2)
  check("and delivered", w.types("r1"):find("msg_delivered") ~= nil, true)

  w, d = typed("typed")
  for _ = 1, 130 do w.now = w.now + 1 d:second() end
  check("never confirmed: still failed after 120 s", w.types("r1"):find("msg_failed") ~= nil, true)
  local other = {}
  for _, c in ipairs(w.calls) do if c.op ~= "press_enter" then other[#other + 1] = c end end
  check("and never typed again", other, {})

  w, d = typed("typed")
  w.status["block:r1"] = { state = "blocked", kind = "permission", msg = "Bash" }
  for _ = 1, 20 do w.now = w.now + 1 d:second() end
  check("no Enter at a permission prompt", #w.calls, 0)

  w, d = typed("handed")
  for _ = 1, 20 do w.now = w.now + 1 d:second() end
  check("handed over: there is no Enter to press", #w.calls, 0)
end

-- Killed at every step of a run, a fresh script carries on: the message is typed
-- once, the run ends, and the stream misses nothing.
do
  local steps, k = nil, 0
  repeat
    k = k + 1
    local w = world()
    w.act = true
    local n, killed = { 0 }, false
    local hook = { typed = 0 }
    w.create("r1", { report = "expected" }) w.start("r1") w.up("r1")
    w.add("r1", { src = "hook", type = "turn_ended" })
    w.status["block:r1"] = { state = "done" }
    w.add("r1", { src = "rex", type = "status", state = "done" })
    w.add("r1", { src = "action", type = "msg_queued", msg = "m-000001", hash = "bbbbbbbbbbbbbbbb" })
    w.trap = function(what)
      n[1] = n[1] + 1
      if n[1] == k then n.at = what error("killed", 0) end
    end
    local box = { d = w.daemon() }
    local function harness() -- what the harness would report for what was typed
      local trap = w.trap
      w.trap = function() end
      for i = hook.typed + 1, #w.calls do
        local c = w.calls[i]
        if c.op == "deliver" then
          w.add("r1", { src = "hook", type = "prompt", hash = c.msg == "m-000001" and "bbbbbbbbbbbbbbbb" or "00000000000000ff" })
          w.add("r1", { src = "hook", type = "turn_ended" })
          w.status["block:r1"] = { state = "done" }
          w.add("r1", { src = "rex", type = "status", state = "done" })
        elseif c.op == "exit" then
          w.add("r1", { src = "hook", type = "harness_exited" })
        end
      end
      hook.typed = #w.calls
      w.trap = trap
    end
    for _ = 1, 200 do
      w.now = w.now + 1
      if w.open.r1 then
        -- pass, not second: second catches errors, and a kill is not an error.
        if not pcall(box.d.pass, box.d, "r1") then box.d = w.daemon() end
      end
      harness()
    end
    steps = n[1]
    local name = "killed at step " .. k .. " (" .. tostring(n.at) .. ")"
    local typed = {}
    for _, c in ipairs(w.calls) do if c.op == "deliver" then typed[c.msg] = (typed[c.msg] or 0) + 1 end end
    -- Dying between the msg_typed line and the keys leaves it untyped: never twice.
    check(name .. ": typed at most once", (typed["m-000001"] or 0) <= 1 and (typed["m-nudge0"] or 0) <= 1, true)
    if n.at ~= "deliver" and n.at ~= "appended msg_typed" then check(name .. ": typed", typed["m-000001"], 1) end
    check(name .. ": wound up", w.open.r1, nil)
    local state = w.store.read_json(w.store.path("r1", "state.json"))
    check(name .. ": ended", reduce.TERMINAL[state.state], true)
    local seen, text, at = {}, read(w.store.path("r1", "events.jsonl")), 0
    for _, e in ipairs(w.stream) do seen[e.at] = e.type end
    local missed = {}
    for l in text:gmatch("[^\n]*\n") do
      local type_ = rex.json.decode(l).type
      if seen[at] ~= type_ then missed[#missed + 1] = type_ end
      at = at + #l
    end
    check(name .. ": the stream has every line where it is", missed, {})
    check(name .. ": state.json covers the journal", state.upto, #text)
  until k >= steps or k > 200
  check("kill points tried", k > 20 and k <= 200, true)
end

-- 6. The keeper, with a stand-in rex command: `whoami` answers while `up` exists,
-- `do` notes itself and stays.
do
  local dir = TMP .. "/keeper"
  write(dir .. "/up", "")
  write(dir .. "/rex", [[#!/bin/sh
d=$(dirname "$0")
[ "$2" = whoami ] && { [ -e "$d/up" ] && exit 0; exit 4; }
echo $$ >>"$d/scripts"
exec perl -e '$0 = "rex do daemon.lua"; sleep 60'
]])
  sh('chmod +x "$1/rex"', dir)
  local function keep() -- started as init.lua would
    return assert(rex.exec.start({ CODE .. "/keeper.sh" }, { detach = true, stdout = false, stderr = false,
      env = { REX_BIN = dir .. "/rex", DISPATCH_STATE = dir .. "/state" } })).pid
  end
  local function scripts() return lines_of(read(dir .. "/scripts")) end
  local function alive(pid) return sh('kill -0 "$1" 2>/dev/null && echo yes || echo no', tostring(pid)) == "yes" end
  local a, b = keep(), keep()
  rex.sleep(3)
  check("two keepers, one script", #scripts(), 1)
  check("and one keeper", (alive(a) and 1 or 0) + (alive(b) and 1 or 0), 1)
  local first = alive(a) and a or b
  sh('kill -9 "$1"', scripts()[1])
  rex.sleep(3.5)
  check("a script killed is started again after 2 s", #scripts(), 2)
  -- The keeper dies, its script does not.
  sh('kill -9 "$1"', tostring(first))
  local c = keep()
  rex.sleep(3)
  check("a dead keeper's lock is taken over", (read(dir .. "/state/daemon.lock/pid") or ""):match("%d+"), tostring(c))
  check("with a script of its own", #scripts(), 3)
  check("and the orphan ended", alive(scripts()[2]), false)
  sh('rm "$1/up"; kill -9 "$2"', dir, scripts()[3])
  rex.sleep(2.5)
  check("the server gone: the keeper stops", { alive(c), read(dir .. "/state/daemon.lock/pid") }, { false, nil })
  check("and starts nothing", #scripts(), 3)
end

-- 7. Kept programs: real processes, the test's clock.
do
  local w = world()
  local d = w.daemon()
  w.config.keep = { { name = "web", command = { "/bin/sh", "-c", "echo up; exec sleep 60" } } }
  local function pid() return tonumber((read(w.root .. "/keep/web.pid") or ""):match("%d+")) end
  local function look(s) w.now = w.now + s d:second() rex.sleep(0.2) end
  look(0)
  local one = pid()
  check("started", d:running(w.root .. "/keep/web.pid"), one)
  look(30)
  check("left alone while it runs", pid(), one)
  check("in a process group of its own", sh("ps -o pgid= -p " .. one .. " | tr -d ' '"), tostring(one))
  local function ups(n) return until_(function() return #lines_of(read(w.root .. "/keep/web.log")) >= n end) end
  ups(1) sh("kill -9 " .. one) look(30) ups(2)
  local two = pid()
  check("started again within 30 s", two ~= one and d:running(w.root .. "/keep/web.pid"), two)
  d = w.daemon() -- the count is in a file, so a new script knows it
  sh("kill -9 " .. two) look(30) ups(3)
  local three = pid()
  sh("kill -9 " .. three) look(30) look(30) look(30)
  check("not a fourth time in ten minutes", pid(), three)
  local notes = 0
  for _, l in ipairs(w.log) do if l:find("^note:") then notes = notes + 1 end end
  check("one note", notes, 1)
  check("its output is in its log", read(w.root .. "/keep/web.log"), "up\nup\nup\n")
  look(600)
  check("ten minutes later it is tried again", pid() ~= three and d:running(w.root .. "/keep/web.pid"), pid())
  -- The pid file's number belongs to another process now.
  local four = pid()
  write(w.root .. "/keep/web.pid", four .. "\nMon Jan  1 00:00:00 2024\n")
  check("a number alone is not proof", d:running(w.root .. "/keep/web.pid"), nil)
  sh("kill -9 " .. four)

  -- Up, and not answering.
  w = world()
  d = w.daemon()
  local port = tostring(20000 + os.time() % 20000)
  w.config.keep = { { name = "site", command = { "python3", "-m", "http.server", port, "--bind", "127.0.0.1" }, cwd = TMP, health = "http://127.0.0.1:" .. port .. "/" } }
  d:second()
  until_(function() return sh('curl -s -m 1 -o /dev/null -w "%{http_code}" "$1" || true', w.config.keep[1].health) == "200" end)
  local p = d:running(w.root .. "/keep/site.pid")
  w.now = w.now + 30 d:second()
  check("well: left alone", d:running(w.root .. "/keep/site.pid"), p)
  w.config.keep[1].health = "http://127.0.0.1:" .. port .. "/missing"
  w.now = w.now + 30 d:second()
  local q = d:running(w.root .. "/keep/site.pid")
  check("not well: ended and started again", q ~= nil and q ~= p and sh("ps -o pid= -p " .. tostring(p)) == "", true)
  if q then sh("kill -9 " .. q) end
end

-- 8. The tick.
do
  local w = world(1797584430)
  w.config = { tick = true, app = w.root .. "/app", keep = {} }
  write(w.root .. "/app/bin/dispatch", '#!/bin/sh\necho "$1" >>"$0.ran"\n[ -e "$0.slow" ] && exec sleep 30\nexit 0\n')
  sh('chmod +x "$1"', w.root .. "/app/bin/dispatch")
  local function ran() return #lines_of(read(w.root .. "/app/bin/dispatch.ran")) end
  local d = w.daemon()
  for _ = 1, 29 do w.now = w.now + 1 d:tick(w.now) end
  check("not before the minute", ran(), 0)
  w.now = w.now + 1 d:tick(w.now) until_(function() return ran() == 1 end)
  check("at the top of it", read(w.root .. "/app/bin/dispatch.ran"), "tick\n")
  for _ = 1, 59 do w.now = w.now + 1 d:tick(w.now) end
  rex.sleep(0.3)
  check("once", ran(), 1)
  write(w.root .. "/app/bin/dispatch.slow", "")
  w.now = w.now + 1 d:tick(w.now) until_(function() return ran() == 2 end)
  w.now = w.now + 60 d:tick(w.now) rex.sleep(0.5)
  check("not while the last is running", ran(), 2)
  d = w.daemon() d:tick(w.now) w.now = w.now + 60 d:tick(w.now) rex.sleep(0.5)
  check("also when a new script looks", ran(), 2)
  sh("kill -9 " .. (read(w.root .. "/tick.pid") or ""):match("%d+"))
  w.now = w.now + 60 d:tick(w.now) until_(function() return ran() == 3 end)
  check("again when it has ended", ran(), 3)
  sh("kill -9 " .. (read(w.root .. "/tick.pid") or ""):match("%d+"))
  w.config.tick = false w.now = w.now + 60 d:tick(w.now) rex.sleep(0.3)
  check("not when it is turned off", ran(), 3)
end

-- 14. The heartbeat's five seconds.
do
  local w = world()
  local d = w.daemon()
  for _ = 1, 11 do d:second() w.now = w.now + 1 end
  check("a beat every 5 s", #w.beats, 3)
  check("with who it is", { w.beats[1].pid, w.beats[1].api }, { 1, 1 })
end

sh('case "$1" in */dispatch-l5.*) rm -rf -- "${1:?}" ;; esac', TMP)
