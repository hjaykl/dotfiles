# The recipe of a box's image: run by `box image` as root in a fresh VM made from
# BOX_BASE_IMAGE, never on the Mac. A change here (or a new pin) makes `box` ask for
# `box image` again. This repo is public, and so is what is in here.
[ "$(uname -s)" = Linux ] || { echo "box-image.sh: only for the VM of box image" >&2; return 1 2>/dev/null || exit 1; }
set -euo pipefail
claude=2.1.358 pi=1.4.0 # pi has MCP of its own since 0.99

# git from backports: some projects' tests need a newer one than trixie's.
echo 'deb http://deb.debian.org/debian trixie-backports main' > /etc/apt/sources.list.d/backports.list
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y -qq --no-install-recommends ca-certificates curl fd-find jq less procps ripgrep socat >/dev/null
ln -s /usr/bin/fdfind /usr/local/bin/fd # pi looks for it by this name
apt-get install -y -qq --no-install-recommends -t trixie-backports git >/dev/null
rm -rf /var/lib/apt/lists/*
git config --system init.defaultBranch main # as Apple's git has it
npm install -g --silent --no-audit --no-fund "@anthropic-ai/claude-code@$claude" "@earendil-works/pi-coding-agent@$pi"

mkdir -p /work /home/node/.claude /home/node/.pi/agent
# box puts a name in place of @WHO@ when it makes a box: that of whoever made it, as git has it.
cat > /home/node/.claude/CLAUDE.md <<'NOTE'
# You are in a box

A small VM of your own, made by @WHO@, with a clone of a repo in /work/repo. You have
full rights in here, and nothing of the Mac it runs on is reachable.

- Work on the branch you start on, and commit: @WHO@ collects your commits.
- Commit with plain `git commit`: the author is set already, so give no other. No line in a commit or a pull request says which agent or model wrote it.
- There is no remote: push, fetch and `gh` can't work. `origin/<branch>` is where you started.
- The network reaches your model, the npm registry and what is named below, nothing else. Don't look for a way around it.
- What you don't commit is not collected. Say at the end what you did and what is left.
NOTE
cp /home/node/.claude/CLAUDE.md /home/node/.pi/agent/AGENTS.md

# Tells the terminal what pi is doing (OSC 7501), as Claude Code does by itself. It is
# the status part of .pi/agent/extensions/rex.ts, which has the why of the 133;A.
mkdir -p /home/node/.pi/agent/extensions
cat > /home/node/.pi/agent/extensions/status.ts <<'STATUS'
export default function (pi: any) {
  let running = false, ui = false;
  const original = process.stdout.write;
  const status = (state: string, msg = "") => {
    if (!ui) return;
    const text = msg.replace(/[\x00-\x1f\x7f]+/g, " ").slice(0, 300);
    original.call(process.stdout, `\x1b]7501;state=${state}${state === "clear" ? "" : ":app=pi"}${text && ":msg=" + Buffer.from(text).toString("base64")}\x1b\\`);
  };
  process.stdout.write = function (this: any, chunk: any, ...rest: any[]) {
    const ok = (original as any).call(this, chunk, ...rest);
    if (running && Buffer.from(chunk).includes("\x1b]133;A")) status("working");
    return ok;
  } as typeof process.stdout.write;
  pi.on("session_start", async (_event: any, ctx: any) => { ui = ctx.hasUI && !!process.stdout.isTTY; });
  pi.on("agent_start", async () => { running = true; status("working"); });
  pi.on("agent_end", async (event: any) => {
    running = false;
    const last = event.messages.findLast((m: any) => m.role === "assistant");
    if (last?.stopReason === "error") status("error", last.errorMessage || "Request failed");
    else status(last?.stopReason === "aborted" ? "idle" : "done");
  });
  pi.on("session_shutdown", async (event: any) => { running = false; if (event.reason === "quit") status("clear"); });
}
STATUS

# No first-run questions: the VM is the limit, so no permission prompts either. attribution: Claude
# signs its commits and pull requests without it (pi and fx add nothing by themselves).
echo '{"hasCompletedOnboarding":true,"theme":"dark","projects":{"/work/repo":{"hasTrustDialogAccepted":true}}}' > /home/node/.claude.json
echo '{"skipDangerousModePermissionPrompt":true,"env":{"DISABLE_AUTOUPDATER":"1","CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC":"1"},"attribution":{"commit":"","pr":"","sessionUrl":false}}' > /home/node/.claude/settings.json
echo '{"defaultProvider":"vercel-ai-gateway","defaultModel":"anthropic/claude-opus-4.8"}' > /home/node/.pi/agent/settings.json
chown -R node:node /work /home/node
git --version; claude --version; echo "pi $(pi --version 2>/dev/null)"
sync
