#!/bin/sh
# A throwaway Rex server for test/l4.lua, with a home folder of its own: the
# actions trust a folder with ~/.bin/agent-trust, which writes to the real
# ~/.claude.json and ~/.pi, so the server and its panes get a stand-in HOME.
#
#   l4.sh all SCRATCH       both halves of test/l4.lua at once, each on a server of
#                           its own, started and stopped here
#   l4.sh serve SCRATCH     run the server, in the foreground (in a tab of its own)
#   l4.sh test SCRATCH      run test/l4.lua against it
#   l4.sh rex SCRATCH …     any rex command, on that server only
set -eu
here=$(cd "$(dirname "$0")" && pwd)
dispatch=$(cd "$here/../.." && pwd)
what=$1; scr=$2; shift 2
if [ "$what" = all ]; then
  # Fresh folders, so an earlier run's leavings are never counted.
  base=$(mktemp -d "$scr/l4.XXXX"); pids=""; bad=0
  trap 'kill $pids 2>/dev/null || true' EXIT
  for part in start run; do
    mkdir "$base/$part"
    "$0" serve "$base/$part" > "$base/$part.server" 2>&1 & pids="$pids $!"
  done
  tests=""
  for part in start run; do
    n=0; until "$0" rex "$base/$part" whoami >/dev/null 2>&1; do n=$((n+1)); [ $n -lt 50 ] || { echo "l4: no server for $part" >&2; exit 1; }; sleep 0.1; done
    "$0" test "$base/$part" "part=$part" "$@" > "$base/$part.out" 2>&1 & tests="$tests $!"
  done
  for t in $tests; do wait "$t" || bad=1; done
  for part in start run; do echo "== $part"; cat "$base/$part.out"; done
  exit $bad
fi
export DISPATCH_STATE="$scr/dispatch" DISPATCH_CONFIG="$scr/config.json" DISPATCH_PROFILES="$scr/profiles.json"
export DISPATCH_TEST_ADAPTERS="$here/adapters" REX_SERVER="unix://$scr/sock"
export HOME="$scr/home" XDG_CONFIG_HOME="$scr/home/.config" XDG_RUNTIME_DIR="$scr/runtime"
unset REX_BLOCK REX_SESSION
case $what in
  serve)
    mkdir -p "$scr/state" "$scr/dispatch" "$scr/runtime" "$scr/app/bin" "$scr/outside" \
      "$HOME/.bin" "$HOME/.config/agents" "$HOME/work"
    : > "$HOME/.zshrc"; : > "$HOME/.zprofile"; : > "$HOME/.bash_profile"
    echo "~/work" > "$HOME/.config/agents/trusted-roots"
    printf '#!/bin/sh\necho "$@" >> "%s/trusted"\n' "$scr" > "$HOME/.bin/agent-trust"
    printf '#!/bin/sh\necho "app: $*"\n' > "$scr/app/bin/dispatch"
    chmod +x "$HOME/.bin/agent-trust" "$scr/app/bin/dispatch"
    printf '{"app":"%s/app"}\n' "$scr" > "$scr/config.json"
    printf 'dofile("%s/init.lua")\n' "$dispatch" > "$scr/init.lua"
    exec rex server run --listen "$REX_SERVER" --state-dir "$scr/state" --config "$scr/init.lua" ;;
  test)
    rex -S "$REX_SERVER" --autostart=false session ls 2>/dev/null | grep -q lane ||
      rex -S "$REX_SERVER" --autostart=false session new lane >/dev/null
    exec rex -S "$REX_SERVER" --autostart=false do -s lane "$dispatch/test/l4.lua" "$@" ;;
  rex) exec rex -S "$REX_SERVER" --autostart=false "$@" ;;
esac
