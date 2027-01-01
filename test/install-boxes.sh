#!/usr/bin/env bash
# test/install-boxes.sh: install.sh in a temporary HOME, from a copy of this repo, with a fake of
# each program that installs or downloads. Boxes, their browser and the gateway come only on a Mac
# that has asked for them (~/.config/box/wanted). Nothing is fetched, and no VM is started.
set -uo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)" fails=0
tmp="$(cd "$(mktemp -d)" && pwd -P)"; trap 'rm -rf "$tmp"' EXIT
ok() { echo "ok   $1"; }
is() { if [ "$2" = "$3" ]; then ok "$1"; else echo "FAIL $1: got '$2', wanted '$3'"; fails=$((fails + 1)); fi; }

mkdir -p "$tmp/repo" "$tmp/bin"
git -C "$root" ls-files -z --cached --others --exclude-standard | (cd "$root" && tar -cf - --null -T -) | tar -xf - -C "$tmp/repo"
# Each says what it was called with. install.sh puts Homebrew's folder nowhere itself, so these come first.
for name in brew stow bat npm node claude hunk pi curl launchctl msb nvm jq; do
  printf '#!/bin/sh\necho "%s $*" >> "$CALLS"\n' "$name" > "$tmp/bin/$name"
done
# What it runs out of the repo, or of the home that stow would have linked: a fake too.
for f in install-npm.sh .bin/agent-trust .bin/box; do printf '#!/bin/sh\necho "%s $*" >> "$CALLS"\n' "${f##*/}" > "$tmp/repo/$f"; done
chmod +x "$tmp/bin"/* "$tmp/repo/install-npm.sh" "$tmp/repo/.bin/agent-trust" "$tmp/repo/.bin/box"
# The checksum of the gateway's program: that of an empty file, which curl's fake leaves.
sed -i '' "s/^AGENTGATEWAY_SHA256=.*/AGENTGATEWAY_SHA256=$(shasum -a 256 < /dev/null | cut -d' ' -f1)/" "$tmp/repo/.bin/lib/mcp-gateway-env.sh"
cat > "$tmp/bin/curl" <<'S'
#!/bin/sh
echo "curl $*" >> "$CALLS"
while [ $# -gt 1 ]; do [ "$1" != -o ] || : > "$2"; shift; done
S

install() { # a home's name
  export CALLS="$tmp/$1.calls"; : > "$CALLS"; mkdir -p "$tmp/$1/.bin"
  printf '#!/bin/sh\necho "mcp-gateway $*" >> "$CALLS"\n' > "$tmp/$1/.bin/mcp-gateway"; chmod +x "$tmp/$1/.bin/mcp-gateway"
  out="$(env -i HOME="$tmp/$1" CALLS="$CALLS" PATH="$tmp/bin:/usr/bin:/bin:/usr/sbin:/sbin" /bin/bash "$tmp/repo/install.sh" 2>&1 </dev/null)"; rc=$?
  printf '%s\n' "$out" > "$tmp/$1.out"
}
boxes() { grep -cE '^(box |mcp-gateway |launchctl |msb )|agentgateway|microsandbox' "$CALLS"; }
packages() { grep -c '^npm ci' "$CALLS"; }

install plain
is "on a Mac that hasn't asked, the install goes to its end" "$rc $(grep -c 'Bootstrap complete' <<< "$out")" "0 1"
[ "$rc" = 0 ] || printf '%s\n' "$out" | tail -5
is "  no microsandbox, no gateway" "$(boxes) $(ls -d "$tmp/plain/.microsandbox" "$tmp/plain/.local/share/mcp-gateway" "$tmp/plain/Library/LaunchAgents" 2>/dev/null)" "0 "
is "  no browser for boxes: the board's packages only" "$(packages)" 1
is "  and it says how to ask" "$(grep -c 'touch ~/.config/box/wanted' <<< "$out")" 1

mkdir -p "$tmp/asked/.config/box"; touch "$tmp/asked/.config/box/wanted"; install asked
is "on one that has asked, all three come" "$rc $(grep -cx 'box setup' "$CALLS") $(packages) $(grep -cx 'mcp-gateway setup' "$CALLS")" "0 1 2 1"
is "  the gateway's program with them" "$(grep -c 'curl .*agentgateway' "$CALLS") $(ls "$tmp/asked/.local/share/mcp-gateway")" "1 agentgateway"
[ $fails = 0 ] && echo "all passed" || { echo "$fails failed"; exit 1; }
