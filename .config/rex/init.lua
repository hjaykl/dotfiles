-- Rex configuration. Rex's default keys apply; this file only adds the
-- workflow keys. They run the scripts in ~/.bin, with one nvim per Rex
-- session (~/.bin/lib/nvim-session.sh).

local terminal = "com.superlogical.terminal"
local shell = terminal .. ".shell"

-- Which programs a Rex restart may run again in the panes it brings back.
dofile((os.getenv("HOME") or "") .. "/.config/rex/resume_trust.lua")

-- This machine's Rex app, and the other servers it reaches: cmd+ctrl+1 to 9.
local app_select = dofile((os.getenv("HOME") or "") .. "/.config/rex/app_select.lua")

local function shell_quote(value)
  return "'" .. value:gsub("'", "'\\''") .. "'"
end

-- Blocks created from Lua do not get the login-shell PATH, so put the tool
-- directories on PATH before running the command. NVIM_POPUP makes the
-- scripts hold errors on screen and close the popup when they hand over to
-- nvim or Hunk.
--
-- `title` becomes the terminal's title, which the sidebar shows; without one
-- it shows the program, which for most of these is just "bash". It is set a
-- moment after the program starts: the app drops a title once a newer
-- program takes over the terminal, and setting it before the exec counted
-- as the shell's.
local function popup_command(argv, env, title)
  local parts = {}
  for _, pair in ipairs(env or {}) do
    parts[#parts + 1] = shell_quote(pair)
  end
  for _, arg in ipairs(argv) do
    parts[#parts + 1] = shell_quote(arg)
  end
  local set_title = ""
  if title then
    -- Twice: some programs take longer to become the terminal's program.
    local osc = "printf '\\033]2;%s\\007' " .. shell_quote(title) .. " >/dev/tty"
    set_title = "{ sleep 0.3; " .. osc .. "; sleep 1; " .. osc .. "; } & "
  end
  return {
    "/bin/sh",
    "-c",
    'export NVIM_POPUP=1 PATH="$HOME/.bin:$HOME/.local/bin:$HOME/.hunk/bin:/opt/homebrew/bin:$PATH"; '
      .. set_title .. 'exec /usr/bin/env ' .. table.concat(parts, " "),
  }
end

-- The focused terminal's foreground process (cwd, name), so popups open where
-- the key was pressed. More reliable than `pwd`: no shell integration needed.
local function focused_process(ctx)
  if not ctx.block_id then
    return {}
  end
  local process, err = rex.block.call(terminal, "process", { block_id = ctx.block_id })
  if err ~= nil or not process or not process.foreground then
    return {}
  end
  return process.foreground
end

-- A popup: a floating layer over the window that runs one command and
-- disappears when it exits. `command` is an argv list, or a function of the
-- focused process and the action's context that returns one. `margin` is how
-- far the layer sits from the window's edges, as { vertical, horizontal }
-- fractions of its height and width.
--
-- Its key is a toggle: pressed while the popup is open, it closes it.

-- Close every open popup called `name` (its block's label); true when there
-- was one.
local function close_popups(name)
  local view = rex.session.view{}
  local closed = false
  for _, window in ipairs(view and view.windows or {}) do
    for _, layer in ipairs(window.layers or {}) do
      local block = layer.blocks and layer.blocks[1]
      if layer.kind == "floating" and block and block.label == name then
        rex.session.close_layer{ layer_id = layer.layer_id }
        closed = true
      end
    end
  end
  return closed
end

-- Start popup `name` over the window.
local function new_popup(ctx, name, title, command, margin)
  local foreground = focused_process(ctx)
  local argv = command
  if type(command) == "function" then
    argv = command(foreground, ctx)
  end
  -- REX_CLIENT: rex commands the popup runs (such as switching session)
  -- act on the app the key was pressed in.
  local popup_env = {}
  if ctx.client_id then
    popup_env[#popup_env + 1] = "REX_CLIENT=" .. ctx.client_id
  end
  local layer, err = rex.session.new_layer{
    bounds = { x = margin[2], y = margin[1], w = 1 - 2 * margin[2], h = 1 - 2 * margin[1] },
    focus = true,
    layout = rex.layout.block{
      flavor = shell,
      label = name,
      options = {
        command = popup_command(argv, popup_env, (title:gsub(" %->.*$", ""))),
        cwd = foreground.cwd,
      },
    },
  }
  if err ~= nil then
    error(err, 0)
  end
  return layer
end

local function open_popup(ctx, name, title, command, margin)
  if close_popups(name) then
    return
  end
  return new_popup(ctx, name, title, command, margin)
end

local function popup(name, title, key, command, margin)
  rex.action{
    name = name,
    title = title,
    category = "Workflow",
    run = function(ctx)
      return open_popup(ctx, name, title, command, margin)
    end,
  }
  rex.bind(key, name)
end

-- Files and buffers are picked in Rex's own palette (rex.ui.pick) rather
-- than an fzf popup. The palette takes a fixed list of at most 2,000 items,
-- with no preview.

-- Run one of the ~/.bin scripts for the action's session and return what it
-- printed. Not in a popup, so NVIM_POPUP and REX_BLOCK are cleared.
local function script(ctx, argv, cwd)
  local home = os.getenv("HOME") or ""
  local result, err = rex.exec(argv, {
    cwd = cwd,
    timeout = 20,
    env = {
      REX_SESSION = ctx.session_id,
      REX_BLOCK = false,
      NVIM_POPUP = false,
      PATH = home .. "/.bin:" .. home .. "/.local/bin:/opt/homebrew/bin:"
        .. (os.getenv("PATH") or "/usr/bin:/bin"),
    },
  })
  if not result then
    error(err, 0)
  end
  if not result.ok then
    error(result.stderr ~= "" and result.stderr or (argv[1] .. " failed"), 0)
  end
  return result.stdout
end

local PICK_LIMIT = 2000

-- The file or folder shown by the focused explorer pane, and its layer: the
-- file browser's selection, or the file in the viewer opened from it (its title
-- is the file's name; the folder is the browser's). Nil in any other pane.
local function explorer_item(ctx)
  if not ctx.block_id then return nil end
  local function call(block_id, method)
    return rex.call("block.method", { session_id = ctx.session_id, block_id = block_id, method = method }) or {}
  end
  local view = rex.session.view{} or {}
  for _, window in ipairs(view.windows or {}) do
    for _, layer in ipairs(window.layers or {}) do
      local focused, browser
      for _, block in ipairs(layer.blocks or {}) do
        if block.block_id == ctx.block_id then focused = block end
        if block.flavor == "com.superlogical.fs.browser" then browser = block end
      end
      if focused and focused.flavor == "com.superlogical.fs.browser" then
        local items = call(focused.block_id, "selected").items
        return items and items[1], layer
      elseif focused and browser and focused.flavor == "com.superlogical.viewer.file" then
        local name = call(focused.block_id, "title").title
        local folder = (call(browser.block_id, "pwd").pwd or ""):match("^file://[^/]*(/.*)$")
        if not name or name == "" or not folder then return nil end
        folder = folder:gsub("%%(%x%x)", function(hex) return string.char(tonumber(hex, 16)) end)
        return { kind = "file", path = folder:gsub("/$", "") .. "/" .. name }, layer
      end
    end
  end
  return nil
end

-- cmd+o: a file under the focused pane's folder, opened in the session's
-- nvim. A folder with more files than the palette takes gets the fzf popup
-- (nvim-pick-files) instead. `file=PATH` opens that file without asking.
rex.action{
  name = "pick_files",
  title = "Files -> nvim",
  category = "Workflow",
  args = { file = "string?" },
  run = function(ctx, args)
    -- In the explorer (cmd+e): the highlighted file, or a pick from the
    -- highlighted folder. A popup explorer closes once the file is open.
    local item, layer = explorer_item(ctx)
    local cwd = item and (item.kind == "directory" and item.path or item.path:match("^(.*)/[^/]*$"))
      or focused_process(ctx).cwd
    if not cwd then
      error("pick_files: no focused terminal", 0)
    end
    local file = args.file or (item and item.kind == "file" and item.path) or nil
    if not file then
      local items = {}
      local listed = script(ctx, {
        "fd", "--type", "f", "--hidden", "--no-ignore-vcs",
        "--exclude", ".git", "--exclude", "node_modules",
      }, cwd)
      for path in listed:gmatch("[^\n]+") do
        items[#items + 1] = { id = path, icon = "document" }
        if #items > PICK_LIMIT then
          return open_popup(ctx, "pick_files", "Files -> nvim", { "nvim-pick-files" }, { 0.15, 0.10 })
        end
      end
      file = rex.ui.pick{
        title = "Files",
        placeholder = "Open in nvim",
        items = items,
      }
      if file == nil then
        return
      end
    end
    script(ctx, { "nvr", file }, cwd)
    if layer and layer.kind == "floating" then
      rex.session.close_layer{ layer_id = layer.layer_id }
    end
  end,
}
rex.bind("cmd+o", "pick_files")

-- cmd+/: a buffer of the session's nvim, most recently used first. Nothing
-- happens when no nvim is running. `buffer=NUMBER` switches without asking.
rex.action{
  name = "pick_buffers",
  title = "Buffers -> nvim",
  category = "Workflow",
  args = { buffer = "integer?" },
  run = function(ctx, args)
    local buffer = args.buffer
    if not buffer then
      local items = {}
      for line in script(ctx, { "nvim-pick-buffers", "list" }):gmatch("[^\n]+") do
        local bufnr, name = line:match("^(%d+)\t([^\t]*)")
        if bufnr then
          items[#items + 1] = { id = bufnr, title = name, icon = "document" }
        end
      end
      if #items == 0 then
        return
      end
      buffer = rex.ui.pick{
        title = "Buffers",
        placeholder = "Switch to in nvim",
        items = items,
      }
      if buffer == nil then
        return
      end
    end
    script(ctx, { "nvim-pick-buffers", "switch", tostring(buffer) })
  end,
}
rex.bind("cmd+/", "pick_buffers")

-- cmd+e: Rex's file browser as a popup, in the focused pane's folder. From the
-- nvim block it opens on the file being edited. Enter shows a file in Rex's
-- viewer; cmd+o opens it in nvim (pick_files, above). A server without the
-- browser (before 1.1.0, such as the mini's 1.0.1) gets Yazi instead.
local browser_flavor = "com.superlogical.fs.browser"

-- Move the browser's selection to `path`, once its folder has loaded. Run from
-- a timer, after the action: the browser starts when the app shows it.
local function select_in_browser(session_id, block_id, path)
  local function call(method)
    return rex.call("block.method", { session_id = session_id, block_id = block_id, method = method })
  end
  local function selected()
    local got = call("selected")
    local item = got and got.items and got.items[1]
    return item and item.path
  end
  local at
  for _ = 1, 40 do
    at = selected()
    if at then break end
    rex.sleep(0.05)
  end
  for _ = 1, 500 do
    if not at or at == path then return end
    call("select_next")
    local now = selected()
    if now == at then return end
    at = now
  end
end

rex.action{
  name = "explorer",
  title = "Files",
  category = "Workflow",
  run = function(ctx)
    if close_popups("explorer") or close_popups("yazi") then
      return
    end
    local foreground = focused_process(ctx)
    local from_nvim = (foreground.name or ""):lower() == "nvim"
    local folder, file = foreground.cwd, nil
    if from_nvim then
      local ok, out = pcall(script, ctx, {
        "bash", "-c",
        '. "$HOME/.bin/lib/nvim-session.sh"; nvim --server "$(nvs_sock)" --remote-expr "expand(\'%:p\')" </dev/null; true',
      })
      file = ok and out:match("^(/[^\n]+)") or nil
      local found = file and io.open(file)
      if found then
        found:close()
        folder = file:match("^(.*)/[^/]*$")
      else
        file = nil
      end
    end
    local layer, err = rex.session.new_layer{
      bounds = { x = 0.08, y = 0.10, w = 0.84, h = 0.80 },
      focus = true,
      layout = rex.layout.block{
        flavor = browser_flavor,
        label = "explorer",
        options = { working_dir = folder },
      },
    }
    if err ~= nil then
      return new_popup(ctx, "yazi", "Yazi", { "nvim-yazi", foreground.cwd or "", from_nvim and "nvim" or "" }, { 0.10, 0.08 })
    end
    if file then
      for _, block in ipairs((rex.session.list_blocks{} or {}).blocks or {}) do
        if block.layer_id == layer.layer_id and block.flavor == browser_flavor then
          local session_id, block_id = ctx.session_id, block.block_id
          rex.after(0.05, function() select_in_browser(session_id, block_id, file) end)
        end
      end
    end
  end,
}
rex.bind("cmd+e", "explorer")

popup("grep", "Grep -> nvim", "cmd+s", { "nvim-grep" }, { 0.07, 0.05 })

-- Worktrees as sessions (~/.bin/wt-ui, on ~/.bin/wt): the repos open in any
-- session, by worktree; go to one, make one, remove one. Usable from any
-- session.
popup("worktrees", "Worktrees", "cmd+;", { "wt-ui" }, { 0.10, 0.06 })

-- Lazygit is a popup too, and starts anew each time. Opening a file from it
-- (lazygit-edit), or a Hunk review, closes the popup and goes there.
popup("lazygit", "Lazygit", "cmd+g", { "lazygit" }, { 0.05, 0.04 })

-- The board screen (~/Dev/board-screen), in a tab of its own: cmd+j goes there
-- from any session, and back. cmd+l goes to the coordinator's tab, whichever
-- machine it is on. board_tab.lua explains both. Only a view: the board's
-- runner (a background tab of the same session, started below) posts agents'
-- replies, so closing the tab misses nothing.
local board_tab = dofile((os.getenv("HOME") or "") .. "/.config/rex/board_tab.lua")
rex.action{
  name = "board",
  title = "Board",
  description = "The board's tab, started if there is none; from that tab, back to the one you came from.",
  category = "Workflow",
  run = board_tab.toggle,
}
rex.bind("cmd+j", "board")
rex.action{
  name = "coordinator",
  title = "Coordinator",
  description = "The tab of the agent that is the board's coordinator, on whichever machine it runs.",
  category = "Workflow",
  run = board_tab.coordinator,
}
rex.bind("cmd+l", "coordinator")

-- The board's runner (~/Dev/board-screen): it posts agents' replies, runs
-- reviews and lands approvals, so it must be up whenever Rex is, screen open
-- or not. Each time the server loads this file (when it starts, and on
-- `rex config reload`) it runs `issue runner start --wait`, which waits for
-- the server to answer and starts the runner in a background tab of the
-- session "board" unless one already runs (its lock decides). A runner whose
-- tab is closed starts its own replacement; the screen starts one too if it
-- finds none. Detached, so it outlives the load; what it says goes to
-- ~/.local/state/board-screen/start.log.
--
-- Only the starting is done from ~/Dev/board-screen. The runner itself runs
-- from its own checkout (~/.local/state/board-screen/runner-checkout, pinned
-- to the last version known good), under a supervisor that restarts it after
-- a crash, and moves itself to new code after a merge: nothing here needs
-- reloading for that. `issue runner restart` (gr in the screen) restarts it.
do
  local home = os.getenv("HOME") or ""
  local issue = home .. "/Dev/board-screen/bin/issue"
  local found = io.open(issue)
  if found and rex.exec and rex.exec.start then
    found:close()
    local rex_dir = home .. "/Library/Application Support/com.superlogical.rex/RexServer/Versions/Current/Rex Server.app/Contents/MacOS"
    -- A start that fails is no reason to stop loading the rest of this file.
    pcall(rex.exec.start, {
      "/bin/sh", "-c",
      'log="${XDG_STATE_HOME:-$HOME/.local/state}/board-screen"; mkdir -p "$log"; '
        -- Node from nvm, where there is no other: the runner and its tests need it.
        .. 'lib="$HOME/.bin/lib/node-path.sh"; [ -r "$lib" ] && . "$lib"; '
        .. 'exec "$0" runner start --wait >>"$log/start.log" 2>&1',
      issue,
    }, {
      detach = true,
      env = {
        PATH = rex_dir .. ":" .. home .. "/.bin:" .. home .. "/.local/bin:/opt/homebrew/bin:/usr/bin:/bin",
        REX_SESSION = false,
        REX_BLOCK = false,
        REX_CLIENT = false,
      },
    })
  end
end

-- What this machine's board-screen says of its own agents, for the board on
-- another machine, which asks each of `rex hosts` for it. board_here.lua
-- explains the answer: "{}" when there is no board-screen here.
rex.action{
  name = "board_here",
  title = "Board: This Machine's Agents",
  description = "What this machine's board-screen says of its own agents, as the JSON text it printed.",
  category = "Board",
  run = function()
    local home = os.getenv("HOME") or ""
    return dofile(home .. "/.config/rex/board_here.lua").answer(home)
  end,
}

-- cmd+ctrl+1 to 9: that session, in sidebar order (this Mac's, then each
-- host's), on the tab it was last on. Not cmd+shift: macOS keeps 3, 4 and 5
-- for screenshots. Not cmd+opt: those are AeroSpace's workspaces.
rex.action{
  name = "goto_session",
  title = "Go to Session Number",
  category = "Workflow",
  args = { index = "integer" },
  run = function(_, args)
    local session_id = app_select.session_at(args.index)
    if type(session_id) == "string" then
      rex.client.queue("session.select", { session_id = session_id })
    end
  end,
}
for index = 1, 9 do
  rex.bind("cmd+ctrl+[Digit" .. index .. "]", "goto_session", { index = index })
end

-- Board actions: turn tasks on a Vercel Board into Claude Code sessions in Rex tabs
-- ("Board: Start a Task…", "Board: Dispatcher On", "Board: Dispatcher Off").
-- board/board.lua explains them. Which board is per machine: ~/.config/vb/settings
-- (board/settings.example). With no settings file the actions load and say so when used.
dofile((os.getenv("HOME") or "") .. "/.config/rex/board/board.lua")

-- Coding agents, the same for Claude Code and pi: list, start, message, and
-- see them across branches and PRs (cmd+shift+f). agents/init.lua
-- explains them.
dofile((os.getenv("HOME") or "") .. "/.config/rex/agents/init.lua")

-- The dispatcher (~/.config/rex/dispatch): one way to run an agent in a tab
-- and learn what became of it, for scheduled jobs, the `dispatch` command and
-- any agent (the `dispatch` skill). Its actions (dispatch_*) load here. The
-- waiting and the timers are its listening script's (dispatch/daemon.lua),
-- which has no tab: keeper.sh keeps it running for as long as the server
-- runs, and runs `dispatch tick` each minute. This starts the keeper,
-- detached, each time the file loads; all but the first find its lock held
-- and stop. Both logs: ~/.local/state/dispatch/daemon.log. Each in a pcall:
-- a broken dispatcher is no reason to stop loading the rest of this file.
do
  local home = os.getenv("HOME") or ""
  local ok, err = pcall(dofile, home .. "/.config/rex/dispatch/init.lua")
  if not ok then
    io.stderr:write("dispatch: not loaded: " .. tostring(err) .. "\n")
  elseif rex.exec and rex.exec.start then
    local rex_dir = home .. "/Library/Application Support/com.superlogical.rex/RexServer/Versions/Current/Rex Server.app/Contents/MacOS"
    pcall(rex.exec.start, { home .. "/.config/rex/dispatch/keeper.sh" }, {
      detach = true,
      stdout = false,
      stderr = false,
      env = {
        PATH = rex_dir .. ":" .. home .. "/.bin:" .. home .. "/.local/bin:/opt/homebrew/bin:/usr/bin:/bin",
        REX_SESSION = false,
        REX_BLOCK = false,
        REX_CLIENT = false,
      },
    })
  end
end
