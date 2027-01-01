-- Coding agents in Rex: what agents/init.lua (actions) and the scripts beside
-- it (cli.lua, test/run.lua) share. Load with
--   local lib = dofile(HERE .. "/lib.lua")
--
-- Everything takes an explicit session_id, so it works the same in an action
-- (ctx.session_id) and in a script (rex.session_id). Only lib.send waits, and
-- waiting (rex.sleep) works in scripts only: actions can't call it.
--
-- An agent is a terminal pane whose foreground program is one of KNOWN, or
-- that reports program status (OSC 7501) as one. Claude Code reports status
-- and resume (OSC 7577) itself; pi does through ~/.pi/agent/extensions/rex.ts.
-- One in a VM (~/.bin/box) reports its status through it, but the program in
-- front is box, which reports `box --resume <id>`: M.box_of goes by that, and
-- box's own note says which agent it is.
--
-- Used from outside this folder, by name: the board's runner
-- (~/Dev/board-screen, its rex/*.lua) loads this file from
-- ~/.config/rex/agents/lib.lua and calls M.agents, M.session_of,
-- M.last_answer, M.foreground, M.find_session, M.spawn and M.spawn_command
-- (which it replaces, to resume a conversation); it also runs cli.lua's
-- cmd=send and cmd=draft, and the agent_spawn action. Renaming or moving any
-- of these stops the board's agents: change board-screen with it
-- (docs/architecture.md there lists what it needs).

---@diagnostic disable: undefined-global

local M = {}

local TERMINAL = "com.superlogical.terminal"
local HOME = os.getenv("HOME") or ""
local RUNTIME = os.getenv("XDG_RUNTIME_DIR") or "/tmp"

M.TERMINAL = TERMINAL
M.KNOWN = { claude = true, pi = true, codex = true, opencode = true, fx = true }
-- Status apps (OSC 7501 app=) to agent names.
local APP_AGENT = { ["claude-code"] = "claude", pi = "pi", codex = "codex", opencode = "opencode", fx = "fx" }
-- Most urgent first; unknown states count as idle (as the protocol says).
M.URGENCY = { blocked = 5, error = 4, done = 3, working = 2, idle = 1 }
function M.urgency(state) return M.URGENCY[state] or 0 end

-- Where pi's rex.ts keeps its draft flags.
M.DRAFT_DIR = RUNTIME .. "/rex-agents/draft"

local function bcall(method, args) return rex.block.call(TERMINAL, method, args) end

function M.basename(p) return (p or ""):match("([^/]+)$") or "" end
function M.uuid(id) return (id or ""):gsub("^%a+:", "") end

function M.shell_quote(s) return "'" .. tostring(s):gsub("'", "'\\''") .. "'" end

function M.read_file(path)
  local f = io.open(path)
  if not f then return nil end
  local s = f:read("*a")
  f:close()
  return s
end

function M.write_file(path, data)
  rex.exec({ "/bin/mkdir", "-p", path:match("^(.*)/[^/]*$") }, { timeout = 5 })
  local f, err = io.open(path, "w")
  if not f then error("could not write " .. path .. ": " .. tostring(err), 0) end
  f:write(data)
  f:close()
end

-- ---- panes -----------------------------------------------------------------

function M.foreground(session_id, block_id)
  local p = bcall("process", { session_id = session_id, block_id = block_id })
  return p and p.foreground
end

-- The box a resume record's command goes back into, or nil.
function M.box_id(command)
  local c = command or {}
  local id = M.basename(c[1]) == "box" and c[2] == "--resume" and c[3] or nil
  return id and #id == 36 and id:match("^[0-9a-f-]+$") or nil
end

-- The box whose agent is in the pane: { id, agent }, or nil. The record goes
-- when box ends, so an old one can't name what runs there now.
function M.box_of(session_id, block_id)
  local r = bcall("program_resume_records", { session_id = session_id, block_id = block_id })
  for _, rec in ipairs(r and r.records or {}) do
    local id = rec.chosen and M.box_id(rec.command)
    if id then
      local note = M.read_file((os.getenv("XDG_STATE_HOME") or (HOME .. "/.local/state")) .. "/box/" .. id .. "/agent")
      local agent = (note or ""):match("^%w+")
      return M.KNOWN[agent] and { id = id, agent = agent } or nil
    end
  end
  return nil
end

-- The agent a pane runs ("claude", "pi", …), or nil. `fg` saves a call when
-- the foreground process is already known; with only that, one in a box isn't seen.
function M.detect_agent(session_id, block_id, fg)
  fg = fg or M.foreground(session_id, block_id)
  if not fg then return nil end
  for _, n in ipairs{ M.basename(fg.argv0), M.basename(fg.name) } do
    if M.KNOWN[n] then return n end
  end
  local box = block_id and M.box_of(session_id, block_id)
  return box and box.agent or nil
end

-- The pane's most urgent status record, or nil.
function M.status(session_id, block_id)
  local st = bcall("program_status", { session_id = session_id, block_id = block_id })
  local best
  for _, r in ipairs(st and st.records or {}) do
    if not best or M.urgency(r.state) > M.urgency(best.state) then best = r end
  end
  return best
end

-- Whether a Rex server restart would bring the pane's program back:
-- { trusted = bool, reason = untrusted_reason?, command = {...}? } or nil.
function M.resume(session_id, block_id)
  local r = bcall("program_resume_records", { session_id = session_id, block_id = block_id })
  for _, rec in ipairs(r and r.records or {}) do
    if rec.chosen then
      return { trusted = rec.trusted == true, reason = rec.untrusted_reason, command = rec.command }
    end
  end
  return nil
end

-- Session ids to look in: the one given, or every session.
local function session_ids(session_id)
  if session_id then return { session_id } end
  local ids = {}
  local list = rex.call("session.list", {})
  for _, s in ipairs(list and list.sessions or {}) do ids[#ids + 1] = s.session_id end
  return ids
end

local function session_labels()
  local out = {}
  local list = rex.call("session.list", {})
  for _, s in ipairs(list and list.sessions or {}) do out[s.session_id] = s.label or "" end
  return out
end

-- A session by id ("session:…") or label. Returns its id, or nil.
function M.find_session(name)
  if not name or name == "" then return nil end
  local list = rex.call("session.list", {})
  for _, s in ipairs(list and list.sessions or {}) do
    if s.session_id == name or s.session_id == "session:" .. name or s.label == name then return s.session_id end
  end
  return nil
end

-- Rex keeps a session whose last tab closed (unless a Rex app closed it), and has
-- no setting for that. So a session made here for an agent is noted in a file of
-- its own, and the dispatcher's listening script (dispatch/daemon.lua) ends it
-- when its last tab closes. One that isn't noted is a person's, and stays.
local function made_file(session_id)
  return (os.getenv("DISPATCH_STATE") or (HOME .. "/.local/state/dispatch")) .. "/made-sessions/" .. session_id:gsub("^session:", "")
end

function M.note_made(session_id)
  local path = made_file(session_id)
  rex.exec({ "/bin/mkdir", "-p", (path:match("^(.*)/")) }, { timeout = 5 })
  local f = io.open(path, "w")
  if f then f:close() end
end

function M.forget_made(session_id) os.remove(made_file(session_id)) end

-- End a session that was made here and has nothing left in it: no tab, and no
-- pane outside one. Any doubt (a call that fails) leaves it. True when it ended.
function M.end_if_empty(session_id)
  local f = io.open(made_file(session_id), "r")
  if not f then return false end
  f:close()
  rex.call("session.attach", { session_id = session_id })
  local view = rex.call("session.view", { session_id = session_id })
  local all = rex.call("session.list_blocks", { session_id = session_id })
  if not view or not all or #(view.windows or {}) > 0 or #(all.blocks or {}) > 0 then return false end
  local _, err = rex.call("session.destroy", { session_id = session_id })
  return err == nil
end

-- The session a block is in (blocks keep their id when a tab moves), or nil.
function M.session_of(block_id)
  local list = rex.call("session.list", {})
  for _, s in ipairs(list and list.sessions or {}) do
    rex.call("session.attach", { session_id = s.session_id })
    local blocks = rex.call("session.list_blocks", { session_id = s.session_id })
    for _, b in ipairs(blocks and blocks.blocks or {}) do
      if b.block_id == block_id then return s.session_id end
    end
  end
  return nil
end

-- Every agent pane in `session_id` (or in every session):
--   { session_id, session, window_id, tab, block_id, agent, cwd,
--     state?, msg?, resume?, box? }
-- box: the id of the box it is in (its cwd is where box was started).
-- In tab order. `opts.resume` adds each pane's resume record.
function M.agents(session_id, opts)
  opts = opts or {}
  local labels = session_labels()
  local found = {}
  for _, sid in ipairs(session_ids(session_id)) do
    rex.call("session.attach", { session_id = sid })
    local view = rex.call("session.view", { session_id = sid })
    local tabs, order = {}, {}
    for i, w in ipairs(view and view.windows or {}) do
      local named = w.label and w.label ~= "" and not w.label:match("^Window %x+$")
      tabs[w.window_id] = named and w.label or ("tab " .. i)
      order[w.window_id] = i
    end
    local blocks = rex.call("session.list_blocks", { session_id = sid })
    for _, b in ipairs(blocks and blocks.blocks or {}) do
      if b.window_id and (b.flavor or ""):sub(1, #TERMINAL) == TERMINAL then
        local fg = M.foreground(sid, b.block_id)
        local st = M.status(sid, b.block_id)
        local agent = M.detect_agent(sid, b.block_id, fg)
          or (st and APP_AGENT[st.effective_app or st.app or ""])
        if agent then
          found[#found + 1] = {
            session_id = sid, session = labels[sid],
            window_id = b.window_id, tab = tabs[b.window_id] or "",
            block_id = b.block_id, agent = agent,
            cwd = fg and fg.cwd or nil,
            state = st and st.state or nil, msg = st and st.msg or nil, since = st and st.updated_at or nil,
            resume = opts.resume and M.resume(sid, b.block_id) or nil,
            box = (M.box_of(sid, b.block_id) or {}).id,
            _order = (order[b.window_id] or 999),
          }
        end
      end
    end
  end
  table.sort(found, function(a, b)
    if a.session_id ~= b.session_id then return a.session_id < b.session_id end
    if a._order ~= b._order then return a._order < b._order end
    return a.block_id < b.block_id
  end)
  for _, a in ipairs(found) do a._order = nil end
  return found
end

-- The agent for `block`: itself, else the one in its tab, else the session's
-- only one. Hunk notes go there. Returns block_id, or nil and why.
function M.target(session_id, block)
  local tab
  local blocks = block and rex.call("session.list_blocks", { session_id = session_id })
  for _, b in ipairs(blocks and blocks.blocks or {}) do
    if b.block_id == block then tab = b.window_id end
  end
  local agents, beside = M.agents(session_id), {}
  for _, a in ipairs(agents) do
    if a.block_id == block then return block end
    if tab and a.window_id == tab then beside[#beside + 1] = a end
  end
  if #beside == 1 then return beside[1].block_id end
  if #beside > 1 then return nil, #beside .. " agents in this tab" end
  if #agents == 1 then return agents[1].block_id end
  if #agents == 0 then return nil, "No agent in this Rex session to send to" end
  return nil, #agents .. " agents in this Rex session: open Hunk from the tab of the one that should get the notes"
end

-- ---- the screen ------------------------------------------------------------

-- Rex's reason for a failed call, without the call's number: the same failure
-- reads the same each time.
local function reason(err)
  return (tostring(err or "no answer"):gsub('^stream response "[^"]*" failed: ', ""))
end

-- How much of a pane is read, from its end. As JSON a byte is at most six, so
-- this always fits in one blob_read (960 KiB).
M.SCREEN_BYTES = 160 * 1024

-- The end of what a pane shows, as "vt" (the default) or "text": its screen and
-- some scrollback, whatever the size of that. nil and Rex's reason when it can't
-- be read, which says nothing about what is on it.
--
-- Rex has no way to ask for the screen alone, and `format` in one reply fails
-- (too_large) once the scrollback is past 1 MiB, as any long agent's is. More than
-- the screen is wanted anyway: Claude Code's prompt box grows with what is typed,
-- and its top rule scrolls away. With max_bytes Rex keeps the rest to be read
-- from any offset (only the last few such results, so asking often costs it nothing).
function M.screen(session_id, block_id, format)
  local r, err = bcall("format", { session_id = session_id, block_id = block_id, format = format or "vt", max_bytes = 64 * 1024 })
  if not r or not r.content then return nil, reason(err) end
  if not r.id then return r.content end
  local from = math.max(0, (r.total or 0) - M.SCREEN_BYTES)
  local tail
  tail, err = bcall("blob_read", { session_id = session_id, block_id = block_id, id = r.id, offset = from, max_bytes = 960 * 1024 })
  if not tail or not tail.data then return nil, reason(err) end
  if not tail.eof then return nil, "Rex gave only part of the screen" end
  if from == 0 then return tail.data end
  -- The cut may be inside a character or an escape sequence: neither spans lines.
  return (tail.data:gsub("^[^\n]*\n", "", 1))
end

-- ---- drafts ----------------------------------------------------------------
-- What you are typing into an agent's prompt, so a send can wait for it.

-- The text of VT output that is neither dim nor grey. Claude Code draws its
-- own text in the prompt box (the 'Try "…"' placeholder, a suggested next
-- prompt, "Press up to edit queued messages") dim or grey; what you type is
-- not. Rules (─) are grey too, but kept, to find the box. A port of the Perl
-- in the old ~/.bin/rex-agent; test/run.lua checks it against that output.
function M.visible_text(vt)
  local out, faint = {}, false
  local i, n = 1, #vt
  while i <= n do
    local esc = vt:find("\27", i, true) or (n + 1)
    if esc > i then
      local text = vt:sub(i, esc - 1)
      if not faint or text:gsub("\226\148\128", ""):match("^%s*$") then out[#out + 1] = text end
    end
    if esc > n then break end
    local nxt = vt:sub(esc + 1, esc + 1)
    if nxt == "[" then
      local params, final, stop = vt:match("^%[([0-9;?]*)([A-Za-z])()", esc + 1)
      if final then
        if final == "m" and not params:find("?", 1, true) then
          local p = {}
          for field in (params .. ";"):gmatch("([^;]*);") do p[#p + 1] = tonumber(field) or 0 end
          if #p == 0 then p = { 0 } end
          local k = 1
          while k <= #p do
            local c = p[k]
            k = k + 1
            if c == 0 or c == 22 or c == 39 then faint = false
            elseif c == 2 then faint = true
            elseif c == 38 and p[k] == 2 then
              local r, g, b = p[k + 1], p[k + 2], p[k + 3]
              k = k + 4
              faint = (r ~= nil and r == g and g == b)
            elseif c == 38 and p[k] == 5 then k = k + 2; faint = false
            elseif (c >= 30 and c <= 37) or (c >= 91 and c <= 97) then faint = false
            elseif c == 90 then faint = true
            end
          end
        end
        i = stop
      else
        i = esc + 1
      end
    elseif nxt == "]" then
      -- OSC: up to BEL or ESC \.
      local bel = vt:find("\7", esc + 2, true)
      local st = vt:find("\27\\", esc + 2, true)
      local stop = (bel and (not st or bel < st)) and bel + 1 or (st and st + 2) or (n + 1)
      i = stop
    else
      i = esc + 1
    end
  end
  return (table.concat(out):gsub("\r", ""))
end

-- The text in Claude Code's prompt box (between the last two rules), with
-- whitespace removed, as the Perl did; "" when there is none.
function M.prompt_box_text(vt)
  local text = M.visible_text(vt):gsub("\194\160", " ")
  local lines = {}
  for line in (text .. "\n"):gmatch("([^\n]*)\n") do lines[#lines + 1] = line end
  local rules = {}
  for k = #lines, 1, -1 do
    local l = lines[k]
    if l:find("──", 1, true) and l:gsub("─", ""):gsub("[ \t]", "") == "" then
      rules[#rules + 1] = k
      if #rules == 2 then break end
    end
  end
  if #rules < 2 then return "" end
  local out = {}
  for k = rules[2] + 1, rules[1] - 1 do
    local t = lines[k]:gsub("^[ \t]*❯", ""):gsub("[ \t]", ""):gsub("│", "")
    out[#out + 1] = t
  end
  return table.concat(out)
end

-- What is typed into the agent's prompt ("" when nothing; nil and why when that
-- can't be told). pi says so itself (rex.ts keeps a flag file while its editor
-- has text); Claude Code's prompt box is read off the screen, and so is that of
-- a pi in a box, whose file would be in there. Other agents: always "".
function M.draft(session_id, block_id, agent)
  if not agent then
    local p, err = bcall("process", { session_id = session_id, block_id = block_id })
    if not p then return nil, reason(err) end
    agent = M.detect_agent(session_id, block_id, p.foreground)
  end
  if agent == "pi" and not M.box_of(session_id, block_id) then
    return M.read_file(M.DRAFT_DIR .. "/" .. M.uuid(block_id)) and "(typing in pi)" or ""
  elseif agent == "claude" or agent == "pi" then
    local vt, err = M.screen(session_id, block_id)
    if not vt then return nil, err end
    return M.prompt_box_text(vt)
  end
  return ""
end

-- `text` as it is pasted into an agent's prompt box. A "!" at the start of the box
-- makes the rest a shell command, run on Enter. In Claude Code (2.1.358) a space
-- before it is enough, and is not in what it reports. pi trims the message first,
-- so there it is a zero-width space, which trimming leaves.
function M.as_message(agent, text)
  if not text:find("^%s*!") then return text end
  return (agent == "pi" and "\226\128\139" or " ") .. text
end

-- Paste `text` into the agent's prompt and submit it, once its prompt holds
-- no draft (waiting up to `wait` seconds, default 600). A prompt that can't be
-- read is waited for the same: someone may be typing there. A pane that has
-- closed is not: that fails at once. SCRIPTS ONLY: it sleeps. Returns true, or
-- nil and why (the board looks for "still has a draft").
function M.send(session_id, block_id, text, wait)
  if not text or text == "" then return nil, "Nothing to send" end
  local agent = M.detect_agent(session_id, block_id)
  local limit = tonumber(wait) or 600
  local waited = 0
  while true do
    local draft, err = M.draft(session_id, block_id, agent)
    if draft == "" then break end
    -- Asked of Rex, not read off err: pi's draft is a file, which can outlive its pane.
    local _, gone = bcall("process", { session_id = session_id, block_id = block_id })
    -- Its session goes with its last pane. (code=not_found alone can be a lost blob.)
    if gone and (reason(gone):find("^block not found") or gone:find("code=session_not_found", 1, true)) then
      return nil, "The agent's pane is gone, so nothing was sent: " .. reason(gone)
    end
    if waited >= limit then
      if not draft then return nil, "Could not read the agent's pane for its prompt, so nothing was sent (tried for " .. limit .. "s): " .. err end
      return nil, "The agent's prompt still has a draft after " .. limit .. "s"
    end
    rex.sleep(0.5)
    waited = waited + 0.5
  end
  -- Bracketed paste, so the agent takes it as one message, then Enter.
  local _, err = bcall("write", { session_id = session_id, block_id = block_id, data = "\27[200~" .. M.as_message(agent, text) .. "\27[201~" })
  if err ~= nil then return nil, tostring(err) end
  rex.sleep(0.2)
  bcall("write", { session_id = session_id, block_id = block_id, data = "\r" })
  M.mark_sent(block_id)
  return true
end

-- ---- replies -----------------------------------------------------------------
-- A teammate's reply is its final answer: the agent ends its turn (status
-- done, or blocked/error), and the text of its last answer is read from its
-- own transcript, found through the session ID in its resume record. wait()
-- does that; it runs in scripts only (it sleeps).

M.SENT_DIR = RUNTIME .. "/rex-agents/sent"

local function iso_now() return os.date("!%Y-%m-%dT%H:%M:%SZ") end

-- When a message last went into this agent (agent_spawn, a send): a reply
-- must come after it, so an old "done" from an earlier task doesn't count.
function M.mark_sent(block_id)
  M.write_file(M.SENT_DIR .. "/" .. M.uuid(block_id), iso_now() .. "\n")
end

function M.sent_at(block_id)
  return (M.read_file(M.SENT_DIR .. "/" .. M.uuid(block_id)) or ""):match("^(%S+)")
end

-- { agent, id, cwd, box? } of the conversation running in the pane, from its
-- resume record (claude --resume <id>, pi --session <id>, box --resume <id>:
-- box is true, and the id is the box's and the conversation's alike).
function M.conversation(session_id, block_id)
  local r = bcall("program_resume_records", { session_id = session_id, block_id = block_id })
  local box = M.box_of(session_id, block_id)
  if box then return { agent = box.agent, id = box.id, box = true } end
  for _, rec in ipairs(r and r.records or {}) do
    if rec.chosen then
      local c = rec.command or {}
      local agent = M.basename(c[1])
      for k = 2, #c - 1 do
        if c[k] == "--resume" or c[k] == "--session" or c[k] == "-r" then
          return { agent = agent, id = c[k + 1], cwd = rec.cwd }
        end
      end
    end
  end
  return nil
end

-- The last lines of a file (transcripts can be large).
local function tail(path, n)
  local r = rex.exec({ "tail", "-n", tostring(n or 400), path }, { timeout = 10 })
  return r and r.ok and r.stdout or nil
end

local function decode(line)
  local ok, v = pcall(rex.json.decode, line)
  return ok and v or nil
end

-- Text parts of a message's content (a string or a list of parts).
local function text_of(content)
  if type(content) == "string" then return content end
  local out = {}
  for _, part in ipairs(type(content) == "table" and content or {}) do
    if part.type == "text" and part.text then out[#out + 1] = part.text end
  end
  return table.concat(out, "\n")
end

-- The final answer in a transcript's last lines: the assistant text after
-- the last user message or tool result, or nil when there is none yet.
-- `entry(obj)` gives (role, content).
function M.final_answer(text, entry)
  local lines = {}
  for l in (text or ""):gmatch("[^\n]+") do lines[#lines + 1] = l end
  local parts = {}
  for k = #lines, 1, -1 do
    local obj = decode(lines[k])
    local role, content = entry(obj or {})
    if role == "assistant" then
      local t = text_of(content)
      if t ~= "" then table.insert(parts, 1, t) end
    elseif role == "user" or role == "toolResult" then
      -- The turn's start (or its last tool result): nothing after it means
      -- the answer isn't written yet, never an older turn's answer.
      break
    end
  end
  return #parts > 0 and table.concat(parts, "\n\n") or nil
end

-- The last lines of the conversation of an agent in a box, which box reads out of
-- it, also while the agent works. Rex's server may not have Homebrew on its PATH.
M.BOX = HOME .. "/.bin/box"
local function boxed(conv)
  local r = rex.exec({ M.BOX, "conversation", conv.id, "-n", "400" },
    { timeout = 10, env = { PATH = "/opt/homebrew/bin:" .. (os.getenv("PATH") or "/usr/bin:/bin") } })
  return r and r.ok and r.stdout or nil
end

-- Claude Code: ~/.claude/projects/<cwd with / and . as ->/<id>.jsonl.
local function claude_answer(conv)
  local dir = (conv.cwd or ""):gsub("[/.]", "-")
  local text
  if conv.box then text = boxed(conv) else text = tail(HOME .. "/.claude/projects/" .. dir .. "/" .. conv.id .. ".jsonl") end
  return M.final_answer(text, function(o)
    if o.type ~= "assistant" and o.type ~= "user" then return nil end
    local m = o.message or {}
    -- A user entry that only carries tool results is still a boundary.
    return m.role, m.content
  end)
end

-- pi: ~/.pi/agent/sessions/<folder>/<time>_<id>.jsonl.
local function pi_answer(conv)
  local entry = function(o)
    if o.type ~= "message" then return nil end
    local m = o.message or {}
    return m.role, m.content
  end
  if conv.box then return M.final_answer(boxed(conv), entry) end
  local r = rex.exec({ "/bin/sh", "-c", 'ls "$1"/*/*_"$2".jsonl 2>/dev/null | head -n 1', "sh",
    HOME .. "/.pi/agent/sessions", conv.id }, { timeout = 5 })
  local path = r and r.ok and r.stdout:match("^[^\n]+")
  if not path then return nil end
  return M.final_answer(tail(path), entry)
end

-- The agent's last answer, and where it came from ("transcript" or "screen").
-- An agent reports done a moment before its transcript has the answer, so
-- `patience` seconds (scripts only: it sleeps) are spent retrying first.
function M.last_answer(session_id, block_id, patience)
  local conv = M.conversation(session_id, block_id)
  local reader = conv and conv.id and ({ claude = claude_answer, pi = pi_answer })[conv.agent]
  if reader then
    local tries = math.max(1, math.floor((patience or 0) / 0.5) + 1)
    for k = 1, tries do
      local ok, text = pcall(reader, conv)
      if ok and text and text ~= "" then return text, "transcript" end
      if k < tries then rex.sleep(0.5) end
    end
  end
  -- Fallback: the bottom of the screen.
  local shown, err = M.screen(session_id, block_id, "text")
  if not shown then return "(its screen could not be read: " .. err .. ")", "screen" end
  local lines = {}
  for l in (shown .. "\n"):gmatch("([^\n]*)\n") do lines[#lines + 1] = (l:gsub("[ \r]+$", "")) end
  while #lines > 0 and lines[#lines]:match("^%s*$") do lines[#lines] = nil end
  return table.concat(lines, "\n", math.max(1, #lines - 40)), "screen"
end

-- The label of the tab a block is in ("tab N" for Rex's default names).
function M.tab_of(session_id, block_id)
  local view = rex.call("session.view", { session_id = session_id })
  local blocks = rex.call("session.list_blocks", { session_id = session_id })
  local window
  for _, b in ipairs(blocks and blocks.blocks or {}) do
    if b.block_id == block_id then window = b.window_id end
  end
  for i, w in ipairs(view and view.windows or {}) do
    if w.window_id == window then
      local named = w.label and w.label ~= "" and not w.label:match("^Window %x+$")
      return named and w.label or ("tab " .. i)
    end
  end
  return nil
end

local ENDS = { done = true, blocked = true, error = true }

-- Wait until the agent in `block_id` has answered: its status became done,
-- blocked or error after `since` (ISO UTC; default: when a message last went
-- in, else now), or idle after working there (an interrupted turn). Gives up
-- after `timeout` seconds. Returns { state, reply?, source?, msg? }.
-- SCRIPTS ONLY.
function M.wait(session_id, block_id, since, timeout)
  since = since or M.sent_at(block_id) or iso_now()
  local deadline = os.time() + (tonumber(timeout) or 3600)
  local saw_working = false
  while true do
    local st = M.status(session_id, block_id)
    if st then
      local fresh = (st.updated_at or ""):sub(1, 19) >= since:sub(1, 19)
      if fresh and st.state == "working" then saw_working = true end
      if fresh and (ENDS[st.state] or (st.state == "idle" and saw_working)) then
        local reply, source = M.last_answer(session_id, block_id, 5)
        return { state = st.state, msg = st.msg, reply = reply, source = source }
      end
    elseif not M.foreground(session_id, block_id) then
      return { state = "gone" }
    end
    if os.time() >= deadline then return { state = "timeout" } end
    -- Woken by the next status change, or after a few seconds regardless.
    rex.wait("terminal.program_status_changed", function(ev) return ev.block_id == block_id end, 5)
  end
end

-- ---- starting agents -------------------------------------------------------

-- The shell command that starts `agent` with opts { model, effort, prompt,
-- prompt_file }. A prompt goes through a file, so no quoting can break it.
function M.spawn_command(agent, o)
  if not M.KNOWN[agent] then error("unknown agent: " .. tostring(agent), 0) end
  local parts = { agent }
  if o.model then parts[#parts + 1] = "--model " .. M.shell_quote(o.model) end
  if o.effort then
    if agent == "claude" or agent == "fx" then parts[#parts + 1] = "--effort " .. M.shell_quote(o.effort)
    elseif agent == "pi" then parts[#parts + 1] = "--thinking " .. M.shell_quote(o.effort) end
  end
  local file = o.prompt_file
  if not file and o.prompt and o.prompt ~= "" then
    file = string.format("%s/rex-agents/prompts/%d-%04d.md", RUNTIME, os.time(), math.random(0, 9999))
    M.write_file(file, o.prompt)
    parts[#parts + 1] = '"$(cat ' .. M.shell_quote(file) .. " && rm -f " .. M.shell_quote(file) .. ')"'
  elseif file then
    parts[#parts + 1] = '"$(cat ' .. M.shell_quote(file) .. ')"'
  end
  return table.concat(parts, " ")
end

local SPLITS = {
  right = { "horizontal", "after" }, left = { "horizontal", "before" },
  below = { "vertical", "after" }, above = { "vertical", "before" },
}

-- Whether cwd is one of the roots in `list` (the trusted-roots text) or inside one.
function M.under_root(cwd, list, home)
  for line in (list or ""):gmatch("[^\n]+") do
    local root = line:gsub("#.*", ""):gsub("%s+$", ""):gsub("^~", home)
    if root ~= "" and (cwd == root or cwd:sub(1, #root + 1) == root .. "/") then return true end
  end
  return false
end

-- From agent-trust's rex.exec result: nil when it worked, else the warning
-- and the retry line.
function M.trust_outcome(r, err, bin, cwd)
  if r and r.ok then return nil end
  local why = r and ((r.stderr or ""):match("([^\n]+)\n*$") or ("exit " .. tostring(r.code))) or tostring(err)
  return "agent-trust failed, trying again in the agent's tab: " .. why,
    "AGENT_TRUST_WAIT=12 " .. M.shell_quote(bin) .. " " .. M.shell_quote(cwd) .. " >/dev/null; "
end

-- Folders under ~/.config/agents/trusted-roots are trusted, but Claude Code
-- asks again for each git repo (or worktree) inside a trusted folder: a parent
-- covers only plain subfolders. So before an agent starts in one, record the
-- folder itself with agent-trust, and the agent never stops at the dialog.
-- Folders outside the roots still ask.
--
-- agent-trust waits at most 4 s for a file's lock, so both files fit in
-- agent_spawn's 10 s, but a lock left by a holder that died only counts as
-- stale after 10 s. So it can give up. Then this returns a warning (agent-trust's
-- last error line) and the shell line that tries again with a longer wait,
-- for spawn to run in the agent's tab before the agent; nil when it worked or
-- the folder isn't under a root.
function M.trust_if_rooted(cwd)
  if not cwd or cwd == "" then return nil end
  local home = os.getenv("HOME")
  local list = M.read_file((os.getenv("XDG_CONFIG_HOME") or (home .. "/.config")) .. "/agents/trusted-roots")
  if not M.under_root(cwd, list, home) then return nil end
  local bin = home .. "/.bin/agent-trust"
  return M.trust_outcome(rex.exec({ bin, cwd }, { timeout = 10 }), nil, bin, cwd)
end

-- Start an agent in a new tab, or beside `o.anchor` (a block) when `o.split`
-- is right/left/below/above, or as the first tab of a new session labelled
-- `o.new_session`, which ends when its last tab closes. It runs in your login shell (so PATH, nvm and the rest
-- are as in any tab) and leaves you at that shell when it exits.
-- Returns { block_id, window_id?, session_id, agent, command, warning? }:
-- warning says the folder couldn't be trusted before the tab opened.
function M.spawn(session_id, o)
  local agent = o.agent
  if agent == nil or agent == "auto" then agent = os.getenv("REX_DEFAULT_AGENT") or "claude" end
  local command = M.spawn_command(agent, o)
  local warning, retry = M.trust_if_rooted(o.cwd)
  local layout = rex.layout.block{
    flavor = TERMINAL .. ".shell",
    label = o.label,
    options = { cwd = o.cwd, initial_input = (retry or "") .. command .. "\r" },
  }
  local focus = o.focus ~= false
  local r, err
  if o.new_session then
    if o.split then error("a new session starts with a tab; split= doesn't apply", 0) end
    if M.find_session(o.new_session) then
      error("a session called " .. o.new_session .. " exists already: use session=" .. o.new_session, 0)
    end
    local created
    created, err = rex.call("session.create", {
      label = o.new_session,
      initial_windows = { { window_label = o.label or agent, layout = layout } },
    })
    if created then
      session_id = created.session_id
      M.note_made(session_id)
      local w = created.initial_windows and created.initial_windows[1] or {}
      r = { block_ids = w.block_ids, window_id = w.window_id }
    end
  elseif o.split then
    rex.call("session.attach", { session_id = session_id })
    local how = SPLITS[o.split]
    if not how then error("split is right, left, below or above", 0) end
    if not o.anchor then error("a split needs a block to split beside", 0) end
    r, err = rex.call("session.new_split", {
      session_id = session_id, anchor_id = o.anchor, direction = how[1], side = how[2],
      ratio = o.ratio or 0.5, layout = layout, focus = focus,
    })
  else
    rex.call("session.attach", { session_id = session_id }) -- needed for a session other than the caller's
    r, err = rex.call("session.new_window", {
      session_id = session_id, window_label = o.label or agent, layout = layout, focus = focus,
    })
  end
  if err ~= nil or not r then error("could not open the agent's pane: " .. tostring(err), 0) end
  if r.block_ids and r.block_ids[1] then M.mark_sent(r.block_ids[1]) end
  return { block_id = r.block_ids and r.block_ids[1], window_id = r.window_id, session_id = session_id,
    agent = agent, command = command, warning = warning }
end

-- ---- git and pull requests -------------------------------------------------

local function lines(s)
  local out = {}
  for l in (s or ""):gmatch("[^\n]+") do out[#out + 1] = l end
  return out
end

-- One git process for everything agent_status shows about a checkout:
-- { top, common, branch, dirty, ahead, behind (vs upstream), base,
--   base_ahead, base_behind } or nil when cwd is not in a repo.
-- `base` is origin/HEAD (the remote's default branch), detected.
local GIT_SCRIPT = [[
cd "$1" 2>/dev/null || exit 1
git rev-parse --show-toplevel --git-common-dir 2>/dev/null || exit 1
git status --porcelain=v2 --branch 2>/dev/null
b=$(git symbolic-ref -q --short refs/remotes/origin/HEAD 2>/dev/null)
if [ -z "$b" ]; then
  for c in origin/main origin/master; do
    git rev-parse -q --verify "$c" >/dev/null 2>&1 && { b=$c; break; }
  done
fi
[ -n "$b" ] && printf '## base %s %s\n' "$b" "$(git rev-list --left-right --count "$b"...HEAD 2>/dev/null)"
]]

function M.git_info(cwd)
  if not cwd or cwd == "" then return nil end
  local r = rex.exec({ "/bin/sh", "-c", GIT_SCRIPT, "sh", cwd }, { timeout = 10 })
  if not r or not r.ok then return nil end
  local l = lines(r.stdout)
  local info = { top = l[1], common = l[2], dirty = 0, ahead = 0, behind = 0 }
  if info.common and info.common:sub(1, 1) ~= "/" then info.common = info.top .. "/" .. info.common end
  for k = 3, #l do
    local line = l[k]
    local head = line:match("^# branch%.head (.+)$")
    local a, b = line:match("^# branch%.ab %+(%d+) %-(%d+)$")
    local base, bb, ba = line:match("^## base (%S+) (%d+)%s+(%d+)$")
    if head then info.branch = head ~= "(detached)" and head or nil
    elseif a then info.ahead, info.behind = tonumber(a), tonumber(b)
    elseif base then info.base, info.base_behind, info.base_ahead = base, tonumber(bb), tonumber(ba)
    elseif not line:match("^#") then info.dirty = info.dirty + 1
    end
  end
  return info
end

local CACHE_DIR = HOME .. "/.cache/rex-agents"
M.PR_TTL = 90

-- One CI word from a PR's statusCheckRollup: fail, pending, pass, or nil.
function M.ci_summary(rollup)
  if type(rollup) ~= "table" or #rollup == 0 then return nil end
  local pending = false
  for _, c in ipairs(rollup) do
    local s = (c.conclusion or c.state or ""):upper()
    if s == "FAILURE" or s == "ERROR" or s == "CANCELLED" or s == "TIMED_OUT" or s == "ACTION_REQUIRED" then
      return "fail"
    end
    if (c.status and c.status:upper() ~= "COMPLETED") or s == "PENDING" or s == "EXPECTED" or s == "" then
      pending = true
    end
  end
  return pending and "pending" or "pass"
end

-- Open PRs of the repo at `top` (common dir `common`, the cache key), by head
-- branch: { [branch] = { number, draft, review, ci, url } }. One
-- `gh pr list` per repo, cached for PR_TTL seconds. Returns {} and a reason
-- when gh is missing or fails (a repo not on GitHub, for one).
function M.pr_map(top, common, fresh)
  local key = CACHE_DIR .. "/prs" .. (common or top):gsub("[^%w%-_.]", "%%")  .. ".json"
  if not fresh then
    local cached = M.read_file(key)
    local ok, data = pcall(function() return cached and rex.json.decode(cached) end)
    if ok and data and data.at and os.time() - data.at < M.PR_TTL then return data.prs or {} end
  end
  local r, err = rex.exec({ "gh", "pr", "list", "--state", "open", "--limit", "200", "--json",
    "number,headRefName,isDraft,reviewDecision,statusCheckRollup,url" }, { cwd = top, timeout = 20,
    -- Rex's server may not have Homebrew on its PATH.
    env = { PATH = HOME .. "/.local/bin:/opt/homebrew/bin:" .. (os.getenv("PATH") or "/usr/bin:/bin") } })
  if not r then return {}, tostring(err) end
  if not r.ok then return {}, "gh: " .. (r.stderr:match("^[^\n]*") or "failed") end
  local prs = {}
  for _, pr in ipairs(rex.json.decode(r.stdout) or {}) do
    prs[pr.headRefName] = {
      number = pr.number, draft = pr.isDraft or nil, url = pr.url,
      review = (pr.reviewDecision and pr.reviewDecision ~= "") and pr.reviewDecision:lower() or nil,
      ci = M.ci_summary(pr.statusCheckRollup),
    }
  end
  M.write_file(key, rex.json.encode({ at = os.time(), prs = prs }))
  return prs
end

return M
