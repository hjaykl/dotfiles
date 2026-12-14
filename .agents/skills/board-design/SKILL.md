---
name: board-design
description: Jacob's design brief for his board screen, a TUI (later a web app) where he plans work Linear-style and runs his coding agents through Vercel Board (projects, issues, sub-issues, kanban, threads, agents working). What is decided, what is open, his preferences, and what went wrong in the earlier mock. Read it before designing, mocking up, reviewing or building any part of that screen or its data model, and whenever he talks about "the board", "the board TUI/screen", its kanban, threads, inbox, mockups or Linear sync. Use with the tui-design skill (craft) and the opentui skill (framework); where they disagree with this brief, this brief wins.
---

# The board screen: design brief

Jacob runs several coding agents at once (Claude Code and pi, each in a Rex tab). He wants one screen that shows the work, the agents doing it and the conversation around each piece, so he never has to ask an agent "what's in flight?". This brief is the source of truth for that screen. Update it when he decides something, and date the change.

**State (2026-12-14):** design stage. Nothing real is built. We are settling the information flow and the UI with throwaway mockups first; code comes after.

## The shape (decided 2026-12-14)

**The TUI is the one place Jacob messages agents, whatever harness runs them.** Same interface for Claude Code, pi, or whatever comes next; the web app later works the same way. Agents run their full interactive TUI in their own Rex tabs, behind the board.

| Part | Its job |
|---|---|
| **The TUI** | The board, the inbox, each issue's thread, and the field to message the issue's agent. Actions by key: assign, move, approve, filter, `gt` to the agent's tab |
| **Agent adapters** | Talk to "an agent" the same way for every harness: send a message (today the `lead` tooling's `agent_send` into the agent's pane), read its status (Rex), read its completed messages and steps (its session file: Claude Code's transcript jsonl, pi's session file) |
| **The agent's tab** | A fallback: permission prompts, a closer look. Anything typed there still reaches the thread (the adapter reads the session file, whoever typed) |
| **`$EDITOR`** | Long text: ctrl+g from the message field, a new issue's description |

### While an agent works, and what is kept (Jacob, 2026-12-14)

- **While it works, show its steps live:** the working line ("claude is working… 42s") and each step as it completes (a tool call, an edit, a test run), under the conversation. Step by step is enough: no word-by-word streaming.
- **Only the final reply is kept in the conversation history.** When the turn ends, the steps disappear from the thread and the agent's final reply is posted to the board. The steps stay reachable through a link to the full transcript.
- So the board thread holds: what Jacob wrote (from the TUI, or typed in the agent's tab, marked so), and each turn's final reply, including questions to him (which also put the issue in the inbox).
- Never post twice: what the TUI sends is posted when sent and skipped when read back from the session file.

Why not word-by-word: an interactive Claude Code writes a message to its session file only when it is complete (tested 2026-12-14: a 900-word reply appeared all at once at the end), and its streaming events exist only with `claude -p`. Headless adapters (`claude -p --output-format stream-json`, `pi --mode rpc`) would stream and could show permission prompts in the TUI; not needed now.

### The message field

It is the main input again, so it must be good: multi-line (shift+enter, ctrl+j), paste, history, `@` mentions, `/` commands, ctrl+g to `$EDITOR`, a brighter field with a bar at its left (no `-- INSERT --`). OpenTUI's text area is the base.

### Dropped, and why (2026-12-14)

- **Agents as the only place to talk** (the TUI read-only, conversations mirrored from the agents' tabs). Clean, but every harness looks different and the web app couldn't message agents. Jacob: "should we have the tui be the only place we message agents, that way it's the same interface no matter what we use on the 'backend'".
- **Borrowing agent panes into the board tab with Rex's own layout** (`~/Dev/factory-v2/rehearsals/pane-borrow/`). It worked (a swap in about 80 ms, no flicker once the agent kept its size), but needed hidden rules: every agent tab reshaped to the board tab's layout, a placeholder pane travelling between tabs, focus management, and same-session-only moves. Jacob: "it might be overcomplicating juggling this many panes, maybe all in one TUI was actually better".

## Who it is for: Jacob's rules

1. **Little at once.** He has ADHD and dislikes dense screens. Simple first, detail one step in. **A card shows a title, an ID and at most one mark.** Everything else is one key further in. (This overrides the opentui skill's "information-dense" default.)
2. **Overview and conversation, and quick switching between them.** He likes kanban for the overview and finds an issue's conversation thread very useful. Moving between "see everything" and "dig into one issue and its thread" must be instant, and back again without losing his place.
3. **Text input is first class.** The TUI's message field is where he talks to agents, so it must feel good (see The message field).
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

- **Home (decided 2026-12-14):** "Needs you" on top (the inbox: one row per thing waiting for Jacob, a question, review, mention, failure or something the keeper flags, oldest first, with how long it has waited; it empties itself), then the active projects, one row each: name, progress (done/total), at most one mark (`● you` beats `⠹ n` working), one summary line (the keeper's latest update) and its age. Projects with nothing open drop out; a key shows all. Its needs-you count is always visible in the header.
- **A project:** one step in from its row. Its name, one-line description and branch, the keeper's latest update, then the board filtered to the project. One key more opens the project's own thread: planning with an agent ("break this into issues") and the knowledge base live there (not decided).
- **Board:** all issues as kanban columns, one key from home. Narrow terminals fall back to one list grouped by column.
- **Backlog:** a plain list.
- **Issue and thread:** the issue's few facts, its sub-issues, and its thread (what he wrote and each turn's final reply, with the agent's live steps while it works) and the message field. Reached in **one** step from a card (the old mock took two: too slow). `gt` goes to its agent.
- **Layout (decided 2026-12-14, Jacob: "go with zoom plus the stacked split"; mockups C and A in `~/Dev/factory-v2/rehearsals/layouts/`):** zoom levels by default: a full-screen board (cards with a peek line), `enter` for the issue's full-screen thread, `esc` back, `[ ]` for the previous or next issue without going back. A key (proposed `s`) switches to the stacked split: the board above, the selected issue's thread below, following the selection; `tab` moves focus between them, and when the thread has it the board folds to one summary line. Below 80 columns both become one pane (the grouped list, `enter` for the thread). Home and a project's view keep their own layout (see above).

Moving around: `Home → a project → an issue → its thread`, `esc` back up; the Board and Backlog are one key from anywhere. Filters, shown in one header row: team, project, repo. No sidebar unless a mockup proves one is needed.

## Agents in the screen

- Assigning an issue to an agent starts it in a Rex tab (through the `lead` tooling: `agent_spawn`, `agent_send`, `rex-agent wait`, Rex's per-pane status).
- Agent status comes from Rex: working / done / blocked / error, how long, which tab. The thread shows a live "claude is working… 42s" line from it. `gt` jumps to the agent's tab (in any session); nothing is moved.
- The board must stay right even when an agent forgets to update it: the tooling records transitions it can see (assigned, working, finished with its final answer, blocked).

## Choosing the harness and model (proposed 2026-12-14)

- What an issue is assigned to is a named **agent profile**, in a file Jacob edits: a name for a harness, model and effort (`claude` = Claude Code, opus, high; `claude-fast`; `pi`; `pi-local`; `reviewer` = a different model from the implementer's). Linear treats agents as assignees; so does this.
- `A` opens a picker of profiles. Each project (or team) has a default, so usually it is just enter; one issue can override it. On the board it is a label (`agent=claude`); Vercel Board's own profiles ("claude via jacob") fit it. The card's mark shows the profile; the thread header shows profile and model.
- Changing the model mid-issue: `/model` in the message field, passed to the running agent. Changing the harness: reassign; a new agent starts, briefed from the board thread, so the history carries over.
- Reviews default to the `reviewer` profile, so a second opinion is a different model unless Jacob chooses otherwise.
- Underneath it is `agent_spawn`'s `agent=`, `model=`, `effort=`.

## The project keeper (decided 2026-12-14)

An agent whose job is the projects' upkeep. Jacob: "perhaps this is an agent job, we invoke it after a ticket completes, or on a schedule to update the project hygiene, write updates, check blockers etc."

- **When it runs:** after an issue in the project completes, and on a schedule (Vercel Board's `vb schedule`, e.g. each morning). Also on demand (`u` in a project).
- **What it does:** writes the project's update (the summary line on home, posted to the project thread); checks hygiene (issues in progress with no agent, stale issues, missing labels, unanswered questions getting old); checks blockers (`needs` chains, a waiting dependency, a PR stuck in review).
- **Its limits (agreed by Jacob 2026-12-14):** it may write updates and fix bookkeeping (labels, links). Anything that changes the work (moving, reassigning, cancelling, reopening an issue) it only suggests, as a "needs you" row. Progress counts and marks are always counted from the issues, never written by it.
- It is a profile like any other (`keeper`), so its harness and model are chosen the same way.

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

1. **The adapter's details:** which session file belongs to which issue (a label on the task, set when the agent is started), how steps are summarised while it works, and how a long thread is shown (folded older turns?).
2. **The knowledge base:** per project (or feature), read and updated by agents as they go. Where it lives (files in the repo, or the project thread) and how agents are told to keep it current.
3. **Agent reviews:** how a review is requested, shown and answered.
4. What flows to and from Linear, and when.
5. Agent profiles: confirm the proposal (above).
6. A tab of its own, a strip beside each session, or both.

## How we work on it

- **Mockups before code**, on made-up data, drawn as text frames so they can be checked at several sizes. Jacob tries them and says what to change; record his words and the change in this brief.
- Check colours and spacing by eye where possible (a screenshot of the Rex tab), not only as values.
- One question at a time; propose 2-3 options with a recommendation rather than an exhaustive survey.
