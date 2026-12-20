---
name: dispatch
description: Set up and look after jobs that a coding agent (Claude Code, pi) runs by itself on a schedule, and run one agent in the background and collect its answer, with the `dispatch` command. Use for "every morning", "nightly", "every hour", "on a schedule", "cron", "set up a job", "what's scheduled", "pause that job", "why did the job fail", "what did last night's run say", "run this in the background and give me the answer". Not for "ask another agent to…", "delegate…" or "do these in parallel" in a session Jacob is watching, which is the `lead` skill.
---

# Dispatch: scheduled jobs and background runs

- A **run** is one agent started on one prompt in a Rex tab of its own. It has an id like `1219-0930-k3x9`, ends in a state (`done`, `failed`, `stopped`, `gone`), and leaves an answer you can read.
- A **job** is a saved prompt plus when, where and how to run it. Each time it is due, it starts a run. A job can be scheduled or run by hand. Starting one on an event (a webhook, a new PR) isn't built yet.
- Jobs are files in a git repo, the jobs repo (`~/Dev/jobs` unless this machine's settings say otherwise). The commands below check, write and commit them. Use the commands rather than editing the files. Nothing is pushed.
- A **profile** is a named choice of agent, model and effort. **Access** is what a run may do: `read-only`, `write` or `write+push`.

**Nothing alerts Jacob when a job fails or finds a problem.** He sees it only if he looks: `dispatch status`, `dispatch job log <name>`, or the tab, which stays open after a failure. If he asked to be told about something, set the job up and say this plainly.

## Set up a job

Worked example: "check my containers every morning at 9".

**1. Write the prompt** to a file (see the next section), here `/tmp/container-check.md`:

```markdown
Check that every Docker container on this machine is healthy. Only look; change nothing.

Run `docker ps -a`, by itself, with no pipes.

Fine: every container is up, and none is marked unhealthy. Say how many there are.
A problem: any container is stopped, restarting or unhealthy, or Docker doesn't answer.
Name each one and its status.
```

**2. Choose how it runs.**

| Choice | Rule |
|---|---|
| `--cwd` | A folder that exists, inside one of those listed in `~/.config/agents/trusted-roots`, and never `~` itself. Otherwise the run is refused when it starts, and `job check` doesn't catch that. For a job about the whole machine, use any trusted folder. |
| `--access` | The least that does the work. `read-only` (the default) for anything that looks and reports. `write` only if it must change files. `write+push` only when Jacob has said so. |
| `--allow` | A read-only run can read files and run a few plain reading commands (`ls`, `cat`, `grep`, `git log`). Every other command it needs must be listed, one `--allow` each, as narrow as works: `"docker ps *"`, not `"docker *"`. |
| `--profile` | See `dispatch profile list`. A simple check needs only a cheap, small model, if there is a profile for one. Left out, the default profile is used. pi can only run `read-only` jobs. |
| When | `--every 15m`, `--every 2h`, `--every 1d --at 09:00`, `--every 1w --at "mon 09:00"`, or cron: `--schedule "0 9 * * 1-5"`. With none of these it runs only by hand. Times are in the jobs repo's time zone (`dispatch job show` names it). |

Also there when needed: `--timeout 20m` (default 30m), `--budget 1` (dollars; default none), `--overlap skip|queue|merge|allow` (when the last run is still going; default for a scheduled job: skip).

**3. Make it, check it, and run it once to prove it:**

```sh
dispatch job new container-check --every 1d --at 09:00 --cwd ~/lab \
  --description "Every container is up and healthy" \
  --allow "docker ps *" --prompt-file /tmp/container-check.md
dispatch job check container-check
dispatch job run container-check --wait
```

`job new` commits the job, or writes nothing and lists every mistake with its fix. `job run --wait` takes as long as the agent does (minutes), so run it as a background shell command if you can. It prints how the run ended, and the run's id.

**4. Read the answer**, don't just trust the exit code. Did it look at the right thing, and was any command refused?

```sh
dispatch run <id> result --answer
```

| `job run --wait` | Means |
|---|---|
| exit 0, `done` | It ran and reported that all is fine. |
| exit 5, `failed (reported)` | **The job works.** The agent ran and reported a problem, and its line says which. |
| exit 5, anything else | The run itself went wrong: see "When it misbehaves". |

Correct a job with `dispatch job edit <name>` and the same flags as `new`, giving only what changes (`--allow` replaces the whole list), then run it again.

**5. Tell Jacob**, in a few lines:
- the job's name, and when it next runs (`job new` prints it)
- the access and allowed commands you chose, and why
- the profile
- what the trial run said
- that nothing alerts him, and where to look (above)
- how to pause it: `dispatch job pause <name>`

## Writing a job's prompt

The agent that gets it starts from nothing: it hasn't seen this conversation, and nobody is there to answer a question.
- **Use plain instructions any agent can follow.** No slash commands, and no names of one agent's own tools ("the Read tool"). Shell commands are fine. Ask for them one at a time without pipes, because a read-only run refuses anything that isn't on its list.
- **Say what "fine" and "a problem" look like for this job**, with the numbers: "over 85% full", not "nearly full". The agent's verdict is the job's result.
- **Say what to report**: which names, counts or figures.
- **One job, one question.** The job finds work; it doesn't do it.
- **Leave out how to report.** Every job's prompt automatically gets a closing note: finish by running `dispatch done --ok "<one line>"` or `dispatch done --problem "<one line>"`, and file any work found with `issue new` (where that command exists; elsewhere, name it in the summary) instead of doing it.
- **No secrets**, in the prompt or anywhere else in a job. They are committed to git.

## Look at and change jobs

```sh
dispatch job list                           # every job: schedule, next run, how the last one ended
dispatch job show <name>                    # its settings, prompt and next runs
dispatch job next --hours 24                # what will run, and when
dispatch job log <name>                     # its finished runs, with run ids (a new one takes about a minute to appear)
dispatch job edit <name> --at 08:00         # change only what you give
dispatch job pause <name> --until <YYYY-MM-DD>   # without --until: until resumed
dispatch job resume <name>
dispatch job rm <name> --yes
dispatch spend --by job --since 30d         # what they cost
```

`dispatch job <command> --help` has every flag.

## One run in the background

For a single question with no schedule:

```sh
id=$(dispatch run start --cwd ~/lab --allow "docker ps *" --quiet \
  --prompt "Which containers are unhealthy, and why? Only look.")
dispatch run $id wait --timeout 30m         # run this one as a background shell command if you can
dispatch run $id result --answer            # the agent's whole answer, and nothing else
```

The access, `--allow`, `--profile` and `--cwd` rules are the same as for a job. Here there is no closing note and no "problem" verdict: `done` means it finished, and the answer says what it found.

```sh
dispatch runs --since 1d                    # recent runs
dispatch run <id> status                    # what it is doing now
dispatch run <id> stop --reason "<why>"
dispatch run <id> resume --text "<text>"    # ask more, after it has exited
dispatch run <id> wait --turn               # then wait for that answer
```

`dispatch run <id> open` moves Jacob's view to the tab. Only use it when he asks.

## Exit codes and JSON

`0` done · `1` failed · `2` the command or a file is wrong (every problem is listed) · `3` no such run, job or profile · `4` the wait timed out and the run goes on (wait again) · `5` the run ended badly · `6` Rex or the dispatcher isn't there.

Every command takes `--json` and prints one JSON value, errors too: `{"error":{"code","message"}}`. No command ever asks a question.

## When it misbehaves

1. `dispatch job log <name>` for the run's id and how it ended, or `dispatch status` for what is running, queued and recently failed, and for broken job files.
2. `dispatch run <id> result`, then `dispatch run <id> log` for everything that happened.
3. `dispatch doctor` if runs don't start or never finish. It names each broken part and its fix. Tell Jacob the fix rather than changing his setup or restarting Rex.

`job run --wait` and `job log` give the reason in brackets; `run <id> result` says it in words.

| Ended | Means, and what to do |
|---|---|
| `failed (reported)`, in the log `failed (problem)` | The agent reported a problem. That is the job doing its work. |
| `failed (blocked)` | It waited too long for a person, usually for a permission. The tab still shows the question. Add the `--allow` it needed, or reword the prompt. |
| `failed (timeout)`, `failed (budget)` | Over its limit. Narrow the prompt before raising the limit. |
| `failed (start)`, `failed (error)` | The agent never came up, or hit an error such as a wrong model. Look at the run's log. |
| `gone` | Its tab was closed or the agent vanished. Run it again. |
| `stopped` | Someone stopped it. |
| `skipped (overlap)` | The run before it was still going. |
| It never ran | Paused, disabled or broken: `dispatch job list`, then `dispatch job check`. |

## Don't

- Give a job `write+push` without Jacob's say. From inside a run the command refuses it.
- Edit, pause or remove a job you didn't make, without asking him.
- Give a job more access than its work needs, or widen it just to make an error go away.
- Put a secret in a job or a prompt.
- Make a job for a one-off piece of work. That is a board issue, or a single run.
