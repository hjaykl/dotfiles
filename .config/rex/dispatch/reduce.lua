-- The reducer: what state a run is in, worked out from its journal.
--
--   fold(snap, line)       -> snap                  one journal line at a time, in file order
--   due(snap, now, up)     -> { lines, ops, next }  what only the clock can decide (up: since when the
--                                                   listening script has been listening; may be nil)
--   from_rex(snap, event)  -> line or nil           what to write for something Rex said
--   result(snap)           -> result.json
--
-- The rules are dispatch's contracts/reducer.md; contracts/tools/reduce.mjs is the same rules in
-- JavaScript and this file follows it line for line. test/l1.lua holds it to the fixtures.
--
-- Pure Lua 5.1: no rex.*, no files, no clock. `now`, `up`, `next` and `stuck_after` are epoch seconds.
-- When a run is in the wrong state, read its events.jsonl beside `on` below: each line type has
-- one function there, and nothing else changes a snapshot.
--
-- A field that is null in the JSON is nil here. FIELDS names them, so that store.save can write
-- them out; a snapshot that has been written and read back folds on exactly the same.

local M = {}

M.API = 1
M.TERMINAL = { done = true, failed = true, stopped = true, gone = true }
-- Seconds.
M.T = { start = 60, settle = 2, error = 30, vanished = 15, unconfirmed = 120, draft = 300, exit = 10, back = 30 }

-- The two messages the dispatcher itself ever sends.
M.NUDGE = 'Before you finish, say how it went: run `dispatch done --ok "<one line>"` or `dispatch done --problem "<one line>"`.'
M.CARRY_ON = "A restart of the terminal cut off what you were doing. Check how far you got, then carry on and finish the task."

-- For writing JSON (store.encode). The list part names the fields that are null when nil; a named
-- key says the same of that field's own table. `list = true`: it is a list (so an empty one is [])
-- and the names are those of each item.
local COST = { "usd", "basis" }
M.FIELDS = {
  "ref", "label", "model", "effort", "profile", "reason", "waiting", "error", "alive", "block", "session", "window",
  "conversation", "transcript", "started", "ended", "answer", "report", "cost",
  limits = { "timeout_s", "wait_limit_s", "budget_usd" },
  error = { "code" },
  answer = { "bytes" },
  queue = { "stuck" },
  messages = { list = true, "stuck" },
  cost = COST,
  _ = { "credit", "rex", "first_hash", "exit_at", "exited_at", "idle_at", "t0" },
}
M.RESULT_FIELDS = {
  "reason", "outcome", "summary", "answer_file", "started", "ended", "seconds", "cost", "conversation", "transcript",
  cost = COST,
}

-- ---- times and text --------------------------------------------------------

-- An ISO time (UTC, any number of decimals or none) to epoch seconds; kept to the microsecond.
function M.epoch(t)
  local y, mo, d, h, mi, s, rest = tostring(t):match("^(%d%d%d%d)%-(%d%d)%-(%d%d)T(%d%d):(%d%d):(%d%d)(.*)$")
  if not y then return nil end
  y, mo, d = tonumber(y), tonumber(mo), tonumber(d)
  -- Days since 1970-01-01, counting years from March so that the leap day comes last.
  if mo <= 2 then y, mo = y - 1, mo + 12 end
  local days = 365 * y + math.floor(y / 4) - math.floor(y / 100) + math.floor(y / 400)
    + math.floor((153 * (mo - 3) + 2) / 5) + d - 1 - 719468
  local whole = days * 86400 + tonumber(h) * 3600 + tonumber(mi) * 60 + tonumber(s)
  local micro = tonumber(((rest:match("^%.(%d+)") or "") .. "000000"):sub(1, 6))
  return (whole * 1000000 + micro) / 1000000
end

-- The text rules (files.md) read bytes one by one: Rex's patterns give up on a very long run of
-- matches ("pattern/input too complex"), and a message can be any length.
local SPACE, TAB, LF, CR = 32, 9, 10, 13

function M.norm(s)
  s = tostring(s):gsub("\r\n", "\n"):gsub("\r", "\n")
  local function blank(i) local b = s:byte(i) return b == SPACE or b == TAB or b == LF end
  local first, last = 1, #s
  while first <= last and blank(first) do first = first + 1 end
  while last >= first and blank(last) do last = last - 1 end
  return s:sub(first, last)
end

-- The first n characters (code points, not bytes), each run of white space as one space.
function M.preview(s, n)
  s, n = tostring(s), n or 120
  local out, count, gap = {}, 0, false -- gap: white space seen and not yet written
  local i, len = 1, #s
  while i <= len and count < n do
    local b = s:byte(i)
    if b == SPACE or b == TAB or b == LF or b == CR then
      gap = count > 0
      i = i + 1
    else
      if gap then
        out[#out + 1], count, gap = " ", count + 1, false
        if count >= n then break end
      end
      local size = b >= 240 and 4 or b >= 224 and 3 or b >= 192 and 2 or 1
      out[#out + 1], count = s:sub(i, i + size - 1), count + 1
      i = i + size
    end
  end
  -- A space that is the nth character stays only when something follows it, which is how it got here.
  return table.concat(out)
end

-- ---- folding ---------------------------------------------------------------

local function terminal(s) return M.TERMINAL[s.state] == true end

local function fresh(l)
  return {
    api = M.API, run = l.run, kind = l.kind, owner = l.owner or "cli", ref = l.ref, label = l.label,
    harness = l.harness, model = l.model, effort = l.effort, profile = l.profile,
    cwd = l.cwd, access = l.access, report_mode = l.report or "none", keep_tab = l.keep_tab,
    limits = { timeout_s = l.timeout_s, wait_limit_s = l.wait_limit_s, budget_usd = l.budget_usd },
    state = "queued", since = l.t, reason = nil, waiting = nil, error = nil,
    alive = nil, tab = "none", tab_ours = false, attended = false,
    block = nil, session = nil, window = nil, conversation = nil, transcript = nil,
    created = l.t, started = nil, ended = nil, turns = 0, background = 0,
    answer = nil, queue = { waiting = 0, typed = 0, stuck = nil }, messages = {},
    report = nil, undeclared = false, cost = nil,
    upto = 0, lines = 0,
    _ = { -- the reducer's own memory; reducer.md, "The snapshot", says what each is for
      pending = 0, credit = nil, rex = nil, first_hash = nil, first_seen = false, expect_prompt = false,
      hold = false, nudged = false, closing = false, exiting = false, exit_at = nil, exited_at = nil,
      idle_at = nil, background = 0, t0 = nil, queued = l.queued and true or false, lost = false, forced = false,
    },
  }
end

-- Enter a state. Going to the state and reason it already has changes nothing (`since` stays).
local function go(s, to, t, reason)
  if s.state == to and s.reason == reason then return end
  s.state, s.since, s.reason = to, t, reason
  s.ended = M.TERMINAL[to] and t or nil
  if to == "working" or to == "starting" then s.background = 0 end -- what the last turn left is not this one's
end

-- The first message, oldest first, that `want` says yes to.
local function find(s, want)
  for _, m in ipairs(s.messages) do if want(m) then return m end end
  return nil
end
local function message(s, id) return find(s, function(m) return m.msg == id end) end

-- A line from the harness proves the harness is there.
local function heard(s) s.alive = true; s._.exited_at = nil end

local function left(s, t)
  if s.alive ~= false then s.alive = false; s._.exited_at = t end
end

local function place(s, l)
  s.block, s.session, s.window = l.block or s.block, l.session or s.session, l.window or s.window
  s.tab = "open"
end

-- An error the harness may still get over is forgotten when a turn starts or ends after it.
local function forget_error(s) if s.error and not s.error.final then s.error = nil end end

-- A turn is running: a new stretch of work, unless one was already going.
local function work(s, t)
  forget_error(s)
  if s.state == "working" then return end
  s._.credit, s.waiting = nil, nil
  if terminal(s) then s.error = nil end
  go(s, "working", t)
end

-- The person's answer let it carry on: the same stretch of work.
local function carry_on(s, t) s.waiting = nil; go(s, "working", t) end

local function idle(s, t) s._.pending = 0; s.waiting = nil; go(s, "idle", t) end

local function wait(s, t, kind, text)
  s.waiting = { kind = kind or "permission", text = text or "", since = t }
  go(s, "waiting", t)
end

local function no_text(s) return not s.waiting.text or s.waiting.text == "" end

-- What Rex's status record for the pane means. `was` is the one before it.
local on_status = {
  working = function(s, _, t, was)
    if s.state == "waiting" then carry_on(s, t)
    elseif s.state == "starting" or s.state == "idle" then s._.credit = nil; carry_on(s, t)
    elseif s.state == "failed" and s.reason == "blocked" and was == "blocked" then carry_on(s, t) -- answered late
    end
  end,
  blocked = function(s, l, t)
    if s.state == "waiting" then
      if no_text(s) then s.waiting.text = l.text or "" end
    elseif s.state == "working" or s.state == "starting" or s.state == "idle" then
      wait(s, t, l.kind, l.text)
    end
  end,
  done = function(s, _, t)
    if s.state == "working" or s.state == "waiting" or s.state == "starting" then
      if s._.credit == nil then s.turns = s.turns + 1; s._.credit = "rex" end
      s._.idle_at = t
      idle(s, t)
    else
      s._.pending = 0
    end
  end,
  idle = function(s, _, t) -- stopped without finishing
    if s.state == "working" or s.state == "waiting" then s._.hold = true; idle(s, t) end
  end,
  error = function(s, l, t)
    if not s.error then s.error = { message = l.text or "", code = nil, at = t, final = false } end
  end,
}

-- What each type of line does. A type that is not here (the notices `state` and `msg_delivered`,
-- `note`, a second `created`, one from a later version) does nothing but count.
-- Each is called with the snapshot, the line, its time, and how many lines were folded before it.
local on = {}

function on.started(s, l, t)
  place(s, l)
  s.tab_ours = true
  s.started = s.started or t
  local _ = s._
  _.t0, _.first_hash, _.first_seen, _.expect_prompt = t, l.prompt_hash, false, true
  go(s, "starting", t)
end

function on.adopted(s, l, t)
  place(s, l)
  s.tab_ours, s.alive, s.started, s._.t0 = false, true, t, t
  go(s, "idle", t)
end

function on.resumed(s, l, t)
  place(s, l)
  if l.tab_ours then s.tab_ours = true end
  s.alive, s.attended, s.waiting, s.error = nil, false, nil, nil
  local _ = s._
  _.t0, _.exited_at, _.exiting, _.exit_at, _.closing = t, nil, false, nil, false
  _.hold, _.lost, _.forced, _.pending, _.credit = false, false, false, 0, nil
  local m = l.msg and message(s, l.msg)
  if m and m.status == "queued" then m.status, m.typed, m.how, m.stuck = "typed", t, "resume", nil end
  if l.prompt_hash then _.first_hash, _.first_seen = l.prompt_hash, false end
  _.expect_prompt = (m or l.prompt_hash) and true or false
  go(s, "starting", t)
end

function on.harness(s, l, t)
  heard(s)
  -- Back with the same conversation, and the dispatcher did not do it: Rex restarted, and started the
  -- harness again. The turn that was running is lost; a task is told to carry on.
  if l.source == "resume" and l.conversation == s.conversation
    and (s.state == "working" or s.state == "waiting" or (s.state == "idle" and s._.hold)) then
    s._.hold, s._.lost, s._.credit, s._.idle_at = true, s.kind == "task", nil, t
    idle(s, t)
  end
  s.conversation, s.transcript = l.conversation or s.conversation, l.transcript or s.transcript
  s.model = s.model or l.model
  if s.state == "starting" and not s._.expect_prompt then s._.idle_at = t; idle(s, t) end
end

function on.prompt(s, l, t)
  heard(s)
  local _ = s._
  if l.hash and l.hash == _.first_hash and not _.first_seen then
    _.first_seen = true
  else
    local function same(m) return l.hash and m.hash == l.hash end
    -- One that was typed (a late confirmation still counts); else one whose `msg_typed` line has
    -- not reached the file yet.
    local m = find(s, function(m) return same(m) and (m.status == "typed" or (m.status == "failed" and m.why == "unconfirmed")) end)
      or find(s, function(m) return same(m) and m.status == "queued" end)
    if m then m.status, m.delivered, m.stuck, m.why = "delivered", t, nil, nil
    else s.attended = true end -- nobody queued this: a person typed it
  end
  _.pending, _.hold, _.expect_prompt = _.pending + 1, false, false
  work(s, t)
end

function on.working(s, _, t) heard(s); work(s, t) end

function on.waiting(s, l, t)
  if s.state == "waiting" then
    if l.via == "request" or no_text(s) then s.waiting.text = l.text or s.waiting.text end
  elseif s.state == "working" or s.state == "starting" or (s.state == "idle" and l.via ~= "notification") then
    wait(s, t, l.kind, l.text)
  end
end

function on.answered(s, _, t)
  if s.state == "waiting" or (s.state == "failed" and s.reason == "blocked") then carry_on(s, t) end
end

function on.turn_ended(s, l, t)
  heard(s)
  local _ = s._
  -- When Rex's "done" arrived first it already counted this turn.
  if _.credit ~= "rex" then s.turns = s.turns + 1 end
  _.credit = "hook"
  -- What the harness says it still holds, when it says: a message taken into the turn has none to come.
  -- Else one turn for each message.
  _.pending = l.queued or math.max(0, _.pending - 1)
  _.hold, _.background, _.idle_at = false, l.background or 0, t
  s.background = _.background
  if l.answer then s.answer = { file = l.answer, bytes = l.bytes, preview = l.preview or "", at = t } end
  forget_error(s)
  if terminal(s) then return end
  if _.pending > 0 and _.rex == "working" then s.background = 0; go(s, "working", t) -- another accepted message has its turn to come
  else idle(s, t) end
end

function on.error(s, l, t)
  heard(s)
  s.error = { message = l.message or "", code = l.code, at = t, final = l.final and true or false }
  if l.final and not terminal(s) then
    s._.pending, s.waiting = 0, nil
    go(s, "failed", t, "error")
  end
end

function on.interrupted(s, l, t)
  if terminal(s) then return end
  s._.hold = true
  if l.by == "user" then s.attended = true end
  idle(s, t)
end

function on.harness_exited(s, _, t)
  left(s, t)
  if s.state == "idle" and s.kind == "session" then go(s, "stopped", t, "exited") end
end

function on.pane_closed(s, _, t)
  s.tab = "closed"
  left(s, t)
  if not terminal(s) and not s._.closing then go(s, "gone", t, "pane_closed") end
end

function on.closed(s, _, t)
  s.tab, s._.closing = "closed", true
  if not terminal(s) then s._.pending, s.waiting = 0, nil; go(s, "stopped", t, "closed") end
end

function on.stop_requested(s, l, t)
  s._.exiting, s._.exit_at = true, t
  if l.close then s._.closing = true end
  if not terminal(s) then s._.pending = 0; go(s, "stopped", t, l.reason) end
end

function on.exit_requested(s, l, t)
  s._.exiting, s._.exit_at = true, t
  if l.force then s._.forced = true end
end

function on.verdict(s, l, t, before)
  if l.seen ~= before or terminal(s) then return end -- decided on an older journal, or already ended
  if l.to == "done" then s.undeclared = l.undeclared and true or false end
  go(s, l.to, t, l.reason)
end

function on.status(s, l, t)
  local was = s._.rex
  s._.rex = l.state
  if l.state ~= "none" and s.alive == nil then s.alive = true end -- a status record means a harness is there
  local f = on_status[l.state]
  if f then f(s, l, t, was) end
end

function on.report(s, l, t) s.report = { status = l.status, summary = l.summary or "", at = t } end

function on.usage(s, l)
  local total, c = l.scope == "total", s.cost or {}
  local function add(k) return (total and 0 or c[k] or 0) + (l[k] or 0) end
  local usd = add("usd")
  if total and l.usd == nil then usd = nil end -- a total nobody could price
  s.cost = {
    usd = usd, input = add("input"), output = add("output"),
    cache_read = add("cache_read"), cache_write = add("cache_write"), basis = l.basis or c.basis,
  }
end

function on.msg_queued(s, l, t)
  s.messages[#s.messages + 1] = {
    msg = l.msg, hash = l.hash, status = "queued", stuck = nil, queued = t,
    nudge = l.nudge and true or false, resume = l.resume and true or false,
  }
  if l.nudge then s._.nudged = true end
  if l.carry_on then s._.lost = false end
end

function on.msg_typed(s, l, t)
  local m = message(s, l.msg)
  if m and m.status == "queued" then m.status, m.typed, m.how, m.stuck = "typed", t, l.how or "typed", nil end
end

function on.msg_stuck(s, l)
  local m = message(s, l.msg)
  if m and m.status == "queued" then m.stuck = l.why end
end

function on.msg_failed(s, l)
  local m = message(s, l.msg)
  if m and (m.status == "typed" or m.status == "queued") then m.status, m.why, m.stuck = "failed", l.why or "unconfirmed", nil end
end

function on.msg_cancelled(s, l)
  local m = message(s, l.msg)
  if m and m.status == "queued" then m.status, m.stuck = "cancelled", nil end
end

local function count_queue(s)
  local q = { waiting = 0, typed = 0, stuck = nil }
  for _, m in ipairs(s.messages) do
    if m.status == "typed" then q.typed = q.typed + 1 end
    if m.status == "queued" then
      q.waiting = q.waiting + 1
      if m.stuck and not q.stuck then q.stuck = { msg = m.msg, why = m.stuck } end
    end
  end
  s.queue = q
end

function M.fold(s, l)
  if not s then
    if l.type ~= "created" then return nil end -- nothing counts before the run exists
    s = fresh(l)
    s.lines = 1
    return s
  end
  local before = s.lines
  s.lines = before + 1
  local f = on[l.type]
  if f then f(s, l, l.t, before) end
  count_queue(s)
  return s
end

-- ---- what the clock decides ------------------------------------------------

function M.due(s, now, up)
  local T, _ = M.T, s._
  local lines, ops = {}, {}
  -- In a table, not two locals: in Rex's Lua, once a pcall anywhere has caught an error, what a
  -- closure assigns to an outer local stops reaching it.
  -- at: the earliest later time at which the answer could change. verdict: the one given.
  local found = { at = nil, verdict = nil }

  -- Is it `seconds` after `base` yet? When not, remember to look again then.
  local function passed(base, seconds)
    local at = base + seconds
    if now >= at then return true end
    if not found.at or at < found.at then found.at = at end
    return false
  end
  -- The first rule that is due wins. The later ones are still looked at, for their times.
  local function decide(to, reason, rule, undeclared)
    if found.verdict then return end
    found.verdict = { type = "verdict", to = to, reason = reason, rule = rule, seen = s.lines, undeclared = undeclared }
    lines[#lines + 1] = found.verdict
  end

  -- The messages that are not settled yet, oldest first.
  local typed, queued
  for _, m in ipairs(s.messages) do
    if m.status == "typed" then typed = typed or m end
    if m.status == "queued" then queued = queued or m end
  end

  local state = s.state
  if state ~= "queued" and not terminal(s) then
    -- 1 settled: a task's turn has ended and nothing more is coming
    if s.kind == "task" and state == "idle" and not _.hold and _.background == 0 and not typed and not queued
      and _.idle_at and passed(M.epoch(_.idle_at), T.settle) then
      local owes = s.report_mode == "expected" and not s.report
      if owes and not _.nudged and s.alive ~= false then ops[#ops + 1] = { op = "nudge" }
      elseif s.report and s.report.status == "problem" then decide("failed", "reported", "settled")
      else decide("done", nil, "settled", owes or nil) end
    end
    -- a restart cut its turn off
    if s.kind == "task" and state == "idle" and _.lost and not s.attended and s.alive == true then ops[#ops + 1] = { op = "carry_on" } end
    -- 2 it never came up
    if state == "starting" and passed(M.epoch(_.t0), T.start) then decide("failed", "start", "start") end
    -- 3 the harness left in the middle of a turn, unasked. After a restart Rex may be about to start
    -- it again, so a script that has only just begun to listen waits a little longer.
    if s.alive == false and _.exited_at and not _.exiting
      and (state == "starting" or state == "working" or state == "waiting")
      and passed(math.max(M.epoch(_.exited_at) + T.vanished, up and up + T.back or 0), 0) then decide("gone", "vanished", "vanished") end
    -- 4 an error that has stood
    if s.error and not s.error.final and passed(M.epoch(s.error.at), T.error) then decide("failed", "error", "error") end
    -- 5 waiting for a person too long
    if state == "waiting" and s.limits.wait_limit_s and passed(M.epoch(s.waiting.since), s.limits.wait_limit_s) then
      decide("failed", "blocked", "wait_limit")
    end
    -- 6 over budget
    if s.limits.budget_usd and s.cost and s.cost.usd and s.cost.usd > s.limits.budget_usd then decide("failed", "budget", "budget") end
    -- 7 took too long
    if s.limits.timeout_s and _.t0 and passed(M.epoch(_.t0), s.limits.timeout_s) then decide("failed", "timeout", "timeout") end
  end

  -- A run that has ended is wound up: a task always, a session only when someone asked for the
  -- stop. One a person is in is left alone unless the stop was asked for, and one at a prompt
  -- is left exactly as it is, for a person to answer.
  local blocked = state == "waiting" or (state == "failed" and s.reason == "blocked")
  local asked = state == "stopped" and s.reason ~= "exited"
  local winding_up = terminal(s) and not blocked and (asked or (s.kind == "task" and not s.attended))
  if winding_up then
    if s.alive == true and s.tab == "open" and not _.exiting then ops[#ops + 1] = { op = "exit" } end
    local unwanted = _.closing or s.keep_tab == "never" or (s.keep_tab == "on-failure" and state == "done")
    local stubborn = _.exiting and s.alive == true and _.exit_at and passed(M.epoch(_.exit_at), T.exit)
    -- One that will not leave: end its process, so that a tab that is to be kept is kept. Close the tab
    -- when it is not to be kept, or when ending the process did not help either.
    if s.tab == "open" and s.tab_ours then
      if (unwanted and s.alive == false) or (stubborn and (unwanted or _.forced)) then ops[#ops + 1] = { op = "close" }
      elseif stubborn then ops[#ops + 1] = { op = "exit", force = true } end
    end
  end

  -- Messages: one at a time, in order. Nothing is typed in the pass that ends the run.
  if state ~= "queued" and not found.verdict then
    if typed then
      if passed(M.epoch(typed.typed), T.unconfirmed) then lines[#lines + 1] = { type = "msg_failed", msg = typed.msg, why = "unconfirmed" } end
    elseif queued then
      local function stuck(why)
        if queued.stuck ~= why then lines[#lines + 1] = { type = "msg_stuck", msg = queued.msg, why = why } end
      end
      if blocked then stuck("waiting") -- keys would answer the prompt
      elseif s.alive == false or _.exiting or winding_up then
        stuck("exited")
        if queued.resume and s.alive == false then ops[#ops + 1] = { op = "resume", msg = queued.msg } end
      elseif s.alive == true and state ~= "starting" then
        ops[#ops + 1] = { op = "deliver", msg = queued.msg, stuck_after = M.epoch(queued.queued) + T.draft }
      end
    end
  end

  return { lines = lines, ops = ops, next = found.at }
end

-- ---- what Rex says ---------------------------------------------------------

-- The line to write when Rex reports something about a run's pane (without t, run, src), or nil
-- for nothing. `event` is { name, payload } as Rex delivers it.
function M.from_rex(s, event)
  local name, p = tostring(event.name):gsub("^terminal%.", ""), event.payload or {}
  if name == "program_status_changed" then
    local r = p.record or {}
    if r.state == s._.rex then return nil end -- a change of the message alone is not written
    if r.state == "blocked" then return { type = "status", state = "blocked", kind = r.kind or "permission", text = r.msg or "" } end
    if r.state == "error" then return { type = "status", state = "error", text = r.msg or "" } end
    return { type = "status", state = r.state }
  elseif name == "program_status_removed" then
    if p.reason == "prompt" or s._.rex == nil or s._.rex == "none" then return nil end -- pi clears it at every prompt
    return { type = "status", state = "none", why = p.reason }
  elseif name == "program_resume_changed" then
    if #(p.records or {}) == 0 and s.alive ~= false then return { type = "harness_exited", reason = p.reason } end
  elseif name == "block_closed" then
    return { type = "pane_closed" }
  end
  return nil
end

-- ---- the result ------------------------------------------------------------

function M.result(s)
  local function text(v) if v and v ~= "" then return v end return nil end
  local seconds
  if s.started and s.ended then seconds = math.floor(M.epoch(s.ended) - M.epoch(s.started) + 0.5) end
  return {
    run = s.run, state = s.state, reason = s.reason,
    outcome = s.report and s.report.status,
    summary = text(s.report and s.report.summary) or text(s.answer and M.norm(s.answer.preview or "")),
    undeclared = s.undeclared,
    answer_file = s.answer and s.answer.file,
    started = s.started, ended = s.ended, seconds = seconds,
    turns = s.turns, cost = s.cost,
    conversation = s.conversation, transcript = s.transcript,
  }
end

return M
