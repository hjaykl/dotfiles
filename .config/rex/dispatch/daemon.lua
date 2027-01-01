-- The listening script: the one long-running part of the dispatcher.
--   rex do ~/.config/rex/dispatch/daemon.lua --all      (keeper.sh runs it)
--
-- It listens to Rex, and each second runs the pass in contracts/reducer.md for
-- every open run: read the journal, fold, ask reduce.due, append its lines, do
-- its ops, save. It decides nothing about a run itself; a rule about run states
-- belongs in reduce.lua. It also starts queued runs, calls the tick each minute
-- and keeps the programs in config.keep running. And it ends a session that was
-- made for an agent when its last tab closes (agents/lib.lua, end_if_empty).
--
-- Everything it knows is in files. `self.runs` is only a cache of state.json and
-- the journal, so it can be killed at any line and started again.
--
-- State lives in tables, not in local counters: in rex do, once a pcall has
-- caught an error, assignments to an upvalue stop reaching the caller.

---@diagnostic disable: undefined-global

local HERE = debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*)/[^/]*$")

local D = {}
D.__index = D

D.BEAT = 5          -- seconds between heartbeats
D.ASK = 30          -- seconds between asking Rex about every pane
D.UNSENT = 5        -- seconds between looks at a message that was typed and is not confirmed
D.KEEP = 30         -- seconds between looks at the kept programs
D.STARTS = 3        -- this many starts of a kept program ...
D.STARTS_IN = 600   -- ... within this long, and it is left alone as long again
-- A run is `queued` from its `created` line until its `started` line. One that was
-- put in the queue says so and is started as soon as there is room. For any other,
-- dispatch_start is opening its tab; an action is cut off at 30 s, so after this
-- long it died on the way.
D.QUEUE_GRACE = 35
D.LAUNCHES = 5      -- a queued run whose start fails this often (in some 75 s) has failed

-- deps: store, reduce, ops, rexapi; for tests also clock (epoch seconds), log.
function D.new(deps)
  local self = setmetatable({
    store = deps.store, reduce = deps.reduce, ops = deps.ops, rexapi = deps.rexapi,
    clock = deps.clock or os.time,
    write_log = deps.log or function(text)
      io.stdout:write(os.date("!%Y-%m-%dT%H:%M:%SZ "), text, "\n")
      io.stdout:flush()
    end,
    runs = {},    -- run id -> the cache entry made by D:load
    said = {},    -- log text -> when it was last written
    at = {},      -- beat, ask, keep, minute: when each was last done
    me = deps.me or {},
    up = deps.up or (deps.clock or os.time)(), -- since when this script has been listening
  }, D)
  return self
end

-- The same line at most once a minute: this runs every second.
function D:log(text)
  local now = self.clock()
  if self.said[text] and now - self.said[text] < 60 then return end
  for old, t in pairs(self.said) do
    if now - t >= 60 then self.said[old] = nil end
  end
  self.said[text] = now
  self.write_log(text)
end

-- pcall, with the error in the log.
function D:try(what, fn, ...)
  local ok, a, b = pcall(fn, ...)
  if not ok then self:log(what .. ": " .. tostring(a)) end
  return ok, a, b
end

-- Files ---------------------------------------------------------------------

function D:load(run)
  local r = self.runs[run]
  if r then return r end
  local snap = self.store.read_json(self.store.path(run, "state.json"))
  -- One this code can't carry on from is no loss: the journal has everything.
  if snap and not (snap.api == 1 and snap._ and snap.messages and snap.upto) then snap = nil end
  r = {
    run = run, snap = snap, upto = snap and snap.upto or 0,
    saved = snap and snap.lines or 0, -- lines covered by the state.json on disk
    unstreamed = {},                  -- lines folded since, not yet in the day's stream
    state = snap and snap.state or "queued", reason = snap and snap.reason, -- last told to readers
    told = {},                        -- messages whose delivery has been told
    failed = {},                      -- op -> { at, wait }: when a failed op is tried again
    screen = false,                   -- waiting because of something read off the screen
  }
  for _, m in ipairs(snap and snap.messages or {}) do
    if m.status == "delivered" then r.told[m.msg] = true end
  end
  if snap and snap.state == "waiting" then
    -- Who said so is not in the snapshot; the journal has it.
    for _, l in ipairs((self.store.lines(run, 0))) do
      if l.type == "waiting" then r.screen = l.src == "screen" end
    end
  end
  self.runs[run] = r
  return r
end

-- Fold whatever the journal has beyond what was read.
function D:catch_up(r)
  local lines, upto, starts = self.store.lines(r.run, r.upto)
  for i, l in ipairs(lines) do
    local was = r.snap and r.snap.state
    r.snap = self.reduce.fold(r.snap, l)
    r.unstreamed[#r.unstreamed + 1] = { line = l, at = starts[i] }
    if l.type == "state" then
      r.state, r.reason = l.to, l.reason
    elseif l.type == "msg_delivered" then
      r.told[l.msg] = true
    elseif l.type == "waiting" and was ~= "waiting" then
      r.screen = l.src == "screen"
    end
  end
  r.upto = upto
  if r.snap then
    r.snap.upto = upto
    if r.snap.state ~= "waiting" then r.screen = false end
  end
  return #lines
end

-- Append, then read it back: another writer's line may have got in before it,
-- and the order in the file is the order that counts.
function D:append(r, src, line)
  line.src = src
  assert(self.store.append(r.run, line))
  self:catch_up(r)
end

-- Rex -----------------------------------------------------------------------

-- What Rex said (or answered) about a run's pane. True when a line was written.
function D:heard(r, name, payload)
  local line = self.reduce.from_rex(r.snap, { name = name, payload = payload or {} })
  if not line then return false end
  self:append(r, "rex", line)
  return true
end

function D:event(name, block, payload)
  local run = block and self.store.block_run(block)
  if not run then return end
  local r = self:load(run)
  self:catch_up(r)
  -- A run that was resumed elsewhere has left its old pane behind.
  if not r.snap or r.snap.block ~= block then return end
  if self:heard(r, name, payload) then self:pass(run) end
end

-- Ask, don't only listen: the answer goes through from_rex as an event would.
-- True when a line was written.
function D:ask(r)
  local s = r.snap
  if not s or not s.block or s.tab ~= "open" then return false end
  if not self.rexapi.exists(s.block) then
    -- "Not there" is also what a server on its way out looks like, and then this
    -- script is about to be ended. Believe it when it is still so a pass later.
    r.missing = r.missing or self.clock()
    if self.clock() - r.missing < 1 then return false end
    r.missing = nil
    return self:heard(r, "block_closed", { block_id = s.block })
  end
  r.missing = nil
  local record = self.rexapi.status(s.block)
  if record then
    return self:heard(r, "terminal.program_status_changed", { record = record, reason = "asked" })
  end
  local wrote = self:heard(r, "terminal.program_status_removed", { reason = "asked" })
  -- A harness killed with its pane (the server was stopped) reports nothing, and
  -- Rex brings the pane back at its shell. Looked at twice: a shell is also in
  -- front for a moment when Rex starts the harness again.
  if r.snap.alive ~= true or not self.rexapi.at_shell(r.snap.block) then
    r.left = nil
  elseif not r.left then
    r.left = self.clock()
  elseif self.clock() - r.left >= 5 then
    r.left = nil
    wrote = self:heard(r, "terminal.program_resume_changed", { records = {}, reason = "asked" }) or wrote
  end
  return wrote
end

-- The one prompt no reporter reports: "do you trust this folder?", before the
-- harness is up.
function D:look(r)
  local s = r.snap
  if not s.block or not (s.state == "starting" or (s.state == "waiting" and r.screen)) then return end
  local adapter = self.ops.adapter(s.harness)
  if not adapter or not adapter.screen_wait then return end
  local vt, unread = self.rexapi.screen(s.block)
  if not vt then
    if unread then self:log(string.format("%s: cannot read pane %s: %s", r.run, s.block, unread)) end
    return
  end
  local kind, text = adapter.screen_wait(vt)
  if kind and s.state == "starting" then
    self:append(r, "screen", { type = "waiting", kind = kind, text = self.reduce.preview(text or "", 200), via = "screen" })
  elseif not kind and s.state == "waiting" then
    self:append(r, "screen", { type = "answered" })
  end
end

-- A harness without hooks or extensions says what it did in files of its own. Its adapter reads
-- them: report(snap, dir, now) gives the journal lines there are since it last did, and a function
-- to call once they are written. The adapter of one that reports for itself has no `report`.
function D:report(r)
  local s = r.snap
  if s.state == "queued" or not s.block then return end
  if r.reads == nil then r.reads = (self.ops.adapter(s.harness) or {}).report or false end
  if not r.reads then return end
  local lines, written = r.reads(s, (self.store.path(r.run, ""):gsub("/$", "")), self.clock())
  for _, line in ipairs(lines) do self:append(r, "ext", line) end
  if written then written() end
end

-- Ops -----------------------------------------------------------------------

local OPS = {}

function OPS.nudge(self, r)
  return self.ops.send(r.run, self.reduce.NUDGE, { nudge = true })
end

function OPS.carry_on(self, r)
  return self.ops.send(r.run, self.reduce.CARRY_ON, { carry_on = true })
end

function OPS.deliver(self, r, op)
  local how, code, message = self.ops.deliver(r.run, op.msg)
  -- Held: a command that the harness takes only at rest. Its turn comes.
  if how == "typed" or how == "held" then return true end
  -- A draft in the box, a box nobody could read, or a hand-over that failed: it was
  -- not typed. Look again next second, and say which once it has been too long.
  local why = (how == "draft" and "draft") or (code == "unreadable" and "unreadable") or "failed"
  self:catch_up(r)
  for _, m in ipairs(r.snap.messages or {}) do
    if m.msg == op.msg and m.status == "queued" and m.stuck ~= why and self.clock() >= op.stuck_after then
      self:append(r, "daemon", { type = "msg_stuck", msg = op.msg, why = why, text = why ~= "draft" and tostring(message or code) or nil })
    end
  end
  if how ~= "draft" then self:log(string.format("%s: deliver %s: %s: %s", r.run, op.msg, tostring(code), tostring(message))) end
  return true
end

function OPS.resume(self, r, op) return self.ops.resume(r.run, { msg = op.msg }) end
function OPS.exit(self, r, op)
  local ok, code, message = self.ops.exit(r.run, op.force)
  -- A harness whose process was ended says nothing itself.
  if ok and op.force and self.rexapi.at_shell(r.snap.block) then
    self:catch_up(r)
    self:heard(r, "terminal.program_resume_changed", { records = {}, reason = "ended" })
  end
  return ok, code, message
end
function OPS.close(self, r)
  local closed, code, message = self.ops.close(r.run)
  if closed == nil then return nil, code, message end
  return true -- false: it was closed already
end

-- Run fn unless it failed a moment ago. A failed resume or launch may have opened
-- a tab, so it must not be tried every second.
function D:attempt(r, name, fn)
  local now, f = self.clock(), r.failed[name]
  if f and now < f.at then return false end
  local ok, done, code, message = pcall(fn)
  if ok and done then
    r.failed[name] = nil
    return true
  end
  local why = ok and (tostring(code) .. (message and ": " .. tostring(message) or "")) or tostring(done)
  local wait = f and math.min(f.wait * 2, 60) or 5
  r.failed[name] = { at = now + wait, wait = wait, tries = (f and f.tries or 0) + 1 }
  self:log(r.run .. ": " .. name .. " failed: " .. why)
  return false, why, f == nil
end

-- A harness has a message within a second of its being typed. One that takes
-- longer may be in the box still, its Enter lost (seen once, DEV-21079).
function D:unsent(r)
  local now = self.clock()
  for _, m in ipairs(r.snap.messages or {}) do
    if m.status == "typed" and m.how == "typed" then
      local last = r.looked and r.looked.msg == m.msg and r.looked.at or self.reduce.epoch(m.typed)
      if now - last < D.UNSENT then return end
      r.looked = { msg = m.msg, at = now }
      -- As before typing: Enter would answer a prompt only Rex knows of yet.
      if r.snap.state == "waiting" or r.snap.alive ~= true or self:ask(r) then return end
      local how, code, message = self.ops.press_enter(r.run, m.msg)
      if not how then self:log(string.format("%s: enter %s: %s: %s", r.run, m.msg, tostring(code), tostring(message))) end
      self:catch_up(r)
      return
    end
  end
end

-- The pass ------------------------------------------------------------------

function D:pass(run)
  local r = self:load(run)
  self:catch_up(r)
  if not r.snap then return end -- no `created` line yet
  if r.missing or r.left then self:ask(r) end
  self:look(r)
  self:report(r)

  local due = self.reduce.due(r.snap, self.clock(), self.up)
  for _, op in ipairs(due.ops) do
    -- Keys would answer a permission prompt. Rex knows of one at once, the
    -- journal a moment later, so ask right before typing.
    if op.op == "deliver" and self:ask(r) then
      due = self.reduce.due(r.snap, self.clock(), self.up)
      break
    end
  end

  local lines = r.snap.lines
  for _, line in ipairs(due.lines) do self:append(r, "daemon", line) end
  self:catch_up(r)
  -- A line from someone else since `due` looked: its ops may be out of date. The
  -- next pass decides again.
  if r.snap.lines == lines + #due.lines then
    for _, op in ipairs(due.ops) do
      self:attempt(r, op.op, function() return OPS[op.op](self, r, op) end)
      self:catch_up(r)
    end
  end
  self:unsent(r)
  local settled = #due.lines == 0 and #due.ops == 0 and not due.next and r.snap.lines == lines
  self:save(r)
  if settled and self.reduce.TERMINAL[r.snap.state] then self:wind_up(r) end
end

-- Notices, the day's stream, state.json: in that order, so that being killed in
-- between repeats a line in the stream and loses nothing.
function D:save(r)
  local s = r.snap
  if s.state ~= r.state or s.reason ~= r.reason then
    self:append(r, "daemon", { type = "state", from = r.state, to = s.state, reason = s.reason })
  end
  for _, m in ipairs(r.snap.messages or {}) do
    if m.status == "delivered" and not r.told[m.msg] then
      self:append(r, "daemon", { type = "msg_delivered", msg = m.msg })
    end
  end
  if r.snap.lines == r.saved then return end
  for _, e in ipairs(r.unstreamed) do self.store.stream(e.line, e.at) end
  r.unstreamed = {}
  assert(self.store.save(r.run, r.snap))
  r.saved = r.snap.lines
end

-- Nothing is left to do or to wait for (`due` gave nothing, now or later).
function D:wind_up(r)
  local q = r.snap.queue or {}
  if (q.waiting or 0) > 0 or (q.typed or 0) > 0 then return end
  self.store.done(r.run)
  -- A line that arrived between the last read and the line above was announced by
  -- an index entry that has just been removed: put it back.
  if self:catch_up(r) > 0 then self.store.write(self.store.root() .. "/index/open/" .. r.run, "") end
  self.runs[r.run] = nil
end

-- Queued runs, oldest first, each when there is room for it.
function D:start_queued(open)
  for _, run in ipairs(open) do
    local r = self.runs[run]
    local s = r and r.snap
    -- `alive`: its harness has reported, so someone did open its tab.
    if s and s.state == "queued" and s.alive == nil
      and (s._.queued or self.clock() - self.reduce.epoch(s.created) >= D.QUEUE_GRACE) then
      local spec = self.store.read_json(self.store.path(run, "run.json"))
      -- Looked at again under the lock: a start may be taking the last place.
      if spec and self.ops.room(spec) and self.store.lock(1) then
        local ok, why, first = self:attempt(r, "launch", function()
          if not self.ops.room(spec) then return true end
          return self.ops.launch(run)
        end)
        self.store.unlock()
        if not ok and first then
          self:append(r, "daemon", { type = "note", text = self.reduce.preview("could not start: " .. why, 300) })
        end
        -- Left queued, it would hold up its job for ever.
        if not ok and why and r.failed.launch.tries >= D.LAUNCHES then
          self:append(r, "daemon", { type = "verdict", to = "failed", reason = "start", rule = "start", seen = r.snap.lines })
        end
        self:pass(run)
      end
    end
  end
end

-- Other programs ------------------------------------------------------------

local function expand(path) return (path:gsub("^~/", (os.getenv("HOME") or "") .. "/")) end

-- When a process started, as ps says it, or nil when there is none. Kept beside
-- the pid, so a number that now belongs to something else is not taken for ours.
local function born(pid)
  local r = rex.exec({ "/bin/ps", "-o", "lstart=", "-p", tostring(pid) }, { env = { LC_ALL = "C" }, timeout = 5 })
  local text = r and r.ok and r.stdout:gsub("^%s+", ""):gsub("%s+$", "") or ""
  return text ~= "" and text or nil
end

-- The pid in a pid file, if that process is still running.
function D:running(pidfile)
  local pid, when = (self.store.read(pidfile) or ""):match("^(%d+)\n([^\n]*)")
  if pid and born(pid) == when then return tonumber(pid) end
end

-- Start a program that outlives this script, its output appended to `log`.
-- `detach` gives it a process group of its own, so it can be ended whole.
function D:detach(argv, cwd, log, pidfile)
  local cmd = {
    "/bin/sh", "-c",
    'log=$1; shift; mkdir -p "$(dirname "$log")"; exec "$@" >>"$log" 2>&1 </dev/null', "sh", log,
  }
  for _, a in ipairs(argv) do cmd[#cmd + 1] = a end
  local h, err = rex.exec.start(cmd, {
    detach = true, stdout = false, stderr = false, cwd = cwd,
    env = { REX_BLOCK = false, REX_SESSION = false, DISPATCH_KEEPER = false, DISPATCH_RESTARTS = false },
  })
  if not h then return nil, err end
  self.store.write(pidfile, h.pid .. "\n" .. (born(h.pid) or "gone") .. "\n")
  return h.pid
end

-- `dispatch tick` at the top of each minute, unless the last is still running.
function D:tick(now)
  local minute = math.floor(now / 60)
  if self.at.minute == minute then return end
  local first = self.at.minute == nil
  self.at.minute = minute
  if first then return end -- just started: the next whole minute
  local config = self.store.config()
  if not config.tick then return end
  local bin = expand(config.app) .. "/bin/dispatch"
  if not self.store.exists(bin) then return end
  local pidfile = self.store.root() .. "/tick.pid"
  if self:running(pidfile) then return self:log("tick: the last one is still running") end
  local pid, err = self:detach({ bin, "tick" }, expand(config.app), self.store.root() .. "/tick.log", pidfile)
  if not pid then self:log("tick: " .. tostring(err)) end
end

local function healthy(url)
  local r = rex.exec({ "/usr/bin/curl", "-s", "-m", "3", "-o", "/dev/null", "-w", "%{http_code}", url }, { timeout = 5 })
  return r ~= nil and r.stdout == "200"
end

function D:keep_one(entry, now)
  local base = self.store.root() .. "/keep/" .. entry.name
  local pid = self:running(base .. ".pid")
  if pid and (not entry.health or healthy(entry.health)) then return end

  local starts = {}
  for t in (self.store.read(base .. ".starts") or ""):gmatch("%d+") do
    if now - tonumber(t) < D.STARTS_IN then starts[#starts + 1] = t end
  end
  if #starts >= D.STARTS then
    -- Left alone until ten minutes after the last of them.
    if not (self.store.read(base .. ".starts") or ""):find("left") then
      self.store.write(base .. ".starts", table.concat(starts, "\n") .. "\nleft\n")
      self.write_log("note: " .. entry.name .. " was started " .. #starts .. " times in ten minutes; leaving it alone for ten")
    end
    return
  end
  if (self.store.read(base .. ".starts") or ""):find("left") then
    local last = tonumber((self.store.read(base .. ".starts") or ""):match("(%d+)%s+left")) or 0
    if now - last < D.STARTS_IN then return end
    starts = {}
  end

  if pid then -- there, and not answering
    self.write_log(entry.name .. ": " .. entry.health .. " does not answer; ending " .. pid)
    rex.exec({ "/bin/kill", "-TERM", "--", "-" .. pid }, { timeout = 5 })
    for _ = 1, 10 do
      if not self:running(base .. ".pid") then break end
      rex.sleep(0.2)
    end
    rex.exec({ "/bin/kill", "-KILL", "--", "-" .. pid }, { timeout = 5 })
  end
  starts[#starts + 1] = tostring(math.floor(now))
  self.store.write(base .. ".starts", table.concat(starts, "\n") .. "\n")
  local argv = {}
  for i, a in ipairs(entry.command) do argv[i] = i == 1 and expand(a) or a end
  local new, err = self:detach(argv, entry.cwd and expand(entry.cwd), entry.log and expand(entry.log) or base .. ".log", base .. ".pid")
  self.write_log(entry.name .. (new and ": started, pid " .. new or ": could not start: " .. tostring(err)))
end

-- The clock -----------------------------------------------------------------

function D:beat()
  local me = self.me
  self.store.beat({
    pid = me.pid, started = me.started, beat = self.store.now(), api = 1,
    rex = me.rex, restarts = me.restarts or 0,
  })
end

local function since(self, what, now, every)
  if self.at[what] and now - self.at[what] < every then return false end
  self.at[what] = now
  return true
end

-- Once a second.
function D:second()
  local now = self.clock()
  if since(self, "beat", now, D.BEAT) then self:try("heartbeat", self.beat, self) end
  local ask = since(self, "ask", now, D.ASK)

  local ok, open = self:try("open runs", self.store.open)
  if not ok then return end
  local is_open = {}
  for _, run in ipairs(open) do
    is_open[run] = true
    local fine = self:try(run, function()
      if ask then
        local r = self:load(run)
        self:catch_up(r)
        self:ask(r)
      end
      self:pass(run)
    end)
    -- Start again from the files rather than from half a pass.
    if not fine then self.runs[run] = nil end
  end
  for run in pairs(self.runs) do
    if not is_open[run] then self.runs[run] = nil end
  end
  self:try("queued runs", self.start_queued, self, open)

  self:try("tick", self.tick, self, now)
  if since(self, "keep", now, D.KEEP) then
    local got, config = self:try("config", self.store.config)
    for _, entry in ipairs(got and config.keep or {}) do
      self:try("keep " .. tostring(entry.name), self.keep_one, self, entry, now)
    end
  end
end

-- As a script ---------------------------------------------------------------

-- The lock is the keeper's. A script whose keeper no longer holds it has been
-- replaced and must not go on beside its replacement.
local function lock_holder(store)
  return (store.read(store.root() .. "/daemon.lock/pid") or ""):match("%d+")
end

function D.main()
  local store = dofile(HERE .. "/store.lua")
  local keeper = os.getenv("DISPATCH_KEEPER")
  local holder = lock_holder(store)
  if keeper and holder ~= keeper or not keeper and holder and born(holder) then
    print("another listening script is running (keeper " .. tostring(holder) .. ")")
    rex.stop(0)
  end
  local rexapi = dofile(HERE .. "/rexapi.lua")
  local self = D.new({
    store = store, reduce = dofile(HERE .. "/reduce.lua"), ops = dofile(HERE .. "/ops.lua"), rexapi = rexapi,
    me = {
      -- Lua cannot ask for its own pid; a child can ask for its parent's.
      pid = tonumber((rex.exec({ "/bin/sh", "-c", "echo $PPID" }).stdout:match("%d+"))),
      started = store.now(), rex = rexapi.version(),
      restarts = tonumber(os.getenv("DISPATCH_RESTARTS") or "0"),
    },
  })
  for _, name in ipairs({
    "terminal.program_status_changed", "terminal.program_status_removed",
    "terminal.program_resume_changed", "block_closed",
  }) do
    rex.on(name, function(ctx, ev)
      local block = ctx.block_id or ev.block_id
      if not self:try(name, self.event, self, name, block, ev.payload or ev) then self.runs = {} end
    end)
  end
  rex.on("window_closed", function(ctx, ev)
    self:try("window_closed", rexapi.end_if_empty, ctx.session_id or ev.session_id)
  end)
  rex.on("session_destroyed", function(_, ev) self:try("session_destroyed", rexapi.forget_made, ev.session_id) end)
  self:try("empty sessions", rexapi.end_empty_sessions) -- emptied while nothing listened
  rex.every(1, function()
    if keeper and lock_holder(store) ~= keeper then
      self.write_log("the lock is another keeper's now; stopping")
      rex.stop(0)
    end
    self:second()
  end)
  self.write_log("listening, pid " .. tostring(self.me.pid) .. ", restarts " .. self.me.restarts)
end

-- The tests load this file for the table and drive it with their own clock.
if DISPATCH_DAEMON_TEST then return D end
D.main()
