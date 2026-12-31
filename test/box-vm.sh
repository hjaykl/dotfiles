#!/usr/bin/env bash
# test/box-vm.sh: what test/box.sh can't show with its fake msb: real VMs, some ten
# seconds. Needs the image (`box image`) and the network, and stores a made-up login in the
# keychain for its time, box/test-npm. Boxes of yours are left alone: its state, settings
# and socket are in a temporary folder. The one agent it starts has the made-up login and an
# echo server for its model, so no model is paid for.
#
# test/box-vm.sh [GROUP]: the groups run at once, but one by one on a Mac with 16 GB.
set -uo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)" msb="$HOME/.microsandbox/bin/msb"
groups="command login socket interrupted making killed"
if [ $# -eq 0 ]; then
  logs="$(mktemp -d)"; pids=""; failed=0
  trap 'rm -rf "$logs"; "$msb" secret remove box/test-npm >/dev/null 2>&1' EXIT
  printf 'made-up-npm-login-%s' "$RANDOM$RANDOM" > "$logs/made-up"
  "$msb" secret set --value-stdin box/test-npm < "$logs/made-up" >/dev/null || { echo "couldn't store the made-up login"; exit 1; }
  export BOX_TEST_LOGIN="$logs/made-up"
  for g in $groups; do
    "$0" "$g" > "$logs/$g" 2>&1 & pids="$pids $!"
    [ "$(sysctl -n hw.memsize)" -gt 17179869184 ] || wait $!
  done
  for p in $pids; do wait "$p" || failed=1; done
  for g in $groups; do cat "$logs/$g"; done
  [ $failed = 0 ] && echo "all passed" || { echo "some failed"; exit 1; }
  exit
fi
group="$1" box="$root/.bin/box" fails=0
tmp="$(cd "$(mktemp -d /tmp/box-vm.XXXXXX)" && pwd -P)"; servers="" # short: a socket's path has 104 bytes
trap '[ -z "$servers" ] || kill $servers 2>/dev/null; rm -rf "$tmp"' EXIT
export XDG_STATE_HOME="$tmp/state" XDG_CONFIG_HOME="$tmp/config" TMPDIR="$tmp"
unset GIT_DIR GIT_WORK_TREE; mkdir -p "$tmp/config/box"
repo="$tmp/repo"; git init -q "$repo"; cd "$repo" || exit 1
git config user.name Test; git config user.email test@example.invalid
echo one > a.txt; git add .; git commit -qm one; first="$(git rev-parse HEAD)"
echo two > a.txt; git commit -qam two; echo edited > a.txt; refs="$(git for-each-ref)"

ok() { echo "ok   $1"; }
bad() { echo "FAIL $1"; fails=$((fails + 1)); }
is() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1: got '$2', wanted '$3'"; fi; }
run() { out="$("$box" run "$@" 2>"$tmp/err")"; rc=$?; } # $out, $rc, $tmp/err
vms() { "$msb" ls --format json | jq -r --arg start "box-run-$1-" '.[].name | select(startswith($start))'; } # of one box run, by its process

gone() { # name, box's process: its VM is deleted, at the latest a moment after it
  local i; for i in $(seq 20); do [ -n "$(vms "$2")" ] || break; sleep 0.1; done
  is "$1" "$(vms "$2")" ""
}
# A server on a Unix socket: answers each line with its name and that line.
serve() { # path name
  cat > "$tmp/serve.js" <<'JS'
const [, , path, name] = process.argv
require("net").createServer((c) => c.on("error", () => {}).once("data", (d) => c.end(`${name}: ${d}`))).listen(path)
JS
  node "$tmp/serve.js" "$1" "$2" & servers="$servers $!"
  local i; for i in $(seq 50); do [ ! -S "$1" ] || return 0; sleep 0.1; done; bad "the test's own server started"
}

case "$group" in
command) # --- One command, on a commit
run -- sh -c 'echo out; echo err >&2; exit 37'
is "its own exit code and output" "$rc $out" "37 out"
is "  its errors apart from that" "$(grep -c '^err$' "$tmp/err")" 1
run -- cat a.txt; is "what is committed, not what is edited" "$rc $out" "0 two"
run --commit "$first" -- sh -c 'cat a.txt; git rev-parse HEAD; git status --porcelain'
is "the commit it is given, in a clean clone" "$rc $out" "0 one
$first"
run -- sh -c 'kill -9 $$'; is "a killed command has the usual code" "$rc" 137
run -- no-such-command; is "one that isn't there too" "$rc" 127
is "no VM is left" "$("$msb" ls --format json | jq -r '.[].name | select(startswith("box-run-"))' | while read -r n; do p="${n#box-run-}"; kill -0 "${p%%-*}" 2>/dev/null || echo "$n"; done)" ""
is "nothing new in the repo" "$(git for-each-ref)$(git status --porcelain)" "$refs M a.txt"
;;
login) # --- No model's login, and no real one for the registry
fake="$(cat "$BOX_TEST_LOGIN")"
cat > "$tmp/config/box/settings.json" <<'S'
{ "claude": { "address": "https://models.example.com", "variable": "ANTHROPIC_API_KEY", "headers": ["x-api-key"], "login": "box/claude" },
  "registry": { "address": "https://postman-echo.com/get", "login": "box/test-npm" } }
S
cat > "$tmp/look.sh" <<'IN'
env | grep -E '^(CLAUDE|ANTHROPIC|AI_GATEWAY|COPILOT)' && echo "a model's login"
for site in api.anthropic.com ai-gateway.vercel.sh models.example.com registry.npmjs.org; do
  curl -sS -m 10 -o /dev/null "https://$site/" 2>/dev/null && echo "$site is reached"
done
echo "holds $BOX_NPM_LOGIN"
grep -c _authToken ~/.npmrc
# The VM isn't told what it is, so this looks for anything of that shape.
grep -rhaoE 'made-up-npm-login-[0-9]+' /proc/[0-9]*/environ /home /tmp /work /etc /run /root 2>/dev/null
curl -sS -m 20 -H "authorization: Bearer $BOX_NPM_LOGIN" https://postman-echo.com/get | jq -r .headers.authorization
IN
run -- sh -c "$(cat "$tmp/look.sh")"
is "no model's login or address, a placeholder for npm's, and the real one arrives" "$out" "holds \$MSB_BOX_NPM_LOGIN
1
Bearer $fake"
rm "$tmp/config/box/settings.json"
run -- sh -c 'env | grep -cE "LOGIN|TOKEN|API_KEY"; npm view left-pad version'
is "without settings there is no login at all, and npm works" "$rc $out" "0 0
1.3.0"
;;
socket) # --- One socket, and nothing else of the Mac
serve "$tmp/given.sock" given; serve "$tmp/other.sock" other
python3 -u -m http.server --bind 0.0.0.0 0 >"$tmp/http" 2>&1 & servers="$servers $!"
for i in $(seq 50); do port="$(sed -nE 's/.*port ([0-9]+).*/\1/p' "$tmp/http")"; [ -z "$port" ] || break; sleep 0.1; done
lan="$(ipconfig getifaddr en0 || ipconfig getifaddr en1)"
is "the test's own web server answers on the Mac" "$(curl -s -m 5 -o /dev/null -w '%{http_code}' "http://127.0.0.1:$port/")" 200
cat > "$tmp/look.sh" <<'IN'
port="$1"; shift
node -e 'require("net").connect("/run/box.sock").on("data", (d) => process.stdout.write(d)).write("hello\n")'
find / -xdev -type s 2>/dev/null | grep -v '^/run/box.sock$'
ls /run/box.sock
for cid in 1 2 3; do for p in 1 22 80 1024 4999 5001 5002 "$port"; do
  echo x | timeout 2 socat -t1 - "VSOCK-CONNECT:$cid:$p" >/dev/null 2>&1 && echo "vsock $cid:$p is open"
done; done
gateway="$(awk '$2 == "00000000" { print $3; exit }' /proc/net/route | sed 's/\(..\)\(..\)\(..\)\(..\)/0x\4 0x\3 0x\2 0x\1/' | xargs printf '%d.%d.%d.%d')"
for host in "$gateway" "$@"; do
  curl -s -m 3 -o /dev/null "http://$host:$port/from-a-box" && echo "$host:$port is reached"
done
echo looked
IN
run --socket "$tmp/given.sock" -- sh -c "$(cat "$tmp/look.sh")" sh "$port" 127.0.0.1 host.microsandbox.internal ${lan:+"$lan"}
is "the socket given answers, and nothing else does" "$rc $out" "0 given: hello
/run/box.sock
looked"
# "Send, end, read": the client has ended its side long before the answer.
cat > "$tmp/slow.js" <<'JS'
require("net").createServer({ allowHalfOpen: true }, (c) => { let q = ""
  c.on("error", () => {}).on("data", (d) => (q += d)).on("end", () => setTimeout(() => c.end(`slow: ${q}`), 2500)) }).listen(process.argv[2])
JS
node "$tmp/slow.js" "$tmp/slow.sock" & servers="$servers $!"; for i in $(seq 50); do [ ! -S "$tmp/slow.sock" ] || break; sleep 0.1; done
web="$(grep -c GET "$tmp/http") $(grep -c from-a-box "$tmp/http")"
run --socket "$tmp/slow.sock" -- node -e 'require("net").connect({ path: "/run/box.sock", allowHalfOpen: true }).on("data", (d) => process.stdout.write(d)).end("asked")'
is "a slow answer arrives, though the asker has ended its side" "$rc $out" "0 slow: asked"
is "  and the Mac's web server saw nothing of it" "$web" "1 0"
run -- sh -c 'ls /run/box.sock; echo x | timeout 2 socat -t1 - VSOCK-CONNECT:2:5000; true' 2>/dev/null
is "without --socket there is none" "$rc $out" "0 "
;;
interrupted) # --- Interrupted, at any moment
staged() { "$msb" ls --format json | jq -r '.[].name | select(startswith("archive-stage-"))' | sort; } # what a cut-short msb leaves
before="$(staged)"
for at in 0.15 0.25 0.4 0.7 1 1.5 3; do for sig in TERM INT HUP; do
  ( # A group of its own, and INT and HUP to all of it, as from a terminal. A shell starts what
    # it puts in the background with INT ignored, and box couldn't trap it then: hence python.
    python3 -c 'import os, signal, sys; signal.signal(signal.SIGINT, signal.SIG_DFL); os.setsid(); os.execv(sys.argv[1], sys.argv[1:])' \
      "$box" run -- sleep 300 >/dev/null 2>&1 & p=$!
    sleep "$at"
    if [ $sig = TERM ]; then kill -TERM $p; else kill -$sig -- -$p; fi
    for i in $(seq 100); do kill -0 $p 2>/dev/null || break; sleep 0.1; done
    kill -KILL $p 2>/dev/null; rc=0; wait $p || rc=$? # one that took no notice fails, and doesn't hang
    case $sig in TERM) want=143 ;; INT) want=130 ;; HUP) want=129 ;; esac
    is "$sig after $at s: its code" "$rc" $want
    gone "  and its VM is gone" $p
    [ $fails = 0 ]
  ) >"$tmp/i-$at-$sig" 2>/dev/null &
  pids="${pids:-} $!"
done; for p in $pids; do wait "$p" || fails=$((fails + 1)); done; pids=""; done
cat "$tmp"/i-*
is "no half-made VM is left behind" "$(comm -13 <(echo "$before") <(staged))" ""
is "no folder is left behind" "$(find "$tmp" -mindepth 1 -maxdepth 1 -name 'box-*')" ""
;;
making) # --- A box that is interrupted while it is made, and several commands on one
cat > "$tmp/config/box/settings.json" <<'S'
{ "claude": { "address": "https://postman-echo.com", "variable": "ANTHROPIC_API_KEY", "headers": ["x-api-key"], "login": "box/test-npm" } }
S
for at in 0.2 0.3 0.4 0.5 0.8 1.2 4; do for sig in TERM INT HUP; do
  (
    id="$(uuidgen | tr 'A-Z' 'a-z')"
    python3 -c 'import os, signal, sys; signal.signal(signal.SIGINT, signal.SIG_DFL); os.setsid(); os.execv(sys.argv[1], sys.argv[1:])' \
      "$box" claude --id "$id" -p hi >/dev/null 2>&1 </dev/null & p=$!
    sleep "$at"
    if [ $sig = TERM ]; then kill -TERM $p; else kill -$sig -- -$p; fi 2>/dev/null
    for i in $(seq 30); do kill -0 $p 2>/dev/null || break; sleep 0.1; done
    pkill -f " exec -t .* box-$id -- " # an agent that had started, which box waits for
    for i in $(seq 50); do kill -0 $p 2>/dev/null || break; sleep 0.1; done
    kill -KILL $p 2>/dev/null; wait $p
    # Nothing at all, or, when its agent had started, a whole box, which box can delete.
    if [ -d "$tmp/state/box/$id" ]; then "$box" rm "$id" >/dev/null 2>"$tmp/rm-$id" && ok "$sig after $at s: a whole box" || bad "$sig after $at s: $(cat "$tmp/rm-$id")"
    else is "$sig after $at s: nothing" "$("$msb" ls --format json | jq -r --arg n "box-$id" '.[].name | select(. == $n)')" ""; fi
    "$msb" rm -q -f "box-$id" >/dev/null 2>&1; [ $fails = 0 ]
  ) >"$tmp/m-$at-$sig" 2>/dev/null &
  pids="${pids:-} $!"
done; for p in $pids; do wait "$p" || fails=$((fails + 1)); done; pids=""; done
cat "$tmp"/m-*
is "both kinds were seen" "$(cat "$tmp"/m-* | grep -oE '(nothing|a whole box)$' | sort -u | wc -l | tr -d ' ')" 2
is "no folder is left behind" "$(find "$tmp" -mindepth 1 -maxdepth 1 -name 'box-*')" ""
id="$(uuidgen | tr 'A-Z' 'a-z')"; "$box" claude --id "$id" -p hi >/dev/null 2>&1 </dev/null & p=$!
early=""; for i in $(seq 40); do case "$("$box" conversation "$id" 2>&1)" in *"no box"*) ;; *"still being made"*) early=1 ;; *) break ;; esac; done
is "asked for early, it says it is being made" "$early" 1
wait $p; "$msb" start -q "box-$id" >/dev/null
"$msb" exec --no-tty --no-stdin -u node "box-$id" -- sh -c 'mkdir -p /home/node/.claude/projects/x; echo "{}" > /home/node/.claude/projects/x/'"$id"'.jsonl; cd /work/repo; git commit -q --allow-empty -m new; sync'
"$msb" stop -q "box-$id" >/dev/null
for n in 1 2 3; do "$box" conversation "$id" -n 1 > "$tmp/read$n" 2>/dev/null & pids="$pids $!"; done
"$box" pull "$id" 2>/dev/null; is "several at once on a stopped box: the pull works" "$? $(git log -1 --format=%s "box/$id")" "0 new"
wait $pids; is "  and each read" "$(cat "$tmp"/read? | grep -c '^{')" 3
is "  and it is stopped after" "$("$box" ls --json | jq -r '.[].state')" stopped
"$box" rm "$id" 2>/dev/null; is "  and can be deleted" "$?" 0
;;
killed) # --- What box can't see to itself
"$box" run -- sleep 300 >/dev/null 2>&1 & p=$!
for i in $(seq 100); do [ -z "$(vms $p)" ] || break; sleep 0.1; done; sleep 1
kill -KILL $p; wait $p 2>/dev/null
[ -n "$(vms $p)" ] && ok "box killed outright leaves its VM" || bad "box killed outright leaves its VM: the test shows nothing"
run -- true; is "and the next box run deletes it" "$rc $(vms $p)" "0 "
"$box" run -- sleep 300 2>"$tmp/err2" & p=$!
for i in $(seq 100); do [ -z "$(vms $p)" ] || break; sleep 0.1; done; sleep 1.5
"$msb" rm -q -f "$(vms $p)"; rc=0; wait $p || rc=$?
is "a VM that ends early isn't the command's failure" "$rc $(grep -c 'VM ended before' "$tmp/err2")" "125 1"
;;
*) echo "no group $group: $groups" >&2; exit 2 ;;
esac
[ $fails = 0 ] || { echo "$group: $fails failed"; exit 1; }
