-- The dispatcher's actions: its whole API, for the `dispatch` command, the
-- board, a lead agent and you. The arguments, answers and error codes are
-- fixed in ~/Dev/dispatch/contracts/actions.json.
--
--   rex do dispatch_start cwd=~/lab prompt_file=/tmp/p.md --json
--
-- Thin on purpose: an action reads its arguments, calls ops.lua or the store,
-- and shapes the answer. None waits for an agent. Anything that takes time is
-- the listening script's (daemon.lua).
--
-- A problem is an answer, { error = { code, message, … } }, never a raised
-- error: `rex do` prints it and exits 0. A Lua error here is a bug.
--
-- In an answer a field that would be null is left out, and an empty list
-- prints as {} (rex.json has no null and no empty list).
--
-- Try a change without loading it:
--   rex do ~/.config/rex/dispatch/init.lua --action dispatch_info --json
-- Tests: see test/l4.lua.

---@diagnostic disable: undefined-global

local HERE = debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*)/[^/]*$")
local ops = dofile(HERE .. "/ops.lua")
local store, reduce, rexapi = ops.store, ops.reduce, ops.rexapi
ops.src = "action"

local API = 1
local HOME = os.getenv("HOME") or ""

local function problem(code, message, extra)
  local e = { code = code, message = message }
  for k, v in pairs(extra or {}) do e[k] = v end
  return { error = e }
end

-- The text of a `text` or `text_file` argument; nil when neither was given.
-- With a second value: the problem.
local function text_of(args)
  if args.text and args.text_file then return nil, problem("bad_args", "give text or text_file, not both") end
  if not args.text_file then return args.text end
  local path = args.text_file:gsub("^~", HOME, 1)
  local text = store.read(path)
  if not text then return nil, problem("bad_args", "text_file: cannot read " .. path) end
  return text
end

-- A copy of a snapshot with the run's folder, and without what an answer leaves out.
local function shown(snap, without)
  local out = { dir = store.dir(snap.run) }
  for k, v in pairs(snap) do
    if not (without and without[k]) then out[k] = v end
  end
  return out
end

local function action(name, title, description, args, run)
  rex.action{ name = name, title = title, description = description, category = "Dispatch", args = args, run = run }
end

-- ---- starting --------------------------------------------------------------

action("dispatch_start", "Dispatch: Start a Run",
  "Start a run: make its folder, open its tab, type the harness's command. Never waits for the agent.",
  {
    cwd = "string?", prompt = "string?", prompt_file = "string?", profile = "string?", harness = "string?",
    model = "string?", effort = "string?", kind = "string?", label = "string?", session = "string?",
    new_session = "string?", split = "string?", anchor = "string?", ratio = "number?", focus = "boolean?",
    access = "string?", allow = "string?", timeout = "string?", wait_limit = "string?", budget = "number?",
    keep_tab = "string?", owner = "string?", ref = "string?", from = "boolean?", key = "string?",
    queue = "boolean?", report = "string?", extra = "string?", spec_file = "string?",
  },
  function(ctx, args)
    local a = { caller_session = ctx.session_id, caller_block = ctx.block_id }
    for k, v in pairs(args) do a[k] = v end
    local answer, code, message, extra = ops.start(a)
    return answer or problem(code, message, extra)
  end)

action("dispatch_adopt", "Dispatch: Adopt an Agent",
  "Make a run of an agent that was started by hand. Its tab is never closed by the dispatcher.",
  { block = "string?", kind = "string?", owner = "string?", ref = "string?", label = "string?" },
  function(ctx, args)
    local a = {}
    for k, v in pairs(args) do a[k] = v end
    -- From the palette there is no argument: the pane you are in.
    if not a.block and ctx.origin == "palette" then a.block = ctx.block_id end
    if not a.block or a.block == "" then return problem("bad_args", "block is needed") end
    local run, existing, message = ops.adopt(a)
    if not run then return problem(existing, message) end
    return { run = run, existing = existing or nil }
  end)

-- ---- reading ---------------------------------------------------------------

action("dispatch_status", "Dispatch: Status of a Run",
  "A run's snapshot, computed from its journal.",
  { run = "string?" },
  function(_, args)
    local snap, code, message = ops.snapshot(args.run)
    if not snap then return problem(code, message) end
    return shown(snap)
  end)

local STATES = { queued = true, starting = true, working = true, waiting = true, idle = true,
  done = true, failed = true, stopped = true, gone = true }

-- The runs in these panes (ids with commas), newest first, from the index: no walk through every run.
-- Left out: a pane with no run, one whose run's folder is gone, and one its run has moved on from.
local function runs_in(blocks)
  local found, seen = {}, {}
  for block in blocks:gmatch("[^,%s]+") do
    block = "block:" .. block:gsub("^block:", "")
    local run = store.block_run(block)
    local snap = run and not seen[run] and store.snapshot(run)
    if snap and snap.block == block then
      seen[run] = true
      found[#found + 1] = snap
    end
  end
  table.sort(found, function(a, b)
    if a.created ~= b.created then return a.created > b.created end
    return a.run > b.run
  end)
  for i, snap in ipairs(found) do found[i] = snap.run end
  return found
end

action("dispatch_list", "Dispatch: List Runs",
  "Runs, newest first. state= takes several with commas, and active or open; block= takes panes, ref= is exact, both at any age.",
  { state = "string?", owner = "string?", since = "string?", limit = "number?", block = "string?", ref = "string?" },
  function(_, args)
    local wanted
    for word in (args.state or ""):gmatch("[^,%s]+") do
      wanted = wanted or {}
      if word ~= "active" and word ~= "open" and not STATES[word] then
        return problem("bad_args", "no state called " .. word .. "; they are queued, starting, working, waiting, idle, done, failed, stopped, gone, and active or open")
      end
      for state in pairs(STATES) do
        if word == state or (word == "active" and ops.ACTIVE[state]) or (word == "open" and not reduce.TERMINAL[state]) then
          wanted[state] = true
        end
      end
    end
    local since
    if args.since ~= "none" and (args.since or not args.ref) then
      since = store.duration(args.since or "1d")
      if not since then return problem("bad_args", "since must be like 90s, 20m, 2h, 1d or a number of seconds") end
    end
    local limit = tonumber(args.limit or 50)
    if not limit or limit < 1 then return problem("bad_args", "limit must be a number, 1 or more") end
    local runs = {}
    for _, run in ipairs(args.block and runs_in(args.block) or store.runs{ since = since }) do
      if #runs >= limit then break end
      local snap = store.snapshot(run)
      if snap and (not wanted or wanted[snap.state]) and (not args.owner or ops.matches(args.owner, snap.owner))
        and (not args.ref or snap.ref == args.ref) then
        runs[#runs + 1] = shown(snap, { messages = true, _ = true })
      end
    end
    return { runs = runs }
  end)

action("dispatch_result", "Dispatch: Result of a Run",
  "How a run went: state, outcome, summary, where its final answer is, turns, cost.",
  { run = "string?" },
  function(_, args)
    local snap, code, message = ops.snapshot(args.run)
    if not snap then return problem(code, message) end
    local r = reduce.result(snap)
    r.dir = store.dir(snap.run)
    if r.answer_file then r.answer_file = store.path(snap.run, r.answer_file) end
    return r
  end)

-- ---- the stream ------------------------------------------------------------

local function stream_file(day) return store.root() .. "/events/" .. day .. ".jsonl" end
local function today() return os.date("!%Y-%m-%d") end
local function next_day(day)
  return os.date("!%Y-%m-%d", reduce.epoch(day .. "T00:00:00Z") + 86400)
end

action("dispatch_events", "Dispatch: Events",
  "The stream of every run's lines, from a cursor. Without one: no events, and the cursor for now.",
  { since = "string?", run = "string?", limit = "number?" },
  function(_, args)
    local limit = tonumber(args.limit or 200)
    if not limit or limit < 1 then return problem("bad_args", "limit must be a number, 1 or more") end
    if not args.since or args.since == "" then
      local f = io.open(stream_file(today()), "rb")
      local size = f and f:seek("end") or 0
      if f then f:close() end
      return { events = {}, next = today() .. ":" .. string.format("%d", size) }
    end
    local day, at = args.since:match("^(%d%d%d%d%-%d%d%-%d%d):(%d+)$")
    if not day then return problem("bad_args", "since is a cursor from an earlier answer's `next`: <day>:<bytes>") end
    at = tonumber(at)
    local events = {}
    while true do
      local f = io.open(stream_file(day), "rb")
      if f then
        f:seek("set", at)
        for line in f:lines() do
          -- A last line with no newline yet is left for the next call.
          local stop = at + #line + 1
          if f:seek("cur") < stop then break end
          if #events >= limit then break end
          at = stop
          local e = rex.json.decode(line)
          if e and (not args.run or e.run == args.run) then events[#events + 1] = e end
        end
        f:close()
      end
      -- A day that is over has nothing more to come.
      if #events >= limit or day >= today() then break end
      day, at = next_day(day), 0
    end
    return { events = events, next = day .. ":" .. string.format("%d", at) }
  end)

-- ---- messages --------------------------------------------------------------

action("dispatch_send", "Dispatch: Send a Message",
  "Queue a message for a run and return at once. The listening script delivers it. A key sends once to a run.",
  { run = "string?", text = "string?", text_file = "string?", from = "boolean?", resume = "boolean?", key = "string?" },
  function(ctx, args)
    local snap, code, message = ops.snapshot(args.run)
    if not snap then return problem(code, message) end
    local text, wrong = text_of(args)
    if wrong then return wrong end
    if not text then return problem("bad_args", "text or text_file is needed") end
    local msg
    msg, code, message = ops.send(args.run, text, { from = args.from and ctx.block_id or nil, resume = args.resume, key = args.key })
    if not msg then return problem(code, message) end
    snap = store.snapshot(args.run)
    if code == true then -- its key had sent it: how that one stands, and nothing new
      return { msg = msg, existing = true, note = "already sent", status = ops.message_of(snap, msg).status,
        alive = snap.alive, state = snap.state }
    end
    local ahead = 0
    for _, m in ipairs(snap.messages) do
      if m.msg == msg then break end
      if m.status == "queued" or m.status == "typed" then ahead = ahead + 1 end
    end
    return { msg = msg, position = ahead + 1, alive = snap.alive, state = snap.state }
  end)

action("dispatch_cancel", "Dispatch: Take Back a Message",
  "Take back a message that has not been typed yet.",
  { run = "string?", msg = "string?" },
  function(_, args)
    local snap, code, message = ops.snapshot(args.run)
    if not snap then return problem(code, message) end
    local m = ops.message_of(snap, args.msg)
    if not m then return problem("no_such_msg", "the run has no message " .. tostring(args.msg)) end
    if m.status == "queued" then
      store.append(args.run, { src = "action", type = "msg_cancelled", msg = args.msg })
      m = ops.message_of(store.snapshot(args.run), args.msg)
    end
    return { cancelled = m.status == "cancelled", status = m.status }
  end)

action("dispatch_report", "Dispatch: Report",
  "What `dispatch done` calls from inside a run: how it went.",
  { run = "string?", status = "string?", summary = "string?" },
  function(ctx, args)
    if args.status ~= "ok" and args.status ~= "problem" then return problem("bad_args", "status is ok or problem") end
    local run = args.run
    if not run or run == "" then
      run = ctx.block_id and store.block_run(ctx.block_id)
      if not run then return problem("no_such_run", "not inside a dispatch run: this pane is not a run's") end
    end
    local snap, code, message = ops.snapshot(run)
    if not snap then return problem(code, message) end
    local summary = args.summary and reduce.preview(args.summary, 300)
    store.append(run, { src = "action", type = "report", status = args.status, summary = summary })
    return { ok = true, run = run }
  end)

-- ---- ending and carrying on ------------------------------------------------

action("dispatch_stop", "Dispatch: Stop a Run",
  "Interrupt a run's turn and ask the harness to leave. close=true closes the tab too.",
  { run = "string?", reason = "string?", close = "boolean?" },
  function(_, args)
    local state, code, message = ops.stop(args.run, args.reason, args.close)
    if not state then return problem(code, message) end
    return { state = state }
  end)

action("dispatch_close", "Dispatch: Close a Run's Tab",
  "Close a run's tab, if the dispatcher opened it.",
  { run = "string?" },
  function(_, args)
    local closed, code, message = ops.close(args.run)
    if closed == nil then return problem(code, message) end
    return { closed = closed }
  end)

local function resume(ctx, args)
  local text, wrong = text_of(args)
  if wrong then return wrong end
  if text and not text:find("%S") then return problem("bad_args", "there is nothing in the message") end
  local place, code, message = ops.resume(args.run, { text = text, session = args.session })
  if not place then return problem(code, message) end
  return { run = args.run, block = place.block, session = place.session, window = place.window, state = "starting",
    warning = place.warning }
end

action("dispatch_resume", "Dispatch: Resume a Run",
  "Carry a run's conversation on after its harness has exited: in its own pane if that is at a shell, else in a new tab.",
  { run = "string?", text = "string?", text_file = "string?", session = "string?" }, resume)

-- Go to a run's tab. Only for a key press or a click.
local function go_to(ctx, run)
  local snap, code, message = ops.snapshot(run)
  if not snap then return problem(code, message) end
  if snap.tab ~= "open" or not rexapi.exists(snap.block) then
    return problem("no_tab", "run " .. run .. " has no open tab")
  end
  local ok, err = rexapi.focus(snap.block, ctx.client_id)
  if not ok then return problem("no_tab", err) end
  return { focused = true }
end

action("dispatch_open", "Dispatch: Go to a Run",
  "Move the view to a run's tab. Only ever called by a key press or a click.",
  { run = "string?" },
  function(ctx, args) return go_to(ctx, args.run) end)

-- ---- what this dispatcher is -----------------------------------------------

action("dispatch_info", "Dispatch: Info",
  "What this dispatcher is: its API version, the listening script, limits, harnesses. Callers check `api` first.",
  nil,
  function()
    local beat, alive = store.daemon()
    beat = beat or {}
    local active, queued = 0, 0
    for _, run in ipairs(store.open()) do
      local snap = store.snapshot(run)
      if snap and ops.ACTIVE[snap.state] then active = active + 1 end
      if snap and snap.state == "queued" then queued = queued + 1 end
    end
    local profiles = os.getenv("DISPATCH_PROFILES") or (HOME .. "/.config/agents/profiles.json")
    return {
      api = API,
      daemon = { alive = alive == true, pid = beat.pid, started = beat.started, beat = beat.beat },
      limits = store.config().limits,
      harnesses = ops.harnesses(),
      active = active, queued = queued,
      state = store.root(),
      profiles = { path = profiles, exists = store.exists(profiles) },
    }
  end)

-- ---- the palette -----------------------------------------------------------
-- These ask the person, so a script must never call them: the question would
-- pop up in every connected app. rex.ui only works called straight from an
-- action, never under pcall.

local function age(t)
  local s = math.max(0, reduce.epoch(store.now()) - reduce.epoch(t))
  if s < 60 then return string.format("%ds", s) end
  if s < 3600 then return string.format("%dm", math.floor(s / 60)) end
  if s < 86400 then return string.format("%dh", math.floor(s / 3600)) end
  return string.format("%dd", math.floor(s / 86400))
end

action("dispatch_runs", "Dispatch: Runs…",
  "Every run, newest first. Enter goes to its tab, or offers to resume one whose tab is closed.",
  nil,
  function(ctx)
    local items, snaps = {}, {}
    for _, run in ipairs(store.runs{ limit = 200 }) do
      local s = store.snapshot(run)
      if s then
        snaps[run] = s
        items[#items + 1] = {
          id = run, title = s.label or run,
          subtitle = s.state .. (s.reason and (" (" .. s.reason .. ")") or "") .. " · " .. s.owner .. " · " .. s.harness,
          detail = age(s.since),
          icon = (s.state == "waiting" or s.state == "failed") and "star" or (s.tab == "open" and "terminal" or "document"),
        }
      end
    end
    local run = rex.ui.pick{ title = "Runs", placeholder = "Go to a run", items = items }
    if run == nil then return end
    if snaps[run].tab == "open" and rexapi.exists(snaps[run].block) then return go_to(ctx, run) end
    local yes = rex.ui.pick{
      title = "Its tab is closed. Resume it?",
      items = { { id = "resume", title = "Resume in a new tab", icon = "terminal" }, { id = "no", title = "Leave it" } },
    }
    if yes ~= "resume" then return end
    local answer = resume(ctx, { run = run })
    if answer.error then error(answer.error.message, 0) end
    return go_to(ctx, run)
  end)

-- The jobs layer is the app; without it there is nothing to list, so no
-- palette entry. (Read when the config loads: reload after installing it.)
local cli = (store.config().app or "~/Dev/dispatch"):gsub("^~", HOME, 1) .. "/bin/dispatch"
if store.exists(cli) then
  local function ask(argv)
    local r, err = rex.exec(argv, { timeout = 20 })
    if not r then error("dispatch: " .. tostring(err), 0) end
    if not r.ok then error("dispatch: " .. (r.stderr:match("^[^\n]+") or "failed"), 0) end
    return r.stdout
  end
  action("dispatch_jobs", "Dispatch: Jobs…",
    "The jobs with their next run. Enter runs one now.",
    nil,
    function()
      local list = rex.json.decode(ask{ cli, "job", "list", "--json" }) or {}
      local items = {}
      for _, j in ipairs(list.jobs or list) do
        local next_run = type(j.next) == "table" and j.next[1] or j.next
        items[#items + 1] = { id = j.name, title = j.name, subtitle = j.description, icon = "clock",
          detail = j.enabled == false and "off" or (next_run and tostring(next_run)) or nil }
      end
      local name = rex.ui.pick{ title = "Jobs", placeholder = "Run a job now", items = items }
      if name == nil then return end
      ask{ cli, "job", "run", name }
    end)
end
