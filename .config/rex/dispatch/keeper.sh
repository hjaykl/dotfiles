#!/bin/sh
# Keeps the listening script (daemon.lua) running, for as long as the Rex server
# does. Rex's config starts it, detached, each time it loads; all but the first
# find the lock held and stop. It has no tab: its output, and the script's, goes
# to <state>/daemon.log.
#
# REX_BIN and REX_SERVER choose the rex command and the server, so the same file
# runs against a throwaway server.

here=$(cd "$(dirname "$0")" && pwd) || exit 1
state=${DISPATCH_STATE:-$HOME/.local/state/dispatch}
lock=$state/daemon.lock
log=$state/daemon.log

# The server's PATH may be launchd's: what the script starts needs these.
PATH="$HOME/.bin:$HOME/.local/bin:/opt/homebrew/bin:${REX_BIN_DIR:+$REX_BIN_DIR:}$PATH"
export PATH
# Node from nvm, where there is no other: a job's program may need it.
lib=$HOME/.bin/lib/node-path.sh
[ -r "$lib" ] && . "$lib"
rex=${REX_BIN:-rex}
# The pane this may have been started from is nothing to do with it.
unset REX_BLOCK REX_SESSION

mkdir -p "$state" || exit 1
# One old log is kept.
[ "$(wc -c <"$log" 2>/dev/null || echo 0)" -gt 5000000 ] && mv "$log" "$log.1"
exec >>"$log" 2>&1 </dev/null

say() { echo "$(date -u +%Y-%m-%dT%H:%M:%SZ) keeper $$: $*"; }

# Never with autostart: asking must not start the server it asks about. (perl,
# because this Mac has no timeout command.)
answers() { perl -e 'alarm 5; exec @ARGV' "$rex" --autostart=false whoami >/dev/null 2>&1; }

# is <pid> <text>: that process is there and its command line has the text in it.
is() { [ -n "$1" ] && ps -o command= -p "$1" 2>/dev/null | grep -q "$2"; }

mine() { [ "$(cat "$lock/pid" 2>/dev/null)" = "$$" ]; }

drop() { rm -f "$1/pid" "$1/script"; rmdir "$1"; }

take_lock() {
  if ! mkdir "$lock" 2>/dev/null; then
    held=$(cat "$lock/pid" 2>/dev/null)
    # No pid: its maker is between two lines, or died there.
    [ -n "$held" ] || { sleep 1; held=$(cat "$lock/pid" 2>/dev/null); }
    is "$held" keeper.sh && return 1
    say "taking over the lock of ${held:-nobody}, which is gone"
    # Its script may have outlived it. Ending it is safe at any line.
    script=$(cat "$lock/script" 2>/dev/null)
    is "$script" daemon.lua && kill -9 "$script"
    mv "$lock" "$lock.stale.$$" 2>/dev/null && drop "$lock.stale.$$"
    mkdir "$lock" 2>/dev/null || return 1
  fi
  echo $$ >"$lock/pid"
  # Two that found the same stale lock: the later one's pid stands.
  sleep 0.5
  mine
}

release() { mine && drop "$lock"; }

# Wait for the server first and take the lock second. The other way round, a
# keeper that a restarted server starts could meet the lock of the old one just
# before it is released, and nobody would be left.
tries=0
until answers; do
  tries=$((tries + 1))
  [ $tries -ge 60 ] && { say "no Rex server answers; stopping"; exit 1; }
  sleep 0.5
done
take_lock || exit 0

child=
trap '[ -n "$child" ] && kill "$child" 2>/dev/null; release; exit 0' INT TERM
trap '' HUP

say "started"
restarts=0
failures=0
while :; do
  began=$(date +%s)
  DISPATCH_KEEPER=$$ DISPATCH_RESTARTS=$restarts "$rex" --autostart=false do "$here/daemon.lua" --all &
  child=$!
  echo "$child" >"$lock/script"
  wait "$child"
  status=$?
  child=
  mine || { say "the lock is another keeper's; stopping"; exit 0; }

  # The script's exit status does not say why it ended; the server does.
  if ! answers && { sleep 1; ! answers; }; then
    release
    # A new server may have come up, and its keeper met our lock, just now.
    if answers && take_lock; then :; else
      say "the server is gone; stopped"
      exit 0
    fi
  fi

  [ $(($(date +%s) - began)) -ge 60 ] && failures=0
  failures=$((failures + 1))
  restarts=$((restarts + 1))
  case $failures in 1) delay=2 ;; 2) delay=10 ;; *) delay=60 ;; esac
  say "the script ended (status $status); again in $delay s"
  # In the background, so a signal does not have to wait for it.
  sleep "$delay" &
  wait $!
done
