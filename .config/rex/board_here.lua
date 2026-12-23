-- What this machine's board-screen says of its own agents, for a board screen
-- on another machine: the action `board_here` (init.lua).
--
--   rex -S <host> do board_here --json
--
-- It has to be an action installed on each machine: a script sent with
-- `rex -S <host> do` runs its Lua on the machine that sends it, so it can't
-- read files over there.
--
-- The answer is the text bin/board-here printed, one JSON string to parse a
-- second time (`… --json | jq fromjson`). Handing it over as a table would
-- change it: rex.json has no null and no empty list, so [] would arrive as {}.
-- Nothing here knows what is in it.
--
-- "{}" when there is no board-screen, no such script in it yet, or it fails,
-- hangs or prints something that isn't JSON: never an error.
--
-- Tests: rex do ~/.config/rex/test/board_here.lua

---@diagnostic disable: undefined-global

local M = {}

-- Seconds. Rex gives a script that ignores being stopped 2 more, and the
-- asking `rex` gives up after 10.
M.TIMEOUT = 3

-- The runner's own checkout first: that is the code that runs here.
local CHECKOUTS = { "/.local/state/board-screen/runner-checkout", "/Dev/board-screen" }

local function script_in(home)
  for _, checkout in ipairs(CHECKOUTS) do
    local path = home .. checkout .. "/bin/board-here"
    local file = io.open(path)
    if file then
      file:close()
      return path
    end
  end
end

function M.answer(home, timeout)
  local script = script_in(home)
  if not script then return "{}" end
  local rex_dir = home .. "/Library/Application Support/com.superlogical.rex/RexServer/Versions/Current/Rex Server.app/Contents/MacOS"
  local r = rex.exec({ script }, {
    timeout = timeout or M.TIMEOUT,
    env = {
      PATH = rex_dir .. ":" .. home .. "/.bin:" .. home .. "/.local/bin:/opt/homebrew/bin:/usr/bin:/bin",
      REX_SESSION = false,
      REX_BLOCK = false,
      REX_CLIENT = false,
    },
  })
  if not r or not r.ok or rex.json.decode(r.stdout) == nil then return "{}" end
  return r.stdout
end

return M
