-- Every call the dispatcher makes into Rex. When Rex changes, this is the one
-- file to change: nothing else in dispatch/ uses rex.call, rex.block.call or
-- rex.layout, or reads a pane's screen.
--
-- Loaded by ops.lua, so it runs both inside an action and in the listening
-- script. Functions that can fail in an expected way return nil, code, message.
--
-- What Rex does that is easy to get wrong (found on 0.1.0-preview.25):
--   * ctx.session_id is nil in an action called by `rex do` from outside any
--     of this server's panes. "The caller's session" may not exist.
--   * Methods on a session (and on its blocks) only work once the connection
--     has attached to it, and an action is attached to its own session only.
--     So everything here goes through at(), which finds the session and
--     attaches.
--   * Two writes to a pane made one after the other usually reach the program
--     as one read. Escape followed by "/exit" is then Alt+/ and "exit". See
--     pause().
--   * An action's answer can't hold a JSON null or an empty list: nil fields
--     are left out, and an empty table prints as {}.

---@diagnostic disable: undefined-global

local HERE = debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*)/[^/]*$")
local lib = dofile(HERE .. "/../agents/lib.lua")
local app_select = dofile(HERE .. "/../app_select.lua")

local M = {}

local TERMINAL = lib.TERMINAL
local SHELLS = { zsh = true, bash = true, sh = true, fish = true, dash = true, ksh = true, nu = true }
local SPLITS = {
  right = { "horizontal", "after" }, left = { "horizontal", "before" },
  below = { "vertical", "after" }, above = { "vertical", "before" },
}
M.SPLITS = SPLITS

-- A block id with its prefix: "block:…" whether or not it was given.
function M.block_id(block)
  if not block or block == "" then return nil end
  return block:find(":", 1, true) and block or ("block:" .. block)
end

-- ---- sessions and panes ----------------------------------------------------

-- The session a pane is in, or nil when the pane is gone.
function M.session_of(block)
  if not block or block == "" then return nil end
  return lib.session_of(block) -- attaches to each session it looks in
end

-- Call a terminal method on a pane wherever it is. nil, message on failure.
local function term(block, method, args)
  local sid = M.session_of(block)
  if not sid then return nil, "no such pane: " .. tostring(block) end
  local a = { session_id = sid, block_id = block }
  for k, v in pairs(args or {}) do a[k] = v end
  return rex.block.call(TERMINAL, method, a)
end

function M.find_session(name) return lib.find_session(name) end

-- For the listening script: sessions made for an agent end with their last tab.
M.end_if_empty, M.forget_made = lib.end_if_empty, lib.forget_made
function M.end_empty_sessions()
  local list = rex.call("session.list", {})
  for _, s in ipairs(list and list.sessions or {}) do M.end_if_empty(s.session_id) end
end

-- The first session there is: where a run goes when nobody said.
function M.first_session()
  local list = rex.call("session.list", {})
  local s = list and list.sessions and list.sessions[1]
  return s and s.session_id or nil
end

function M.exists(block) return M.session_of(block) ~= nil end

-- The ids of the panes in a session.
function M.blocks(session)
  local out = {}
  rex.call("session.attach", { session_id = session })
  local r = rex.call("session.list_blocks", { session_id = session })
  for _, b in ipairs(r and r.blocks or {}) do out[#out + 1] = b.block_id end
  return out
end

-- How many tabs a session has.
function M.tabs(session)
  rex.call("session.attach", { session_id = session })
  local view = rex.call("session.view", { session_id = session })
  return #(view and view.windows or {})
end

-- The tab a pane is in: its window id, or nil.
function M.window_of(block)
  local sid = M.session_of(block)
  local r = sid and rex.call("session.list_blocks", { session_id = sid })
  for _, b in ipairs(r and r.blocks or {}) do
    if b.block_id == block then return b.window_id end
  end
  return nil
end

-- Open a login-shell tab (or a split beside `anchor`) and type `input` into it.
-- o = { session, new_session, label, cwd, input, focus, split, anchor, ratio }.
-- `session` is an id or a label; left out, the first session. A new_session that
-- exists already is used; one made here ends when its last tab closes. Returns { block, window, session }.
function M.open(o)
  local layout = rex.layout.block{
    flavor = TERMINAL .. ".shell",
    label = o.label,
    options = { cwd = o.cwd, initial_input = o.input and (o.input .. "\r") or nil },
  }
  local session, r, err
  if o.new_session then
    session = M.find_session(o.new_session)
    if not session then
      -- Creating a session moves no view: an app shows it only when asked to.
      local made
      made, err = rex.call("session.create", {
        label = o.new_session,
        initial_windows = { { window_label = o.label, layout = layout } },
      })
      if not made then return nil, "rex_failed", "Rex would not make the session: " .. tostring(err) end
      lib.note_made(made.session_id)
      local w = made.initial_windows and made.initial_windows[1] or {}
      return { block = w.block_ids and w.block_ids[1], window = w.window_id, session = made.session_id }
    end
  elseif o.split then
    session = M.session_of(o.anchor)
    if not session then return nil, "rex_failed", "there is no pane " .. tostring(o.anchor) .. " to split beside" end
  elseif o.session then
    session = M.find_session(o.session)
    if not session then return nil, "no_session", "no Rex session called " .. o.session .. " (new_session= makes one)" end
  else
    session = M.first_session()
    if not session then return nil, "no_session", "Rex has no sessions (new_session= makes one)" end
  end

  rex.call("session.attach", { session_id = session })
  local focus = o.focus == true
  if o.split then
    local how = SPLITS[o.split]
    r, err = rex.call("session.new_split", {
      session_id = session, anchor_id = o.anchor, direction = how[1], side = how[2],
      ratio = o.ratio or 0.5, layout = layout, focus = focus,
    })
  else
    r, err = rex.call("session.new_window", {
      session_id = session, window_label = o.label, layout = layout, focus = focus,
    })
  end
  local block = r and r.block_ids and r.block_ids[1]
  if not block then return nil, "rex_failed", "Rex would not open the pane: " .. tostring(err) end
  return { block = block, window = r.window_id or M.window_of(block), session = session }
end

-- Close a pane (and its tab, when it is the last pane in it).
function M.close(block)
  local sid = M.session_of(block)
  if not sid then return nil, "no such pane: " .. tostring(block) end
  local _, err = rex.call("block.close", { session_id = sid, block_id = block })
  if err ~= nil then return nil, tostring(err) end
  return true
end

-- Move the view to a pane. Only dispatch_open and the pickers may call this.
-- `client` is who asked (ctx.client_id). When that is a Rex app it is also told
-- to show the session. The `rex` command is a client too, and can't be: asking
-- it fails the whole action. A caller outside Rex that wants an app moved to
-- another session names the app with `rex do -C <client>`. A session on
-- another machine (the laptop's app attached to the mini's) is shown by that
-- machine's server, to the app named like this machine (app_select.lua,
-- DEV-19366): the client asking can't look it up through this server.
function M.focus(block, client)
  local sid = M.session_of(block)
  if not sid then return nil, "no such pane: " .. tostring(block) end
  local window = M.window_of(block)
  local _, err = rex.call("session.focus_block", { session_id = sid, block_id = block })
  if err ~= nil then return nil, tostring(err) end
  if client and app_select.select(sid, window) then return true end
  local apps = client and rex.call("client.list", { kinds = { "app" } })
  for _, c in ipairs(apps and apps.clients or {}) do
    if c.client_id == client then rex.client.queue("session.select", { session_id = sid, window_id = window }) end
  end
  return true
end

-- ---- typing ----------------------------------------------------------------

-- A short pause between keys. An action has no rex.sleep, but the pause can't
-- be left out there: Escape and the keys after it would arrive in one read and
-- be taken for an Alt key (seen with a raw reader, 2026-12-19: writes of
-- "\27" and "/exit" from an action came in as "\27/exit"). rex.exec does wait
-- inside an action, and the server goes on handling everything else meanwhile.
-- Never long: an action is cut off at 30 s.
local function pause(seconds)
  seconds = math.min(tonumber(seconds) or 0, 1)
  if seconds <= 0 then return end
  if rex.sleep then rex.sleep(seconds) else rex.exec({ "/bin/sleep", tostring(seconds) }, { timeout = 3 }) end
end

local function write(block, data)
  local _, err = term(block, "write", { data = data })
  if err ~= nil then return nil, tostring(err) end
  return true
end

-- One message into a harness's input box: a bracketed paste, so many lines are
-- one message, then Enter. In one write: a listening script killed between two
-- would leave the text in the box unsent, a "draft" every later message waits for.
function M.type(block, text) return write(block, "\27[200~" .. text .. "\27[201~\r") end

local KEYS = { escape = "\27", enter = "\r", ["ctrl+c"] = "\3", ["ctrl+d"] = "\4" }

-- An adapter's exit_keys: { { key = "escape" }, { wait = 0.3 }, { text = "/exit" }, … }.
function M.keys(block, list)
  for _, k in ipairs(list or {}) do
    if k.wait then
      pause(k.wait)
    else
      local data = k.text or KEYS[k.key or ""]
      if not data then return nil, "unknown key: " .. tostring(k.key) end
      local ok, err = write(block, data)
      if not ok then return nil, err end
    end
  end
  return true
end

-- A command line and Enter, into a pane that is at its shell. Ctrl+U first: a
-- half-typed command there must not be run with ours joined on.
function M.line(block, text) return write(block, "\21" .. text .. "\r") end

-- ---- what a pane shows and runs --------------------------------------------

-- The end of what the pane shows (its screen, some scrollback), as VT text; nil
-- and why when it can't be read.
function M.screen(block)
  local sid = M.session_of(block)
  if not sid then return nil, "no such pane: " .. tostring(block) end
  return lib.screen(sid, block)
end

-- The pane's status record (the most urgent, if it holds several), or nil.
function M.status(block)
  local sid = M.session_of(block)
  return sid and lib.status(sid, block) or nil
end

-- The process in front in the pane: { name, argv0, cwd, pid, … }, or nil.
function M.foreground(block)
  local sid = M.session_of(block)
  return sid and lib.foreground(sid, block) or nil
end

-- Is the pane sitting at its own shell? A shell script in front is a shell by
-- name too, so the shell must also be the pane's first program: the terminal's
-- child, or (macOS) the child of `login`. Can't tell a prompt from a shell
-- still reading its startup files.
function M.at_shell(block)
  local p = term(block, "process")
  local fg = p and p.foreground
  if not fg or not (SHELLS[fg.name or ""] or SHELLS[lib.basename(fg.argv0):gsub("^%-", "")]) then return false end
  if p.child and p.child.pid == fg.pid then return true end
  local parent = p.ancestors and p.ancestors[1]
  return parent ~= nil and parent.name == "login"
end

-- End the program in front in the pane, and what it started with it, unless that
-- is the pane's own shell. True once it is gone; only from a script (it waits).
function M.kill(block)
  if M.at_shell(block) then return true end
  local fg = M.foreground(block)
  if not fg or not fg.pid then return nil, "cannot tell what is running in " .. tostring(block) end
  rex.exec({ "/bin/sh", "-c", [[
    group=$(/bin/ps -o pgid= -p "$1" | /usr/bin/tr -d ' '); [ -n "$group" ] || exit 0
    /bin/kill -TERM -- "-$group"
    for _ in 1 2 3 4 5 6 7 8 9 10; do /bin/sleep 0.2; /bin/kill -0 -- "-$group" 2>/dev/null || exit 0; done
    /bin/kill -KILL -- "-$group"]], "sh", tostring(fg.pid) }, { timeout = 5 })
  for _ = 1, 10 do
    if M.at_shell(block) then return true end
    rex.sleep(0.1)
  end
  return nil, "it is still running"
end

-- The harness's id for the conversation running in the pane, if the harness
-- told Rex how to resume it.
function M.conversation(block)
  local sid = M.session_of(block)
  local c = sid and lib.conversation(sid, block)
  return c and c.id or nil
end

-- Who is in a pane, for a "(from …)" line: { agent, tab }, or nil when it is
-- not an agent.
function M.agent_in(block)
  local sid = M.session_of(block)
  if not sid then return nil end
  for _, a in ipairs(lib.agents(sid)) do
    if a.block_id == block then return { agent = a.agent, tab = a.tab } end
  end
  return nil
end

function M.version()
  local v = rex.call("server.version", {})
  return v and v.rex_version or "unknown"
end

return M
