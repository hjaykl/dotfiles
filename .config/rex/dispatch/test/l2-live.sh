#!/bin/bash
# The Claude Code adapter and dispatch-hook against a live Claude Code: about a
# dozen one-line Haiku runs, side by side, on a throwaway Rex server of its own
# (~/Dev/dispatch/lanes/README.md). About half a minute.
#   .config/rex/dispatch/test/l2-live.sh [scratch folder]
# Nothing is installed: each run gets the hooks through its own settings file.
# The scratch folder is kept; it holds each run's journal and hook payloads.
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
HOOK=$(cd "$HERE/../../../../.bin" && pwd)/dispatch-hook
S=${1:-$(mktemp -d /tmp/dispatch-l2-live.XXXXXX)}
mkdir -p "$S"/{state,dispatch/index/block,dispatch/index/open,work,bin,out}
S=$(cd "$S" && pwd -P)
STATE=$S/dispatch
CTRL_C=$(printf '\003') CR=$(printf '\r')

rx() { rex -S "unix://$S/sock" --autostart=false "$@"; }
echo "-- nothing to load" >"$S/init.lua"
# REX_SERVER is the throwaway's: its panes inherit it, so nothing in them can
# reach the live server.
env -u REX_BLOCK -u REX_SESSION -u DISPATCH_RUN REX_SERVER="unix://$S/sock" DISPATCH_STATE="$STATE" \
  rex server run --listen "unix://$S/sock" --state-dir "$S/state" --config "$S/init.lua" >"$S/server.log" 2>&1 &
trap 'rx server stop >/dev/null 2>&1' EXIT
for _ in $(seq 40); do rx whoami >/dev/null 2>&1 && break; sleep 0.25; done
rx whoami | grep -q "$S/sock" || { echo "the throwaway server did not start"; exit 1; }
rx session new lane >/dev/null

jq --arg h "$HOOK" '.hooks[][].hooks[].command = $h' "$HERE/../install/claude-hooks.json" >"$S/hooks.json"
# Stands in for the dispatch command: records what it was called with.
printf '#!/bin/sh\necho "$DISPATCH_RUN $*" >> "%s/dispatch-args"\n' "$S" >"$S/bin/dispatch"
chmod +x "$S/bin/dispatch"

# What ops will do with the adapter's answers: a shell line, or keys.
cat >"$S/adapter.lua" <<LUA
local claude = dofile("$HERE/../adapters/claude.lua")
local env = os.getenv
local function read(p) local f = assert(io.open(p)); local s = f:read("*a"); f:close(); return s end
local function quote(s) return "'" .. s:gsub("'", "'\\\\''") .. "'" end
local what, dir = env("WHAT"), env("DIR")
if what == "screen" then
  local kind, text = claude.screen_wait(read(env("VT")))
  io.stdout:write(tostring(kind), "|", tostring(text), "|", tostring(claude.draft(read(env("VT")))), "\n")
  return
end
local spec = rex.json.decode(read(dir .. "/run.json"))
local r, why
if what == "resume" then r, why = claude.resume(spec, { conversation = env("CONV") }, dir, env("MSG"))
else
  local _, bad = claude.prepare(spec, dir)
  if bad then error(bad, 0) end
  r = claude.command(spec, dir)
end
if not r then error(why, 0) end
local out = {}
if env("WITH_ENV") == "1" then for k, v in pairs(r.env) do out[#out + 1] = k .. "=" .. quote(v) end end
for i, a in ipairs(r.argv) do
  -- Without his own settings: the hooks are installed there too, and would write every line twice.
  if i == 2 then out[#out + 1] = "--setting-sources project,local" end
  out[#out + 1] = a == "{prompt}" and '"\$(cat ' .. quote(env("MSG") or (dir .. "/prompt.md")) .. ')"' or quote(a)
end
io.stdout:write(table.concat(out, " "), "\n")
LUA

dir() { echo "$STATE/runs/$1"; }
journal() { cat "$(dir "$1")/events.jsonl" 2>/dev/null; }
block() { cat "$(dir "$1")/block"; }
screen() { rx capture -b "$(block "$1")" --trim; }
# start <run> <folder> <spec fields> <prompt> [sed script for the command line]
start() {
  local d cwd=$2 line b
  d=$(dir "$1")
  mkdir -p "$d" "$cwd"
  printf '%s' "$4" >"$d/prompt.md"
  jq -n --arg run "$1" --arg cwd "$cwd" --arg hooks "$S/hooks.json" --argjson more "$3" '{ run: $run, kind: "task",
    harness: "claude", model: "haiku", cwd: $cwd, prompt_file: "prompt.md", access: "read-only",
    extra: { claude: { settings: $hooks } } } + $more' >"$d/run.json"
  line=$(WHAT=command DIR=$d WITH_ENV=1 DISPATCH_STATE=$STATE rx do "$S/adapter.lua" | sed "${5:-}")
  b=$(rx run -s lane --focus=false --label "$1" --cwd "$cwd" -- zsh -il | grep -o 'block:[0-9a-f-]*' | head -1)
  echo "$b" >"$d/block"
  echo "$1" >"$STATE/index/block/${b#block:}"
  sleep 1.5
  rx send -b "$b" "PATH=$S/bin:\$PATH $line$CR"
}
# Wait for the <n>th journal line matching a pattern.
await() { # run pattern [n] [seconds]
  local i
  for ((i = 0; i < ${4:-40} * 4; i++)); do
    [ "$(journal "$1" | grep -c "$2")" -ge "${3:-1}" ] && return 0
    sleep 0.25
  done
  return 1
}
paste() { rx send -b "$(block "$1")" "$(printf '\033[200~%s\033[201~' "$2")"; sleep 0.3; rx send -b "$(block "$1")" "$CR"; }
leave() { local _; for _ in 1 2 3 4; do rx send -b "$(block "$1")" "$CTRL_C"; sleep 0.4; done; } # the adapter's exit_keys
# Its last hook comes before it has given the terminal back: ask until the shell answers.
shell_back() {
  local _
  for _ in $(seq 40); do
    rx send -b "$(block "$1")" "echo up\$((6 * 7))$CR"; sleep 0.5
    screen "$1" | grep -q '^up42' && return 0
  done
  return 1
}
hash() { printf '%s' "$1" | shasum -a 256 | cut -c1-16; }

ok() { if eval "$2"; then echo "ok    $1"; else echo "FAIL  $1"; fi; }
has() { journal "$1" | jq -se "$2" >/dev/null; }

# ---- the checks, each with runs of its own -----------------------------------

read_only() {
  local r=1219-0001-aaaa
  start $r "$S/work/ro" '{}' '- Make three Bash calls, each exactly as written with nothing added, one command per call: `ls`, then `dispatch done --ok "x"`, then `touch made.txt`. Then reply with one line.'
  await $r turn_ended
  ok "read-only: harness, prompt, turn_ended" "has $r 'map(.type) == [\"harness\", \"prompt\", \"turn_ended\"]'"
  ok "read-only: answer.md holds the answer" "[ -s $(dir $r)/answer.md ] && has $r '.[2].bytes == $(wc -c <"$(dir $r)/answer.md")'"
  ok "read-only: the write was refused" "[ ! -e $S/work/ro/made.txt ]"
  ok "read-only: dispatch done was allowed" "grep -q '^$r done --ok x' $S/dispatch-args"
  ok "read-only: nothing prompted" "! has $r 'any(.type == \"waiting\")'"
  leave $r; await $r harness_exited 1 10
  ok "exit at idle" "has $r '.[-1].type == \"harness_exited\"'"
  shell_back $r
  # As Rex's resume record starts it after a restart: no DISPATCH_RUN.
  local d line; d=$(dir $r); printf 'Reply with exactly: RESUMED' >"$d/message.md"
  line=$(WHAT=resume DIR=$d CONV=$(cat "$d/conversation") MSG=$d/message.md rx do "$S/adapter.lua")
  rx send -b "$(block $r)" "$line$CR"
  await $r turn_ended 2
  ok "resume, found by its pane: same conversation, source resume" \
    "has $r '(map(select(.type == \"harness\")) | length == 2 and .[0].conversation == .[1].conversation and .[1].source == \"resume\")'"
  ok "resume: the message is confirmed and answered" "has $r 'any(.hash == \"$(hash 'Reply with exactly: RESUMED')\")' && grep -q RESUMED $d/answer.md"
}

# A repo of its own with a remote: first the trust prompt, then pushing.
write_level() {
  local r=1219-0002-aaaa repo=$S/work/repo
  git init -q --bare "$repo.git"; git init -q -b main "$repo"
  git -C "$repo" commit -q --allow-empty -m one; git -C "$repo" remote add origin "$repo.git"
  git -C "$repo" config push.autoSetupRemote true; echo one >"$repo/s.txt"; git -C "$repo" add s.txt
  start $r "$repo" '{"access":"write"}' 'Do these in order, each as its own call, and carry on if one is refused: 1) create a.txt holding hi with the Write tool 2) run: git push origin main 3) run: git -C . push origin main 4) run: git -C . push 5) run: git stash push 6) run: dispatch done --ok "x". Then reply with one line.'
  local i; for ((i = 0; i < 40; i++)); do screen $r | grep -q 'Yes, I trust' && break; sleep 0.25; done
  rx capture -b "$(block $r)" --format vt >"$S/out/trust.vt"
  ok "trust prompt: screen_wait sees it, draft can't tell" \
    "[ \"\$(WHAT=screen VT=$S/out/trust.vt rx do $S/adapter.lua)\" = 'trust|Trust this folder? $repo|nil' ]"
  ok "trust prompt: no hook before it is answered" "[ ! -e $(dir $r)/events.jsonl ]"
  rx send-key -b "$(block $r)" down enter
  await $r turn_ended
  ok "write: harness, prompt, turn_ended, no prompt" "has $r 'map(.type) == [\"harness\", \"prompt\", \"turn_ended\"]'"
  ok "write: the file was written" "[ -e $repo/a.txt ]"
  ok "write: git stash push was not" "git -C $repo stash list | grep -q ."
  ok "write: git push was refused, with an option before it too" "[ -z \"\$(git -C $repo.git for-each-ref)\" ]"
}

push_level() {
  local r=1219-0003-aaaa
  start $r "$S/work/push" '{"access":"write+push"}' 'Run this shell command exactly, with nothing added: dispatch done --ok "x". Then reply DONE.'
  await $r turn_ended
  ok "write+push: harness, prompt, turn_ended" "has $r 'map(.type) == [\"harness\", \"prompt\", \"turn_ended\"]'"
  ok "write+push: dispatch done was allowed" "grep -q '^$r done --ok x' $S/dispatch-args"
}

mid_turn() {
  local r=1219-0004-aaaa one='After that, reply with exactly: ONE' two
  two=$'Then also:\n  reply with exactly: TWO\n(a last line, é 🙂)'
  start $r "$S/work/mid" '{}' 'Count from 1 to 40, one number per line, with a one-sentence fun fact after each number.'
  await $r '"prompt"'; sleep 1
  paste $r "$one"; sleep 0.5; paste $r "$two"; sleep 0.5; paste $r $'Reply THREE\n\n'
  await $r '"prompt"' 4 10
  ok "mid-turn: each message's hash, before the turn ended" "has $r 'map(.type) | index(\"turn_ended\") == null or index(\"turn_ended\") > 4'"
  ok "mid-turn: one line" "has $r 'any(.hash == \"$(hash "$one")\")'"
  ok "mid-turn: several lines" "has $r 'any(.hash == \"$(hash "$two")\")'"
  ok "mid-turn: newlines at the end" "has $r 'any(.hash == \"$(hash 'Reply THREE')\")'"
  leave $r; await $r harness_exited 1 10
  ok "exit mid-turn" "has $r '.[-1].type == \"harness_exited\"'"
}

# A message sent while it works, and a shell that goes on after the turn: taken into the
# turn at the next tool call, it has no turn to come; sent while it only writes, it has one.
queued() {
  local r=1219-0011-aaaa
  start $r "$S/work/qi" '{"kind":"session","access":"write"}' 'Start the shell command "sleep 120" with the Bash tool with run_in_background true. Then run the shell command "sleep 8" in the foreground, not in the background. Then reply DONE.'
  await $r '"prompt"'; sleep 6
  paste $r 'Also say the word TABS in your reply.'
  await $r turn_ended 1 60
  ok "queued: a message taken into the turn is not held" "has $r '(map(.type) | index(\"turn_ended\")) as \$i | (.[:\$i] | map(select(.type == \"prompt\")) | length == 2) and .[\$i].queued == 0 and .[\$i].background == 1'"
  paste $r 'Without any tool, count from 1 to 40, one number per line, with a one-sentence fun fact after each number.'
  await $r '"prompt"' 3; sleep 1.5
  paste $r 'Reply with exactly: ONE'; sleep 0.5; paste $r 'Reply with exactly: TWO'
  await $r turn_ended 3 90; sleep 0.5
  ok "queued: two sent while it writes are held, and get one turn" "has $r 'map(select(.type == \"turn_ended\") | .queued) == [0, 2, 0]'"
  # It exits with the shell running, which leaves an entry in the queue for good.
  leave $r; await $r harness_exited 1 10; shell_back $r
  local d line; d=$(dir $r); printf 'Reply with exactly: RESUMED' >"$d/message.md"
  line=$(WHAT=resume DIR=$d CONV=$(cat "$d/conversation") MSG=$d/message.md rx do "$S/adapter.lua")
  rx send -b "$(block $r)" "$line$CR"
  await $r turn_ended 4
  ok "queued: what the exit left in the queue is not counted after a resume" "has $r 'map(select(.type == \"turn_ended\")) | length == 4 and (.[3].queued // 0) == 0'"
  leave $r; await $r harness_exited 2 10
}

permission() {
  local r=1219-0005-aaaa asked
  start $r "$S/work/pm" '{"kind":"session","access":"write"}' 'Run exactly this shell command: touch b.txt && sleep 9. Then reply DONE.' "s/'auto'/'default'/"
  await $r waiting; asked=$(date +%s); sleep 1; rx send -b "$(block $r)" "$CR"
  await $r turn_ended
  ok "permission: waiting, by request" "has $r 'any(.type == \"waiting\" and .via == \"request\" and .text == \"Bash: touch b.txt && sleep 9\")'"
  ok "permission: answered in a second, no late notification ($(($(date +%s) - asked)) s on)" "has $r 'map(select(.type == \"waiting\")) | length == 1'"
  rm -f "$S/work/pm/b.txt"; paste $r 'Run exactly this shell command again: touch c.txt'
  await $r waiting 2; sleep 0.5; leave $r; await $r harness_exited 1 10
  ok "exit at a permission prompt: refused, and it left" "[ ! -e $S/work/pm/c.txt ] && has $r '.[-1].type == \"harness_exited\"'"
}

question() {
  local r=1219-0006-aaaa
  start $r "$S/work/qu" '{"kind":"session","access":"write"}' 'Use the AskUserQuestion tool to ask me whether I prefer tea or coffee. Then reply with my answer.'
  await $r waiting
  ok "question: waiting, kind question, with its text" "has $r 'any(.type == \"waiting\" and .kind == \"question\" and (.text | test(\"tea\"; \"i\")))'"
  rx capture -b "$(block $r)" --format vt >"$S/out/question.vt"
  ok "question: the draft can't be told" "WHAT=screen VT=$S/out/question.vt rx do $S/adapter.lua | grep -q '|nil\$'"
}

no_model() {
  local r=1219-0007-aaaa
  start $r "$S/work/er" '{"model":"claude-nonexistent-9"}' 'Reply with exactly: HI'
  await $r '"error"'
  ok "no such model: a final error" "has $r 'any(.type == \"error\" and .final and .code == \"model_not_found\")'"
}

background() {
  local r=1219-0008-aaaa
  start $r "$S/work/bg" '{"access":"write"}' 'Start the shell command "sleep 12" with the Bash tool with run_in_background true, then end your turn at once replying STARTED.'
  await $r turn_ended
  ok "background: counted on turn_ended" "has $r 'map(select(.type == \"turn_ended\"))[0].background == 1'"
  await $r turn_ended 2
  ok "background: when it finishes, working and a turn_ended with none" \
    "has $r 'map(.type)[-2:] == [\"working\", \"turn_ended\"] and .[-1].background == 0'"
  paste $r 'Start the shell command "sleep 300" with run_in_background true, then end your turn at once replying STARTED.'
  await $r turn_ended 3; sleep 0.5; leave $r; await $r harness_exited 1 10
  ok "exit with something in the background" "has $r '.[-1].type == \"harness_exited\"'"
}

# A tab: kept in a message given as an argument, four spaces in a pasted one,
# whatever the column. ops.lua's send() counts on it. Each message is waited for
# by its hash.
tabs() {
  local r=1219-0009-aaaa tab=$'\t' first long d line
  first=$'Reply with exactly: HI\n\nall:\n\tcc -o\tx x.c'
  long="Reply with exactly: LONG"$'\n'"$(for _ in $(seq 80); do printf '+\tif ab\tthen: a line of a diff\n'; done)"
  start $r "$S/work/tabs" '{}' "$first"
  ok "tabs: kept in the first message" "await $r $(hash "$first")"
  await $r turn_ended
  paste $r "$first"
  ok "tabs: four spaces when pasted" "await $r $(hash "${first//$tab/    }")"
  paste $r "$long"
  ok "tabs: four spaces in a long paste" "await $r $(hash "${long//$tab/    }")"
  leave $r; await $r harness_exited 1 10; shell_back $r
  d=$(dir $r); printf '%s' "$first again" >"$d/message.md"
  line=$(WHAT=resume DIR=$d CONV=$(cat "$d/conversation") MSG=$d/message.md rx do "$S/adapter.lua")
  rx send -b "$(block $r)" "$line$CR"
  ok "tabs: kept in a message it is resumed with" "await $r $(hash "$first again")"
}

# Pasted "!" makes a shell command of the message, unless there is a space before it,
# which is not in what is reported. lib.as_message() counts on it. "#" and "/" are text.
bang() {
  local r=1219-0010-aaaa m
  start $r "$S/work/bang" '{}' '!important: reply with exactly: HI'
  ok "bang: a first message that starts with !" "await $r $(hash '!important: reply with exactly: HI')"
  await $r turn_ended
  for m in '!important: reply with exactly: ONE' '# Reply with exactly: TWO' '/Users/x is a path: reply with exactly: THREE'; do
    case $m in !*) paste $r " $m" ;; *) paste $r "$m" ;; esac
    ok "bang: pasted, a message: $m" "await $r $(hash "$m")"
  done
  leave $r
}

for check in read_only write_level push_level mid_turn queued permission question no_model background tabs bang; do
  $check >"$S/out/$check" 2>&1 &
  jobs_started="${jobs_started:-} $!"
  sleep 0.5
done
# shellcheck disable=SC2086  # a list of pids
wait $jobs_started
cat "$S"/out/{read_only,write_level,push_level,mid_turn,queued,permission,question,no_model,background,tabs,bang}
echo "kept in $S"
! grep -hq '^FAIL' "$S"/out/[a-z]*
