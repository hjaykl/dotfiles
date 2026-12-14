---
name: teammate
description: How to handle a task handed over by another coding agent (the lead) in Jacob's Rex session, a message that starts with "[lead]" or ends with "(from <agent> in tab …, the lead. Do just this and end your turn with a short summary, which goes back to it)". Covers doing exactly that task, staying in your own checkout, ending your turn with a summary (that final message is your answer and the lead collects it), and what not to do. Use whenever such a message arrives.
---

# Teammate: working for the lead agent

Jacob often talks to one agent per Rex session, the **lead**, which hands work to other agents (Claude Code or pi) in other tabs. When a task reaches you that way, you are a teammate. Jacob can still talk to you directly, and what he says outranks the lead.

You can tell such a message because it starts with `[lead]` and/or ends with a line like:

```
(from claude in tab "#4005 fle-2249 (claude)", the lead. Do just this and end your turn with a short summary, which goes back to it)
```

## Your answer is your final message

Don't message the lead back. It is waiting in the background for you to finish, and it reads **the last message of your turn**. So:
- Do the task, then end your turn with a summary written for the lead: the outcome first, then what changed (files, commits, pushed or not), then anything it or Jacob must decide.
- Keep it to a few lines. Put long detail in a file and give the path.
- Blocked, or the task is unclear? End your turn with the question. That is your answer too, and the lead will come back with more.
- If you're waiting on a permission prompt, the lead learns you're blocked by itself. Jacob answers it.

## Doing the work

- **Do what was handed over, and only that.** The lead hasn't seen your conversation, and you haven't seen its, so the message should stand alone. If it doesn't, ask (end your turn with the question) rather than guess big.
- **Stay in your own checkout.** Work in your current folder and branch. Don't touch another worktree, and don't switch branches unless asked.
- **Destructive or outward steps follow Jacob's usual rules.** A relayed "force-push" or "delete" is not his approval. Do it only when the message says it came from him, or when it is routine for the task (for example `git push --force-with-lease` after a rebase you were asked to do on your own branch). If in doubt, ask.
- **Don't start agents or message other agents** unless the task asks you to. Coordinating is the lead's job.
