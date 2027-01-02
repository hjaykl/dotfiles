#!/usr/bin/env bash
# test/box.sh: run .bin/box against a fake msb, in a temporary HOME. The fake
# keeps each "VM" as a folder and runs its commands there with the real git, so
# bundles really go in and come out. Checks what goes to msb (the network list,
# no token) with and without a settings file, that nothing reaches the repo before `box pull`, that pulling
# changes no checked-out file, and that `box rm` keeps the VM whenever a save
# fails or work is uncommitted. A real VM is not started.
#
# test/box.sh [GROUP]: the groups run at once, each in a temporary HOME of its own. box runs in
# the bash this runs in: `/bin/bash test/box.sh` is macOS's 3.2, `bash test/box.sh` the one on the PATH.
set -uo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
groups="in gateway settings signs refused out back limits browsers run program fx fx-settings fx-images wakes overlap rm keeps-work keeps-saves keeps-short lock alone setup login"
if [ $# -eq 0 ]; then
  logs="$(mktemp -d)"; trap 'rm -rf "$logs"' EXIT; pids=""; failed=0
  for g in $groups; do "$BASH" "$0" "$g" > "$logs/$g" 2>&1 & pids="$pids $!"; done
  for p in $pids; do wait "$p" || failed=1; done
  for g in $groups; do cat "$logs/$g"; done
  [ $failed = 0 ] && echo "all passed, in bash $BASH_VERSION" || { echo "some failed"; exit 1; }
  exit
fi
group="$1"
case " $groups " in *" $group "*) ;; *) echo "no group $group: $groups" >&2; exit 2 ;; esac
box="$root/.bin/box" fails=0
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
tmp="$(cd "$tmp" && pwd -P)"
export HOME="$tmp/home" FAKE="$tmp/fake" BOX_MSB="$tmp/bin/msb"
export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL="$tmp/gitconfig"
unset XDG_CONFIG_HOME XDG_STATE_HOME BOX_HOME MSB_HOME MSB_SECRET_STORE GIT_DIR GIT_WORK_TREE REX_BLOCK
token="sk-ant-oat-THIS-IS-THE-TOKEN"
export OSC7577_TOKEN=rex-token-stays-out
mkdir -p "$HOME" "$FAKE" "$tmp/bin"; ln -s "$BASH" "$tmp/bin/bash" # what box's first line finds
git config --file "$GIT_CONFIG_GLOBAL" user.name "Test Person"
git config --file "$GIT_CONFIG_GLOBAL" user.email test@example.invalid
git config --file "$GIT_CONFIG_GLOBAL" init.defaultBranch main

# --- The fake msb -----------------------------------------------------------
cat > "$tmp/bin/msb" <<'FAKE_MSB'
#!/usr/bin/env bash
# VMs: $FAKE/vm/<name>/{state,root}. Every call is a line in $FAKE/calls.
# $FAKE/fail holds a word: a call whose arguments contain it fails.
set -uo pipefail
printf '%s\n' "$(printf '<%s>' "$@" | tr '\n' ' ')" >> "$FAKE/calls"
if [ -s "$FAKE/fail" ]; then case "$*" in *"$(cat "$FAKE/fail")"*) echo "fake msb: told to fail" >&2; exit 1 ;; esac; fi
vm="$FAKE/vm"; mkdir -p "$vm"
guest() { # name words...: run them with the guest's paths inside its folder
  local r="$vm/$1/root" a out=(); shift
  for a in "$@"; do
    a="${a//\/work\/repo/$r/work/repo}"; a="${a//\/home\/node/$r/home/node}"; a="${a//\/in.bundle/$r/in.bundle}"
    out+=("$a")
  done
  (cd "$r" && HOME="$r/home/node" "${out[@]}")
}
linger() { [ ! -e "$FAKE/linger" ] || { sleep 20 </dev/null >/dev/null 2>&1 & echo $! > "$FAKE/linger"; }; } # as a VM's own process does
case "$1" in
  --version) echo "msb $(cat "$FAKE/version" 2>/dev/null)" ;;
  secret) case "$2" in
    set) mkdir -p "$FAKE/store"; cat > "$FAKE/store/$(printf %s "$4" | tr / _)" ;;
    status) cat "$FAKE/store-status" 2>/dev/null || echo '{"mode":"keyring"}' ;; esac ;;
  run)
    linger; shift; name="" copy="" conf=""
    while [ $# -gt 0 ] && [ "$1" != -- ]; do case "$1" in
      -n) name="$2"; shift ;; --copy-file) copy="$2"; shift ;; --secret-conf) conf="$2"; shift ;; esac; shift; done
    mkdir -p "$vm/$name/root/work" "$vm/$name/root/home/node" "$vm/$name/logs"
    [ ! -d "$FAKE/image-home" ] || cp -R "$FAKE/image-home/." "$vm/$name/root/home/node/"
    [ -z "$conf" ] || cp "$conf" "$FAKE/secret-conf"
    echo Running > "$vm/$name/state"
    while [ -e "$FAKE/hold-run" ]; do sleep 0.05; done
    [ -z "$copy" ] || cp "${copy%%:*}" "$vm/$name/root${copy#*:}" ;;
  start) linger; while [ -e "$FAKE/hold-start" ]; do sleep 0.05; done; sleep 0.1; [ -d "$vm/${!#}" ] || exit 1; echo Running > "$vm/${!#}/state" ;;
  stop) echo Stopped > "$vm/${!#}/state" ;;
  rm) rm -rf "${vm:?}/${!#}" ;;
  ls) for d in "$vm"/*/; do [ ! -d "$d" ] || printf '{"name":"%s","status":"%s"}\n' "$(basename "$d")" "$(cat "$d/state")"; done | jq -s . ;;
  snap) case "$2" in ls) cat "$FAKE/snaps" 2>/dev/null || printf '[{"name":"x"}]\n' ;; *) ;; esac ;;
  exec)
    shift; while [ $# -gt 0 ]; do case "$1" in -u | -w | -e) shift 2 ;; -*) shift ;; *) break ;; esac; done
    name="$1"; shift; [ "$1" = -- ] && shift
    [ "$(cat "$vm/$name/state" 2>/dev/null)" = Running ] || { echo "not running" >&2; exit 1; }
    case "$1" in
      bash | socat | node) # the image's recipe; the socket and the port, which this can't have
        case "$*" in *"$(cat "$FAKE/recipe-says" 2>/dev/null || echo nothing-of-it)"*) echo "its own words" >&2; exit 1 ;; esac ;;
      env) printf '%s\n' "$*" >> "$FAKE/agent" ;; # fx
      claude | pi)
        printf '%s\n' "$*" >> "$FAKE/agent"
        cat "$FAKE/log" > "$vm/$name/logs/runtime.log" 2>/dev/null
        while [ -e "$FAKE/hold" ]; do sleep 0.1; done
        if [ -s "$FAKE/edit" ]; then f="$(cat "$FAKE/edit")"; { sed 1q "$f"; echo "# it's longer now, with a quote left open"; sed 1d "$f"; } > "$f.new"; cat "$f.new" > "$f"; fi
        exit 0 ;;
      *)
        # $FAKE/short: "BYTES word": a command with that word in it gives that many bytes, and exit 0.
        read -r bytes word < "$FAKE/short" 2>/dev/null || word=""
        if [ -n "$word" ]; then case "$*" in *"$word"*) guest "$name" "$@" | { head -c "$bytes"; cat >/dev/null; }; exit 0 ;; esac; fi
        case "$*" in *"[ ! -S /run/"*".sock ]"*) exit 0 ;; esac
        guest "$name" "$@" ;;
    esac ;;
esac
FAKE_MSB
chmod +x "$tmp/bin/msb"
# 32 GB unless a test says otherwise.
cat > "$tmp/bin/sysctl" <<'S'
#!/bin/sh
case "$*" in *ncpu*) echo 12 ;; *) cat "$FAKE/memsize" ;; esac
S
# Names and where they are: "name address" a line in $FAKE/dns. Not the network's.
cat > "$tmp/bin/dscacheutil" <<'S'
#!/bin/sh
awk -v n="${5}" '$1 == n { print "name: " n; print ($2 ~ /:/ ? "ipv6_address: " : "ip_address: ") $2 }' "$FAKE/dns"
S
# The real one, or what $FAKE/pgrep says it exits with.
cat > "$tmp/bin/pgrep" <<'S'
#!/bin/sh
[ ! -s "$FAKE/pgrep" ] || exit "$(cat "$FAKE/pgrep")"
exec /usr/bin/pgrep "$@"
S
# The real one, but with $FAKE/hold-mkdir a box's folder is made and mkdir isn't done yet.
cat > "$tmp/bin/mkdir" <<'S'
#!/bin/sh
/bin/mkdir "$@" || exit
case "$*" in */box/*-*-*-*-*[0-9a-f]) while [ -e "$FAKE/hold-mkdir" ]; do sleep 0.05; done ;; esac
S
chmod +x "$tmp/bin/mkdir" "$tmp/bin/sysctl" "$tmp/bin/dscacheutil" "$tmp/bin/pgrep"; : > "$FAKE/dns"; export PATH="$tmp/bin:$PATH"
echo 34359738368 > "$FAKE/memsize"
# A token anything could leak from: the environment is where one would be.
export CLAUDE_CODE_OAUTH_TOKEN="$token" AI_GATEWAY_API_KEY="$token"
export ANTHROPIC_API_KEY='$MSB_ANTHROPIC_API_KEY' # what msb puts in the VM

# --- Helpers ----------------------------------------------------------------
ok() { echo "ok   $1"; }
bad() { echo "FAIL $1"; fails=$((fails + 1)); }
is() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1: got '$2', wanted '$3'"; fi; }
has() { case "$2" in *"$3"*) ok "$1" ;; *) bad "$1: no '$3' in: $2" ;; esac; }
run() { # words...: box in the repo; $out, $rc
  out="$(cd "$repo" && "$box" "$@" 2>&1 </dev/null)"; rc=$?
  printf '%s\n' "$out" >> "$tmp/all-output"
}
fresh() { # a repo with two commits, an uncommitted edit and an ignored file; no boxes
  rm -rf "$FAKE/vm" "$HOME/.local" "$tmp/repo"; : > "$FAKE/calls"; : > "$FAKE/agent"; : > "$FAKE/fail"; : > "$FAKE/short"; : > "$FAKE/pgrep"
  repo="$tmp/repo"; git init -q "$repo"
  echo one > "$repo/a.txt"; echo .env > "$repo/.gitignore"; git -C "$repo" add .; git -C "$repo" commit -qm one
  echo two >> "$repo/a.txt"; git -C "$repo" commit -qam two
  echo edited >> "$repo/a.txt"; echo SECRET=1 > "$repo/.env"
}
snapshot() { # everything in the repo a box could change
  git -C "$repo" for-each-ref; git -C "$repo" status --porcelain; git -C "$repo" symbolic-ref HEAD
  (cd "$repo" && find . -path ./.git -prune -o -type f -exec shasum {} +; find .git/hooks .git/config -type f -exec shasum {} +)
}
objects() { git -C "$repo" cat-file --batch-all-objects --batch-check | sort; }
new_box() { run "$@"; id="$(ls "$HOME/.local/state/box" | head -1)"; g="$FAKE/vm/box-$id/root"; w="$g/work/repo"; }
work() { echo "$1" > "$w/$1.txt"; git -C "$w" add .; git -C "$w" commit -qm "$1"; } # a commit in the box
talk() { mkdir -p "$g/home/node/.claude/projects/-work-repo"; echo '{"said":"hi"}' > "$g/home/node/.claude/projects/-work-repo/$id.jsonl"; }
vm() { [ -d "$FAKE/vm/box-$id" ] && echo kept || echo gone; }
arg_after() { # flag: the word after it in the `run` call
  grep '^<run>' "$FAKE/calls" | sed "s/.*<$1><\([^>]*\)>.*/\1/"
}

keeps() { # name: rm must fail and leave the VM
  run rm "$id"; is "$1" "$rc $(vm)" "1 kept"
  is "  and never asks msb to delete" "$(grep -c '^<rm>' "$FAKE/calls")" 0
}

settings() { mkdir -p "$HOME/.config/box"; cat > "$HOME/.config/box/settings.json"; }
logins() { tr -s ' \n' ' ' < "$FAKE/secret-conf"; }
refused() { # name, words the reason has; the settings on stdin
  settings; : > "$FAKE/calls"; run "${kind:-claude}" hi
  is "refused: $1" "$rc $(grep -c '^<run>' "$FAKE/calls") $(ls "$HOME/.local/state/box" 2>/dev/null)" "1 0 "
  has "  and says why" "$out" "$2"
}

case "$group" in
settings) # --- A machine's own settings
fresh; settings <<'S'
{ "claude": { "address": "https://models.example.com/anthropic/", "variable": "ANTHROPIC_API_KEY", "headers": ["x-api-key"], "login": "box/claude-two", "model": "claude-other" },
  "pi": { "address": "https://api.copilot.example", "variable": "COPILOT_GITHUB_TOKEN", "headers": ["authorization"], "login": "box/copilot", "model": "github-copilot/some/model" },
  "registry": { "address": "https://npm.example.com/team", "login": "box/npm" },
  "reach": ["docs.example.com", "https://files.example.com:8443", "docs.example.com"] }
S
new_box claude hi
is "claude works with another address, login and registry" "$rc" 0
is "the network list is exactly those" "$(arg_after --net-rule)" "allow@models.example.com:tcp:443,allow@npm.example.com:tcp:443,allow@docs.example.com:tcp:443,allow@files.example.com:tcp:8443"
is "all else is refused" "$(arg_after --net-default)" deny
is "one list, and no private address" "$(grep '^<run>' "$FAKE/calls" | grep -oE '<--(net-rule|no-dns-rebind-protection|net|net-default-[a-z]+)>' | tr -d '\n')" "<--net-rule>"
has "the other port is looked into too" "$(grep '^<run>' "$FAKE/calls")" "<--tls-intercept><--tls-intercept-port><443><--tls-intercept-port><8443>"
is "exactly those logins, each for its own address" "$(logins)" "ANTHROPIC_API_KEY: value: store: box/claude-two allow: [models.example.com] substitution: headers: true header_fields: [x-api-key] BOX_NPM_LOGIN: value: store: box/npm allow: [npm.example.com] substitution: headers: true header_fields: [authorization] "
is "claude is told the address and model" "$(jq -r '.env.ANTHROPIC_BASE_URL, .model' "$g/home/node/.claude/settings.json" | xargs)" "https://models.example.com/anthropic claude-other"
is "and doesn't ask about the key" "$(jq -r '.customApiKeyResponses.approved[]' "$g/home/node/.claude.json")" "SB_ANTHROPIC_API_KEY"
is "npm is told its registry, with a placeholder" "$(cat "$g/home/node/.npmrc")" "$(printf 'registry=https://npm.example.com/team/\n//npm.example.com/team/:_authToken=${BOX_NPM_LOGIN}')"
has "the agent is told what else it reaches" "$(cat "$g/home/node/.claude/CLAUDE.md")" "- files.example.com:8443"
echo '{"claude":' > "$HOME/.config/box/settings.json"; run --resume "$id"
is "a box that is there doesn't need the file" "$rc" 0
echo "start" > "$FAKE/fail"; run --resume "$id"; has "and names its own logins when it doesn't start" "$out" "secret set box/claude-two"
fresh; settings <<'S'
{ "pi": { "address": "https://api.copilot.example", "variable": "COPILOT_GITHUB_TOKEN", "headers": ["authorization"], "login": "box/copilot", "model": "github-copilot/some/model" } }
S
new_box pi hi
is "pi too, with the public registry" "$rc $(arg_after --net-rule)" "0 allow@api.copilot.example:tcp:443,allow@registry.npmjs.org:tcp:443"
is "pi is told the provider, model and address" "$(jq -r '.defaultProvider, .defaultModel' "$g/home/node/.pi/agent/settings.json" | xargs) $(jq -c . "$g/home/node/.pi/agent/models.json")" 'github-copilot some/model {"providers":{"github-copilot":{"baseUrl":"https://api.copilot.example"}}}'
fresh; new_box claude hi
is "what the file leaves out is as without it" "$(arg_after --net-rule)$(logins)" "allow@api.anthropic.com:tcp:443,allow@registry.npmjs.org:tcp:443CLAUDE_CODE_OAUTH_TOKEN: value: store: box/claude allow: [api.anthropic.com] substitution: headers: true header_fields: [authorization] "
is "  and nothing is written inside" "$(ls -A "$g/home/node")" ""
# A private address, named as allowed: first, then no other private one, then the rest.
echo "npm.example.com 10.1.2.3" > "$FAKE/dns"
fresh; settings <<'S'
{ "registry": { "address": "https://npm.example.com:8443" }, "private": ["NPM.example.com:8443"] }
S
new_box claude hi
is "a private address the file names is reached, and no other" "$rc $(arg_after --net-rule)" "0 allow@npm.example.com:tcp:8443,deny@private,deny@100.64.0.0/10,deny@link-local,deny@loopback,deny@meta,allow@api.anthropic.com:tcp:443"
has "  and msb gives its address" "$(grep '^<run>' "$FAKE/calls")" "<--no-dns-rebind-protection>"
is "a registry without a login gets none" "$(grep -c BOX_NPM_LOGIN "$FAKE/secret-conf") $(cat "$g/home/node/.npmrc")" "0 registry=https://npm.example.com:8443/"
fresh; echo '{"private":["api.anthropic.com:443"]}' | settings; new_box claude hi
has "the usual address can be a private one too" "$(arg_after --net-rule)" "allow@api.anthropic.com:tcp:443,deny@private"
# A proxy that opens HTTPS.
is "no other root is believed unless the file says so" "$(grep -cE '<--(tls-upstream|tls-no-verify|trust-host|insecure)' "$FAKE/calls")" 0
fresh; echo '-----BEGIN CERTIFICATE-----' > "$HOME/root of proxy.pem"; echo '{"proxy_root":"~/root of proxy.pem"}' | settings; new_box claude hi
is "the proxy's root is believed, on the way out only" "$(arg_after --tls-upstream-ca-cert) $(grep -cE '<--(tls-no-verify|trust-host|insecure)' "$FAKE/calls")" "$HOME/root of proxy.pem 0"
is "  and the network list is as ever" "$(arg_after --net-rule)" "allow@api.anthropic.com:tcp:443,allow@registry.npmjs.org:tcp:443"
: > "$FAKE/calls"; echo "snap ls box-image" > "$FAKE/fail"; run image
is "box image believes it too, msb in between" "$rc $(grep -c "^<pull>.*<--ca-certs><$HOME/root of proxy.pem>" "$FAKE/calls") $(arg_after --tls-upstream-ca-cert) $(grep -c '^<run>.*<--tls-intercept>' "$FAKE/calls")" "0 1 $HOME/root of proxy.pem 1"
rm "$HOME/.config/box/settings.json"; : > "$FAKE/calls"; run image
is "without the file, box image is as it was" "$rc $(grep -c '^<run>' "$FAKE/calls") $(grep -cE '^<pull>|<--tls' "$FAKE/calls")" "0 1 0"
;;
signs) # --- No line of Claude's own in a commit or a pull request
mkdir -p "$FAKE/image-home/.claude"
sed -n "s/^echo '\(.*\)' > \/home\/node\/.claude\/settings.json$/\1/p" "$root/.bin/lib/box-image.sh" > "$FAKE/image-home/.claude/settings.json"
quiet='{"commit":"","pr":"","sessionUrl":false}'
fresh; new_box claude hi; is "the image's settings turn off all three" "$rc $(jq -c .attribution "$g/home/node/.claude/settings.json")" "0 $quiet"
fresh; settings <<< '{"claude":{"address":"https://models.example.com","variable":"ANTHROPIC_API_KEY","headers":["x-api-key"],"login":"box/claude-two","model":"m"}}'
new_box claude hi; is "  beside a Mac's own address and model" "$rc $(jq -c '.attribution, .model' "$g/home/node/.claude/settings.json" | xargs -0)" "0 $quiet
\"m\""
;;
refused) # --- Settings that can't be used: nothing is started
fresh; : > "$FAKE/secret-conf"; mkdir -p "$HOME/.local/state/box"
printf '%s\n' "vpn.example.com 10.1.2.3" "tail.example.com 100.85.1.2" "six.example.com fd12::1" "both.example.com 192.0.2.1" "both.example.com 192.168.1.4" > "$FAKE/dns"
refused "a wildcard" "wildcard" <<< '{"reach":["*.example.com"]}'
refused "plain http" "plain http" <<< '{"registry":{"address":"http://npm.example.com"}}'
refused "another scheme" "isn't https" <<< '{"reach":["ftp://files.example.com"]}'
for h in vpn tail six both; do
  refused "a private address ($h)" 'add "'$h'.example.com:443" to "private"' <<< '{"reach":["'$h'.example.com"]}'
done
refused "a private address, when another port of it is named" 'add "vpn.example.com:443"' <<< '{"reach":["vpn.example.com"],"private":["vpn.example.com:8443"]}'
for h in localhost printer.local db.internal; do refused "a local name ($h)" "not a public site" <<< '{"reach":["'$h'"]}'; done
for h in 10.0.0.5 8.8.8.8 '[::1]'; do refused "a number ($h)" "is a number" <<< '{"reach":["'$h'"]}'; done
for h in 0x7f000001 intranet a..example.com 'user@example.com' 'a.example.com,allow@public'; do refused "no site's name ($h)" "full name" <<< '{"reach":["'$h'"]}'; done
refused "a proxy's root that isn't there" "no certificate" <<< '{"proxy_root":"/nowhere/root.pem"}'
refused "a port that is none" "no usable port" <<< '{"reach":["a.example.com:443:tcp"]}'
refused "a path where a whole site is meant" "leave out /only" <<< '{"reach":["a.example.com/only"]}'
refused "a setting there isn't" 'no setting "raech"' <<< '{"raech":["a.example.com"]}'
refused "an agent with its login left out" "claude.login is missing" <<< '{"claude":{"address":"https://a.example.com","variable":"X","headers":["x-api-key"]}}'
refused "every header" "claude.headers is missing or not usable" <<< '{"claude":{"address":"https://a.example.com","variable":"X","headers":["*"],"login":"l"}}'
refused "a file that isn't JSON" "can't be used" <<< '{"reach":'
kind=pi; refused "pi with no provider for its model" "provider/model" <<< '{"pi":{"address":"https://a.example.com","variable":"X","headers":["x"],"login":"l","model":"m"}}'
rm "$HOME/.config/box/settings.json"; ln -s "$HOME/gone.json" "$HOME/.config/box/settings.json"; run claude hi
is "a link to a file that is gone isn't no file" "$rc $(grep -c '^<run>' "$FAKE/calls")" "1 0"
;;
in) # --- Code in
fresh; before="$(snapshot)"; objs="$(objects)"; new_box claude "fix it"
is "box claude works" "$rc" 0
has "says that uncommitted changes stay behind" "$out" "uncommitted"
is "the box has the committed file only" "$(cat "$w/a.txt")" "$(printf 'one\ntwo')"
is "and no ignored file" "$(ls "$w/.env" 2>/dev/null)" ""
is "its own branch" "$(git -C "$w" symbolic-ref --short HEAD)" "box/$id"
is "full history" "$(git -C "$w" rev-list --count HEAD)" 2
is "origin/main to diff against" "$(git -C "$w" rev-parse origin/main)" "$(git -C "$repo" rev-parse main)"
is "commits carry his name" "$(git -C "$w" config user.name) $(git -C "$w" config user.email)" "Test Person test@example.invalid"
# What git goes by before all settings, one typed with -c too. For each agent, and when it is back.
whose() { grep -- '^<exec><-t>' "$FAKE/calls" | grep -oE '<GIT_[A-Z_]+=[^>]*>' | sort | tr -d '\n'; }
him="<GIT_AUTHOR_EMAIL=test@example.invalid><GIT_AUTHOR_NAME=Test Person><GIT_COMMITTER_EMAIL=test@example.invalid><GIT_COMMITTER_NAME=Test Person>"
is "  and so does the agent's environment" "$(whose)" "$him"
git -C "$repo" config user.name Another; : > "$FAKE/calls"; run --resume "$id"; is "  the same when it is resumed" "$rc $(whose)" "0 $him"
rm "$HOME/.local/state/box/$id/author"; : > "$FAKE/calls"; run --resume "$id"; is "  and a box from before that was kept still opens" "$rc $(whose)" "0 "
git -C "$repo" config --unset user.name
is "no bundle left inside" "$(ls "$g/in.bundle" 2>/dev/null)" ""
if git -C "$w" fetch -q 2>/dev/null || git -C "$w" push -q origin HEAD 2>/dev/null; then bad "push and fetch fail"; else ok "push and fetch fail"; fi
has "the agent has full rights and the box's id" "$(cat "$FAKE/agent")" "claude --dangerously-skip-permissions --session-id $id fix it"
for words in "claude fix the bug" "pi fix it" "--resume $id go on"; do
  : > "$FAKE/calls"; run $words
  is "an unquoted message is refused, before anything starts: $words" "$rc $(grep -cE '^<(run|start|exec)>' "$FAKE/calls")" "1 0"
done
fresh; new_box claude "fix it" --model opus
has "an option after the message passes through" "$(cat "$FAKE/agent")" "--session-id $id fix it --model opus"
fresh; new_box claude --model opus "fix it"
has "and before it" "$(cat "$FAKE/agent")" "--session-id $id --model opus fix it"
is "the network list is exact" "$(arg_after --net-rule)" "allow@api.anthropic.com:tcp:443,allow@registry.npmjs.org:tcp:443"
is "all else is refused" "$(arg_after --net-default)" deny
has "4 GB and 4 cores" "$(grep '^<run>' "$FAKE/calls")" "<-c><4><-m><4G>"
is "no folder, port or socket shared" "$(grep -cE '<(-v|--volume|--mount-[a-z]*|-p|--port|--vsock|--trust-host-cas|--net)>' "$FAKE/calls")" 0
is "the login is named, not given" "$(tr -s ' \n' ' ' < "$FAKE/secret-conf")" "CLAUDE_CODE_OAUTH_TOKEN: value: store: box/claude allow: [api.anthropic.com] substitution: headers: true header_fields: [authorization] "
;;
gateway) # --- This Mac's mcp-gateway
with() { mkdir -p "$HOME/.local/state/mcp-gateway"; printf '%s\n' "implementer true aa" "reviewer true bb" "lead false cc" > "$HOME/.local/state/mcp-gateway/hashes"; }
box_id() { id="$(ls "$HOME/.local/state/box" | head -1)"; g="$FAKE/vm/box-$id/root"; }
fresh; run claude hi; box_id
is "without one a box starts, and says so" "$rc $(grep -c 'no mcp-gateway' <<< "$out") $(grep -c host "$FAKE/secret-conf")" "0 1 0"
fresh; with; run claude hi; box_id
is "with one, that port of this Mac is reached, and no other" "$rc $(arg_after --net-rule)" "0 allow@host:tcp:17760,allow@api.anthropic.com:tcp:443,allow@registry.npmjs.org:tcp:443"
is "  not looked into as https" "$(grep -c 'tls-intercept-port' "$FAKE/calls")" 0
has "the role's key is named, not given" "$(logins)" "BOX_MCP_KEY: value: store: mcp-role/implementer allow: [host.microsandbox.internal] substitution: headers: true header_fields: [authorization] require_tls_identity: false"
is "  and only it goes over plain http" "$(grep -c require_tls_identity "$FAKE/secret-conf")" 1
is "claude is told of it, with a placeholder" "$(jq -c '.mcpServers.tools' "$g/home/node/.claude.json")" '{"url":"http://host.microsandbox.internal:17760/mcp","headers":{"Authorization":"Bearer ${BOX_MCP_KEY}","X-Agent":"box/'"$id"' main"},"type":"http"}'
has "  and in words" "$(cat "$g/home/node/.claude/CLAUDE.md")" 'server "tools"'
fresh; with; run pi --role reviewer --memory 8G hi; box_id
is "pi too, in another role" "$rc $(jq -r '.mcpServers.tools | .url, .exposure' "$g/home/node/.pi/agent/mcp.json" | xargs) $(grep -c 'store: mcp-role/reviewer' "$FAKE/secret-conf")" "0 http://host.microsandbox.internal:17760/mcp direct 1"
fresh; with; echo '{"private":["api.anthropic.com:443"]}' | settings; run claude hi
has "beside a private site it comes before what is denied" "$(arg_after --net-rule)" "allow@host:tcp:17760,allow@api.anthropic.com:tcp:443,deny@private"
rm "$HOME/.config/box/settings.json"
# One on another machine, at home and so on a private address.
elsewhere() { mkdir -p "$HOME/.config/mcp-gateway"; echo '{"gateway":"https://mcp.example.com/mcp"}' > "$HOME/.config/mcp-gateway/local.json"; }
fresh; with; elsewhere; run claude hi; box_id
is "a gateway elsewhere: that name and port, and nothing else that is private" "$rc $(arg_after --net-rule)" "0 allow@mcp.example.com:tcp:443,deny@private,deny@100.64.0.0/10,deny@link-local,deny@loopback,deny@meta,allow@api.anthropic.com:tcp:443,allow@registry.npmjs.org:tcp:443"
has "  the role's key goes there only, and over https only" "$(logins)" "BOX_MCP_KEY: value: store: mcp-role/implementer allow: [mcp.example.com] substitution: headers: true header_fields: [authorization] "
is "  and nothing over plain http" "$(grep -c require_tls_identity "$FAKE/secret-conf")" 0
is "  and claude is told its address" "$(jq -r '.mcpServers.tools | .url, .headers.Authorization' "$g/home/node/.claude.json" | xargs)" 'https://mcp.example.com/mcp Bearer ${BOX_MCP_KEY}'
rm "$HOME/.config/mcp-gateway/local.json"
for r in lead nobody; do fresh; with; run claude --role $r hi; is "a role that is no box's is refused: $r" "$rc $(grep -c '^<run>' "$FAKE/calls")" "1 0"; done
;;
out) # --- Code out
fresh; before="$(snapshot)"; objs="$(objects)"; new_box claude; talk; work new
is "nothing in the repo before pull" "$(snapshot)$(objects)" "$before$objs"
files() { snapshot | grep -v "refs/heads/box/"; }
run pull "$id"; is "box pull works" "$rc" 0
is "pull makes the branch" "$(git -C "$repo" rev-parse "box/$id")" "$(git -C "$w" rev-parse HEAD)"
is "pull changes no checked-out file, other branch, hook or config" "$(files)" "$before"
work newer; run pull "${id%%-*}"
is "pull again, by the start of the id" "$(git -C "$repo" rev-parse "box/$id")" "$(git -C "$w" rev-parse HEAD)"
git -C "$w" commit -q --amend -m rewritten; old="$(git -C "$repo" rev-parse "box/$id")"; run pull "$id"
is "rewritten history doesn't replace the branch" "$rc $(git -C "$repo" rev-parse "box/$id")" "1 $old"
fresh; new_box claude; run pull "$id"
is "nothing to pull is said, not an error" "$rc $(git -C "$repo" branch --list 'box/*')" "0 "
;;
back) # --- Coming back
fresh; new_box claude
seq="$(printf '%s' "$out" | tr -d '\r' | grep -a -o '7577;[^\\]*' | head -1)"
argv="$(printf '%s' "$seq" | sed 's/.*argv=\([^:]*\).*/\1/')"
is "Rex is told box --resume <id>" "$(IFS=,; for a in $argv; do printf '%s' "$a" | base64 -D; printf ' '; done)" "$box --resume $id "
is "a finished agent's VM is stopped, and kept" "$(cat "$FAKE/vm/box-$id/state")" Stopped
talk; : > "$FAKE/agent"; run --resume "$id" "go on"
is "resume starts it again, in its conversation" "$rc $(cat "$FAKE/agent")" "0 claude --dangerously-skip-permissions --resume $id go on"
run --resume 11111111-1111-1111-1111-111111111111; is "an unknown id is refused" "$rc" 1
run ls; has "ls shows it" "$out" "$id"
# Two at once: the second is refused, and the first goes on.
touch "$FAKE/hold"; (run --resume "$id" "first"; echo "$rc" > "$tmp/first") & held=$!
# Until the first is past its own call, and not only there: that is a line in $FAKE/calls too.
for i in $(seq 1 100); do grep -q first "$FAKE/agent" && break; sleep 0.1; done
: > "$FAKE/calls"; run --resume "$id" "second"
is "a second --resume is refused, and touches nothing" "$rc $(grep -cE '^<(start|stop|exec|rm)>' "$FAKE/calls")" "1 0"
has "  and says why" "$out" "an agent is still at work"
is "  and the first goes on" "$(cat "$FAKE/vm/box-$id/state") $(kill -0 $held && echo there)" "Running there"
rm -f "$FAKE/hold"; wait $held; is "  to its own end" "$(cat "$tmp/first") $(grep -c second "$FAKE/agent")" "0 0"
echo 2 > "$FAKE/pgrep"; run --resume "$id"; is "nor when it can't tell" "$rc $(grep -c 't tell whether' <<< "$out")" "1 1"; : > "$FAKE/pgrep"
# What msb logs of refusals (0.8.7's own lines): a faked name keeps its address.
cat > "$FAKE/log" <<'LOG'
2026-12-31T13:35:04.082140Z DEBUG microsandbox_network::engine::dns::forwarder: DNS query denied by network policy domain=example.com
2026-12-31T13:35:04.082214Z DEBUG microsandbox_network::engine::dns::forwarder: DNS query denied by network policy domain=example.com
2026-12-31T13:35:05.000000Z DEBUG microsandbox_network::engine::tls::proxy: TLS egress denied by domain policy sni=registry.npmjs.org dst=192.0.2.7:443
LOG
mkdir -p "$HOME/.microsandbox"; ln -s "$FAKE/vm" "$HOME/.microsandbox/sandboxes"; run --resume "$id"
has "refusals are listed, a faked name with its address" "$out" "refused: example.com, registry.npmjs.org at 192.0.2.7:443 ("
has "and it says what isn't listed" "$out" "mostly not listed"
# A pull can change box while one is open: here, while its agent runs.
cp -R "$root/.bin" "$tmp/bin2"; echo "$tmp/bin2/box" > "$FAKE/edit"; box="$tmp/bin2/box"; run --resume "$id"
is "box can be changed while it is open" "$rc $(printf '%s\n' "$out" | grep -c -e EOF -e syntax -e 'not found')" "0 0"
;;
limits) # --- pi, memory, one at a time
fresh; new_box pi --memory 8G hello
is "pi's network list is exact" "$(arg_after --net-rule)" "allow@ai-gateway.vercel.sh:tcp:443,allow@registry.npmjs.org:tcp:443"
has "--memory" "$(grep '^<run>' "$FAKE/calls")" "<-m><8G>"
is "pi keeps the box's id" "$(cat "$FAKE/agent")" "pi --approve --session-id $id hello"
fresh; new_box claude --cores=12 --memory 8G hello; has "--cores" "$(grep '^<run>' "$FAKE/calls")" "<-c><12><-m><8G>"
has "  and the agent gets its own words only" "$(cat "$FAKE/agent")" "--session-id $id hello"
fresh; echo 17179869184 > "$FAKE/memsize"; new_box claude; echo Running > "$FAKE/vm/box-$id/state"
run claude; is "one at a time on a 16 GB Mac" "$rc $(grep -c '^<run>' "$FAKE/calls")" "1 1"
has "and it names the one running" "$out" "$id"
echo 34359738368 > "$FAKE/memsize"; run claude; is "more on a bigger one" "$rc" 0
;;
browsers) # --- With browsers, for who asks
images() { grep "^<$1>" "$FAKE/calls" | grep -oE 'box-(image|browsers)-[0-9a-f]+' | sed 's/-[0-9a-f]*$//' | xargs; }
version="$(sed -n 's/^playwright=//p' "$root/.bin/lib/box-browsers.sh")"
has "their version is named" "$version" "."
is "  and in that place only" "$(grep -rlF "$version" "$root/.bin/box" "$root/.bin/lib" "$root/.agents/skills/dotfiles")" "$root/.bin/lib/box-browsers.sh"
printf '#!/bin/sh\necho "$@" >> "$FAKE/certutil"\n' > "$tmp/bin/certutil"; chmod +x "$tmp/bin/certutil"; : > "$FAKE/certutil"
echo "snap ls box-browsers" > "$tmp/none"
fresh; cp "$tmp/none" "$FAKE/fail"; new_box claude hi
is "without --browsers: the plain image, and nothing of them" "$rc $(images run) $(grep -c PLAYWRIGHT "$FAKE/calls") $(wc -l < "$FAKE/certutil" | tr -d ' ') $(grep -ci playwright <<< "$out")" "0 box-image 0 0 0"
for words in "claude --browsers" "pi --memory 8G --browsers"; do
  fresh; new_box $words "fix it" --model m
  is "$words: the image with them" "$rc $(images run)" "0 box-browsers"
  is "  and whatever runs in it finds them" "$(arg_after -e)" "PLAYWRIGHT_BROWSERS_PATH=/opt/playwright-$version"
  has "  the agent gets its own words only" "$(cat "$FAKE/agent")" "--session-id $id fix it --model m"
  is "  the network list is as without them" "$(arg_after --net-rule | grep -c playwright)" 0
done
is "Chromium is told of the box's certificate" "$(grep -c -- '-A -t C,, -n box -i /.msb/tls/ca.pem' "$FAKE/certutil")" 2
fresh; run run --browsers -- cat a.txt; is "box run too" "$rc $(images run) $(grep -v '^box:' <<< "$out" | xargs)" "0 box-browsers one two"
for words in "claude --browsers hi" "run --browsers -- true"; do
  fresh; cp "$tmp/none" "$FAKE/fail"; run $words; has "no image with them yet is said: ${words%% *}" "$out" "box image --browsers"
  is "  and nothing is started" "$(grep -c '^<run>' "$FAKE/calls")" 0
done
other() { # file, line in it: a repo with that lockfile, in a folder of its own
  fresh; mkdir -p "$repo/apps/web"; echo "$2" > "$repo/apps/web/$1"; git -C "$repo" add .; git -C "$repo" commit -qm lock; run run --browsers -- true
}
while IFS=$'\t' read -r file line; do
  other "$file" "${line//VERSION/1.2.3}"; is "a repo with another Playwright is told: $file" "$rc $(grep -c "has Playwright 1.2.3, and the box has the browsers of $version" <<< "$out")" "0 1"
  other "$file" "${line//VERSION/$version}"; is "  and with this one isn't" "$rc $(grep -c 'has Playwright' <<< "$out")" "0 0"
done <<'LOCKS'
package-lock.json	"resolved": "https://registry.npmjs.org/playwright-core/-/playwright-core-VERSION.tgz",
pnpm-lock.yaml	  playwright-core@VERSION:
yarn.lock	  resolution: "playwright-core@npm:VERSION"
bun.lock	    "playwright-core": ["playwright-core@VERSION", "", {}, "sha512-x"],
LOCKS
other package-lock.json 'playwright-core-1.70.0-beta-2.tgz'; has "a beta's whole version" "$out" "has Playwright 1.70.0-beta-2,"
(cd "$repo/apps/web" && "$box" run --browsers -- true) > "$tmp/sub" 2>&1; has "from a folder further down too" "$(cat "$tmp/sub")" "has Playwright 1.70.0-beta-2,"
fresh; run image --browsers; is "box image --browsers makes nothing that is there" "$rc $(grep -c '^<run>' "$FAKE/calls")" "0 0"
cp "$tmp/none" "$FAKE/fail"; run image; is "box image alone doesn't make it" "$rc $(grep -c '^<run>' "$FAKE/calls")" "0 0"
: > "$FAKE/calls"; run image --browsers; is "with --browsers it is made from the plain one" "$rc $(grep '^<run>' "$FAKE/calls" | grep -oE '<box-browsers-[0-9a-f]+-build>|<--from-snapshot><box-image-' | xargs | sed -E 's/[0-9a-f]{12}/X/')" "0 <box-browsers-X-build> <--from-snapshot><box-image-"
echo "snap ls box-" > "$FAKE/fail"; : > "$FAKE/calls"; run image --browsers; is "both, where there is none" "$rc $(grep -oE '^<snap><create><-q><box-(image|browsers)' "$FAKE/calls" | sed 's/.*<//' | xargs)" "0 box-image box-browsers"
echo '[{"name":"box-image-0"},{"name":"box-browsers-0"},{"name":"mine"}]' > "$FAKE/snaps"; : > "$FAKE/calls"; run image
is "a new plain image takes the old ones with it, those made from it first" "$(sed -nE 's/^<snap><rm>.*<([^<>]+)>$/\1/p' "$FAKE/calls" | xargs)" "box-browsers-0 box-image-0"
run image --browser; is "another word is refused" "$rc" 1
;;
run) # --- One command, in a VM that is then deleted
left() { ls "$FAKE/vm" 2>/dev/null; ls -d "${TMPDIR:-/tmp}"/box-run.* 2>/dev/null; } # VMs, and this test's folders
export TMPDIR="$tmp"
fresh; before="$(snapshot)$(objects)"; run run -- sh -c 'cat a.txt; exit 7'
is "its exit code and output, on what is committed" "$rc $(grep -v '^box:' <<< "$out" | xargs)" "7 one two"
has "says what it runs on, when there are changes" "$out" "uncommitted changes stay behind"
is "the VM and the bundle are gone" "$(left)" ""
is "nothing in the repo, and no box" "$(snapshot)$(objects)$(ls "$HOME/.local/state/box" 2>/dev/null)" "$before"
is "npm only, no model" "$(arg_after --net-rule)" "allow@registry.npmjs.org:tcp:443"
is "no login" "$(cat "$FAKE/secret-conf")" "{}"
is "no folder, port or socket shared" "$(grep -cE '<(-v|--volume|--mount-[a-z]*|-p|--port|--vsock|--trust-host-cas|--net)>' "$FAKE/calls")" 0
run run --commit HEAD~1 --memory 8G -- cat a.txt; is "another commit" "$rc $out" "0 one"
has "  and memory" "$(grep '^<run>' "$FAKE/calls" | tail -1)" "<-m><8G>"
run run --cores 8 -- true; has "  and cores" "$(grep '^<run>' "$FAKE/calls" | tail -1)" "<-c><8><-m><4G>"
settings <<'S'
{ "claude": { "address": "https://models.example.com", "variable": "ANTHROPIC_API_KEY", "headers": ["x-api-key"], "login": "box/claude-two" },
  "registry": { "address": "https://npm.example.com/team", "login": "box/npm" }, "reach": ["files.example.com"] }
S
: > "$FAKE/calls"; run run -- sh -c 'cat "$HOME/.npmrc"'
is "with settings: the registry and reach, and still no model" "$(arg_after --net-rule)" "allow@npm.example.com:tcp:443,allow@files.example.com:tcp:443"
is "  the registry's login only" "$(logins)" "BOX_NPM_LOGIN: value: store: box/npm allow: [npm.example.com] substitution: headers: true header_fields: [authorization] "
has "  which npm is told of" "$out" '//npm.example.com/team/:_authToken=${BOX_NPM_LOGIN}'
rm "$HOME/.config/box/settings.json"
for words in "run" "run --id $(uuidgen) -- true" "run --commit nope -- true" "run --memory lots -- true" "run --cores 0 -- true" "run --cores 13 -- true" "run --cores many -- true" "run --socket $tmp/none -- true" "run --what -- true"; do
  : > "$FAKE/calls"; run $words; is "125 and no VM: ${words%%-????-*}" "$rc $(grep -c '^<run>' "$FAKE/calls")" "125 0"
done
for word in "--from-snapshot" "git init"; do echo "$word" > "$FAKE/fail"; run run -- true; is "125, and nothing left, when this fails: $word" "$rc $(left)" "125 "; done
: > "$FAKE/fail"; mkdir -p "$FAKE/vm/box-run-999999-1" "$FAKE/vm/box-run-$$-1"; echo Running | tee "$FAKE/vm/box-run-999999-1/state" > "$FAKE/vm/box-run-$$-1/state"
run run -- true; is "one left by a killed box goes, one of a living box stays" "$rc $(ls "$FAKE/vm")" "0 box-run-$$-1"
rm -rf "$FAKE/vm"; (cd "$repo" && exec "$box" run -- sleep 20) >/dev/null 2>&1 & p=$!
for i in $(seq 50); do pgrep -P $p -f sleep >/dev/null && break; sleep 0.1; done; kill -TERM $p; rc=0; wait $p || rc=$?
is "ended from outside: its code, and nothing left" "$rc $(left)" "143 "
echo 17179869184 > "$FAKE/memsize"; mkdir -p "$FAKE/vm/box-run-$$-1"; echo Running > "$FAKE/vm/box-run-$$-1/state"; run run -- true
is "one at a time on a 16 GB Mac, commands too" "$rc $(grep -c 'a command (box run) is in one' <<< "$out")" "125 1"
;;
program) # --- For a program: what it gives, and what it reads
uuid=0D9C1D5E-1111-4222-8333-444455556666; sock="/tmp/box-test-$$.sock"
python3 -c 'import socket, sys; socket.socket(socket.AF_UNIX).bind(sys.argv[1])' "$sock"
fresh; new_box claude --socket "$sock" --id "$uuid" --memory=8G --model opus "fix it"
is "the id it gives, in lower case" "$rc $id" "0 $(tr 'A-Z' 'a-z' <<< "$uuid")"
is "the agent's own options pass through" "$(cat "$FAKE/agent")" "claude --dangerously-skip-permissions --session-id $id --model opus fix it"
is "that socket and no other" "$(grep -o '<--vsock><[^>]*>' "$FAKE/calls")" "<--vsock><$sock:5000>"
is "  is put in once" "$(grep -c '<socat>' "$FAKE/calls")" 1
run --resume "$id"; is "  and again after a start" "$rc $(grep -c '<socat>' "$FAKE/calls")" "0 2"; rm -f "$sock"
work new; run claude --id "$uuid" hi
is "an id there is already is refused, and that box is left alone" "$rc $(vm) $(git -C "$w" log -1 --format=%s)" "1 kept new"
rm -rf "$FAKE/vm/box-$id"; run claude --id "$id" hi; is "a deleted one's too, whose saves are there" "$rc $(vm)" "1 gone"
for words in "--id nope" "--id" "--commit HEAD" "--socket $tmp/none" "--socket"; do
  : > "$FAKE/calls"; run claude $words; is "refused: $words" "$rc $(grep -c '^<run>' "$FAKE/calls")" "1 0"
done
# Its browser's gate can't start here, as this HOME has no browser: test/box-browser.sh has the real thing.
if [ -x "$root/box-browser/keep" ]; then
  fresh; new_box claude --mac-browser --memory 6G hi
  is "--mac-browser: a socket of the box's own" "$rc $(grep -o '<--vsock><[^>]*>' "$FAKE/calls")" "0 <--vsock><$HOME/.local/state/box/$id/browser.sock:5001>"
  is "  the agent is told how to use it" "$(grep -c 'mac-browser npm run browser' "$g/home/node/.claude/CLAUDE.md")" 1
  has "  without a browser on the Mac it says so, and the agent works" "$out $(cat "$FAKE/agent")" "there is none in the box"
  run --resume "$id"; is "  and it is there again after a start" "$rc $(grep -c '<socat>.*browser.sock' "$FAKE/calls")" "0 2"
  : > "$FAKE/calls"; run run --mac-browser -- true; is "  a command doesn't start without the one it asked for" "$rc $(vm)" "125 kept"
else echo "skip --mac-browser: npm ci in box-browser"; fi
fresh; new_box claude; talk; echo '{"said":"more"}' >> "$g/home/node/.claude/projects/-work-repo/$id.jsonl"
json() { run ls --json; jq -r --arg id "$id" ".[] | select(.id == \$id) | $1" <<< "$out"; }
is "ls --json" "$(json '"\(.state) \(.attached) \(.agent) \(.branch) \(.repo) \(.base)"')" "stopped false claude main $repo $(git -C "$repo" rev-parse HEAD)"
run conversation "$id"; is "the conversation of a stopped box" "$rc $out" '0 {"said":"hi"}
{"said":"more"}'
is "  which is stopped again" "$(json .state)" stopped
touch "$FAKE/hold"; (run --resume "$id") & held=$!
for i in $(seq 1 50); do pgrep -f " exec -[t] .* box-$id -- " >/dev/null && break; sleep 0.1; done; : > "$FAKE/calls"
work during; run conversation "${id%%-*}" -n 1; is "and of a working agent, its last line" "$rc $out" '0 {"said":"more"}'
is "  its state" "$(json '"\(.state) \(.attached)"')" "running true"
run pull "$id"; is "  its commits" "$rc $(git -C "$repo" log -1 --format=%s "box/$id")" "0 during"
is "  and nothing starts or stops it" "$(grep -cE '^<(start|stop|rm)>' "$FAKE/calls")" 0
rm -f "$FAKE/hold"; wait $held
run rm "$id"; run conversation "$id" -n 1; is "and of a deleted box" "$rc $(vm) $out" '0 gone {"said":"more"}'
is "which ls leaves out" "$(json .id)" ""
fresh; run ls --json; is "no boxes is an empty list" "$rc $out" "0 []"
new_box claude; run conversation "$id"; is "none yet is said" "$rc $(grep -c 'no conversation' <<< "$out")" "1 1"
fresh; new_box pi; mkdir -p "$g/home/node/.pi/agent/sessions/--work-repo--"; echo '{"pi":1}' > "$g/home/node/.pi/agent/sessions/--work-repo--/2026_$id.jsonl"
run conversation "$id"; is "pi's" "$rc $out" '0 {"pi":1}'
;;
fx) # --- fx, as the other two
mkdir -p "$FAKE/image-home/.fx"; echo '{"auto_upgrade":false,"permission_mode":"full-access"}' > "$FAKE/image-home/.fx/settings.json"; echo "@WHO@ made it" > "$FAKE/image-home/.fx/AGENTS.md"
images() { grep '^<run>' "$FAKE/calls" | grep -oE 'box-[a-z]+-[0-9a-f]+' | grep -v '^box-run' | sed 's/-[0-9a-f]*$//' | sort -u | xargs; }
mine='"harnesses":["claude","pi","fx"],"fx":{"address":"http://127.0.0.1:18741/v1/","model":"some/model:1","login":"box/some-key"}'
fresh; run fx hi; is "a Mac that doesn't ask for it says so, and starts nothing" "$rc $(grep -c '^<run>' "$FAKE/calls") $(grep -c 'add "fx" to "harnesses"' <<< "$out")" "1 0 1"
settings <<< "{$mine}"; mkdir -p "$HOME/.local/state/mcp-gateway"; fresh
mkdir -p "$HOME/.local/state/mcp-gateway"; echo "implementer true aa" > "$HOME/.local/state/mcp-gateway/hashes"
mkdir -p "$HOME/.local/state/box"; new_box fx --memory 2G --cores 2 "fix it" --effort high
is "box fx starts one, from the image with fx" "$rc $(images)" "0 box-fx"
is "  asks for no permission, doesn't update, and has its words" "$(cat "$FAKE/agent")" "env SHELL=/bin/bash FX_AUTO_UPGRADE=0 fx --permission-mode full-access fix it --effort high"
has "  in this terminal" "$(grep '<fx>' "$FAKE/calls")" "<exec><-t><-u><node><-w></work/repo>"
has "  memory and cores" "$(grep '^<run>' "$FAKE/calls")" "<-c><2><-m><2G>"
is "its model's port of this Mac is all that is added, and no gateway" "$(arg_after --net-rule)" "allow@host:tcp:18741,allow@registry.npmjs.org:tcp:443"
is "  which is put in once, by the same number" "$(grep -c '^<exec><-q><-d>.*<node>.*<18741><host.microsandbox.internal>' "$FAKE/calls")" 1
is "its key is named, not given" "$(logins)" "BOX_MODEL_KEY: value: store: box/some-key allow: [host.microsandbox.internal] substitution: headers: true header_fields: [authorization] require_tls_identity: false "
is "fx is told its model, beside what the image told it" "$(jq -c '[.auto_upgrade, .permission_mode, .provider, .models.model, .providers.model]' "$g/home/node/.fx/settings.json")" '[false,"full-access","model","some/model:1",{"model_defaults":{"supports_tool_use":true},"base_url":"http://127.0.0.1:18741/v1","protocol":"openai-chat-completions","auth":{"type":"bearer","env":"BOX_MODEL_KEY"}}]'
is "  and who made the box" "$(cat "$g/home/node/.fx/AGENTS.md")" "Test Person made it"
is "its VM is stopped, and kept" "$(cat "$FAKE/vm/box-$id/state")" Stopped
seq="$(printf '%s' "$out" | tr -d '\r' | grep -a -o '7577;[^\\]*' | head -1)"; argv="$(printf '%s' "$seq" | sed 's/.*argv=\([^:]*\).*/\1/')"
is "Rex is told how to bring it back" "$(IFS=,; for a in $argv; do printf '%s' "$a" | base64 -D; printf ' '; done)" "$box --resume $id "
: > "$FAKE/agent"; : > "$FAKE/calls"; run --resume "$id"
is "back before it ever talked: a new conversation, and the port again" "$rc $(cat "$FAKE/agent") $(grep -c '^<exec><-q><-d>.*<18741><host' "$FAKE/calls")" "0 env SHELL=/bin/bash FX_AUTO_UPGRADE=0 fx --permission-mode full-access 1"
mkdir -p "$g/home/node/.fx/sessions/v2/a" "$g/home/node/.fx/sessions/v2/b"; echo '{"a":1}' > "$g/home/node/.fx/sessions/v2/a/log.jsonl"
: > "$FAKE/agent"; run --resume "$id" "go on"; has "after that, its last conversation" "$(cat "$FAKE/agent")" "fx --permission-mode full-access --resume last go on"
run conversation "$id"; is "box conversation" "$rc $out" '0 {"a":1}'
echo '{"b":1}' > "$g/home/node/.fx/sessions/v2/b/log.jsonl"; touch -t 200001010000 "$g/home/node/.fx/sessions/v2/b/log.jsonl"
run conversation "$id"; is "  and more than one, in their order" "$rc $out" '0 {"b":1}
{"a":1}'
run ls --json; is "box ls" "$(jq -r '.[] | "\(.agent) \(.state)"' <<< "$out")" "fx stopped"
work new; run pull "$id"; is "box pull" "$rc $(git -C "$repo" log -1 --format=%s "box/$id")" "0 new"
run rm "$id"; is "box rm" "$rc $(vm)" "0 gone"; run conversation "$id"; is "  with its conversation saved" "$rc $(grep -c '^{' <<< "$out")" "0 2"
for words in "--role reviewer hi" "--commit HEAD hi" "fix it"; do : > "$FAKE/calls"; run fx $words; is "refused: $words" "$rc $(grep -c '^<run>' "$FAKE/calls")" "1 0"; done
fresh; echo "from-snapshot" > "$FAKE/fail"; run fx hi; has "a missing key is stored by box" "$out" "box login fx"
fresh; echo "18741" > "$FAKE/fail"; run fx hi; is "a port that can't be put in leaves no box" "$rc $(ls "$FAKE/vm" "$HOME/.local/state/box" | grep -c ^box-)" "1 0"
printf '#!/bin/sh\n' > "$tmp/bin/certutil"; chmod +x "$tmp/bin/certutil"
fresh; new_box fx --browsers hi; is "--browsers: the image with fx and those" "$rc $(images) $(arg_after -e | cut -d= -f1)" "0 box-fxbrowsers PLAYWRIGHT_BROWSERS_PATH"
# The other agents and commands, on a Mac that asks for fx.
fresh; new_box claude hi; is "claude has nothing of fx: its image, sites and logins are as ever" "$rc $(images) $(grep -c 18741 "$FAKE/calls") $(logins)" "0 box-image 0 CLAUDE_CODE_OAUTH_TOKEN: value: store: box/claude allow: [api.anthropic.com] substitution: headers: true header_fields: [authorization] "
fresh; run run -- true; is "nor has a command" "$rc $(images) $(grep -c 18741 "$FAKE/calls") $(cat "$FAKE/secret-conf")" "0 box-image 0 {}"
;;
fx-settings) # --- fx's model, and the settings that can't be used
here() { id="$(ls "$HOME/.local/state/box" | head -1)"; g="$FAKE/vm/box-$id/root"; }
told() { jq -c "$1" "$g/home/node/.fx/settings.json"; }
fresh; settings <<< '{"harnesses":["fx"],"fx":{"address":"https://models.example.com:8443/anthropic/v1","protocol":"anthropic-messages","model":"m","login":"box/x","connection":{"timeouts":{"stall_ms":5},"model_defaults":{"context_window":200000}}}}'
run fx hi; here; is "a site, in another protocol: that site, and its header" "$rc $(arg_after --net-rule) $(logins)" "0 allow@models.example.com:tcp:8443,allow@registry.npmjs.org:tcp:443 BOX_MODEL_KEY: value: store: box/x allow: [models.example.com] substitution: headers: true header_fields: [x-api-key] "
is "  and more of fx's own settings, the window among them" "$(told .providers.model)" '{"model_defaults":{"supports_tool_use":true,"context_window":200000},"timeouts":{"stall_ms":5},"base_url":"https://models.example.com:8443/anthropic/v1","protocol":"anthropic-messages","auth":{"type":"none"},"headers":{"x-api-key":{"env":"BOX_MODEL_KEY"}}}'
is "  and no port of this Mac" "$(grep -c '<host' "$FAKE/calls") $(ls "$HOME/.local/state/box/$id/port" 2>/dev/null)" "0 "
run claude hi; is "an agent the list leaves out isn't started" "$rc $(grep -c 'no claude in boxes' <<< "$out")" "1 1"
fresh; settings <<< '{"harnesses":["fx"],"fx":{"address":"http://localhost:18741","model":"m"}}'; run fx hi; here
is "a model that wants no key" "$rc $(cat "$FAKE/secret-conf") $(told .providers.model.auth) $(ls "$HOME/.local/state/box/$id/logins" 2>/dev/null)" '0 {} {"type":"none"} '
fresh; settings <<< '{"harnesses":["fx"]}'; run fx hi
is "without any, the gateway fx knows" "$rc $(arg_after --net-rule) $(grep -c 'store: box/ai-gateway' "$FAKE/secret-conf")" "0 allow@ai-gateway.vercel.sh:tcp:443,allow@registry.npmjs.org:tcp:443 1"
kind=fx; fresh; mkdir -p "$HOME/.local/state/box"
while IFS='|' read -r s why; do
  refused "fx: $s" "$why" <<< "$(jq -c ".fx += {$s}" <<< '{"harnesses":["fx"],"fx":{"address":"http://127.0.0.1:18741/v1","model":"m"}}')"
done <<'BAD'
"address":"http://192.0.2.7:8000/v1"|plain http
"address":"http://127.0.0.1/v1"|plain http
"address":"http://127.0.0.1:99999/v1"|plain http
"address":"https://127.0.0.1:8000/v1"|is a number
"model":""|fx.model
"protocol":"grpc"|fx.protocol
"headers":["*"]|fx.headers
"connection":{"auth":{}}|set beside it
"variable":"X"|no setting "variable"
BAD
refused "an agent there isn't" "harnesses are of" <<< '{"harnesses":["fx","emacs"]}'; refused "no agent" "harnesses are of" <<< '{"harnesses":[]}'
;;
fx-images) # --- Its image, on top of the others, which stay as they are
made() { sed -nE 's/^<snap><create><-q><(box-[a-z]+)-[0-9a-f]+>.*/\1/p' "$FAKE/calls" | xargs; }
names() { grep -oE '^<snap><ls><box-[a-z]+-[0-9a-f]+>' "$FAKE/calls" | sort -u | sed 's/.*<//; s/>//' | xargs; }
fresh; run image --browsers; usual="$(names)"
is "the plain image's name is made of what it always was" "${usual##* }" "box-image-$({ echo node:24-trixie-slim; cat "$root/.bin/lib/box-image.sh"; } | shasum -a 256 | cut -c1-12)"
is "  and a Mac that doesn't ask for fx looks for no other, and makes nothing" "$rc $(wc -w <<< "$usual" | tr -d ' ') $(made)" "0 2 "
echo '{"harnesses":["claude","pi","fx"]}' | settings; : > "$FAKE/calls"; run image --browsers
is "with fx those two names are the same" "$(names | tr ' ' '\n' | grep -v box-fx | xargs)" "$usual"
echo "snap ls box-fx-" > "$FAKE/fail"; : > "$FAKE/calls"; run image
is "fx's is made from the plain one, which stays" "$rc $(made) $(grep '^<run>' "$FAKE/calls" | grep -oE '<--from-snapshot><box-image-[0-9a-f]+>' | sed 's/.*<//; s/>//')" "0 box-fx ${usual##* }"
is "  by its own recipe" "$(grep -c '<bash></box-fx.sh>' "$FAKE/calls")" 1
run fx hi; is "  which is asked for, where there is none" "$rc $(grep -c 'box image$' <<< "$out")" "1 1"
echo "snap ls box-" > "$FAKE/fail"; : > "$FAKE/calls"; run image --browsers; is "all four, where there is none" "$rc $(made)" "0 box-image box-browsers box-fx box-fxbrowsers"
echo '[{"name":"box-image-0"},{"name":"box-browsers-0"},{"name":"box-fx-0"},{"name":"box-fxbrowsers-0"},{"name":"mine"}]' > "$FAKE/snaps"
: > "$FAKE/calls"; run image; is "new ones take the old ones with them, those made from another first" "$(sed -nE 's/^<snap><rm>.*<([^<>]+)>$/\1/p' "$FAKE/calls" | awk '!seen[$0]++' | xargs)" "box-fxbrowsers-0 box-fx-0 box-browsers-0 box-image-0"
echo "snap ls box-fx-" > "$FAKE/fail"; echo /box-fx.sh > "$FAKE/recipe-says"; : > "$FAKE/calls"; run image
is "a recipe that stops, as at a wrong checksum: no image, and its words are heard" "$rc $(made) $(grep -c 'its own words' <<< "$out") $(grep -c "image with fx wasn't made" <<< "$out")" "1  1 1"
rm "$FAKE/recipe-says" "$FAKE/snaps"
;;
wakes) # --- Ended from outside while a box that is there starts
for words in "--resume" "pull" "conversation"; do for sig in TERM HUP INT; do
  fresh; new_box claude; talk; : > "$FAKE/calls"; : > "$FAKE/agent"; touch "$FAKE/hold-start"
  (cd "$repo" && exec python3 -c 'import os, signal, sys; signal.signal(signal.SIGINT, signal.SIG_DFL); os.execv(sys.argv[1], sys.argv[1:])' "$box" $words "$id") </dev/null >/dev/null 2>&1 & p=$!
  for i in $(seq 100); do ! grep -q '^<start>' "$FAKE/calls" || break; sleep 0.05; done
  kill -$sig $p; sleep 0.1; rm "$FAKE/hold-start"; rc=0; wait $p || rc=$?
  sleep 0.5 # a start that box didn't wait for is done by now
  case $sig in INT) want=130 ;; TERM) want=143 ;; HUP) want=129 ;; esac
  is "$sig during box $words: its VM is stopped, and no agent started" "$rc $(cat "$FAKE/vm/box-$id/state") $(wc -l < "$FAKE/agent" | tr -d ' ')" "$want Stopped 0"
done; done
fresh; new_box claude; touch "$FAKE/hold"; (cd "$repo" && exec "$box" --resume "$id" on) </dev/null >/dev/null 2>&1 & p=$!
for i in $(seq 100); do grep -q ' on$' "$FAKE/agent" && break; sleep 0.05; done; sleep 0.3; kill -HUP $p; rm "$FAKE/hold"; rc=0; wait $p || rc=$?
is "a tab that closes once the agent is in there still leaves it running" "$rc $(cat "$FAKE/vm/box-$id/state")" "129 Running"
;;
overlap) # --- While a box is being made, and several commands on one
uuid=0d9c1d5e-1111-4222-8333-444455556666; id=$uuid; export TMPDIR="$tmp"
left() { ls "$FAKE/vm" "$HOME/.local/state/box" 2>/dev/null | grep -v ':$' | grep .; ls -d "$tmp"/box-in.* 2>/dev/null; }
start_box() { # one that takes signals, INT too: sets p
  (cd "$repo" && exec python3 -c 'import os, signal, sys; signal.signal(signal.SIGINT, signal.SIG_DFL); os.execv(sys.argv[1], sys.argv[1:])' "$box" claude --id $uuid hi) > "$tmp/made" 2>&1 </dev/null & p=$!
}
making() { # the VM is there, and the rest waits for $FAKE/hold-run to go
  touch "$FAKE/hold-run"; start_box
  local i; for i in $(seq 100); do [ ! -d "$FAKE/vm/box-$uuid" ] || break; sleep 0.05; done
}
fresh; making; run ls --json; is "ls says it is being made" "$rc $(jq -r '.[].state' <<< "$out")" "0 making"
for words in "conversation $uuid" "pull $uuid" "rm $uuid" "--resume $uuid"; do
  run $words; is "so does ${words% *}" "$rc $out" "1 box: $uuid is still being made"
done
is "  and none of them starts or stops it" "$(grep -cE '^<(start|stop|rm)>' "$FAKE/calls")" 0
rm "$FAKE/hold-run"; rc=0; wait $p || rc=$?; is "  and it is made all the same" "$rc $(vm) $(cat "$FAKE/vm/box-$uuid/state")" "0 kept Stopped"
for sig in INT TERM HUP; do
  fresh; making; kill -$sig $p; sleep 0.2; rm "$FAKE/hold-run"; rc=0; wait $p || rc=$?
  case $sig in INT) want=130 ;; TERM) want=143 ;; HUP) want=129 ;; esac
  is "$sig while it is made: its code, and nothing left" "$rc $(left)" "$want "
done
for sig in INT TERM HUP; do
  fresh; touch "$FAKE/hold-mkdir"; rm -f "$FAKE/hold-run"; start_box
  for i in $(seq 100); do [ ! -d "$HOME/.local/state/box/$uuid" ] || break; sleep 0.05; done
  kill -$sig $p; sleep 0.1; rm "$FAKE/hold-mkdir"; rc=0; wait $p || rc=$?
  case $sig in INT) want=130 ;; TERM) want=143 ;; HUP) want=129 ;; esac
  is "$sig just as its folder is made: its code, and nothing left" "$rc $(left)" "$want "
  run claude --id $uuid hi; is "  and the id can be used" "$rc" 0
done
fresh; making; kill -KILL $p; wait $p 2>/dev/null; rm "$FAKE/hold-run"; sleep 0.3
run conversation $uuid; is "one whose box was killed says so" "$rc $(grep -c 'never finished' <<< "$out") $(left)" "1 1 "
fresh; making; kill -KILL $p; wait $p 2>/dev/null; rm "$FAKE/hold-run"; sleep 0.3
run claude --id $uuid hi; is "or goes when the next one starts, even with its id" "$rc $(vm)" "0 kept"
fresh; echo "git clone" > "$FAKE/fail"; run claude hi; is "a clone that fails leaves nothing" "$rc $(left)" "1 "
fresh; new_box claude; talk; work new; : > "$FAKE/calls"
for n in 1 2 3; do (cd "$repo" && "$box" conversation "$id" > "$tmp/read$n" 2>&1; echo $? >> "$tmp/read$n") & pids="${pids:-} $!"; done
run pull "$id"; is "several at once on a stopped box: the pull works" "$rc $(git -C "$repo" log -1 --format=%s "box/$id")" "0 new"
wait $pids; is "  and each read" "$(cat "$tmp"/read[123] | tr '\n' ' ')" '{"said":"hi"} 0 {"said":"hi"} 0 {"said":"hi"} 0 '
is "  and it is stopped after" "$(cat "$FAKE/vm/box-$id/state")" Stopped
;;
rm) # --- rm, when all is saved
fresh; new_box claude; talk; work kept; tip="$(git -C "$w" rev-parse HEAD)"; before="$(snapshot)$(objects)"
run rm "$id"; is "rm deletes a saved box" "$rc $(vm)" "0 gone"
is "rm puts nothing in the repo" "$(snapshot)$(objects)" "$before"
is "the commits are in the bundle" "$(git bundle list-heads "$HOME/.local/state/box/$id/commits.bundle" "refs/heads/box/$id" | cut -d' ' -f1)" "$tip"
has "the conversation is saved" "$(tar -tzf "$HOME/.local/state/box/$id/conversation.tgz")" "$id.jsonl"
run ls; case "$out" in *"$id"*) bad "ls leaves out a deleted box" ;; *) ok "ls leaves out a deleted box" ;; esac
fresh; new_box claude; talk; work x; git -C "$w" checkout -q --detach; work loose; tip="$(git -C "$w" rev-parse HEAD)"; run rm "$id"
is "a detached commit is saved too" "$rc $(git bundle list-heads "$HOME/.local/state/box/$id/commits.bundle" HEAD | cut -d' ' -f1)" "0 $tip"
fresh; new_box claude; run rm "$id"; is "a box never talked to can go" "$rc $(vm)" "0 gone"
;;
keeps-work) # --- rm, with work that isn't committed
fresh; new_box claude; talk; work x; echo more >> "$w/a.txt"; keeps "rm keeps it: an edited file"
fresh; new_box claude; talk; work x; echo new > "$w/untracked"; keeps "rm keeps it: an untracked file"
fresh; new_box claude; talk; work x; echo more >> "$w/a.txt"; git -C "$w" stash -q; keeps "rm keeps it: a stash"
;;
keeps-saves) # --- rm, when a save or a check fails
fresh; new_box claude; talk; work x; touch "$FAKE/hold"; (run --resume "$id") & held=$!
for i in $(seq 1 50); do pgrep -f " exec -[t] .* box-$id -- " >/dev/null && break; sleep 0.1; done
keeps "rm keeps it: an agent is still in it"; rm -f "$FAKE/hold"; wait $held
run rm "$id"; is "  and lets it go once that has ended" "$rc $(vm)" "0 gone"
fresh; new_box claude; talk; work x; echo "bundle create" > "$FAKE/fail"; keeps "rm keeps it: the bundle fails"
fresh; new_box claude; talk; work x; echo "tar " > "$FAKE/fail"; keeps "rm keeps it: saving the conversation fails"
fresh; new_box claude; talk; work x; echo "status --porcelain" > "$FAKE/fail"; keeps "rm keeps it: it can't tell what is uncommitted"
fresh; new_box claude; talk; work x; echo "start" > "$FAKE/fail"; keeps "rm keeps it: it won't start"
fresh; new_box claude; talk; work x; rm -rf "$HOME/.local/state/box/$id/commits.bundle"; mkdir -p "$HOME/.local/state/box/$id/commits.bundle/x"; keeps "rm keeps it: the bundle can't be written"
;;
keeps-short) # --- rm, when a save comes out short and nothing says so
for n in 0 40 200; do
  fresh; new_box claude; talk; work x; echo "$n bundle create" > "$FAKE/short"; keeps "rm keeps it: $n bytes of the commits"
  has "  for that reason" "$out" "commits don't read back"
done
for n in 0 40 100; do
  fresh; new_box claude; talk; work x; echo "$n tar " > "$FAKE/short"; keeps "rm keeps it: $n bytes of the conversation"
  has "  for that reason" "$out" "conversation doesn't read back"
done
fresh; new_box claude; talk; work x; echo 3 > "$FAKE/pgrep"; keeps "rm keeps it: it can't tell whether an agent is in it"
has "  for that reason" "$out" "couldn't tell whether an agent"
: > "$FAKE/pgrep"; echo "0 echo yes" > "$FAKE/short"; keeps "rm keeps it: it can't tell whether there is a conversation"
has "  for that reason" "$out" "couldn't look for its conversation"
;;
lock) # --- What goes on running after msb doesn't hold the box's lock (macOS's bash 3.2 gave it that)
free() { # the lock can be had, though what msb left is still there
  kill -0 "$(cat "$FAKE/linger")" 2>/dev/null || { echo "held until that ended, or nothing was left"; return; }
  perl -e 'use Fcntl ":flock"; open F, ">>", shift or exit 2; exit !flock F, LOCK_EX | LOCK_NB' "$HOME/.local/state/box/$id/lock" && echo free || echo held
  kill "$(cat "$FAKE/linger")"
}
fresh; touch "$FAKE/linger"; new_box claude hi; is "after a box is made" "$rc $(free)" "0 free"
run --resume "$id" on; is "after one is started again" "$rc $(free)" "0 free"
run conversation "$id" >/dev/null; is "after one is started to be read" "$(free)" free
;;
alone) # --- In a folder that holds only box and lib/box-*.sh
fresh; mkdir -p "$tmp/alone/lib"; cp "$root/.bin/box" "$tmp/alone/"; cp "$root"/.bin/lib/box-*.sh "$tmp/alone/lib/"; box="$tmp/alone/box"
mkdir -p "$FAKE/image-home/.claude" "$FAKE/image-home/.pi/agent"
sed -n "/CLAUDE.md <<'NOTE'/,/^NOTE/p" "$root/.bin/lib/box-image.sh" | sed '1d;$d' | tee "$FAKE/image-home/.claude/CLAUDE.md" > "$FAKE/image-home/.pi/agent/AGENTS.md"
new_box claude hi; is "an agent works" "$rc $(grep -c hi "$FAKE/agent")" "0 1"
is "it says once that there are no web tools, and names no command that isn't there" "$(grep -c 'no mcp-gateway on this Mac' <<< "$out") $(grep -c 'mcp-gateway setup' <<< "$out")" "1 0"
is "the note has the name of whoever made the box" "$(grep -c 'Test Person' "$g/home/node/.claude/CLAUDE.md") $(grep -c 'Test Person' "$g/home/node/.pi/agent/AGENTS.md") $(grep -c '@WHO@' "$g/home/node/.claude/CLAUDE.md")" "2 2 0"
run run -- cat a.txt; is "so does a command" "$rc $(grep -v '^box:' <<< "$out" | xargs)" "0 one two"
run run --mac-browser -- true; is "--mac-browser says what is missing" "$rc $(grep -c "isn't beside this box" <<< "$out")" "125 1"
git config --file "$GIT_CONFIG_GLOBAL" user.name 'A/B $HOME & "C"'; fresh; new_box claude hi
has "an odd name goes in as it is" "$(cat "$g/home/node/.claude/CLAUDE.md")" 'made by A/B $HOME & "C", with'
git config --file "$GIT_CONFIG_GLOBAL" --unset user.name; fresh; new_box claude hi
has "with no name in git there is still a sentence" "$(cat "$g/home/node/.claude/CLAUDE.md")" "commit: whoever started you collects your commits"
is "nothing a stranger reads names anyone, or the dotfiles" "$(grep -niE "jacob|dotfiles" "$tmp/alone/box" "$tmp"/alone/lib/*; git -C "$w" remote get-url origin | grep -i jacob)" ""
fresh; export BOX_HOME="$tmp/my boxes"; run claude hi
is "BOX_HOME is where the boxes are" "$rc $(ls "$BOX_HOME" | wc -l | tr -d ' ') $(ls "$HOME/.local/state/box" 2>/dev/null)" "0 1 "
run ls; has "  for ls too" "$out" "claude"
BOX_HOME=boxes; run ls; is "  and has to be a whole path" "$rc" 1; unset BOX_HOME
;;
setup) # --- box setup: the pinned msb and no other, then the image
mkdir -p "$tmp/alone/lib" "$tmp/pack" "$tmp/web"; cp "$root/.bin/box" "$tmp/alone/"; cp "$root"/.bin/lib/box-*.sh "$tmp/alone/lib/"; box="$tmp/alone/box"
pin="$(sed -n 's/^MSB_VERSION=//p' "$root/.bin/lib/box-msb.sh")"; echo "$pin" > "$FAKE/version"
cp "$tmp/bin/msb" "$tmp/pack/msb"; echo lib > "$tmp/pack/libkrunfw.9.dylib"; tar -czf "$tmp/web/msb.tar.gz" -C "$tmp/pack" msb libkrunfw.9.dylib
cat > "$tmp/bin/curl" <<'S'
#!/bin/sh
echo "$*" >> "$FAKE/curl"
while [ $# -gt 1 ]; do [ "$1" != -o ] || out="$2"; shift; done
cp "$FAKE/../web/msb.tar.gz" "$out"
S
chmod +x "$tmp/bin/curl"; : > "$FAKE/curl"; unset BOX_MSB; export MSB_HOME="$tmp/m"
fresh; echo "snap ls box-image" > "$FAKE/fail"; run setup
is "a download that isn't the pinned one is refused" "$rc $(grep -c "isn't the one that is pinned" <<< "$out") $(ls "$MSB_HOME" 2>/dev/null)" "1 1 "
sed -i '' "s/^MSB_SHA256=.*/MSB_SHA256=$(shasum -a 256 < "$tmp/web/msb.tar.gz" | cut -d' ' -f1)/" "$tmp/alone/lib/box-msb.sh"
: > "$FAKE/curl"; run setup
is "where there is none it is installed, in MSB_HOME, and the image made" "$rc $(cd "$MSB_HOME" && ls bin lib | xargs) $(grep -c '^<snap><create>' "$FAKE/calls")" "0 bin: msb lib: libkrunfw.9.dylib libkrunfw.dylib 1"
is "  from that version's release" "$(grep -c "/v$pin/" "$FAKE/curl")" 1
is "  its library is found by its plain name" "$(cat "$MSB_HOME/lib/libkrunfw.dylib")" lib
is "  and nothing goes in the home" "$(ls -A "$HOME" | xargs)" ""
: > "$FAKE/curl"; : > "$FAKE/fail"; : > "$FAKE/calls"; run setup
is "again, it downloads and makes nothing" "$rc $(wc -l < "$FAKE/curl" | tr -d ' ') $(grep -cE '^<(run|snap><create)>' "$FAKE/calls")" "0 0 0"
echo 0.0.1 > "$FAKE/version"; run setup
is "another version is replaced, and the logins are spoken of" "$rc $(wc -l < "$FAKE/curl" | tr -d ' ') $(grep -c 'store each again' <<< "$out")" "0 1 1"
run setup now; is "another word is refused" "$rc" 1
rm "$MSB_HOME/bin/msb"; run claude hi; has "without msb, a box says what to run" "$out" "run box setup"
;;
login) # --- box login
printf '#!/bin/sh\necho "$@" >> "$FAKE/security"\nfor a; do last="$a"; done; [ -e "$FAKE/store/$(printf %%s "$last" | tr / _)" ] || exit 44\n' > "$tmp/bin/security"; chmod +x "$tmp/bin/security"; : > "$FAKE/security"
given="sk-ant-oat01-$(printf 'x%.0s' $(seq 95))"; stored() { cat "$FAKE/store/$1" 2>/dev/null; }
give() { out="$(printf "$1" | "$box" login claude 2>&1)"; rc=$?; printf '%s\n' "$out" >> "$tmp/all-output"; }
fresh; run login; is "none yet" "$rc $(tr -s ' ' <<< "$out" | tr '\n' ';')" "0 claude not stored box/claude;pi not stored box/ai-gateway;"
give "$given\n"; is "a token is stored under box's name for it" "$rc $(stored box_claude)" "0 $given"
has "  it says how to get one" "$out" "claude setup-token"
is "  and never shows it, nor puts it in an argument" "$(grep -cF "$given" <<< "$out") $(grep -cF "$given" "$FAKE/calls")" "0 0"
run login; has "then it is listed" "$(tr -s ' ' <<< "$out")" "claude stored box/claude"
is "  for which nobody asks what is in it" "$(grep -cE -- '(^| )-[gw]( |$)' "$FAKE/security") $(grep -cF "$given" <<< "$out")" "0 0"
rm -rf "$FAKE/store"; give "${given:0:60}\n${given:60}\n"; is "one that a terminal broke in two is put together" "$rc $(stored box_claude)" "0 $given"
rm -rf "$FAKE/store"; for w in "" "\n" "sk-ant-api03-another-kind\n" "hello\n"; do give "$w"; is "refused, and nothing is stored: '$w'" "$rc $(stored box_claude)" "1 "; done
cat > "$tmp/type.py" <<'P'
import os, pty, select, sys, time
pid, fd = pty.fork()
if pid == 0: os.execv(sys.argv[1], [sys.argv[1], "login", "claude"])
seen = b""
def read(until, most=10):
    global seen
    end = time.time() + most
    while time.time() < end and until not in seen:
        if select.select([fd], [], [], 0.1)[0]:
            try: got = os.read(fd, 9999)
            except OSError: return
            if not got: return # box has ended
            seen += got
for piece in sys.argv[2:]: # each once box asks; the last one's enter is pressed again, as it was all
    read(b"then enter: "); seen = seen.replace(b"then enter: ", b"then enter; ")
    os.write(fd, piece.encode() + b"\n")
read(b"then enter: "); os.write(fd, b"\n")
read(b"no such words", 5); print(seen.decode()); sys.exit(os.waitpid(pid, 0)[1] >> 8)
P
typed() { rm -rf "$FAKE/store"; out="$(python3 "$tmp/type.py" "$box" "$@")"; rc=$?; printf '%s\n' "$out" >> "$tmp/all-output"; }
for at in 80 100 104 107; do
  typed "${given:0:at}" "${given:at}"
  is "typed in a terminal, ${#given} characters broken at $at, the rest after a while" "$rc $(stored box_claude)" "0 $given"
  is "  nothing of it is shown" "$(grep -c xxxx <<< "$out") $(grep -c 'nothing is shown' <<< "$out")" "0 1"
done
typed "$given"; is "  whole at once" "$rc $(stored box_claude)" "0 $given"
typed "${given:0:50}"$'\n'"${given:50:50}" "${given:100}"; is "  in three, two of them at once" "$rc $(stored box_claude)" "0 $given"
typed "$given" "$given"; is "  given twice, it isn't stored" "$rc $(stored box_claude)" "1 "
rm -rf "$FAKE/store"; give "${given:0:104}\n${given:104}"; is "from a pipe, with no enter at its end" "$rc $(stored box_claude)" "0 $given"
settings <<'S'
{ "claude": { "address": "https://models.example.com", "variable": "ANTHROPIC_API_KEY", "headers": ["x-api-key"], "login": "box/claude-two" },
  "registry": { "address": "https://npm.example.com/team", "login": "box/npm" } }
S
give "any-key\n"; is "a Mac with a login of its own stores that one" "$rc $(stored box_claude-two) $(grep -c setup-token <<< "$out")" "0 any-key 0"
for w in "key-3key-3" "key-3\nkey-3\n" "key-3key-3key-3"; do rm -rf "$FAKE/store"; give "$w"; is "  given more than once, it isn't stored: '$w'" "$rc $(stored box_claude-two) $(grep -c 'more than once' <<< "$out")" "1  1"; done
for w in "aab" "key-key" "x"; do rm -rf "$FAKE/store"; give "$w"; is "  one that only looks a little like that is: $w" "$rc $(stored box_claude-two)" "0 $w"; done
run login; is "  and lists those it uses" "$(tr -s ' ' <<< "$out" | tr '\n' ';')" "claude stored box/claude-two;pi not stored box/ai-gateway;npm not stored box/npm;"
rm "$HOME/.config/box/settings.json"; echo "{\"mode\":\"file\",\"file_dir\":\"$FAKE/files\"}" > "$FAKE/store-status"; mkdir -p "$FAKE/files/user"
touch "$FAKE/files/user/$(printf box/claude | shasum -a 256 | cut -d' ' -f1)"; run login
is "a store in files is read by its names" "$(tr -s ' ' <<< "$out" | tr '\n' ';')" "claude stored box/claude;pi not stored box/ai-gateway;"
echo '{}' > "$FAKE/store-status"; run login; has "and one it doesn't know isn't guessed at" "$out" "can't tell"
run login pi; has "another is stored by msb" "$rc $out" "secret set NAME"
give_fx() { out="$(printf "$1" | "$box" login fx 2>&1)"; rc=$?; printf '%s\n' "$out" >> "$tmp/all-output"; }
give_fx "k\n"; is "fx's isn't taken where fx isn't asked for" "$rc $(grep -c 'fx has no login' <<< "$out")" "1 1"
settings <<< '{"harnesses":["claude","pi","fx"],"fx":{"address":"http://127.0.0.1:18741/v1","model":"m","login":"box/some-key"}}'
give_fx "key-4\n"; is "fx's is stored under the settings' name for it" "$rc $(stored box_some-key)" "0 key-4"
is "  not shown, nor in an argument" "$(grep -c key-4 <<< "$out") $(grep -c key-4 "$FAKE/calls")" "0 0"
rm -f "$FAKE/store-status"; run login; has "  and listed" "$(tr -s ' ' <<< "$out")" "fx stored box/some-key"
settings <<< '{"harnesses":["fx"],"fx":{"address":"http://127.0.0.1:18741/v1","model":"m"}}'
run login; is "none is listed where its model wants none" "$rc $out" "0 "
settings <<< '{"harnesses":["fx"],"fx":{"address":"http://127.0.0.1:18741/v1","model":"m"},"registry":{"address":"https://npm.example.com/team","login":"box/npm"}}'
echo npm-key > "$FAKE/store/box_npm"; run login; is "  nor is npm's taken for it" "$(tr -s ' ' <<< "$out")" "npm stored box/npm"
give_fx "key-5\n"; is "  or written over" "$rc $(stored box_npm) $(grep -c 'fx has no login' <<< "$out")" "1 npm-key 1"
rm "$HOME/.config/box/settings.json"
;;
esac

# --- The token --------------------------------------------------------------
cat "$FAKE"/calls "$FAKE/secret-conf" "$tmp/all-output" > "$tmp/seen" 2>/dev/null; find "$HOME/.local/state/box" -type f -exec cat {} + >> "$tmp/seen" 2>/dev/null
is "$group: no token in any argument, output or saved file" "$(grep -ac -e "$token" -e "$OSC7577_TOKEN" "$tmp/seen")" 0
# It may ask whether an entry is there (vm_login_stored), and not for what is in it.
is "box never reads a login from the keychain" "$(cat "$box" "$root"/.bin/lib/box-*.sh | grep -v '^ *#' | grep -E 'security |secret (get|show)' | grep -vcE 'security find-generic-password -s dev.microsandbox.secret -a "\$1" >/dev/null 2>&1')" 0

[ $fails = 0 ] || { echo "$group: $fails failed"; exit 1; }
