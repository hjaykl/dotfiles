-- The agent commands that wait or that scripts outside Rex call, as a script
-- (rex.sleep works only in scripts). ~/.bin/rex-agent is a shim over it.
--
--   rex do ~/.config/rex/agents/cli.lua cmd=is-agent block=BLOCK   fails unless BLOCK runs an agent
--   rex do ~/.config/rex/agents/cli.lua cmd=target                 the block Hunk notes go to
--   rex do ~/.config/rex/agents/cli.lua cmd=draft block=BLOCK      what is typed in its prompt
--   rex do ~/.config/rex/agents/cli.lua cmd=send block=BLOCK file=FILE [wait=SECONDS]
--   rex do ~/.config/rex/agents/cli.lua cmd=send block=BLOCK text=TEXT [wait=SECONDS]
--
-- send waits while the agent's prompt holds a draft (default up to 600 s,
-- or $HUNK_DRAFT_WAIT via the shim), then pastes and submits. Pass -s or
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
end

local cmd = args.cmd
if cmd == "is-agent" then
  need_block()
  local agent = lib.detect_agent(sid, block)
  if not agent then error("no coding agent in " .. block, 0) end
  return agent
elseif cmd == "target" then
  local target, why = lib.target(sid)
  if not target then error(why, 0) end
  return target
elseif cmd == "draft" then
  need_block()
  return lib.draft(sid, block)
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
end
error("cmd is is-agent, target, draft or send", 0)
