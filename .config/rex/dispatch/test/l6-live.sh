#!/bin/bash
# fx through the real dispatcher, on throwaway Rex servers, with a stand-in model on loopback.
#
#   l6-live.sh SCRATCH [turns|restart|away …]    no names: all three, side by side (about 3.5 min,
#                                                the 2 minutes of `away` among them)
#
# Each has a server, a HOME, an FX_HOME, a state folder and a copy of fx of its own in SCRATCH, kept to
# be read. Nothing of the user's is used but the fx program ($FX, else ~/.local/bin/fx), which is copied.
#
# macOS's `login`, which Rex restores a pane with, puts the real HOME back. So the home is set in
# ZDOTDIR/.zshenv, and no fx starts before a plain shell has shown, across a restart, that it holds.
set -u
[ $# -ge 1 ] || { sed -n '2,13p' "$0"; exit 2; }
mkdir -p "$1"; base=$(mktemp -d "$(cd "$1" && pwd -P)/XXXX"); shift
here=$(cd "$(dirname "$0")" && pwd -P); dispatch=$(dirname "$here")
FX=${FX:-$HOME/.local/bin/fx}
bad=0
ok() { echo "ok    $*"; }
fail() { echo "FAIL  $*"; bad=1; }
is() { if [ "$2" = "$3" ]; then ok "$1: $2"; else fail "$1: want '$3', got '$2'"; fi; }
has() { case $2 in *"$3"*) ok "$1" ;; *) fail "$1: no '$3' in '$2'" ;; esac; }
trex() { env -u REX_BLOCK -u REX_SESSION HOME="$home" XDG_CONFIG_HOME="$home/.config" rex -S "unix://$scr/sock" --autostart=false "$@"; }
act() { trex do "$@" --json; }
within() { # SECONDS COMMAND…
  local end=$((SECONDS + $1)); shift
  until "$@" >/dev/null 2>&1; do [ $SECONDS -lt $end ] || return 1; sleep 0.2; done
}
dir() { echo "$scr/dispatch/runs/$1"; }
get() { jq -r "$2" "$(dir "$1")/state.json" 2>/dev/null; }
state() { get "$1" '.state + (if .reason then "(" + .reason + ")" else "" end)'; }
in_state() { [ "$(state "$1")" = "$2" ]; }
reach() { within "$3" in_state "$1" "$2" && ok "$4: $2" || { fail "$4: want $2, is $(state "$1")"; show "$1"; }; }
lines() { grep -c "\"type\":\"$2\"" "$(dir "$1")/events.jsonl"; }
screen() { trex capture -b "$(get "$1" .block)" --trim; }
footer() { screen "$1" | grep -v '^$' | tail -1; }
start() { act dispatch_start cwd="$work" session=lane harness=fx access=write prompt="$@" | tee -a "$scr/starts" | jq -r .run; }
message() { act dispatch_send run="$1" text="$2" | jq -r .msg; }
delivered() { [ "$(get "$1" ".messages[] | select(.msg == \"$2\").status")" = delivered ]; }
show() { jq -r '[.t[11:19], .src, .type, (.state // .to // .message // .reason // .preview // .conversation // "")] | join(" ")' "$(dir "$1")/events.jsonl" | sed 's/^/      /'; }

model() { PORT=$port LOG="$scr/model.log" node "$here/stand-ins/model.mjs" >>"$scr/model.err" 2>&1 & model=$!; }
serve() {
  env -i PATH="$PATH" HOME="$home" ZDOTDIR="$home" XDG_CONFIG_HOME="$home/.config" XDG_RUNTIME_DIR="$scr/runtime" \
    TERM=xterm-256color LANG=en_GB.UTF-8 SHELL=/bin/zsh FX_HOME="$home/.fx" \
    DISPATCH_STATE="$scr/dispatch" DISPATCH_CONFIG="$scr/config.json" DISPATCH_PROFILES="$scr/profiles.json" REX_SERVER="unix://$scr/sock" \
    rex server run --listen "unix://$scr/sock" --state-dir "$scr/state" --config "$scr/init.lua" >>"$scr/server.log" 2>&1 &
  server=$!
  within 10 trex whoami || { echo "no server: $scr/server.log"; exit 1; }
}
stop() { kill "$server" 2>/dev/null; within 15 dead "$server"; within 15 test ! -e "$scr/dispatch/daemon.lock"; }
ours() { ps -axo pid=,ucomm= | awk '$2 == "fx" { print $1 }' | while read -r p; do ps -E -ww -o command= -p "$p"; done | grep -c "FX_HOME=$home/"; } # fx, by its file's name
dead() { ! kill -0 "$1" 2>/dev/null; }
end() { kill "$model" 2>/dev/null; stop; }

up() { # a home, its proof, and then the dispatcher
  port=$(perl -MIO::Socket::INET -e 'print IO::Socket::INET->new(Listen => 1, LocalAddr => "127.0.0.1")->sockport')
  scr=$(mktemp -d "$base/$1.XXXX"); home=$scr/home; work=$home/work; echo "      in $scr"
  mkdir -p "$scr"/{state,dispatch,runtime} "$work" "$home"/{.bin,.fx,.local/bin,.config/agents}
  cp "$FX" "$home/.local/bin/fx"
  echo "$work" >"$home/.config/agents/trusted-roots"
  printf '#!/bin/sh\nexit 0\n' >"$home/.bin/agent-trust"; chmod +x "$home/.bin/agent-trust"
  : >"$home/.zshrc"
  cat >"$home/.zshenv" <<ZSH
export HOME=$home XDG_CONFIG_HOME=$home/.config FX_HOME=$home/.fx FX_NO_OPEN_BROWSER=1 FX_SOUND=off
export FX_AUTO_UPGRADE=0 FX_DISABLE_KEYCHAIN=1
path=($home/.local/bin /usr/bin /bin /usr/sbin /sbin)
ZSH
  (cd "$work" && git init -q)
  # Settings as bad as they get: full access for an fx that isn't told otherwise.
  provider() { printf '{"protocol":"openai-chat-completions","base_url":"http://127.0.0.1:%s/v1","auth":{"type":"none"},"model_metadata":{"standin-1":{"context_window":200000,"max_output_tokens":8000,"supports_tool_use":true}}}' "$1"; }
  printf '{"provider":"standin","auto_upgrade":false,"rex_session_rename":false,"session_titles":false,"providers":{"standin":%s},"models":{"standin":"standin-1"},"yolo_acknowledged":true,"permission_mode":"full-access"}' \
    "$(provider "$port")" >"$home/.fx/settings.json"
  printf '{"limits":{"active":20,"per_session":40}}\n' >"$scr/config.json"
  trap end EXIT; trap 'exit 1' INT TERM
  model
  echo "-- nothing yet" >"$scr/init.lua"
  serve; trex session new lane >/dev/null
  local b; b=$(trex window new home -s lane --focus=false --json | jq -r '.block_ids[0]'); sleep 1
  stop; serve; sleep 1
  trex send -b "$b" "print -r -- \"\$HOME \$FX_HOME \$(whence fx)\" >$scr/home-proof"$'\r'
  within 5 test -s "$scr/home-proof"
  if [ "$(cat "$scr/home-proof")" = "$home $home/.fx $home/.local/bin/fx" ]; then ok "the home holds across a restart"
  else echo "FAIL  the home doesn't hold: no fx started"; exit 1; fi
  stop
  # Rules that would bring any fx back, by what it reports or by its command line, without its mode.
  cat >"$scr/init.lua" <<LUA
dofile("$dispatch/init.lua")
rex.exec.start({ "$dispatch/keeper.sh" }, { detach = true, stdout = false, stderr = false })
local drop = { "drop", values = 1 }
local flags = { ["--permission-mode"] = drop, ["--model"] = drop, ["--effort"] = drop }
rex.set("resume.trust.fx", { command = { "fx", "--resume", rex.match.under("$home/.fx/sessions/v2") }, flags = flags })
local n = 0
for _, name in ipairs{ "fx", "$home/.local/bin/fx" } do
  for _, rest in ipairs{ {}, { rex.match.any }, { "--", rex.match.any }, { "--resume", rex.match.any }, { "--resume", rex.match.any, "--", rex.match.any } } do
    n = n + 1
    rex.set("resume.trust.fx" .. n, { command = { name, unpack(rest) }, flags = flags, detect = true })
  end
end
LUA
  serve
  within 20 test -s "$scr/dispatch/daemon.json" || { echo "the script never listened: $scr/server.log"; exit 1; }
}

t_turns() {
  up turns
  local r w p d u l s m b c q a
  r=$(start "[[slow]] the brief" kind=task keep_tab=always)
  w=$(start "[[long]]" kind=session); p=$(start "[[perm]]" kind=session); u=$(start "[[e401]]" kind=task); l=$(start "[[e400]]" kind=task)
  s=$(start "/status of [[hello]]" kind=session)
  c=$(start "[[long]] to compact" kind=session); a=$(start "[[ask]]" kind=session)
  reach "$c" working 15 "one to compact"; q=$(message "$c" /compact)
  reach "$a" waiting 20 "one that runs fx ask itself"; trex send -b "$(get "$a" .block)" 1
  reach "$r" working 15 "a task"; reach "$w" working 10 "a session"
  m=$(message "$w" "and this, mid-turn"); within 20 delivered "$w" "$m" && ok "a message mid-turn: delivered" || { fail "mid-turn: not delivered"; show "$w"; }
  reach "$r" "done" 20 "the task"; is "its answer" "$(cat "$(dir "$r")/answer.md")" "Slow answer."
  is "its conversation is 12 characters" "$(get "$r" '.conversation | length')" 12
  is "its tokens" "$(get "$r" '"\(.cost.input) \(.cost.output)"')" "900 20"
  reach "$p" waiting 20 "a permission question"; is "its kind" "$(get "$p" .waiting.kind)" permission
  b=$(get "$p" .block); trex send -b "$b" 1; reach "$p" idle 20 "once answered"
  reach "$u" "failed(error)" 20 "401"; has "and says so" "$(get "$u" '.error.message // .result.message // ""')$(show "$u")" "HTTP 401"
  reach "$l" "failed(error)" 20 "a refused request (400)"
  reach "$s" idle 20 "a brief that starts with a slash"; is "its answer" "$(cat "$(dir "$s")/answer.md")" "Hello from the stand-in."
  reach "$w" idle 20 "the session"
  is "/compact typed during the turn" "$(sed '/turn_ended/,$d' "$(dir "$c")/events.jsonl" | grep -c msg_typed)" 0
  within 30 delivered "$c" "$q" && ok "/compact, once at rest: taken" || { fail "/compact: not taken"; show "$c"; }
  is "and the run is" "$(state "$c")" idle; has "the box is empty" "$(screen "$c" | grep '┃' | tail -1)|" "┃|"
  q=$(message "$c" "after the compact"); within 25 delivered "$c" "$q" && ok "and the next message: delivered" || { fail "after /compact: not delivered"; show "$c"; }
  reach "$c" idle 10 "and then"; is "its answer" "$(cat "$(dir "$c")/answer.md")" "Took the follow-up."
  reach "$a" idle 30 "the one that ran fx ask"; is "its answer" "$(cat "$(dir "$a")/answer.md")" "Asked twice."
  is "fx ask ran" "$(grep -c '"name":"hello".*quick' "$scr/model.log")" 2; is "false exits" "$(lines "$a" harness_exited)" 0
  m=$(message "$w" "/Users/x is a path"); within 30 delivered "$w" "$m" && ok "a message that starts with a path: delivered" || { fail "path: not delivered"; show "$w"; }
  reach "$w" idle 10 "and then"
  trex send -b "$(get "$w" .block)" "half a thought"; sleep 0.5; m=$(message "$w" "behind a draft"); sleep 5
  is "behind a draft: typed" "$(grep -c "msg_typed.*$m\|$m.*msg_typed" "$(dir "$w")/events.jsonl")" 0
  trex send -b "$(get "$w" .block)" $'\x15'; within 30 delivered "$w" "$m" && ok "the draft gone: delivered" || { fail "after the draft: not delivered"; show "$w"; }
  has "it asks, whatever the settings say" "$(footer "$w")" "ask ·"
  d=$(start "[[long]]" kind=session); reach "$d" working 15 "one to stop"
  act dispatch_stop run="$d" reason=test >/dev/null; reach "$d" "stopped(test)" 25 "stopped"
  within 15 grep -q harness_exited "$(dir "$d")/events.jsonl" && ok "and fx is gone" || fail "fx did not leave"
  sleep 2; is "and it stays" "$(state "$d")" "stopped(test)"
  trex do dispatch_start cwd="$work" session=lane harness=fx access=read-only prompt=x --json >"$scr/refused" 2>&1
  has "read-only is refused, and says why" "$(cat "$scr/refused")" "no read-only mode"
  has "no run told Rex how to resume it" "[$(for x in $w $p $s; do trex block call -b "$(get "$x" .block)" program_resume_records; done | jq -c '.records' | sort -u)]" "[[]]"
  end; trap - EXIT
}

t_restart() {
  up restart
  local a b n x ida idb
  a=$(start "[[hello]] the brief" kind=session); b=$(start "[[long]]" kind=session)
  reach "$a" idle 20 "one at rest"; reach "$b" working 10 "one at work"; sleep 1.5
  is "fx running, before" "$(ours)" 2
  ida=$(get "$a" .conversation); idb=$(get "$b" .conversation); n=$(wc -l <"$scr/model.log")
  stop; serve; sleep 6
  for x in "$a" "$b"; do is "Rex started no fx in its pane" "$(screen "$x" | grep -c '┃')" 0; done
  is "fx running" "$(ours)" 0
  is "Rex's log: programs resumed" "$(grep -c 'resuming saved program' "$scr/server.log")" 0
  is "no brief sent again: requests since" "$(($(wc -l <"$scr/model.log") - n))" 0
  reach "$a" "stopped(exited)" 60 "the one at rest"; reach "$b" "gone(vanished)" 30 "the one at work"
  act dispatch_resume run="$a" text="go on" >"$scr/resumed"; act dispatch_resume run="$b" >>"$scr/resumed"
  reach "$a" idle 30 "the dispatcher brought it back, with a message"; is "its answer" "$(cat "$(dir "$a")/answer.md")" "Took the follow-up."
  reach "$b" idle 40 "the cut-off turn, sent again by fx and finished"
  is "the same conversation" "$(get "$a" .conversation) $(get "$b" .conversation)" "$ida $idb"
  for x in "$a" "$b"; do
    has "it still asks" "$(footer "$x")" "ask ·"
    has "the run's variables are back" "$(grep '"type":"resumed"' "$(dir "$x")/events.jsonl")" "DISPATCH_RUN"
  done
  # And once more, now that the line has --resume in it.
  stop; serve; sleep 6
  is "a second restart: fx running" "$(ours)" 0
  is "Rex's log: programs resumed" "$(grep -c 'resuming saved program' "$scr/server.log")" 0
  end; trap - EXIT
}

t_away() {
  up away
  local r q t
  r=$(start "[[hello]]" kind=session); reach "$r" idle 20 "the model there"
  kill "$model"; q=$(message "$r" "are you there"); within 20 delivered "$r" "$q" && ok "a message, the model away: delivered" || fail "not delivered"
  t=$SECONDS; sleep 100; is "after 100 s" "$(state "$r")" working
  is "nothing said of it" "$(lines "$r" error)" 0
  within 40 grep -q '"type":"error"' "$(dir "$r")/events.jsonl" && ok "the error is there after $((SECONDS - t)) s" || fail "no error"
  reach "$r" "failed(error)" 45 "and then"; echo "      failed $((SECONDS - t)) s after the message"
  show "$r" | tail -6
  model; reach "$r" idle 45 "the model back: fx goes on by itself"
  end; trap - EXIT
}

[ $# -gt 0 ] || set -- turns restart away
pids=()
for t in "$@"; do ("t_$t"; exit $bad) >"$base/$t.out" 2>&1 & pids+=($!); done
n=0
for t in "$@"; do wait "${pids[$n]}" || bad=1; n=$((n + 1)); echo "== $t"; cat "$base/$t.out"; done
[ $bad = 0 ] && echo "all passed" || { echo "some failed"; exit 1; }
