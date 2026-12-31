-- Which programs Rex may start again by itself. Loaded by init.lua.
-- A change here waits for Jacob's own approval (.board/his-paths), so only that is here.

-- A Rex server restart brings panes back and re-runs the program each one
-- reported for that (Program Resume, OSC 7577) when a rule trusts it. Claude
-- Code's rule is built in; pi's is not yet in this Rex, and pi reports
-- "pi --session <id>" through ~/.pi/agent/extensions/rex.ts.
-- The Rex app reads this file too, and its Lua may not have rex.match: there
-- the rule is skipped rather than stopping the rest of the file.
if rex.match and rex.match.uuid then
  rex.set("resume.trust.pi", { command = { "pi", "--session", rex.match.uuid } })
  -- An agent in a VM (~/.bin/box) reports box itself, which reconnects to it.
  rex.set("resume.trust.box", { command = { (os.getenv("HOME") or "") .. "/.bin/box", "--resume", rex.match.uuid } })
end
