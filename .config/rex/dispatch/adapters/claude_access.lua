-- Claude Code's permission settings for each access level of a run. Loaded by claude.lua.
-- A change here waits for Jacob's own approval (.board/his-paths), so only that is here.

-- dontAsk refuses what is not allowed without prompting, so a read-only run
-- can't hang on a question.
local mode = { ["read-only"] = "dontAsk", write = "auto", ["write+push"] = "auto" }
-- "git -*": an option before the word push (git -C . push). Not "git *", which
-- would refuse `git stash push` and a commit whose message has the word in it.
local deny = {
  ["read-only"] = { "Edit", "Write", "NotebookEdit", "Bash(git push *)", "Bash(git -* push)", "Bash(git -* push *)" },
  write = { "Bash(git push *)", "Bash(git -* push)", "Bash(git -* push *)", "Bash(gh pr merge *)" },
}
-- At every level, besides the run's own `allow` patterns.
local allow = { "Bash(dispatch done *)" }

return { mode = mode, deny = deny, allow = allow }
