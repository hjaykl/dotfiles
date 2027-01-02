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
--   M.show(host, session, window)
--                     the same through one host, by its label
--   M.hosts()         the labels of the other servers this one reaches
--   M.ask(hosts, argv)
--                     `rex <argv>` on each of these at once (below)
--   M.session_at(n)   the nth session in the app's sidebar order (below)

---@diagnostic disable: undefined-global

local M = {}

local HOME = os.getenv("HOME") or ""
-- The `rex` command. Rex's server may not have it on its PATH, so name the file.
-- REX_CLI: a test's stand-in, which reaches no server but the test's own.
local REX = os.getenv("REX_CLI") or HOME .. "/Library/Application Support/com.superlogical.rex/RexServer/Versions/Current/Rex Server.app/Contents/MacOS/rex"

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
    -- Rex 1.1 nests the host's own fields under "host".
    local label = (h.host or h).label
    if label and label ~= "" and h.reached ~= false then labels[#labels + 1] = label end
  end
  return labels
end

M.rex, M.hosts = REX, hosts

function M.show(host, session, window)
  if not session or not M.computer then return false end
  local argv = { REX, "-S", host, "-C", M.computer, "do", "session.select", "session_id=" .. session }
  if window then argv[#argv + 1] = "window_id=" .. window end
  return exec(argv, 5) ~= nil
end

function M.select(session, window)
  if not session or not M.computer then return false end
  for _, host in ipairs(hosts()) do
    -- Fails ("not found") on a host that doesn't hold the session.
    if M.show(host, session, window) then return true end
  end
  return false
end

-- Asks every host in `labels` at once, so that one asleep holds up none that
-- answers, and returns the first that succeeds: its label and what it printed.
-- Else nil, and what the last to fail said. A host that is away has 4 seconds.
function M.ask(labels, args)
  local asked, why = {}, nil
  for _, label in ipairs(labels) do
    local argv = { REX, "-S", label, "--timeout", "4s" }
    for _, a in ipairs(args) do argv[#argv + 1] = a end
    local h, err = rex.exec.start(argv, { timeout = 5 })
    if h then asked[#asked + 1] = { h = h, label = label } else why = err end
  end
  while #asked > 0 do
    for i = #asked, 1, -1 do
      local a = asked[i]
      local r = a.h:wait(0.02)
      if r then
        table.remove(asked, i)
        if r.ok then
          for _, other in ipairs(asked) do other.h:kill() end
          return a.label, r.stdout
        end
        why = r.stderr
      end
    end
  end
  return nil, why
end

-- The app's `index`th session, as its sidebar lists them: this server's, then
-- each host's. Shows it on the tab it was last on. False when there is none;
-- for one of this server's own, returns its id for the caller to queue.
function M.session_at(index)
  local own = rex.call("session.list", {})
  own = own and own.sessions or {}
  if own[index] then return own[index].session_id end
  index = index - #own
  for _, host in ipairs(hosts()) do
    local out = exec({ REX, "-S", host, "ls", "--json" }, 3)
    local ok, list = pcall(function() return out and rex.json.decode(out).sessions end)
    list = ok and list or {}
    if list[index] then
      exec({ REX, "-S", host, "-C", M.computer or "", "do", "session.select", "session_id=" .. list[index].session_id }, 5)
      return true
    end
    index = index - #list
  end
  return false
end

return M
