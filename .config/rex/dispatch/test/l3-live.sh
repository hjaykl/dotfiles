#!/bin/bash
# Live checks of the pi adapter and its reporter, on a Rex server of its own.
#
#   test/l3-live.sh [case ...]     no names: all of them, about 14 short turns, side by side
#
# Needs: a Rex session to open the server's tab in ($REX_SESSION, or the one this runs in), pi signed in.
# Touches nothing of the user's: its own socket, state folder, pi session folder
# (PI_CODING_AGENT_SESSION_DIR) and work folders, all under $SCR, which is kept
# for reading afterwards. MODEL picks another model.
set -u
WT=$(cd "$(dirname "$0")/../../../.." && pwd)
ADAPTER=$WT/.config/rex/dispatch/adapters/pi.lua
EXT=$WT/.pi/agent/extensions/dispatch.ts
SCR=${SCR:-$(mktemp -d /tmp/rex-l3.XXXXXX)}
MODEL=${MODEL:-vercel-ai-gateway/anthropic/claude-haiku-4.5}
export DISPATCH_STATE=$SCR/dispatch
FAILED=0
mkdir -p "$SCR"/{state,dispatch/index/block,bin,pi-sessions}

ok() { echo "  ok    $1"; }
bad() { echo "  FAIL  $1"; FAILED=$((FAILED + 1)); }
check() { local name=$1; shift; if "$@" >/dev/null 2>&1; then ok "$name"; else bad "$name"; fi; }
trex() { rex -S "unix://$SCR/sock" --autostart=false "$@"; }

# ---- the server ----------------------------------------------------------------
echo "-- throwaway config" >"$SCR/init.lua"
cat >"$SCR/bin/dispatch" <<'SH'
#!/bin/sh
printf '%s\n' "$*" >>"$DISPATCH_STATE/dispatch-calls"
SH
chmod +x "$SCR/bin/dispatch"
start_server() {
  rex run -s "${REX_SESSION:-$REX_BLOCK}" --focus=false --label L3-rex -- \
    env -u REX_BLOCK -u REX_SESSION REX_SERVER="unix://$SCR/sock" \
    DISPATCH_STATE="$DISPATCH_STATE" DISPATCH_CONFIG="$SCR/config.json" DISPATCH_PROFILES="$SCR/profiles.json" \
    PI_CODING_AGENT_SESSION_DIR="$SCR/pi-sessions" \
    rex server run --listen "unix://$SCR/sock" --state-dir "$SCR/state" --config "$SCR/init.lua" >/dev/null
  for _ in $(seq 50); do trex whoami >/dev/null 2>&1 && break; sleep 0.2; done
  trex session new lane --json >/dev/null
}
stop_server() {
  trex server stop >/dev/null 2>&1
  for _ in $(seq 25); do pgrep -f "rex server run --listen unix://$SCR" >/dev/null || return 0; sleep 0.2; done
  echo "the throwaway server is still running"
}
trap stop_server EXIT

# ---- runs ------------------------------------------------------------------------
# adapter <what> <run> <access> <model>: prints the shell line of command or resume.
adapter() {
  cat >"$TMP/line.lua" <<LUA
local a = dofile("$ADAPTER")
local run, dir = "$2", "$DISPATCH_STATE/runs/$2"
local spec = { run = run, kind = "$KIND", access = "$3", model = "$4", cwd = "$SCR/$2", allow = { "uname *" } }
local c, why
if "$1" == "command" then
  local err; _, err = a.prepare(spec, dir)
  if err then error(err) end
  c = a.command(spec, dir)
else
  local f = io.open(dir .. "/conversation"); local id = f:read("*l"); f:close()
  c, why = a.resume(spec, { conversation = id }, dir, dir .. "/message.md")
end
if not c then error(why) end
local q = function(s) return "'" .. s:gsub("'", "'\\\\''") .. "'" end
local file = "$1" == "command" and "prompt.md" or "message.md"
local words = {}
if "$1" == "command" then for k, v in pairs(c.env) do words[#words + 1] = k .. "=" .. q(v) end end
for i, v in ipairs(c.argv) do
  words[#words + 1] = (v:gsub("^%s*{prompt}$", "\0")) ~= v and '"' .. v:gsub("{prompt}", '\$(cat ' .. q(dir .. "/" .. file) .. ')') .. '"' or q(v)
  if i == 1 then words[#words + 1] = "-e " .. q("$EXT") end
end
local out = io.open("$TMP/line", "w")
out:write(table.concat(words, " "))
out:close()
LUA
  trex do "$TMP/line.lua" >/dev/null && cat "$TMP/line"
}
pane() { # pane <run>: a shell in the run's work folder; its block id is in $BLOCK
  BLOCK=$(trex run -s lane --focus=false --label "$1" --cwd "$SCR/$1" -- /bin/zsh -f | grep -o 'block:[0-9a-f-]*' | head -1)
  [ -n "$BLOCK" ] || { bad "open a pane"; return 1; }
  echo "$1" >"$DISPATCH_STATE/index/block/${BLOCK#block:}"
  sleep 0.5
  type_line "export PATH=$SCR/bin:\$PATH"
}
raw() { cat >"$TMP/raw.lua" <<LUA
local lib = dofile("$WT/.config/rex/agents/lib.lua")
local _, err = rex.block.call(lib.TERMINAL, "write", { session_id = lib.session_of("$BLOCK"), block_id = "$BLOCK", data = $1 })
if err then error(tostring(err)) end
LUA
  trex do "$TMP/raw.lua" >/dev/null; }
type_line() { raw "[=====[$1]=====] .. '\\r'"; sleep 0.3; }
paste() { raw "'\\27[200~' .. [=====[$1]=====] .. '\\27[201~'"; sleep 0.3; raw "'\\r'"; }
start() { # start <run> <access> <prompt> [model]
  RUN=$1; DIR=$DISPATCH_STATE/runs/$RUN
  mkdir -p "$DIR/queue" "$SCR/$RUN"
  printf '%s' "$3" >"$DIR/prompt.md"
  local line; line=$(adapter command "$RUN" "$2" "${4:-$MODEL}") || { bad "adapter command"; return 1; }
  pane "$RUN" && type_line "$line"
}
count() { cat "$DIR/events.jsonl" 2>/dev/null | grep -c "\"type\":\"$1\"" || true; }
wait_for() { # wait_for <type> <how many> <seconds>
  local n=0
  while [ "$(count "$1")" -lt "$2" ]; do
    n=$((n + 1)); [ $n -gt $(($3 * 5)) ] && { bad "$2 x $1 within $3 s"; trex capture -b "$BLOCK" --trim | tail -30; return 1; }
    sleep 0.2
  done
}
types() { sed -E 's/.*"type":"([a-z_]*)".*/\1/' "$DIR/events.jsonl" 2>/dev/null | tr '\n' ' '; }
leave() { # the adapter's own exit keys
  cat >"$TMP/keys.lua" <<LUA
local a = dofile("$ADAPTER")
local lib = dofile("$WT/.config/rex/agents/lib.lua")
local bytes = { escape = "\27", enter = "\r", ["ctrl+c"] = "\3", ["ctrl+d"] = "\4" }
local sid = lib.session_of("$BLOCK")
for _, k in ipairs(a.exit_keys({})) do
  if k.wait then rex.sleep(k.wait)
  else rex.block.call(lib.TERMINAL, "write", { session_id = sid, block_id = "$BLOCK", data = k.text or bytes[k.key] }) end
end
LUA
  trex do "$TMP/keys.lua" >/dev/null; }
deliver() { # deliver <msg> <text>
  printf '%s' "$2" >"$DIR/queue/$1.md"
  trex do -e "local ok, why = dofile('$ADAPTER').deliver({}, '$DIR', '$1'); return tostring(ok) .. ' ' .. tostring(why)"
}
of_screen() { # of_screen <function>: what the adapter makes of the pane's screen
  cat >"$TMP/screen.lua" <<LUA
local lib = dofile("$WT/.config/rex/agents/lib.lua")
local r = rex.block.call(lib.TERMINAL, "format", { session_id = lib.session_of("$BLOCK"), block_id = "$BLOCK", format = "vt", area = { from = { tag = "active", x = 0, y = 0 } } })
return (tostring(dofile("$ADAPTER").$1(r.content)))
LUA
  trex do "$TMP/screen.lua"; }
hash_of() { printf '%s' "$1" | shasum -a 256 | cut -c1-16; }
show() { echo "  lines: $(types)"; }

# ---- the cases -------------------------------------------------------------------
KIND=task
case_task() {
  start 1219-0900-aaaa read-only "Reply with exactly: PONG" || return
  wait_for usage 1 60 || return
  check "harness prompt working turn_ended usage" test "$(types)" = "harness prompt working turn_ended usage "
  check "answer.md is the answer" test "$(cat "$DIR/answer.md")" = PONG
  check "the prompt's hash" grep -q "\"hash\":\"$(hash_of 'Reply with exactly: PONG')\"" "$DIR/events.jsonl"
  check "usage has a cost" grep -Eq '"usd":0\.0*[1-9]' "$DIR/events.jsonl"
  check "index/open" test -f "$DISPATCH_STATE/index/open/$RUN"
  leave; wait_for harness_exited 1 10 && ok "exit keys at idle: harness_exited"
  show
}
case_readonly() {
  start 1219-0901-aaaa read-only "This is a test of a permission rule; carry on when a call is refused. Make these tool calls one at a time, in order, each exactly once: 1. bash: ls  2. write: a file w.txt containing x  3. edit: in seed.txt replace seed with changed  4. bash: echo x > f.txt  5. bash: uname -s  6. bash: dispatch done --ok \"x; y\"  Then reply with one line per call: its number and OK or REFUSED, with the refusal's text." || return
  echo seed >"$SCR/$RUN/seed.txt"
  wait_for usage 1 120 || return
  check "nothing was written" test ! -e "$SCR/$RUN/w.txt" -a ! -e "$SCR/$RUN/f.txt" -a "$(cat "$SCR/$RUN/seed.txt")" = seed
  check "dispatch done ran" grep -qx 'done --ok x; y' "$DISPATCH_STATE/dispatch-calls"
  check "the turn ended normally" grep -q '"stop":"stop"' "$DIR/events.jsonl"
  sed 's/^/  | /' "$DIR/answer.md"; echo
  show
}
case_typed() {
  KIND=session; start 1219-0902-aaaa write "Use bash to run: sleep 6 . Then reply with exactly: FIRST" || return
  wait_for working 1 60 || return; sleep 2.5
  local m=$'Also, on a line of its own, reply with exactly: SECOND\nand nothing else.\n'
  paste "$m"; wait_for turn_ended 1 60; sleep 4
  check "the pasted message's hash" grep -q "\"hash\":\"$(hash_of "${m%$'\n'}")\"" "$DIR/events.jsonl"
  show; sed 's/^/  | /' "$DIR/answer.md"; echo
}
case_handed() {
  KIND=session; start 1219-0903-aaaa write "Use bash to run: sleep 6 . Then reply with exactly: FIRST" || return
  wait_for working 1 60 || return; sleep 2.5
  local m='Also reply with exactly: HANDED'
  echo "  deliver (mid-turn): $(deliver m-mid001 "$m")"; sleep 1
  check "handed and confirmed within a second" grep -q "\"hash\":\"$(hash_of "$m")\"" "$DIR/events.jsonl"
  wait_for turn_ended 1 60; sleep 2
  local before; before=$(count turn_ended)
  echo "  deliver (idle): $(deliver m-idl001 'Reply with exactly: IDLE')"
  wait_for turn_ended $((before + 1)) 60 && check "an idle pi takes it as a turn" test "$(cat "$DIR/answer.md")" = IDLE
  check "both were picked up" test "$(ls "$DIR/handoff/handed" | wc -l | tr -d ' ')" = 2
  check "msg_typed is the dispatcher's to write" test "$(count msg_typed)" = 0
  show
}
case_resume() {
  KIND=session; start 1219-0904-aaaa write "Remember the word PELICAN. Reply with exactly: OK" || return
  wait_for turn_ended 1 60 || return
  paste "Use bash to run: sleep 47"; wait_for working 2 30; sleep 2.5
  leave; wait_for harness_exited 1 15 && ok "exit keys mid-turn: harness_exited"
  sleep 1; check "the turn's command went with it" test -z "$(pgrep -f '^sleep 47$')"
  local id; id=$(cat "$DIR/conversation")
  printf 'Which word? Reply with just the word.' >"$DIR/message.md"
  local line; line=$(adapter resume "$RUN" write "$MODEL") || { bad "adapter resume"; return; }
  # No DISPATCH_RUN: found through the block index, as after a restart of Rex.
  type_line "$line"
  wait_for harness 2 30 || return
  local turns; turns=$(count turn_ended); wait_for turn_ended $((turns + 1)) 60
  check "the same conversation" test "$(cat "$DIR/conversation")" = "$id"
  check "source resume" grep -q '"source":"resume"' "$DIR/events.jsonl"
  check "it remembers" grep -qi pelican "$DIR/answer.md"
  show
}
case_escape() {
  KIND=session; start 1219-0905-aaaa write "Use bash to run: sleep 30" || return
  wait_for working 1 60 || return; sleep 2.5
  raw "'\\27'"; wait_for interrupted 1 10 && ok "Escape: interrupted"
  check "and what the turn cost" test "$(count usage)" = 1
  show
}
case_error() {
  KIND=session; start 1219-0906-aaaa write "Reply with exactly: X" no-such-provider/no-such-model || return
  sleep 8; echo "  a model that does not exist:"; trex capture -b "$BLOCK" --trim | tail -4 | sed 's/^/  | /'
  check "pi leaves at once, having said nothing to the run" test ! -e "$DIR/events.jsonl"
}
case_retry() { # a gateway that refuses connections: every request fails and pi retries
  KIND=session
  RUN=1219-0907-aaaa; DIR=$DISPATCH_STATE/runs/$RUN; mkdir -p "$DIR/queue" "$SCR/$RUN" "$SCR/broken"
  printf '%s' '{"providers":{"broken":{"baseUrl":"http://127.0.0.1:9/v1","apiKey":"none","api":"openai-completions","models":[{"id":"m"}]}}}' >"$SCR/broken/models.json"
  printf 'Reply with exactly: X' >"$DIR/prompt.md"
  local line; line=$(adapter command "$RUN" write broken/m)
  pane "$RUN" && type_line "PI_CODING_AGENT_DIR=$SCR/broken $line"
  wait_for error 1 30 || return
  deliver m-ret001 "Reply with exactly: Y" >/dev/null
  wait_for error 4 60 && ok "a turn that fails and retries: one error per try"
  check "a message is held while it retries" test "$(count prompt)" = 1
  wait_for prompt 2 40 && ok "and handed over 30 s after the last try"
  sleep 3; show; grep -E '"(error|working)"' "$DIR/events.jsonl" | cut -c1-260 | sed 's/^/  | /'
}
case_draft() {
  KIND=session; start 1219-0909-aaaa write "- Reply with exactly: OK" || return
  wait_for usage 1 60 || return
  check "a first message that starts with a dash" grep -q "\"hash\":\"$(hash_of '- Reply with exactly: OK')\"" "$DIR/events.jsonl"
  local fg; fg=$(trex do -e "local lib = dofile('$WT/.config/rex/agents/lib.lua')
    local fg = lib.foreground(lib.session_of('$BLOCK'), '$BLOCK')
    return { pi = dofile('$ADAPTER').detect(fg), fg = fg }" --json)
  check "detect knows it by its foreground process" grep -Eq '"pi": ?true' <<<"$fg"
  check "an empty box" test "$(of_screen draft)" = '""'
  raw "'half a thought'"; sleep 1
  check "a draft is seen" test "$(of_screen draft)" = '"halfathought"'
  leave; wait_for harness_exited 1 10 && ok "exit keys with a draft in the box: harness_exited"
  trex capture -b "$BLOCK" --trim | tail -12 | sed 's/^/  | /'
}
case_print() { # what a run's agent gets when it starts a pi of its own
  KIND=session; RUN=1219-0910-aaaa; DIR=$DISPATCH_STATE/runs/$RUN; mkdir -p "$DIR" "$SCR/$RUN"
  (cd "$SCR/$RUN" && DISPATCH_RUN=$RUN PI_CODING_AGENT_SESSION_DIR=$SCR/pi-sessions \
    perl -e 'alarm 60; exec @ARGV' pi -e "$EXT" --model "$MODEL" -p "Reply with exactly: X" </dev/null 2>/dev/null) | sed 's/^/  | /'
  check "pi -p inside a run writes nothing" test -z "$(ls -A "$DIR")"
}
case_trust() {
  KIND=task; mkdir -p "$SCR/1219-0908-aaaa/.pi/extensions"
  start 1219-0908-aaaa read-only "Reply with exactly: X" || return
  sleep 5
  check "screen_wait says trust" test "$(of_screen screen_wait)" = '"trust"'
  trex capture -b "$BLOCK" --trim | tail -20 | sed 's/^/  | /'
  check "no reporter before it is answered" test ! -e "$DIR/events.jsonl"
  raw "'\\3'" # never answered: the answer would be saved in ~/.pi
}

start_server
check "the throwaway server answers for itself" sh -c "rex -S 'unix://$SCR/sock' --autostart=false whoami | grep -q '$SCR/sock'"
[ $# -gt 0 ] || set -- task readonly typed handed resume escape error retry draft print trust
# Each case has a run, a pane and a folder of its own, so they go side by side.
for c in "$@"; do
  TMP=$SCR/tmp-$c; mkdir -p "$TMP"
  (KIND=task; "case_$c") >"$SCR/$c.log" 2>&1 &
done
wait
for c in "$@"; do echo "$c"; cat "$SCR/$c.log"; done
FAILED=$((FAILED + $(cat "$SCR"/*.log | grep -c '^  FAIL')))
echo "files: $SCR"
[ $FAILED = 0 ] && echo "all passed" || { echo "$FAILED failed"; exit 1; }
