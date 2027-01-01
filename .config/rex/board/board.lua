-- Board actions for Rex: turn tasks on a Vercel Board (@vercel/board) into Claude Code
-- sessions in Rex tabs. You pick a task and Rex starts a session on it, or the dispatcher
-- starts them by itself.
--
-- The steps from a task to a working session, and which file does each:
--   1. choose a task                  you, from a list in the palette (this file)
--   2. make a folder for the work     agent-session
--   3. write the first message        agent-brief.md
--   4. open a tab running Claude Code this file (through boardlib.lua)
--   5. claim the task and do it       the session itself
--   6. renew the claim and watch      dispatcher.lua, when it is running
--
-- Nothing in this file runs unattended. That is dispatcher.lua, which this file only switches
-- on and off.
--
-- This file is loaded by ~/.config/rex/init.lua, so its actions are in Rex's palette:
--   "Board: Start a Task…"      pick a ready task, start a session on it
--   "Board: Dispatcher On"      start sessions by themselves (dispatcher.lua)
--   "Board: Dispatcher Off"     stop doing that
-- After editing it, run `rex config reload` on the machine Rex's server runs on.
-- (A picker only works for an action loaded that way, not for `rex do board.lua --action …`.)
--
-- Which board, which callers and which channel are not in this file. They are in this
-- machine's settings file, ~/.config/vb/settings (settings.example explains it). Each action
-- reads it when you use it, so a change there needs no reload, and a machine with no settings
-- file still loads this file: the actions say what is missing when used.
-- Every action takes settings=<file> to use another one, for rehearsing on a throwaway board.

local HOME = os.getenv("HOME") or ""
-- The folder this file is in, where vb-as, agent-session and the other Lua files are too.
local HERE = debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*)/[^/]*$")

-- The shared helpers, with the settings read fresh.
local function kit(settings) return dofile(HERE .. "/boardlib.lua")(HERE, settings) end

-- The ready tasks, as rows for the palette. Read as you (the setting `me`), because the list
-- is for you.
local function rows(lib)
  local out = {}
  for _, t in ipairs(lib.ready_tasks(lib.setting("me"), lib.setting("channel"))) do
    out[#out + 1] = {
      id = t.id,
      title = "#" .. t.id .. "  " .. lib.first_line(t.text),
      -- Whose task it is. A task's text becomes instructions for a session, so this matters.
      subtitle = t.channel .. " · made by " .. t.owner,
      icon = "tag",
    }
  end
  return out
end

rex.action{
  name = "board_start_task",
  title = "Board: Start a Task…",
  description = "Pick a ready task from the board and start a Claude Code session on it in a new tab.",
  category = "Board",
  keywords = "agent session dispatcher vb",
  -- With `id`, nobody is asked. That is how a script can call it.
  args = { id = "string?", focus = "boolean?", settings = "string?" },
  run = function(ctx, args)
    local lib = kit(args.settings)
    local channel = lib.setting("channel")
    local id = args.id
    if id == nil then
      local list = rows(lib)
      if #list == 0 then error("no ready tasks in " .. channel, 0) end
      local why
      id, why = rex.ui.pick{
        title = "Start a session on which task?",
        placeholder = "Filter ready tasks in " .. channel,
        confirm = "Start session",
        items = list,
      }
      if id == nil then
        if why == "cancelled" then return end
        -- No picker could be shown (for example `unsupported`: no connected Rex app can show
        -- one). Say what the list was, so the task can be named with id= instead.
        local lines = {}
        for _, row in ipairs(list) do lines[#lines + 1] = "  " .. row.title end
        error("could not show the picker (" .. tostring(why) .. "). Ready tasks:\n"
          .. table.concat(lines, "\n") .. "\nStart one by number: add id=<number> to the command", 0)
      end
    end
    -- The ID becomes part of a command line and a folder name.
    if not tostring(id):match("^%d+$") then error("a task's ID is a number, like 26", 0) end
    local focus = args.focus
    if focus == nil then focus = true end
    return lib.start_session(tostring(id), focus)
  end,
}

-- ---- the dispatcher's switch --------------------------------------------------------------------
-- The automatic part is dispatcher.lua, a script. This file only switches it on and off.
--
--   On    opens a tab labelled board-dispatcher that runs the script. The tab is the indicator,
--         and what it prints is the log.
--   Off   leaves a note (a small file) asking it to stop. The script finds the note at its next
--         look, within a few seconds, says so, closes its own tab and ends.
--
-- Off works by a note, not by closing the tab from here, because an action in Rex's config can
-- only reach tabs in the session it was run in, and the dispatcher lives in a session of its own.
--
-- That session is the setting `rex_session` ("board" unless changed). The dispatcher opens its
-- task tabs beside its own tab, so give it a session nothing else arranges tabs in.
--
-- The note, and the file that says "a dispatcher is running", are in the setting `state_dir`
-- (~/.local/state/vb unless changed).
local TAB = "board-dispatcher"

-- The `rex` command. Rex's server may not have it on its PATH, so name the file.
local REX = HOME .. "/Library/Application Support/com.superlogical.rex/RexServer/Versions/Current/Rex Server.app/Contents/MacOS/rex"

local function state_dir(lib) return lib.setting("state_dir", "~/.local/state/vb") end

-- Is a dispatcher running? It writes the time into a file at every look (see dispatcher.lua).
local function dispatcher_alive(state)
  local f = io.open(state .. "/dispatcher-alive")
  if not f then return false end
  local t = tonumber(f:read("*l") or "") or 0
  f:close()
  return os.time() - t < 15
end

local function session_exists(label)
  local list = rex.call("session.list")
  for _, s in ipairs((list and list.sessions) or {}) do
    if s.label == label then return true end
  end
  return false
end

rex.action{
  name = "board_dispatcher_on",
  title = "Board: Dispatcher On",
  description = "Start sessions by themselves for ready tasks that carry the label and were made by an owner named in this machine's settings.",
  category = "Board",
  keywords = "agent session start automatic switch",
  args = { settings = "string?" },
  run = function(ctx, args)
    local lib = kit(args.settings)
    local state = state_dir(lib)
    local session = lib.setting("rex_session", "board")
    -- Fail now, here, if a setting the dispatcher needs is missing, not later in its tab.
    for _, name in ipairs{ "board_url", "vb", "worker", "owners", "channel", "label", "work_dir" } do
      lib.setting(name)
    end
    if dispatcher_alive(state) then error("the dispatcher is already on", 0) end
    rex.exec({ "/bin/mkdir", "-p", state }, { timeout = 5 })
    os.remove(state .. "/dispatcher-stop") -- an old request to stop no longer applies

    -- Open the tab with the `rex` command itself, which can reach any session:
    --   rex window new board-dispatcher -s board --focus=false --keep-open -- rex do dispatcher.lua switched=true settings=…
    -- or, when there is no such session, make it with this as its first tab, so no spare shell is in it:
    --   rex session new board --window board-dispatcher --keep-open -- rex do …
    -- `switched=true` tells the script it was started by this switch, so it closes its own tab
    -- when it is switched off.
    local new = not session_exists(session)
    local argv = new and { REX, "session", "new", session, "--window", TAB, "--json" }
      or { REX, "window", "new", TAB, "-s", session, "--focus=false" }
    for _, a in ipairs{ "--keep-open", "-c", HERE, "--", "rex", "do", HERE .. "/dispatcher.lua", "switched=true",
      "settings=" .. lib.settings_path } do argv[#argv + 1] = a end
    local r, err = rex.exec(argv, { timeout = 15 })
    if r == nil then error("could not run rex: " .. tostring(err), 0) end
    if not r.ok then error("could not start the dispatcher: " .. r.stderr, 0) end
    -- A session made here ends with its last tab.
    local made = new and rex.json.decode(r.stdout)
    if made then dofile(HERE .. "/../agents/lib.lua").note_made(made.session_id) end
    return { dispatcher = "on", session = session, board = lib.setting("board_url") }
  end,
}

rex.action{
  name = "board_dispatcher_off",
  title = "Board: Dispatcher Off",
  description = "Stop starting sessions. Sessions already working carry on.",
  category = "Board",
  keywords = "agent session stop automatic switch",
  args = { settings = "string?" },
  run = function(ctx, args)
    local state = state_dir(kit(args.settings))
    if not dispatcher_alive(state) then error("the dispatcher is already off", 0) end
    local f, err = io.open(state .. "/dispatcher-stop", "w")
    if not f then error("could not leave the note to stop: " .. tostring(err), 0) end
    f:write("stop\n")
    f:close()
    return { dispatcher = "stopping at its next look, within a few seconds" }
  end,
}

-- For a quick look from a terminal, with no palette:  rex do board.lua list=true
-- (rex.args exists only when this file is run as a script.)
if rex.args and rex.args.list then
  return rows(kit(rex.args.settings))
end
