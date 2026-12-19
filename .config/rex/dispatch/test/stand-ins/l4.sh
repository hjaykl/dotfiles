#!/bin/sh
# A throwaway Rex server for the tests (test/all.sh runs them all), with a home folder of its own: the
# actions trust a folder with ~/.bin/agent-trust, which writes to the real
# ~/.claude.json and ~/.pi, so the server and its panes get a stand-in HOME.
#
#   l4.sh serve SCRATCH     run the server, in the foreground (in a tab of its own)
#   l4.sh test SCRATCH …    run test/run.lua against it (only=l4 part=run …)
#   l4.sh rex SCRATCH …     any rex command, on that server only
set -eu
here=$(cd "$(dirname "$0")" && pwd)
dispatch=$(cd "$here/../.." && pwd)
what=$1; scr=$2; shift 2
# The contracts and the app's tools are found from the real home.
export DISPATCH_CONTRACTS="${DISPATCH_CONTRACTS:-$HOME/Dev/dispatch/contracts}"
export DISPATCH_BUN="${DISPATCH_BUN:-$HOME/Dev/dispatch/node_modules/.bin/bun}"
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
    exec rex -S "$REX_SERVER" --autostart=false do -s lane "$dispatch/test/run.lua" "$@" ;;
  rex) exec rex -S "$REX_SERVER" --autostart=false "$@" ;;
esac
