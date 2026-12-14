---
name: board-design
description: Jacob's design brief for his board screen, a TUI (later a web app) where he plans work Linear-style and runs his coding agents through Vercel Board (projects, issues, sub-issues, kanban, threads, agents working). What is decided, what is open, his preferences, and what went wrong in the earlier mock. Read it before designing, mocking up, reviewing or building any part of that screen or its data model, and whenever he talks about "the board", "the board TUI/screen", its kanban, threads, inbox, mockups or Linear sync. Use with the tui-design skill (craft) and the opentui skill (framework); where they disagree with this brief, this brief wins.
---

# The board screen: design brief

Jacob runs several coding agents at once (Claude Code and pi, each in a Rex tab). He wants one screen that shows the work, the agents doing it and the conversation around each piece, so he never has to ask an agent "what's in flight?". This brief is the source of truth for that screen. Update it when he decides something, and date the change.

**State (2026-12-14):** design stage. Nothing real is built. We are settling the information flow and the UI with throwaway mockups first; code comes after.

History, for background only (don't treat as current; this brief supersedes where they differ):
- `~/Dev/factory-v2/notes/13-the-screen-in-rex.md`: the previous round's design and every change Jacob asked for. Most of the rules below come from it.
- `~/Dev/factory-v2/rehearsals/screen-mock/`: that round's mock (OpenTUI + React on Bun, made-up data). `npm run frames -- 134x30 <keys>` draws it as text. Good for ideas; the final UI was too cluttered.
- `~/Dev/factory-v2/notes/10-the-ink-trial.md`, `11-the-second-prototype.md`, `14-the-git-side.md`: Ink trial, a binned earlier screen, the git rehearsal.

## Who it is for: Jacob's rules

1. **Little at once.** He has ADHD and dislikes dense screens. Simple first, detail one step in. **A card shows a title, an ID and at most one mark.** Everything else is one key further in. (This overrides the opentui skill's "information-dense" default.)
2. **Overview and conversation, and quick switching between them.** He likes kanban for the overview and finds an issue's conversation thread very useful. Moving between "see everything" and "dig into one issue and its thread" must be instant, and back again without losing his place.
3. **Text input is first class.** Writing must feel as good as Claude Code: multi-line (shift+enter, ctrl+j), paste, history, `@` mentions, `/` commands, opening `$EDITOR` for long text. No `-- INSERT --` labels: a field being written in looks brighter, with a bar at its left.
4. **Show when an agent is working on a reply**, live, as Claude Code does (a working line with elapsed time), and when it is waiting for him.
5. **Vim keys throughout.** `j/k`, `h/l`, `gg/G`, `/` search, `v` visual select for bulk actions, `space` to tick one, folds (`zo/zc/za/zR/zM`) for sub-issues, `gx` opens a link. `?` shows the keys.
6. **Selected items get a tinted background**, not a tick.
7. **Animation is welcome but must mean something.** Two earlier animations were removed because they read as "music playing". No decoration for its own sake.
8. **Start simple, iterate.** He brainstorms widely; build the smallest version that answers the question at hand.

## The model: close to Linear

He uses Linear at work and wants this to sync with it one day (no official webhooks there, so a custom sync via MCP or similar). The board is his personal workspace, not a copy of Linear: the structure maps cleanly, but levels can differ (a Linear issue may be a project here).

| Linear | Here | On Vercel Board |
|---|---|---|
| Workspace | Workspace | A board: a local one on the work laptop, a shared one for personal work |
| Team | Team | A channel, e.g. `work/web`, `personal/home`. Prefixes group them (`work/` = all work teams). Access is set per channel |
| Project | Project | A label `project=<slug>` on issues, plus one thread labelled `kind=project` for its name, description, status and lead (decided 2026-12-14: labels, not channels, because a thread can never change channel and a label can) |
| Issue | Issue | A task in its team's channel |
| Sub-issue | Sub-issue | A task labelled `parent=<id>`, with `--needs` where order matters |
| Status | Column | Task state, plus labels where the board has no state |
| Assignee | Assignee: Jacob, or an agent (claude, pi) | A label. Assigning to an agent is what starts work |
| Comments | Thread | Replies |
| Project documents | Knowledge base (see Open) | Not decided |

Words: **issue** (not ticket), **repo** (where the code is) is separate from **project** (what the work is for; may cross repos). "Feature" is not a level: big is a project, small is an issue with sub-issues.

Rules carried over from note 13:
- **Every level is optional.** An issue needs no project or sub-issues.
- **The board has its own numbers**; anything may point at a Linear item at any level ("from Linear ENG-482").
- **Agents get the smallest unit:** a sub-issue, or an issue with none. A parent follows its sub-issues (in progress while any is, in review when all are done or in review, done when all are done).
- **On the board a parent is one folded card** whose mark is progress (`1/4`) or `● you`.
- **Branches:** every issue has its own branch, and an agent's issue its own worktree. An approved issue merges into the branch above it (sub-issue → issue → project branch → `main`, the last step outside the screen) with a merge commit named after the issue. The screen doesn't make pull requests; a separate shipping agent does.

### Columns

Backlog · Todo · In Progress · In Review · Done (and Canceled, out of sight). Backlog is out of sight until asked for. Review has reviewers: Jacob, an agent, or both (agent first). An agent-only review goes on without him. Changes requested send an issue back to In Progress. Work repos may add an External Review column, from his approval until the change is in `main` (note 13, a per-repo setting; still to confirm).

### The mark on a card

| Mark | Means |
|---|---|
| `agent` (or its name) | an agent is working on it, or reviewing it |
| `● you` | it waits for Jacob: a question, a review, a mention |
| `1/4` | a parent: how many sub-issues are done |
| none | nothing to say |

## Views (current direction)

- **Board:** kanban columns, the home view. Narrow terminals fall back to one list grouped by column.
- **Inbox:** one row per thing waiting for Jacob (question, review, mention, failure), oldest first, with how long it has waited. Empties itself. Its count is always visible.
- **Backlog:** a plain list.
- **Issue and thread:** the issue's few facts, its sub-issues, and its thread with the input field. Reached in **one** step from a card (the old mock took two: too slow).

Filters, shown in one header row: team, project, repo. No sidebar unless a mockup proves one is needed.

## Agents in the screen

- Assigning an issue to an agent starts it in a Rex tab (through the `lead` tooling: `agent_spawn`, `agent_send`, `rex-agent wait`, Rex's per-pane status).
- Agent status comes from Rex: working / done / blocked / error, how long, which tab. A key jumps to the agent's tab.
- The board must stay right even when an agent forgets to update it: the tooling records transitions it can see (assigned, working, finished with its final answer, blocked).

## Not part of the screen

- **Board hosting** is separate from the tooling. The screen talks to "a board" through one small adapter; a Linear sync would be another adapter later.
- Grants, schemas, schedules, watchers: the board's own web inspector covers them.

## Build choices

- **TUI first, web app later.** Keep the data layer independent of the UI so the web app can reuse it.
- **OpenTUI** (React binding) is the likely base: it has a real text area (Ink has none), and the old mock proved it in a Rex tab. Use the `opentui` skill for its API.
- Lessons from the Ink trial that still apply: take the board's returned change immediately instead of waiting for the feed; a claim past its lease is "ready"; hand the terminal to another program by opening `/dev/tty` for it and waiting synchronously.

## What went wrong in the old mock (avoid)

- Too much on the board at once: five columns, two review columns with groups inside one, per-repo prefixes, a filter, a "working" count and a pixel-art crew.
- The thread was two steps away, and a separate place rather than the other half of the work.
- Nothing showed an agent working inside the thread.

## Open (most important first)

1. **What the thread is.** Leaning: the thread is the conversation with the agent (typing in the screen goes to the agent; its replies and a live working line show in the thread; the Rex tab is one key away for the full transcript). Alternative: the thread is a log of summaries and he talks to agents in their tabs. Not decided.
2. **The layout for switching overview ↔ thread:** split view, lazygit-style panes, or zoom levels. Mockups next.
3. **The knowledge base:** per project (or feature), read and updated by agents as they go. Where it lives (files in the repo, or the project thread) and how agents are told to keep it current.
4. **Agent reviews:** how a review is requested, shown and answered.
5. What flows to and from Linear, and when.
6. A tab of its own, a strip beside each session, or both.

## How we work on it

- **Mockups before code**, on made-up data, drawn as text frames so they can be checked at several sizes. Jacob tries them and says what to change; record his words and the change in this brief.
- Check colours and spacing by eye where possible (a screenshot of the Rex tab), not only as values.
- One question at a time; propose 2-3 options with a recommendation rather than an exhaustive survey.
