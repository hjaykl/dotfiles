# Harness-Agnostic Agent Workflow in Rex (Lua-First)

**Status:** planned, not started · **Owner:** jacob · **Date:** 2026-12-14
**Goal:** Move custom agent workflow tooling out of individual harnesses (Claude Code / Pi) into a Rex Lua extension + shared Markdown skills, so every workflow works identically across Claude Code, Pi, and future agents with minimal custom harness plugins.

---

## Why

The current setup was built around Claude Code + `workmux` + Herdr, while day-to-day work now spans **both Claude Code and Pi** in **Rex**, often running 6–10 parallel worktree tabs on a single multi-PR feature.

Current friction observed across dotfiles, Rex sessions, and recent Pi/Claude transcripts:

1. **Harness split:** Best custom skills (`agent-review`, `dev-review`, `hunk-listen`, `open-pr`) live in `.claude/skills/` and aren't visible to Pi. `CLAUDE.md` (Rex / nvim / Hunk instructions) isn't read by Pi. `agent-review.sh`, `wt --agent`, and `board/agent-session` default/hardcode `claude`.
2. **Pi missing from Rex status:** `cmd+j` (`next_agent` in `.config/rex/init.lua`) and `wt-ui` rely on OSC 7501 (`program_status`), which Claude Code emits natively but Pi does not.
3. **Draft detection is Claude-only:** `~/.bin/rex-agent`'s `draft()` parser only understands Claude Code's `❯` prompt box, not Pi's.
4. **Bash + Perl + awk hitting complexity limits:** `~/.bin/rex-agent` already embeds Perl (VT SGR stripping) and awk (box parsing) inside bash. Adding `spawn`, `status`, `sync-titles`, and `snapshot`/`restore` in bash would be slow and fragile.
5. **Multi-PR context-switching & restart fragility:**
   - Restarting Rex wipes live agent tabs with no one-command restore.
   - Manually asking agents to rename tabs with `#PR`, rebase dependent branches after a base PR merges, open dev servers, and give EOD wrap-ups.
   - `dev-review.sh` runs `kill-port 4600`, so two worktrees can't run dev servers simultaneously.
6. **Stale config / dead hooks:**
   - `.claude/settings.json` still runs `workmux set-window-status` and `gitnexus-hook.cjs` on every tool call.
   - `~/.pi/agent/mcp.json` still spawns `gortex` (`ENOENT` on every session start).
   - `~/.pi/agent/extensions/feature-workflow.ts` is a broken symlink.
   - `~/.config/wt/roots` is not stowed/linked, and worktrees are scattered across `.herdr/worktrees`, `orca/workspaces`, `~/Dev/<repo>-worktrees`, and `~/Dev/.worktrees`.

---

## Architecture: 3 Thin Layers

```
1. Shared Skills & Instructions (pure Markdown, zero code)
   .agents/AGENTS.md               ──▶ symlinked to ~/.claude/CLAUDE.md and ~/.pi/agent/AGENTS.md
   .agents/skills/<name>/SKILL.md  ──▶ stowed to ~/.agents/skills/ and linked into ~/.claude/skills/

2. Rex Lua Extension (.config/rex/agents/) — the single source of truth
   init.lua                        ──▶ dofile()s board/board.lua and agents/init.lua
   agents/init.lua                 ──▶ registers Rex actions, palette entries, keybindings
   agents/lib.lua                  ──▶ agent detection (claude/pi/codex), spawn adapters,
                                       VT draft check, git + batched `gh pr list` lookup
   agents/foreman.lua              ──▶ multi-PR status table / picker, sync-titles, cascade rebase
   agents/snapshot.lua             ──▶ save & restore Rex sessions (`pi --continue` / `claude --continue`)

   ~/.bin/rex-agent                ──▶ thin 5-line shim (`exec rex do ...`) for external callers
                                       like Hunk's `agent-send.ts`

3. Minimal Harness Glue (strictly what only the harness knows)
   .pi/agent/extensions/rex-status.ts  (~20 lines: emit OSC 7501 on agent_start / agent_end / error)
```

### Why Rex Lua (instead of a separate Bun/Go CLI)
- Every `rex.action` is simultaneously a **Command Palette entry** (with `rex.ui.pick`), a **keybinding**, and a **typed CLI** (`rex do <action> key=val --json`) callable by both Claude Code and Pi.
- Runs **in-process** with the Rex server: inspecting 15 blocks (`process`, `program_status`, `title`, `session.view`) avoids dozens of subprocess spawns.
- **Zero runtime/PATH headaches** (no Homebrew vs nvm Node mismatch inside Rex's non-login environment).
- Supports **`rex.on` event listeners** and **multi-host (`rex.server(label)`)** out of the box, matching the existing `.config/rex/board/` pattern.

### Constraints to keep in mind in Lua
- Keep `gh` calls batched (one `gh pr list --json ...` per repo, never per tab).
- Implement VT SGR stripping for `draft()` in pure Lua patterns (`\27%[[%d;]*m`) with unit-testable fixtures under `.config/rex/agents/test/`.
- After editing `.config/rex/agents/*.lua`, test with `rex do ~/.config/rex/agents/init.lua --action <name>` before `rex config reload`.

---

## Phased Implementation Plan

### Phase 0: Cleanup & Hygiene (quick wins)
- [ ] Strip dead `workmux` and `gitnexus` hooks from `.claude/settings.json`.
- [ ] Remove `gortex` from `~/.pi/agent/mcp.json` (and re-auth or scope `sentry`/`datadog` MCP).
- [ ] Remove broken symlink `~/.pi/agent/extensions/feature-workflow.ts`.
- [ ] Link `~/.config/wt/roots` via stow (`install.sh`) and consolidate on one canonical worktree root (`~/Dev/.worktrees` or `WT_ROOT`).
- [ ] Prune stale `.herdr` and `orca` worktrees and remove old backup tarballs from `~`.

### Phase 1: Unify Instructions & Shared Skills
- [ ] Create `.agents/AGENTS.md` (starting from `.claude/CLAUDE.md`) and update `install.sh` to symlink it to both `~/.claude/CLAUDE.md` and `~/.pi/agent/AGENTS.md`.
- [ ] Move harness-agnostic skills from `.claude/skills/` to `.agents/skills/`:
  - `hunk-listen`
  - `agent-review`
  - `dev-review`
  - `open-pr`
  - `rebase` / `merge`
- [ ] Update `install.sh` so every skill in `.agents/skills/` is stowed into `~/.agents/skills/` **and** symlinked into `~/.claude/skills/` (removing duplicates).
- [ ] Add `adr-review` shared skill (pull PR comments via `gh`, group open threads by decision point, apply agreed edits, draft concise per-thread replies).
- [ ] Retire obsolete `workmux` and `coordinator` skills once `foreman` lands.

### Phase 2: Tiny Pi OSC 7501 Extension
- [ ] Write `.pi/agent/extensions/rex-status.ts` (~20 lines):
  - Emit OSC 7501 `working` on `agent_start`
  - Emit OSC 7501 `done` on `agent_end`
  - Emit OSC 7501 `error` on error/failure
  - Clear on session shutdown
- [ ] Link `rex-status.ts` (and optionally `caffeinate-keep-awake.ts`) in `install.sh`.
- [ ] Verify `cmd+j` / `cmd+shift+j` (`next_agent` / `previous_agent`) and `wt-ui` show Pi agents alongside Claude Code agents.

### Phase 3: `.config/rex/agents/` Core Lua Extension
Build the core module and load it from `.config/rex/init.lua`:

- [ ] **`agents/lib.lua`**
  - `detect_agent(block_id)` — inspects `foreground.argv0` / `foreground.name` (`claude`, `pi`, `codex`, `opencode`).
  - `spawn_argv(agent, opts)` — translates `{ agent = "auto"|"pi"|"claude", model, effort, prompt, prompt_file, allowed_tools, continue }` into the right command + nvm Node PATH. Respects `REX_DEFAULT_AGENT` env var.
  - `has_draft(block_id, agent)` — pure-Lua VT SGR stripper + prompt-box detector supporting **both** Claude Code (`❯` between `──` rules) and Pi (input box between `──` rules, ignoring dim/grey placeholder text).
  - `git_info(cwd)` — branch, dirty count, ahead/behind base.
  - `pr_map(repo_root)` — single batched `gh pr list --state open --json number,headRefName,isDraft,reviewDecision,statusCheckRollup` keyed by branch.

- [ ] **Core Rex Actions (`agents/init.lua`)**
  - `agent_ls` (`session?`) — returns all agent blocks with `window_id`, `window_label`, `block_id`, `agent`, `cwd`, `branch`, `osc_status`.
  - `agent_spawn` (`agent?`, `cwd?`, `label?`, `split?`, `prompt?`, `prompt_file?`, `model?`, `focus?`) — harness-agnostic spawn in a new tab or split pane.
  - `agent_send` (`block`, `file?`, `text?`, `wait_seconds?`) — draft-aware bracketed paste + Enter.
  - `agent_target` (`session?`) — resolves the Hunk listener block (or sole agent in session).
  - `agent_review` (`scope?`, `goal?`, `agent?`, `model?`) — replaces `.claude/skills/agent-review/agent-review.sh`; splits right with an impartial reviewer using either `claude` or `pi` (enabling cross-model reviews, e.g. Opus reviewing GPT/Gemini or vice versa).
  - `dev_review` (`app?`, `port?`, `hunk_args?`) — replaces `.claude/skills/dev-review/dev-review.sh`; splits right for Hunk and below for dev server using **auto-port or `portless`** instead of `kill-port 4600`, so multiple worktrees can run dev servers concurrently.

- [ ] **Thin Shim (`~/.bin/rex-agent`)**
  - Replace the bash+Perl+awk implementation with a tiny shim delegating `is-agent`, `target`, `draft`, `send` to `rex do ...` so Hunk's `agent-send.ts` and `hunk-listen` keep working unchanged.
- [ ] **Update `~/.bin/wt`**
  - Delegate `--agent` spawning to `rex do agent_spawn ...` and accept `--pi` / `--claude` (instead of hardcoding `claude`).

### Phase 4: Foreman & Restart-Proof Session Snapshots
- [ ] **`agents/foreman.lua`**
  - `foreman_status` (`session?`) — joins `agent_ls` + `git_info` + batched `pr_map`:
    - When run from CLI (`--json` or agent): prints structured table (`TAB | AGENT | STATE | BRANCH | PR | CI | REVIEW | BEHIND`).
    - When run from Rex palette / keybinding (e.g. `cmd+shift+f`): opens `rex.ui.pick` sorted by urgency so Enter jumps straight to that tab.
  - `foreman_sync_titles` (`session?`) — renames Rex tabs to include `#<PR>` and agent tag (e.g. `#4005 fle-2249 (pi)`), preserving ` ◉ hunk` suffix if present.
  - `foreman_rebase_dependents` (`base`, `session?`) — finds worktrees in the session behind `origin/master` or branched off `base` and sends a rebase instruction via `agent_send`.
  - Add shared `.agents/skills/foreman/SKILL.md` replacing the `workmux`-based `coordinator` skill.

- [ ] **`agents/snapshot.lua`**
  - `session_snapshot` (`session?`) — saves current session's windows (`label`, `cwd`, `agent`, `branch`) to `~/.local/state/rex-snapshots/<session-slug>.json`.
  - `session_restore` (`name?`) — recreates tabs in Rex and launches `pi --continue` or `claude --continue` in each tab's `cwd` (both harnesses resolve their latest session file by `cwd`, requiring zero harness plugins).
  - Optional background watcher (`rex do ~/.config/rex/agents/autosave.lua --all`) using `rex.on` to periodically snapshot active sessions so unexpected Rex restarts never lose tab state.

### Phase 5: Repo-Specific Follow-ups (outside `.dotfiles`)
- [ ] **`ElectroverseWeb`**:
  - Ensure Pi discovers `.claude/skills/` (or add `.agents/skills` symlink if team-appropriate).
  - Clarify `AIDEV-NOTE` vs `AIDEV-TODO` and `[AI <pct>%]` commit tag preferences in rules/skills.
  - Update `i18n` skill with informal German (`du`/`dein`) and PR `#3923` feedback.
  - Add a `verify-ui` skill wrapping `playwright-cli` / `pr-screenshots` for automated visual self-checks before human review.
- [ ] **`ElectroverseWebAgents`**:
  - Add a Rex Lua layout script (`apps/zap/scripts/demo-layout.lua`) to launch the 6-pane `Webster-Demo` workspace in one command.
  - Verify `board/agent-session` works cleanly with `session_program = pi` as well as `claude`.

---

## Verification Checklist
- [ ] `rex config check` and `rex config reload` succeed cleanly on both work Mac and personal laptop.
- [ ] `cmd+j` / `cmd+shift+j` jump between blocked/done **both** Claude Code and Pi panes.
- [ ] `cmd+shift+h` + Hunk review send works into both Claude Code and Pi, and waits when a draft is typed in either.
- [ ] `rex do agent_review agent=pi` and `rex do agent_review agent=claude` both produce `/tmp/agent-review/<run>/review.md`.
- [ ] `rex do foreman_status` runs in <500ms on a 10-tab session (single `gh pr list` call).
- [ ] `rex do session_snapshot` followed by killing/recreating a test session + `rex do session_restore` brings back both Claude and Pi tabs with history intact.
- [ ] `./install.sh` is idempotent on a fresh or existing machine.
