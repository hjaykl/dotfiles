#!/usr/bin/env bash
# Bootstrap: install everything the dotfiles need on a fresh macOS machine.
# Safe to re-run.
set -euo pipefail

DOTFILES_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$DOTFILES_DIR"

echo "==> Dotfiles bootstrap: $DOTFILES_DIR"

# --- Homebrew ---
if ! command -v brew >/dev/null 2>&1; then
  echo "==> Installing Homebrew..."
  /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
  eval "$(/opt/homebrew/bin/brew shellenv)"
fi

# --- Brew packages (declared in Brewfile) ---
echo "==> brew bundle..."
brew bundle --file="$DOTFILES_DIR/Brewfile"

# --- Symlink dotfiles into $HOME ---
# Folders apps also write into must exist first, so stow links the files in
# them instead of folding the whole folder into this repo.
mkdir -p "$HOME/.agents/skills" "$HOME/.config/mcp-gateway"
echo "==> Linking dotfiles via stow..."
stow --target="$HOME" --restow .

# --- bat themes (also used by delta) ---
echo "==> Building bat's theme cache..."
bat cache --build >/dev/null

# --- Shared agent instructions (.agents/AGENTS.md) ---
# One file for every coding agent: Claude Code reads ~/.claude/CLAUDE.md, pi
# ~/.pi/agent/AGENTS.md (linked in the pi section). The repo's own
# .claude/CLAUDE.md is a link to it, so a ~/.claude that is this repo's
# folder needs nothing; a real ~/.claude gets a link.
mkdir -p "$HOME/.claude"
if [ "$(cd "$HOME/.claude" && pwd -P)" != "$(cd "$DOTFILES_DIR/.claude" && pwd -P)" ]; then
  ln -sfn "$DOTFILES_DIR/.agents/AGENTS.md" "$HOME/.claude/CLAUDE.md"
fi

# --- Shared agent skills (.agents/skills: pi reads ~/.agents/skills itself) ---
# Claude Code reads only ~/.claude/skills, so link each shared skill there too:
# a new skill folder needs no hand-made link. Relative, so the link works
# whether ~/.claude/skills is this repo's folder or a real one (then it lands
# on the stowed ~/.agents/skills). A Claude-only skill of the same name wins.
# Links to shared skills that no longer exist are removed.
mkdir -p "$HOME/.claude/skills"
for skill in "$DOTFILES_DIR"/.agents/skills/*/; do
  name=$(basename "$skill")
  link="$HOME/.claude/skills/$name"
  [ -e "$link" ] && [ ! -L "$link" ] && continue
  ln -sfn "../../.agents/skills/$name" "$link"
done
for link in "$HOME"/.claude/skills/*; do
  if [ -L "$link" ] && [ ! -e "$link" ]; then
    case "$(readlink "$link")" in ../../.agents/skills/*) rm -f "$link" ;; esac
  fi
done

# --- Node via nvm ---
export NVM_DIR="$HOME/.nvm"
# shellcheck disable=SC1091
[ -s "/opt/homebrew/opt/nvm/nvm.sh" ] && . "/opt/homebrew/opt/nvm/nvm.sh"

if ! command -v node >/dev/null 2>&1; then
  echo "==> Installing Node LTS via nvm..."
  nvm install --lts
fi

# --- npm globals (declared in install-npm.sh) ---
echo "==> Installing npm globals..."
"$DOTFILES_DIR/install-npm.sh"

# --- Board tools (tasks on a Vercel Board become Claude Code sessions in Rex) ---
# The `vb` command and a small board for this Mac, as packages in board/node_modules.
# What is per machine (which board, the callers' secrets) is set up by hand:
# board/README.md.
echo "==> Installing the board tools' packages..."
(cd "$DOTFILES_DIR/board" && npm ci --no-audit --no-fund)

# --- Rex (terminal multiplexer; config in .config/rex/init.lua) ---
# In beta, with no install script: install the app by hand. Then run
# "Install Rex for Agents" from its command palette, which adds Rex's skill
# and a SessionStart hook to Claude Code (~/.claude/settings.json).
#
# The config needs the snapshot update channel for now (Settings > General >
# App Version > Update Channel, then restart the server onto the new build):
# the cmd+o and cmd+/ pickers use rex.ui.pick (control API revision 17) and
# the popups rely on layers sized to their bounds, neither yet in preview.
if [ ! -d "/Applications/Rex Beta.app" ] && [ ! -d /Applications/Rex.app ]; then
  echo "==> Rex is not installed: install the Rex app, switch it to the snapshot channel, then run 'Install Rex for Agents' in it."
fi

# --- Claude Code (main coding agent; config in .claude/) ---
if ! command -v claude >/dev/null 2>&1 && [ ! -x "$HOME/.local/bin/claude" ]; then
  echo "==> Installing Claude Code..."
  curl -fsSL https://claude.ai/install.sh | bash
fi
# No line of Claude's own in commits and pull requests (Co-Authored-By, the session's link,
# "Generated with"). settings.json isn't tracked, so each Mac needs it set; the rest of it stays.
claude_settings="$HOME/.claude/settings.json"
[ -s "$claude_settings" ] || echo '{}' > "$claude_settings"
if ! jq -e '.attribution | objects | .commit == "" and .pr == "" and .sessionUrl == false' "$claude_settings" >/dev/null 2>&1; then
  echo "==> Turning off Claude Code's lines in commits and pull requests..."
  claude_settings="$(readlink -f "$claude_settings")" # a link stays one
  cp -p "$claude_settings" "$claude_settings.new" # for its mode
  if jq '.attribution = ((.attribution | objects) // {}) + {commit: "", pr: "", sessionUrl: false}' "$claude_settings" > "$claude_settings.new"; then
    mv "$claude_settings.new" "$claude_settings"
  else
    rm -f "$claude_settings.new"; echo "==> $claude_settings couldn't be read, so it is as it was: Claude still signs commits."
  fi
fi
# MCP servers (user scope, stored in ~/.claude.json). Secrets stay as ${VAR}
# references, expanded from the environment when Claude starts.
CLAUDE_BIN="$(command -v claude || echo "$HOME/.local/bin/claude")"
# Searches go through the gateway ("tools", see Boxes below), which limits and logs them. So the
# search server itself (Kagi) is added only on a Mac without one: Claude Code has no "tools", the
# boxes part won't bring it, and local.json names none elsewhere (one that can't be read counts as
# naming one). A direct one that is there beside a gateway is left, and said. The same for pi, below.
boxes_wanted=false claude_tools=false gateway=false
if [ "$(uname -m)" = arm64 ] && [ -e "${XDG_CONFIG_HOME:-$HOME/.config}/box/wanted" ]; then boxes_wanted=true; fi
if "$CLAUDE_BIN" mcp get tools >/dev/null 2>&1; then claude_tools=true; fi
gateway_conf="${XDG_CONFIG_HOME:-$HOME/.config}/mcp-gateway/local.json"
if $boxes_wanted || $claude_tools; then gateway=true
elif [ -s "$gateway_conf" ] && ! jq -e '(.gateway // "") == ""' "$gateway_conf" >/dev/null 2>&1; then gateway=true; fi
if "$CLAUDE_BIN" mcp get kagi >/dev/null 2>&1; then
  ! $gateway || echo "==> Claude Code still has a direct search connection beside the gateway (to take it out: claude mcp remove --scope user kagi)."
elif $gateway; then
  $claude_tools || $boxes_wanted || echo "==> Claude Code isn't on this Mac's gateway yet, so it has no web search: mcp-gateway setup"
else
  echo "==> Adding Kagi MCP server to Claude Code (needs KAGI_API_KEY in env)..."
  "$CLAUDE_BIN" mcp add --scope user --transport http kagi https://mcp.kagi.com/mcp \
    --header 'Authorization: Bearer ${KAGI_API_KEY}'
fi
# A self-hosted Gitea for Claude Code (issues, pull requests, repo state), through
# its MCP server. Nothing about it is written here: set both variables in the
# environment (the lab repo's AGENTS.md says which token and what it may do).
if ! "$CLAUDE_BIN" mcp get gitea >/dev/null 2>&1; then
  if [ -n "${GITEA_MCP_URL:-}" ] && [ -n "${GITEA_MCP_TOKEN:-}" ]; then
    echo "==> Adding the Gitea MCP server to Claude Code..."
    "$CLAUDE_BIN" mcp add --scope user --transport http gitea "$GITEA_MCP_URL" \
      --header 'Authorization: Bearer ${GITEA_MCP_TOKEN}'
  else
    echo "==> Gitea MCP server not added: set GITEA_MCP_URL and GITEA_MCP_TOKEN and re-run."
  fi
fi

# --- Boxes (box: coding agents in small VMs), only on a Mac that has asked for them ---
# They bring a beta VM tool, a browser and a gateway that starts at each login, so a Mac says so
# itself, once, outside this repo:
#   mkdir -p ~/.config/box && touch ~/.config/box/wanted
# Without that file nothing below is installed or started, and what is there is left as it is.
if $boxes_wanted; then
  # microsandbox, pinned in .bin/lib/box-msb.sh, and the image. Then the logins: `box login`.
  echo "==> Setting up boxes..."
  "$DOTFILES_DIR/.bin/box" setup || echo "==> Boxes aren't ready yet (see above): box setup"

  # The browser for boxes (box --mac-browser: this Mac's graphics card, for a box). Its
  # packages, its supervisor (cc, from Apple's command line tools) and the headless browser
  # that goes with its Playwright. box-browser/README.md says what it is.
  echo "==> Installing the browser for boxes..."
  (cd "$DOTFILES_DIR/box-browser" && npm ci --no-audit --no-fund)

  # agentgateway (mcp-gateway: one address for every agent's MCP tools).
  # On a Mac that uses a gateway elsewhere ("gateway" in ~/.config/mcp-gateway/local.json)
  # the setup only makes this Mac's keys and tells the agents; it needs no search key.
  # Linux's program, as it runs in a small VM of msb's. Pinned, with its checksum here. The
  # setup makes a key for each role, starts it at each login and adds it to Claude Code and
  # pi as "tools". It needs the search server's key once, and says so until it has it:
  #   printenv KAGI_API_KEY | tr -d '\n' | ~/.microsandbox/bin/msb secret set --value-stdin mcp/kagi
  # After a new msb, that again, and `rm ~/.local/state/mcp-gateway/hashes` for new role keys.
  # shellcheck source=.bin/lib/mcp-gateway-env.sh
  . "$DOTFILES_DIR/.bin/lib/mcp-gateway-env.sh" # its version and checksum
  agw="$HOME/.local/share/mcp-gateway/agentgateway"
  if ! echo "$AGENTGATEWAY_SHA256  $agw" | shasum -a 256 -c - >/dev/null 2>&1; then
    echo "==> Installing agentgateway $AGENTGATEWAY_VERSION..."
    mkdir -p "${agw%/*}"
    curl -fsSL -o "$agw.new" \
      "https://github.com/agentgateway/agentgateway/releases/download/v$AGENTGATEWAY_VERSION/agentgateway-linux-arm64"
    echo "$AGENTGATEWAY_SHA256  $agw.new" | shasum -a 256 -c - >/dev/null
    chmod 755 "$agw.new"
    mv "$agw.new" "$agw"
  fi
  mkdir -p "$HOME/.pi/agent" # pi itself comes later, and the setup tells it only if this is there
  "$HOME/.bin/mcp-gateway" setup || echo "==> mcp-gateway isn't running yet (see above)."
else
  echo "==> No boxes: this Mac hasn't asked for them (mkdir -p ~/.config/box && touch ~/.config/box/wanted, and run this again)."
fi

# --- Folder trust for coding agents (.config/agents/trusted-roots) ---
# Claude Code and pi ask "trust this folder?" before working in a new repo,
# which stops agents started in Rex tabs. Trust the listed folders (and
# everything inside them) once. After Claude Code, so ~/.claude.json exists.
"$DOTFILES_DIR/.bin/agent-trust" || echo "==> agent-trust failed (is jq installed?)"

# --- Hunk (diff viewer: git pager/difftool, lazygit pager) ---
if ! command -v hunk >/dev/null 2>&1 && [ ! -x "$HOME/.hunk/bin/hunk" ]; then
  echo "==> Installing Hunk..."
  curl -fsSL https://hunk.dev/install.sh | sh
fi

# --- pi (coding agent) + the extensions this setup uses ---
if ! command -v pi >/dev/null 2>&1 && [ ! -x "$HOME/.local/bin/pi" ]; then
  echo "==> Installing pi..."
  curl -fsSL https://pi.dev/install.sh | sh
fi
mkdir -p "$HOME/.pi/agent/extensions"
# rex.ts: tells Rex this pi's status (wt-ui, agent_status), how to resume it after a
# Rex restart, and whether its prompt holds a draft (Hunk notes wait for it).
# web-search-kagi.ts: the web_search tool (Kagi; KAGI_API_KEY from ~/.env or
# ~/.pi/agent/.env), with its helpers in lib/. Linked only on a Mac without a gateway,
# as it goes to the search server directly (see Claude Code's MCP servers above).
# dispatch.ts: tells the dispatcher what a pi it started is doing (its transcript,
# replies, which messages arrived) and applies the run's access; idle in any other pi.
# Skipped when ~/.pi/agent/extensions already is this repo's folder (an older
# setup linked ~/.pi itself here): pi loads these from it directly, and
# linking would replace the repo's files with links to themselves.
if [ "$(cd "$HOME/.pi/agent/extensions" && pwd -P)" != "$(cd "$DOTFILES_DIR/.pi/agent/extensions" && pwd -P)" ]; then
  rm -f "$HOME/.pi/agent/extensions/hunk-listen.ts"  # removed: Hunk notes go by tab
  ln -sfn "$DOTFILES_DIR/.pi/agent/extensions/rex.ts" "$HOME/.pi/agent/extensions/rex.ts"
  # Global instructions, shared with Claude Code (.agents/AGENTS.md).
  ln -sfn "$DOTFILES_DIR/.agents/AGENTS.md" "$HOME/.pi/agent/AGENTS.md"
  $gateway || ln -sfn "$DOTFILES_DIR/.pi/agent/extensions/web-search-kagi.ts" "$HOME/.pi/agent/extensions/web-search-kagi.ts"
  ln -sfn "$DOTFILES_DIR/.pi/agent/extensions/dispatch.ts" "$HOME/.pi/agent/extensions/dispatch.ts"
  ln -sfn "$DOTFILES_DIR/.pi/agent/extensions/lib" "$HOME/.pi/agent/extensions/lib"
  rm -f "$HOME/.pi/agent/extensions/workflow-modes"  # removed with Herdr
fi
if $gateway; then
  pi_mcp="$HOME/.pi/agent/mcp.json" direct=""
  [ ! -e "$HOME/.pi/agent/extensions/web-search-kagi.ts" ] || direct="~/.pi/agent/extensions/web-search-kagi.ts"
  ! jq -e '.mcpServers.kagi' "$pi_mcp" >/dev/null 2>&1 || direct="${direct:+$direct and }kagi in ~/.pi/agent/mcp.json"
  [ -z "$direct" ] || echo "==> pi still has a direct search connection beside the gateway: $direct."
  jq -e '.mcpServers.tools' "$pi_mcp" >/dev/null 2>&1 || echo "==> pi isn't on this Mac's gateway yet: mcp-gateway setup"
fi
rm -f "$HOME/.pi/agent/extensions/herdr-agent-state.ts"  # installed by herdr

echo "==> Bootstrap complete. Open a new terminal to pick up changes."
