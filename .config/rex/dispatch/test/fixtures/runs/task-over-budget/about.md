# task-over-budget

Every line is made here, to pin one rule down. Nothing in it was recorded.

The cost passes the budget when a turn ends: `failed(budget)`. The message that was waiting is not typed: it is `msg_stuck(exited)` and the harness is asked to leave. A budget can be overshot by one turn, never more.

Ends: `failed(budget)`, 1 turn(s). Lines by writer: action 3, hook 3, rex 1, ext 2, daemon 3.
