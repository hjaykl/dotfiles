# claude-task-ok

Harness and Rex lines are from the recording (raw/), as the reporters would have written them. The action and daemon lines are made here: the recorded sessions were started by hand.

A task on Claude Code that answers one word. The turn ends, two seconds pass, the verdict is `done`, the harness is asked to leave and the tab is closed (`keep_tab: on-failure`). In the recording the session was exited by hand minutes later, so `harness_exited` is late; nothing depends on that.

Ends: `done`, 1 turn(s). Lines by writer: action 2, hook 4, rex 4, daemon 3.
