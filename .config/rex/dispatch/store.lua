-- The state folder: where everything is, and the only code in Lua that reads or writes it.
-- contracts/files.md (in the dispatch repo) is the layout and who may write what.
--
--   local store = dofile(HERE .. "/store.lua")
--
-- Keeps nothing between calls. Works in an action and in a script; never sleeps. A function that
-- can fail in an expected way returns nil and why.
--
-- Rex's JSON loses two things, which is why there is an encoder here: a null is dropped when it is
-- read (and cannot be written), and an empty table is always written {}. `fields` (see
-- reduce.FIELDS) says which nil fields to write as null and which empty tables are lists.

---@diagnostic disable: undefined-global

local HERE = debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*)/[^/]*$")
local reduce = dofile(HERE .. "/reduce.lua")

local M = {}

local HOME = os.getenv("HOME") or ""
local RUN_ID = "^%d%d%d%d%-%d%d%d%d%-[a-z0-9][a-z0-9][a-z0-9][a-z0-9]$"
local LINE_MAX = 4095 -- bytes, with its newline: one line is one write (files.md, "Appending a line")
local ALIVE = 20 -- seconds a heartbeat is good for

-- ---- where things are ------------------------------------------------------

local function env(name) local v = os.getenv(name) if v and v ~= "" then return v end return nil end
local function expand(path) return (path:gsub("^~", function() return HOME end)) end

function M.root() return env("DISPATCH_STATE") or HOME .. "/.local/state/dispatch" end
function M.dir(run) return M.root() .. "/runs/" .. run end
function M.path(run, name) return M.dir(run) .. "/" .. name end

-- ---- JSON ------------------------------------------------------------------

local ESCAPES = { ['"'] = '\\"', ["\\"] = "\\\\", ["\n"] = "\\n", ["\r"] = "\\r", ["\t"] = "\\t" }
local function quote(s)
  return '"' .. s:gsub('[%c"\\]', function(c) return ESCAPES[c] or string.format("\\u%04x", c:byte()) end) .. '"'
end

local function number(n)
  if n == math.floor(n) and math.abs(n) < 1e15 then return string.format("%.0f", n) end
  local short = string.format("%.14g", n)
  return tonumber(short) == n and short or string.format("%.17g", n)
end

function M.encode(v, fields)
  local kind = type(v)
  if kind == "string" then return quote(v) end
  if kind == "number" then return number(v) end
  if kind ~= "table" then return v == nil and "null" or tostring(v) end
  fields = fields or {}
  local out = {}
  if #v > 0 or fields.list then
    for i, item in ipairs(v) do out[i] = M.encode(item, { unpack(fields) }) end
    return "[" .. table.concat(out, ",") .. "]"
  end
  local keys, seen = {}, {}
  for k in pairs(v) do keys[#keys + 1] = tostring(k); seen[tostring(k)] = true end
  for _, k in ipairs(fields) do if not seen[k] then keys[#keys + 1] = k end end
  table.sort(keys)
  for i, k in ipairs(keys) do out[i] = quote(k) .. ":" .. M.encode(v[k], fields[k]) end
  return "{" .. table.concat(out, ",") .. "}"
end

-- A table, or nil and why. (A null field is simply missing.)
local function decode(text)
  local v, err = rex.json.decode(text)
  if type(v) ~= "table" then return nil, err or "not a JSON object" end
  return v
end

-- ---- files -----------------------------------------------------------------

function M.exists(path)
  local f = io.open(path, "r")
  if f then f:close() end
  return f ~= nil
end

function M.read(path)
  local f = io.open(path, "r")
  if not f then return nil end
  local s = f:read("*a")
  f:close()
  return s
end

local function mkdir(path) return rex.exec({ "/bin/mkdir", "-p", path }, { timeout = 5 }) end

-- Open for writing or appending, making the folder when it is not there.
local function open_for(path, mode)
  local f = io.open(path, mode)
  if f then return f end
  mkdir(path:match("^(.*)/[^/]*$"))
  return io.open(path, mode)
end

-- The whole file or the old one, never half of it.
function M.write(path, text)
  local f, err = open_for(path .. ".tmp", "w")
  if not f then return nil, err end
  local ok, why = f:write(text)
  f:close()
  if not ok then return nil, why end
  ok, why = os.rename(path .. ".tmp", path)
  if not ok then return nil, why end
  return true
end

-- One write to a file opened for appending: two writers' lines cannot mix.
local function append(path, text, open)
  local f, err = open(path, "a")
  if not f then return nil, err end
  local ok, why = f:write(text)
  f:close()
  if not ok then return nil, why end
  return true
end

function M.read_json(path)
  local text = M.read(path)
  if not text then return nil, "no such file: " .. path end
  return decode(text)
end

function M.write_json(path, value, fields) return M.write(path, M.encode(value, fields) .. "\n") end

-- The names in a folder, in the order ls gives with these flags. Empty when there is no folder.
local function list(path, flags)
  local r = rex.exec({ "/bin/ls", flags or "-1", path }, { timeout = 10 })
  local names = {}
  for name in ((r and r.ok and r.stdout) or ""):gmatch("[^\n]+") do names[#names + 1] = name end
  return names
end

-- ---- times, hashes, ids ----------------------------------------------------

function M.now() return os.date("!%Y-%m-%dT%H:%M:%SZ") end

-- "20m", "90s", "2h", "1d" or a number, in seconds. nil for "none"; nil and "bad_args" for anything else.
function M.duration(v)
  if v == nil or v == "" or v == "none" then return nil end
  local n, unit = tostring(v):match("^(%d+%.?%d*)([smhd]?)$")
  if not n then return nil, "bad_args", "not a duration (90s, 20m, 2h, 1d, or a number of seconds): " .. tostring(v) end
  return tonumber(n) * ({ s = 1, m = 60, h = 3600, d = 86400 })[unit == "" and "s" or unit]
end

function M.hash(text)
  local r, err = rex.exec({ "/usr/bin/shasum", "-a", "256" }, { stdin = reduce.norm(text), timeout = 10 })
  local hex = r and r.ok and r.stdout:match("^%x+")
  if not hex then error("shasum: " .. tostring(err or (r and r.stderr))) end
  return hex:sub(1, 16)
end

local LETTERS = "abcdefghijklmnopqrstuvwxyz0123456789"
local function letters(n)
  local out = {}
  for i = 1, n do local k = math.random(#LETTERS) out[i] = LETTERS:sub(k, k) end
  return table.concat(out)
end

function M.new_id()
  local id
  repeat id = os.date("%m%d-%H%M-") .. letters(4) until not M.exists(M.dir(id))
  return id
end

function M.new_msg_id(run)
  local id
  repeat id = "m-" .. letters(6) until not M.exists(M.path(run, "queue/" .. id .. ".md"))
  return id
end

-- When a run was made, to the minute, from its id. The id has no year: it is the latest one that
-- does not put the run in the future.
local function made_at(id)
  local mo, d, h, mi = id:match("^(%d%d)(%d%d)%-(%d%d)(%d%d)")
  local now = os.time()
  local at = { year = tonumber(os.date("%Y", now)), month = tonumber(mo), day = tonumber(d), hour = tonumber(h), min = tonumber(mi), sec = 0 }
  local t = os.time(at)
  if t > now + 86400 then at.year = at.year - 1; t = os.time(at) end
  return t
end

-- The run ids among `names`, oldest first; those of one minute stay in the order they came.
local function by_age(names)
  local runs = {}
  for i, id in ipairs(names) do
    if id:match(RUN_ID) then runs[#runs + 1] = { id = id, at = made_at(id), i = i } end
  end
  table.sort(runs, function(a, b) if a.at ~= b.at then return a.at < b.at end return a.i < b.i end)
  return runs
end

-- ---- settings --------------------------------------------------------------

-- config.schema.json's defaults. A setting that is absent gets its default whole: a `per_owner` of
-- his own replaces the default one.
local function config_defaults()
  return {
    limits = { active = 8, per_owner = { ["job:*"] = 4 }, per_session = 12 },
    defaults = {
      task = { timeout = "30m", wait_limit = "10m", keep_tab = "on-failure", access = "read-only" },
      session = { keep_tab = "always", access = "write" }, -- no timeout, no wait_limit
    },
    jobs_session = "jobs", jobs_repo = "~/Dev/jobs", app = "~/Dev/dispatch",
    tick = true, keep = {},
  }
end

-- Which settings are groups, whose own settings are filled in one by one.
local GROUPS = { limits = {}, defaults = { task = {}, session = {} } }
local function fill(given, defaults, groups)
  for k, v in pairs(defaults) do
    if given[k] == nil then given[k] = v
    elseif groups[k] and type(given[k]) == "table" then fill(given[k], v, groups[k]) end
  end
  return given
end

-- `"timeout": null` means no limit, which is not the same as leaving it out (30m); Rex's decoder
-- makes them the same. So each null outside a string is made the string "none" first.
local function nulls_to_none(text)
  local out, i = {}, 1
  while i <= #text do
    local quoted = text:find('"', i, true)
    out[#out + 1] = text:sub(i, (quoted or #text + 1) - 1):gsub("null", '"none"')
    if not quoted then break end
    local j = quoted + 1
    while j <= #text and text:sub(j, j) ~= '"' do j = j + (text:sub(j, j) == "\\" and 2 or 1) end
    out[#out + 1] = text:sub(quoted, j)
    i = j + 1
  end
  return table.concat(out)
end

-- Every setting, defaults filled in, `~` expanded in paths. A timeout or wait_limit may be "none".
-- A file that can't be read as JSON gives the defaults, and why as a second value.
function M.config()
  local text = M.read(env("DISPATCH_CONFIG") or HOME .. "/.config/dispatch/config.json")
  local given, err = {}, nil
  if text then given, err = decode(nulls_to_none(text)) end
  local c = fill(given or {}, config_defaults(), GROUPS)
  c.app, c.jobs_repo = expand(c.app), expand(c.jobs_repo)
  for _, k in ipairs(c.keep) do
    if k.cwd then k.cwd = expand(k.cwd) end
    if k.log then k.log = expand(k.log) end
  end
  return c, err
end

-- As config: a file that is there and broken gives the one default profile, and why.
function M.profiles()
  local text = M.read(env("DISPATCH_PROFILES") or HOME .. "/.config/agents/profiles.json")
  local p, err
  if text then p, err = decode(text) end
  if not p then return { default = "claude", profiles = { claude = { harness = "claude" } } }, err end
  p.profiles = p.profiles or {}
  for _, profile in pairs(p.profiles) do
    profile.harness, profile.agent = profile.harness or profile.agent, nil
  end
  return p
end

-- ---- the indexes -----------------------------------------------------------

local function index(kind, name) return M.root() .. "/index/" .. kind .. "/" .. name end
local function read_index(kind, name)
  local s = M.read(index(kind, name))
  return s and s:match("^[^\n]+")
end

local function uuid(block) return (block:gsub("^block:", "")) end
function M.block_run(block) return block and read_index("block", uuid(block)) or nil end
function M.set_block(block, run) return M.write(index("block", uuid(block)), run .. "\n") end

-- A key can hold anything; its file name can't. One `_` for each character (not byte) replaced.
local function key_name(key)
  local name = key:gsub("[\192-\255][\128-\191]*", "_"):gsub("[^A-Za-z0-9._@-]", "_")
  if name ~= key or #name > 120 then name = name .. "-" .. M.hash(key) end
  return name
end
function M.key_run(key) return key and read_index("key", key_name(key)) or nil end

-- Make sure a run is looked at: an empty file, left alone when it is there (its age is the order
-- runs of one minute start in).
local function mark_open(run)
  local path = index("open", run)
  if M.exists(path) then return true end
  return append(path, "", open_for)
end

-- The runs that are not wound up, oldest first.
function M.open()
  local runs = by_age(list(M.root() .. "/index/open", "-1tr"))
  for i, r in ipairs(runs) do runs[i] = r.id end
  return runs
end

function M.done(run) os.remove(index("open", run)) end

-- Run ids, newest first. opts.since: made within this many seconds. opts.limit: at most this many.
function M.runs(opts)
  opts = opts or {}
  local oldest = opts.since and os.time() - opts.since - 59 -- an id says the minute, not the second
  local all, out = by_age(list(M.root() .. "/runs")), {}
  for i = #all, 1, -1 do
    if opts.limit and #out >= opts.limit then break end
    if oldest and all[i].at < oldest then break end
    out[#out + 1] = all[i].id
  end
  return out
end

-- ---- one start at a time ---------------------------------------------------

-- Looking whether there is room (or whether a key was used) and taking the place are two steps, and
-- actions and the listening script run side by side. The lock is an empty folder. An action is cut off
-- at 30 s, so a lock older than 45 s belongs to nobody; find looks at its age and removes it in one go.
-- True, or nil when it is still another's after `seconds`.
function M.lock(seconds)
  mkdir(M.root())
  local r = rex.exec({ "/bin/sh", "-c", [[
    n=0
    until /bin/mkdir "$1" 2>/dev/null; do
      n=$((n + 1)); [ $n -le "$2" ] || exit 1
      /usr/bin/find "$1" -maxdepth 0 -mtime +45s -exec /bin/rmdir {} \; 2>/dev/null
      /bin/sleep 0.1
    done]], "sh", M.root() .. "/start.lock", tostring(seconds * 10) }, { timeout = seconds + 5 })
  return r and r.ok or nil
end
function M.unlock() rex.exec({ "/bin/rmdir", M.root() .. "/start.lock" }, { timeout = 5 }) end

-- ---- a run -----------------------------------------------------------------

local SPEC_FIELDS = {
  "profile", "model", "effort", "label", "session", "new_session", "split", "anchor", "ratio",
  "timeout_s", "wait_limit_s", "budget_usd", "ref", "from", "key",
  allow = { list = true },
}

-- Make a run's folder, its run.json and its index entries. Fills in spec.run and spec.created.
-- (prompt.md and the `created` line are the caller's.)
function M.create(spec)
  spec.run = spec.run or M.new_id()
  spec.created = spec.created or M.now()
  local ok, err = M.write_json(M.path(spec.run, "run.json"), spec, SPEC_FIELDS)
  if ok and spec.key then ok, err = M.write(index("key", key_name(spec.key)), spec.run .. "\n") end
  if ok then ok, err = mark_open(spec.run) end
  if not ok then return nil, "write_failed", err end
  return spec.run
end

-- The fields that hold text for people. A line that is too long loses the end of its longest one.
local CUT = { "text", "message", "summary", "preview", "command", "reason", "label", "from" }
local function encode_short(line)
  local text = M.encode(line)
  while #text >= LINE_MAX do
    local longest
    for _, k in ipairs(CUT) do
      if type(line[k]) == "string" and (not longest or #line[k] > #line[longest]) then longest = k end
    end
    if not longest or #line[longest] < 40 then error("a journal line of " .. #text .. " bytes: " .. text:sub(1, 200)) end
    -- A quarter off, and the last character if it may have been cut in half.
    line[longest] = line[longest]:sub(1, math.floor(#line[longest] * 3 / 4)):gsub("[\192-\255][\128-\191]*$", "")
    text = M.encode(line)
  end
  return text
end

-- Append a line to a run's journal. Fills in `t` and `run`; gives the line back as written.
function M.append(run, line)
  line.t, line.run = line.t or M.now(), line.run or run
  local text = encode_short(line)
  local ok, err = append(M.path(run, "events.jsonl"), text .. "\n", io.open)
  if not ok then return nil, "no_such_run", err end
  mark_open(run)
  return line
end

-- The journal's whole lines from byte `from`: the lines, the byte after the last of them, and the
-- byte each starts at (for store.stream). What follows the last newline is still being written and
-- is left. A whole line that is not JSON is passed over.
function M.lines(run, from)
  local lines, starts, at = {}, {}, from or 0
  local f = io.open(M.path(run, "events.jsonl"), "r")
  if not f then return lines, at, starts end
  f:seek("set", at)
  local text = f:read("*a") or ""
  f:close()
  local i = 1
  while true do
    local nl = text:find("\n", i, true)
    if not nl then break end
    local line = decode(text:sub(i, nl - 1))
    if line then lines[#lines + 1] = line; starts[#starts + 1] = at + i - 1 end
    i = nl + 1
  end
  return lines, at + i - 1, starts
end

local function journal_size(run)
  local f = io.open(M.path(run, "events.jsonl"), "r")
  if not f then return nil end
  local size = f:seek("end")
  f:close()
  return size
end

-- What state the run is in now, whether or not the listening script is up. Never writes.
-- nil when there is no such run (or nothing in its journal yet).
function M.snapshot(run)
  local size = journal_size(run)
  if not size then return nil end
  -- A saved snapshot this code can't carry on from is no loss: the journal has everything.
  local snap = M.read_json(M.path(run, "state.json"))
  if snap and not (snap.api == reduce.API and snap._ and snap.messages and (snap.upto or size + 1) <= size) then snap = nil end
  local lines, upto = M.lines(run, snap and snap.upto or 0)
  for _, line in ipairs(lines) do snap = reduce.fold(snap, line) end
  if snap then snap.upto = upto end
  return snap
end

-- ---- the listening script's own writes -------------------------------------

function M.save(run, snap)
  local ok, err = M.write_json(M.path(run, "state.json"), snap, reduce.FIELDS)
  if ok and reduce.TERMINAL[snap.state] then
    ok, err = M.write_json(M.path(run, "result.json"), reduce.result(snap), reduce.RESULT_FIELDS)
  end
  return ok, err
end

-- Copy a line to today's stream. `at` is the byte in its run's journal where it starts.
function M.stream(line, at)
  local copy = { at = at }
  for k, v in pairs(line) do copy[k] = v end
  return append(M.root() .. "/events/" .. os.date("!%Y-%m-%d") .. ".jsonl", M.encode(copy) .. "\n", open_for)
end

-- The heartbeat. `beat` and `api` are filled in.
function M.beat(info)
  info.beat, info.api = M.now(), reduce.API
  return M.write_json(M.root() .. "/daemon.json", info)
end

-- What daemon.json says ({} when there is none), and whether the script is alive.
function M.daemon()
  local info = M.read_json(M.root() .. "/daemon.json") or {}
  local beat = info.beat and reduce.epoch(info.beat)
  return info, beat ~= nil and os.time() - beat < ALIVE
end

return M
