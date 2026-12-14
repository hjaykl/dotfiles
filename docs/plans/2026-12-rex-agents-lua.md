# Harness-Agnostic Agent Workflow in Rex (Lua-First)

**Status:** Phases 1–3 built and tested on the mini; Phase 4 waits on the work Mac · **Owner:** jacob · **Date:** 2026-12-14 (revised same day)
**Goal:** Move custom agent workflow tooling out of individual harnesses (Claude Code / Pi) into a Rex Lua extension + shared Markdown skills, so every workflow works identically across Claude Code, Pi, and future agents with minimal custom harness plugins.

> **Revision note.** The first draft was written from the work Mac. Reviewed on the mini against the repo:
> several "current friction" items are work-Mac-local state, some work was already done, and Rex
> turned out to restore sessions and resume agents natively (Program Resume, OSC 7577), which
> replaces most of the snapshot design. Those corrections are folded in below.

---

## Why

Day-to-day work spans **both Claude Code and Pi** in **Rex**, often 6–10 parallel worktree tabs on one multi-PR feature.

Friction:

1. **Harness split:** the best custom skills (`agent-review`, `dev-review`, `open-pr`, `rebase`/`merge`) live only on the work Mac, outside this repo, under `.claude/skills/`, invisible to Pi. `wt --agent` and `board/agent-session` default to `claude`.
2. **Pi missing from Rex status:** `cmd+j` (`next_agent`) and `wt-ui` (`.bin/lib/wt-list.lua`) rely on OSC 7501 program status. Claude Code emits it; Pi (0.79) does not.
3. **Pi isn't resumed after a Rex restart:** Rex restores sessions/tabs/panes and restarts programs that report OSC 7577 and match a trust rule. Claude Code reports `claude --resume <uuid>`; Pi reports nothing, and Rex 0.1.0-preview.25 has no built-in `pi` rule.
4. **Draft detection is Claude-only:** `~/.bin/rex-agent`'s `draft()` reads Claude Code's prompt box off the screen (bash + Perl + awk). Pi gets Hunk notes pasted over whatever you're typing.
5. **Multi-PR context switching:** manually asking agents to put `#PR` in tab names, rebase dependents after a base PR merges, and give status; no one view of tab ↔ branch ↔ PR ↔ CI.
6. **`dev-review.sh` runs `kill-port 4600`** (work Mac), so two worktrees can't run dev servers at once.

Work-Mac-local hygiene (not repo changes; do them there): dead `workmux`/`gitnexus` hooks in that machine's Claude settings, `gortex` in `~/.pi/agent/mcp.json`, broken `feature-workflow.ts` symlink, scattered worktree roots, stale `.herdr`/`orca` worktrees.

### Already in place (don't redo)
- `.agents/skills/` exists, `install.sh` stows it to `~/.agents/skills/`, and `hunk-review` is linked into `.claude/skills/`. Shared skills follow that pattern.
- Pi has `/hunk-listen` (`.pi/agent/extensions/hunk-listen.ts`).
- Lua-through-`rex do` is the established pattern: `.bin/lib/wt-list.lua`, `next_agent` in `init.lua`, `board/`.
- `~/.config/wt/roots` is stowed.

---

## Guiding principle
Compose tools I chose or built (Rex, Lua, shell, Markdown skills) rather than rely on harness vendor features: the Unix philosophy applied to agentic coding tools. Harness glue stays minimal (status, resume, drafts, one wait tool), and other agents are Rex agents, never built-in subagents.

## Architecture: 3 Thin Layers

```
1. Shared Skills & Instructions (pure Markdown)
   .agents/AGENTS.md               ──▶ ~/.claude/CLAUDE.md and ~/.pi/agent/AGENTS.md
   .agents/skills/<name>/SKILL.md  ──▶ ~/.agents/skills/ and linked into ~/.claude/skills/

2. Rex Lua Extension (.config/rex/agents/) — single source of truth
   init.lua (Rex config)  ──▶ dofile()s board/board.lua and agents/init.lua
   agents/init.lua        ──▶ actions, palette entries, keybindings
   agents/lib.lua         ──▶ agent detection, spawn argv, draft check, git + cached `gh pr list`
   agents/cli.lua         ──▶ script: is-agent / target / draft / send (send waits: rex.sleep is script-only)
   agents/test/           ──▶ fixtures + `rex do agents/test/run.lua`

   ~/.bin/rex-agent       ──▶ shim over the above for Hunk's agent-send.ts and hunk-listen

3. Minimal Harness Glue (only what the harness knows)
   .pi/agent/extensions/rex.ts  ──▶ OSC 7501 status, OSC 7577 resume, draft flag from getEditorText()
```

### Why Rex Lua (instead of a separate Bun/Go CLI)
- Every `rex.action` is a **palette entry**, a **keybinding**, and a **typed CLI** (`rex do <action> key=val --json`) usable by both harnesses.
- Runs **in-process** with the server: inspecting 15 blocks avoids dozens of subprocesses.
- No runtime/PATH issues (Homebrew vs nvm Node inside Rex's non-login environment).
- `rex.on` events and `rex.server(label)` multi-host, as in `.config/rex/board/`.

### Rules for the Lua
- **Agent-callable actions never call `rex.ui.*`.** Under `rex do` a picker pops up on every connected app and blocks until someone answers. Interactive variants are separate actions (`agent_pick`).
- **Actions can't sleep** (`rex.sleep`/`rex.wait` are script-only). Anything that waits (send-after-draft) is `agents/cli.lua`, run with `rex do <file>`.
- **`gh` is batched and cached:** one `gh pr list` per repo, cached ~90s on disk; never per tab.
- **Base branch is detected** (`origin/HEAD`), never hardcoded `master`/`main`.
- **`agent_spawn` is the one place agents start:** `wt --agent`, the board, review panes call it, so `REX_DEFAULT_AGENT` applies everywhere.
- Test: `rex do ~/.config/rex/agents/test/run.lua`; try an action with `rex do ~/.config/rex/init.lua --action <name>` before `rex config reload`.

### Draft detection
- **Pi:** the extension knows the editor text (`ctx.ui.getEditorText()`) and keeps a flag file `${XDG_RUNTIME_DIR:-/tmp}/rex-agents/draft/<block uuid>` while it's non-empty. No screen scraping.
- **Claude Code:** port the Perl reader to Lua faithfully: it tracks dim/grey state across SGR codes (`2`, `22`, `90`, grey `38;2;r;g;b`, `38;5;n`) and skips OSC sequences to drop placeholder text; a bare `\27%[[%d;]*m` strip is not enough. Fixtures are captured from a live Claude Code pane and checked against the Perl output (golden) before the bash version is retired.

### Restart-proof sessions: use Rex's native restore
Rex restores sessions, tabs, panes and labels on a server restart and re-runs each pane's program if it reported a trusted OSC 7577 resume command. So:
- Claude Code: already works (`claude --resume <uuid>`, built-in rule).
- Pi: the extension reports `pi --session <uuid>` (signed with `OSC7577_TOKEN`); `init.lua` adds `rex.set("resume.trust.pi", …)` until Rex ships the built-in rule.
- This resumes **by session ID**, so two agents in one worktree (agent + reviewer) each come back to their own conversation; `--continue` would have picked the latest for the cwd.
- `agent_ls` reports each agent's resume record (`trusted`/`untrusted_reason`) so a pane that won't come back is visible before a restart.

---

## Phased Implementation Plan

### Phase 1: Pi glue + resume (first: small, independent, highest value)
- [x] `.pi/agent/extensions/rex.ts`:
  - OSC 7501 `working` on `agent_start`; `done` / `error` / `idle` (aborted) on `agent_end`, with `app=pi`; clear on quit.
  - OSC 7577 `pi --session <id>` on `session_start`; `clear=1` only on deliberate quit (never on SIGHUP/SIGTERM).
  - Draft flag file from `getEditorText()`.
  - Writes escapes in one `write()` to the TTY so they can't interleave with TUI output.
- [x] Link it in `install.sh`.
- [x] `rex.set("resume.trust.pi", …)` in `.config/rex/init.lua`.
- [x] Pi reports `done`/`app=pi` (`program_status`) and a signed `pi --session <id>` resume record (`program_resume_records`).
- [ ] After `rex config reload`: the record shows `trusted: true`; a Rex server restart brings a Pi pane back.

### Phase 2: `.config/rex/agents/` core
- [x] `lib.lua`: `detect_agent`, `agents()` (with status, cwd, branch, resume), `spawn_argv`, `has_draft` (Pi flag / Claude VT), `git_info`, cached `pr_map`, `base_branch`.
- [x] Actions: `agent_ls`, `agent_spawn`, `agent_target`, `agent_draft`. `agent_spawn` types the command into a login shell (`initial_input`): blocks made from Lua lack `~/.local/bin` and nvm on PATH.
- [x] `cli.lua` script (`cmd=is-agent|target|draft|send`): draft-aware bracketed paste + Enter. Tested live into Claude Code and pi: held while a draft was typed, sent once it was cleared.
- [x] Fixture tests for the Claude draft reader, checked against the Perl reader.
- [x] `~/.bin/rex-agent` → shim (`is-agent`, `target`, `send`, `draft`), once fixtures + a live Hunk send pass.
- [x] `wt new --agent` → `agent_spawn`; `--pi` / `--claude`.
- [x] Load `agents/init.lua` from `init.lua`.
- [ ] `rex config reload` (each machine).

### Phase 3: Status across agents, and the lead role
- [x] `agent_status` (data only; agent-safe): tab, agent, state, branch, PR, CI, review, behind; sorted by urgency.
- [x] `agent_pick` (palette, `cmd+shift+f`): same rows in `rex.ui.pick`, Enter jumps to the tab.
- [x] `agent_name_tabs`: tab labels → `#<PR> <branch> (<agent>)`, keeping a ` ◉ hunk` suffix.
- [x] `agent_rebase base=<branch>`: sends a rebase instruction (via a detached `cli.lua` send) to agents whose branch is behind the detected base or built on `base`.
- [x] `agent_send` action: returns at once, a detached `cli.lua` delivers once the prompt has no draft. From an agent it adds a line saying who it's from.
- [x] Answers come back as background tasks, not pastes: a teammate just ends its turn, and `rex-agent wait <block>` (`cli.lua cmd=wait`) waits for its status to turn done/blocked/error after the last message went in, then returns its final answer from its transcript (Claude `~/.claude/projects/…/<id>.jsonl`, pi session file; session ID from the resume record), falling back to the screen. Claude Code leads run it with `run_in_background`; pi leads use the `agent_wait` tool in `rex.ts`, which delivers the answer as a `rex-agent-reply` message. Tested with fresh Claude and pi leads from a plain "spawn a new agent in a new rex tab" request.
- [x] Shared skills: `lead` (the agent you talk to: tools, recipes for round-ups, multi-PR starts, cross-model review, after-merge rebases, restarts) and `teammate` (the agents receiving `[lead]` tasks: scope, ending with a summary as the answer, what not to do).
- [x] `install.sh` links every `.agents/skills/*` into `~/.claude/skills` (pi reads `~/.agents/skills` itself) and drops links to removed skills.
- [ ] Retire the `workmux`-based `coordinator` skill on the work Mac.
- [ ] PR/CI/review columns verified with `gh` (not installed on the mini).

### Phase 4: Shared instructions & skills (needs the work Mac)
- [x] `.agents/AGENTS.md` from the global `CLAUDE.md` (`.claude/CLAUDE.md` and `.pi/agent/AGENTS.md` are links to it; `install.sh` links real `~/.claude` / `~/.pi` folders). Its "Other agents" section sets the rule: no harness built-in subagents or tasks; any request for another agent ("ask another agent", "delegate", "subagent for", …) is a Rex agent via the `lead` skill, in this session unless another is named (`agent_spawn session=` / `new_session=`). Tested: 10/10 fresh Claude and pi leads followed it.
- [ ] Bring `agent-review`, `dev-review`, `open-pr`, `rebase`/`merge` into `.agents/skills/` from the work Mac. **This repo is public (`hjaykl/dotfiles`): strip work-specific content first.**
- [ ] `agent_review` / `dev_review` actions replacing their `.sh` scripts (cross-model reviews; `dev_review` picks a free port or uses `portless` instead of `kill-port 4600`). Built once the original scripts are in the repo, so behaviour matches.
- [ ] `adr-review` shared skill.
- [ ] Retire `workmux` / `coordinator` now that the `lead` skill has landed.

### Work repos
Repo-specific follow-ups (ElectroverseWeb, ElectroverseWebAgents) are tracked in those repos, not here.

---

## Verification Checklist
- [ ] `rex config check` and `rex config reload` succeed on the work Mac and the mini.
- [ ] `cmd+j` / `cmd+shift+j` jump between blocked/done Claude Code **and** Pi panes.
- [ ] `cmd+shift+h` + Hunk send works into both, and waits while a draft is typed in either.
- [ ] `rex do ~/.config/rex/agents/test/run.lua` passes.
- [ ] `rex do agent_status` < 500 ms on a 10-tab session **with a warm PR cache** (a cold `gh pr list` is ~1 s).
- [ ] Rex server restart brings back Claude and Pi panes in their own conversations (`program_resume_records` shows `trusted: true` for both first).
- [ ] `./install.sh` is idempotent.
