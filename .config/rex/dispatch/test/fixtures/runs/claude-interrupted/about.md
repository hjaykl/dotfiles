# claude-interrupted

Harness and Rex lines are from the recording (raw/), as the reporters would have written them. The action and daemon lines are made here: the recorded sessions were started by hand. The message and its cancelling are made here too.

A message sent while the prompt is up is never typed: `msg_stuck(waiting)`. Six seconds later the `Notification` repeats the wait (no change). The sender takes the message back. Then Escape was pressed: `interrupted`, the run is `idle`, `attended`, and held (it will not settle).

Ends: `idle`, 0 turn(s). Lines by writer: action 4, hook 5, rex 3, daemon 1.
