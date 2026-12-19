-- STAND-IN for L1's store.lua, so L4's tests run before it is merged. Deleted
-- at I1. Only what ops.lua and init.lua call, with lua-api.md's signatures.
-- ops.lua uses the real file when it is there.

---@diagnostic disable: undefined-global

local HERE = debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*)/[^/]*$")
local reduce = dofile(HERE .. "/reduce.lua")
local HOME = os.getenv("HOME") or ""

local M = {}

function M.root() return os.getenv("DISPATCH_STATE") or (HOME .. "/.local/state/dispatch") end

function M.exists(path)
  local f = io.open(path)
  if f then f:close() end
  return f ~= nil
end
function M.read(path)
  local f = io.open(path, "rb")
  if not f then return nil end
  local s = f:read("*a")
  f:close()
  return s
end
local function folder(path) rex.exec({ "/bin/mkdir", "-p", path }, { timeout = 5 }) end
function M.write(path, text)
  local f, err = io.open(path .. ".tmp", "wb")
  if not f then
    folder(path:match("^(.*)/"))
    f, err = io.open(path .. ".tmp", "wb")
    if not f then return nil, err end
  end
  f:write(text)
  f:close()
  return os.rename(path .. ".tmp", path)
end
function M.read_json(path)
  local s = M.read(path)
  return s and rex.json.decode(s) or nil
end
function M.write_json(path, t) return M.write(path, rex.json.encode(t) .. "\n") end

function M.duration(v)
  if type(v) == "number" then return v end
  if v == nil or v == "none" then return nil end
  local n, unit = tostring(v):match("^(%d+%.?%d*)([smhd]?)$")
  return n and tonumber(n) * (({ m = 60, h = 3600, d = 86400 })[unit] or 1) or nil
end

local function over(base, t)
  for k, v in pairs(t or {}) do
    if type(v) == "table" and type(base[k]) == "table" and k ~= "per_owner" then over(base[k], v) else base[k] = v end
  end
  return base
end
function M.config()
  return over({
    limits = { active = 8, per_owner = { ["job:*"] = 4 }, per_session = 12 },
    defaults = {
      task = { timeout = "30m", wait_limit = "10m", keep_tab = "on-failure", access = "read-only" },
      session = { keep_tab = "always", access = "write" },
    },
    jobs_session = "jobs", jobs_repo = "~/Dev/jobs", app = "~/Dev/dispatch", tick = true, keep = {},
  }, M.read_json(os.getenv("DISPATCH_CONFIG") or (HOME .. "/.config/dispatch/config.json")))
end
function M.profiles()
  local p = M.read_json(os.getenv("DISPATCH_PROFILES") or (HOME .. "/.config/agents/profiles.json"))
    or { default = "claude", profiles = { claude = { harness = "claude" } } }
  for _, v in pairs(p.profiles) do v.harness = v.harness or v.agent end
  return p
end

function M.now() return os.date("!%Y-%m-%dT%H:%M:%SZ") end

local ABC = "abcdefghijklmnopqrstuvwxyz0123456789"
local function draw(n)
  local f = io.open("/dev/urandom", "rb")
  local bytes, out = f:read(n), {}
  f:close()
  for i = 1, n do
    local k = bytes:byte(i) % 36 + 1
    out[i] = ABC:sub(k, k)
  end
  return table.concat(out)
end
function M.dir(run) return M.root() .. "/runs/" .. run end
function M.path(run, name) return M.dir(run) .. "/" .. name end
function M.new_id()
  local id
  repeat id = os.date("%m%d-%H%M-") .. draw(4) until not M.exists(M.path(id, "run.json"))
  return id
end
function M.new_msg_id() return "m-" .. draw(6) end

function M.hash(text)
  local r = rex.exec({ "/usr/bin/shasum", "-a", "256" }, { stdin = reduce.norm(text), timeout = 5 })
  return r.stdout:sub(1, 16)
end

local function key_file(key)
  local safe, n = key:gsub("[^A-Za-z0-9._@-]", "_")
  if n > 0 or #key > 120 then safe = safe:sub(1, 120) .. "-" .. M.hash(key) end
  return M.root() .. "/index/key/" .. safe
end
local function first_line(path) return (M.read(path) or ""):match("^[^\n]+") end
local function bare(block) return (block:gsub("^block:", "")) end
function M.key_run(key) return first_line(key_file(key)) end
function M.block_run(block) return first_line(M.root() .. "/index/block/" .. bare(block)) end
function M.set_block(block, run) return M.write(M.root() .. "/index/block/" .. bare(block), run .. "\n") end

function M.create(spec)
  spec.run = spec.run or M.new_id()
  M.write_json(M.path(spec.run, "run.json"), spec)
  if spec.key then M.write(key_file(spec.key), spec.run .. "\n") end
  M.write(M.root() .. "/index/open/" .. spec.run, "")
  return spec.run
end
function M.append(run, line)
  line.t, line.run = line.t or M.now(), run
  local f = assert(io.open(M.path(run, "events.jsonl"), "ab"))
  f:write(rex.json.encode(line) .. "\n")
  f:close()
  if not M.exists(M.root() .. "/index/open/" .. run) then M.write(M.root() .. "/index/open/" .. run, "") end
  return line
end
function M.lines(run, from)
  local text = (M.read(M.path(run, "events.jsonl")) or ""):sub((from or 0) + 1)
  local out, upto = {}, from or 0
  for l in text:gmatch("([^\n]*)\n") do
    out[#out + 1] = rex.json.decode(l)
    upto = upto + #l + 1
  end
  return out, upto
end
function M.snapshot(run)
  local lines, upto = M.lines(run)
  local s
  for _, l in ipairs(lines) do s = reduce.fold(s, l) end
  if s then s.upto = upto end
  return s
end

local function ls(path)
  local out = {}
  local r = rex.exec({ "/bin/ls", path }, { timeout = 5 })
  for l in (r and r.ok and r.stdout or ""):gmatch("[^\n]+") do out[#out + 1] = l end
  return out
end
function M.open() return ls(M.root() .. "/index/open") end
function M.done(run) os.remove(M.root() .. "/index/open/" .. run) end
function M.runs(opts)
  opts = opts or {}
  local all, out = ls(M.root() .. "/runs"), {}
  for i = #all, 1, -1 do
    local spec = M.read_json(M.path(all[i], "run.json"))
    local old = opts.since and spec and reduce.epoch(M.now()) - reduce.epoch(spec.created) > opts.since
    if spec and not old then out[#out + 1] = all[i] end
    if opts.limit and #out >= opts.limit then break end
  end
  return out
end
function M.daemon()
  local d = M.read_json(M.root() .. "/daemon.json")
  if not d then return {}, false end
  return d, d.beat ~= nil and reduce.epoch(M.now()) - reduce.epoch(d.beat) < 20
end

return M
