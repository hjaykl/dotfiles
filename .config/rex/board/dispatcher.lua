-- The dispatcher: starts sessions by itself.
--
-- Run it:    "Board: Dispatcher On" in Rex's palette, or by hand:
--              rex do dispatcher.lua            (give the path to this file)
-- Stop it:   "Board: Dispatcher Off", or Ctrl-C. Sessions already working carry on; only new
--            ones stop being started.
--
-- It is a script, not part of Rex's config, because only a script may run on a timer. It
-- opens its tabs in the Rex session it was started in, and prints what it does.
--
-- The whole idea: every few seconds it ASKS the board two questions, and acts on the answers.
--
--   1. "How are the tasks I started sessions for?"   (look after what is running)
--   2. "Which tasks are ready, and mine to start?"   (start the next one, if there is room)
--
-- It asks; it does not listen for events. A ready task stays ready until someone claims it, so
-- nothing is missed while this script was off, and it keeps no bookmark.
--
-- What it never does: claim a task, or do any work. The session claims its own task.

local args = rex.args or {}
-- The folder this file is in, where vb-as and agent-session are too.
local HERE = debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*)/[^/]*$")

-- ---- settings ---------------------------------------------------------------------------------
-- Which board, and whose tasks, come from this machine's settings file, ~/.config/vb/settings
-- (settings.example explains it). It is read once, here: switch the dispatcher off and on
-- after changing it. settings=<file> names another one, for rehearsing on a throwaway board.
local lib = dofile(HERE .. "/boardlib.lua")(HERE, args.settings)
local BOARD = lib.setting("board_url") -- only to say which board, in the first line it prints
local CHANNEL = lib.setting("channel") -- where it looks for tasks: one channel or several
local LABEL = lib.setting("label") -- a task must carry this label to be started automatically
-- Whose tasks it will start. A task's text becomes instructions that run on this machine, so
-- this list is the safety gate. The board records a task's owner; a caller cannot fake it.
local OWNERS = {}
for owner in lib.setting("owners"):gmatch("[^%s,]+") do OWNERS[owner] = true end
local CALLER = lib.setting("worker") -- which caller this script reads the board as, and renews claims as
local STATE = lib.setting("state_dir", "~/.local/state/vb") -- where its two small files are
lib.setting("vb") -- not used here, but vb-as and agent-session need them: fail now if missing
lib.setting("work_dir")
local MAX = args.max or 1 -- sessions at once
local EVERY = args.every or 5 -- seconds between looks at the board
local GRACE = args.grace or 30 -- seconds a session keeps its tab after its task is settled
local START_WAIT = args.start_wait or 120 -- seconds a new session has to claim its task
local RENEW_EVERY = args.renew_every or 600 -- seconds between renewals of a working session's claim
local TRIES = 3 -- sessions it will start for one task before giving up on it

local TERMINAL = "com.superlogical.terminal"

-- ---- what it remembers ------------------------------------------------------------------------
-- One entry per task it started a session for:  mine["76"] = { window_id, block_id, started, … }
-- Only in memory. If the script restarts it starts empty, and re-finds its tabs (adopt, below).
local mine = {}
local tries = {} -- tries["76"] = how many sessions it has started for task 76
local gave_up = {} -- gave_up["76"] = true: it will not start another session for task 76

local function say(text) print(os.date("%H:%M:%S") .. "  " .. text) end

-- ---- small questions --------------------------------------------------------------------------

-- A task as the board sees it now: its state, and who holds it. nil if the board did not answer.
local function task_now(id)
  local ok, data = pcall(lib.vb, CALLER, "read", id)
  if not ok or not data.message or not data.message.task then return nil end
  return data.message.task
end

-- Is the program in this tab still running? (The tab stays after its program ends.)
local function alive(block_id)
  local p = rex.block.call(TERMINAL, "process", { block_id = block_id })
  return p ~= nil and p.child ~= nil and p.last_exit == nil
end

local function close_tab(entry)
  rex.session.close_window{ window_id = entry.window_id }
end

-- ---- question 1: look after the sessions it started -------------------------------------------
local function look_after(id, entry, now)
  local task = task_now(id)
  if task == nil then return end -- the board did not answer: look again next time
  local running = alive(entry.block_id)

  if task.state == "claimed" then
    entry.claimed = true
    entry.settled = nil -- working (again): it does not lose its tab
    if running then
      -- Working. Keep its claim from running out while it works.
      if now - entry.renewed >= RENEW_EVERY then
        local r = lib.run(CALLER, "tasks", "renew", id, "--lease", "1h")
        entry.renewed = now
        if r.ok then
          say("#" .. id .. ": claim renewed")
        else
          -- Often harmless: the session settled the task between our two questions. Only
          -- worth a line if the task is still claimed.
          local again = task_now(id)
          if again and again.state == "claimed" then say("#" .. id .. ": could not renew the claim") end
        end
      end
    else
      -- The session is gone and still holds the task: it died. Give the task back at once
      -- instead of leaving it locked until the lease runs out. (This works because `vb` keeps
      -- a claim's secret in a file on this machine, ~/.config/board/claims, so this script's
      -- `vb` holds the same claim the dead session did.)
      if (tries[id] or 0) >= TRIES then
        -- A failed task is not ready, so it is not started again. If its owner reopens it, it
        -- gets one more session per reopen.
        lib.run(CALLER, "tasks", "fail", id, "the dispatcher started " .. TRIES .. " sessions and each one died")
        say("#" .. id .. ": " .. TRIES .. " sessions died on this task. Task failed. Its owner can reopen it")
      else
        lib.run(CALLER, "tasks", "release", id)
        say("#" .. id .. ": the session died holding the task. Task released")
      end
      close_tab(entry)
      mine[id] = nil
    end
    return
  end

  if task.state == "ready" and not entry.claimed then
    -- A new session that has not claimed yet. Give it time, then stop waiting for it.
    if not running then
      say("#" .. id .. ": the session ended without claiming the task")
      close_tab(entry)
      mine[id] = nil
    elseif now - entry.started >= START_WAIT and not entry.warned then
      entry.warned = true
      say("#" .. id .. ": the session is open but has not claimed the task. Look at its tab")
    end
    return
  end

  -- Anything else means the session is done with the task for now: it completed it, failed it,
  -- or held it for a person (blocked). A session does not exit by itself, it sits at its
  -- prompt, so after a short wait close its tab. A blocked task gets a fresh session when its
  -- owner unblocks it, which carries on from the thread.
  if entry.settled == nil then
    entry.settled = now
    say("#" .. id .. ": " .. task.state .. (task.blocked and (" (" .. tostring(task.blocked.reason) .. ")") or ""))
  elseif now - entry.settled >= GRACE then
    close_tab(entry)
    mine[id] = nil
    say("#" .. id .. ": tab closed")
  end
end

-- ---- question 2: start the next one, if there is room -----------------------------------------
local function busy()
  local n = 0
  for _, entry in pairs(mine) do
    if entry.settled == nil then n = n + 1 end -- working, or about to
  end
  return n
end

local function start_next(now)
  if busy() >= MAX then return end
  for _, t in ipairs(lib.ready_tasks(CALLER, CHANNEL, LABEL)) do
    if busy() >= MAX then return end
    -- Not one it already has a session for, not one it gave up on, and only from a trusted owner.
    if mine[t.id] == nil and not gave_up[t.id] and t.id:match("^%d+$") then
      if OWNERS[t.owner] then
        local s = lib.start_session(t.id, false) -- false: never take your view to the new tab
        tries[t.id] = (tries[t.id] or 0) + 1
        mine[t.id] = { window_id = s.window_id, block_id = s.block_id, started = now, renewed = now }
        say("#" .. t.id .. ": session started, from " .. t.channel .. " (" .. lib.first_line(t.text):sub(1, 50) .. ")")
      elseif not gave_up[t.id] then
        gave_up[t.id] = true -- say it once, then ignore it
        say("#" .. t.id .. ": not started. It is labelled " .. LABEL .. " but was made by " .. t.owner)
      end
    end
  end
end

-- ---- when it starts: find sessions an earlier run of this script left working -----------------
-- A tab labelled task-<id> in this session, whose program is running and whose task is claimed.
local function adopt()
  local view = rex.session.list_blocks{}
  for _, b in ipairs((view and view.blocks) or {}) do
    local id = (b.label or ""):match("^task%-(%d+)$")
    if id and mine[id] == nil and alive(b.block_id) then
      local task = task_now(id)
      local now = os.time()
      if task and task.state == "claimed" then
        mine[id] = { window_id = b.window_id, block_id = b.block_id, started = now, renewed = now, claimed = true }
        say("#" .. id .. ": found a session already working. Looking after it")
      elseif task and task.state ~= "ready" and args.switched then
        -- Its task was settled while the dispatcher was off. In the dispatcher's own session
        -- (started by the switch), tidy it like any other. Started by hand in your session, it
        -- leaves such tabs alone: they may be ones you opened yourself.
        mine[id] = { window_id = b.window_id, block_id = b.block_id, started = now, renewed = now, claimed = true }
        say("#" .. id .. ": found a tab whose task was settled while the dispatcher was off")
      end
    end
  end
end

-- ---- the loop ---------------------------------------------------------------------------------
local function look()
  local now = os.time()
  for id, entry in pairs(mine) do look_after(id, entry, now) end
  start_next(now)
end

-- A look that fails (the board is down, say) must not stop the dispatcher. Say what went
-- wrong, once, and try again at the next look.
local trouble = nil
local function tick()
  local ok, err = pcall(look)
  if ok then
    if trouble then say("the board answers again") end
    trouble = nil
  elseif tostring(err) ~= trouble then
    trouble = tostring(err)
    say("could not look at the board, will keep trying: " .. trouble:sub(1, 200))
  end
end

-- ---- only one at a time ------------------------------------------------------------------------
-- Two dispatchers would each start a session for the same task. So a running dispatcher keeps a
-- small file fresh (it writes the time into it at every look), and a second one that finds the
-- file fresh stops at once. The palette's On and Off (board.lua) read the same file.
rex.exec({ "/bin/mkdir", "-p", STATE }, { timeout = 5 })
local ALIVE = STATE .. "/dispatcher-alive"
local function last_beat()
  local f = io.open(ALIVE)
  if not f then return 0 end
  local t = tonumber(f:read("*l") or "") or 0
  f:close()
  return t
end
local function beat()
  local f = io.open(ALIVE, "w")
  if f then
    f:write(tostring(os.time()), "\n")
    f:close()
  end
end
if os.time() - last_beat() < 3 * EVERY then
  say("another dispatcher is already running (its file " .. ALIVE .. " is fresh). Stopping")
  rex.stop(1)
end

-- ---- being switched off -----------------------------------------------------------------------
-- "Board: Dispatcher Off" leaves a note: the file below. At every look this script checks for
-- it. Finding it, it says so and ends. If the switch started it (switched=true), it also closes
-- its own tab, so that no tab means off. Started by hand in your own terminal, it leaves the tab.
local STOP = STATE .. "/dispatcher-stop"
os.remove(STOP) -- a note left before this start no longer applies
local function own_window()
  local view = rex.session.list_blocks{}
  for _, b in ipairs((view and view.blocks) or {}) do
    if b.block_id == rex.block_id then return b.window_id end
  end
  return nil
end
local function asked_to_stop()
  local f = io.open(STOP)
  if not f then return false end
  f:close()
  return true
end
local function switch_off()
  os.remove(STOP)
  os.remove(ALIVE)
  say("switched off. Sessions already working carry on")
  if args.switched then
    local w = own_window()
    if w then rex.session.close_window{ window_id = w } end
  end
  rex.stop(0)
end

say("dispatcher on: " .. BOARD)
say("looking in " .. CHANNEL .. ", label " .. LABEL .. ", up to " .. MAX .. " at once, looking every " .. EVERY .. "s")
do
  local names = {}
  for owner in pairs(OWNERS) do names[#names + 1] = owner end
  table.sort(names)
  say("starts tasks made by: " .. table.concat(names, ", "))
end
beat()
pcall(adopt)
tick()
rex.every(EVERY, function()
  if asked_to_stop() then switch_off() end
  beat()
  tick()
end)
