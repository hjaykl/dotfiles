-- The board screen in a tab of its own (cmd+j), and the way to the coordinator
-- (cmd+l). init.lua binds them. Test: test/board_tab.sh (DEV-67401).
--
-- One board tab per computer: in the session "board" of that computer's own
-- server, where its runner has a tab too. A key's action runs on the server of
-- the computer it was pressed on, so its app can always be sent there: only
-- another machine's session needs that machine's server to send it
-- (app_select.lua).
--
-- But what an action asks Rex (rex.call, rex.session) goes to the server of the
-- session he is in, which `ctx.server` names when it is another machine's. So
-- this server is then asked through the `rex` command: `own`, below.

---@diagnostic disable: undefined-global

local M = {}

local HOME = os.getenv("HOME") or ""
local HERE = debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*)/[^/]*$")
local app_select = dofile(HERE .. "/app_select.lua")

-- The label of the session, of the tab, and of the pane the screen runs in. The
-- tab is known by its pane's: he may name a tab as he likes.
local NAME = "board"
local SCREEN = HOME .. "/Dev/board-screen/bin/board-screen"
-- The tab cmd+j was last pressed in, for the way back.
local FROM = HOME .. "/.local/state/rex/board-from.json"

-- The first line of what a command said went wrong.
local function line(text)
  return ((text or ""):gsub("^%s*Error:%s*", ""):match("[^\n]+") or "no reason given")
end

local function decode(text)
  local ok, value = pcall(rex.json.decode, text or "")
  return ok and type(value) == "table" and value or nil
end

-- Calls a method of this computer's own server. Nil and why when it fails.
local function own(ctx, method, args)
  if not ctx.server then return rex.call(method, args or {}) end
  local argv = { app_select.rex, "api", "call", method }
  if args then argv[#argv + 1] = rex.json.encode(args) end
  local r, err = rex.exec(argv, { timeout = 5 })
  if not r then return nil, err end
  if not r.ok then return nil, line(r.stderr) end
  return decode(r.stdout) or {}
end

local function must(value, err)
  if err ~= nil or value == nil then error(line(tostring(err)), 0) end
  return value
end

-- The window of `view` that holds a block `is` says yes to, and that block.
-- `tiled` leaves out what floats over a window.
local function window_with(view, is, tiled)
  for _, window in ipairs(view and view.windows or {}) do
    for _, layer in ipairs(window.layers or {}) do
      if not (tiled and layer.kind == "floating") then
        for _, block in ipairs(layer.blocks or {}) do
          if is(block) then return window, block end
        end
      end
    end
  end
end

-- ---- the board's tab ---------------------------------------------------------

-- The board's tabs on this server, the oldest first (Rex's IDs sort by age), and
-- the session to start one in, if it is there. A session that can't be read is an
-- error, and not one without the tab: a second would be started.
local function tabs(ctx)
  local found, session = {}, nil
  for _, s in ipairs(must(own(ctx, "session.list")).sessions or {}) do
    if s.label == NAME then
      session = session or s.session_id
      for _, window in ipairs(must(own(ctx, "session.view", { session_id = s.session_id })).windows or {}) do
        local _, block = window_with({ windows = { window } }, function(b) return b.label == NAME end, true)
        if block then
          found[#found + 1] = { session = s.session_id, window = window.window_id, block = block.block_id, view = window }
        end
      end
    end
  end
  table.sort(found, function(a, b) return a.block < b.block end)
  return found, session
end

-- After a restart of Rex the tab comes back with a login shell in the screen's
-- place. That one isn't the board: it goes, unless he runs something in it or the
-- tab has another pane (an agent Rex brought back, say), and then nothing is
-- closed and it only loses the name. True when it was such a one.
local function was_left(ctx, tab)
  local at = { session_id = tab.session, block_id = tab.block }
  local process = own(ctx, "com.superlogical.terminal.process", at)
  if not (process and process.child and process.child.name == "login") then return false end
  local shared = window_with({ windows = { tab.view } }, function(b) return b.block_id ~= tab.block end)
  if not shared and ((process.foreground or {}).argv0 or ""):sub(1, 1) == "-" then
    own(ctx, "session.close_window", { session_id = tab.session, window_id = tab.window })
  else
    own(ctx, "session.set_block_label", { session_id = tab.session, block_id = tab.block, label = "shell" })
    own(ctx, "session.set_window_label", { session_id = tab.session, window_id = tab.window, label = "shell" })
  end
  return true
end

-- Starts the board's tab, in the background, and returns it: the app is sent to
-- it after.
--
-- BOARD_APP is this computer, the label of its Rex app: enter on an agent sends
-- that app to the agent's tab, on another machine too (DEV-19366). BOARD_FROM,
-- the pane cmd+j was pressed in, isn't passed: the screen reads it only when it
-- starts, and this one lives on.
--
-- `exec`: the screen's end (`q`) is the tab's, and the next cmd+j starts a new one.
local function start(ctx, session)
  local file = io.open(SCREEN)
  if not file then error("no board on this machine: " .. SCREEN .. " isn't there", 0) end
  file:close()
  local argv = { "/bin/sh", "-c",
    'export PATH="$HOME/.bin:$HOME/.local/bin:$HOME/.hunk/bin:/opt/homebrew/bin:$PATH"; exec "$@"', "sh", "/usr/bin/env" }
  if app_select.computer then argv[#argv + 1] = "BOARD_APP=" .. app_select.computer end
  argv[#argv + 1] = SCREEN
  local layout = { block = { flavor = "com.superlogical.terminal.shell", label = NAME, options = { command = argv, cwd = HOME } } }
  if session then
    local made = must(own(ctx, "session.new_window", { session_id = session, window_label = NAME, focus = false, layout = layout }))
    return { session = session, window = made.window_id, block = made.block_ids[1] }
  end
  -- The runner's own start makes the session too; here it is off, or not up yet.
  local made = must(own(ctx, "session.create", { label = NAME, initial_windows = { { window_label = NAME, layout = layout } } }))
  local window = made.initial_windows[1]
  return { session = made.session_id, window = window.window_id, block = window.block_ids[1] }
end

local function the_tab(ctx)
  local found, session = tabs(ctx)
  for _, tab in ipairs(found) do
    if not was_left(ctx, tab) then return tab end
  end
  -- Closing what a restart left may have ended the session.
  if #found > 0 then _, session = tabs(ctx) end
  local mine = start(ctx, session)
  -- Two presses at once may each have started one. Each looks again after, and
  -- gives up its own for an older one. A look that fails says nothing of that:
  -- in Rex 1.0.1 an action can't read a session it has just made.
  local ok, now = pcall(tabs, ctx)
  local oldest = ok and now[1]
  if oldest and oldest.block < mine.block then
    own(ctx, "session.close_window", { session_id = mine.session, window_id = mine.window })
    return oldest
  end
  return mine
end

local function keep_from(from)
  local text = rex.json.encode(from)
  local file = io.open(FROM, "w")
  if not file then
    rex.exec({ "/bin/mkdir", "-p", (FROM:match("^(.*)/")) }, { timeout = 3 })
    file = io.open(FROM, "w")
  end
  if file then
    file:write(text)
    file:close()
  end
end

-- Back to the tab he came from. When it is gone, or its machine is away, he stays.
local function back(ctx)
  local file = io.open(FROM)
  local from = file and decode(file:read("*a"))
  if file then file:close() end
  if not (from and from.session and from.window) then return end
  local function there(view)
    for _, window in ipairs(view and view.windows or {}) do
      if window.window_id == from.window then return true end
    end
  end
  if there((own(ctx, "session.view", { session_id = from.session }))) then
    rex.client.queue("session.select", { session_id = from.session, window_id = from.window })
  elseif from.server then
    -- Its app's name for that machine is the host's label; if not, any may have it.
    local hosts = app_select.hosts()
    for _, label in ipairs(hosts) do
      if label == from.server then hosts = { label } break end
    end
    local host, view = app_select.ask(hosts, { "api", "call", "session.view", rex.json.encode({ session_id = from.session }) })
    if host and there(decode(view)) then app_select.show(host, from.session, from.window) end
  end
end

-- cmd+j. In a popup over the board's tab he is in that tab too.
function M.toggle(ctx)
  local tab = the_tab(ctx)
  if not ctx.server and ctx.session_id == tab.session
    and window_with({ windows = { tab.view } }, function(b) return b.block_id == ctx.block_id end) then
    return back(ctx)
  end
  if ctx.session_id then
    local view = rex.session.view{} or {}
    local window = window_with(view, function(b) return b.block_id == ctx.block_id end)
    keep_from({
      server = ctx.server,
      session = ctx.session_id,
      window = window and window.window_id or view.active_window_id,
    })
  end
  rex.client.queue("session.select", { session_id = tab.session, window_id = tab.window })
end

-- ---- the coordinator ---------------------------------------------------------

-- This machine's board settings (board/settings.example).
local function settings()
  local said = {}
  local file = io.open(os.getenv("VB_SETTINGS") or HOME .. "/.config/vb/settings")
  if not file then error("no board on this machine: ~/.config/vb/settings isn't there", 0) end
  for text in file:lines() do
    local key, value = text:match("^([%w_]+)=(.-)%s*$")
    if key then said[key] = value end
  end
  file:close()
  return said
end

-- Who the coordinator is, as board-screen's src/leads.ts has it: the newest claim
-- (kind=lead) in the thread of the board's machines. `issue coordinator` writes it,
-- and can't be asked: with no arguments it makes the pane it runs in the one.
-- Returns its pane and its machine's name; nil when there is none.
local function claimed(me)
  local function read(...)
    local r, err = rex.exec({ HERE .. "/board/vb-as", me or "", "read", ... }, { timeout = 8 })
    local said = r and r.ok and decode(r.stdout)
    if not said then
      error("couldn't ask the board who the coordinator is: " .. (r and r.timed_out and "it doesn't answer" or line(r and r.stderr or err)), 0)
    end
    return said
  end
  local function is(message, kind)
    return type(message) == "table" and message.deleted ~= true and type(message.labels) == "table" and message.labels.kind == kind
  end
  local root, last
  for _, thread in ipairs(read("--label", "kind=machines", "--json").threads or {}) do
    if is(thread.message, "machines") and (not root or tonumber(thread.message.id) < tonumber(root)) then
      root, last = thread.message.id, thread.last
    end
  end
  if not root then return nil end
  if not is(last, "lead") then
    last = nil
    for _, reply in ipairs(read(root, "--json").replies or {}) do
      if is(reply, "lead") then last = reply end
    end
  end
  local labels = last and last.labels or {}
  return labels["rex.block"], (labels.machine or ""):match("/([a-z0-9-]+)%+?$")
end

-- cmd+l. Only the machine the claim names is asked, so one asleep holds up nothing.
function M.coordinator(ctx)
  local set = settings()
  local block, machine = claimed(set.me)
  if not block then
    error("there is no coordinator: `issue coordinator`, run in an agent's tab, makes it the one", 0)
  end
  local gone = "the coordinator's tab is gone: `issue coordinator` in another agent's tab makes it the one"

  if not machine or machine == set.machine then
    for _, s in ipairs(must(own(ctx, "session.list")).sessions or {}) do
      local window = window_with(own(ctx, "session.view", { session_id = s.session_id }), function(b) return b.block_id == block end)
      if window then
        own(ctx, "session.focus_block", { session_id = s.session_id, block_id = block })
        rex.client.queue("session.select", { session_id = s.session_id, window_id = window.window_id })
        return
      end
    end
    if machine then error(gone, 0) end
  end

  -- A host is called what its machine is. Where none is, any may have the pane.
  local hosts, known = app_select.hosts(), false
  for _, label in ipairs(hosts) do
    if label == machine then hosts, known = { label }, true break end
  end
  local host, said = app_select.ask(hosts, { "block", "inspect", block, "-s", block, "--json" })
  local at = host and decode(said)
  if not at then
    if machine and not known then
      error("the coordinator is on " .. machine .. ", which isn't one of this computer's `rex hosts`", 0)
    end
    if not machine or (said or ""):find("not found", 1, true) then error(gone, 0) end
    error("the coordinator is on " .. machine .. ", which doesn't answer", 0)
  end
  if not app_select.show(host, at.session_id, at.block and at.block.window_id) then
    error("the coordinator is on " .. host .. ", and this computer's Rex app couldn't be sent there", 0)
  end
  -- Its pane, in a tab that is split.
  rex.exec({ app_select.rex, "-S", host, "--timeout", "4s", "block", "focus", block, "-s", at.session_id }, { timeout = 5 })
end

return M
