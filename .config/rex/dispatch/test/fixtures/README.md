# Fixtures

Cases with the answers they must give. Everything here but `raw/` and `jobs/` is written by
`node contracts/tools/build.mjs` from `raw/` and the reference code in `tools/`; never edit a
generated file. `node contracts/tools/check.mjs` proves the lot agrees with the schemas and with
itself (`npm run contracts` does both).

## `raw/`: what was recorded

From tests on the mini on 2026-12-18 (Claude Code 2.1.353, pi 0.79.10, Rex 0.1.0-preview.25, Haiku
in scratch folders). Local paths were shortened (`/tmp/probe`, `/Users/me`); nothing else changed.

| File | Is |
| --- | --- |
| `claude-hooks.jsonl` | 34 hook calls, in order: `{ t, run, block, in }`, `in` being exactly what Claude Code gave the hook. Four sessions: `cc1` (one word), `cc2` (read-only, a refused write), `cc3` (a permission prompt, Escape, two messages in one stretch, `/exit`; then `cc3r` the resume, `cc3e` a model that does not exist) |
| `pi-events.jsonl` | 12 pi events as a probe extension saw them: one session, three turns, the third from a message typed mid-turn, Ctrl+D |
| `rex-events.jsonl` | 50 of Rex's status and resume records for the same four panes |

## `runs/<name>/`: a journal and what it must give

| File | Is |
| --- | --- |
| `journal.jsonl` | The run's journal |
| `snapshot.json` | What folding it must give, `_` included, with `upto` the journal's size in bytes |
| `due.json` | A list of `{ after, now, lines, ops, next }`: with the first `after` lines folded, `due(snapshot, now)` must answer exactly these lines and ops, and `next` (epoch seconds; compare to the millisecond) |
| `result.json` | For a run that ended: `result(snapshot)` |
| `about.md` | What the case shows, and which lines were recorded and which made |

`runs/index.json` lists them. Those whose name starts `claude-`, `pi-`, `rex-` or `race-` are built
from the recording: the harness and Rex lines are the recorded events as the reporters must write
them, at their recorded times; the action and listening-script lines around them are made, because
the recorded sessions were started by hand. The rest are made whole, one rule each.

A reducer passes when, for every fixture: folding the journal line by line gives `snapshot.json`;
folding from any saved snapshot and carrying on gives the same; every `due.json` case answers as
written; `result.json` matches.

## `reporters/`: what a reporter must write

`claude.json`: for each recorded hook call, `{ env, stdin, lines, files }`: given that JSON on
standard input, the hook script must append exactly `lines` (compare everything but `t`, `run`,
`src`) and write `files` (name → content) in the run's folder. An empty `lines` means it must
write nothing. `pi.json`: the same for pi, `event` being the facts the extension has in hand
(the probe's digest, not pi's raw event object).

## `rex/`: what the listening script must write for what Rex says

One file per recorded pane: `steps`, in order, each `{ event, line }`. Starting from a run that
has just `started`, `from_rex(snapshot, event)` must give `line` (or nothing, for `null`), and a
line that is given is folded before the next step.

## `text-vectors.json`

`{ text, norm, hash, bytes, preview }` for the text rules in `files.md`. Every writer's `hash`
and `preview` must match these to the character.

## `jobs/`: job files and what the loader makes of them (hand-written)

`ctx.json` is the world the loader is told about. `repo/jobs/<name>.yaml` are job files and
`<name>.expect.json` is `{ normal, problems }`: the `Job` it must give (or `null`), and the
problems by `level`, `path`, `code` (in any order; the message is not compared). A `.md` beside a
job is its prompt; `no-prompt` has none on purpose.

## `schedule/`

| File | Is |
| --- | --- |
| `every.json` | `every` and `at` → `cron`, or the problem's `code` |
| `last-due.json`, `next-due.json` | `lastDue` and `nextDue` answers, including both clock-change days of 2027 in London |
| `tick-cases.json` | `decide(job, state, now, running)` → `expect` (job.md, "What it decides for one scheduled job") |
