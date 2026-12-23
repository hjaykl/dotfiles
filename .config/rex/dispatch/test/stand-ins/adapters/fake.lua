-- A stand-in harness for tests (harness.md, "The adapter"): fake-harness, a
-- script that costs nothing. ops.adapter finds it only when
-- DISPATCH_TEST_ADAPTERS names this folder.

---@diagnostic disable: undefined-global

local HERE = debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*)/[^/]*$")
local lib = dofile(HERE .. "/../../../../agents/lib.lua")

local function env()
  return { DISPATCH_STATE = os.getenv("DISPATCH_STATE") }
end

return {
  name = "fake",
  app = "fake-harness",
  bin = HERE .. "/fake-harness",
  tier = "hooks",
  models = { "small", "large" },
  efforts = { "low", "high" },
  access = { ["read-only"] = true, write = true, ["write+push"] = false },

  detect = function(fg)
    return ((fg.argv0 or "") .. " " .. (fg.script or "")):find("fake-harness", 1, true) ~= nil
  end,

  prepare = function(spec, dir)
    if spec.model == "broken" then return nil, "the fake adapter was told to fail" end
    local f = io.open(dir .. "/fake-settings.json", "w")
    f:write(rex.json.encode({ access = spec.access, allow = spec.allow }))
    f:close()
  end,

  command = function(spec, _)
    local argv = { HERE .. "/fake-harness" }
    if spec.model then argv[#argv + 1] = "--model"; argv[#argv + 1] = spec.model end
    argv[#argv + 1] = "{prompt}"
    local e = env()
    e.DISPATCH_RUN = spec.run
    return { argv = argv, env = e }
  end,

  resume = function(spec, snap, _, message_file)
    if not snap.conversation then return nil, "no_conversation" end
    local argv = { HERE .. "/fake-harness", "--resume", snap.conversation }
    if message_file then argv[#argv + 1] = "{prompt}" end
    local e = env()
    e.DISPATCH_RUN = spec.run
    return { argv = argv, env = e }
  end,

  exit_keys = function() return { { key = "escape" }, { wait = 0.3 }, { text = "/exit" }, { key = "enter" } } end,
  draft = function(vt) return lib.prompt_box_text(vt) end,
  unsent = function(vt, text) return lib.prompt_box_text(vt) == text:gsub("%s", "") end,
  screen_wait = function() return nil end,
}
