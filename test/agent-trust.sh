#!/usr/bin/env bash
# test/agent-trust.sh [ROUNDS]: run .bin/agent-trust on 10 folders at once, in
# a temporary HOME, and check that every folder ends up trusted in both files.
# Each round runs once with no lock and once with a stale lock left by a dead
# holder. Also checks that a held lock is waited on, then given up on; that
# AGENT_TRUST_WAIT waits long enough for a just-abandoned lock to go stale;
# and that a stale lock or guard that rmdir cannot remove is given up on in time.
set -uo pipefail
script="$(cd "$(dirname "$0")/.." && pwd)/.bin/agent-trust"
rounds="${1:-5}" n=10 fails=0
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
tmp="$(cd "$tmp" && pwd -P)"
for i in $(seq 1 $n); do mkdir -p "$tmp/dirs/d$i"; done

fresh_home() { # dir
  rm -rf "$1"; mkdir -p "$1/.pi/agent"
  echo '{"numStartups":3,"projects":{"/kept":{"hasTrustDialogAccepted":true}}}' > "$1/.claude.json"
  chmod 600 "$1/.claude.json"; : > "$1/.pi/agent/trust.json"
}
old_lock() { mkdir "$1"; touch -t 202001010000 "$1"; } # far past the 10 s stale limit
check() { # name home
  local name="$1" h="$2" c p left
  c="$(jq '[.projects | to_entries[] | select(.value.hasTrustDialogAccepted)] | length' "$h/.claude.json" 2>/dev/null)"
  p="$(jq 'length' "$h/.pi/agent/trust.json" 2>/dev/null)"
  left="$(cd "$h" && ls -A . .pi/agent | grep -E '\.lock|agent-trust' | tr '\n' ' ')"
  if [ "$c" = $((n + 1)) ] && [ "$p" = $n ] && [ -z "$left" ] \
     && [ "$(jq .numStartups "$h/.claude.json")" = 3 ] && [ "$(stat -f %Lp "$h/.claude.json" 2>/dev/null || stat -c %a "$h/.claude.json")" = 600 ]; then
    echo "ok   $name"
  else
    echo "FAIL $name: claude ${c:-invalid}/$((n + 1)), pi ${p:-invalid}/$n, left: ${left:-none}"; fails=$((fails + 1))
  fi
}
run_all() { # home
  for i in $(seq 1 $n); do HOME="$1" "$script" "$tmp/dirs/d$i" >/dev/null 2>&1 & done; wait
}

for r in $(seq 1 "$rounds"); do
  h="$tmp/home"; fresh_home "$h"; run_all "$h"; check "round $r: $n at once, no lock" "$h"
  fresh_home "$h"; old_lock "$h/.claude.json.lock"; old_lock "$h/.pi/agent/trust.json.lock"
  run_all "$h"; check "round $r: $n at once, stale locks" "$h"
done

# A live lock (fresh) is waited on, then left alone: exit 1, file unchanged.
h="$tmp/home"; fresh_home "$h"; mkdir "$h/.claude.json.lock"; before="$(cat "$h/.claude.json")"
HOME="$h" "$script" "$tmp/dirs/d1" >/dev/null 2>&1; rc=$?
if [ $rc = 1 ] && [ "$(cat "$h/.claude.json")" = "$before" ] && [ -d "$h/.claude.json.lock" ]; then echo "ok   held lock: gave up, file and lock untouched"
else echo "FAIL held lock: exit $rc"; fails=$((fails + 1)); fi

# A lock left 4 s ago by a holder that died: the default 4 s wait gives up
# before it turns stale; AGENT_TRUST_WAIT=12 (agent_spawn's retry in the
# agent's tab) waits for it to go stale and takes it over.
fresh_home "$h"; mkdir "$h/.claude.json.lock"; touch -t "$(date -r $(( $(date +%s) - 4 )) +%Y%m%d%H%M.%S)" "$h/.claude.json.lock"
HOME="$h" "$script" "$tmp/dirs/d1" >/dev/null 2>&1; rc=$?
HOME="$h" AGENT_TRUST_WAIT=12 "$script" "$tmp/dirs/d1" >/dev/null 2>&1; rc2=$?
if [ $rc = 1 ] && [ $rc2 = 0 ] && [ ! -e "$h/.claude.json.lock" ] \
   && [ "$(jq --arg d "$tmp/dirs/d1" '.projects[$d].hasTrustDialogAccepted' "$h/.claude.json")" = true ]; then
  echo "ok   recently dead holder: gave up at 4 s, trusted with AGENT_TRUST_WAIT=12"
else echo "FAIL recently dead holder: default exit $rc, AGENT_TRUST_WAIT=12 exit $rc2"; fails=$((fails + 1)); fi

# A stale lock or guard that rmdir can't remove is given up on in time, not
# spun on: exit 1 within the 4 s wait (killed at 10 s), file and lock untouched.
stuck() { # name setup-command...
  local name="$1" rc t0=$SECONDS pid; shift
  h="$tmp/home"; fresh_home "$h"; "$@"; before="$(cat "$h/.claude.json")"
  HOME="$h" "$script" "$tmp/dirs/d1" >/dev/null 2>&1 & pid=$!
  while kill -0 $pid 2>/dev/null && [ $((SECONDS - t0)) -lt 10 ]; do sleep 0.2; done
  if kill -0 $pid 2>/dev/null; then kill $pid; wait $pid 2>/dev/null
    echo "FAIL $name: still waiting after 10 s"; fails=$((fails + 1)); return; fi
  wait $pid; rc=$?
  if [ $rc = 1 ] && [ "$(cat "$h/.claude.json")" = "$before" ] && [ -e "$h/.claude.json.lock" ]; then echo "ok   $name: gave up after $((SECONDS - t0)) s, file and lock untouched"
  else echo "FAIL $name: exit $rc"; fails=$((fails + 1)); fi
}
old_full_lock() { old_lock "$h/.claude.json.lock"; touch -t 202001010000 "$h/.claude.json.lock/x" "$h/.claude.json.lock"; }
old_file_lock() { touch -t 202001010000 "$h/.claude.json.lock"; }
old_full_guard() { old_lock "$h/.claude.json.lock"; mkdir "$h/.claude.json.lock.takeover"; touch -t 202001010000 "$h/.claude.json.lock.takeover/x" "$h/.claude.json.lock.takeover"; }
stuck "stale lock with a file in it" old_full_lock
stuck "stale lock that is a file" old_file_lock
stuck "stale guard with a file in it" old_full_guard

[ $fails = 0 ] && echo "all passed" || { echo "$fails failed"; exit 1; }
