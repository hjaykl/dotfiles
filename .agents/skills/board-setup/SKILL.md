---
name: board-setup
description: Put a repo or project on Jacob's board, from any folder, so that its issues can be filed and worked there. Use when he says "set this up on the board", "put this repo on the board", "put this project on the board", "make this a board project", "file this on the board" in a repo that isn't on it yet, or asks "why isn't this repo on the board". Not for working on an issue the board started you on (`board`), nor for designing or building the board's screen (`board-design`).
---

# Putting a repo on Jacob's board

The guide is `~/Dev/board-screen/docs/onboarding.md`. **Read it and follow it**: with no written brief, start at
"Asked in the chat". If `~/Dev/board-screen` isn't on this machine, say so and stop.

The command is `~/Dev/board-screen/bin/issue`. It isn't on PATH, so use the full path (`… help` lists what it does).

**Is it on already?** Look for the repo under `repos` in `~/.config/board-screen/config.json`, and for its project with
`issue list --project <slug>`. If he only asked why it isn't on the board, answer that and offer to add it. If it is on,
there is nothing to set up: file what he asked for, in Backlog.

What holds whatever else you read:

- **His request is the go** for the project (`issue project new`) and for the repo's config entry, on every machine that
  shares the board. So don't ask again before adding the entry on another machine, though the guide says to. A
  machine with no clone of the repo is still a question for him, as is all else the guide says to ask first.
- **First issues go in Backlog.** Assign nothing and start nothing until he says so.
- **On a team's repo, nothing names the board**: no file, commit, branch, comment or PR there.
