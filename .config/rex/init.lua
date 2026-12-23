-- Rex configuration. Rex's default keys apply; this file only adds the
-- workflow keys. They run the scripts in ~/.bin, with one nvim per Rex
-- session (~/.bin/lib/nvim-session.sh).

local terminal = "com.superlogical.terminal"
local shell = terminal .. ".shell"

-- A Rex server restart brings panes back and re-runs the program each one
-- reported for that (Program Resume, OSC 7577) when a rule trusts it. Claude
-- Code's rule is built in; pi's is not yet in this Rex, and pi reports
-- "pi --session <id>" through ~/.pi/agent/extensions/rex.ts.
-- The Rex app reads this file too, and its Lua may not have rex.match: there
-- the rule is skipped rather than stopping the rest of the file.
if rex.match and rex.match.uuid then
  rex.set("resume.trust.pi", { command = { "pi", "--session", rex.match.uuid } })
end

-- This machine's name, the label of its Rex app (app_select.lua): cmd+j's
-- BOARD_APP.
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

-- A popup's block is labelled with its name, or "<name>@<tag>" for a kept
-- popup that records something about itself in the label (the board's
-- computer, below). True when `label` is one of popup `name`'s.
local function is_popup(label, name)
  return label == name or (label or ""):sub(1, #name + 1) == name .. "@"
end

-- Close every open popup called `name`; true when there was one.
local function close_popups(name)
  local view = rex.session.view{}
  local closed = false
  for _, window in ipairs(view and view.windows or {}) do
    for _, layer in ipairs(window.layers or {}) do
      local block = layer.blocks and layer.blocks[1]
      if layer.kind == "floating" and block and is_popup(block.label, name) then
        rex.session.close_layer{ layer_id = layer.layer_id }
        closed = true
      end
    end
  end
  return closed
end

-- Start popup `name` (labelled `label`, else `name`) over the window.
local function new_popup(ctx, name, title, command, margin, label)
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
      label = label or name,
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

-- A kept popup: its key minimizes it instead of closing it, and brings the
-- same one back, so it comes back where it was left, with its program still
-- running. Neither changes its size, so the program has nothing to redraw.
-- Pressed over another tab, it is taken from there and floated here.
-- Quitting the program inside still closes it, and the next press starts a
-- new one. One per session: a session with none starts its own.
--
-- `tag`, when given, is kept in the block's label ("<name>@<tag>"): a kept
-- popup whose tag isn't this press's is closed and a new one started, rather
-- than brought back. The board uses it for the computer it was opened on.
local function kept_popup(name, title, key, command, margin, tag)
  local bounds = { margin[2], margin[1], 1 - 2 * margin[2], 1 - 2 * margin[1] }
  local label = tag and (name .. "@" .. tag) or name
  rex.action{
    name = name,
    title = title,
    category = "Workflow",
    run = function(ctx)
      local view = rex.session.view{} or {}
      local window_id = ctx.window_id or view.active_window_id
      local done = false
      for _, window in ipairs(view.windows or {}) do
        for _, layer in ipairs(window.layers or {}) do
          local block = layer.blocks and layer.blocks[1]
          if layer.kind == "floating" and block and is_popup(block.label, name) and block.label ~= label then
            rex.session.close_layer{ layer_id = layer.layer_id }
          elseif layer.kind == "floating" and block and block.label == label then
            if window.window_id == window_id and not done then
              if layer.state == "minimized" then
                rex.session.set_layer_state{ layer_id = layer.layer_id, state = "normal", focus = true }
              else
                rex.session.set_layer_state{ layer_id = layer.layer_id, state = "minimized" }
              end
              done = true
            else
              rex.session.detach_block{ block_id = block.block_id }
            end
          end
        end
      end
      if done then
        return
      end
      -- Kept but not over this tab: a block floats only from a window's
      -- layout, so it is placed beside a tiled block and floated at once.
      local listed = rex.session.list_blocks{} or {}
      local kept
      for _, block in ipairs(listed.blocks or {}) do
        if block.placement == "detached" and block.label == label then
          kept = kept or block.block_id
        elseif block.placement == "detached" and is_popup(block.label, name) then
          rex.call("block.close", { session_id = ctx.session_id, block_id = block.block_id })
        end
      end
      local anchor
      for _, window in ipairs(view.windows or {}) do
        if window.window_id == window_id then
          for _, layer in ipairs(window.layers or {}) do
            if layer.kind ~= "floating" and layer.blocks and layer.blocks[1] then
              anchor = layer.blocks[1].block_id
              break
            end
          end
        end
      end
      if kept and anchor then
        local _, err = rex.session.move_block{ block_id = kept, anchor_block_id = anchor }
        if err == nil then
          local layer, ferr = rex.session.float_block{ block_id = kept, bounds = bounds }
          if ferr == nil and layer and layer.layer_id then
            rex.session.set_layer_state{ layer_id = layer.layer_id, state = "normal", focus = true }
            return
          end
        end
      end
      return new_popup(ctx, name, title, command, margin, label)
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

-- The board screen (~/Dev/board-screen), over any session. Only a view:
-- its runner (a background tab in the session "board", started below) posts
-- agents' replies, so closing the popup misses nothing and any number of
-- screens can be open.
--
-- Kept: cmd+j minimizes the screen and brings the same one back, where it
-- was left. `q` quits it, and the next cmd+j starts a new one (as when its
-- top line says a new version is out). A board tab would be steadier (no
-- blank frame on showing), but an app attached to another machine's session
-- can't be switched to a tab there: its "Go to Session" looks on its own
-- server.
--
-- BOARD_FROM is the pane the key was pressed in: v2 of the screen (its
-- docs/proposals/v2.md) opens on the issue whose agent runs there, so coming
-- back from an agent's chat lands on its card. v1 ignores it. Only a new
-- screen reads it: a kept one comes back where it was.
--
-- BOARD_APP is the computer the key was pressed on (this server's machine,
-- app_select.computer): enter on an agent sends that computer's Rex app to its tab
-- (DEV-19366). The board runs on the mini, and its `block focus` moves only
-- the mini server's focus; the laptop's app, attached to the mini's
-- sessions, keeps its own view until it is sent session.select. A screen
-- keeps the name it was started with, so the popup is kept per computer
-- (its label is "board@<computer>"): cmd+j on the other computer closes it
-- and starts a new screen there, which opens where the key was pressed
-- rather than where the old one was left (DEV-19475). Same computer: brought
-- back as it was.
kept_popup("board", "Board", "cmd+j", function(_, ctx)
  local argv = { "sh", "-c", 'exec "$HOME/Dev/board-screen/bin/board-screen"' }
  local env = {}
  if ctx.block_id then env[#env + 1] = "BOARD_FROM=" .. ctx.block_id end
  if app_select.computer then env[#env + 1] = "BOARD_APP=" .. app_select.computer end
  for i, pair in ipairs(env) do table.insert(argv, i, pair) end
  if #env > 0 then table.insert(argv, 1, "env") end
  return argv
end, { 0.04, 0.03 }, app_select.computer)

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

local function window_of(block_id)
  local list = rex.session.list_blocks{}
  for _, block in ipairs(list and list.blocks or {}) do
    if block.block_id == block_id then
      return block.window_id
    end
  end
  return nil
end

-- Hunk: the review lives in its own "hunk" tab (the one `hunk-open` uses, so
-- reviews opened by agents or lazygit's `I` land in the same place).
-- cmd+shift+g toggles between that tab and the one you came from; with no
-- review open it starts one of the working tree, in watch mode so it follows
-- edits and staging.
local hunk_label = "hunk"
local hunk_return_window = nil

local function show_window(ctx, window_id)
  rex.session.focus_window{ window_id = window_id }
  if ctx.client_id then
    rex.client.queue("session.select", { session_id = ctx.session_id, window_id = window_id })
  end
end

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

local function find_window(label)
  local view = rex.session.view{}
  for _, window in ipairs(view and view.windows or {}) do
    if window.label == label then
      return window.window_id
    end
  end
  return nil
end

local function window_exists(window_id)
  local view = rex.session.view{}
  for _, window in ipairs(view and view.windows or {}) do
    if window.window_id == window_id then
      return true
    end
  end
  return false
end

rex.action{
  name = "hunk",
  title = "Hunk review",
  category = "Workflow",
  run = function(ctx)
    local here = ctx.block_id and window_of(ctx.block_id)
    local hunk = find_window(hunk_label)

    -- On the review: go back.
    if hunk and here == hunk then
      if hunk_return_window and window_exists(hunk_return_window) then
        show_window(ctx, hunk_return_window)
      else
        rex.session.focus_previous_window{}
      end
      return
    end

    hunk_return_window = here
    if hunk then
      show_window(ctx, hunk)
      return
    end

    local foreground = focused_process(ctx)
    local created, err = rex.session.new_window{
      window_label = hunk_label,
      layout = rex.layout.block{
        flavor = shell,
        label = hunk_label,
        options = {
          command = popup_command({ "hunk-open", "--run", "diff", "--watch" }, { "NVIM_POPUP=" }),
          cwd = foreground.cwd,
        },
      },
    }
    if err ~= nil then
      error(err, 0)
    end
    if created and created.window_id then
      show_window(ctx, created.window_id)
    end
  end,
}
rex.bind("cmd+shift+g", "hunk")

-- Hunk reviews: cmd+shift+h makes the agent in the focused block the one that
-- gets Hunk review notes in this session (toggle; ~/.bin/hunk-listen). Same as
-- /hunk-listen in the agent, without spending a turn on it. Reviews that could
-- not be delivered earlier are pasted into the agent.
rex.action{
  name = "hunk_listen",
  title = "Hunk: send reviews to this agent",
  category = "Workflow",
  run = function(ctx)
    if not ctx.block_id then
      error("hunk_listen: no focused block", 0)
    end
    local result = rex.exec{
      "/usr/bin/env",
      "REX_SESSION=" .. ctx.session_id,
      "REX_BLOCK=" .. ctx.block_id,
      "HUNK_LISTEN_DELIVER=1",
      "/bin/sh", "-c",
      'export PATH="$HOME/.bin:$HOME/.local/bin:/opt/homebrew/bin:$PATH"; exec hunk-listen',
    }
    if not result.ok then
      error(result.stderr ~= "" and result.stderr or "hunk-listen failed", 0)
    end
    return result.stdout
  end,
}
rex.bind("cmd+shift+h", "hunk_listen")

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
