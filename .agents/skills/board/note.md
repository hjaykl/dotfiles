# <repo>: for agents

<!-- A repo's note: copy to ~/.config/board-screen/repos/<name>.md, beside the config, and never into the
repo. At most 40 lines: a new one takes an old one out. Only what the repo's README or its own instructions
for agents don't say. Commands and paths, no secrets. Take these comments out. -->

<One line: what it is, and who uses it.>

## Set up

- `<command>`: a new worktree needs it. <how long it takes>
- Can't be run here: <production, hardware, a service that needs a login>

## Tests

- `<command>`: <what it covers, how long>
- Slow: `<command>`, only for <what kind of change>
- Types and lint: `<command>`
- CI runs <what>, so don't run it here. It doesn't cover <what>.
- No test harness for <which layer>: its checks are `review:`

## Conventions a reviewer would flag

- <how errors, names, commits or files go here, where it isn't what you'd guess>

## Don't touch

- <generated files, migrations, a folder another team owns>
