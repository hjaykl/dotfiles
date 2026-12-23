-- Tests for board_here.lua, on stand-in home folders.
--   rex do ~/.config/rex/test/board_here.lua

---@diagnostic disable: undefined-global

local HERE = debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*)/[^/]*$")
local board_here = dofile(HERE .. "/../board_here.lua")

local failures, tally = {}, { passed = 0 }
local function check(name, got, want)
  if got == want then
    tally.passed = tally.passed + 1
  else
    failures[#failures + 1] = string.format("%s\n    want %q\n    got  %q", name, tostring(want), tostring(got))
  end
end

local function sh(script, ...)
  local r = assert(rex.exec({ "/bin/sh", "-c", script, "sh", ... }, { timeout = 5 }))
  assert(r.ok, r.stderr)
  return (r.stdout:gsub("\n$", ""))
end

local base = sh('mktemp -d "${TMPDIR:-/tmp}/board-here.XXXXXX"')
local RUNNER, DEV = "/.local/state/board-screen/runner-checkout", "/Dev/board-screen"
local homes = 0
-- A home folder whose checkouts hold these scripts ({ [checkout] = body }; "" for no script).
local function home(scripts)
  homes = homes + 1
  local dir = base .. "/" .. homes
  sh('mkdir -p "$1"', dir)
  for checkout, body in pairs(scripts) do
    sh('mkdir -p "$1/bin"; [ -z "$2" ] || { printf "#!/bin/sh\\n%s\\n" "$2" > "$1/bin/board-here"; chmod +x "$1/bin/board-here"; }',
      dir .. checkout, body)
  end
  return dir
end

local ok, err = pcall(function()
  -- Empty lists and nulls are what a trip through rex.json would lose.
  local json = '{"agents":[],"since":null,"n":1.50,"text":"it\\u0027s ✓","deep":{"list":[{}]}}'
  sh('printf "%s" "$2" > "$1/answer.json"', base, json)
  local cat = "cat '" .. base .. "/answer.json'"
  check("the JSON comes back whole", board_here.answer(home{ [RUNNER] = cat }), json)
  check("from ~/Dev without a runner's checkout", board_here.answer(home{ [DEV] = cat }), json)
  check("the runner's checkout goes first", board_here.answer(home{ [RUNNER] = cat, [DEV] = "echo 1" }), json)

  check("no board-screen", board_here.answer(home{}), "{}")
  check("no script in it yet", board_here.answer(home{ [RUNNER] = "", [DEV] = "" }), "{}")
  check("a script that fails", board_here.answer(home{ [RUNNER] = "echo 1; exit 3" }), "{}")
  check("not JSON", board_here.answer(home{ [RUNNER] = "echo oops" }), "{}")

  local started = tonumber(sh("date +%s"))
  check("one that hangs", board_here.answer(home{ [RUNNER] = "echo 1; exec sleep 30" }, 1), "{}")
  check("is given up on in time", tonumber(sh("date +%s")) - started <= 3, true)
  check("the timeout is short", board_here.TIMEOUT <= 5, true)
end)
sh('rm -rf "$1"', base)
if not ok then error(err, 0) end

if #failures > 0 then
  error(#failures .. " failed, " .. tally.passed .. " passed\n  " .. table.concat(failures, "\n  "), 0)
end
return tally.passed .. " passed"
