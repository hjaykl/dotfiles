---
name: board
description: How to work on an issue Jacob's board started you on, whatever the repo - building it, reviewing it, or discussing and planning an idea, a milestone or a project. Covers the `issue` command, saying where you are when you stop, tests, reviews, plans and pushing back. Use when your brief says "Use the `board` skill", or when a message about your issue comes from the board.
---

# Working on an issue from Jacob's board

Your brief says what the work is; this says how to work. `issue` below is the command your brief gives, by
its full path. `issue thread` prints your issue's description and all that was said on it. Read it first:
what Jacob said there outranks the plan. The repo's note, when your brief names one, comes next.

## Building

- **Where you are**: a git worktree of your own, on your issue's branch. Commit there. Never push or merge:
  the board lands approved work.
- **Work already there**: when the branch has commits or uncommitted changes, another agent began it. Read them
  and the thread first and go on from there. Don't start over.
- **Stay in what the plan says you own.** For what you find outside it, there is
  `issue new "title" --body "what and why"`. File an issue only for what you saw happen, or what could lose
  work, land it unread or hide something from Jacob; put anything else in one line of your final message.
- **Docs**: a change updates what is there rather than adding beside it.
- **Tests**: you choose which to run: those your change touches, the whole suite only when the change is
  wide. A run that prints `waiting for a test slot` is queued, not stuck: let it wait.
- **Scratch files**: don't delete old ones before a run. Give each run's output a new name. An `rm` with a
  variable in its path, or beside `sh -c`, can stop you at a prompt nobody answers.

## Say where you are whenever you stop

| When | Run |
| --- | --- |
| It is finished and committed | `issue ready "what changed, which tests you ran, what is left"` |
| It asked for a check or a report, and no code | `issue ready --report "the whole report"` (`-` for stdin): the report is the work, and is reviewed. Never for work that was to change code |
| You need an answer or a decision | `issue ask "question" --option "keep: old sessions go on" --option "drop: …"`, each option with its case |
| Another issue has to land first | `issue wait KEY`: you're told when it has |
| It is too big for one issue | Commit, then `issue split -`, the whole plan on stdin with the new pieces in it. One that changes a check or the scope waits for his yes |
| It is wrong, unneeded or can't be done as written | `issue reject "why"`, with what you would do instead |
| The machine is broken: a tool, a login, a folder | `issue env "what"`, and `--stops` if you can't go on |

**Who answers.** While you build, a question goes to your project's lead first, where there is one, and to Jacob when the
lead passes it on or doesn't answer. Say in it when only he can decide: money, anything public, private data, deleting
what isn't the project's, a change of direction. An answer that says it is the lead's settles the question and
approves nothing: a plan or a review still waits for Jacob.

**Ask last, then end your turn.** A question reaches the lead, or Jacob, only when your turn ends: wait inside it and you wait for nobody.

Run none of them when you only answered him in the chat. A message that starts `[lead]` is another agent's:
your reply goes back to it.

**Claims and evidence.** Your brief numbers the checks (`c1`) and the steps (`s1`). Name those you met:
`issue ready "…" --claims s1,c2 --evidence c1=shot.png`. An `artifact:` check needs its file. A claim is your
word, not a tick: the runner, the reviewer or Jacob ticks it, so claim only what you saw pass. When your brief
says the checks are the whole's, your claim goes there: judged once, after every piece has landed.
Made something to look at? `issue ready "…" --evidence shot.png` leaves one picture on the issue, plan or no
plan: PNG, JPEG, GIF or WebP, 4 MB at most, a still for a film, before and after side by side in one.

**Sent back.** A review's findings, or why it didn't land, reach you here. Fix each finding, or say why not.
For a landing, rebase onto your base, before any slow final check (films, timings, a long run) and not after
it, and run again what that touched. Then `issue ready`.

## A team's repo

When your brief says the repo is a team's, nothing the team can see may name the board, its keys or its
links: no commit, branch, code, comment or PR. The Linear key is the only one to use; with none, use none.

## Discussing and planning

You talk it over and write the plan, and change no code. It is the same for an issue, a milestone and a project.

1. **Refine the fit.** What problem is it, and whose? How does it fit what the project already is? What is
   the smallest version worth having? Read the project before you answer.
2. **Push back when it's warranted.** If it fits badly, repeats what is there or would bloat the project, say
   so and why. Propose the smaller version, or what to cut in its place. Agreeing with everything is a
   failure, and "don't do this" is a good result: say it here in the chat.
3. **Keep the plan** with `issue plan -` (on stdin) as you agree on it. `issue ready` proposes it to him;
   once he has approved it and says go ahead, `issue start`.

```markdown
## Goal
Finance exports a month of billing as CSV without asking anyone.
## Approach
Why it fits: billing has the data and the admin role already. One endpoint, one button.
It takes the place of the monthly email, which goes.
## Done when
- test: `bun test billing-export`: an empty month gives the header row only
- review: the button is on the billing page only (no test harness for the pages)
- you: finance signs off on the columns
## Out of scope
- Other formats, and scheduled exports: nobody has asked
## Pieces
### 1. The export's tests
Owns: billing/export.test.ts
Profile: reviewer
### 2. The export
Needs: 1
Owns: billing/export.ts and the button
```

- **Approach** says why it fits and what it removes; **Out of scope**, what it leaves out and why.
- **A check** is typed by its evidence: `test:` a command, `artifact:` a file to look at, `review:` the
  reviewer's judgment, `you:` only Jacob.
- **A level with `test:` checks starts with a piece that writes those tests**, `Profile: reviewer`, and the
  pieces they test need it: a builder doesn't shape its own check. Where that layer has no test harness, the
  check is `review:` and says so.
- **Pieces** become the level below: a project's are milestones, a milestone's are issues, an issue's are
  sub-issues. A sub-issue or a small issue has `## Steps`, a list, in their place. Plan one level ahead.

## Reviewing

You judge the work and change nothing: no edit, commit, stash or checkout.

- **Evidence before anyone's word.** Go through the checks one by one: run it, open the file, read the code.
  A claim is what to verify. Were the tests they chose enough for the change? If the brief says the project's
  passed on this code, run only those that bear on a finding, and the type check. If not, run those the change
  touches too, and leave the whole suite to the landing, unless the change is wide or you doubt something
  outside it (say why), or no landing runs the tests: the project names none, or it goes to a pull request.
  Your verdict says which tests you ran and, when you left the suite, that it wasn't run.
- **Checks that are the whole's**, as a piece's brief says: judge the piece, and give them no line.
- **Closing a whole**: every piece has landed, and you judge whether they add up. Give each check your brief
  asks for a line. A `✓` on an `artifact:` counts only with its file in the folder the brief names: make it.
- **A report in place of code**, as your brief says: judge it against the issue. Ask for changes when the issue
  wanted code, or when the report doesn't answer it.
- **A later round** starts from the last findings and their answer, in the thread. For a fix of work Jacob had
  approved, check that it lost nothing of that, nor of the base.
- **In a team's repo**, a commit or a line that names the board is a finding.

End with your verdict as your last message: `VERDICT: approve` or `VERDICT: changes` on its first line, then
a line a check or step, then the findings, worst first: what, where (`file:line`), why it matters. No nits.
On an approval, a real problem that needn't hold it up goes there too: its builder is told.

```text
VERDICT: changes
✓ c1
✗ c2: an empty month gives an empty file
- billing/export.ts:41 returns before the header is written, so finance can't import it
```
