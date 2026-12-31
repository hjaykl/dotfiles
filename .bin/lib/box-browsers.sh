# The recipe of the image for `box --browsers`: run by `box image --browsers` as root in a
# VM made from the plain image (box-image.sh), never on the Mac. A change here, or to the
# plain image, makes `box` ask for it again. This repo is public, and so is what is in here.
[ "$(uname -s)" = Linux ] || { echo "box-browsers.sh: only for the VM of box image" >&2; return 1 2>/dev/null || exit 1; }
set -euo pipefail
# The one place that names the browsers' version: box reads this line too. Each Playwright
# looks for its own builds of them, so it has to be the one Jacob's projects have.
playwright=1.66.1

# Playwright prints this folder when it doesn't find its browser, so its name says why.
# box sets the same for whatever runs in the VM.
export PLAYWRIGHT_BROWSERS_PATH="/opt/playwright-$playwright" DEBIAN_FRONTEND=noninteractive
npm install -g --silent --no-audit --no-fund "playwright@$playwright"
apt-get update -qq
apt-get install -y -qq --no-install-recommends libnss3-tools >/dev/null # certutil, for box
playwright install --with-deps chromium webkit > /tmp/install.log 2>&1 || { tail -30 /tmp/install.log >&2; exit 1; }
rm -rf /tmp/install.log /var/lib/apt/lists/*; apt-get clean

for note in /home/node/.claude/CLAUDE.md /home/node/.pi/agent/AGENTS.md; do cat >> "$note" <<NOTE; done

## Browsers

Chromium and WebKit are here, headless, those of Playwright $playwright: open the page you
made, click in it, and look at a picture of it.

- For a project without Playwright: \`import pw from "/usr/local/lib/node_modules/playwright/index.mjs"\`.
- Another version of Playwright says "Executable doesn't exist at $PLAYWRIGHT_BROWSERS_PATH/…", and
  can't download its own here. For your check, \`npm install --no-save playwright@$playwright\` (or
  \`@playwright/test@$playwright\`). Leave the version the project names as it is, and say so at the end.
- They draw on the processor, which is fine for ordinary pages. 3D (WebGL, WebGPU) isn't for
  here: a few frames a second, and WebGPU crashes Chromium. Don't judge or change 3D by what
  you see here. Say that it wasn't checked.
- They reach this box's own localhost and the sites the box may, nothing else.
NOTE
ls "$PLAYWRIGHT_BROWSERS_PATH"
sync
