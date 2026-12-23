---
name: ask-review
description: Ask Jacob for feedback on a Markdown document (a plan, spec, proposal, README, draft) or on code changes, by opening it in a split beside you where he can comment on exact lines. Use when he asks to review, read, comment on or give feedback on something ("let me review it", "show me the plan", "I want to look at the diff first"), or when you have something important enough that he should see it before you go on. Also covers handling his comments, messages that start "Comment on <file>:<lines> (from mdd)" or "Review notes from Hunk".
---

# Ask Jacob for a review

```sh
ask-review plan.md             # a Markdown document, rendered
ask-review diff                # uncommitted changes
ask-review diff main...HEAD    # a branch (any `hunk diff` arguments)
ask-review show HEAD           # one commit
```

It opens a split in your own tab and leaves his focus alone. The view reloads when files change, so open it once.

## When

- **He asks for it.** Always.
- **You judge it important.** The bar is that a wrong guess would be costly: a plan for large or hard-to-undo work, a real choice between designs, a risky change (data, security, money, something other people use), or writing that goes out under his name.
- **Otherwise don't.** Finish the work and summarise it as usual. Small fixes, routine changes and anything he already approved don't need a review. If you're unsure, offer one in a line and don't open it.

One review at a time. If another agent (a lead) gave you the task, don't open one: say in your answer what he should look at.

## Asking

1. Put a document in a file first. A plan with no home goes in a temporary file, not in the repo.
2. Run `ask-review`.
3. End your turn with a short message: what is open, and the one or two things you most want his view on. Don't paste the document or diff into it. Don't wait, poll or read the pane.

He comments with `v` (select), `a` (comment) and Enter in a document, or `c`, `ctrl+s` and then `p` (send) in Hunk. Tell him only if he asks.

## His comments

They are his words, sent from the split.

- **Documents:** each comment arrives as its own message (`Comment on <file>:<lines> (from mdd):`, the quoted text, then the comment). Line numbers are from when he wrote it, so find the place by the quote if the file has changed since. Make the edit in the file, then reply in a line or two. More may be on the way: don't start the work the document describes.
- **Code:** notes arrive together (`Review notes from Hunk`). Address every one, then answer each in Hunk as the message says (`hunk-review` skill).
- **A question** gets an answer, not an edit.
- **Comments aren't approval, and neither is silence.** If you were waiting for a go-ahead, start only when he says so.

He closes the split himself (`q`).
