-- Tests for agents/lib.lua that need no live panes.
--   rex do ~/.config/rex/agents/test/run.lua
--
-- fixtures/*.vt are `rex capture --format vt` of real Claude Code panes;
-- each .expected is what the old Perl reader in ~/.bin/rex-agent made of it
-- (the prompt box text, whitespace removed), so the Lua port must match it.
-- To add one: capture a pane into fixtures/<name>.vt and write the expected
-- draft into fixtures/<name>.expected (no trailing newline).

---@diagnostic disable: undefined-global

local HERE = debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*)/[^/]*$")
local lib = dofile(HERE .. "/../lib.lua")

-- The count lives in a table: in rex do, once a pcall has caught an error,
-- assignments to an upvalue (a plain local counter) stop reaching the caller.
local failures, tally = {}, { passed = 0 }
local function check(name, got, want)
  if got == want then
    tally.passed = tally.passed + 1
  else
    failures[#failures + 1] = string.format("%s\n    want %q\n    got  %q", name, tostring(want), tostring(got))
  end
end

-- Prompt box text from each fixture.
local listing = rex.exec({ "/bin/sh", "-c", 'cd "$1" && ls *.vt', "sh", HERE .. "/fixtures" }, { timeout = 5 })
local count = 0
for name in (listing and listing.stdout or ""):gmatch("[^\n]+") do
  count = count + 1
  local base = HERE .. "/fixtures/" .. name:gsub("%.vt$", "")
  check("draft " .. name, lib.prompt_box_text(lib.read_file(base .. ".vt")), lib.read_file(base .. ".expected") or "")
end
check("fixtures found", count > 0, true)

-- Escapes the fixtures may not cover.
local rule = string.rep("─", 10)
local function box(inner) return rule .. "\n" .. inner .. "\n" .. rule .. "\n" end
check("dim placeholder dropped", lib.prompt_box_text(box("❯ \27[2mTry \"x\"\27[22m")), "")
check("grey rgb dropped", lib.prompt_box_text(box("❯ \27[38;2;153;153;153mhint\27[39m")), "")
check("coloured rgb kept", lib.prompt_box_text(box("❯ \27[38;2;200;100;50mtyped\27[0m")), "typed")
check("256-colour resets faint", lib.prompt_box_text(box("\27[2m❯ \27[38;5;12mtyped")), "typed")
check("bright black is faint", lib.prompt_box_text(box("❯ \27[90mhint\27[0m ok")), "ok")
check("OSC with BEL skipped", lib.prompt_box_text(box("❯ \27]8;;http://x\7link\27]8;;\7")), "link")
check("OSC with ST skipped", lib.prompt_box_text(box("❯ \27]2;title\27\\abc")), "abc")
check("nbsp is whitespace", lib.prompt_box_text(box("❯ a\194\160b")), "ab")
check("box side bars dropped", lib.prompt_box_text(box("│ hi │")), "hi")
check("only the last box counts", lib.prompt_box_text(box("❯ old") .. box("❯ new")), "new")
check("no box", lib.prompt_box_text("hello\n"), "")

-- Final answers from transcripts (Claude Code and pi line formats).
local function claude_entry(o)
  if o.type ~= "assistant" and o.type ~= "user" then return nil end
  return (o.message or {}).role, (o.message or {}).content
end
local function jl(t) return table.concat(t, "\n") end
local c_prompt = '{"type":"user","message":{"role":"user","content":"do it"}}'
local c_tool = '{"type":"assistant","message":{"role":"assistant","content":[{"type":"tool_use","id":"1"}]}}'
local c_result = '{"type":"user","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"1"}]}}'
local function c_text(t) return '{"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"' .. t .. '"}]}}' end
local meta = '{"type":"ai-title","title":"x"}'
check("answer after tools", lib.final_answer(jl{ c_prompt, c_tool, c_result, c_text("Done."), meta }, claude_entry), "Done.")
check("answer in parts", lib.final_answer(jl{ c_prompt, c_text("One."), c_text("Two.") }, claude_entry), "One.\n\nTwo.")
check("not written yet: no old answer", lib.final_answer(jl{ c_prompt, c_text("Old."), c_prompt }, claude_entry), nil)
check("mid-turn: nothing after a tool result", lib.final_answer(jl{ c_prompt, c_tool, c_result }, claude_entry), nil)
local function pi_entry(o)
  if o.type ~= "message" then return nil end
  return (o.message or {}).role, (o.message or {}).content
end
check("pi answer", lib.final_answer(jl{
  '{"type":"message","message":{"role":"user","content":[{"type":"text","text":"q"}]}}',
  '{"type":"message","message":{"role":"assistant","content":[{"type":"text","text":"A"},{"type":"toolCall"}]}}',
  '{"type":"message","message":{"role":"toolResult","content":[{"type":"text","text":"r"}]}}',
  '{"type":"message","message":{"role":"assistant","content":[{"type":"text","text":"Final"}]}}',
}, pi_entry), "Final")

-- An agent in a box, by its resume record.
local id = "991f9976-f51d-4ba0-a4b2-ace7e7af60f9"
check("box: its record", lib.box_id({ "/h/.bin/box", "--resume", id }), id)
check("box: not claude's", lib.box_id({ "claude", "--resume", id }), nil)
check("box: no path for an id", lib.box_id({ "/h/.bin/box", "--resume", "../../../../../../../etc/passwd-------" }), nil)
check("box: nor another command", lib.box_id({ "/h/.bin/box", "rm", id }), nil)
check("box: no record", lib.box_id(nil), nil)

-- CI summary.
check("ci none", lib.ci_summary({}), nil)
check("ci pass", lib.ci_summary({ { status = "COMPLETED", conclusion = "SUCCESS" } }), "pass")
check("ci pending", lib.ci_summary({ { status = "COMPLETED", conclusion = "SUCCESS" }, { status = "IN_PROGRESS" } }), "pending")
check("ci fail wins", lib.ci_summary({ { status = "IN_PROGRESS" }, { status = "COMPLETED", conclusion = "FAILURE" } }), "fail")
check("ci status context", lib.ci_summary({ { state = "PENDING" } }), "pending")

-- A "!" at the start of the box is a shell command.
check("message: as it is", lib.as_message("claude", "# a !b\n!c"), "# a !b\n!c")
check("message: a path", lib.as_message("claude", "/Users/x"), "/Users/x")
check("message: ! to claude", lib.as_message("claude", "!important: x"), " !important: x")
check("message: ! to pi, which trims", lib.as_message("pi", "\n!important: x"), "\226\128\139\n!important: x")

-- Spawn commands.
check("spawn claude", lib.spawn_command("claude", { model = "opus", effort = "high" }), "claude --model 'opus' --effort 'high'")
check("spawn pi effort", lib.spawn_command("pi", { effort = "high" }), "pi --thinking 'high'")
check("spawn fx", lib.spawn_command("fx", { model = "m", effort = "high" }), "fx --model 'm' --effort 'high'")
check("spawn prompt_file", lib.spawn_command("pi", { prompt_file = "/tmp/a b" }), "pi \"$(cat '/tmp/a b')\"")
check("quote", lib.shell_quote("it's"), "'it'\\''s'")
check("unknown agent", pcall(lib.spawn_command, "vim", {}), false)

-- Trusting a folder before an agent starts there.
local roots = "~/Dev # comment\n\n/opt/w\n"
check("root itself", lib.under_root("/h/Dev", roots, "/h"), true)
check("inside a root", lib.under_root("/h/Dev/x/y", roots, "/h"), true)
check("absolute root", lib.under_root("/opt/w/a", roots, "/h"), true)
check("prefix isn't a root", lib.under_root("/h/Devices", roots, "/h"), false)
check("outside roots", lib.under_root("/elsewhere", roots, "/h"), false)
check("no roots file", lib.under_root("/h/Dev", nil, "/h"), false)
check("trust ok", lib.trust_outcome({ ok = true, code = 0, stderr = "" }, nil, "/b", "/d"), nil)
local held = { ok = false, code = 1, stderr = "agent-trust: /h/.claude.json.lock is held (3s old); not changed.\n" }
local warning, retry = lib.trust_outcome(held, nil, "/h/.bin/agent-trust", "/h/Dev/it's")
check("trust failed warns", warning, "agent-trust failed, trying again in the agent's tab: agent-trust: /h/.claude.json.lock is held (3s old); not changed.")
check("trust failed retries", retry, "AGENT_TRUST_WAIT=12 '/h/.bin/agent-trust' '/h/Dev/it'\\''s' >/dev/null; ")
check("trust failed, no stderr", (lib.trust_outcome({ ok = false, code = 2, stderr = "" }, nil, "/b", "/d")),
  "agent-trust failed, trying again in the agent's tab: exit 2")
check("trust didn't run", (lib.trust_outcome(nil, "timed out", "/b", "/d")),
  "agent-trust failed, trying again in the agent's tab: timed out")

if #failures > 0 then
  error(#failures .. " failed, " .. tally.passed .. " passed\n  " .. table.concat(failures, "\n  "), 0)
end
return tally.passed .. " passed"
