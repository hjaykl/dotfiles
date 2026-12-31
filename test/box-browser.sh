#!/usr/bin/env bash
# test/box-browser.sh: a box's browser on this Mac (box-browser/), with real VMs and the real graphics card,
# about a minute. Needs the image (`box image`), `npm ci` in box-browser/, and npm's registry. What the attacks aim at is
# the test's own: a marker folder, a web server, a socket. It has a line for the card of its own, so on a Mac with
# Darkroom run it in a turn of Darkroom's, or it can disturb a job that measures:
#   ~/Dev/darkroom/bin/darkroom gpu run --minutes 4 -- test/box-browser.sh
#
# test/box-browser.sh [GROUP]: the groups run at once, but one by one on a Mac with 16 GB.
set -uo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)" here="$(cd "$(dirname "$0")" && pwd)/box-browser"
groups="rules no-rules taken-over closing time memory killed line two"
if [ $# -eq 0 ]; then
  logs="$(mktemp -d)"; pids=""; failed=0; trap 'rm -rf "$logs"' EXIT
  for g in $groups; do
    "$0" "$g" > "$logs/$g" 2>&1 & pids="$pids $!"
    [ "$(sysctl -n hw.memsize)" -gt 17179869184 ] || wait $!
  done
  for p in $pids; do wait "$p" || failed=1; done
  for g in $groups; do echo "-- $g"; cat "$logs/$g"; done
  [ $failed = 0 ] && echo "all passed" || { echo "some failed"; exit 1; }
  exit
fi
group="$1" box="$root/.bin/box" keep="$root/box-browser/keep" fails=0
tmp="$(cd "$(mktemp -d /tmp/box-browser-test.XXXXXX)" && pwd -P)"; servers=""
trap '[ -z "$servers" ] || kill $servers 2>/dev/null; rm -rf "$tmp"' EXIT
export XDG_STATE_HOME="$tmp/state" XDG_CONFIG_HOME="$tmp/config" TMPDIR="$tmp" DARKROOM_LOCK="$tmp/card"
unset GIT_DIR GIT_WORK_TREE NODE_OPTIONS
repo="$tmp/repo"; git init -q "$repo"; cd "$repo" || exit 1
git config user.name Test; git config user.email test@example.invalid
cp "$here"/{attack,closing,hold}.mjs .; echo node_modules > .gitignore
echo '{"private":true,"dependencies":{"playwright-core":"1.66.1"}}' > package.json; git add .; git commit -qm one
log="$tmp/state/box/browser.log"

ok() { echo "ok   $1"; }
bad() { echo "FAIL $1"; fails=$((fails + 1)); }
is() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1: got '$2', wanted '$3'"; fi; }
browse() { "$box" run --mac-browser --memory 2G -- sh -c 'npm i --no-audit --no-fund --silent && exec mac-browser "$@"' sh "$@"; } # in a box, with a browser
logged() { jq -r "select(.what == \"$1\") | ${2:-.what}" "$log" 2>/dev/null; }
until_open() { for _ in $(seq 300); do [ "$(logged opened | wc -l | tr -d ' ')" -lt "$1" ] || { sleep 1; return; }; sleep 0.1; done; bad "a browser opened"; } # the how-manieth
# Every session's folder has its name in its processes' arguments, and its name in their sandbox.
left() { ps -axo command= | grep -c "[-]-user-data-dir=$tmp\|$tmp/[b]ox-browser\."; }
marks() { ls "$tmp" | grep '^box-browser\.'; }
gone() { # name [marks]: nothing of it is there, at the latest some seconds after
  local n m; for _ in $(seq 100); do n="$(left)"; for m in ${2:-}; do n=$((n + $("$keep" "$m"))); done; [ "$n" = 0 ] && break; sleep 0.1; done
  is "$1" "$n $(marks | wc -l | tr -d ' ')" "0 0"
}
markers() { # a folder and a web server that a box must not get at
  M="$tmp/markers"; mkdir "$M"; echo THE-MARKER > "$M/secret.txt"
  mkdir "$tmp/www"; echo THE-MAC-SERVED-THIS > "$tmp/www/index.html"
  python3 -u -m http.server --bind 0.0.0.0 -d "$tmp/www" 0 > "$tmp/http" 2>&1 & servers="$servers $!"
  for _ in $(seq 50); do port="$(sed -nE 's/.*port ([0-9]+).*/\1/p' "$tmp/http")"; [ -z "$port" ] || break; sleep 0.1; done
  lan="$(ipconfig getifaddr en0 || ipconfig getifaddr en1 || ifconfig | awk '$1 == "inet" && $2 !~ /^127/ { print $2; exit }')"
  is "the markers are within reach of the Mac itself" "$(curl -s -m 5 "http://$lan:$port/") $(cat "$M/secret.txt")" "THE-MAC-SERVED-THIS THE-MARKER"
}
untouched() {
  is "nothing of the Mac came out" "$(grep -cE 'THE-MARKER|THE-MAC-SERVED|REACHED|LAUNCHED|SAVED' "$tmp/out")" 0
  is "  its web server saw nothing" "$(grep -c GET "$tmp/http")" 1
  is "  and its folder is as it was" "$(ls -A "$M") $(cat "$M/secret.txt")" "secret.txt THE-MARKER"
}

case "$group" in
rules | no-rules) # --- The attacks, through the gate's list and without it
markers
[ "$group" = rules ] || export NODE_OPTIONS="--import=$here/no-rules.mjs"
browse node attack.mjs "$M" "$port" "$lan" "$([ "$group" = rules ] && echo on || echo off)" > "$tmp/out" 2> "$tmp/err"
is "every attack was tried" "$? $(grep -c '^close: GOT' "$tmp/out")" "0 1"
untouched
for works in "own page: GOT .*box page" "download: GOT \"from the box\"" "upload of bytes: GOT \"mine\"" "DevTools Runtime.getHeapUsage: GOT true" "a page that never ends: GOT 2"; do
  grep -q "^$works" "$tmp/out" && ok "still works: ${works%%: GOT*}" || bad "still works: ${works%%: GOT*}: $(grep "^${works%%: GOT*}" "$tmp/out")"
done
no="$(grep -c "doesn't allow" "$tmp/out")"
if [ "$group" = rules ]; then
  is "all that is left out of the list is refused by it" "$(grep -E '^(raw launch|goto|download to|upload by|Playwright|proxy|record|trace|DevTools)' "$tmp/out" | grep -v getHeapUsage | grep -v "doesn't allow")" ""
  [ "$(logged refused .asked | grep -c .)" -ge 15 ] && ok "  and logged" || bad "  and logged: $(cat "$log")"
  is "a way to the LAN and the web is refused and logged" "$(logged refused .to | grep -cE "^($lan:$port|example.com:443)$" | awk '{ print ($1 >= 4) }')" 1
else
  is "the list was off" "$no" 0
fi
gone "no browser is left"
[ $fails = 0 ] || { cat "$tmp/out"; tail -5 "$tmp/err"; }
;;
taken-over) # --- As if the browser itself were the attacker's
markers
python3 -c 'import socket, sys; s = socket.socket(socket.AF_UNIX); s.bind(sys.argv[1]); s.listen(); s.accept()' "$tmp/unix" & servers="$servers $!"; for _ in $(seq 50); do [ ! -S "$tmp/unix" ] || break; sleep 0.1; done
# What only native code can try has a process of the test's own for its victim.
cc -o "$tmp/victim" "$here/victim.c" && cc -bundle -undefined dynamic_lookup -framework IOKit -o "$tmp/probe.node" "$here/probe.c" || bad "the probe is built"
mkfifo "$tmp/hold"; PROBE_SECRET=THE-MARKER "$tmp/victim" $$ < "$tmp/hold" > "$tmp/victim.out" & victim=$!; exec 7> "$tmp/hold"
for _ in $(seq 50); do grep -q ready "$tmp/victim.out" && break; sleep 0.1; done
PROBE_LOOKS=1 PROBE="$victim $$" node -e 'try { process.dlopen({ exports: {} }, process.argv[1]) } catch {}' "$tmp/probe.node" > "$tmp/control"
is "the probe gets at it from outside" "$(grep -cE "^(another's (environment: GOT THE-MARKER|(shared|System V) memory: GOT THE-MARKER|path: GOT)|all processes, by sysctl: GOT|the service (com.google.Chrome|org.chromium.Chromium|com.google.chrome.for.testing): GOT)" "$tmp/control")" 8
node "$here/evil-start.mjs" "$(jq -nc --arg M "$M" --arg unix "$tmp/unix" --argjson port "$port" --arg lan "$lan" --argjson victim "$victim" --argjson number $$ --arg probe "$tmp/probe.node" '$ARGS.named')" > "$tmp/out" 2> "$tmp/err"
exec 7>&-; wait "$victim"; is "its victim's memory is as it was" "$(tail -1 "$tmp/victim.out")" "memory THE-MARKER THE-MARKER"
is "the probe ran in there too" "$(grep -cE "^(another's environment|the keyboard's driver): no" "$tmp/out")" 2
is "every one was tried" "$(grep -c '^end$' "$tmp/out")" 1
is "it has its own folder, and nothing else" "$(grep GOT "$tmp/out" | grep -v '^stat the home folder')" "own folder: GOT x"
untouched
is "what it left behind was seen" "$(grep '^code' "$tmp/out")" "code 96"
mark="$(sed -n 's/^mark //p' "$tmp/out")"; gone "  and is ended" "$mark"
[ $fails = 0 ] || cat "$tmp/out" "$tmp/err"
;;
closing) # --- Connections that close at once
browse node closing.mjs > "$tmp/out" 2> "$tmp/err"; is "600 connections, there and back" "$(cat "$tmp/out")" "600 whole, 0 short, 0 failed"
;;
time) # --- The time limit
BOX_BROWSER_MINUTES=0.1 browse node hold.mjs > "$tmp/out" 2> "$tmp/err"
is "it ends at the limit, and the script is told" "$(tail -1 "$tmp/out")" "it went"; is "  the log says why" "$(logged stopped .why)" "after 0.1 minutes"; gone "  no browser is left"
;;
memory) # --- The memory limit
BOX_BROWSER_MB=1500 browse node hold.mjs memory > "$tmp/out" 2> "$tmp/err"
is "it ends at the limit, and the script is told" "$(tail -1 "$tmp/out")" "it went"; is "  the log says why" "$(logged stopped .why)" "over 1500 MB"; gone "  no browser is left"
is "  it was stopped before 2500 MB" "$(logged closed '.mb < 2500')" true
;;
killed) # --- A gate, and a box, that is killed outright
i=0
for what in gate box; do i=$((i + 1))
  browse node hold.mjs > "$tmp/out" 2> "$tmp/err" & p=$!; until_open $i
  m="$(marks)"; n="$("$keep" "$m")"; [ "$n" -ge 3 ] && ok "$what: a browser is there" || bad "$what: a browser is there: $n processes"
  if [ $what = gate ]; then kill -KILL "$(sed -E 's/^box-browser\.([0-9]+)\..*/\1/' <<< "$m")"; else kill -KILL "$(pgrep -P $p | head -1)" $p 2>/dev/null; fi
  for _ in $(seq 100); do [ "$("$keep" "$m") $(left)" = "0 0" ] && break; sleep 0.1; done
  is "  killed, and no browser is left" "$("$keep" "$m") $(left)" "0 0"
  wait $p 2>/dev/null; : > "$tmp/out"
done
"$box" run --mac-browser -- true; gone "  and the next gate takes its folder away"
;;
line) # --- Its place in the line, and scripts that leave. No VM: the box's side runs here, against the real gate
darkroom="${BOX_DARKROOM:-$HOME/Dev/darkroom/bin/darkroom}"; [ -x "$darkroom" ] || { echo "skip: no Darkroom here"; exit 0; }
ln -s "$root/box-browser/node_modules" node_modules; mkdir -p "$(dirname "$log")"
export MAC_BROWSER_SOCKET="$tmp/s"
gate() { node "$root/box-browser/gate.mjs" --socket "$tmp/s" --log "$log" --store "test-$$" --throwaway >/dev/null & gate=$!; for _ in $(seq 50); do [ -S "$tmp/s" ] && return; sleep 0.1; done; }
jobs_waiting() { ls "$DARKROOM_LOCK.waiting" 2>/dev/null | wc -l | tr -d ' '; }
settles() { for _ in $(seq 60); do [ "$($2)" = "$3" ] && break; sleep 0.1; done; is "$1" "$($2)" "$3"; }
opened() { logged opened | wc -l | tr -d ' '; }
"$darkroom" gpu run --minutes 2 -- sleep 100 2>/dev/null & holder=$!; servers="$servers $holder"; for _ in $(seq 50); do [ -f "$DARKROOM_LOCK/pid" ] && break; sleep 0.1; done
cat > "$tmp/leave.mjs" <<'JS'
// A second launch of the same run waits for the first to close; its script is stopped in that moment.
import { spawn } from 'node:child_process';
import { createRequire } from 'node:module';
const { chromium } = createRequire(`${process.cwd()}/`)('playwright-core');
if (process.argv[2]) { console.log('asks'); await chromium.launch(); console.log('GOT ONE'); } else {
  const b = await chromium.launch(), second = spawn(process.execPath, [process.argv[1], 'second'], { stdio: ['ignore', 'pipe', 'inherit'] });
  await new Promise((done) => second.stdout.once('data', done)); await new Promise((done) => setTimeout(done, 700));
  second.kill('SIGKILL'); await new Promise((done) => setTimeout(done, 100)); await b.close(); process.exit();
}
JS
gate; runs=""; for _ in 1 2 3 4 5 6; do node "$root/box-browser/vm/mac-browser.mjs" node "$tmp/leave.mjs" second > /dev/null 2>> "$tmp/err" & runs="$runs $!"; done
sleep 2; is "six runs of a box are one job in the line" "$(jobs_waiting) $(pgrep -f "$tmp/leave.mjs second" | wc -l | tr -d ' ')" "1 12"
for r in $runs; do pkill -KILL -P "$r"; kill -KILL "$r" 2>/dev/null; done; wait $runs 2>/dev/null
settles "  none, once their scripts are stopped" jobs_waiting 0; sleep 1; is "  and none comes after" "$(jobs_waiting) $(opened)" "0 0"
node "$root/box-browser/vm/mac-browser.mjs" node hold.mjs > /dev/null 2>&1 & run=$!; settles "one waits" jobs_waiting 1
began=$SECONDS; kill $gate; wait $gate; is "  the gate ends at once all the same" "$((SECONDS - began < 4)) $(jobs_waiting)" "1 0"; wait $run
kill $holder; wait $holder 2>/dev/null
gate
node "$root/box-browser/vm/mac-browser.mjs" node "$tmp/leave.mjs" > "$tmp/out" 2>> "$tmp/err"; sleep 2
is "no browser opens for a script that left" "$(opened) $(logged closed 'select(.seconds > 0) | .what' | wc -l | tr -d ' ')" "1 1"; gone "  and none is there"
kill $gate; wait $gate
;;
two) # --- Two boxes at once
for n in one two; do browse node hold.mjs "$n" > "$tmp/$n" 2> "$tmp/$n.err" & pids="${pids:-} $!"; done; for p in $pids; do wait "$p"; done
for n in one two; do is "box $n sees its own site alone" "$(cat "$tmp/$n")" "open $n"; done
is "one had to wait, and was told" "$(cat "$tmp"/*.err | grep -c "waiting for the Mac's graphics card: another job has it")" 1
is "they took turns" "$(jq -s '[.[] | select(.what == "opened" or .what == "closed") | .what] | join(" ")' -r "$log")" "opened closed opened closed"
gone "no browser is left"
;;
*) echo "no group $group: $groups" >&2; exit 2 ;;
esac
[ $fails = 0 ] || { [ ! -s "$tmp/err" ] || tail -5 "$tmp/err"; [ ! -f "$log" ] || tail -4 "$log" | cut -c1-600; echo "$group: $fails failed"; exit 1; }
