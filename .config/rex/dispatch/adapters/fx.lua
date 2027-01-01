-- fx, for the dispatcher: how to start, resume, stop and restrict it, and what its own
-- files say of a run. ops.lua calls it, and daemon.lua calls `report`. Tested with fx 0.0.21.
--
-- fx has no hooks. Rex's status (fx writes OSC 7501 itself) says working, done, asking and
-- interrupted. It says `working` for as long as the model can't be reached, and gives no answer,
-- no id and no word that a message arrived: `report` reads those from fx's session log,
--   $FX_HOME/sessions/v2/<id>/log.jsonl
-- one JSON object a line. Which session is the run's comes from a small trace in the run's folder.

---@diagnostic disable: undefined-global

local HERE = debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*)/[^/]*$")
local loaded = {} -- other files, each loaded when first needed
local function use(path)
  loaded[path] = loaded[path] or dofile(HERE .. "/../" .. path)
  return loaded[path]
end

-- fx retries a model it can't reach for as long as it takes, and one at home that serves one
-- agent at a time makes others wait. So it is an error only after this long (seconds); the
-- reducer then gives it 30 s more.
local AWAY = 120
local TRACE, STATE = "fx-trace.log", "fx-report.json"
-- In front of a message that starts with "/" and is no command. fx trims a plain space.
local GUARD = "\226\128\139"

local M = {
  name = "fx",
  app = "fx",
  bin = "fx",
  tier = "status",
  models = {}, efforts = {}, -- the models, their efforts, addresses and keys are fx's own settings on this Mac
  access = { ["read-only"] = false, write = true, ["write+push"] = true },
}

-- fx takes no rules for one run, only a permission mode. In `ask` a person answers for each
-- command and edit it isn't sure of. Never `auto`: with a model of one's own, that model is
-- the reviewer.
local MODE = "ask"

function M.access_for(spec)
  if spec.access == "read-only" then
    return false, "fx has no read-only mode: use access=write, where it asks before it runs or changes something"
  end
  return M.access[spec.access] == true
end

function M.detect(foreground)
  if not foreground then return false end
  local base = use("../agents/lib.lua").basename
  return base(foreground.argv0) == "fx" or base(foreground.name) == "fx"
end

local function read(path, from)
  local f = io.open(path, "rb")
  if not f then return nil end
  if from then f:seek("set", from) end
  local s = f:read("*a")
  f:close()
  return s or ""
end

local function sessions()
  local home = os.getenv("FX_HOME")
  return ((home and home ~= "") and home or (os.getenv("HOME") or "") .. "/.fx") .. "/sessions/v2"
end
local function log_of(id) return sessions() .. "/" .. id .. "/log.jsonl" end

-- ---- starting and resuming -------------------------------------------------

-- Only the dispatcher brings a run back: Rex would do it without these variables, and without the
-- permission mode when its rule drops that (the mode is then fx's own setting, which can be full
-- access), and would send the brief again. So fx gets no OSC7577_TOKEN: it then tells Rex no command
-- to resume it with, and adds no rule of its own to Rex's config. A rule with `detect` looks at the
-- command line instead: zsh makes ARGV0 the program's name there, which is no rule's.
local function env(spec, dir)
  local function set(name) local v = os.getenv(name) return v ~= "" and v or nil end
  return {
    DISPATCH_RUN = spec.run, DISPATCH_STATE = set("DISPATCH_STATE"), FX_HOME = set("FX_HOME"),
    OSC7577_TOKEN = "", ARGV0 = "fx-dispatched", FX_AUTO_UPGRADE = "0", FX_DISABLE_KEYCHAIN = "1",
    FX_TRACE_LOG = dir .. "/" .. TRACE, FX_TRACE_SCOPES = "wiring",
  }
end

local function flags(spec)
  local argv = { "fx", "--permission-mode", MODE }
  local function add(...) for _, v in ipairs{ ... } do argv[#argv + 1] = v end end
  if spec.model then add("--model", spec.model) end
  if spec.effort then add("--effort", spec.effort) end
  return argv, add
end

-- The one command of fx's own that a message can be (the board sends it). The rest are sent as
-- text: most open a screen that nobody is there to close, `/model` takes a name it doesn't have,
-- and `/permissions` would change what the run may do.
local function is_command(text) return text:match("^%s*/compact%s*$") ~= nil end

-- Any other "/word" would be refused as an unknown command, and not be sent.
function M.as_message(text)
  if not text:match("^%s*/") or is_command(text) then return text end
  return GUARD .. text
end

-- fx compacts between prompts only, and drops the command without a word during one.
function M.holds(text, snap) return is_command(text) and snap.state == "working" end

-- A brief is never a command.
local function placeholder(file) return (read(file) or ""):match("^%s*/") and GUARD .. "{prompt}" or "{prompt}" end

function M.command(spec, dir)
  local argv, add = flags(spec)
  add("--", placeholder(dir .. "/prompt.md"))
  return { argv = argv, env = env(spec, dir) }
end

function M.resume(spec, snap, dir, message_file)
  -- An adopted pane's conversation is what it told Rex: the session's folder.
  local id = ((snap or {}).conversation or ""):match("([^/]+)/*$")
  if not id or not read(log_of(id), 0) then return nil, "no_conversation" end
  local argv, add = flags(spec)
  add("--resume", id)
  if message_file then add("--", placeholder(message_file)) end
  return { argv = argv, env = env(spec, dir) }
end

-- ---- leaving, and the screen -----------------------------------------------

-- Ctrl+C refuses an open question (the turn then goes on), stops a turn, clears a draft (a prompt
-- nobody answered comes back as one), and twice at an empty box leaves. Spare ones do nothing at
-- the shell.
function M.exit_keys()
  local key, wait = { key = "ctrl+c" }, { wait = 0.4 }
  return { key, wait, key, wait, key, wait, key, wait, key }
end

-- The input box is the last block of lines that start with "┃", with only the footer under it. A
-- question or a menu has rules (──) there instead: then nobody can tell.
local BAR = "┃"
local function box(vt)
  local lines = {}
  for line in (use("../agents/lib.lua").visible_text(vt or "") .. "\n"):gmatch("([^\n]*)\n") do lines[#lines + 1] = line end
  local function bar(i) return lines[i] and lines[i]:match("^%s*" .. BAR .. "(.*)$") end
  local last, under = #lines, 0
  while last > 0 and not bar(last) do
    if lines[last]:find("──", 1, true) then return nil end
    if lines[last]:find("%S") then under = under + 1 end
    last = last - 1
  end
  if last == 0 or under > 2 then return nil end
  local out = {}
  for i = last, 1, -1 do
    local text = bar(i)
    if not text then break end
    table.insert(out, 1, text)
  end
  return table.concat(out, "\n")
end

local function bare(text) return (text:gsub(GUARD, ""):gsub("\194\160", ""):gsub("%s", "")) end

function M.draft(vt)
  local text = box(vt)
  return text and bare(text)
end

-- fx shows its menu right under a box that has a command in it: is `text` that command?
local function in_menu(vt, text)
  local above
  for line in (use("../agents/lib.lua").visible_text(vt or "") .. "\n"):gmatch("([^\n]*)\n") do
    if line:find("──", 1, true) and above then return bare(above) == bare(text) end
    above = line:match("^%s*" .. BAR .. "(.*)$")
  end
  return false
end

-- Is `text`, typed earlier, still in the box and not sent? It always is at first: fx takes an Enter
-- that comes in one piece with a paste as part of the paste, and the listening script presses it
-- again. A long paste is shown as "[Pasted text #1, 200 lines]".
function M.unsent(vt, text)
  if is_command(text) and in_menu(vt, text) then return true end
  local draft = M.draft(vt)
  if not draft or draft == "" then return false end
  local lines = draft:match("^%[Pastedtext#%d+,?(%d*)l?i?n?e?s?[^%]]*%]$")
  if lines then
    local _, n = text:gsub("\n", "")
    return lines == "" or tonumber(lines) == n + 1
  end
  local sent = bare(text)
  if draft == sent or (#draft >= 200 and sent:sub(-#draft) == draft) then return true end
  -- Taller than the box, it scrolls: fx puts an arrow right after the first line's bar, where a text
  -- has a space, and shows the message's end. However short that is, it is a whole box of it.
  local shown = box(vt):match("^↑(.*)$")
  shown = shown and bare(shown) or ""
  return shown ~= "" and #shown < #sent and sent:sub(-#shown) == shown
end

-- A command that was sent leaves nothing in fx's log, so an empty box is what says it was. The
-- journal lines for that: the message arrived, and no turn is to come of it.
function M.taken(vt, text, snap)
  if not is_command(text) or M.draft(vt) ~= "" then return nil end
  local lines = { { type = "prompt", hash = use("store.lua").hash(text), bytes = #text, preview = use("reduce.lua").preview(text) } }
  if snap.state ~= "working" then lines[2] = { type = "turn_ended", background = 0, queued = 0 } end
  return lines
end

-- ---- what fx's files say ---------------------------------------------------

-- The whole lines from byte `from`, and the byte after them.
local function news(path, from)
  local text = read(path, from) or ""
  local stop = text:match("^.*()\n") or 0
  return text:sub(1, stop), from + stop
end

-- The entries of a session log that `see` has a use for. Others can be large, so they aren't decoded.
local WANTED = { user = true, steering = true, tool_call = true, tool_result = true, assistant = true,
  model_call = true, model_recovery = true }
local function entry(line)
  local head = line:sub(1, 200)
  local kind = head:match('"kind":"([%w_]+)"')
  if kind == "item" and not WANTED[head:match('"type":"([%w_]+)"') or ""] then return nil end
  if kind == "set" and not head:find('"key":"usage"', 1, true) then return nil end
  local ok, e = pcall(rex.json.decode, line)
  return ok and type(e) == "table" and e or nil
end

-- A journal line's message is 300 characters at most.
local function short(text)
  if #text <= 300 then return text end
  return (text:sub(1, 300):gsub("[\192-\255][\128-\191]*$", ""))
end

-- One entry of the log: what it changes in `st`, and the journal lines it gives (added to `out`).
-- `over`: the run had ended by then, which a prompt or a turn read only now must not undo.
local function see(st, e, dir, out, over)
  local function say(line)
    if over and (line.type == "prompt" or line.type == "working") then return end
    if line.message then line.message = short(line.message) end
    out[#out + 1] = line
  end
  local function ended()
    st.prompted, st.away, st.told, st.cause = nil, nil, nil, nil
    local u = st.usage
    st.usage = nil
    if u then
      say{ type = "usage", scope = "total", basis = "harness", input = u.input_tokens, output = u.output_tokens,
        cache_read = u.cache_read_tokens, cache_write = u.cache_write_tokens }
    end
  end
  local kind, data = e.kind, e.data or {}
  if kind == "input_accepted" then
    local text = (e.text or ""):gsub("^" .. GUARD, "")
    st.prompted, st.held = true, (st.held or 0) + 1
    say{ type = "prompt", hash = use("store.lua").hash(text), bytes = #text, preview = use("reduce.lua").preview(text) }
  elseif kind == "input_delivered" or kind == "input_withdrawn" then
    st.held = math.max(0, (st.held or 0) - 1)
  elseif kind == "turn_started" then
    st.answer, st.failure = nil, nil
    if not st.prompted then say{ type = "working" } end -- one that was cut off, sent again by fx
  elseif kind == "turn_committed" then
    local text = st.answer
    if text then use("store.lua").write(dir .. "/answer.md", text) end
    say{ type = "turn_ended", background = 0, queued = st.held or 0, answer = text and "answer.md" or nil,
      bytes = text and #text or nil, preview = text and use("reduce.lua").preview(text) or nil }
    ended()
  elseif kind == "turn_interrupted" then
    -- "crash" is a turn cut off by fx's own end, written when it is back.
    if e.reason == "cancel" then say{ type = "interrupted", by = "user", reason = "cancel" }
    elseif e.reason == "failed" and st.told ~= "final" then
      say{ type = "error", message = st.failure or "the model request failed", final = true }
    end
    ended()
  elseif kind == "set" then
    st.usage = e.value
  elseif e.type == "assistant" then
    if (data.text or "") ~= "" then st.answer = (st.answer and st.answer .. "\n\n" or "") .. data.text end
  elseif e.type == "model_call" then
    if data.outcome == "failed" then st.failure = data.failure_detail or data.failure end
  elseif e.type == "model_recovery" then
    if data.state == "need_user" then
      if st.told ~= "final" then say{ type = "error", message = data.message or st.failure or "", code = data.need, final = true } end
      st.told = "final"
    elseif data.state == "recovered" then
      if st.told then say{ type = "working" } end
      st.away, st.told, st.cause = nil, nil, nil
    else
      st.away = st.away or e.ts
      st.cause = data.cause or st.cause
    end
  elseif WANTED[e.type] then -- a user's message, a tool: what was said before it is not the answer
    st.answer = nil
  end
end

local function running(pid)
  if not pid or not pid:match("^%d+$") then return false end
  local r = rex.exec({ "/bin/ps", "-p", pid, "-o", "pid=" }, { timeout = 5 })
  return r ~= nil and r.ok == true
end

-- What fx did since the last call, as journal lines, and a function that remembers it was told:
-- called once they are written, so nothing is lost if the script is ended in between.
function M.report(snap, dir, now)
  local st = rex.json.decode(read(dir .. "/" .. STATE) or "{}") or {}
  local out, before = {}, rex.json.encode(st)
  local trace
  trace, st.trace = news(dir .. "/" .. TRACE, st.trace or 0)
  -- The sessions opened and not known yet to be the run's or another's. An fx that the run's agent
  -- starts writes to the same trace, and may open and close between two reads.
  st.opened = st.opened or {}
  local opened, closed = st.opened, false
  for ts, action, id, pid in trace:gmatch("(%d+) %[wiring%] action=(%w+) session=(%S+)[^\n]* pid=(%d+)") do
    if action == "Open" then opened[#opened + 1] = { id = id, pid = pid, ts = tonumber(ts) }
    elseif action == "StoreClose" then
      if pid == st.pid then closed, st.pid = true, nil end
      for _, new in ipairs(opened) do if new.pid == pid then new.closed = true end end
    end
  end
  -- An adopted pane has no trace: its session is the one it told Rex of, from then on.
  if not st.id and #opened == 0 and not snap.tab_ours then
    local id = (read(dir .. "/conversation") or ""):match("([%w_-]+)/*%s*$")
    if id then opened[1] = { id = id, pid = "adopted", ts = use("reduce.lua").epoch(snap.started or snap.created) * 1000 } end
  end
  -- The log is there from the first prompt on. `fx ask` and a subagent's session aren't the run; nor
  -- is another fx while the run's own is there.
  local later = {}
  for _, new in ipairs(opened) do
    local first = (read(log_of(new.id)) or ""):match("^[^\n]+\n")
    if not first then
      if not new.closed then later[#later + 1] = new end
    elseif first:find('"role":"root"', 1, true) and first:find('"host":"app"', 1, true)
      and (new.id == st.id or new.pid == st.pid or not running(st.pid)) then
      if st.id ~= new.id then st.id, st.at, st.since, st.held = new.id, 0, new.ts, 0 end
      st.pid, st.prompted, st.away, st.told = new.pid, nil, nil, nil
      out[#out + 1] = { type = "harness", conversation = new.id, transcript = log_of(new.id), source = "startup" }
      use("store.lua").write(dir .. "/conversation", new.id .. "\n")
      closed = new.closed or false
      if closed then st.pid = nil end
    end
  end
  st.opened = later
  if st.id then
    local text
    text, st.at = news(log_of(st.id), st.at)
    local ended = snap.ended and use("reduce.lua").epoch(snap.ended)
    for line in text:gmatch("[^\n]+") do
      local e = entry(line)
      if e and (e.ts or 0) >= st.since then see(st, e, dir, out, ended and math.floor(e.ts / 1000) <= ended) end
    end
  end
  if st.away and not st.told and now * 1000 - st.away >= AWAY * 1000 then
    st.told = "away"
    out[#out + 1] = { type = "error", code = st.cause, final = false,
      message = short("the model can't be reached (" .. (st.failure or st.cause or "no reason given") .. "); fx is still trying") }
  end
  if closed then out[#out + 1] = { type = "harness_exited", reason = "quit" } end
  local after = rex.json.encode(st)
  return out, after ~= before and function() use("store.lua").write(dir .. "/" .. STATE, after) end or nil
end

-- The last reply, for a pane whose turns were not followed.
function M.answer(snap)
  local path = snap and snap.transcript
  if not path then return nil end
  local st = {}
  for line in (read(path) or ""):gmatch("[^\n]+") do
    local e = entry(line)
    if e and e.kind == "item" then see(st, e, nil, {}) end
  end
  return st.answer
end

return M
