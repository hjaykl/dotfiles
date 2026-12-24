-- The agent commands that wait or that scripts outside Rex call, as a script
-- (rex.sleep works only in scripts). ~/.bin/rex-agent is a shim over it.
--
--   rex do ~/.config/rex/agents/cli.lua cmd=is-agent block=BLOCK   fails unless BLOCK runs an agent
--   rex do ~/.config/rex/agents/cli.lua cmd=target [block=BLOCK]   the agent in BLOCK's tab, else the only one
--   rex do ~/.config/rex/agents/cli.lua cmd=draft block=BLOCK      what is typed in its prompt
--   rex do ~/.config/rex/agents/cli.lua cmd=send block=BLOCK file=FILE [wait=SECONDS]
--   rex do ~/.config/rex/agents/cli.lua cmd=send block=BLOCK text=TEXT [wait=SECONDS]
--   rex do ~/.config/rex/agents/cli.lua cmd=wait block=BLOCK [timeout=SECONDS] [since=ISO]
--
-- wait blocks until the agent in BLOCK has answered (its status turns done,
-- blocked or error after the last message went in) and prints its final
-- answer, read from its transcript. A lead agent runs it as a background
-- task (Claude Code), or through the agent_wait tool (pi, rex.ts).
--
-- send waits while the agent's prompt holds a draft or can't be read (default up
-- to 600 s, or $HUNK_DRAFT_WAIT via the shim), then pastes and submits. Pass -s or
-- -b to rex do to pick the session; by default it is the caller's.

---@diagnostic disable: undefined-global

local HERE = debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*)/[^/]*$")
local lib = dofile(HERE .. "/lib.lua")

local args = rex.args or {}
local sid = rex.session_id
local block = args.block

local function need_block()
  if not block or block == "" then error("block=BLOCK is required", 0) end
  -- Accept a bare UUID as well as block:UUID.
  if not block:find(":", 1, true) then block = "block:" .. block end
  -- The block's own session, which may not be the caller's.
  sid = lib.session_of(block) or sid
end

local cmd = args.cmd
if cmd == "is-agent" then
  need_block()
  local agent = lib.detect_agent(sid, block)
  if not agent then error("no coding agent in " .. block, 0) end
  return agent
elseif cmd == "target" then
  local target, why = lib.target(sid, block)
  if not target then error(why, 0) end
  return target
elseif cmd == "draft" then
  need_block()
  local draft, why = lib.draft(sid, block)
  if not draft then error("could not read " .. block .. ": " .. why, 0) end
  return draft
elseif cmd == "send" then
  need_block()
  local text = args.text
  if args.file then
    text = lib.read_file(args.file)
    if not text then error("cannot read " .. args.file, 0) end
  end
  local ok, why = lib.send(sid, block, text, args.wait)
  if not ok then error(why, 0) end
  return "sent"
elseif cmd == "wait" then
  need_block()
  local r = lib.wait(sid, block, args.since, args.timeout)
  -- Named after the wait: a just-spawned agent hasn't started at its start.
  local conv = lib.conversation(sid, block)
  local agent = (conv and conv.agent) or lib.detect_agent(sid, block) or "agent"
  local tab = lib.tab_of(sid, block) or block
  local head = string.format('%s in tab "%s" (%s): ', agent, tab, block)
  if r.state == "timeout" then error(head .. "no answer before the timeout", 0) end
  if r.state == "gone" then error(head .. "the pane or its agent has gone", 0) end
  local what = ({
    done = "finished. Its answer:",
    error = "stopped with an error" .. (r.msg and (" (" .. r.msg .. ")") or "") .. ". Its last output:",
    blocked = "is waiting on Jacob" .. (r.msg and (" (" .. r.msg .. ")") or "") .. ". Its screen:",
    idle = "was interrupted. Its last output:",
  })[r.state] or (r.state .. ":")
  return head .. what .. "\n\n" .. (r.reply or "(nothing)")
end
error("cmd is is-agent, target, draft, send or wait", 0)
