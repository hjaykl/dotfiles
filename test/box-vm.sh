#!/usr/bin/env bash
# test/box-vm.sh: what test/box.sh can't show with its fake msb: real VMs, some ten
# seconds. Needs both images (`box image --browsers`) and the network, and stores a made-up login in the
# keychain for its time, box/test-npm. Boxes of yours are left alone: its state, settings
# and socket are in a temporary folder. The one agent it starts has the made-up login and an
# echo server for its model, so no model is paid for. fx has a stand-in for its model, on this Mac's
# loopback, and is left out where there is no image with it ("harnesses" in lib/box-settings.sh).
#
# test/box-vm.sh [GROUP]: the groups run at once, but one by one on a Mac with 16 GB. box runs in the
# bash this runs in, as in test/box.sh. With MSB_HOME set, all is in that microsandbox's folder.
set -uo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)" msb="${MSB_HOME:-$HOME/.microsandbox}/bin/msb"
groups="command browsers login socket cores fx fx-cut interrupted making killed"
if [ $# -eq 0 ]; then
  logs="$(mktemp -d)"; pids=""; failed=0
  trap 'rm -rf "$logs"; "$msb" secret remove box/test-npm >/dev/null 2>&1' EXIT
  printf 'made-up-npm-login-%s' "$RANDOM$RANDOM" > "$logs/made-up"
  "$msb" secret set --value-stdin box/test-npm < "$logs/made-up" >/dev/null || { echo "couldn't store the made-up login"; exit 1; }
  export BOX_TEST_LOGIN="$logs/made-up"
  for g in $groups; do
    "$BASH" "$0" "$g" > "$logs/$g" 2>&1 & pids="$pids $!"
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
unset GIT_DIR GIT_WORK_TREE BOX_HOME; mkdir -p "$tmp/config/box" "$tmp/bin"; ln -s "$BASH" "$tmp/bin/bash"; export PATH="$tmp/bin:$PATH"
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
run -- jq -c .attribution /home/node/.claude/settings.json; is "the image has Claude sign nothing" "$rc $out" '0 {"commit":"","pr":"","sessionUrl":false}'
run -- cat a.txt; is "what is committed, not what is edited" "$rc $out" "0 two"
run --commit "$first" -- sh -c 'cat a.txt; git rev-parse HEAD; git status --porcelain'
is "the commit it is given, in a clean clone" "$rc $out" "0 one
$first"
run -- sh -c 'kill -9 $$'; is "a killed command has the usual code" "$rc" 137
run -- no-such-command; is "one that isn't there too" "$rc" 127
is "no VM is left" "$("$msb" ls --format json | jq -r '.[].name | select(startswith("box-run-"))' | while read -r n; do p="${n#box-run-}"; kill -0 "${p%%-*}" 2>/dev/null || echo "$n"; done)" ""
is "nothing new in the repo" "$(git for-each-ref)$(git status --porcelain)" "$refs M a.txt"
;;
browsers) # --- Playwright's two, as the agent's user, and what they reach
cat > page.html <<'H'
<!doctype html><title>page</title><h1>The repo's own page</h1><button onclick="this.textContent = 'clicked'">not yet</button>
H
cat > look.mjs <<'JS'
import { createServer } from "node:http"
import { readFileSync } from "node:fs"
const { chromium, webkit } = (await import("/usr/local/lib/node_modules/playwright/index.mjs")).default
const server = createServer((_, a) => a.setHeader("content-type", "text/html").end(readFileSync("page.html"))).listen(0)
await new Promise((ready) => server.once("listening", ready))
for (const type of [chromium, webkit]) {
  const browser = await type.launch(), page = await browser.newPage()
  // For a bare address msb answers in the site's place, and WebKit shows that as a page.
  const goes = (url) => page.goto(url, { timeout: 10000 }).then(async (a) => (await a.text()).includes('"network_policy_denied"') ? "refused" : a.status(), () => "refused")
  await page.goto(`http://localhost:${server.address().port}/`); await page.click("button")
  const picture = await page.screenshot()
  console.log(type.name(), await page.textContent("button"), picture.subarray(1, 4).toString(), picture.length > 2000,
    await goes("https://registry.npmjs.org/left-pad/1.3.0"), await goes("https://example.com/"), await goes("https://1.1.1.1/"))
  await browser.close()
}
process.exit()
JS
git add page.html look.mjs; git commit -qm page
both="chromium clicked PNG true 200 refused refused
webkit clicked PNG true 200 refused refused"
run --browsers -- sh -c 'whoami; node look.mjs'
is "a page of the repo's opens in both, is clicked and leaves a picture; only what the box may is reached" "$rc $out" "0 node
$both"
run --browsers -- sh -c 'mkdir /tmp/old; cd /tmp/old; npm install --silent playwright@1.63.0; node -e "require(\"playwright\").chromium.launch().catch((e) => console.log(e.message))"'
is "another Playwright's error names the one that is here" "$(grep -c "doesn't exist at /opt/playwright-$(sed -n 's/^playwright=//p' "$root/.bin/lib/box-browsers.sh")/" <<< "$out")" 1
run -- sh -c 'command -v playwright certutil; ls -d /opt/playwright*; find / -xdev -iname "*chrom*shell*" -o -xdev -iname "*webkit*"; echo "none $PLAYWRIGHT_BROWSERS_PATH"' 2>/dev/null
is "a box made without them has none" "$out" "none "
# A kept box, stopped and started again. Its agent has the made-up login and no real model.
echo '{ "claude": { "address": "https://postman-echo.com", "variable": "ANTHROPIC_API_KEY", "headers": ["x-api-key"], "login": "box/test-npm" } }' > "$tmp/config/box/settings.json"
id="$(uuidgen | tr 'A-Z' 'a-z')"; "$box" claude --browsers --id "$id" -p hi >/dev/null 2>&1 </dev/null
"$msb" start -q "box-$id" >/dev/null
is "a box that is started again still has them" "$("$msb" exec --no-tty --no-stdin -u node -w /work/repo -e HOME=/home/node "box-$id" -- node look.mjs 2>&1)" "$both"
"$msb" rm -q -f "box-$id" >/dev/null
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
cores) # --- As many as it is told, and four without
run -- nproc; is "four cores" "$rc $out" "0 4"
run --cores 2 -- nproc; is "--cores 2" "$rc $out" "0 2"
;;
fx | fx-cut) # --- fx in a terminal, with its model at one port of this Mac
cat > "$tmp/model.js" <<'JS'
// A stand-in for a model (OpenAI's chat completions). It wants the key, has fx run what the last message has between
// << and >>, and then says "done". In LOG a line a request: whether it had the key, what was asked, of whom, and how
// many things he had said by then. In LOG.ran what the command gave, as fx tells its model.
const [, , key, log] = process.argv, fs = require("fs"), text = (c) => (typeof c === "string" ? c : (c || []).map((p) => p.text || "").join(""))
const note = (line) => fs.appendFileSync(log, line + "\n")
const server = require("http").createServer((q, a) => {
  let body = ""
  if (q.url === "/slow") { note("slow asked"); a.write("first\n"); return a.on("close", () => note("slow cut")) }
  q.on("data", (d) => (body += d)).on("end", () => {
    const known = q.headers.authorization === `Bearer ${key}`
    if (!known) { note(`no key ${q.url}`); return a.writeHead(401).end("wrong key") }
    const ask = JSON.parse(body), last = ask.messages.at(-1), command = text(last.content).match(/<<([^]*)>>/)?.[1]
    note(`key ${q.url} ${q.headers.host.replace(/\d+$/, "PORT")} ${ask.messages.filter((m) => m.role === "user" && text(m.content).includes("<<")).length}`)
    if (last.role === "tool") fs.writeFileSync(`${log}.ran`, text(last.content))
    const delta = ask.tools?.length && last.role === "user" && command
      ? { tool_calls: [{ index: 0, id: `call_${Date.now()}`, type: "function", function: { name: "shell", arguments: JSON.stringify({ action: "run", command }) } }] }
      : { content: "done" }
    a.writeHead(200, { "content-type": "text/event-stream" })
    const say = (choice, more) => a.write(`data: ${JSON.stringify({ id: "1", object: "chat.completion.chunk", model: ask.model, choices: choice, ...more })}\n\n`)
    say([{ index: 0, delta: { role: "assistant", ...delta }, finish_reason: null }])
    say([{ index: 0, delta: {}, finish_reason: delta.tool_calls ? "tool_calls" : "stop" }])
    say([], { usage: { prompt_tokens: 9, completion_tokens: 9, total_tokens: 18 } }); a.end("data: [DONE]\n\n")
  })
}).listen(0, "127.0.0.1", () => console.log(server.address().port))
JS
cat > "$tmp/type.py" <<'PY'
# type.py FILE WORDS...: runs WORDS in a terminal until FILE is there, gives it a moment to end its turn, and ends it by
# its own word. What the terminal showed goes to stdout; the code is the program's.
import os, pty, select, sys, time, struct, fcntl, termios
file, words = sys.argv[1], sys.argv[2:]
pid, fd = pty.fork()
if pid == 0: os.execv(words[0], words)
fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", 40, 120, 0, 0))
start, there, quit = time.time(), None, 0
while time.time() - start < 45:
    if select.select([fd], [], [], 0.1)[0]:
        try: got = os.read(fd, 65536)
        except OSError: break
        if not got: break
        os.write(1, got)
    if there is None and os.path.exists(file): there = time.time()
    if there and quit == 0 and time.time() - there > 1.5: os.write(fd, b"/quit"); quit = 1
    if quit == 1 and time.time() - there > 2: os.write(fd, b"\r"); quit = 2
else: os.kill(pid, 15)
sys.exit(os.waitstatus_to_exitcode(os.waitpid(pid, 0)[1]))
PY
key="$(cat "$BOX_TEST_LOGIN")"
node "$tmp/model.js" "$key" "$tmp/asked" > "$tmp/port" & servers="$servers $!"
node "$tmp/model.js" "$key" "$tmp/other-asked" > "$tmp/other-port" & servers="$servers $!"
for i in $(seq 50); do [ -s "$tmp/port" ] && [ -s "$tmp/other-port" ] && break; sleep 0.1; done; port="$(cat "$tmp/port")" other="$(cat "$tmp/other-port")"
echo "{\"harnesses\":[\"fx\"],\"fx\":{\"address\":\"http://127.0.0.1:$port/v1\",\"model\":\"stand-in\",\"login\":\"box/test-npm\",\"connection\":{\"model_defaults\":{\"context_window\":200000}}}}" > "$tmp/config/box/settings.json"
turn() { # box's words, and last what fx is to run: $rc, $ran, and the terminal in $tmp/shown
  local command="${!#}"; rm -f "$tmp/asked.ran"
  python3 "$tmp/type.py" "$tmp/asked.ran" "$box" "${@:1:$#-1}" "Run <<$command>>" > "$tmp/shown" 2>&1; rc=$?
  ran="$(jq -r .output_delta "$tmp/asked.ran" 2>&1)"
}
state() { "$box" ls --json | jq -r --arg id "$id" '.[] | select(.id == $id).state'; }
id="$(uuidgen | tr 'A-Z' 'a-z')"
if [ -z "$("$msb" snap ls --format json | jq -r '.[].name | select(startswith("box-fx-"))')" ]; then echo "skip $group: no image with fx"; exit 0; fi
if [ $group = fx ]; then
cat > "$tmp/look.sh" <<'IN'
echo "holds $BOX_MODEL_KEY"; whoami
grep -rhaoE 'made-up-npm-login-[0-9]+' /proc/[0-9]*/environ /home /tmp /work /etc /run /root 2>/dev/null
for u in https://example.com/ https://api.anthropic.com/ https://releases.fx.sh/ http://127.0.0.1:OTHER/ http://host.microsandbox.internal:OTHER/ http://1.1.1.1/; do
  a="$(curl -sS -m 5 "$u" 2>/dev/null)" || continue
  case "$a" in *'"network_policy_denied"'*) ;; *) echo "$u is reached" ;; esac # msb's own answer, in the place of a bare address
done
command -v lsof; fx --version | grep -oE '[0-9.]+' | head -1; jq -c '[.auto_upgrade, .permission_mode]' ~/.fx/settings.json
curl -sN -m 1 http://127.0.0.1:PORT/slow
echo done > made.txt; git add made.txt; git -c user.name=fx -c user.email=fx@box commit -qm made; node --version | cut -d. -f1
IN
turn fx --id "$id" --memory 2G "$(sed "s/OTHER/$other/g; s/PORT/$port/" "$tmp/look.sh")"
is "a turn in a terminal: nobody is asked, a placeholder is all it holds, and nothing else is reached" "$rc $ran" "0 holds \$MSB_BOX_MODEL_KEY
node
/usr/bin/lsof
$(sed -nE 's/^fx=([0-9.]+) .*/\1/p' "$root/.bin/lib/box-fx.sh")
[false,\"full-access\"]
first
v24"
is "its model was reached through the one port, with the real key" "$(grep ^key "$tmp/asked" | sort -u)" "key /v1/chat/completions host.microsandbox.internal:PORT 1"
is "  and an answer that the asker no longer wanted was cut" "$(grep slow "$tmp/asked" | xargs)" "slow asked slow cut"
is "  the placeholder sent straight is refused" "$(curl -s -m 5 -H 'Authorization: Bearer $MSB_BOX_MODEL_KEY' -d '{}' "http://127.0.0.1:$port/v1/chat/completions")" "wrong key"
is "  and the other port heard nothing" "$(cat "$tmp/other-asked" 2>/dev/null)" ""
is "the terminal is told what fx does" "$(grep -aqF '7501;state=' "$tmp/shown" && echo told)" told
is "its VM is stopped after" "$(state)" stopped
: > "$tmp/asked"; turn --resume "$id" "git log -1 --format=%s; git -c user.name=fx -c user.email=fx@box commit -q --allow-empty -m again"
is "box --resume: the same conversation, and its model again" "$rc $ran $(grep ^key "$tmp/asked" | sort -u)" "0 made key /v1/chat/completions host.microsandbox.internal:PORT 2"
"$box" pull "$id" 2>"$tmp/pulled" || cat "$tmp/pulled"; is "its commits come out" "$(git log -2 --format=%s "box/$id" | xargs)" "again made"
is "  the repo's own identity on both, author and committer, though fx gave another" "$(git log -2 --format='%an <%ae> %cn <%ce>' "box/$id" | sort -u)" "Test <test@example.invalid> Test <test@example.invalid>"
is "  and its conversation" "$("$box" conversation "$id" 2>/dev/null | grep -q 'Run <<git log' && echo there)" there
"$box" rm "$id" 2>/dev/null; is "it can be deleted" "$? $(state)" "0 "
else # ended from outside while its VM starts: never left running with nobody in it
turn fx --id "$id" "echo hi"; is "a box that is there, and stopped" "$rc $ran $(state)" "0 hi stopped"
for at in 0.1 0.2 0.3 0.4 0.5 0.6 0.8; do for sig in TERM HUP; do
  "$box" --resume "$id" >/dev/null 2>&1 </dev/null & p=$!; sleep "$at"; kill -$sig $p 2>/dev/null
  for i in $(seq 30); do kill -0 $p 2>/dev/null || break; sleep 0.1; done
  # Where its agent had started, box waits for that, and the VM goes on by design, as after a closed tab.
  in=""; ! pkill -f " exec -t .* box-$id -- " || in=" with its agent"
  wait $p; rc=$?; echo "$at $sig $rc $(state)$in"; "$msb" stop -q "box-$id" >/dev/null 2>&1
done; done > "$tmp/cut"; cat "$tmp/cut"
is "ended while its VM starts: that is stopped" "$(grep -vE ' stopped$| with its agent$' "$tmp/cut")" ""
is "  which was seen" "$(grep -qE ' (143|129) stopped$' "$tmp/cut" && echo seen)" seen
"$msb" rm -q -f "box-$id" >/dev/null
fi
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
# Another group's, which is being made just now, has that name too, and is gone in a moment.
for i in $(seq 100); do [ -n "$(comm -13 <(echo "$before") <(staged))" ] || break; sleep 0.1; done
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
"$box" pull "$id" 2>"$tmp/pulled"; rc=$?; [ $rc = 0 ] || cat "$tmp/pulled"
is "several at once on a stopped box: the pull works" "$rc $(git log -1 --format=%s "box/$id")" "0 new"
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
# Until the command is being run: before that box is still making the clone, and that is what it says failed.
for i in $(seq 300); do ! pgrep -f " exec .* box-run-$p-.* sleep 300" >/dev/null || break; sleep 0.1; done
"$msb" rm -q -f "$(vms $p)"; rc=0; wait $p || rc=$?
is "a VM that ends early isn't the command's failure" "$rc $(grep -c 'VM ended before' "$tmp/err2")" "125 1"
;;
*) echo "no group $group: $groups" >&2; exit 2 ;;
esac
[ $fails = 0 ] || { echo "$group: $fails failed"; exit 1; }
