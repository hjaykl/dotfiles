-- Claude Code, as the dispatcher sees it: how to start, resume, stop and
-- restrict it. What it reports while it runs comes from ~/.bin/dispatch-hook.
-- Contract: ~/Dev/dispatch/contracts/harness.md ("The adapter", "Access").
-- ops.lua is the only caller.

---@diagnostic disable: undefined-global

local HERE = debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*)/[^/]*$")
local lib = dofile(HERE .. "/../../agents/lib.lua")

local M = {
  name = "claude",
  app = "claude-code",
  bin = "claude",
  tier = "hooks",
  models = { "haiku", "sonnet", "opus", "fable" },
  efforts = { "low", "medium", "high", "xhigh", "max" },
  access = { ["read-only"] = true, write = true, ["write+push"] = true },
}

-- dontAsk refuses what is not allowed without prompting, so a read-only run
-- can't hang on a question.
local MODE = { ["read-only"] = "dontAsk", write = "auto", ["write+push"] = "auto" }
-- "git -*": an option before the word push (git -C . push). Not "git *", which
-- would refuse `git stash push` and a commit whose message has the word in it.
local DENY = {
  ["read-only"] = { "Edit", "Write", "NotebookEdit", "Bash(git push *)", "Bash(git -* push)", "Bash(git -* push *)" },
  write = { "Bash(git push *)", "Bash(git -* push)", "Bash(git -* push *)", "Bash(gh pr merge *)" },
}

local function settings_path(dir) return dir .. "/claude-settings.json" end

function M.detect(foreground)
  return foreground ~= nil and lib.detect_agent(nil, nil, foreground) == "claude"
end

-- ---- access ----------------------------------------------------------------

-- The caller's file over ours: objects merge, lists append (so it can add a
-- rule, never take one away), anything else is the caller's. jq, because
-- rex.json turns an empty list into {}.
local MERGE = [[
def merge($b): if type == "object" and ($b | type) == "object"
    then reduce ($b | keys_unsorted[]) as $k (.; .[$k] = if has($k) then .[$k] | merge($b[$k]) else $b[$k] end)
  elif type == "array" and ($b | type) == "array" then . + $b
  else $b end;
if length == 2 and all(type == "object") then .[0] as $a | .[1] as $b | $a | merge($b)
else error("not a JSON object") end]]

function M.prepare(spec, dir)
  if not MODE[spec.access] then return nil, "Claude Code has no access level " .. tostring(spec.access) end
  local allow = { "Bash(dispatch done *)" }
  for _, pattern in ipairs(spec.allow or {}) do allow[#allow + 1] = "Bash(" .. pattern .. ")" end
  local settings = { permissions = { allow = allow, deny = DENY[spec.access] } }
  if spec.kind == "task" then
    -- Nobody is watching it, so it pings nobody.
    settings.preferredNotifChannel = "notifications_disabled"
    settings.inputNeededNotifEnabled = false
    settings.agentPushNotifEnabled = false
  end

  local path = settings_path(dir)
  local tmp = path .. ".tmp"
  local f, err = io.open(tmp, "w")
  if not f then return nil, "could not write " .. tmp .. ": " .. tostring(err) end
  f:write(rex.json.encode(settings), "\n")
  f:close()

  local extra = ((spec.extra or {}).claude or {}).settings
  if extra then
    extra = extra:gsub("^~/", (os.getenv("HOME") or "") .. "/")
    local r, why = rex.exec({ "jq", "-s", MERGE, tmp, extra }, { timeout = 5 })
    if not r or not r.ok then
      os.remove(tmp)
      return nil, "could not merge extra.claude.settings (" .. extra .. "): "
        .. ((r and r.stderr or tostring(why)):gsub("%s+$", ""))
    end
    f, err = io.open(tmp, "w")
    if not f then return nil, "could not write " .. tmp .. ": " .. tostring(err) end
    f:write(r.stdout)
    f:close()
  end
  local ok, why = os.rename(tmp, path)
  if not ok then return nil, "could not write " .. path .. ": " .. tostring(why) end
end

-- ---- starting and resuming -------------------------------------------------

local function env(spec) return { DISPATCH_RUN = spec.run, DISPATCH_STATE = os.getenv("DISPATCH_STATE") } end

local function flags(argv, spec, dir)
  local function add(...) for _, v in ipairs{ ... } do argv[#argv + 1] = v end end
  if spec.model then add("--model", spec.model) end
  if spec.effort then add("--effort", spec.effort) end
  add("--permission-mode", MODE[spec.access], "--settings", settings_path(dir))
  return argv
end

-- The prompt goes after "--": one that starts with a dash (a list, say) is
-- otherwise read as an option and Claude Code refuses to start.
local function prompt(argv)
  argv[#argv + 1] = "--"
  argv[#argv + 1] = "{prompt}"
end

function M.command(spec, dir)
  local argv = flags({ "claude" }, spec, dir)
  prompt(argv)
  return { argv = argv, env = env(spec) }
end

function M.resume(spec, snap, dir, message_file)
  if not snap.conversation then return nil, "no_conversation" end
  local argv = flags({ "claude", "--resume", snap.conversation }, spec, dir)
  if message_file then prompt(argv) end
  return { argv = argv, env = env(spec) }
end

-- ---- leaving, and the screen -----------------------------------------------

-- Ctrl+C: stops the turn, refuses an open prompt, clears a draft, and twice
-- at an empty box leaves; spare ones do nothing at the shell. Not Escape and
-- "/exit": "/exit" joins a draft and is sent as a message, it stops at a menu
-- while something runs in the background, and without the waits (an action
-- can't wait) its Enter approved the permission prompt that was open.
function M.exit_keys(_)
  local key, wait = { key = "ctrl+c" }, { wait = 0.4 }
  return { key, wait, key, wait, key, wait, key }
end

-- The prompt box is what is between the last two rules on the screen. Without
-- them (a permission prompt, a menu, not started yet) nobody can tell.
function M.draft(vt)
  -- The text goes in a local first: Rex's Lua (0.1.0-preview.25) crashes on
  -- `for … in (f() .. "x"):gmatch(…)`.
  local text, rules = lib.visible_text(vt or ""), 0
  for line in text:gmatch("[^\n]+") do
    if line:find("──", 1, true) and line:gsub("─", ""):match("^%s*$") then rules = rules + 1 end
  end
  if rules < 2 then return nil end
  return lib.prompt_box_text(vt)
end

-- Is `text`, typed earlier, still in the box and not sent? Nothing else may be in
-- there. Claude Code shows a long paste (some 800 characters, or a few lines) as
-- "[Pasted text #1 +89 lines]", without the count when it is one line.
function M.unsent(vt, text)
  local box = M.draft(vt)
  if not box or box == "" then return false end
  local lines = box:match("^%[Pastedtext#%d+(.*)%]$")
  if lines then
    local _, n = text:gsub("\n", "")
    return lines == (n == 0 and "" or "+" .. n .. "lines")
  end
  -- As prompt_box_text gives it: no blanks, no box edges.
  local sent = text:gsub("\194\160", ""):gsub("%s", ""):gsub("│", "")
  -- A tall box is scrolled to its end: that much of a message is nobody's draft.
  return box == sent or (#box >= 200 and sent:sub(-#box) == box)
end

-- "Trust this folder?" comes before Claude Code has started, so no hook fires.
-- Its selected answer is "No, exit": a bare Enter closes it.
function M.screen_wait(vt)
  -- It writes its spaces as "cursor right", which visible_text leaves out.
  local spaced = (vt or ""):gsub("\27%[(%d*)C", function(n) return (" "):rep(tonumber(n) or 1) end)
  local text = lib.visible_text(spaced)
  -- The folder is the next paragraph, over several rows when it is long.
  local folder = text:match("Trust this folder%?%s*\n%s*\n%s*(.-)%s*\n%s*\n")
  if not folder or not text:find("Yes, I trust this folder", 1, true) then return nil end
  folder = folder:gsub("\n%s*", "")
  return "trust", "Trust this folder? " .. folder
end

-- ---- the answer, when no hook gave one -------------------------------------

function M.answer(snap)
  if not snap.transcript then return nil end
  local r = rex.exec({ "tail", "-n", "400", snap.transcript }, { timeout = 10 })
  if not r or not r.ok then return nil end
  return lib.final_answer(r.stdout, function(o)
    if (o.type ~= "assistant" and o.type ~= "user") or o.isSidechain then return nil end
    return (o.message or {}).role, (o.message or {}).content
  end)
end

return M
