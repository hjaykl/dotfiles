---
name: dotfiles
description: Jacob's dotfiles at ~/.dotfiles, which hold his whole dev setup (Rex, nvim, zsh, git, Claude Code and pi config, shared agent instructions and skills, yazi, lazygit, Hunk, aerospace, ghostty, the ~/.bin scripts, the install scripts). What each part is, how it reaches $HOME (GNU stow links), how to change it safely, how to apply a change to each tool, how to add a tool so a fresh machine gets it, and when and how to re-run the install. Use from any folder whenever he asks to change, fix, add to or explain his setup or config ("in my dotfiles", "my nvim/rex/zsh/git config", "add a keybinding", "install X for good", "re-run install"), or to hand such a change to another agent.
---

# Dotfiles

`~/.dotfiles` is a git repo that holds Jacob's whole macOS dev setup. It is linked into `$HOME` with GNU stow, and set up on a fresh machine by `./install.sh`. It is **public** (`github.com/hjaykl/dotfiles`) and used on more than one Mac (the work laptop, and the mini at home).

You may be working in some other project when this comes up. Make the change in `~/.dotfiles`, not in that project, and keep it out of that project's git. If Jacob says to delegate it, see [Handing it to another agent](#handing-it-to-another-agent).

## What's where

| Repo path | Program / purpose | Notes |
|---|---|---|
| `.agents/AGENTS.md` | Global instructions for **every** coding agent | `~/.claude/CLAUDE.md` and `~/.pi/agent/AGENTS.md` link here. |
| `.agents/skills/<name>/` | Skills for every agent (`lead`, `teammate`, `dotfiles`, `board-design`, `hunk-review`, …) | Pi reads `~/.agents/skills`; `install.sh` links each into `~/.claude/skills`. Third-party skills (`tui-design`, `opentui`) are copied in unchanged, with a `SOURCE.md` (origin, version, how to update) and their `LICENSE`: don't edit them, update them from the source. |
| `.claude/` | Claude Code's live folder (`~/.claude` **is** this folder) | Only `CLAUDE.md` (a link) and `skills/` are tracked. `settings.json`, sessions, history etc. are machine-local app state, gitignored: never commit them. Claude-only skills live in `.claude/skills/`. |
| `.pi/agent/` | Pi's live folder (`~/.pi` **is** `.pi`) | Tracked: `extensions/` (incl. `rex.ts`), `skills/` (pi-only), `AGENTS.md` (link). `.env`, `auth.json`, `sessions/`, `*.json` are gitignored. |
| `.config/rex/init.lua` | Rex (terminal) keys, popups, actions | Loads `board/board.lua` and `agents/init.lua` (agent tools; tests in `agents/test/`). `board_here.lua` is what another machine's board asks this one, and `board_tab.lua` the board's tab and the way to the coordinator (cmd+j, cmd+l); tests in `test/`. |
| `.config/nvim/` | Neovim 0.12 (`init.lua`, `lua/config/{options,keymaps}.lua`, `plugin/*.lua`, `lsp/*.lua`) | Plugins via built-in `vim.pack` (`nvim-pack-lock.json`). New language: the `add-language` skill. |
| `.zshrc` | zsh | Secrets come from `~/.env` (not in the repo). |
| `.gitconfig` | git | |
| `.config/lazygit/`, `.config/yazi/`, `.config/hunk/`, `.config/bat/` | lazygit, yazi, Hunk (diff review; `extensions/agent-send.ts`), bat (theme) | |
| `.config/aerospace/aerospace.toml` | AeroSpace (tiling window manager) | |
| `.config/ghostty/config` | Ghostty | Not installed on every machine. |
| `.config/opencode/` | opencode | Not installed on every machine. |
| `.config/wt/roots` | Folders `wt` / the worktree popup list repos from | |
| `.config/agents/trusted-roots` | Folders whose repos Claude Code and pi trust without a dialog (and all subfolders) | Applied by `~/.bin/agent-trust` (install runs it). A new agent stuck on a trust dialog: add its root here and run `agent-trust`, with Jacob's OK. |
| `.bin/` → `~/.bin` | Scripts on PATH: `wt`/`wt-ui` (worktrees as Rex sessions), `nvr`/`nvim-*` (session nvim), `rex-agent`, `ask-review` (a split for his comments), `hunk-open`, `lazygit-*`, `kill-port`, `new-app`, `vb-as`, `box` (a coding agent in its own small VM: `box claude`, `box pi`, and `box fx` on a Mac whose settings ask for it; its header has the commands, `box run` for one command in a VM of its own among them. `--cores` and `--memory` size a VM: 4 and 4G without them. `box setup` gets a Mac ready (the pinned microsandbox and the image), and `box login claude` stores Claude's token. fx: put `"harnesses": ["claude", "pi", "fx"]` and its model in the settings below, then `box image` (a few seconds, on top of the image that is there) and `box login fx` if the model wants a key. It asks for no permission in a box, keeps to its pinned version, and has no gateway tools. A model at home over plain http goes by one port of this Mac, where you run what passes it on, and needs a context window of some 100,000 tokens at least, set as `context_window`: at 40,000 fx went in circles. It needs only itself and `lib/box-*.sh`, so a copy of those works without the dotfiles; `BOX_HOME` and `MSB_HOME` give a trial boxes and a microsandbox of its own. `--browsers`, as in `box claude --browsers` or `box run --browsers -- …`, gives a box Playwright's Chromium and WebKit, for pages without 3D; `box image --browsers` makes its image, once on each Mac, and their version is the `playwright=` line of `.bin/lib/box-browsers.sh`. A machine's own model, login, registry, extra sites and proxy root go in `~/.config/box/settings.json`, never in this repo: `.bin/lib/box-settings.sh` has the format), `mcp-gateway` (one address for every agent's MCP tools, a box's too: this Mac's own gateway, or one elsewhere that its `local.json` names; its header has the commands, the list's format and what it doesn't protect from) | `.bin/lib/` holds helpers (`nvim-session.sh`, `wt-list.lua`). |
| `.config/mcp-gateway/servers.json` | The MCP servers every agent gets through `mcp-gateway`, and which role may use which tool | A new server is an entry here, and its tools under each role. A machine's own go in `local.json` beside it, never in this repo. |
| `box-browser/` | The browser a box gets with `box … --mac-browser`: on this Mac's real graphics card, in macOS's sandbox, reaching that box only (`npm ci` by install, on a Mac that has asked for boxes) | Repo-only. Its `README.md` has how it works, what holds it and what it can't stop. Its Playwright's version has to be the projects'. |
| `.board/his-paths` | The files that decide what agents may do or reach: a change to one waits for Jacob's own approval on the board | Repo-only. Keep other code out of those files. |
| `board/` | A local Vercel Board server (`npm ci` by install) | Repo-only, not linked into `$HOME`. |
| `Brewfile`, `install-npm.sh`, `install.sh` | What a fresh machine installs | See below. |
| `docs/plans/` | Design notes and plans | |

`.stow-local-ignore` lists what stays repo-only (install scripts, README, `board/`…).

## How the links work (read before creating files)

- `stow --target="$HOME" --restow .` links the repo into `$HOME`. Most files are linked one by one. Some folders are linked whole, so the live folder is the repo folder: `~/.claude` and `~/.pi` on the mini, and `~/.config/rex` etc. where stow could fold them.
- So **editing `~/.config/...` edits the repo.** Check with `readlink -f <path>`. If it doesn't resolve into `~/.dotfiles`, edit the repo copy and restow.
- A **new file** in the repo shows up in `$HOME` only after a restow (or `./install.sh`), unless its folder is linked whole.
- **Don't `ln -s` from the repo into a folder that already is the repo** (`~/.pi/agent/extensions`, `~/.claude/skills` when `~/.claude` is the repo). It replaces the file with a link to itself and the content is lost. `install.sh` guards these cases (`pwd -P` comparisons); copy that pattern.
- `.claude` is gitignored as a whole: a new tracked file under it needs `git add -f`.
- A shared skill is a folder in `.agents/skills/`. `./install.sh` (or the loop in it) links it into `~/.claude/skills`. Validate its frontmatter: an unquoted `: ` in `description` breaks pi's YAML parser.

## Changing something

1. **Look first:** `git -C ~/.dotfiles status -sb`. Note the branch and any uncommitted changes. Others' changes aren't yours: leave them, and don't stage them.
2. Edit in `~/.dotfiles`, following the style of the file around it. The comments there explain intent, so keep them true.
3. **Apply it** (table below), and check it works.
4. **Commit only when Jacob asks.** Branch first if you're on `main`. Stage only your files, by path. Push only when asked.
5. **Public repo:** no secrets or tokens (they belong in `~/.env`, `~/.pi/agent/.env`, or the environment), no work-internal content (company repo names, tickets, internal URLs), no personal emails.
6. Say what changed and what Jacob needs to do: reload something, restart an app, or pull on the other Mac.

### Applying a change

| Changed | Apply with |
|---|---|
| Rex `init.lua` / `board/` / `agents/` | `rex config check`, then `rex config reload`. Try one action first with `rex do ~/.config/rex/init.lua --action <name> …`. Agent tools: `rex do ~/.config/rex/agents/test/run.lua`; `board_here`: `rex do ~/.config/rex/test/board_here.lua`. `board_tab`: `test/board_tab.sh <scratch>` there, on throwaway servers. |
| `.config/rex/dispatch/` | `rex config reload` for the actions. The listening script keeps the code it started with: after a change to `daemon.lua`, `ops.lua`, `reduce.lua` or an adapter, also `kill "$(cat ~/.local/state/dispatch/daemon.lock/script)"`, and its keeper starts it again within seconds; runs go on. Test with `test/all.sh <scratch>` there. |
| nvim | `:restart` in nvim (0.12), or quit and reopen. Don't restart Jacob's nvim without asking. Test headless with `nvim --headless -c 'qa'` (errors print). The notes popup (`plugin/plan.lua`): `test/plan-note.py`, a few seconds, on what happens when a note changes on disk. |
| zsh | New shells pick it up. Check with `zsh -n ~/.zshrc`. Don't `exec zsh` in Jacob's panes. |
| git, lazygit, yazi, Hunk, wt | Next time they start. lazygit is a Rex popup, so it starts fresh each time. yazi is only the fallback for cmd+e, on Rex servers without the file browser. |
| bat theme | `bat cache --build` |
| AeroSpace | `aerospace reload-config` |
| Ghostty | Reload config in the app (cmd+shift+,) |
| Claude Code | Skills and `settings.json` are picked up live. `AGENTS.md` (= `CLAUDE.md`) at the next start. |
| pi | `/reload` in pi (extensions, skills). `AGENTS.md` at the next start. |
| `.agents/AGENTS.md` | Both agents read it at start: new sessions get it. |
| `.bin/agent-trust` | Test with `test/agent-trust.sh` (10 runs at once in a temporary HOME, with and without a stale lock). `test/` stays in the repo, not stowed. |
| `.bin/box`, `.bin/lib/box-*.sh` | Test with `/bin/bash test/box.sh` and `bash test/box.sh` (a fake `msb`, no VM; macOS's bash 3.2, which a stranger has, and 5), and with `test/box-vm.sh` (real VMs, some twenty seconds). Before `box image` has run for a changed recipe no new box starts on that Mac, so try it with `MSB_HOME` set to a short path of its own (`box setup` there first). After a change to `box-image.sh`, `box image`, and `box image --browsers` on a Mac that has that one (some 2.4 GB more); after one to `box-browsers.sh`, such as a new Playwright, the latter; after one to `box-fx.sh`, `box image` on a Mac that asks for fx, and on no other (with `--browsers` too where `box fx --browsers` is used). Keep fx out of `box-image.sh` and `box-browsers.sh`: any change there has every Mac make its images again. A new fx is the `fx=` line of `box-fx.sh`, with the checksum from its release page; then `test/box-vm.sh fx`, as its releases often change something. A change to `~/.config/box/settings.json` is for new boxes. A new `msb` pin is `MSB_VERSION` and `MSB_SHA256` in `box-msb.sh`: then `box setup`, and each login stored again (`box login` lists them, `box login claude` stores Claude's). |
| `box-browser/`, and `--mac-browser` in `.bin/box` | `npm ci` there after a change to `keep.c` or `package.json`; the rest at a box's next start. Test with `darkroom gpu run --minutes 4 -- test/box-browser.sh` (real VMs and the graphics card, about a minute) and `test/box.sh`. |
| `.config/mcp-gateway/servers.json` | By itself within seconds (`mcp-gateway status`); an agent that is open sees it when it next connects. A new server's key: `~/.microsandbox/bin/msb secret set NAME`. |
| `.bin/mcp-gateway`, `.bin/lib/mcp-gateway-{env,rules}.sh`, `.bin/lib/box-{msb,reach}.sh` | `mcp-gateway setup`. Test with `test/mcp-gateway.sh` (the real agentgateway in a VM with no network) and `test/box.sh`. |
| A new file anywhere | `cd ~/.dotfiles && stow --target="$HOME" --restow .` |
| A new shared skill | Restow, then link it into `~/.claude/skills` (re-run `./install.sh`, or `ln -s ../../.agents/skills/<name> ~/.claude/skills/<name>` if `~/.claude/skills` is a real folder) |

## Starting an fx run

`fx` runs under the dispatcher beside Claude Code and pi (`.config/rex/dispatch/adapters/fx.lua`; tested with fx 0.0.21). The actions are the same ones:

```sh
rex do dispatch_start harness=fx access=write kind=session cwd=<folder> prompt="<the brief>" --json   # gives its run id
rex do dispatch_status run=<id> --json        # state, the question it waits on, its tokens (cost)
rex do dispatch_result run=<id> --json        # its last answer
rex do dispatch_send run=<id> text="<text>"   # /compact too; see below
rex do dispatch_stop run=<id>
rex do dispatch_resume run=<id>               # its own conversation, such as after a restart of Rex
```

- **The model, its address and its key are fx's own settings on that Mac** (`~/.fx/settings.json`, or `FX_HOME`), never in this repo. `model=` and `effort=` choose among them.
- **It asks.** Every start and resume has `--permission-mode ask`, whatever fx's settings say, and a question shows as the run `waiting`. `access=read-only` is refused: fx has no such mode. `write` and `write+push` differ in nothing: what it isn't sure of, a person answers.
- **Only the dispatcher brings it back after a restart of Rex.** The adapter keeps it out of Rex's resume rules, which could start it without its permission mode. A run started by hand isn't held like that.
- **With the model away** it stays `working` for 2 minutes while fx retries, and fails half a minute later. A `kind=session` goes on trying, so it is at work again when the model is back; a task (the default kind) is made to leave once it has failed. A refused request or sign-in fails at once.
- **`/compact` is the one command of fx's own it can be sent.** It waits until the run is at rest (fx drops it during a turn), and has arrived once the box is empty again, some 10 seconds later. Any other text that starts with `/` is sent as a message: the rest open screens nobody closes, or change the model or the permission mode.
- **A command it left running in the background** isn't known to the dispatcher: the run is `done` or `idle` all the same.
- Test: `.config/rex/dispatch/test/all.sh <scratch>` (no fx), and `test/l6-live.sh <scratch>` beside it (the real fx, a stand-in model and Rex servers of their own; about 3.5 minutes).

## Adding a tool (so a fresh machine gets it)

If the setup depends on something you install (an LSP, formatter, CLI tool, runtime, app), record it, or the next bootstrap is silently broken:
- Homebrew formula or cask: add it to `Brewfile`, then `brew bundle --file ~/.dotfiles/Brewfile`.
- Global npm package: an `npm install -g <pkg>` line in `install-npm.sh`, then run it.
- Anything else (curl installer, `cargo install`, a binary): a labelled `# --- Name ---` section in `install.sh`, written to be safe to re-run (check before installing).

Installing something on Jacob's machine is his call. Say what you'd install and where you'd record it, unless he asked for it.

## Re-running the install

`./install.sh` (run from `~/.dotfiles`) is **safe to re-run**. Each step checks before acting. It does, in order:
1. Homebrew, then `brew bundle`
2. stow links, the shared `AGENTS.md` link, and links for each shared skill into `~/.claude/skills`
3. nvm Node, then `install-npm.sh`
4. the board's `npm ci`
5. Rex (only a reminder: it's installed by hand)
6. Claude Code, with its own lines in commits and pull requests turned off in `~/.claude/settings.json`, and its MCP servers (Kagi, only on a Mac without a gateway, as with pi's `web-search-kagi.ts` in 8; Gitea when `GITEA_MCP_URL`/`GITEA_MCP_TOKEN` are set), then, only on a Mac that has asked for boxes, `box setup` (microsandbox, pinned, and the image), the browser for boxes and agentgateway (pinned) with `mcp-gateway setup`, then folder trust for agents (`agent-trust`)
7. Hunk
8. pi and its extension links

Run the whole thing after pulling on another machine, or after adding a tool or a new file. For a single piece, run just that step:

| Need | Run |
|---|---|
| New or moved files linked | `stow --target="$HOME" --restow .` |
| Brewfile change | `brew bundle --file ~/.dotfiles/Brewfile` |
| npm globals | `./install-npm.sh` |
| Everything, e.g. after a pull | `./install.sh` |
| Boxes on this Mac, from now on | `mkdir -p ~/.config/box && touch ~/.config/box/wanted`, then `./install.sh`. Without that file it installs and starts none of microsandbox, the browser for boxes and the gateway, and leaves what is there as it is. Test: `test/install-boxes.sh` |

It takes a few minutes and prints `==> …` per step. Run it in a background Rex tab so Jacob can watch: `rex window new "install" -s "$REX_BLOCK" --focus=false --keep-open --json -c ~/.dotfiles -- ./install.sh`, then `rex wait` / `rex capture`. Read the output for failures, then close the tab. Some steps only warn: Rex not installed, Gitea variables missing.

## Handing it to another agent

When Jacob says to delegate a dotfiles change (or you'd rather not interrupt your own task), use the `lead` skill.
- **Start it in `~/.dotfiles`:** `agent_spawn cwd=$HOME/.dotfiles label=dotfiles-<what> focus=false prompt="<what to change and why, in this repo; apply it and check it; don't commit unless told>"`.
- **If `~/.dotfiles` is busy** (another agent works there, or there are uncommitted changes that aren't the helper's), give the helper its own worktree: `cd ~/.dotfiles && wt new <branch> --claude|--pi "<brief>" --no-switch`. Applying the change still happens from the main checkout once it's merged, because the links point there.
- Wait for its answer in the background, check what it says against `git -C ~/.dotfiles diff`, and tell Jacob.

## Other machines

The same repo runs on the work laptop and the mini. A change reaches the other machine when it's pushed and pulled there, followed by `./install.sh` (or just the apply step). Don't assume a tool exists everywhere (Ghostty and opencode aren't on the mini). Work on another machine through Rex (`rex -S <host>`), as `AGENTS.md` says.
