---
name: board-design
description: Jacob's design brief for his board screen, a TUI over Vercel Board that shows what his coding agents have in flight and what needs him, and takes him to the right place (the agent's chat in Rex, the PR, Linear, the diff in Hunk). v2, "the board as a layer", as decided on 2026-12-18. The principle and the north star, the four states, the views and keys, the model, reviews and landing, what was dropped and why, his preferences, and what is open. Read it before designing, mocking up, reviewing or building any part of that screen or its data model, and whenever he talks about "the board", "the board TUI/screen", its Home, kanban, timeline, states, keys, milestones, mockups or Linear picker. Not for putting a repo or project on the board, or filing something there from a repo that isn't on it (`board-setup`). Use with the tui-design skill (craft) and the opentui skill (framework); where they disagree with this brief, this brief wins.
---

# The board screen: design brief

Jacob runs several coding agents at once (Claude Code and pi, each in a Rex tab). He wants one screen that shows the work in flight and what needs him, so he never has to ask an agent "what's in flight?". This brief is the source of truth for what that screen should be. Update it when he decides something, and date the change.

**The principle (Jacob, 2026-12-18).** "The board should be a layer to help me, and my lead agents coordinate - it doesn't need to do everything, but it should support the ways that I work and help me keep on top of everything in flight." So it has three jobs, and every screen, key, state and setting is held against them:

1. **Show what's in flight**, across projects and machines, readable in seconds.
2. **Show what needs him**: real decisions and real problems only.
3. **Get him, or a lead agent, to the right place**: the agent's own chat in a Rex tab, the PR on GitHub, the issue in Linear, the diff in Hunk. It links those tools. It doesn't rebuild them.

**The north star (Jacob, 2026-12-15).** "An end to end product factory, that enables me to create world class products as a 1-man organisation - which gives me exactly the right level of visibility of what's going on to be able to comprehend it and make decisions", going "through the full process of discovery, research, design, planning, implementation, qa, release etc." The board is his own tool and IP, growing with him beyond any one job. "The day job is a testing ground that it works": the work laptop's board proves each stage on real products, and work code and data never come back into the tool.

The principle narrows how the board serves the north star: the factory is the board plus the tools it links, and the board is the layer that says where each piece of work stands. A stage of the factory doesn't need a screen of its own. Judge every feature by three questions: does it move a stage forward without him, does it show him exactly enough to understand and decide, and could a tool he already has do it, with the board only linking there? Today implementation, review and landing are covered, and planning partly; v2's discussions (`d` on an idea) are the first step into discovery, research and design. QA and release are still to come.

## Where it stands (2026-12-20)

The screen and its runner are `~/Dev/board-screen`. Its `README.md` and `docs/` say how it works today, its project skill (`.agents/skills/board-screen/SKILL.md`) how to change it, and `docs/proposals/v2.md` is the whole of v2: every sketch at three widths, the states table, the plan and its reasons. Jacob took all six of its decisions as recommended on 2026-12-18. This brief is what must hold; where the plan has more detail, read it there.

| | |
|---|---|
| **v1.1** | Built and in daily use: what `cmd+j` opens. A thread with a message field, five columns, folds, `g` chords. It gets fixes only. **Don't design for it, or copy from it without checking here.** |
| **The engine** (git, worktrees, review, landing, pull requests, Linear, the runner, test slots) | Built. v2 keeps it, and the labels on the board, and changes how they are shown. |
| **v2's screen** (stage 1) | Being built under `v2/`, opened with `board-screen --v2` over v1's runner. It becomes what `cmd+j` opens at v1.2.0, once he has used it for three days without opening the old one. |
| **v2's loop** (stage 2), **its flows** (stage 3: the Linear picker, adoption, discussion, the `issue` command) | Decided, not built. The loop moves onto the Rex dispatcher (the `dispatch` skill). |
| **The switch** (stage 4, v2.0.0) | After two weeks of using it at work, and Jacob's go: v1's screen and loop are deleted by a script. |

Below, everything is **decided** unless it says **proposed** (an idea, not agreed) or **open**.

## Who it is for: Jacob's rules

1. **Little at once.** He has ADHD and dislikes dense screens. Simple first, detail one step in. **A card shows a title, an ID and at most one mark, with no exception** (v1's dim `✓ you` beside a mark is gone: a standing approval is a line in the timeline). This overrides the opentui skill's "information-dense" default.
2. **Overview, and quick switching.** Moving between "see everything" and "this one issue" must be instant, and back again without losing his place, also when the screen was closed in between.
3. **All talking is in the agent's own chat.** The board has no composer. `enter` takes him there, one Rex key brings him back.
4. **A false all-clear is worse than a false alarm, and both are faults.** A row in Needs you is a real decision or a real problem; nothing that needs him is ever missing from it.
5. **The board fixes what it can before it asks.** "Stuck" is shown only after it has tried, with the reason in plain words.
6. **Few keys, single ones.** `j k h l`, `/`, `?`, `g G` as in vim; no chords, no folds, no modes. What is used once a week is a line in a menu, not a key.
7. **Selected items get a tinted background** (and `▌`, so it reads without colour), not a tick.
8. **Animation must mean something.** The spinner says an agent is working. Two earlier animations were removed because they read as "music playing".
9. **Start simple, iterate, and let the counts decide.** He brainstorms widely; build the smallest version that answers the question at hand. What isn't used is the next cut.

## The shape

**Talking happens in the agent's chat (2026-12-18).** This reverses the decision of 2026-12-14 that the TUI is the one place he messages agents. Agents run their full interactive TUI in their own Rex tabs, and that is where he answers, steers and discusses. The board shows that an agent is working (a spinner on its row); its steps are in its tab, one `enter` away. He accepts that every harness looks different there. **Accepted cost:** a web app later can't send him to a Rex tab; it can link to a PR and to Linear.

- **Going:** `enter` saves where he is, focuses the issue's pane (its session and tab come with it). The screen stays open in its tab; in a popup it closes. A closed agent is brought back first (`bringing opus back…` on the row), or the row says why it couldn't be. With no agent to go to, `enter` opens the timeline.
- **Coming back:** `cmd+j`, from anywhere, goes to the board's tab (one per computer, in its session `board`), as he left it; pressed there, it goes back to the tab he came from (the dotfiles' `.config/rex/board_tab.lua`). The screen isn't told which pane he was in. `cmd+l` goes to the coordinator.
- **It is a tab, and only a view:** it lives on until `q` ends it, and then the next `cmd+j` starts a new one. Any number can be open.

`tui-design` asks that a list's `enter` open the thing selected. Here it leaves the board for the agent's tab, by his decision; the hint line says so on every row.

## The states

Four, in his terms, and a fifth where pull requests are on. They are a projection: one pure function (`v2/state.ts`) reads an issue's labels and says its state, its mark and its need. The engine keeps its detail underneath, no label is renamed, and nothing else on the screen decides what state an issue is in.

| Shown | Means | Mark |
|---|---|---|
| **Ideas** | Not being built, discussed or not. Nothing here starts, hands off or lands by itself | none, `⠹ discussing` while its agent works, `◇ discussing` once it is idle |
| **With agents** | An agent has it, or it waits its turn for one. Not his move | `⠹ opus`, `⠹ reviewing`, `⠹ landing`, `◌ WEB-15` (waits on it), `◌ queued` |
| **Needs you** | His move, and only his | `● asks`, `● review`, `● PR #212`, `● stuck` |
| **In Review** | Its PR is with his teammates. Only when some repo has `prs: on` | `◇ PR #208` |
| **Done** | Finished, and where the code is | `✓ merged #212`, `✓ on main`, `✓ on main, not pushed`, `✓ parked 2d` |

Canceled is out of sight. (Decided 2026-12-21: Ideas leaves the board for Planned; see "Plans".)

**Five marks, each a shape and a word**, so it reads without colour: `⠹` working, `◌` waiting, `●` his, `◇` quiet or with someone else, `✓` done. The word carries the detail; don't add a shape. The reviewer's verdict, a standing approval and the kinds of stuck are not marks.

**A working mark's colour is the kind of work, not the agent (decided 2026-12-22).** Green changes code: building (`⠹ opus`), landing, and any other working mark. Lilac only reads and talks: `⠹ reviewing`, `⠹ discussing`. Yellow stays his and red a problem. Two colours, fixed in the theme: no colour per agent or profile (the mark already names it), no setting, no legend, and no blue, which is too close to the selection's. A discussion has the spinner only while its agent works, and is a dim `◇ discussing` once it has answered (it was always `◇` before); it stays in Ideas (or Planned) either way.

**A need is one of five**, ranked in this order, oldest first within each, and its row says which in words:

| Need | For example |
|---|---|
| A question | `opus asks: keep the old cookie for one release?`, `opus waits at a prompt: trust this folder`, `opus stopped: <its last line>` |
| A problem | `stuck: its setup failed twice (npm ci: ENOSPC)`; board-wide ones too (`the runner stopped`, `gh isn't logged in`) |
| A review | `review · 3 files +84 −12 · reviewer approved` |
| A decision | `PR #212 is a draft · a marks it ready`, `PR #212: 2 comments · a go`, `Linear says canceled · x cancels it here` |
| His own | `yours: ask Sam for the staging key`: an issue assigned to him |

**Never a need:** an agent waiting on another issue, or still working and asking nothing; a review waiting for room; a message not yet delivered; a leftover worktree; a PR with his teammates; a parked issue.

**Agents say where they are.** `issue ready` (finished), `issue ask` (needs his decision), `issue wait KEY` (needs another issue to land). The runner stops guessing from the last reply. A turn that ends with none of them gets one nudge, then shows as a question.

**Self-healing.** The runner does the obvious fix first: starts what should be running, brings a dead agent back, tells one that what it waited on has landed, sends a failed landing back to the worker. Two tries is the limit everywhere, each written in the timeline and counted, since each costs tokens. Where the board can't help (a permission prompt, a login) it says so at once. `docs/proposals/v2.md`, "Self-healing", has every row.

## The views

Four views and one picker, with the sketches in `docs/proposals/v2.md` ("The screens") at 120 columns, 80×24 and 60. It opens at Home the first time, and after that where he left it: the view, the project, the selected issue, the search.

- **Home: Needs you, then In flight.** One line for each need, then one line for each thing in flight under its project's heading (`web · Checkout v2 4/9`: its current milestone and progress). A project with nothing in flight has no heading, and there are no project summaries. Needs you is never cut; In flight shows what fits and `+4 more`. The top line has the counts, the month's spend when there is a budget, and the runner; a board-wide problem replaces it and dims the rows as they last were. Empty says `Nothing needs you.` under its heading, so the section never jumps away. No borders, and no `●` on the rows, since the heading says it.
- **The board**, one `tab` from Home and secondary to it. The shown states as fixed columns, for one project or all (`p`). Nothing about the columns is configured and no key moves a card sideways: a card moves because something happened. Where it's narrower Done folds to one line; under 70 columns it is one list, Needs you first. No filter row and no PRs tab: project and search are the two filters, and In Review is a column.
- **An issue's timeline**, `space` on any row. Its title, state and links, its description, then events, one line each, newest last, each opening to its text (findings, a question, a log's end). It opens at the end, with the event his need is about open. No composer. What an old v1 thread holds is read as events; a run of plain messages is one line (`4 messages · you 2, claude 2`).
- **Help**, `?`: the keys that work where he is, for the row he is on, at most 16 rows. `?` again shows all.
- **The Linear picker**, `I` (see Bringing work in).

**Sub-issues are flat:** each is a card in its own state's column, with its parent's name dimmed before the title when there's room. A parent is a card whose mark is its progress (`2/5`). No folds.

## The keys

At most 26 rows in all, about ten of them everywhere. The bottom line shows the ones that matter for the selected row.

| Key | Does |
|---|---|
| `j k`, `g G` | move; first, last |
| `enter` | to its agent's chat |
| `space` | its timeline, and back |
| `tab` | Home ⇄ the board |
| `/` `c` `I` `?` | search every project, capture an idea, bring in from Linear, help |
| `esc` `q` | back; `q` at the top closes |
| `a` | **yes, go on**, whatever that is now: approve a review, mark a draft PR ready, go on PR feedback, open a parked issue's PR |
| `r` | ask for changes: recorded, and he is taken to its agent's chat to say what. Nothing is pasted for him |
| `v` | its diff in Hunk. His notes there go to the worker and count as asking for changes |
| `o` | its PR in the browser, else its Linear issue |
| `s` `d` | on an idea: start building it, discuss it |
| `x` | cancel it (asks first) |
| `m` | more: back to Ideas, milestone, what it waits on, another agent profile, ask the reviewer again, restart its agent, edit title and description in `$EDITOR`, make it mine |
| `y` | copy its key and title |
| `h l`, `p` | on the board: column, project |
| `h l`, `[ ]` | in a timeline: close or open an event; previous or next issue |

- **`a` and `r` are keys, never inferred** from what he writes.
- **`v` is the diff, not `d`:** one key meaning "discuss" on an idea and "diff" on work would start an agent when he wanted to look.
- **A new key has to take one out.** A line in `m` that is used daily earns a key. The limit is held by a test in board-screen, as are the settings (20) and the docs (600 lines).

## Flows

**Bringing work in.** Three ways, all one step:
- **From Linear** (`I`): a list of his issues, the cycle's, or a search; `space` chooses, `enter` brings in. One with no branch is an idea; one with a branch or a PR is adopted.
- **Capture** (`c`, or `issue new`): a title, optionally a line more. It lands in Ideas, in the project on screen.
- **Adopt** work already in flight (`issue adopt <branch | #pr | path>`, `--scan <repo>` for a whole repo): the board links what exists, makes the worktree from that branch and not from main, and asks one thing, who continues: an agent, told it is continuing, or him (`◇ yours`), so the board shows his own hand work too. It never commits for him, and asks before touching a checkout with uncommitted changes.

**Discuss, then build.** `d` on an idea starts a discussion agent in its own tab and takes him there; the card stays in Ideas (`⠹ discussing`, `◇` once the agent is idle). They talk in its chat, and the agent keeps the issue's description current (problem, approach, done when, open questions). It never changes code. Building starts when he says "go ahead" there (the agent runs `issue start` and carries on in the same conversation), or with `s`, or when a lead runs `issue start`. Discussion agents have a cap of their own (2), so a go-ahead never waits for room.

**Starting is one act.** `s` gives an idea to the default builder, and it starts when it may: nothing it waits on is open, and there is room. v1's gap between assigned and started is gone.

**Keeping on top.** `cmd+j`, Needs you from the top down, then a glance at In flight. A question: `enter`, answer, `cmd+j`. A review: `v` or `space`, then `a` or `r`. A problem: the reason is on the row, and `enter` goes where it can be fixed.

**A lead agent does the same from a shell.** A lead is an agent he runs and talks to in its own tab, not a part of the board. `issue` gives it what the screen shows (`issue list --needs-you`, `issue show`, `issue where`) and the same actions as the keys.

## Plans (decided 2026-12-21, not built)

Jacob decided these after trying `board-screen --v2` on 2026-12-21. They change the states, the board view and how work is handed off. Where this section disagrees with the rest of this brief, this section wins. The design note is board-screen's `docs/proposals/plans.md` (DEV-19211).

1. **Ideas leaves the board.** Its columns become **Planned** · With agents · Needs you · (In Review) · Done. Ideas is its own list view, like the old backlog (search, grouped by project). Why: 66 ideas made the board overwhelming.
2. **A plan is a data type attached to an issue**: goal, approach, "Done when" checks, out of scope, and optional pieces (title, what it owns, what it needs first, profile). An issue with an approved plan is Planned; without one it is an idea.
3. **The plan forms the brief** handed to the agent (the board's preamble, the plan, links), and the reviewer checks the work against "Done when".
4. **Pieces become sub-issues** when the plan is approved, with their needs from the plan. Each sub-issue's brief is the parent's plan plus its piece. Nobody types dependencies by hand.
5. **A checklist inside an issue with a plan.** A piece ticks when its sub-issue lands, showing its live state until then with the usual marks. A "Done when" check ticks on the reviewer's verdict or on his tick; an agent's own report shows as a claim, not a tick. A check only he can do stays open until he ticks it. The card shows the count (`3/5`). The agent's own step-by-step to-do list is left out.
6. **All pieces landed but a check still open: Needs you**, with the row saying which check.
7. **Linear stays import only**, at work and at home: Linear's Backlog maps to Ideas, Todo to Planned, its sub-issues to pieces. No automatic trigger from Linear for now; starting stays on the board.
8. **Milestones are first-class, and plans attach at every level**: project (the idea: a feature, a new app) → milestone → issue → sub-issue, Linear's own hierarchy. One plan type throughout; a level's pieces become the level below when its plan is approved (a project's are milestones, a milestone's issues, an issue's sub-issues or steps). Granularity stops at sub-issues: a sub-issue's pieces are steps only, ticked by the agent as claims and confirmed by the reviewer. The checklist and the Needs you rule hold at every level.

Decided by the lead on 2026-12-21, on Jacob's word ("use your judgement on the open questions, you shouldn't need my input"); board-screen's `docs/proposals/plans.md` has the detail (DEV-19359):

9. **Plans are kept on the board**, a reply per version, so the timeline is the history. Not in the description (Linear's) or the repo (the team's).
10. **Who approves is one role per repo, in place of `review`**: collaborator, consultant (the default), approver, observer, heaviest first. An agent review is always kept. A v1 config's `review.you: off` (his own repos today) reads as approver, so he still approves project and milestone plans.
11. **Plan one level ahead**: milestones as titles up front; a milestone's issues get planned while the one before still has a piece left, so its lessons reach the plan.
12. **Planned's order and skipping levels are as v2 has them**; no key moves a card.
13. **A plan he changes after pieces start is a new version, approved like the first**, applied without stopping anyone. An agent's change is a split.
14. **`tab` cycles Home → the board → Ideas**, with no key row of its own.
15. **A `test:` check's test is written first by a piece with the reviewer's profile** (another model family), so the builder can't shape its own check.
16. **A discussion produces the draft**: the agent keeps the plan with `issue plan -`, its `issue ready` proposes it, and `a` approves it.

## The model: close to Linear

The board is his personal workspace, not a copy of Linear: the structure maps cleanly, but levels can differ (a Linear issue may be a project here).

| Linear | Here | On Vercel Board |
|---|---|---|
| Workspace | Workspace | A board: a local one on the work laptop, a shared one for personal work |
| Team | Team | A channel. Access is set per channel |
| Project | Project | A label `project=<slug>` on issues, plus one thread labelled `kind=project` for its name and description (labels, not channels, because a thread can never change channel and a label can) |
| Project milestone | Milestone | A reply in the project's thread labelled `kind=milestone` (name, done-when, order, optional target date), and `milestone=<slug>` on its issues |
| Issue | Issue | A task in its team's channel |
| Sub-issue | Sub-issue | A task labelled `parent=<id>` |
| Blocked by | Waits on | The task's `needs` |
| Status | State | Labels, read as the four states |
| Assignee | Jacob, or an agent profile | A label |
| Activity | Timeline | Replies, each with a `kind` |

Words: **issue** (not ticket), **repo** (where the code is) is separate from **project** (what the work is for). "Feature" is not a level: big is a project, small is an issue with sub-issues. On screen a shown state goes by its name in the table above (Ideas, With agents), never by v1's columns (Backlog, Todo, In Progress).

- **Every level is optional.** An issue needs no project, milestone or sub-issues.
- **The board has its own numbers**; an issue may point at a Linear one.
- **Agents get the smallest unit:** a sub-issue, or an issue with none.
- **The board is the state.** What the runner must remember is a label or a reply there, not a file, so it can be stopped at any moment and nothing is posted twice. v2 writes nothing v1.1 can't ignore, so either can read the other's board.
- **Waiting on issues:** an issue starts when all it waits on has landed, and an agent already at work is told when it has. A canceled one never lands, so it frees nothing by itself.
- **A thing only he can do is an issue assigned to him.** It is last in Needs you, and an agent that needs it uses `issue wait`. One kind of thing on the board, not two.
- **What an agent files out of scope is an idea** (`issue new`): agents propose, he commits.

### Milestones (decided 2026-12-15, built; how they show changed on 2026-12-18)

Jacob: "some sort of milestone feature - similar to linear where we can batch tickets behind goals". Close to Linear's project milestones. Why it matters: nothing said which issues serve a goal ("where are we with the laptop build?" took a dozen commands to answer), and the runner started the oldest ready issue, not the one his current goal needed.

- **A milestone is a goal inside a project:** a name, a "done when" line, an order among the project's milestones, and optionally a target date (shown, nothing enforced). An issue belongs to at most one.
- **Progress is counted from the issues** (done of all, canceled left out), never written. A milestone is finished when all its issues are Done, his own included (e.g. "try the setup on the laptop").
- **On the screen** it is on the project's heading, on Home and on the board: the current one, the first not finished, and its progress (`Checkout v2 4/9`). An issue's is set from the `m` menu. There is no milestone filter and no list of them in a project's view; `issue milestone list` has them all.
- **The start order:** among issues ready to start, those in the project's current milestone go first, then the others oldest first. This is how his priorities become the board's order without him moving issues around.
- **What agents file doesn't inherit it**, or a milestone would never finish. Jacob, or a lead at his word, pulls one in.
- **Not the same as sub-issues or waiting:** sub-issues are one piece of work, landed together. Waiting says "can't start yet". A milestone says "these independent issues add up to a goal, and the goal comes first".
- **Linear's project milestones map onto these** when an issue is imported.
- **Later, not now:** goals across projects (Linear's initiatives), time boxes (Linear's cycles, which fit a team's rhythm more than agents working around the clock), anything a target date would enforce.

## Agents

- **What an issue is given to is a named profile** in the config: a harness, a model and an effort. Three roles have defaults: `builder` (`s`), `reviewer`, `discusser` (`d`). The reviewer is best a different model from the builder, for a real second opinion.
- **Each issue has its own branch and worktree**, and its agent a Rex tab of its own, started in the background by the runner.
- **Its conversation can be resumed**, so a stopped agent is brought back with its context, else a fresh one starts from the description and the timeline. Changing the harness means a fresh agent.
- **Short briefs, a skill instead:** at most eight lines for the issue, and the `board` skill (not built) for how to work with the board. A note per repo, at most 40 lines, is kept beside the config.
- **Agents choose which tests to run**, and say which in `issue ready`; the reviewer judges the choice. Test runs queue for the machine's slots by themselves.
- **Nothing of the board reaches a team's repo:** no board name or key in a commit, branch, PR or comment, no file of its own. The Linear key is the only one.
- **The runner is up whenever Rex is**, screen open or not: a background tab in the Rex session `board`, under a supervisor. When it is down, that is a row in Needs you, and `enter` restarts it.

## Reviews and landing

The engine is built (board-screen's `docs/review.md` has every rule); v2 changes where it shows.

- **Finishing is said on purpose:** `issue ready "what changed"`. A turn that ends without it is only a turn.
- **An agent reviews first**, with a fresh context: findings only, it never edits. They go back to the worker by themselves, for up to `review.rounds` reviews (4); then it comes to him. All of that is With agents, not his move.
- **Then he does:** the size of the diff and the verdict on the row, `v` for the diff, `space` for the summary and findings.
- **Approving lands it (2026-12-14):** rebased onto main, fast-forwarded, no merge commit, pushed if the repo says so. A conflict or a failed gate goes back to the same agent with the error.
- **His approval stands through the fix (Jacob, 2026-12-15):** "my approval should stand after conflicts, I don't want to reapprove each time. If the agent review passes after conflict resolution then it should merge." Always, in v2: the each-time setting goes.
- **With `prs: on`, approving opens a pull request**, never main: a draft, which his second `a` marks ready; the agent fixes failing checks and conflicts; teammates' comments come to him for a go. `pr.open: manual` parks it instead: Done, its branch kept, until he opens its PR.
- **Who reviews is set per repo** (`review: agent+you | you | agent | none`), no longer by labels on a project's root. (Jacob: "some projects can be default off and merge things without my review".) From the plans work, this becomes one `role` per repo (decision 10 under Plans); not built yet.

## Settings and counts

- **Two layers, twenty settings:** the board's config, and a repo's entry in it. Nothing is set on a project, in a label or in a file in the repo. Everything else is a fixed default. A new setting has to take one out.
- **Usage counts** (each key by view, each command, each heal, each manual intervention) stay on the machine, never hold an issue's key or title, and show nowhere on the screen. `issue counts` prints them, what is never used last: that list is the next cut.

## Dropped, and why

Don't bring these back without asking him.

| Gone | Why |
|---|---|
| **The message field, live steps in the thread, the stacked split** (decided 2026-12-14, reversed 2026-12-18) | There were nine places to write to an agent; now there is one, its own chat. The board links tools and doesn't rebuild them. |
| **The keeper, the lead as a part of the board, suggestions, Next, the morning brief** (2026-12-18) | The board shows what is true; judgment is for him and for the lead agents he runs, who read it with `issue`. |
| **To-dos as their own kind** (2026-12-18) | An issue assigned to him does it. |
| **The daily log** (2026-12-18) | Not the board's job. If he wants to jot notes, it is a small script in the dotfiles. |
| **Folds, the PRs tab, the filter row** (2026-12-18) | Flat sub-issues, the In Review column, and project and search do it. The counts will say if one is missed. |
| **`g` chords, `< >`, a key per rare action** (2026-12-18) | 89 rows of help over five screens. |
| **Stages and tests set on a project's root** (2026-12-18) | Three layers of settings, and a function to say which one wins. |
| **Borrowing agents' panes into the board's tab** (2026-12-14) | It worked, but needed hidden rules about layout, placeholders and focus. Jacob: "it might be overcomplicating juggling this many panes". |

From the first mock: too much on the board at once (review columns with groups inside, per-repo prefixes, a working count, a pixel-art crew).

## Not part of the screen

- **Board hosting** is separate: the screen talks to "a board" through one small adapter. Grants, schemas and schedules are the board's own web inspector's.
- **Scheduled jobs and one-off background agents** are the `dispatch` skill's.
- **Writing to Linear:** the board reads it and writes nothing. The team's Linear follows the PR through Linear's own GitHub integration.

## Build choices

- **TUI first.** OpenTUI (React binding); use the `opentui` skill for its API. Keep what decides (states, timeline, keys) pure and apart from what draws, so a web app could reuse it.
- **v2 is a new tree in the same repo** (`v2/`), importing the engine where it is. v1's screen and loop are deleted behind it, never reshaped.
- **Every view works at 120 columns, 80×24 and 60, and with `NO_COLOR`.** Under 40 columns or 10 rows it says it's too small.

## Open (most important first)

1. **What v2's first two weeks at work say.** Measured: manual interventions a day, needs that were false or missed, keys and menu lines never used, whether the board view and the timeline earn their place. Candidates for the next cut are decided by those numbers, not now.
2. **The loop on the dispatcher:** which parts of stage 2 the dispatcher already does. The two plans are reconciled when stage 2 is split into issues.
3. **The factory's later stages,** QA and release: what the board shows of them, and which tools it links.
4. **More than one machine:** one runner on one board for now. Later, In flight names the machine after the agent (`opus · mini · 12m`).
5. **A web app:** what it is for, now that talking is in Rex.

## How we work on it

- **Changes are issues on the board itself**, built by agents in `~/Dev/board-screen`, reviewed and landed through the board; read that repo's project skill before changing it. A change to how the screen looks or behaves is recorded here, with Jacob's words and the date.
- **For something new and visual, a mockup first** is the cheap way: made-up data, drawn as text frames so it can be checked at several sizes. The repo's frame tests then pin what was agreed.
- **Check colours and spacing by eye** where possible (a screenshot of the Rex tab), not only as values.
- **One question at a time;** propose 2-3 options with a recommendation rather than an exhaustive survey.
- **This file is public** (the dotfiles are): no work content. Sketches use made-up projects, issues and people.
