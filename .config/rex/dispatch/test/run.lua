-- Runs the dispatcher's Lua tests: every l*.lua beside this file. Exits non-zero on a failure.
--
--   DISPATCH_STATE=<a scratch folder> rex do …/dispatch/test/run.lua             all of them
--   DISPATCH_STATE=<a scratch folder> rex do …/dispatch/test/run.lua only=l1     one
--   luajit …/dispatch/test/run.lua                                               l1's pure part, without Rex
--
-- (With rex -S unix://<a throwaway server's socket>: see lanes/README.md in the dispatch repo.)
--
-- To add tests, drop an l<something>.lua here; nothing else needs a change. It is run with dofile
-- and finds these globals:
--   check(name, got, want)   counts a pass or a failure; tables are compared all the way down
--   equal(a, b)              true, or false and where they first differ
--   TEST.here                this folder; TEST.fixtures the fixtures' folder
--   TEST.scratch             $DISPATCH_STATE, or nil (then tests that write files must not run)
--   TEST.read(path)          a file's text; TEST.json(path) a JSON file, decoded; TEST.lines(path)
--                            a .jsonl file as a list
--   TEST.strict(text)        decodes JSON keeping what Rex's decoder loses: null is TEST.null, and
--                            an empty list is TEST.empty
--   TEST.skip(why)           say in the summary what was not run
-- An error in a file is a failure of that file; the others still run.

---@diagnostic disable: undefined-global, lowercase-global

local HERE = debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*)/[^/]*$") or "."
local only = rex and rex.args and rex.args.only

-- Rex's Lua is 5.1, and a newer Rex has more: table.unpack is there in 1.1.0-preview.3 and nil in
-- 1.0.1. The Macs don't run the same one, so the tests get only what 5.1 has, whichever runs them.
for lib, names in pairs{
  table = { "unpack", "pack", "move" }, string = { "pack", "packsize", "unpack" }, _G = { "utf8", "bit", "bit32" },
} do
  for _, name in ipairs(names) do _G[lib][name] = nil end
end

-- Counts live in a table: in rex do, once a pcall has caught an error, assignments to an upvalue
-- stop reaching the caller.
local tally = { passed = 0, failed = 0, out = {}, skipped = {} }

function equal(a, b, where)
  where = where or ""
  if a == b then return true end
  if type(a) ~= "table" or type(b) ~= "table" then
    return false, string.format("%s: got %s, want %s", where == "" and "value" or where, tostring(a), tostring(b))
  end
  for k in pairs(b) do
    local same, why = equal(a[k], b[k], where .. "." .. tostring(k))
    if not same then return false, why end
  end
  for k in pairs(a) do
    if b[k] == nil then return false, where .. "." .. tostring(k) .. ": got " .. tostring(a[k]) .. ", want nothing" end
  end
  return true
end

function check(name, got, want)
  local same, why = equal(got, want)
  if same then tally.passed = tally.passed + 1
  else tally.failed = tally.failed + 1; tally.out[#tally.out + 1] = "✗ " .. name .. "\n    " .. why end
  return same
end

TEST = { here = HERE, fixtures = HERE .. "/fixtures", null = {}, empty = {} }
TEST.scratch = os.getenv("DISPATCH_STATE")
if TEST.scratch == "" then TEST.scratch = nil end

function TEST.skip(why) tally.skipped[#tally.skipped + 1] = why end

function TEST.read(path)
  local f = assert(io.open(path, "r"))
  local s = f:read("*a")
  f:close()
  return s
end

-- A small JSON reader, strict about null and empty lists. With `loose` it reads as Rex does.
local ESC = { b = "\b", f = "\f", n = "\n", r = "\r", t = "\t" }
local function utf8(n)
  if n < 128 then return string.char(n) end
  if n < 2048 then return string.char(192 + math.floor(n / 64), 128 + n % 64) end
  if n < 65536 then return string.char(224 + math.floor(n / 4096), 128 + math.floor(n / 64) % 64, 128 + n % 64) end
  return string.char(240 + math.floor(n / 262144), 128 + math.floor(n / 4096) % 64, 128 + math.floor(n / 64) % 64, 128 + n % 64)
end
local WORDS = { ["true"] = true, ["false"] = false }

local function parse(text, loose)
  local value
  local function skip(i) return text:match("^[ \t\r\n]*()", i) end
  local function str(i) -- i is at the opening quote
    local out = {}
    i = i + 1
    while true do
      local plain, j = text:match('^([^"\\]*)()', i)
      out[#out + 1] = plain
      local c = text:sub(j, j)
      if c == '"' then return table.concat(out), j + 1 end
      if c ~= "\\" then error("unfinished string") end
      local e = text:sub(j + 1, j + 1)
      i = j + 2
      if e == "u" then
        local n = tonumber(text:sub(i, i + 3), 16)
        i = i + 4
        if n >= 55296 and n < 56320 then
          n = 65536 + (n - 55296) * 1024 + tonumber(text:sub(i + 2, i + 5), 16) - 56320
          i = i + 6
        end
        out[#out + 1] = utf8(n)
      else out[#out + 1] = ESC[e] or e end
    end
  end
  function value(i)
    i = skip(i)
    local c = text:sub(i, i)
    if c == '"' then return str(i) end
    if c == "{" or c == "[" then
      local close, t, n = c == "{" and "}" or "]", {}, 0
      i = skip(i + 1)
      if text:sub(i, i) == close then return (c == "[" and not loose) and TEST.empty or t, i + 1 end
      while true do
        local k, v
        if c == "{" then k, i = str(i); i = skip(i) + 1 else n = n + 1; k = n end
        v, i = value(i)
        if not (loose and v == TEST.null) then t[k] = v end
        i = skip(i)
        local s = text:sub(i, i)
        i = skip(i + 1)
        if s == close then return t, i end
        if s ~= "," then error("expected , or " .. close .. " at byte " .. i) end
      end
    end
    local word = text:match("^%a+", i)
    if word == "null" then return TEST.null, i + 4 end
    if WORDS[word] ~= nil then return WORDS[word], i + #word end
    local num = text:match("^[-+.%deE]+", i)
    if not tonumber(num) then error("not JSON at byte " .. i) end
    return tonumber(num), i + #num
  end
  local v, i = value(1)
  if skip(i) <= #text then error("something after the JSON at byte " .. i) end
  return v
end

function TEST.strict(text) return parse(text, false) end
function TEST.decode(text)
  if rex then return rex.json.decode(text) end
  return parse(text, true)
end
function TEST.json(path) return TEST.decode(TEST.read(path)) end
function TEST.lines(path)
  local out = {}
  for line in TEST.read(path):gmatch("[^\n]+") do out[#out + 1] = TEST.decode(line) end
  return out
end

local names = {}
if rex then
  local r = rex.exec({ "/bin/ls", HERE }, { timeout = 5 })
  for name in r.stdout:gmatch("[^\n]+") do
    if name:match("^l.*%.lua$") and (not only or name == only .. ".lua") then names[#names + 1] = name end
  end
else
  names = { "l1.lua" } -- the only one with anything to run outside Rex
end

local report = {}
for _, name in ipairs(names) do
  local passed, failed = tally.passed, tally.failed
  local ok, err = pcall(dofile, HERE .. "/" .. name)
  if not ok then
    tally.failed = tally.failed + 1
    tally.out[#tally.out + 1] = "✗ " .. name .. " stopped: " .. tostring(err)
  end
  report[#report + 1] = string.format("%s: %d passed, %d failed", name, tally.passed - passed, tally.failed - failed)
end
if #names == 0 then tally.failed = 1; report[1] = "no tests found" end

for _, s in ipairs(tally.skipped) do report[#report + 1] = "not run: " .. s end
for _, s in ipairs(tally.out) do report[#report + 1] = s end
local text = table.concat(report, "\n")
if tally.failed > 0 then error(text, 0) end
print(text)
