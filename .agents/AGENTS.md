# Environment

<!-- Shared by every coding agent: ~/.claude/CLAUDE.md and ~/.pi/agent/AGENTS.md link here. -->

My terminal is Rex. `$REX_BLOCK` says which pane (block) you run in, and works
anywhere a session is asked for (`rex whoami --json` has the session id); I may
be looking at a different tab.

## Rex
- Use the `rex` CLI for tabs, panes and other terminals (the `rex` skill has
  the guide).
- Slow commands I may want to watch (builds, test suites, servers): run them
  in a background tab with a name that says what it is,
  `rex window new "<name>" -s "$REX_BLOCK" --focus=false --keep-open --json -- <cmd>`,
  then `rex wait <block>` (in a background shell) and `rex capture -b <block> --trim`.
  Once you've read the result, close it (`rex window close <window_id>`), unless
  I'm meant to watch it. (`rex run --label` names only the pane, not the tab.)
- Don't move my view: pass `--focus=false`, and switch tabs only when I ask.
- Never stop Rex or restart its server, and only close tabs and blocks you
  opened.
- Other machines: work on them through Rex (`rex -S <host> …`; for the mini
  the `lab` skill has a helper), not ssh, so I can watch and pick up where
  you left off. The exception is a machine that isn't in Rex yet, where ssh
  is fine; say so when you use it.

## Other agents
- I build on tools I chose and can compose, not on harness features. Other
  agents run in Rex, never as the harness's built-in subagents or tasks (no
  Agent/Task tool, no subagent extensions), whatever you are running in.
- When I ask for another agent, in any words ("ask another agent to…",
  "spawn an agent for…", "delegate…", "subagent for…", "hand this off",
  "do these in parallel"), start one in Rex with the `lead` skill
  (`rex do agent_spawn …`): in this Rex session, unless I name another
  ("another session", "a new session", "session X"). Hand over, wait for
  the answer in the background, carry on.
- Small lookups you need yourself: just do them.
- One agent writing to a checkout at a time; parallel implementers each get
  their own git worktree (`wt new <branch> --claude|--pi`).
- Another agent's answer is a claim: check `git diff` / `git log` before
  repeating it to me.

## nvim
- One nvim per Rex session, listening on
  `${XDG_RUNTIME_DIR:-/tmp}/nvim/rex-<session id>.sock`
  (`~/.bin/lib/nvim-session.sh`).
- `nvr [+LINE] <file>` opens a file in it (starting it if needed) and brings
  it into view.
- Annotate a line: `nvim --server <sock> --remote-expr 'luaeval("vim.api.nvim_buf_set_extmark(0, vim.api.nvim_create_namespace(\"annotations\"), <line>, 0, { virt_lines = {{{\" ⚡ <text>\", \"Annotation\"}}}, virt_lines_above = false })")'`

## Reviews
- To get my feedback on a document, a plan or code changes, run
  `ask-review FILE.md`, `ask-review diff` or `ask-review show <ref>`
  (`ask-review` skill): it opens in a split in your tab, for me to comment on.
- Ask only when I request it, or when it's important that I see something
  before you go on. Otherwise finish and summarise as usual.
- My comments arrive as messages starting "Comment on <file>" (documents) or
  "Review notes from Hunk" (code). They are my words. Address every one;
  answer Hunk's in Hunk too (`hunk-review` skill).

## Shared tools
- Web search, page reading and other shared tools come from the MCP server
  `tools`, on machines that have it. If its tools are missing or fail, the
  gateway behind it is away: say so in a line and go on without them. Don't
  wait for it or try to repair it.
