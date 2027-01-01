# The recipe of the image for `box fx`: run by `box image`, where this Mac's settings ask for
# fx, as root in a VM made from the plain image (or from the one with browsers), never on the
# Mac. It is on top of those, and not in them, so that they stay as they are for a Mac that
# doesn't ask. A change here makes `box` ask for it again. This repo is public, and so is what
# is in here.
[ "$(uname -s)" = Linux ] || { echo "box-fx.sh: only for the VM of box image" >&2; return 1 2>/dev/null || exit 1; }
set -euo pipefail
# One file of its release page. A new one: the checksum is beside it there, as .sha256.
fx=0.0.21 fx_sha256=4577b9ee7bdd052a4ff77301b7205ddf39fad1ad7060a1535e9a9b18ef015bfa

curl -fsSL -o /tmp/fx.tar.gz "https://github.com/vercel-labs/fx/releases/download/v$fx/fx-linux-aarch64.tar.gz" ||
  { echo "box-fx.sh: fx $fx couldn't be fetched" >&2; exit 1; }
echo "$fx_sha256  /tmp/fx.tar.gz" | sha256sum -c --status ||
  { echo "box-fx.sh: the fx $fx that came isn't the one that is pinned (its checksum is another), so it isn't used" >&2; exit 1; }
# Here and not in a folder of its own: fx runs commands in a login shell, which sets its own PATH.
tar -xzf /tmp/fx.tar.gz -C /usr/local/bin --no-same-owner fx
mkdir -p /usr/local/share/doc/fx; tar -xzf /tmp/fx.tar.gz -C /usr/local/share/doc/fx --no-same-owner LICENSE THIRD_PARTY_NOTICES.md
rm /tmp/fx.tar.gz

export DEBIAN_FRONTEND=noninteractive
apt-get update -qq; apt-get install -y -qq --no-install-recommends lsof >/dev/null # some projects' tests look for it
rm -rf /var/lib/apt/lists/*; apt-get clean

# The VM is the limit, so no permission prompts. It stays at this version, and leaves the
# terminal's own settings alone. What the other agents are told of their box, it is told too.
mkdir -p /home/node/.fx
cp /home/node/.claude/CLAUDE.md /home/node/.fx/AGENTS.md
echo '{"auto_upgrade":false,"rex_resume_rule":false,"rex_session_rename":false,"permission_mode":"full-access","yolo_acknowledged":true}' > /home/node/.fx/settings.json
chmod 700 /home/node/.fx; chown -R node:node /home/node/.fx
echo "fx $(HOME=/tmp/fx-look FX_AUTO_UPGRADE=0 fx --version)"; rm -rf /tmp/fx-look
sync
