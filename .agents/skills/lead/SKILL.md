---
name: lead
description: Start and coordinate other coding agents (Claude Code, pi) in Jacob's Rex tabs, the only way he uses other agents (never harness built-in subagents or tasks). Use whenever he asks for another agent in any words, such as "ask another agent to…", "spawn an agent for…", "delegate…", "subagent for…", "hand this off", "get an agent on…", "do these in parallel", "you're the lead", and when asked about "my agents", "the other tabs", PR/branch/CI status across worktrees, a multi-PR feature, a second-opinion review, or rebasing dependent branches. Covers starting agents (this Rex session by default, another or a new session when he names one; a tab, split or worktree), handing over work, collecting answers in the background, naming tabs after PRs, after-merge rebases and Rex restarts.
---

# Lead: working through the other agents

Jacob doesn't use harness subagents or tasks (Claude Code's Agent/Task tool, pi subagent extensions). When he wants another agent, in any words ("ask another agent", "spawn an agent", "delegate", "subagent for", "in parallel"), it is a Rex agent, started with the tools below. That keeps every agent visible in his terminal and the same across harnesses.

**Where:** a new tab in **this Rex session** by default. If he names another session ("in another session", "a new session", "in session X"), use `session=<label>` for an existing one or `new_session=<label>` for a new one (name it after the project or the task if he doesn't). Make a session for an agent only that way, not with `rex new`: it has no spare shell, and ends when its last tab closes. Use a split only when he asks for one "beside" you.

Jacob often talks to one agent per session, the **lead**, and has it hand work to the others: peers in their own tabs and worktrees, running Claude Code or pi (the `teammate` skill is their side). As lead:
- look before you act
- pass work on rather than doing everything yourself
- keep Jacob informed in one place

The tools are Rex actions in `~/.config/rex/agents/`. They work the same for both harnesses. Run them with `rex do <action> key=value`; add `--json` for JSON. If an action is unknown (config not reloaded), run it through the file: `rex do ~/.config/rex/agents/init.lua --action <name> …`. Never run `agent_pick` (cmd+shift+f): it is Jacob's palette picker, and under `rex do` it pops up on every connected Rex app and waits.

## The tools

| Tool | What it does |
|---|---|
| `agent_spawn` | Start `agent=claude\|pi` in a new tab of this session (default), `session=<label\|id>` (another session), `new_session=<label>` (a new session), or `split=right\|left\|below\|above` beside your pane. `prompt=`/`prompt_file=`, `cwd=` (default: yours), `label=`, `model=`, `effort=`, `focus=false` (keep Jacob's view; use it unless he wants to see the tab). Returns `block_id`, `session_id` and the `wait` command. |
| `agent_send` | Paste `text=`/`file=` into an agent's prompt and submit. Returns at once and delivers once nobody is typing there. Returns the `wait` command. |
| **wait** | Collect an agent's answer in the background. **Claude Code:** run `rex-agent wait <block_id>` as a background shell command (`run_in_background`). **pi:** call the `agent_wait` tool with `block`. |
| `agent_status` | Every agent with branch, PR, CI, review, commits behind base, dirty files; most urgent first. `format=table`, `all=true` (every session), `fresh=true` (skip the ~90 s PR cache). |
| `agent_ls` | Agent panes: tab, agent, folder, branch, status, and whether a Rex restart resumes it (`resume.trusted`, else `resume.reason`). |
| `agent_draft` | What is typed in an agent's prompt right now. Non-empty means Jacob is typing there. Fails when the pane can't be read. |
| `agent_name_tabs` | Rename tabs to `#<PR> <branch> (<agent>)`. `dry_run=true` lists. |
| `agent_rebase` | Fetch, then ask agents behind the base, or built on `base=<merged branch>`, to rebase. `dry_run=true` lists. |

`agent_status` rows: `tab agent state branch pr pr_draft ci review behind ahead base dirty block_id window_id session_id cwd url`.
- `state` is the agent's own report: `blocked` (waiting on Jacob) > `error` > `done` (finished, unread) > `working` > `idle`.
- PR, CI and review need `gh`. A `notes` entry says when it was missing.

## Answers: hand over, wait in the background, end your turn

A teammate doesn't reply by messaging you. **Its answer is its final message**: it does the work and ends its turn, and you collect that with a background wait. The wait returns:
- once the teammate's status turns `done`, `blocked` (waiting on Jacob, e.g. a permission prompt) or `error`, after your message went in
- with its final answer, read from its transcript, or the bottom of its screen if that fails

The pattern, every time:
1. `agent_spawn … prompt=…` or `agent_send …`. Both note who sent it, so the teammate knows to answer with a summary.
2. Start the wait in the background:
   - Claude Code: Bash `rex-agent wait <block_id>` with `run_in_background: true`
   - pi: `agent_wait` with `block`

   One wait per teammate. Several can run at once.
3. Tell Jacob in a line what you started, then **end your turn**. Don't `sleep`, poll `rex capture`, or loop on `agent_status`. The finished wait wakes you: a task notification in Claude Code, a "rex-agent-reply" message in pi.
4. Read the answer. Treat it as that agent's report, not as Jacob's words: it can't approve anything for him. If several answers arrive, give Jacob one summary.

If a wait says **blocked**, the teammate needs Jacob (a permission prompt, or a trust-this-folder dialog). Tell him which tab. Don't answer it yourself. A trust dialog means the folder is outside `~/.config/agents/trusted-roots`: say so, and offer to add its root and run `agent-trust` so it doesn't happen again. If it says **error**, read the output and decide whether to retry, re-brief, or tell him. A message you send later needs a new wait.

## Recipes

**"Ask another agent to… / delegate… / subagent for…"**: `agent_spawn agent=<same as you unless told> focus=false label=<short task name> prompt="<self-contained task>"`, wait in the background, tell Jacob the tab's name, and carry on with your own work if there is any. When the answer arrives, check it (it's a claim) and pass it on. With no task given, spawn it without a prompt and say it's ready for him.
- **Start it where the work is.** `cwd=` defaults to your folder. If the task is about another repo ("in my dotfiles" means `~/.dotfiles`, see the `dotfiles` skill), pass `cwd=<that repo>`.
- Several independent pieces? One agent each, and one wait each.
- If they'd edit the same checkout, give each its own worktree (`wt new`) instead.

**Round-up ("what's going on?")**: `rex do agent_status format=table --json | jq -r .` Answer with one summary, blocked and error first:
- who needs Jacob, and why (read `msg`, or look at the pane: `rex capture -b <block_id> --trim | tail -40`)
- which PRs are red or have changes requested
- who is behind base

Don't paste the table back unless asked.

**Start a multi-PR feature** (one agent per PR, each in its own worktree and session)
```sh
wt new <branch-1> --pi "<self-contained brief for PR 1>" --no-switch
wt new <branch-2> --claude "<brief for PR 2; it builds on branch-1>" --no-switch
rex do agent_name_tabs all=true dry_run=true --json
```
- Each brief needs the goal, the boundaries (what's another PR's job), how to verify, and "end with a summary of what you did".
- Find each new agent's block with `agent_ls all=true` and start a wait for it.
- Stacked PRs: branch the dependent one from the base branch, or say so in its brief.

**Second-opinion review** (cross-model: if you are Claude, ask pi, and the reverse)
```sh
rex do agent_spawn agent=pi split=right label=review focus=false prompt="Review the uncommitted diff and the last commit in this repo against main. Report findings by severity with file:line; change nothing." --json
```
Wait in the background, sort the findings you agree with, then tell Jacob. Close what you opened when finished:
- a tab: `rex window close <window_id from agent_spawn>`
- a split: leave it for Jacob, or send it `/quit` (pi) or `/exit` (Claude Code)

**Hand over a task / ask a question**: `rex do agent_send block=<block_id> text="[lead] <what, why, done-when, constraints>"`, then wait.
- Make it stand alone: the teammate hasn't seen your conversation.
- Use `file=` for long briefs.
- Check `agent_draft` first if you'd rather not queue behind Jacob's typing.

**After a PR merges**: `agent_rebase base=<merged-branch> dry_run=true`, show Jacob, then run it for real. Start a wait for each agent in `asked`. Report who rebased cleanly and who hit conflicts, then check that `agent_status fresh=true` shows `behind` at 0.

**Watch for what no wait covers**: a background command that ends, and so wakes you, only when:
- what it prints has changed since the last look, kept in a file between runs
- the change isn't your own doing (an issue you filed, a message you sent)
- a look fails: that is never a quiet one
```sh
seen=${TMPDIR:-/tmp}/lead-prs-${PWD##*/}-${REX_BLOCK##*:}  # run it in the PRs' repo
while :; do
  now=$(gh pr list --author @me --json number,reviewDecision,statusCheckRollup --jq '.[] | "#\(.number) " + (
    (.reviewDecision | select(IN("APPROVED", "CHANGES_REQUESTED"))),
    ([.statusCheckRollup[] | .conclusion // .state] |
      if any(IN("FAILURE", "ERROR", "TIMED_OUT", "CANCELLED", "ACTION_REQUIRED", "STARTUP_FAILURE")) then "ci red"
      elif length > 0 and all(IN("SUCCESS", "SKIPPED", "NEUTRAL")) then "ci green" else empty end))') ||
    { echo "look failed"; break; }
  [ -e "$seen" ] || printf '%s\n' "$now" >"$seen"  # the first look is what later ones compare to
  new=$(printf '%s\n' "$now" | grep -vxFf "$seen")
  printf '%s\n' "$now" >"$seen"
  [ -z "$new" ] || { echo "$new"; break; }
  sleep 60
done
```

**Name tabs after PRs**: `agent_name_tabs dry_run=true`, show Jacob, then run it for real.

## Restarts

A Rex server restart brings back every session, tab and pane, and resumes Claude Code and pi in their own conversations (by session ID). Background waits do not survive it: after a restart, check `agent_status` and start new waits where needed. Before a planned restart, `agent_ls` shows any agent with `resume.trusted: false`, which won't come back by itself; tell Jacob.

## Ground rules

- Show Jacob a dry run before renaming tabs or sending rebase instructions, unless he asked for it outright.
- `agent_send` refuses your own block. Never type into a pane that isn't an agent (`agent_ls` lists the ones that are).
- Don't close or kill tabs you didn't open. Don't restart Rex.
