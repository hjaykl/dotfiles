# task-restart-carries-on

Every line is made here, to pin one rule down. Nothing in it was recorded.

The Rex server stopped in the middle of a task's turn and came back five minutes later. The harness has been gone far longer than 15 s, but the script has only just begun to listen (`up`), so nothing is decided. Rex starts the harness again on the same conversation; the turn is lost, so the script tells it to carry on, once, and the task ends `done`.

Ends: `done`, 1 turn(s). Lines by writer: action 2, hook 6, rex 3, daemon 3.
