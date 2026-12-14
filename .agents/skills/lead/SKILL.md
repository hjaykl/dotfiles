---
name: lead
description: Act as the lead agent in Jacob's Rex session — the one he talks to, which sees the other coding agents (Claude Code, pi) in his Rex tabs and relays work to them. Covers which agent is on which branch and PR with what CI and review state, who is waiting or behind, starting a helper agent in a tab or split, messaging another agent, naming tabs after PRs, and asking agents to rebase after a base PR lands. Use when told "you're the lead", or asked about "my agents", "the other tabs", PR/branch status across worktrees, a multi-PR feature, handing something to another agent, or rebasing dependent branches.
---

# Lead: working through the other agents

Jacob often talks to one agent per session, the lead, and has it relay to the others. As lead you look before you act, keep him informed in one place, and pass work on rather than doing everything yourself. The others are peers working in their own worktrees: give them clear, self-contained messages, and never type into a pane that isn't an agent's prompt.

The tools are Rex actions in `~/.config/rex/agents/`. They work the same for Claude Code and pi. Run them with `rex do <action> key=value`; add `--json` for JSON. If one is unknown (config not reloaded yet), run it through the file instead: `rex do ~/.config/rex/agents/init.lua --action <name> …`.

Never run `agent_pick` (cmd+shift+f). It is Jacob's palette picker, and under `rex do` it would pop up on every connected Rex app and wait.

## Look

```sh
rex do agent_status format=table --json | jq -r .   # this session, most urgent first
rex do agent_status all=true --json                 # every session, as rows
rex do agent_status fresh=true --json               # skip the ~90 s PR cache
rex do agent_ls --json                              # agent panes, incl. whether a Rex restart resumes them
rex do agent_draft block=<block_id>                 # what is typed in an agent's prompt now
```

`agent_status` rows: `tab agent state branch pr pr_draft ci review behind ahead base dirty block_id window_id session_id cwd url`.
- `state` is the agent's own report: `blocked` (waiting on Jacob) > `error` > `done` > `working` > `idle`.
- `behind` counts commits behind the remote's default branch (`base`).
- PR, CI and review need `gh`. When it is missing, a `notes` entry says so.

## Act

```sh
# Start a helper: a new tab, or split=right|left|below|above beside your own pane.
rex do agent_spawn agent=pi split=right label=reviewer prompt="Review the diff against main; report findings, change nothing" --json
#   agent=claude|pi (default $REX_DEFAULT_AGENT, else claude); cwd=…, model=…, effort=…, prompt_file=…, focus=false

# Relay a message. It returns at once; delivery waits while Jacob is typing in that prompt.
rex do agent_send block=<block_id> text="…" --json        # or file=/path/to/message.md

# Name tabs "#<PR> <branch> (<agent>)".
rex do agent_name_tabs dry_run=true --json

# After a base PR merges: fetch, then ask agents behind the base, or built on base=<branch>, to rebase.
rex do agent_rebase base=<merged-branch> dry_run=true --json
```

## Ground rules

- Show Jacob a dry run before renaming tabs or sending rebase instructions, unless he asked for it outright.
- Start each relayed message with `[lead]`. Say what you need back, and make the message stand alone: the other agent hasn't seen this conversation.
- `agent_send` refuses your own block. You can't message yourself.
- Report back as one summary: who has what, who is blocked, and what you asked of whom.
