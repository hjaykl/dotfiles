#!/bin/sh
# Tests for board_tab.lua (cmd+j and cmd+l), on two throwaway Rex servers with a HOME of their own, started and
# stopped here, and a stand-in for the app (board_tab.ts). Nothing of his is reached: not his server, hosts or board.
#   test/board_tab.sh SCRATCH      a folder with a short path: a socket's is 104 characters at most
# BUN names the bun to run it with (board-screen's unless it is set).
set -eu
here=$(cd "$(dirname "$0")" && pwd)
BUN=${BUN:-$HOME/Dev/board-screen/node_modules/.bin/bun}
mkdir -p "$1"; T=$(mktemp -d "$(cd "$1" && pwd)/t.XXXX"); export T
COMPUTER=$(scutil --get ComputerName); export COMPUTER
REAL="$HOME/Library/Application Support/com.superlogical.rex/RexServer/Versions/Current/Rex Server.app/Contents/MacOS/rex"
[ -x "$REAL" ] || REAL=$(command -v rex)
export REAL
unset REX_BLOCK REX_SESSION REX_CLIENT

# `rex` for the code under test: its hosts are the other throwaway server and one that is asleep.
cat >"$T/rex" <<'SH'
#!/bin/sh
case "$*" in "hosts --json") echo '{"hosts":[{"host":{"label":"asleep"}},{"host":{"label":"b"}}]}'; exit ;; esac
to=a
if [ "$1" = -S ]; then to=$2; shift 2; fi
if [ "$to" = asleep ]; then sleep 4; echo 'Error: host "asleep" could not be reached' >&2; exit 1; fi
exec "$REAL" -S "unix://$T/$to/sock" --autostart=false "$@"
SH
# The board: its settings, and a `vb` that prints what the test wrote.
cat >"$T/vb" <<'SH'
#!/bin/sh
case "$*" in "read --label kind=machines --json") exec cat "$T/threads.json" ;; "read 7 --json") exec cat "$T/thread.json" ;; esac
echo "unexpected: $*" >&2; exit 2
SH
printf 'me=me\nmachine=a\nboard_url=http://127.0.0.1:1\nvb=%s\ncallers_file=%s\n' "$T/vb" "$T/callers" >"$T/settings"
echo "me=x" >"$T/callers"
# The screen: says what it was given, and ends at a `q`.
mkdir -p "$T/home/Dev/board-screen/bin"
cat >"$T/home/Dev/board-screen/bin/board-screen" <<SH
#!/bin/bash
echo "app=\$BOARD_APP from=\$BOARD_FROM" >"$T/started"
while read -rsn1 k; do [ "\$k" = q ] && exit 0; done
SH
chmod +x "$T/rex" "$T/vb" "$T/home/Dev/board-screen/bin/board-screen"
: >"$T/home/.zshrc"
cat >"$T/init.lua" <<LUA
local tab = dofile("$here/../board_tab.lua")
rex.action{ name = "board", title = "Board", run = tab.toggle }
rex.action{ name = "coordinator", title = "Coordinator", run = tab.coordinator }
LUA

pids=
trap 'kill $pids 2>/dev/null || true' EXIT
for s in a b; do
  mkdir "$T/$s"
  HOME="$T/home" REX_CLI="$T/rex" VB_SETTINGS="$T/settings" REX_SERVER="unix://$T/$s/sock" \
    "$REAL" server run --listen "unix://$T/$s/sock" --state-dir "$T/$s/state" --config "$T/init.lua" >"$T/$s.log" 2>&1 &
  pids="$pids $!"
done
for s in a b; do
  n=0; until "$T/rex" -S $s whoami >/dev/null 2>&1; do
    n=$((n + 1)); [ $n -lt 100 ] || { echo "no server $s: $T/$s.log" >&2; exit 1; }; sleep 0.1
  done
done
"$BUN" --no-env-file "$here/board_tab.ts"
