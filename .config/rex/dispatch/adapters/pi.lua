-- pi, for the dispatcher: how to start, resume, stop and restrict it. The
-- contract is harness.md ("The adapter") in the dispatch repo; ops.lua is the
-- only caller. What pi is doing comes from its reporter,
-- ~/.pi/agent/extensions/dispatch.ts. Tested with pi 0.79.10.

---@diagnostic disable: undefined-global

local HERE = debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*)/[^/]*$")
local lib -- agents/lib.lua, loaded when first needed
local function agents()
  lib = lib or dofile(HERE .. "/../../agents/lib.lua")
  return lib
end

local M = {
  name = "pi",
  app = "pi",
  bin = "pi",
  tier = "hooks",
  -- What a form offers; any other text is passed through. `pi --list-models`
  -- has the rest.
  models = {
    "vercel-ai-gateway/anthropic/claude-opus-4.8",
    "vercel-ai-gateway/anthropic/claude-sonnet-4.6",
    "vercel-ai-gateway/anthropic/claude-haiku-4.5",
    "github-copilot/gpt-5.3-codex",
    "github-copilot/claude-haiku-4.5",
    "opencode-go/glm-5.2",
    "opencode-go/kimi-k2.7-code",
    "opencode-go/deepseek-v4-flash",
  },
  efforts = { "off", "minimal", "low", "medium", "high", "xhigh" },
  access = { ["read-only"] = true, write = true, ["write+push"] = true },
}

-- An unattended pi may only read: its access rule is the extension's, and
-- nothing else stands behind it.
function M.access_for(spec)
  if spec.kind == "task" then return spec.access == "read-only" end
  return M.access[spec.access] == true
end

function M.detect(foreground)
  if not foreground then return false end
  local base = agents().basename
  return base(foreground.argv0) == "pi" or base(foreground.name) == "pi"
end

local function read(path)
  local f = path and io.open(path, "r")
  if not f then return nil end
  local s = f:read("*a")
  f:close()
  return s
end

local function write(path, text)
  local f, err = io.open(path .. ".tmp", "w")
  if not f then return nil, tostring(err) end
  f:write(text)
  f:close()
  local ok, why = os.rename(path .. ".tmp", path)
  if not ok then return nil, tostring(why) end
  return true
end

-- The level goes in a file, not the environment, which a resume loses.
function M.prepare(spec, dir)
  local policy = { level = spec.access, kind = spec.kind }
  -- An empty Lua table would be written as an object, so no patterns: no field.
  if spec.allow and #spec.allow > 0 then policy.allow = spec.allow end
  local ok, err = write(dir .. "/pi-access.json", rex.json.encode(policy) .. "\n")
  if not ok then return nil, "could not write pi-access.json: " .. err end
  return nil
end

local function base(spec)
  local argv = { "pi" }
  local function add(...) for _, v in ipairs({ ... }) do argv[#argv + 1] = v end end
  return argv, add, function()
    if spec.model then add("--model", spec.model) end
    if spec.effort then add("--thinking", spec.effort) end
  end
end

local function env(spec)
  local state = os.getenv("DISPATCH_STATE")
  return { DISPATCH_RUN = spec.run, DISPATCH_STATE = state ~= "" and state or nil }
end

-- pi reads a first message that starts with `-` as an option and one that starts
-- with `@` as a file, and has no `--` to say otherwise. A space in front stops
-- both, and the message's hash ignores it.
local function placeholder(file)
  return (read(file) or ""):match("^[-@]") and " {prompt}" or "{prompt}"
end

function M.command(spec, dir)
  local argv, add, options = base(spec)
  options()
  add(placeholder(dir .. "/prompt.md"))
  return { argv = argv, env = env(spec) }
end

function M.resume(spec, snap, _, message_file)
  local id = snap and snap.conversation
  -- pi writes the conversation's file with the first reply; before that there is
  -- an id and nothing to resume.
  if not id or (snap.transcript and not read(snap.transcript)) then return nil, "no_conversation" end
  local argv, add, options = base(spec)
  add("--session", id)
  options()
  if message_file then add(placeholder(message_file)) end
  return { argv = argv, env = env(spec) }
end

-- Ctrl+D ends a running turn (and the command it is running) and leaves, but only
-- from an empty input box: Ctrl+C empties it. The same keys whatever the state, so
-- it doesn't matter that a stop has already changed it. No Escape: it would put
-- messages pi is holding back into the box.
function M.exit_keys()
  return { { key = "ctrl+c" }, { wait = 0.3 }, { key = "ctrl+d" } }
end

-- The input box is between the last two rules on the screen, as Claude Code's is.
function M.draft(vt)
  if not vt or vt == "" then return nil end
  return agents().prompt_box_text(vt)
end

-- "Trust project folder?" comes before any extension is told of the session, so
-- no reporter can say it.
function M.screen_wait(vt)
  local text = (vt or ""):gsub("\27%[[0-9;:?]*[A-Za-z]", "")
  if text:find("Trust project folder?", 1, true) then return "trust", "Trust project folder?" end
  return nil
end

-- The extension picks the file up and gives it to pi as a user message. The file
-- .watching is there while it looks. No such file: this pi has no reporter (a
-- pane adopted after pi started), and the message has to be typed.
function M.deliver(_, dir, msg_id)
  local box = dir .. "/handoff/"
  if not read(box .. ".watching") then return nil, "not_watching" end
  if read(box .. msg_id .. ".md") or read(box .. "handed/" .. msg_id .. ".md") then return true end
  local text = read(dir .. "/queue/" .. msg_id .. ".md")
  if not text then return nil, "no message file" end
  local ok, err = write(box .. msg_id .. ".md", text)
  if not ok then return nil, err end
  return true
end

-- The last reply, for a pane whose turns no reporter told of.
function M.answer(snap)
  if not snap then return nil end
  local path = snap.transcript
  if path and read(path) then
    local r = rex.exec({ "tail", "-n", "400", path }, { timeout = 10 })
    return r and r.ok and agents().final_answer(r.stdout, function(o)
      local m = o.type == "message" and o.message or {}
      return m.role, m.content
    end) or nil
  end
  if not (snap.session and snap.block) then return nil end
  local text, source = agents().last_answer(snap.session, snap.block)
  return source == "transcript" and text or nil
end

return M
