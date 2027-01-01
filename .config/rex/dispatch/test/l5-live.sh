#!/bin/sh
# The listening script and its keeper on a throwaway Rex server: killed, stopped,
# restarted. Each test makes a folder of its own in SCRATCH for everything
# (server, HOME, state, a stand-in harness) and leaves it there to be read.
#
#   l5-live.sh SCRATCH kill      acceptance 3: the script killed mid-run, a message queued
#   l5-live.sh SCRATCH limits    acceptance 6: a limit of two, a third start queued
#   l5-live.sh SCRATCH timeout   acceptance 7: one minute, failed(timeout), the tab kept
#   l5-live.sh SCRATCH messages  acceptance 5: mid-turn, at a prompt, behind a draft (5 min)
#   l5-live.sh SCRATCH beat      the heartbeat, with and without a keeper; the tick
#   l5-live.sh SCRATCH restart   acceptance 4: the server stopped mid-run and started again
#   l5-live.sh SCRATCH sessions  one made for an agent ends with its last tab; a person's stays
#   l5-live.sh SCRATCH perf      how long a pass takes with 20 open runs
#   l5-live.sh SCRATCH idle [S]  nothing open for S seconds (3600): memory and CPU
#   l5-live.sh SCRATCH all       each of them but idle
#
# HARNESS=claude runs kill, messages (mid-turn only) and restart with Claude Code
# on Haiku and the real HOME, as sessions: a task's folder must be under a trusted
# root, and starting there runs agent-trust on the real files. So each begins at
# the trust prompt, which the script must see and the test answers. SCRATCH must
# not be under a trusted root.
set -u
[ $# -ge 2 ] || { sed -n '2,22p' "$0"; exit 2; }
mkdir -p "$1"; base=$(cd "$1" && pwd -P); what=$2; seconds=${3:-3600}
here=$(cd "$(dirname "$0")" && pwd -P); dispatch=$(dirname "$here")
harness=${HARNESS:-slow}
bad=0

ok() { echo "ok    $*"; }
fail() { echo "FAIL  $*"; bad=1; }
is() { if [ -n "$2" ] && [ "$2" = "$3" ]; then ok "$1: $2"; else fail "$1: want '$3', got '$2'"; fi; }
trex() { "$scr/trex" "$@"; }
act() { trex do "$@" --json; }
now() { perl -MTime::HiRes=time -e 'printf "%.1f", time'; }
# within SECONDS COMMAND…: until it succeeds; prints how long that took.
within() {
  limit=$1; shift; t0=$(now)
  while ! "$@" >/dev/null 2>&1; do
    perl -e 'exit($ARGV[0] - $ARGV[1] > $ARGV[2] ? 0 : 1)' "$(now)" "$t0" "$limit" && { echo "timeout"; return 1; }
    sleep 0.2
  done
  perl -e 'printf "%.1f s\n", $ARGV[0] - $ARGV[1]' "$(now)" "$t0"
}
run_dir() { echo "$scr/dispatch/runs/$1"; }
get() { jq -r "$2" "$(run_dir "$1")/state.json" 2>/dev/null; }
state() { get "$1" '.state + (if .reason then "(" + .reason + ")" else "" end)'; }
in_state() { [ "$(state "$1")" = "$2" ]; }
ended() { case $(state "$1") in done|failed*|gone*|stopped*) ;; *) return 1 ;; esac; }
lines() { grep -c "\"type\":\"$2\"" "$(run_dir "$1")/events.jsonl"; }
has_line() { grep -q "\"type\":\"$2\"" "$(run_dir "$1")/events.jsonl"; }
received() { find "$(run_dir "$1")/received" -type f 2>/dev/null | wc -l | tr -d ' '; }
is_open() { [ -e "$scr/dispatch/index/open/$1" ]; }
not_open() { ! is_open "$1"; }
script_pid() { jq -r .pid "$scr/dispatch/daemon.json"; }
new_script() { p=$(script_pid) && [ "$p" != "$1" ] && kill -0 "$p"; }
stuck_for() { [ "$(get "$1" .queue.stuck.why)" = "$2" ]; }
start() { # PROMPT [ARG…] -> run id
  prompt=$1; shift
  if [ "$harness" = slow ]; then
    act dispatch_start cwd="$work" prompt="$prompt" session=lane harness=slow queue=true "$@"
  else
    act dispatch_start cwd="$work" prompt="$prompt" session=lane harness=claude model=haiku kind=session access=read-only \
      "extra={\"claude\":{\"settings\":\"$scr/hooks.json\"}}" 'allow=["sleep *"]' "$@"
  fi | tee -a "$scr/starts" | jq -r .run
}
# Claude Code's trust prompt, if this folder gets one: the script must report it,
# off the screen.
trusted() {
  [ "$harness" = slow ] && return
  within 30 grep -q -e '"type":"waiting"' -e '"type":"harness"' "$(run_dir "$1")/events.jsonl" >/dev/null
  if ! has_line "$1" waiting; then echo "      no trust prompt: this folder is trusted already"; return; fi
  within 5 in_state "$1" waiting >/dev/null; is "it waits for" "$(get "$1" .waiting.kind)" trust
  sleep 2; trex send-key -b "$(get "$1" .block)" down; sleep 0.5; trex send-key -b "$(get "$1" .block)" enter
  t=$(within 10 has_line "$1" answered) && ok "answered after $t" || fail "its answer was not seen"
}
message() { act dispatch_send run="$1" text="$2" | jq -r .msg; }
answered() { [ "$(get "$1" ".messages[] | select(.msg == \"$2\").status")" = delivered ]; }
quiet() { [ "$(get "$1" '"\(.state) \(.queue.waiting) \(.queue.typed)"')" = "$finished 0 0" ]; }
show() { jq -r '[.t[11:19], .src, .type, (.state // .to // .why // .reason // .source // "")] | join(" ")' "$(run_dir "$1")/events.jsonl" | sed 's/^/      /'; }

serve() { # the server, with nothing of the pane this was started from
  (
    unset REX_BLOCK REX_SESSION
    if [ "$harness" = slow ]; then
      export HOME="$scr/home" XDG_CONFIG_HOME="$scr/home/.config" XDG_RUNTIME_DIR="$scr/runtime"
    fi
    export DISPATCH_STATE="$scr/dispatch" DISPATCH_CONFIG="$scr/config.json" DISPATCH_PROFILES="$scr/profiles.json" \
      DISPATCH_TEST_ADAPTERS="$scr/adapters" REX_SERVER="unix://$scr/sock"
    exec rex server run --listen "$REX_SERVER" --state-dir "$scr/state" --config "$scr/init.lua"
  ) >>"$scr/server.log" 2>&1 &
  server=$!
  within 10 trex whoami >/dev/null || { echo "no server: $scr/server.log"; exit 1; }
}

stop() { kill "$server" 2>/dev/null; } # as `rex server stop` does

up() {
  scr=$(mktemp -d "$base/XXXX"); work=$scr/home/work; echo "      in $scr"
  trap stop EXIT
  trap 'exit 1' INT TERM
  mkdir -p "$scr/state" "$scr/dispatch" "$scr/runtime" "$work" "$scr/home/.bin" "$scr/home/.config/agents" "$scr/adapters" "$scr/app/bin"
  : >"$scr/home/.zshrc"; : >"$scr/home/.zprofile"; : >"$scr/home/.bash_profile"
  echo "$work" >"$scr/home/.config/agents/trusted-roots"
  printf '#!/bin/sh\nexit 0\n' >"$scr/home/.bin/agent-trust"
  printf '#!/bin/sh\ndate +%%T\n' >"$scr/app/bin/dispatch"
  printf '#!/bin/sh\nexec rex -S "unix://%s/sock" --autostart=false "$@"\n' "$scr" >"$scr/trex"
  chmod +x "$scr/home/.bin/agent-trust" "$scr/app/bin/dispatch" "$scr/trex"
  printf '{"app":"%s/app","limits":{"active":%s,"per_session":40}}\n' "$scr" "${ACTIVE:-8}" >"$scr/config.json"
  # The second line is what Jacob's init.lua gets.
  cat >"$scr/init.lua" <<LUA
dofile("$dispatch/init.lua")
rex.exec.start({ "$dispatch/keeper.sh" }, { detach = true, stdout = false, stderr = false })
LUA
  stand_in
  # A folder Claude Code has not been told to trust.
  [ "$harness" = slow ] || work=$(mktemp -d /private/tmp/dispatch-l5-work.XXXXXX)
  # The reporter's hooks, for Claude Code runs of this test only.
  [ "$harness" = slow ] ||
    sed "s|\$HOME/.bin/dispatch-hook|$(cd "$dispatch/../../../.bin" && pwd)/dispatch-hook|" "$dispatch/install/claude-hooks.json" >"$scr/hooks.json"
  serve
  trex session new lane >/dev/null
  t=$(within 15 test -s "$scr/dispatch/daemon.json") || { echo "the script never listened: $scr/server.log"; exit 1; }
  echo "      the script listens after $t"
}

ours() { pgrep -f "$scr/" | while read -r p; do ps -o pid=,command= -p "$p"; done | grep -v "l5-live"; }
none_left() { [ -z "$(ours)" ]; }
down() {
  stop
  t=$(within 15 none_left) && ok "the server stopped; nothing of it runs after $t" || { fail "left running:"; ours; }
}

# A coding agent for tests. A message is what it does: "work N …" works N seconds,
# "ask" waits at a permission prompt for y. One sent while it works is taken when
# the turn ends. Every message it takes is kept in received/, every key in keys.
stand_in() {
  cat >"$scr/adapters/slow.lua" <<LUA
local lib = dofile("$dispatch/../agents/lib.lua")
local bin = "$scr/adapters/slow-harness"
local function env(spec) return { DISPATCH_RUN = spec.run, DISPATCH_STATE = os.getenv("DISPATCH_STATE") } end
return {
  name = "slow", app = "slow", bin = bin, tier = "hooks", models = {}, efforts = {},
  access = { ["read-only"] = true, write = true, ["write+push"] = true },
  detect = function(fg) return ((fg.argv0 or "") .. (fg.script or "")):find("slow-harness", 1, true) ~= nil end,
  command = function(spec) return { argv = { bin, "{prompt}" }, env = env(spec) } end,
  resume = function(spec, snap, _, file)
    return { argv = { bin, "--resume", snap.conversation, file and "{prompt}" or nil }, env = env(spec) }
  end,
  exit_keys = function() return { { key = "ctrl+d" } } end,
  draft = function(vt) return lib.prompt_box_text(vt) end,
}
LUA
  cat >"$scr/adapters/slow-harness" <<'PERL'
#!/usr/bin/perl
use strict; use warnings; use Digest::SHA qw(sha256_hex); use POSIX qw(strftime);
$0 = "slow-harness $0"; $| = 1;
my $conv = "slow-$$"; my $source = "startup";
if (@ARGV && $ARGV[0] eq "--resume") { shift; $conv = shift; $source = "resume" }
my $run = $ENV{DISPATCH_RUN}; my $dir = "$ENV{DISPATCH_STATE}/runs/$run";
mkdir "$dir/received";
my @before = glob("$dir/received/*"); my $n = @before;
my ($buf, $raw, $until, $asking, @held) = ("", "", 0, 0);
sub report { my ($type, $more) = @_;
  my $l = sprintf('{"t":"%s","run":"%s","src":"hook","type":"%s"%s}', strftime("%Y-%m-%dT%H:%M:%SZ", gmtime), $run, $type, $more ? ",$more" : "");
  open(my $o, ">>", "$dir/events.jsonl"); syswrite($o, "$l\n"); close $o }
sub status { print "\e]7501;state=$_[0]:app=slow\e\\" }
sub draw { my $r = "\xe2\x94\x80" x 40; my $s = $asking ? "ASKING" : $until ? "working" : "ready"; print "\e[H\e[2J$s $n\r\n$r\r\n\xe2\x9d\xaf $buf\r\n$r\r\n" }
sub take { my ($t) = @_; $n++;
  open(my $o, ">", "$dir/received/$n"); print $o $t; close $o;
  (my $norm = $t) =~ s/^[ \t\n]+|[ \t\n]+$//g;
  report("prompt", '"hash":"' . substr(sha256_hex($norm), 0, 16) . '"'); status("working");
  if ($t =~ /^ask/) { $asking = 1; report("waiting", '"kind":"permission","text":"Bash: ls","via":"request"'); status("blocked") }
  else { $until = time + (($t =~ /^work (\d+)/ ? $1 : 0) || 1) } }
sub leave { system("stty sane"); report("harness_exited", "\"reason\":\"$_[0]\""); print "\e[?2004l\r\nbye\r\n"; exit 0 }
system("stty raw -echo"); print "\e[?2004h";
open(my $c, ">", "$dir/conversation"); print $c "$conv\n"; close $c;
report("harness", "\"conversation\":\"$conv\",\"source\":\"$source\"");
take(shift) if @ARGV; draw();
while (1) {
  my $r = ""; vec($r, 0, 1) = 1;
  if (select($r, undef, undef, 0.2) > 0) {
    sysread(STDIN, my $in, 65536) or leave("eof");
    open(my $k, ">>", "$dir/keys"); print $k $in; close $k;
    $raw .= $in;
    while ($raw =~ s/^(\e\[200~.*?\e\[201~|[^\e])//s) { my $k = $1;
      if ($k =~ /^\e\[200~(.*)\e\[201~$/s) { $buf .= $1 }
      elsif ($k eq "\x04") { leave("ctrl+d") } elsif ($k eq "\x15") { $buf = "" }
      elsif ($asking) { if ($k eq "y") { $asking = 0; $until = time + 1; status("working") } }
      elsif ($k eq "\r") { my $t = $buf; $buf = ""; if (length $t) { if ($until) { push @held, $t } else { take($t) } } }
      else { $buf .= $k } }
    draw();
  }
  if ($until && time >= $until) { $until = 0; report("turn_ended"); if (@held) { take(shift @held) } else { status("done") } draw() }
}
PERL
  chmod +x "$scr/adapters/slow-harness"
}

t_kill() {
  echo "== the script killed while a run works"
  up; r=$(start "$FIRST"); trusted "$r"; echo "      working after $(within 30 in_state "$r" working)"
  old=$(script_pid); is "daemon.json's pid is the keeper's child" "$old" "$(cat "$scr/dispatch/daemon.lock/script")"
  message "$r" "$SECOND" >/dev/null; kill -9 "$old"
  t=$(within 15 new_script "$old") && ok "killed as a message was queued; back after $t" || fail "not back"
  old=$(script_pid); kill -9 "$old"; message "$r" "$THIRD" >/dev/null
  t=$(within 25 new_script "$old") && ok "killed again, a message queued while it was down; back after $t" || fail "not back"
  if [ "$harness" = slow ]; then finished=done; else finished=idle; fi
  t=$(within 120 in_state "$r" $finished) && within 60 quiet "$r" >/dev/null && ok "the run finished after $t" || fail "the run is $(state "$r")"
  if [ "$harness" = slow ]; then is "messages the harness took (the first and two)" "$(received "$r")" 3; fi
  is "typed" "$(lines "$r" msg_typed)" 2; is "confirmed" "$(lines "$r" msg_delivered)" 2
  if [ "$harness" != slow ]; then show "$r"; down; return; fi
  within 20 has_line "$r" pane_closed >/dev/null || fail "its tab was not closed"
  within 5 not_open "$r" >/dev/null && ok "wound up" || fail "still in index/open"
  show "$r"; down
}

t_limits() {
  echo "== a limit of two"
  ACTIVE=2; up; ACTIVE=8
  a=$(start "work 45"); b=$(start "work 90"); c=$(start "work 1")
  is "the third" "$(act dispatch_status run="$c" | jq -r .state)" queued
  sleep 38; is "still, past the grace" "$(state "$c")" queued
  within 30 in_state "$a" done >/dev/null || fail "the first is $(state "$a")"
  t=$(within 10 has_line "$c" started) && ok "starts $t after the first ends" || fail "not started"
  is "the second, all the while" "$(state "$b")" working
  within 20 in_state "$c" done >/dev/null && ok "the third finishes" || fail "the third is $(state "$c")"
  down
}

t_timeout() {
  echo "== a turn that never ends"
  up; r=$(start "work 9999" timeout=1m); t=$(within 70 in_state "$r" "failed(timeout)") && ok "failed(timeout) after $t" || fail "$(state "$r")"
  sleep 13; is "the harness was asked to leave" "$(lines "$r" exit_requested)" 1
  is "the tab" "$(get "$r" .tab)" open
  trex capture -b "$(get "$r" .block)" --trim >/dev/null && ok "and its pane is there" || fail "no pane"
  not_open "$r" && ok "wound up" || fail "still in index/open"
  down
}

t_messages() {
  echo "== messages"
  up; r=$(start "$FIRST" $session); trusted "$r"; within 30 in_state "$r" working >/dev/null
  m=$(message "$r" "$SECOND"); t=$(within 60 answered "$r" "$m") && ok "mid-turn: confirmed after $t" || fail "mid-turn: not confirmed"
  within 60 in_state "$r" idle >/dev/null || fail "not idle"
  if [ "$harness" != slow ]; then show "$r"; down; return; fi
  b=$(get "$r" .block)

  message "$r" ask >/dev/null; within 10 in_state "$r" waiting >/dev/null || fail "not waiting"
  keys=$(wc -c <"$(run_dir "$r")/keys"); m=$(message "$r" "work 1 after the prompt")
  within 5 stuck_for "$r" waiting >/dev/null && ok "at a prompt: stuck, waiting" || fail "at a prompt: no reason given"
  sleep 3; is "at a prompt: bytes typed" "$(($(wc -c <"$(run_dir "$r")/keys") - keys))" 0
  trex send -b "$b" y; t=$(within 15 answered "$r" "$m") && ok "confirmed $t after the answer" || fail "not delivered"
  within 10 in_state "$r" idle >/dev/null

  trex send -b "$b" "half a thought"; sleep 1; n=$(received "$r"); m=$(message "$r" "work 1 after the draft")
  t=$(within 320 stuck_for "$r" draft) && ok "behind a draft: said so after $t" || fail "behind a draft: nothing said"
  is "behind a draft: messages taken since" "$(($(received "$r") - n))" 0
  trex send-key -b "$b" ctrl+u; t=$(within 10 answered "$r" "$m") && ok "confirmed $t after the box cleared" || fail "not delivered"
  is "typed" "$(grep "\"msg\":\"$m\"" "$(run_dir "$r")/events.jsonl" | grep -c msg_typed)" 1
  [ $bad = 0 ] || show "$r"
  down
}

tail_daemon() { sed 's/^/      /' "$scr/dispatch/daemon.log"; }

t_beat() {
  echo "== the heartbeat"
  up; b1=$(jq -r .beat "$scr/dispatch/daemon.json"); sleep 6; b2=$(jq -r .beat "$scr/dispatch/daemon.json")
  [ "$b1" != "$b2" ] && ok "it moves: $b1 $b2" || fail "it stands still"
  is "dispatch_info" "$(act dispatch_info | jq -r .daemon.alive)" true
  old=$(script_pid); kill -9 "$(cat "$scr/dispatch/daemon.lock/pid")"; kill -9 "$old"; sleep 21
  is "20 s after the keeper and the script were killed" "$(act dispatch_info | jq -r .daemon.alive)" false
  REX_SERVER="unix://$scr/sock" DISPATCH_STATE="$scr/dispatch" DISPATCH_CONFIG="$scr/config.json" DISPATCH_TEST_ADAPTERS="$scr/adapters" \
    "$dispatch/keeper.sh" &
  t=$(within 10 new_script "$old") && ok "a new keeper takes the dead one's lock: listening after $t" || fail "no new script"
  sleep 61; [ -s "$scr/dispatch/tick.log" ] && ok "the tick ran at $(tr '\n' ' ' <"$scr/dispatch/tick.log")" || fail "no tick"
  tail_daemon; down
}

t_restart() {
  echo "== the server stopped mid-run and started again"
  up; r=$(start "$LONG" timeout=3m); trusted "$r"; within 40 in_state "$r" working >/dev/null || fail "not working"
  [ "$harness" = slow ] || sleep 6
  b=$(get "$r" .block); n=$(wc -l <"$(run_dir "$r")/events.jsonl"); stop
  t=$(within 15 test ! -e "$scr/dispatch/daemon.lock") && ok "the keeper stopped $t after the server" || fail "the keeper outlived the server"
  echo "      written as the server went down:"; show "$r" | tail -n +$((n + 1))
  serve; echo "      a script listens after $(within 15 test -e "$scr/dispatch/daemon.lock/script")"
  sleep 12; echo "      12 s later: $(state "$r"), pane $(get "$r" .block) (was $b)"
  trex capture -b "$b" --trim | tail -15 | sed 's/^/      | /'
  if in_state "$r" idle; then
    # Rex started the harness again and its turn is lost: a message carries it on.
    m=$(message "$r" "$SECOND"); t=$(within 60 answered "$r" "$m") && within 60 in_state "$r" idle >/dev/null &&
      ok "a message is taken after $t, and its turn finishes" || fail "the conversation does not go on"
  else
    within 60 ended "$r" >/dev/null; is "nothing starts this harness again, so it ends as" "$(state "$r")" "gone(vanished)"
  fi
  show "$r"; tail_daemon; down
}

has_session() { trex ls --json | jq -e --arg l "$1" 'any(.sessions[]; .label == $l)' >/dev/null; }
no_session() { ! has_session "$1"; }
tabs() { trex session inspect "$1" --json | jq -r '[.windows[]?.label] | join(",")'; }
launch() { act dispatch_start cwd="$work" harness=slow prompt="$1" new_session="$2" label=agent | jq -r .run; } # PROMPT SESSION

t_sessions() {
  echo "== sessions made for an agent"
  up
  r=$(launch "work 2" made); is "its only tab" "$(tabs made)" agent
  k=$(launch "work 2" kept); trex window new his -s kept >/dev/null
  trex session new his-own -- sleep 1 >/dev/null
  cat >"$scr/spawn.lua" <<LUA
local lib = dofile("$dispatch/../agents/lib.lua")
lib.spawn_command = function() return "sleep 2; exit" end -- no agent: a shell that ends
return lib.spawn(nil, { new_session = "spawned", label = "agent" }).session_id
LUA
  DISPATCH_STATE="$scr/dispatch" trex do "$scr/spawn.lua" >/dev/null; is "agent_spawn's only tab" "$(tabs spawned)" agent
  t=$(within 40 no_session made) && ok "dispatch: gone $t later" || fail "dispatch: still there, with '$(tabs made)'"
  t=$(within 20 no_session spawned) && ok "agent_spawn: gone too" || fail "agent_spawn: still there, with '$(tabs spawned)'"
  within 30 has_line "$k" pane_closed >/dev/null; sleep 1
  is "one with a tab of his stays, with" "$(tabs kept)" his
  has_session his-own && is "one he made stays, empty" "[$(tabs his-own)]" "[]" || fail "one he made is gone"
  has_session lane && ok "and so does his shell" || fail "his shell's session is gone"
  act dispatch_resume run="$r" >/dev/null; is "a run resumed makes its session again" "$(tabs made)" agent

  l=$(launch "work 60" long); within 20 in_state "$l" working >/dev/null
  n=$(find "$scr/dispatch/made-sessions" -type f | wc -l | tr -d ' ')
  stop; within 15 test ! -e "$scr/dispatch/daemon.lock" >/dev/null; serve
  within 15 test -e "$scr/dispatch/daemon.lock/script" >/dev/null; sleep 3
  is "after a restart of Rex its tab is still there" "$(tabs long)" agent
  is "and its note" "$(find "$scr/dispatch/made-sessions" -type f | wc -l | tr -d ' ')" "$n"
  trex window close -s long "$(trex session inspect long --json | jq -r '.windows[0].window_id')"
  t=$(within 10 no_session long) && ok "closed by hand: gone after $t" || fail "closed by hand: still there"
  [ $bad = 0 ] || tail_daemon
  down
}

cpu() { ps -o time= -p "$1" | tr -d ' '; }
megabytes() { echo "$(($(ps -o rss= -p "$1") / 1024)) MB"; }

t_perf() {
  echo "== a pass with 20 open runs"
  ACTIVE=30; up; ACTIVE=8
  i=0; while [ $i -lt 20 ]; do i=$((i + 1)); last=$(start "work 1" kind=session); done
  within 60 in_state "$last" idle >/dev/null; sleep 3
  echo "      open: $(find "$scr/dispatch/index/open" -type f | wc -l | tr -d ' ')"
  p=$(script_pid); c=$(cpu "$p"); sleep 30
  echo "      the script's CPU time, 30 s apart: $c, $(cpu "$p"); memory $(megabytes "$p")"
  kill -9 "$(cat "$scr/dispatch/daemon.lock/pid")"; kill -9 "$p"
  cat >"$scr/perf.lua" <<LUA
DISPATCH_DAEMON_TEST = true
local D, at = dofile("$dispatch/daemon.lua"), "$dispatch/"
local function t() return tonumber(rex.exec({ "perl", "-MTime::HiRes=time", "-e", "print time" }).stdout) end
local d = D.new({ store = dofile(at .. "store.lua"), reduce = dofile(at .. "reduce.lua"), ops = dofile(at .. "ops.lua"), rexapi = dofile(at .. "rexapi.lua") })
local a = t() d:second()
local b = t() d.at.keep = os.time() + 99 d.at.beat = d.at.keep d.at.ask = d.at.keep
for _ = 1, 10 do d:second() end
local c = t()
return string.format("the first (reads everything, asks Rex about every pane) %.0f ms; after that %.0f ms", (b - a) * 1000, (c - b) * 100)
LUA
  echo "      $(DISPATCH_STATE="$scr/dispatch" DISPATCH_CONFIG="$scr/config.json" DISPATCH_TEST_ADAPTERS="$scr/adapters" "$scr/trex" do "$scr/perf.lua")"
  down
}

t_idle() {
  echo "== $seconds s with nothing open"
  up; p=$(script_pid); sleep 5; echo "      at the start: CPU $(cpu "$p"), $(megabytes "$p")"
  sleep "$seconds"
  is "the same script" "$(script_pid)" "$p"; is "restarts" "$(jq -r .restarts "$scr/dispatch/daemon.json")" 0
  echo "      at the end: CPU $(cpu "$p"), $(megabytes "$p"); ticks: $(wc -l <"$scr/dispatch/tick.log")"
  tail_daemon; down
}

if [ "$harness" = slow ]; then
  session="kind=session" FIRST="work 12" SECOND="work 1 second" THIRD="work 1 third" LONG="work 30"
else
  session="" FIRST="Run the shell command: sleep 12. Then answer with the word one." SECOND="Answer with the word two." THIRD="Answer with the word three."
  LONG="Run the shell command: sleep 40. Then answer with the word finished."
fi
ACTIVE=8

case $what in
  all) for t in kill limits timeout beat messages restart sessions perf; do "t_$t"; done ;;
  *) "t_$what" ;;
esac
exit $bad
