-- Showing a tab in the Rex app of the computer a key was pressed on, when
-- the session is another machine's (DEV-19366).
--
-- Each Rex app keeps its own view, and moves only when it is sent
-- session.select, by the server that holds the session. The laptop's app is
-- attached to the mini's sessions; a key pressed on it runs its action on
-- the laptop's server, so queueing session.select to ctx.client_id there
-- reaches the app through the laptop's server, which looks the session up on
-- itself and fails ("session … was not found on this server"). Sent from
-- the mini's server (`rex -S <mini> -C <the laptop app> do session.select`),
-- it works (tried by the lead, 2026-12-21).
--
-- The app's name is this machine's ComputerName, which is the label the app
-- gives itself (`rex client ls`, info.label). The action runs on the server
-- of the machine where the key was pressed, so it is this machine's.
--
--   M.computer        this machine's name, or nil (read once, on load)
--   M.select(session, window)
--                     show `window` of `session` in this machine's app,
--                     through each of this server's hosts (`rex hosts`)
--                     until one holds the session. True when one did; false
--                     when the session is this server's own (or none
--                     answered), and the caller queues session.select to
--                     ctx.client_id as before. Never raises.

---@diagnostic disable: undefined-global

local M = {}

local HOME = os.getenv("HOME") or ""
-- The `rex` command. Rex's server may not have it on its PATH, so name the file.
local REX = HOME .. "/Library/Application Support/com.superlogical.rex/RexServer/Versions/Current/Rex Server.app/Contents/MacOS/rex"

local function exec(argv, timeout)
  if not rex.exec then return nil end
  local ok, r = pcall(rex.exec, argv, { timeout = timeout or 5 })
  if ok and r and r.ok then return r.stdout or "" end
  return nil
end

-- Nil in the app's own Lua (no rex.exec) or when scutil can't say.
do
  local out = exec({ "/usr/sbin/scutil", "--get", "ComputerName" }, 3)
  local name = out and out:gsub("%s+$", "")
  if name and name ~= "" then M.computer = name end
end

-- The other servers this one reaches (`rex hosts`), by label: none on a
-- machine whose sessions are all its own, such as the mini.
local function hosts()
  local out = exec({ REX, "hosts", "--json" }, 5)
  local ok, all = pcall(function() return out and rex.json and rex.json.decode(out) end)
  local labels = {}
  for _, h in ipairs(ok and all and all.hosts or {}) do
    if h.label and h.label ~= "" and h.reached ~= false then labels[#labels + 1] = h.label end
  end
  return labels
end

function M.select(session, window)
  if not session or not M.computer then return false end
  local args = { "do", "session.select", "session_id=" .. session }
  if window then args[#args + 1] = "window_id=" .. window end
  for _, host in ipairs(hosts()) do
    local argv = { REX, "-S", host, "-C", M.computer }
    for _, a in ipairs(args) do argv[#argv + 1] = a end
    -- Fails ("not found") on a host that doesn't hold the session.
    if exec(argv, 5) then return true end
  end
  return false
end

return M
