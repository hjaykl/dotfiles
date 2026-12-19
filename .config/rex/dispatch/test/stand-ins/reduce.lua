-- STAND-IN for L1's reduce.lua, so L4's tests run before it is merged. Deleted
-- at I1. It folds the line types L4's tests write, by contracts/reducer.md, and
-- nothing the clock decides. ops.lua uses the real file when it is there.

local M = {}

M.TERMINAL = { done = true, failed = true, stopped = true, gone = true }

function M.norm(s) return (tostring(s):gsub("\r\n?", "\n"):gsub("^[ \t\n]+", ""):gsub("[ \t\n]+$", "")) end

function M.preview(s, n)
  s = tostring(s):gsub("[ \t\r\n]+", " "):gsub("^ ", ""):gsub(" $", "")
  local out, count = {}, 0
  for c in s:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
    count = count + 1
    if count > (n or 120) then break end
    out[#out + 1] = c
  end
  return table.concat(out)
end

function M.epoch(t)
  local y, mo, d, h, mi, s = t:match("^(%d+)-(%d+)-(%d+)T(%d+):(%d+):([%d.]+)Z$")
  y, mo, d = tonumber(y), tonumber(mo), tonumber(d)
  if mo <= 2 then y, mo = y - 1, mo + 12 end
  local days = 365 * y + math.floor(y / 4) - math.floor(y / 100) + math.floor(y / 400)
    + math.floor((153 * (mo - 3) + 2) / 5) + d - 1 - 719468
  return days * 86400 + tonumber(h) * 3600 + tonumber(mi) * 60 + tonumber(s)
end

local function go(s, to, t, reason)
  if s.state == to and s.reason == reason then return end
  s.state, s.since, s.reason = to, t, reason
  s.ended = M.TERMINAL[to] and t or nil
end

local function msg_of(s, id)
  for _, m in ipairs(s.messages) do if m.msg == id then return m end end
end

local function place(s, l)
  s.block, s.session, s.window = l.block or s.block, l.session or s.session, l.window or s.window
  s.tab = "open"
end

local function heard(s) s.alive = true; s._.exited_at = nil end

local function work(s, t)
  if s.state ~= "working" then s._.credit = nil; s.waiting = nil; go(s, "working", t) end
end

local on = {}

function on.started(s, l, t)
  place(s, l)
  s.tab_ours, s.started, s._.t0 = true, s.started or t, t
  s._.first_hash, s._.first_seen, s._.expect_prompt = l.prompt_hash, false, true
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
  s.alive, s.waiting, s.error, s.attended = nil, nil, nil, false
  s._ = { pending = 0, t0 = t, first_hash = l.prompt_hash, nudged = s._.nudged }
  local m = l.msg and msg_of(s, l.msg)
  if m and m.status == "queued" then m.status, m.typed, m.how, m.stuck = "typed", t, "resume", nil end
  s._.expect_prompt = (m or l.prompt_hash) and true or false
  go(s, "starting", t)
end
function on.harness(s, l, t)
  heard(s)
  s.conversation, s.transcript = l.conversation or s.conversation, l.transcript or s.transcript
  if s.state == "starting" and not s._.expect_prompt then go(s, "idle", t) end
end
function on.prompt(s, l, t)
  heard(s)
  if l.hash == s._.first_hash and not s._.first_seen then
    s._.first_seen = true
  else
    local hit
    for _, want in ipairs{ "typed", "queued" } do
      for _, m in ipairs(s.messages) do
        if not hit and m.hash == l.hash and m.status == want then hit = m end
      end
    end
    if hit then hit.status, hit.delivered, hit.stuck = "delivered", t, nil else s.attended = true end
  end
  s._.expect_prompt = false
  work(s, t)
end
function on.turn_ended(s, l, t)
  heard(s)
  if s._.credit ~= "rex" then s.turns = s.turns + 1 end
  s._.credit = "hook"
  if l.answer then s.answer = { file = l.answer, bytes = l.bytes, preview = l.preview or "", at = t } end
  if not M.TERMINAL[s.state] then s.waiting = nil; go(s, "idle", t) end
end
function on.harness_exited(s, _, t)
  if s.alive ~= false then s.alive = false; s._.exited_at = t end
  if s.state == "idle" and s.kind == "session" then go(s, "stopped", t, "exited") end
end
function on.pane_closed(s, _, t)
  s.tab, s.alive = "closed", false
  if not M.TERMINAL[s.state] and not s._.closing then go(s, "gone", t, "pane_closed") end
end
function on.closed(s) s.tab = "closed"; s._.closing = true end
function on.stop_requested(s, l, t)
  s._.exiting, s._.exit_at = true, t
  if l.close then s._.closing = true end
  if not M.TERMINAL[s.state] then go(s, "stopped", t, l.reason) end
end
function on.exit_requested(s, _, t) s._.exiting, s._.exit_at = true, t end
function on.verdict(s, l, t)
  if l.seen ~= s.lines - 1 or M.TERMINAL[s.state] then return end
  go(s, l.to, t, l.reason)
end
function on.status(s, l, t)
  s._.rex = l.state
  if l.state ~= "none" and s.alive == nil then s.alive = true end
  if l.state == "working" and (s.state == "starting" or s.state == "idle" or s.state == "waiting") then
    go(s, "working", t)
  elseif l.state == "done" and (s.state == "working" or s.state == "starting") then
    if not s._.credit then s.turns = s.turns + 1; s._.credit = "rex" end
    go(s, "idle", t)
  elseif l.state == "blocked" and not M.TERMINAL[s.state] then
    s.waiting = { kind = l.kind or "permission", text = l.text or "", since = t }
    go(s, "waiting", t)
  end
end
function on.report(s, l, t) s.report = { status = l.status, summary = l.summary or "", at = t } end
function on.msg_queued(s, l, t)
  s.messages[#s.messages + 1] = { msg = l.msg, hash = l.hash, status = "queued", queued = t,
    nudge = l.nudge or false, resume = l.resume or false }
end
function on.msg_typed(s, l, t)
  local m = msg_of(s, l.msg)
  if m and m.status == "queued" then m.status, m.typed, m.how, m.stuck = "typed", t, l.how or "typed", nil end
end
function on.msg_cancelled(s, l)
  local m = msg_of(s, l.msg)
  if m and m.status == "queued" then m.status = "cancelled" end
end

function M.fold(s, l)
  if not s then
    if l.type ~= "created" then return nil end
    return {
      api = 1, run = l.run, kind = l.kind, owner = l.owner or "cli", ref = l.ref, label = l.label,
      harness = l.harness, model = l.model, effort = l.effort, profile = l.profile, cwd = l.cwd,
      access = l.access, report_mode = l.report or "none", keep_tab = l.keep_tab,
      limits = { timeout_s = l.timeout_s, wait_limit_s = l.wait_limit_s, budget_usd = l.budget_usd },
      state = "queued", since = l.t, tab = "none", tab_ours = false, attended = false, created = l.t,
      turns = 0, queue = { waiting = 0, typed = 0 }, messages = {}, undeclared = false,
      upto = 0, lines = 1, _ = { pending = 0 },
    }
  end
  s.lines = s.lines + 1
  if on[l.type] then on[l.type](s, l, l.t) end
  s.queue = { waiting = 0, typed = 0 }
  for _, m in ipairs(s.messages) do
    if m.status == "queued" then s.queue.waiting = s.queue.waiting + 1 end
    if m.status == "typed" then s.queue.typed = s.queue.typed + 1 end
  end
  return s
end

function M.from_rex(s, event)
  if not event.name:find("program_status_changed", 1, true) then return nil end
  local r = event.payload.record or {}
  if r.state == s._.rex then return nil end
  if r.state == "blocked" then return { type = "status", state = "blocked", kind = r.kind or "permission", text = r.msg or "" } end
  return { type = "status", state = r.state }
end

function M.result(s)
  local first = s.answer and s.answer.preview or ""
  local said = s.report and s.report.summary or ""
  return {
    run = s.run, state = s.state, reason = s.reason, outcome = s.report and s.report.status,
    summary = said ~= "" and said or (first ~= "" and first or nil), undeclared = s.undeclared,
    answer_file = s.answer and s.answer.file, started = s.started, ended = s.ended,
    seconds = s.started and s.ended and math.floor(M.epoch(s.ended) - M.epoch(s.started) + 0.5) or nil,
    turns = s.turns, cost = s.cost, conversation = s.conversation, transcript = s.transcript,
  }
end

return M
