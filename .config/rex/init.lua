-- Rex configuration. Rex's default keys apply; this file only adds the
-- workflow keys. They run the scripts in ~/.bin, with one nvim per Rex
-- session (~/.bin/lib/nvim-session.sh).

local terminal = "com.superlogical.terminal"
local shell = terminal .. ".shell"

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
-- focused process that returns one; `env` is a list of "NAME=value".
--
-- Two Rex limitations shape this:
--   * A layer's terminal is as big as the whole window whatever the layer's
--     size, so a smaller layer cuts the program off. The layer therefore
--     covers the window, and a program that should look smaller draws its own
--     inset (see `picker` below).
--   * A layer's default background is drawn see-through. Only cells where
--     the program paints a background colour itself are solid.
--
-- Its key is a toggle: pressed while the popup is open, it closes it.

-- Close every open popup called `name`; true when there was one.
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

local function open_popup(ctx, name, title, command, env)
  if close_popups(name) then
    return
  end
  local foreground = focused_process(ctx)
  local argv = command
  if type(command) == "function" then
    argv = command(foreground)
  end
  -- REX_CLIENT: rex commands the popup runs (such as switching session)
  -- act on the app the key was pressed in.
  local popup_env = { unpack(env or {}) }
  if ctx.client_id then
    popup_env[#popup_env + 1] = "REX_CLIENT=" .. ctx.client_id
  end
  local layer, err = rex.session.new_layer{
    bounds = { x = 0, y = 0, w = 1, h = 1 },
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

local function popup(name, title, key, command, env)
  rex.action{
    name = name,
    title = title,
    category = "Workflow",
    run = function(ctx)
      return open_popup(ctx, name, title, command, env)
    end,
  }
  rex.bind(key, name)
end

-- fzf pickers: fzf draws itself as a bordered panel inset from the window
-- edges and paints its own background, so it looks like a solid, smaller
-- popup. `margin` is fzf's --margin (vertical,horizontal).
local function picker(margin)
  return {
    "FZF_DEFAULT_OPTS=--margin " .. margin .. " --border rounded"
      .. " --color bg:#161b22,gutter:#161b22,preview-bg:#161b22,border:#484f58",
  }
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

-- cmd+o: a file under the focused pane's folder, opened in the session's
-- nvim. A folder with more files than the palette takes gets the fzf popup
-- (nvim-pick-files) instead. `file=PATH` opens that file without asking.
rex.action{
  name = "pick_files",
  title = "Files -> nvim",
  category = "Workflow",
  args = { file = "string?" },
  run = function(ctx, args)
    local cwd = focused_process(ctx).cwd
    if not cwd then
      error("pick_files: no focused terminal", 0)
    end
    local file = args.file
    if not file then
      local items = {}
      local listed = script(ctx, {
        "fd", "--type", "f", "--hidden", "--no-ignore-vcs",
        "--exclude", ".git", "--exclude", "node_modules",
      }, cwd)
      for path in listed:gmatch("[^\n]+") do
        items[#items + 1] = { id = path, icon = "document" }
        if #items > PICK_LIMIT then
          return open_popup(ctx, "pick_files", "Files -> nvim", { "nvim-pick-files" }, picker("15%,10%"))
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

popup("grep","Grep -> nvim", "cmd+s", { "nvim-grep" }, picker("7%,5%"))

-- Worktrees as sessions (~/.bin/wt-ui, on ~/.bin/wt): the repos open in any
-- session, by worktree; go to one, make one, remove one. Usable from any
-- session.
popup("worktrees", "Worktrees", "cmd+;", { "wt-ui" }, picker("10%,6%"))

-- Sidebars: one block per session, shown as a split beside the focused
-- block, on the left. The key brings it to the tab you are in, or hides it if it is
-- already there. Hiding detaches the block, so the program keeps running and
-- comes back as you left it; quitting the program ends it, and the next press
-- starts a new one in the focused block's directory.
--
-- They open at half the width: the Rex app resets every new split to half
-- whatever ratio it is created with, so asking for less only makes it jump.
-- Files opened from them go to the session's nvim and the sidebar stays.

local function find_block(label)
  local list = rex.session.list_blocks{}
  for _, block in ipairs(list and list.blocks or {}) do
    if block.label == label then
      return block
    end
  end
  return nil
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

-- Sidebars share the left of the tab: showing one hides any other sidebar in
-- this tab and takes its place.
local sidebars = {}

local function placed_sidebar_in(window_id, except)
  local list = rex.session.list_blocks{}
  for _, block in ipairs(list and list.blocks or {}) do
    if sidebars[block.label] and block.label ~= except
      and block.placement == "placed" and block.window_id == window_id then
      return block
    end
  end
  return nil
end

-- `command` is a function of the focused process that returns the argv.
local function sidebar(name, title, key, command)
  sidebars[name] = true
  rex.action{
    name = name,
    title = title,
    category = "Workflow",
    run = function(ctx)
      if not ctx.block_id then
        error(name .. ": no focused block", 0)
      end
      local window_id = window_of(ctx.block_id)
      local block = find_block(name)

      -- Already in this tab: hide it.
      if block and block.placement == "placed" and block.window_id == window_id then
        local _, err = rex.session.detach_block{ block_id = block.block_id }
        if err ~= nil then
          error(err, 0)
        end
        return
      end

      -- Another sidebar here: put this one beside it, then hide it, so this
      -- one ends up in its place.
      local other = placed_sidebar_in(window_id, name)
      local anchor = other and other.block_id or ctx.block_id

      if not block then
        local foreground = focused_process(ctx)
        local _, err = rex.session.new_split{
          anchor_id = anchor,
          direction = "horizontal",
          side = "before",
          ratio = 0.5,
          focus = true,
          layout = rex.layout.block{
            flavor = shell,
            label = name,
            options = {
              -- NVIM_POPUP empty: opening a file must not close the sidebar.
              command = popup_command(command(foreground), { "NVIM_POPUP=" }, title),
              cwd = foreground.cwd,
            },
          },
        }
        if err ~= nil then
          error(err, 0)
        end
        block = find_block(name)
      else
        -- Hidden, or in another tab: bring it here.
        local _, err = rex.session.move_block{
          block_id = block.block_id,
          anchor_block_id = anchor,
          direction = "horizontal",
          side = "before",
          ratio = 0.5,
        }
        if err ~= nil then
          error(err, 0)
        end
      end

      if other then
        rex.session.detach_block{ block_id = other.block_id }
      end
      if block then
        rex.session.focus_block{ block_id = block.block_id }
      end
    end,
  }
  rex.bind(key, name)
end

-- Started from the nvim block, Yazi opens on the file being
-- edited.
sidebar("yazi", "Yazi", "cmd+e", function(foreground)
  local from_nvim = (foreground.name or ""):lower() == "nvim"
  return { "nvim-yazi", foreground.cwd or "", from_nvim and "nvim" or "" }
end)

sidebar("lazygit", "Lazygit", "cmd+g", function()
  return { "lazygit" }
end)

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

-- Agents that need you: cmd+j goes to the next one, cmd+shift+j back, across
-- every session. "Need you" is the status programs report (OSC 7501; Claude
-- Code does): waiting on you first, then failed, then finished and unseen.
-- Working and idle agents are skipped. It focuses the agent's pane, so you
-- land in its tab. The cmd+; popup (wt-ui) shows the same states.
local agent_urgency = { blocked = 3, error = 2, done = 1 }

local function agents_needing_you()
  local found = {}
  local list = rex.call("session.list", {})
  for si, s in ipairs(list and list.sessions or {}) do
    rex.call("session.attach", { session_id = s.session_id })
    local blocks = rex.call("session.list_blocks", { session_id = s.session_id })
    for bi, b in ipairs(blocks and blocks.blocks or {}) do
      local st = rex.block.call(terminal, "program_status", { session_id = s.session_id, block_id = b.block_id })
      local best = 0
      for _, r in ipairs(st and st.records or {}) do
        best = math.max(best, agent_urgency[r.state] or 0)
      end
      if best > 0 then
        found[#found + 1] = {
          session_id = s.session_id, block_id = b.block_id, window_id = b.window_id,
          urgency = best, order = si * 10000 + bi,
        }
      end
    end
  end
  table.sort(found, function(a, b)
    if a.urgency ~= b.urgency then return a.urgency > b.urgency end
    return a.order < b.order
  end)
  return found
end

local function jump_agent(ctx, step)
  local found = agents_needing_you()
  if #found == 0 then
    error("No agents need you", 0)
  end
  -- From the pane you're in, if it's one of them; else start at the top.
  local at = 0
  for i, a in ipairs(found) do
    if a.block_id == ctx.block_id then at = i end
  end
  local i
  if at == 0 then
    i = step > 0 and 1 or #found
  else
    i = (at - 1 + step) % #found + 1
  end
  local a = found[i]
  if a.block_id == ctx.block_id then
    return
  end
  rex.call("session.focus_block", { session_id = a.session_id, block_id = a.block_id })
  if ctx.client_id then
    rex.client.queue("session.select", { session_id = a.session_id, window_id = a.window_id })
  end
  return { session_id = a.session_id, block_id = a.block_id }
end

rex.action{
  name = "next_agent",
  title = "Next agent that needs you",
  category = "Workflow",
  run = function(ctx) return jump_agent(ctx, 1) end,
}
rex.action{
  name = "previous_agent",
  title = "Previous agent that needs you",
  category = "Workflow",
  run = function(ctx) return jump_agent(ctx, -1) end,
}
rex.bind("cmd+j", "next_agent")
rex.bind("cmd+shift+j", "previous_agent")
