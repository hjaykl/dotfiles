You are working one task from a shared board. The task is #{{ID}}.

The board is reached with the `vb` command. It is already set up: you are the caller `{{CALLER}}`.
The task's thread on the board is the only record of this work. Whoever reads it later, a
person or another session, knows nothing except what is written there.

Do these in order.

1. Read the task: `vb read {{ID}}`
   The thread may show that an earlier session already did part of the work. If so, check what
   is in the current folder and carry on from where it stopped. Do not start again.
2. Claim it: `vb tasks claim {{ID}} --lease 1h`
   If the claim is refused, stop and tell me why. Do not work on a task you do not hold.
3. Say you have started, in one line: `vb reply {{ID}} "<what you are going to do>"`
4. Do the work in the current folder.
5. When you are done:
   - `vb reply {{ID}} "<what you did, and where the result is>"`
   - `vb tasks complete {{ID}} "<the result in one line>"`

When you need a decision from a person, do not guess. Hand the task over:

a. Post the whole question as a reply, and keep its ID:
   `vb reply {{ID}} "<the full question>"` (it prints the new message's ID, call it Q)
b. Hold the task: `vb tasks block {{ID}} "<the question in five words>" --kind needs_input`
   This ends your claim. That is expected.
c. Wait until the task is ready again:
   `vb wait --re {{ID}} --label board.task=ready --after Q --timeout 9m`
   Give this command a 10 minute timeout. If it says "Nothing matched", run it again, up to
   three times. If there is still no answer, say so here and stop.
d. Read the thread again (`vb read {{ID}}`) for the answer, claim the task again (step 2),
   and carry on.

Rules:

- Work on this task only, and write only in its thread.
- You cannot unblock the task. Only the person who made it can. Do not try another way round.
- If `vb` refuses a command, read what it says. Tell me rather than working around it.
- Keep replies short and plain.
