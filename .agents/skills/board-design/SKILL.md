---
name: board-design
description: Jacob's design brief for his board screen, a TUI (later a web app) where he plans work Linear-style and runs his coding agents through Vercel Board (projects, issues, sub-issues, kanban, threads, agents working). What is built, what is decided or only proposed, what is open, his preferences, and what went wrong in the earlier mock. Read it before designing, mocking up, reviewing or building any part of that screen or its data model, and whenever he talks about "the board", "the board TUI/screen", its kanban, threads, inbox, mockups or Linear sync. Use with the tui-design skill (craft) and the opentui skill (framework); where they disagree with this brief, this brief wins.
---

# The board screen: design brief

Jacob runs several coding agents at once (Claude Code and pi, each in a Rex tab). He wants one screen that shows the work, the agents doing it and the conversation around each piece, so he never has to ask an agent "what's in flight?". This brief is the source of truth for that screen. Update it when he decides something, and date the change.

**The north star (Jacob, 2026-12-15).** "An end to end product factory, that enables me to create world class products as a 1-man organisation - which gives me exactly the right level of visibility of what's going on to be able to comprehend it and make decisions", going "through the full process of discovery, research, design, planning, implementation, qa, release etc." The board is his own tool and IP, growing with him beyond any one job. "The day job is a testing ground that it works": the work laptop's board proves each stage on real products, and work code and data never come back into the tool. Judge every feature by two questions: does it move a stage of the factory forward without him, and does it show him exactly enough to understand and decide? Today the board covers planning (partly), implementation, review and landing; discovery, research, design, QA and release are the stages still to build.

**State (2026-12-15):** built and in daily use. The screen and its runner are `~/Dev/board-screen` (its `README.md`, `docs/` and the project skill `.agents/skills/board-screen/SKILL.md` say how it works and how to change it). This brief stays the source of truth for what the screen should be; the repo's docs for what it is. Each section below says whether it is **built**, **decided** (agreed, not built yet) or **proposed** (an idea, not agreed).

## What is built, and what isn't (2026-12-15)

| Built | Decided or proposed, not built |
|---|---|
| Home (Needs you, then active projects), a project's view, the board with Board and Backlog tabs, the thread, the stacked split, search and the filter row | The project's own thread (planning, decisions), a key to show finished projects, a peek line on cards |
| The message field: multi-line, history, `@` issues and agents, `/` commands, `ctrl+g` to `$EDITOR` | `v` visual select and `space` for bulk actions, `gx` to open a link |
| Agents: profiles, `A` assigns, the runner starts them in Todo once unblocked, a worktree and branch per issue, live steps, the turn's final reply kept | A link from a turn to its full transcript; what Jacob types in an agent's tab posted to the thread (only that turn's reply is) |
| Sub-issues (folds, `C`), blockers (`B`, `⊘`, the relation lines), Done completing the board task, follow-up issues | A parent following its sub-issues' status (DEV-10063); `related=`, duplicates; a Needs-you row for a canceled blocker |
| Reviews: `issue ready`, agent review with one fix round, Jacob's review (`gd`, `a`, `x`, write to ask), landing by rebase and fast-forward, stages on or off per project, events in the thread | Pull requests (`prs=on`, DEV-188): an approved issue waits for its PR (`review=pr`, `◇ PR`); nothing opens the PR yet |
| The runner: always up with Rex, restarted after a crash, moving itself to new code after a merge; stuck agents come to Needs you; stopped and Done agents brought back by writing | Hooks beyond a new worktree's setup |
| Agents reaching the board with `issue thread`, `issue new`, `issue follow-up` | The keeper, the lead, to-dos for Jacob, the daily log, Linear sync, the web app |

## The shape (decided 2026-12-14)

**The TUI is the one place Jacob messages agents, whatever harness runs them.** Same interface for Claude Code, pi, or whatever comes next; the web app later works the same way. Agents run their full interactive TUI in their own Rex tabs, behind the board.

| Part | Its job |
|---|---|
| **The TUI** | The board, the inbox, each issue's thread, and the field to message the issue's agent. Actions by key: assign, move, approve, filter, `gt` to the agent's tab |
| **Agent adapters** | Talk to "an agent" the same way for every harness: send a message (pasted into its prompt by the `lead` tooling's `cli.lua send` once nobody is typing there, then checked to have arrived), read its status (Rex), read its completed messages and steps (its session file: Claude Code's transcript jsonl, pi's session file) |
| **The agent's tab** | A fallback: permission prompts, a closer look. A turn started there still reaches the thread: its final reply is posted. What was typed isn't posted yet (decided, not built) |
| **`$EDITOR`** | Long text: ctrl+g from the message field, a new issue's description |

### While an agent works, and what is kept (Jacob, 2026-12-14)

- **While it works, show its steps live:** the working line ("claude is working… 42s") and each step as it completes (a tool call, an edit, a test run), under the conversation. Step by step is enough: no word-by-word streaming.
- **Only the final reply is kept in the conversation history.** When the turn ends, the steps disappear from the thread and the agent's final reply is posted to the board. A link to the full transcript, to reach the steps later, is not built.
- So the board thread holds: what Jacob wrote in the TUI, and each turn's final reply, including questions to him (which also put the issue in the inbox).
- Never post twice: a turn lives on the board (a label, from when it starts) and its reply is posted with the turn as its key, so a restarted runner posts what it missed and nothing twice.

Why not word-by-word: an interactive Claude Code writes a message to its session file only when it is complete (tested 2026-12-14: a 900-word reply appeared all at once at the end), and its streaming events exist only with `claude -p`. Headless adapters (`claude -p --output-format stream-json`, `pi --mode rpc`) would stream and could show permission prompts in the TUI; not needed now.

### The message field (built)

It is the main input again, so it must be good: multi-line (shift+enter, ctrl+j), paste, history, `@` mentions, `/` commands, ctrl+g to `$EDITOR`, a brighter field with a bar at its left (no `-- INSERT --`). OpenTUI's text area is the base.

### Dropped, and why (2026-12-14)

- **Agents as the only place to talk** (the TUI read-only, conversations mirrored from the agents' tabs). Clean, but every harness looks different and the web app couldn't message agents. Jacob: "should we have the tui be the only place we message agents, that way it's the same interface no matter what we use on the 'backend'".
- **Borrowing agent panes into the board tab with Rex's own layout** (`~/Dev/factory-v2/rehearsals/pane-borrow/`). It worked (a swap in about 80 ms, no flicker once the agent kept its size), but needed hidden rules: every agent tab reshaped to the board tab's layout, a placeholder pane travelling between tabs, focus management, and same-session-only moves. Jacob: "it might be overcomplicating juggling this many panes, maybe all in one TUI was actually better".

## Who it is for: Jacob's rules

1. **Little at once.** He has ADHD and dislikes dense screens. Simple first, detail one step in. **A card shows a title, an ID and at most one mark.** Everything else is one key further in. One exception, and only this one (see Card marks): the dim `✓ you` after the mark while his approval stands through a fix (`◌ to merge ✓ you`). Don't "fix" such a card to one mark, and don't add others: the reviewer's verdict is no longer a second mark (DEV-10158). (This overrides the opentui skill's "information-dense" default.)
2. **Overview and conversation, and quick switching between them.** He likes kanban for the overview and finds an issue's conversation thread very useful. Moving between "see everything" and "dig into one issue and its thread" must be instant, and back again without losing his place.
3. **Text input is first class.** The TUI's message field is where he talks to agents, so it must feel good (see The message field).
4. **Show when an agent is working on a reply**, live, as Claude Code does (a working line with elapsed time), and when it is waiting for him.
5. **Vim keys throughout.** `j/k`, `h/l`, `gg/G`, `/` search, folds (`zo/zc/za/zR/zM`) for sub-issues, `?` shows the keys (all built); `v` visual select for bulk actions, `space` to tick one and `gx` to open a link are not built.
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
| Project milestone | Milestone | A reply in the project's thread labelled `kind=milestone` (name, done-when, order, optional target date), and `milestone=<slug>` on its issues (decided 2026-12-15, not built) |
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
- **Agents get the smallest unit:** a sub-issue, or an issue with none. A parent follows its sub-issues (in progress while any is, in review when all are done or in review, done when all are done): decided, not built (DEV-10063); today a parent's status is its own.
- **On the board a parent is one folded card** whose mark is progress (`1/4`) or `● you`.
- **Branches (built, 2026-12-14, DEV-184):** every issue has its own branch (`issue-<n>`), and an agent's issue its own worktree. An approved issue lands on the branch above it: it is rebased onto that branch, the project's tests run, and the branch is fast-forwarded, so history stays linear and there is no merge commit. A sub-issue lands on its parent's branch, any other issue on its repo's `main`, pushed first when the project says `push=true`. A project's own branch is shown but nothing lands on it yet. The screen doesn't make pull requests; a separate shipping agent does (not built).

### Columns

Backlog · Todo · In Progress · In Review · Done (and Canceled, out of sight). Backlog is out of sight until asked for. Review has reviewers: Jacob, an agent, or both (agent first). An agent-only review goes on without him. Changes requested send an issue back to In Progress. Work repos may add an External Review column, from his approval until the change is in `main` (note 13, a per-repo setting; still to confirm).

**What Backlog and Todo mean, and when work starts (decided 2026-12-14, built).** Jacob: "things stay in backlog until they are moved by me or another agent - reason being we use backlog items to discuss and refine tickets, moving to todo kicks off the work if there is already an assignee", and "items with blockers can live in todo - when the blockers are resolved, if the item is assigned the work kicks off".

- **Backlog** is for discussing and refining. Nothing in it moves or starts by itself, even when its blockers finish.
- **Todo** is committed. An issue there with an assignee starts as soon as it has no open `needs` (at once if it has none); without one it waits to be assigned. Blocked issues may sit in Todo, marked `⊘`.
- **Assigning is not starting.** `A` sets who does it (a profile); the runner starts the agent when the issue is in Todo and unblocked, and moves it to In Progress. Assigning in Backlog is only a plan.
- The screen says when work starts ("→ Todo: claude starts now", or "⊘ waits for DEV-106"). The brief of an agent that starts after its blockers carries each blocker's final summary and commits. At most a few agents per project run at once (default 3); the rest wait in Todo, oldest first (decided 2026-12-15, not built: those in the earliest open milestone first, see Milestones). A canceled blocker starts nothing. Issue: DEV-366.

### The mark on a card

| Mark | Means |
|---|---|
| `⠹ claude` (a spinner and its profile), `◇ claude` when its agent is idle | an agent is working on it; `⠹ reviewing` or `◇ reviewer` while the reviewer has it |
| `● you` | it waits for Jacob: a question, a review, a mention |
| `⚠ working 75m`, `⚠ no hand-off`, `⚠ <its prompt>`, `✕ tab gone`, `✕ stopped` | its agent is stuck or stopped, and why (it is a Needs-you row too) |
| `⠹ merging`, `◌ to merge`, `◇ PR` | an approval is landing; a hand-off waits to land; its pull request has it (`◇ PR #14` once the PR flow numbers it) |
| `✓ claude`, `✕ claude` (`✕ claude 2/2` past round 1) | In Review: the reviewer's latest verdict and who gave it. The card's mark only when it has no other (no `● you`, `◇ PR`, `◌ to merge` or anything live); otherwise it is on the Home row and in the thread (DEV-10158, 2026-12-15). Gone once the worker hands off again (DEV-608, 2026-12-14) |
| dim `✓ you` | Jacob's approval stands through the worker's fix (DEV-10841, 2026-12-15): last on the card while it does, In Progress or In Review, and only when it fits whole (`◇ claude ✓ you`, `⠹ reviewing ✓ you`, `◌ to merge ✓ you`). The one mark that sits beside another, live ones included; only merging hides it |
| `1/4` | a parent: how many sub-issues are done |
| `⊘ DEV-12` (or `⊘ 2`) | blocked: it waits on other issues or a to-do (ranks below `● you` and working) |
| none | nothing to say |

### Blockers and relations (built 2026-12-14, except where said)

Jacob: "can we support dependent tickets / blockers - like linear". The board does most of it: a task's `needs` lists the tasks it waits on; while any is unfinished it is `waiting`, and it turns ready by itself when they all complete. `needs` can be replaced later, while the task is unclaimed and unfinished, and the board refuses a cycle.

- **Done finishes the board task** (the prerequisite: a blocker that never completes never unblocks anything). Moving an issue to Done claims and completes its task. The board can't reopen a completed task, so reopening is a follow-up issue linked to the old one, and In Review is the last column an issue can move back out of.
- **Mapping from Linear:** blocked by / blocks is `needs`; sub-issues are `parent=`. Not built: related as a `related=` label of issue numbers; a duplicate canceled with "duplicate of DEV-x" as the reason; a to-do for Jacob as a blocker.
- **In the screen:** the `⊘` mark (the issue stays in its column, as in Linear); under the thread's header "Blocked by DEV-12 Message field · In Progress" and "Blocks DEV-15", `enter` jumps; `B` opens a picker to add or remove blockers (type to search by number or title); `A` on a blocked issue assigns it, and it starts when its blockers finish (if it's in Todo).
- **When a blocker finishes**, an assigned issue in Todo starts, and nothing moves out of Backlog by itself (built). A canceled blocker leaves its dependents waiting forever: the status line names it when the issue is moved or assigned (built). Proposed, not built: a Home line per issue a blocker freed ("DEV-15 is ready (DEV-12 done)"), a Needs-you row for a canceled blocker ("DEV-15 waits on canceled DEV-12, remove it?"), and the keeper watching dependency chains.

### Milestones (decided 2026-12-15, not built)

Jacob: "some sort of milestone feature - similar to linear where we can batch tickets behind goals". Close to Linear's project milestones. Why it matters here: nothing said which issues serve a goal ("where are we with the laptop build?" took a dozen commands to answer), and the runner started the oldest ready issue, not the one his current goal needed.

- **A milestone is a goal inside a project:** a name, a "done when" line, an order among the project's milestones, and optionally a target date (shown, nothing enforced). It is a reply in the project's thread labelled `kind=milestone`. An issue belongs to at most one, by a `milestone=<slug>` label. Every level stays optional: an issue needs no milestone.
- **Progress is counted from the issues** (done of all, canceled left out), never written. A milestone is finished when all its issues are Done, including Jacob's to-dos in it (e.g. "try the setup on the laptop").
- **The screen:** the project view lists its milestones in order with progress (`Work laptop · 9/17`). Home's project line shows the current milestone, the first one not finished. The filter row narrows by milestone. One key sets an issue's milestone, as `B` sets blockers.
- **The runner's start order:** among ready, assigned issues in Todo, those in the project's earliest unfinished milestone start first, then the others oldest first. This is how Jacob's priorities become the board's order without him moving issues around.
- **Follow-ups don't inherit it:** an issue an agent files goes to Backlog with no milestone, or a milestone would never finish. Jacob (or the keeper, as a suggestion) pulls one in.
- **Not the same as sub-issues or blockers:** sub-issues are one piece of work on one branch, landed together. Blockers say "can't start yet". A milestone says "these independent issues add up to a goal, and the goal comes first".
- **The keeper's update** reports progress by milestone and what blocks the current one.
- **Later, not now:** goals across projects (Linear's initiatives), time boxes (Linear's cycles, which fit a team's rhythm more than agents working around the clock), anything a target date would enforce. A Linear sync (DEV-12679) could map Linear's project milestones onto these.

## Views (built, except where said)

- **Home (decided 2026-12-14):** "Needs you" on top (the inbox: one row per thing waiting for Jacob, a question, a review, a stuck agent or a failure of the runner, oldest first, with how long it has waited; it empties itself), then the active projects, one row each: name, progress (done/total), at most one mark (`● you` beats `⠹ n` working), one summary line (the project thread's latest reply, which will be the keeper's update) and its age. Projects with nothing open drop out; a key to show them all is not built. Its needs-you count is always visible in the header.
- **A project:** one step in from its row. Its name, one-line description and branch, its latest update, then the board filtered to the project. Not built: one key more opening the project's own thread, for planning with an agent ("break this into issues") and the project's decisions (`kind=decision`, promoted from the daily log).
- **Board:** all issues as kanban columns, one key from home. Narrow terminals fall back to one list grouped by column.
- **Backlog:** a plain list.
- **Issue and thread:** the issue's few facts, its sub-issues, and its thread (what he wrote and each turn's final reply, with the agent's live steps while it works) and the message field. Reached in **one** step from a card (the old mock took two: too slow). `gt` goes to its agent.
- **Layout (decided 2026-12-14, Jacob: "go with zoom plus the stacked split"; mockups C and A in `~/Dev/factory-v2/rehearsals/layouts/`):** zoom levels by default: a full-screen board (a peek line on cards is not built), `enter` for the issue's full-screen thread, `esc` back, `[ ]` for the previous or next issue without going back. `s` switches to the stacked split: the board above, the selected issue's thread below, following the selection; `tab` moves focus between them, and when the thread has it the board folds to one summary line. Below 80 columns both become one pane (the grouped list, `enter` for the thread). Home and a project's view keep their own layout (see above).

Moving around: `Home → a project → an issue → its thread`, `esc` back up; the Board and Backlog are one key from anywhere. **Tabs (Jacob, 2026-12-14, DEV-94):** the board view (all issues, or a project's) has tabs, Board and Backlog for now; `[` `]` switch them, and that is the "one key" to the backlog. In a thread `[` `]` stay previous/next issue, walking the tab it was opened from. Filters, shown in one header row: team, project, repo (`f` changes them), with the search (`/`) beside them. No sidebar unless a mockup proves one is needed.

## Agents in the screen (built)

- An agent runs in a Rex tab (through the `lead` tooling: `agent_spawn`, `cli.lua send`, Rex's per-pane status), started by the runner once its issue is assigned, in Todo and unblocked (see Columns). The tab is named after the issue, in a Rex session named after its project.
- Agent status comes from Rex: working / done / blocked / error, how long, which tab. The thread shows a live "claude is working… 42s" line from it. `gt` jumps to the agent's tab (in any session); nothing is moved.
- The board must stay right even when an agent forgets to update it: the runner records the transitions it can see (assigned, working, finished with its final answer, blocked), and brings an agent that stops making progress to Needs you with the reason (a turn running too long, a prompt waiting in its tab, a turn that ended without a hand-off or a question, a tab that is gone).
- **An agent that isn't running can come back (DEV-96, DEV-828):** the runner keeps its conversation's resume command on the issue, so writing to a stopped agent offers to resurrect it (the same conversation, told what Jacob wrote meanwhile) or re-assign it (a new one, briefed from the thread). Writing in a Done issue's thread brings its agent back with no question; work that needs another landing becomes a follow-up issue, since the board can't reopen a completed task.
- **Agents reach the board through one command, `issue` (DEV-1280):** `issue ready`, `issue thread`, `issue new` (files an issue in Backlog: agents propose, Jacob commits) and `issue follow-up`. They hold no board secret: the runner does the board's part.

## Choosing the harness and model (built 2026-12-14)

- What an issue is assigned to is a named **agent profile**, in a file Jacob edits (the screen's `config.json`): a name for a harness, model and effort (`claude` = Claude Code, opus, high; `claude-fast`; `pi`; `pi-local`; `reviewer` = a different model from the implementer's). Linear treats agents as assignees; so does this.
- `A` opens a picker of profiles with the default selected, so usually it is just enter. On the board it is a label (`agent=claude`); Vercel Board's own profiles ("claude via jacob") fit it. Not built: a default per project or team (there is one default for all).
- Changing the model mid-issue: `/model` in the message field, passed to the running agent. Changing the harness: reassign; a new agent starts, briefed from the board thread, so the history carries over.
- Reviews default to the `reviewer` profile, so a second opinion is a different model unless Jacob chooses otherwise.
- Underneath it is `agent_spawn`'s `agent=`, `model=`, `effort=`.

## The project keeper (decided 2026-12-14, not built)

An agent whose job is the projects' upkeep. Jacob: "perhaps this is an agent job, we invoke it after a ticket completes, or on a schedule to update the project hygiene, write updates, check blockers etc."

- **When it runs:** after an issue in the project completes, and on a schedule (Vercel Board's `vb schedule`, e.g. each morning). Also on demand (`u` in a project).
- **What it does:** writes the project's update (the summary line on home, posted to the project thread); checks hygiene (issues in progress with no agent, stale issues, missing labels, unanswered questions getting old); checks blockers (`needs` chains, a waiting dependency, a PR stuck in review).
- **Its limits (agreed by Jacob 2026-12-14):** it may write updates and fix bookkeeping (labels, links). Anything that changes the work (moving, reassigning, cancelling, reopening an issue) it only suggests, as a "needs you" row. Progress counts and marks are always counted from the issues, never written by it.
- It is a profile like any other (`keeper`), so its harness and model are chosen the same way.

## Reviews (decided 2026-12-14, built except pull requests)

Jacob: "right now an agent finishes a 'in progress' ticket and messages me in the thread, what should actually happen? ie agent review -> my review -> done". And at work "In Review" means team review: he reviews first, then a teammate.

- **Finishing is said on purpose.** The agent runs `issue ready "what changed"` (the family of `todo`), which moves the issue to In Review. A turn that ends without it is only a turn: In Progress, `● you` if it asked something.
- **One In Review column, three stages** (label `review=agent|you|pr`), the card's mark saying who has it. No extra columns (little at once):
  - `agent` (mark: the reviewer's spinner): a different agent (a `reviewer` profile: another model or harness) reviews with a fresh context, the issue, the diff and the tests; findings only, it never edits. Findings go to the worker automatically and the issue returns to In Progress, once: changes asked for again at review 2, or no clear verdict, come to Jacob (Jacob: "sounds like a good place to start"). An approval with notes under it also goes to the worker, as information.
  - `you` (mark: `● you`, a Needs-you row): the worker's summary, the reviewer's verdict and the diff's size. `gd` opens the diff in Hunk (his notes go to the worker); `a` approves; `x` requests changes (or `/changes <what>`; it opens the message field for what to change): back to In Progress, the message to the same agent, its context intact. Hunk notes count as asking for changes too. **Writing is a question (DEV-830):** writing in the thread during his review reaches the worker and its answer comes back, but the issue stays In Review, waiting for him (seen on DEV-620: a question sent it back to In Progress, leaving `a` nothing to approve). The thread's review line: `a approve · x request changes · gd diff · write to ask`. **Approving merges (Jacob, 2026-12-14, DEV-184):** with pull requests off, `a` is the merge: the runner rebases the branch onto main, runs the project's tests, fast-forwards main and pushes if the project's root says `push=true`, then Done. A failed rebase or tests land nothing: back to In Progress, to the same agent, with the error in the thread. **His approval stands through the fix (Jacob, 2026-12-15, DEV-10841):** "my approval should stand after conflicts, I don't want to reapprove each time. If the agent review passes after conflict resolution then it should merge." The worker's fix is handed off and reviewed as any other; when the reviewer passes it, it merges without a second `a` (the thread: `✓ your approval (15 Dec 10:02) stands · merged into main`). It ends, and the issue waits in his review, when the reviewer doesn't approve the fix (changes asked at its last round, no clear verdict), the project's agent review is off (nobody would check the fix), landing fails again more than twice, landing fails for a reason that isn't the worker's (a refused push, say) or a runner restart cuts a landing off, or he writes on the issue, moves it or presses `R`. The project label `approval=each-time` turns it off: every landing needs his `a`. board-screen's `docs/review.md` ("An approval stands through a fix") has the full rules. With pull requests on (`prs=on`), `a` sends it to its pull request.
  - **Pull requests on or off** (`prs=on` on the project's root; off when unset): past the last stage that's on, the issue lands, on main or as a PR by `prs`. With them on, an approved issue is `review=pr` (mark: `◇ PR`, work only, not in Needs you) until the PR flow gives it a number (`◇ PR #14`). Not built (DEV-188): the shipping agent opening the PR (Jacob: yes, it is a GitHub PR) and the PR's outcome coming back (merged → Done; changes requested → the comments to the worker, In Progress); board-screen's `docs/proposals/pr-stage.md` has the design.
- **Per project, each stage is on or off** (labels on the project's root, e.g. `review.agent=on`, `review.you=off`; pull requests are the separate `prs=on`). Agent review is on by default; with it off, `R` still asks an agent to review an issue. Jacob's review is on by default and can be off: such a project merges once agent review passes (Jacob: "some projects can be default off and merge things without my review"). With every stage off, ready goes straight to Done (or to its PR, with `prs=on`). For one release `review.team` and `review=team` still read as `prs` and `review=pr` (board-screen's `docs/review.md`).
- **Kept on the board:** the worker's summary at the handoff, the reviewer's verdict (a short list, labelled as the reviewer's), Jacob's approval or what he asked to change, the PR link.
- **Events, not messages (DEV-608, 2026-12-14):** his approval, a verdict, a landing (or a failed one) and a hand-off each show in the thread as one line in its own colour, rendered by the reply's `kind`, with the longer text folded under it (`enter` opens): `✓ you approved · merged into main (3 commits) · 20:05`, `✓ claude approved (review 2)`, `✕ claude asked for changes (review 1) · sent to the worker`, `◑ claude: ready for review`, `✕ didn't merge: <why>`. The approval carries labels like the verdicts (`kind=approval`, `by=jacob`), so the thread no longer reads as if he typed "Approved.". The reviewer's steps show live and are not kept, as a worker's.
- **Linear sees only the team's meaning:** In Progress, agent review and Jacob's review are Linear's In Progress; `review=pr` (its PR) is In Review; Done is Done.
- **Hooks and custom workflows:** built for one event, a new worktree: a repo's `.board/worktree-setup` (or a `worktreeSetup` command in the screen's config) runs before the agent starts, and a failure stops the start and says why in the thread (DEV-389). Proposed for the rest: events (an issue ready, a stage passed, approved, done, a PR merged) can trigger external jobs or agent runs, per project. The board's watchers (an agent run when an event matches) are the likely base; a shell command per event for the simple cases.
- **The runner always runs (decided, DEV-620):** noticing that a turn ended, posting replies, starting the reviewer, landing approvals and running hooks must not depend on the screen being open, so the runner is up whenever Rex is. It is a background tab `runner` in a Rex session of its own, `board`. Rex's config (`init.lua`) starts it each time the server loads it (`issue runner start --wait`, detached); a runner whose tab is closed starts its replacement; the screen starts one if it finds none. The lock decides which runs. Not launchd: without Rex no agent, reviewer or screen runs, and a hidden runner would only hold the lock and keep the visible one from starting. The screen's top line says `◌ runner down` (or starting, failing) on any view; Home's header says `runner up 2h` while it runs.
- **The runner looks after itself (built, DEV-1071):** it runs under a small supervisor that restarts it after a crash (and gives up after three in five minutes, as a Needs-you row), from its own pinned checkout rather than the main one, and after a merge that touches its code it starts the new version beside itself on trial and hands over only once that one has run cleanly.

## To-dos for Jacob (proposed 2026-12-14, not built)

Jacob: "the agents should also be able to create tasks for me, not all of them will be linear tickets or coding tasks, it may be 'ask so and so for x' or 'set this up manually'".

- **A to-do is a board task labelled `kind=todo`, `assignee=jacob`** (issues are work for agents). A title, a line of why, and where it came from (an issue, a log entry, a meeting). In the same channels as issues, with `project=` when it belongs to one, so a project shows "2 to-dos for you"; no project is fine. Open or done, no columns, no agents; `due=` is optional. Never synced to Linear.
- **Who makes them:** an agent working on an issue, directly, when it needs something only Jacob can do; it is tied to its issue (`from=DEV-94`, and the issue's `needs` waits on it), so nothing appears from nowhere. The lead and keepers only suggest them (accepted with `y`), e.g. the lead turning a meeting note into "ask X for Y?". Jacob: `t` in the screen, `todo "…"` from any shell. Agents use the same `todo` command, explained in their briefing, so it works on any harness.
- **Where they show:** a to-do an agent waits on is in Needs you ("DEV-94 waits on you: ask Sam for the API key"); the rest in a short "Your to-dos" list under it on Home, due first then oldest, at most 5, a key for all.
- **Done is `x`, with an optional note.** If an issue waited on it, the note goes to its agent ("the key is in 1Password under staging"), and the issue turns ready. Finished to-dos go into the day's log.

## The lead (proposed 2026-12-14, not built)

Jacob keeps asking his agents "what's next?" and "status report?". Half of that is *what is true now* (in progress, waiting on him, blocked, finished overnight): the board knows it, so the screen shows it (Home), with no agent. The other half is *what should I do, and why* (what to pick next, what has stalled, which project drifts, what to drop): that takes judgment across projects, and is the lead's job.

- **One layer above the keepers:** Home (counted) → the lead (judgment across projects) → keepers (one per project) → the agents doing the work. The lead reads the keepers' updates, the daily log and Needs you, not everything raw, so its context stays small.
- **On the board, not in a conversation:** one lead thread, one key from Home. Each run starts fresh, reads the current state, answers and posts its answer there. No long-lived session that slowly forgets (a long Claude Code conversation compacts and loses the reasons).
- **Jacob's focus is the one thing it can't work out:** a short note he edits ("board screen this week; lab only if something breaks"). Everything is weighed against it.
- **Quiet by design:** it speaks when asked, plus one short morning brief. At most 3 suggestions, each with a one-line reason, each opening its issue with `enter`. It must earn each message by saying something Home doesn't already show.
- **It sees more than the board:** the `agent_status` action's branches, PRs, CI and reviews ("DEV-94 has had a PR waiting since yesterday").
- **Limits as the keeper's:** bookkeeping on its own; anything that changes the work (starting agents, reprioritising, creating issues) is a suggestion Jacob accepts with one key. Starting agents always goes through the screen, so it can't quietly start five.
- **Built in steps:** (1) a key (say `L`) runs a one-shot agent over a board snapshot and the focus note, and posts "what's next" to the lead thread; (2) a morning brief on a schedule, its top line on Home; (3) suggestions accepted with `y`; (4) talking it through in the thread.

## The daily log (proposed 2026-12-14, not built)

A daily log of what is being worked on, what was done and what changed, kept up to date by the agents, and fed by Jacob with meeting context and discussion outcomes. It is the knowledge base's stream, and what lets the lead account for things that never reach an issue ("we agreed to drop X", "Sam needs this by Friday").

- **A board channel, `log`** (Jacob: "I guess this can also just be a board channel?"): one place he already lives in, capture is just a post, labels give structure, and the board's watchers can run the keeper and lead on events. Files were the other option (grep, outlive the tools); the export below keeps those benefits.
- **One thread per day** (`kind=log`, `day=2026-12-14`). Entries are replies labelled `entry=note|meeting|decision|done|summary` and `project=`. His notes, meetings and decisions are his; `done`/changed entries are generated from the day's board events, so agents don't report each step twice. At day end the lead posts the `summary` (what changed, decisions, what's open, suggestions for tomorrow); Home shows its first line.
- **His words are never rewritten:** agents add entries, never edit his.
- **Capture in seconds:** `n` in the screen (the message field, or `$EDITOR` for long notes) posts to today's thread; `log "…"` from any shell posts the same way.
- **From stream to knowledge:** each keeper promotes what lasts from the log to its project's thread as `kind=decision` messages (with their reasons), so a project's decisions are one query away. The lead reads the focus note, the last few days' summaries, recent decisions and Needs you.
- **A nightly export** of the log to Markdown in a git repo (e.g. `~/Notes/log/2026-12-14.md`), one way and generated: the board has no text search (labels only) and a message holds 10,000 characters, so the export gives `grep` and a copy off the board.
- **Agents post as themselves:** today the `agent` caller may only post in `work`, so the screen posts agent replies as Jacob with `author=`. The board's agent profiles ("claude via jacob") would make authorship true; it matters more once agents write into his log.
- **Open:** whether work meetings (his employer's business) may go in the channel, which agents read and the lab server holds, or need a channel of their own that agents don't read.

## Not part of the screen

- **Board hosting** is separate from the tooling. The screen talks to "a board" through one small adapter; a Linear sync would be another adapter later.
- Grants, schemas, schedules, watchers: the board's own web inspector covers them.

## Build choices

- **TUI first, web app later.** Keep the data layer independent of the UI so the web app can reuse it.
- **OpenTUI** (React binding) is the base (built on it): it has a real text area (Ink has none), and the old mock proved it in a Rex tab. Use the `opentui` skill for its API.
- **The screen is a Rex popup** (`cmd+j`), over any session; it is only a view, so any number can be open.
- Lessons from the Ink trial that still apply: take the board's returned change immediately instead of waiting for the feed; a claim past its lease is "ready"; hand the terminal to another program by opening `/dev/tty` for it and waiting synchronously.

## What went wrong in the old mock (avoid)

- Too much on the board at once: five columns, two review columns with groups inside one, per-repo prefixes, a filter, a "working" count and a pixel-art crew.
- The thread was two steps away, and a separate place rather than the other half of the work.
- Nothing showed an agent working inside the thread.

## Open (most important first)

1. **How a long thread is shown** (folded older turns?). Events fold their detail already; messages don't.
2. **The knowledge base:** proposed as the daily log plus decisions promoted to project threads (see The daily log). Still open: work meetings, and whether agents also keep per-repo notes (files) as they go.
3. **Hooks past the worktree's setup:** how they are written per project (board watchers, shell commands, or both).
4. What flows to and from Linear, and when.
5. Which of the proposals comes first: the keeper, to-dos, the lead, the daily log.

Settled since the first draft (2026-12-14): which pane and conversation belong to an issue (labels on its task: `rex.block`, set when the agent starts, and `resume`), live steps read from the session file and never stored, agent profiles (built as proposed), and where the screen lives (a Rex popup).

## How we work on it

- **Changes are issues on the board itself**, built by agents in `~/Dev/board-screen`, reviewed and landed through the screen; read that repo's project skill before changing it. A change to how the screen looks or behaves is recorded here, with Jacob's words and the date.
- **For something new and visual, a mockup first** is still the cheap way: made-up data, drawn as text frames so it can be checked at several sizes. The repo's frame tests then pin what was agreed.
- Check colours and spacing by eye where possible (a screenshot of the Rex tab), not only as values.
- One question at a time; propose 2-3 options with a recommendation rather than an exhaustive survey.
