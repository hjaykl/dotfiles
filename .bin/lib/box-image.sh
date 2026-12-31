# The recipe of a box's image: run by `box image` as root in a fresh VM made from
# BOX_BASE_IMAGE, never on the Mac. A change here (or a new pin) makes `box` ask for
# `box image` again. This repo is public, and so is what is in here.
[ "$(uname -s)" = Linux ] || { echo "box-image.sh: only for the VM of box image" >&2; return 1 2>/dev/null || exit 1; }
set -euo pipefail
claude=2.1.358 pi=1.4.0 # pi has MCP of its own since 0.99

# git from backports: board-screen's tests need a newer one than trixie's.
echo 'deb http://deb.debian.org/debian trixie-backports main' > /etc/apt/sources.list.d/backports.list
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y -qq --no-install-recommends ca-certificates curl fd-find jq less procps ripgrep >/dev/null
ln -s /usr/bin/fdfind /usr/local/bin/fd # pi looks for it by this name
apt-get install -y -qq --no-install-recommends -t trixie-backports git >/dev/null
rm -rf /var/lib/apt/lists/*
git config --system init.defaultBranch main # as Apple's git has it
npm install -g --silent --no-audit --no-fund "@anthropic-ai/claude-code@$claude" "@earendil-works/pi-coding-agent@$pi"

mkdir -p /work /home/node/.claude /home/node/.pi/agent
cat > /home/node/.claude/CLAUDE.md <<'NOTE'
# You are in a box

A small VM of your own, with a clone of one of Jacob's repos in /work/repo. You have
full rights in here, and nothing of his Mac is reachable.

- Work on the branch you start on, and commit. Jacob collects your commits.
- There is no remote: push, fetch and `gh` can't work. `origin/<branch>` is where you started.
- The network reaches your model, the npm registry and what is named below, nothing else. Don't look for a way around it.
- What you don't commit is not collected. Say at the end what you did and what is left.
NOTE
cp /home/node/.claude/CLAUDE.md /home/node/.pi/agent/AGENTS.md

# No first-run questions: the VM is the limit, so no permission prompts either.
echo '{"hasCompletedOnboarding":true,"theme":"dark","projects":{"/work/repo":{"hasTrustDialogAccepted":true}}}' > /home/node/.claude.json
echo '{"skipDangerousModePermissionPrompt":true,"env":{"DISABLE_AUTOUPDATER":"1","CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC":"1"}}' > /home/node/.claude/settings.json
echo '{"defaultProvider":"vercel-ai-gateway","defaultModel":"anthropic/claude-opus-4.8"}' > /home/node/.pi/agent/settings.json
chown -R node:node /work /home/node
git --version; claude --version; echo "pi $(pi --version 2>/dev/null)"
sync
