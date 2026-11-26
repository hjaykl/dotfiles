-- The few things board.lua (the palette actions) and dispatcher.lua (the automatic part) share:
-- this machine's settings, how to run `vb`, how to list ready tasks, and how to open a tab
-- running one session.
--
-- Rex has no web client in Lua, so everything here reaches the board the same way you do:
-- by running `vb`, through ./vb-as.
--
-- Used as:   local lib = dofile(HERE .. "/boardlib.lua")(HERE)
--            local lib = dofile(HERE .. "/boardlib.lua")(HERE, "/some/other/settings")

local SHELL = "com.superlogical.terminal.shell" -- Rex's name for "a terminal"
local HOME = os.getenv("HOME") or ""

-- Rex's server may have a shorter PATH than your terminal. `vb` needs node.
local PATH = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"

-- "~/Dev/x" is "/Users/you/Dev/x".
local function home(path)
  if path:sub(1, 2) == "~/" then return HOME .. path:sub(2) end
  return path
end

-- Read a settings file (settings.example explains it) into a table: { board_url = "…", … }.
-- The same rules as settings.sh: name=value, the first line for a name wins, # lines ignored.
local function read_settings(path)
  local f = io.open(path)
  if not f then error("no settings file at " .. path .. " (see settings.example)", 0) end
  local s = {}
  for line in f:lines() do
    local name, value = line:match("^([%w_]+)=(.*)$")
    if name and s[name] == nil then
      value = value:gsub("%s+$", "")
      if value ~= "" then s[name] = home(value) end
    end
  end
  f:close()
  return s
end

-- dir: the folder holding vb-as and agent-session.
-- settings_path: leave out for this machine's own (~/.config/vb/settings).
return function(dir, settings_path)
  settings_path = settings_path or os.getenv("VB_SETTINGS") or (HOME .. "/.config/vb/settings")
  local values = read_settings(settings_path)
  local lib = { dir = dir, settings_path = settings_path }

  -- One setting. With no default, a missing one is an error that names the file.
  -- lib.setting("channel")   lib.setting("rex_session", "board")
  function lib.setting(name, default)
    local v = values[name]
    if v == nil and default ~= nil then v = home(default) end
    if v == nil then error(settings_path .. " has no line starting " .. name .. "=", 0) end
    return v
  end

  -- Run `vb` as one of our callers. Returns what Rex's rex.exec returns: a table with
  -- ok, code, stdout and stderr. A refusal by the board is a result here, not an error.
  -- lib.run("agent", "tasks", "renew", "76") is: ./vb-as agent tasks renew 76
  -- VB_SETTINGS tells vb-as which settings file, so it talks to the same board we do.
  function lib.run(caller, ...)
    local r, err = rex.exec({ dir .. "/vb-as", caller, ... },
      { timeout = 15, env = { PATH = PATH, VB_SETTINGS = settings_path } })
    if r == nil then error("could not run vb: " .. tostring(err), 0) end
    return r
  end

  -- The same, for a command whose answer we need: adds --json, and returns it parsed.
  -- Fails loudly if the board refused or printed something else.
  function lib.vb(caller, ...)
    local argv = { ... }
    argv[#argv + 1] = "--json"
    local r = lib.run(caller, unpack(argv))
    if not r.ok then error("vb failed: " .. (r.stderr ~= "" and r.stderr or r.stdout), 0) end
    local data, bad = rex.json.decode(r.stdout)
    if data == nil then error("vb printed something that is not JSON: " .. tostring(bad), 0) end
    return data
  end

  -- The first line of a message, cut to a length that fits one row.
  function lib.first_line(text)
    local line = (text or ""):match("[^\r\n]+") or ""
    if #line > 90 then line = line:sub(1, 89) .. "…" end
    return line
  end

  -- The ready tasks, oldest first. Each is { id, text, owner, channel }.
  -- `channels` is the setting `channel` as written: one place to look or several, separated
  -- by spaces. Each is a channel (work), a prefix (work/ is every channel under work), or *
  -- for every channel the caller may read.
  -- `label` is optional: "run=auto" keeps only tasks carrying that label.
  function lib.ready_tasks(caller, channels, label)
    local tasks, seen = {}, {}
    for where in channels:gmatch("[^%s,]+") do
      local argv = { "tasks" }
      if where ~= "*" then argv[#argv + 1] = where end -- no channel means every channel
      argv[#argv + 1] = "--state"
      argv[#argv + 1] = "ready"
      if label then
        argv[#argv + 1] = "--label"
        argv[#argv + 1] = label
      end
      local data = lib.vb(caller, unpack(argv))
      for _, t in ipairs(data.tasks or {}) do
        local m = t.message
        local id = tostring(m.id)
        if not seen[id] then -- work/ and work/api would both list a task in work/api
          seen[id] = true
          tasks[#tasks + 1] = { id = id, text = m.text or "", owner = (m.task and m.task.owner) or "?", channel = m.channel or "?" }
        end
      end
    end
    -- IDs count up across the whole board, so the smallest is the oldest.
    table.sort(tasks, function(a, b) return (tonumber(a.id) or 0) < (tonumber(b.id) or 0) end)
    return tasks
  end

  -- Open a new tab running one session for one task: `./agent-session <id>` in a tab.
  -- Returns { task, window_id, block_id }.
  function lib.start_session(id, focus)
    local label = "task-" .. id
    local window, err = rex.session.new_window{
      focus = focus,
      window_label = label,
      layout = rex.layout.block{
        flavor = SHELL,
        label = label,
        options = {
          -- `env NAME=value command` runs the command with that one variable set, so
          -- agent-session reads the same settings file we did.
          command = { "/usr/bin/env", "VB_SETTINGS=" .. settings_path, dir .. "/agent-session", id },
          cwd = dir,
          exit = { on_completion = false }, -- keep the tab when the session ends, to read it
        },
      },
    }
    if err ~= nil then error("could not open a tab: " .. tostring(err), 0) end
    return { task = id, window_id = window.window_id, block_id = window.block_ids[1] }
  end

  return lib
end
