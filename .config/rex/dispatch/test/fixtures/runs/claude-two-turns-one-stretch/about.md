# claude-two-turns-one-stretch

Harness and Rex lines are from the recording (raw/), as the reporters would have written them. The action and daemon lines are made here: the recorded sessions were started by hand.

After the interrupt a prompt was typed by hand (no queued message has its text: `attended`), and a second message arrived while it worked. Claude Code gave it its own turn: two `prompt`, two `turn_ended`, while Rex showed one stretch of work. After the first `turn_ended` the run is still `working`; after the second it is `idle` with the second answer. Two turns: the interrupted one is not counted.

Ends: `idle`, 2 turn(s). Lines by writer: action 5, hook 9, rex 5, daemon 2.
