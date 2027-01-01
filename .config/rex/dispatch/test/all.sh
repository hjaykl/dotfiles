#!/bin/sh
# Every Lua test that needs no live harness, through test/run.lua and against the
# real modules: on throwaway Rex servers with a HOME of their own, started and
# stopped here. l4 opens tabs and moves the view, so it gets two to itself.
#   test/all.sh SCRATCH [only=l2]
set -eu
here=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$1"; base=$(mktemp -d "$(cd "$1" && pwd)/lua.XXXX"); shift
l4="$here/stand-ins/l4.sh"
case "${1:-}" in
  only=l4) parts="l4-start l4-run" ;;
  only=*) parts=${1#only=} ;;
  *) parts="l1 l2 l3 l4-start l4-run l5 l6" ;;
esac
servers="" tests="" bad=0
trap 'kill $servers 2>/dev/null || true' EXIT
for part in $parts; do
  mkdir "$base/$part"
  "$l4" serve "$base/$part" >"$base/$part.server" 2>&1 & servers="$servers $!"
done
for part in $parts; do
  n=0; until "$l4" rex "$base/$part" whoami >/dev/null 2>&1; do
    n=$((n + 1)); [ $n -lt 100 ] || { echo "no server for $part: $base/$part.server" >&2; exit 1; }; sleep 0.1
  done
  case $part in l4-*) args="only=l4 part=${part#l4-}" ;; *) args="only=$part" ;; esac
  # shellcheck disable=SC2086 # two words
  "$l4" test "$base/$part" $args >"$base/$part.out" 2>&1 & tests="$tests $!"
done
for t in $tests; do wait "$t" || bad=1; done
for part in $parts; do echo "== $part"; cat "$base/$part.out"; done
exit $bad
