# pi-idle-message-in-flight

Harness and Rex lines are from the recording (raw/), as the reporters would have written them. The action and daemon lines are made here: the recorded sessions were started by hand. The two messages are made here from the text that was typed by hand.

pi holds a message that arrives mid-turn until the turn ends. So for half a second the run is `idle` with `queue.typed: 1`. A caller waiting for the turn must look at both.

Ends: `idle`, 2 turn(s). Lines by writer: action 4, ext 9, rex 3, daemon 2.
