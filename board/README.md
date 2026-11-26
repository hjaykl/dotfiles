# Board tools

Tasks on a [Vercel Board](https://www.npmjs.com/package/@vercel/board) become Claude Code
sessions in Rex tabs. Two parts:

| Part | Where | What |
|---|---|---|
| The Rex side | `.config/rex/board/` | Palette actions ("Board: Start a Task…", "Board: Dispatcher On / Off"), the dispatcher, and the script that starts one session |
| This folder | `board/` | The `vb` command (in `node_modules`), and `server.mjs`: a board for one person, on this Mac |

The code holds no details of any board. Three things are per machine, and none of them is
in this repo:

| File | What |
|---|---|
| `~/.config/vb/settings` | Which board this machine uses, and whose tasks may start sessions. Copy `.config/rex/board/settings.example` |
| `~/.config/vb/callers.env` | The callers' secrets: one line per caller, `name=secret`. Readable only by you |
| `~/.local/share/vb/` | A local board's data, if this machine runs one |

## Set up a machine

Needs: Node 22.18 or newer, Rex, and Claude Code signed in. `install.sh` does step 1.

1. **The packages** (the `vb` command and the server's two libraries):
   ```
   cd ~/.dotfiles/board && npm ci
   ```
2. **The settings**:
   ```
   mkdir -p ~/.config/vb
   cp ~/.dotfiles/.config/rex/board/settings.example ~/.config/vb/settings
   ```
   As copied, it points at a board on this Mac (step 3). For a board somewhere else, change
   `board_url` and `owners`, and put the secrets that board gave you in
   `~/.config/vb/callers.env` (mode 600), then skip step 3.
3. **A board on this Mac** (skip if this machine uses a board somewhere else):
   ```
   ./make-callers jacob agent foreman      # new random secrets, never printed
   node server.mjs                         # in a tab of its own; Ctrl-C stops it
   ```
   The first start prints the grants it set: `jacob` may do everything, `agent` and `foreman`
   may read, post and label in the channel `work` and nothing else.
4. **Check**, from another tab:
   ```
   vb-as jacob whoami                      # jacob (local:user:jacob), and the board's address
   vb-as jacob tasks create work "Say hello"
   ```
5. **Trust the work folder once**, or every session stops at Claude Code's trust prompt:
   ```
   mkdir -p ~/Dev/vb-work && cd ~/Dev/vb-work && claude      # accept, then exit
   ```
6. **In Rex**: `rex config reload`, then "Board: Start a Task…" in the palette.

## Using it

- **One task by hand:** "Board: Start a Task…" lists the ready tasks and starts a session on
  the one you pick.
- **By itself:** "Board: Dispatcher On". It starts a session for each ready task in the
  channel that carries the label (`run=auto`) and was made by an owner named in the settings.
  It lives in a tab `board-dispatcher` in the Rex session `board`, and its first three lines
  say which board, which label and whose tasks. "Board: Dispatcher Off" stops it. Sessions
  already working carry on.
- **The web page:** `vb-as jacob inspect`.
- **`vb` as any caller:** `vb-as <caller> <vb arguments>`.

**More than one channel:** the setting `channel` takes several places to look, separated by
spaces: a channel (`work`), a prefix (`work/` is every channel under `work`), or `*` for
every channel the caller may read. The worker also needs a grant in each one, or the
dispatcher cannot see its tasks and a session cannot claim them. As the board's owner:

```
vb-as jacob grants                 # find the worker's grant, say g5
vb-as jacob grants update g5 --can '*=none' --can 'work/=read,post,label' --can 'dev=read,post,label'
```

`--can` replaces the whole list, so repeat what the grant already had.

After changing the settings file, switch the dispatcher off and on. Everything else reads
the file each time it runs.

## Cautions

- **The owners list is the safety gate.** A task's text becomes instructions that run on this
  machine. Only list owners you would hand your keyboard to.
- **One dispatcher per board, or a label per machine.** Two machines with the dispatcher on
  for the same board and label would both start a session for a task. Only one can claim it,
  so it is safe but wasteful. Give each machine its own `label`.
- **The wall between callers is a habit on one Mac.** Any program running as you can read
  `callers.env`, so a session acting as `agent` could read the other callers' secrets.
- **This repo is public.** Never put a settings file, a secret, a board's address or its data
  in it.
