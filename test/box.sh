#!/usr/bin/env bash
# test/box.sh: run .bin/box against a fake msb, in a temporary HOME. The fake
# keeps each "VM" as a folder and runs its commands there with the real git, so
# bundles really go in and come out. Checks what goes to msb (the network list,
# no token), that nothing reaches the repo before `box pull`, that pulling
# changes no checked-out file, and that `box rm` keeps the VM whenever a save
# fails or work is uncommitted. A real VM is not started.
#
# test/box.sh [GROUP]: the groups run at once, each in a temporary HOME of its own.
set -uo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
groups="in out back limits rm keeps-work keeps-saves"
if [ $# -eq 0 ]; then
  logs="$(mktemp -d)"; trap 'rm -rf "$logs"' EXIT; pids=""; failed=0
  for g in $groups; do "$0" "$g" > "$logs/$g" 2>&1 & pids="$pids $!"; done
  for p in $pids; do wait "$p" || failed=1; done
  for g in $groups; do cat "$logs/$g"; done
  [ $failed = 0 ] && echo "all passed" || { echo "some failed"; exit 1; }
  exit
fi
group="$1"
case " $groups " in *" $group "*) ;; *) echo "no group $group: $groups" >&2; exit 2 ;; esac
box="$root/.bin/box" fails=0
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
tmp="$(cd "$tmp" && pwd -P)"
export HOME="$tmp/home" FAKE="$tmp/fake" BOX_MSB="$tmp/bin/msb"
export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL="$tmp/gitconfig"
unset XDG_STATE_HOME GIT_DIR GIT_WORK_TREE REX_BLOCK
token="sk-ant-oat-THIS-IS-THE-TOKEN"
export OSC7577_TOKEN=rex-token-stays-out
mkdir -p "$HOME" "$FAKE" "$tmp/bin"
git config --file "$GIT_CONFIG_GLOBAL" user.name "Test Person"
git config --file "$GIT_CONFIG_GLOBAL" user.email test@example.invalid
git config --file "$GIT_CONFIG_GLOBAL" init.defaultBranch main

# --- The fake msb -----------------------------------------------------------
cat > "$tmp/bin/msb" <<'FAKE_MSB'
#!/usr/bin/env bash
# VMs: $FAKE/vm/<name>/{state,root}. Every call is a line in $FAKE/calls.
# $FAKE/fail holds a word: a call whose arguments contain it fails.
set -uo pipefail
printf '%s\n' "$(printf '<%s>' "$@" | tr '\n' ' ')" >> "$FAKE/calls"
if [ -s "$FAKE/fail" ]; then case "$*" in *"$(cat "$FAKE/fail")"*) echo "fake msb: told to fail" >&2; exit 1 ;; esac; fi
vm="$FAKE/vm"; mkdir -p "$vm"
guest() { # name words...: run them with the guest's paths inside its folder
  local r="$vm/$1/root" a out=(); shift
  for a in "$@"; do
    a="${a//\/work\/repo/$r/work/repo}"; a="${a//\/home\/node/$r/home/node}"; a="${a//\/in.bundle/$r/in.bundle}"
    out+=("$a")
  done
  (cd "$r" && HOME="$r/home/node" "${out[@]}")
}
case "$1" in
  run)
    shift; name="" copy="" conf=""
    while [ $# -gt 0 ] && [ "$1" != -- ]; do case "$1" in
      -n) name="$2"; shift ;; --copy-file) copy="$2"; shift ;; --secret-conf) conf="$2"; shift ;; esac; shift; done
    mkdir -p "$vm/$name/root/work" "$vm/$name/root/home/node" "$vm/$name/logs"
    [ -z "$conf" ] || cp "$conf" "$FAKE/secret-conf"
    [ -z "$copy" ] || cp "${copy%%:*}" "$vm/$name/root${copy#*:}"
    echo Running > "$vm/$name/state" ;;
  start) [ -d "$vm/${!#}" ] || exit 1; echo Running > "$vm/${!#}/state" ;;
  stop) echo Stopped > "$vm/${!#}/state" ;;
  rm) rm -rf "${vm:?}/${!#}" ;;
  ls) for d in "$vm"/*/; do [ ! -d "$d" ] || printf '{"name":"%s","status":"%s"}\n' "$(basename "$d")" "$(cat "$d/state")"; done | jq -s . ;;
  snap) case "$2" in ls) printf '[{"name":"x"}]\n' ;; *) ;; esac ;;
  exec)
    shift; while [ $# -gt 0 ]; do case "$1" in -u | -w | -e) shift 2 ;; -*) shift ;; *) break ;; esac; done
    name="$1"; shift; [ "$1" = -- ] && shift
    [ "$(cat "$vm/$name/state" 2>/dev/null)" = Running ] || { echo "not running" >&2; exit 1; }
    case "$1" in
      claude | pi)
        printf '%s\n' "$*" >> "$FAKE/agent"
        cat "$FAKE/log" > "$vm/$name/logs/runtime.log" 2>/dev/null
        while [ -e "$FAKE/hold" ]; do sleep 0.1; done
        if [ -s "$FAKE/edit" ]; then f="$(cat "$FAKE/edit")"; { sed 1q "$f"; echo "# it's longer now, with a quote left open"; sed 1d "$f"; } > "$f.new"; cat "$f.new" > "$f"; fi
        exit 0 ;;
      *) guest "$name" "$@" ;;
    esac ;;
esac
FAKE_MSB
chmod +x "$tmp/bin/msb"
# 32 GB unless a test says otherwise.
cat > "$tmp/bin/sysctl" <<'S'
#!/bin/sh
cat "$FAKE/memsize"
S
chmod +x "$tmp/bin/sysctl"; export PATH="$tmp/bin:$PATH"
echo 34359738368 > "$FAKE/memsize"
# A token anything could leak from: the environment is where one would be.
export CLAUDE_CODE_OAUTH_TOKEN="$token" AI_GATEWAY_API_KEY="$token"

# --- Helpers ----------------------------------------------------------------
ok() { echo "ok   $1"; }
bad() { echo "FAIL $1"; fails=$((fails + 1)); }
is() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1: got '$2', wanted '$3'"; fi; }
has() { case "$2" in *"$3"*) ok "$1" ;; *) bad "$1: no '$3' in: $2" ;; esac; }
run() { # words...: box in the repo; $out, $rc
  out="$(cd "$repo" && "$box" "$@" 2>&1 </dev/null)"; rc=$?
  printf '%s\n' "$out" >> "$tmp/all-output"
}
fresh() { # a repo with two commits, an uncommitted edit and an ignored file; no boxes
  rm -rf "$FAKE/vm" "$HOME/.local" "$tmp/repo"; : > "$FAKE/calls"; : > "$FAKE/agent"; : > "$FAKE/fail"
  repo="$tmp/repo"; git init -q "$repo"
  echo one > "$repo/a.txt"; echo .env > "$repo/.gitignore"; git -C "$repo" add .; git -C "$repo" commit -qm one
  echo two >> "$repo/a.txt"; git -C "$repo" commit -qam two
  echo edited >> "$repo/a.txt"; echo SECRET=1 > "$repo/.env"
}
snapshot() { # everything in the repo a box could change
  git -C "$repo" for-each-ref; git -C "$repo" status --porcelain; git -C "$repo" symbolic-ref HEAD
  (cd "$repo" && find . -path ./.git -prune -o -type f -exec shasum {} +; find .git/hooks .git/config -type f -exec shasum {} +)
}
objects() { git -C "$repo" cat-file --batch-all-objects --batch-check | sort; }
new_box() { run "$@"; id="$(ls "$HOME/.local/state/box" | head -1)"; g="$FAKE/vm/box-$id/root"; w="$g/work/repo"; }
work() { echo "$1" > "$w/$1.txt"; git -C "$w" add .; git -C "$w" commit -qm "$1"; } # a commit in the box
talk() { mkdir -p "$g/home/node/.claude/projects/-work-repo"; echo '{"said":"hi"}' > "$g/home/node/.claude/projects/-work-repo/$id.jsonl"; }
vm() { [ -d "$FAKE/vm/box-$id" ] && echo kept || echo gone; }
arg_after() { # flag: the word after it in the `run` call
  grep '^<run>' "$FAKE/calls" | sed "s/.*<$1><\([^>]*\)>.*/\1/"
}

keeps() { # name: rm must fail and leave the VM
  run rm "$id"; is "$1" "$rc $(vm)" "1 kept"
  is "  and never asks msb to delete" "$(grep -c '^<rm>' "$FAKE/calls")" 0
}

case "$group" in
in) # --- Code in
fresh; before="$(snapshot)"; objs="$(objects)"; new_box claude "fix it"
is "box claude works" "$rc" 0
has "says that uncommitted changes stay behind" "$out" "uncommitted"
is "the box has the committed file only" "$(cat "$w/a.txt")" "$(printf 'one\ntwo')"
is "and no ignored file" "$(ls "$w/.env" 2>/dev/null)" ""
is "its own branch" "$(git -C "$w" symbolic-ref --short HEAD)" "box/$id"
is "full history" "$(git -C "$w" rev-list --count HEAD)" 2
is "origin/main to diff against" "$(git -C "$w" rev-parse origin/main)" "$(git -C "$repo" rev-parse main)"
is "commits carry his name" "$(git -C "$w" config user.name) $(git -C "$w" config user.email)" "Test Person test@example.invalid"
is "no bundle left inside" "$(ls "$g/in.bundle" 2>/dev/null)" ""
if git -C "$w" fetch -q 2>/dev/null || git -C "$w" push -q origin HEAD 2>/dev/null; then bad "push and fetch fail"; else ok "push and fetch fail"; fi
has "the agent has full rights and the box's id" "$(cat "$FAKE/agent")" "claude --dangerously-skip-permissions --session-id $id fix it"
for words in "claude fix the bug" "pi fix it" "--resume $id go on"; do
  : > "$FAKE/calls"; run $words
  is "an unquoted message is refused, before anything starts: $words" "$rc $(grep -cE '^<(run|start|exec)>' "$FAKE/calls")" "1 0"
done
fresh; new_box claude "fix it" --model opus
has "an option after the message passes through" "$(cat "$FAKE/agent")" "--session-id $id fix it --model opus"
fresh; new_box claude --model opus "fix it"
has "and before it" "$(cat "$FAKE/agent")" "--session-id $id --model opus fix it"
is "the network list is exact" "$(arg_after --net-rule)" "allow@api.anthropic.com:tcp:443,allow@registry.npmjs.org:tcp:443"
is "all else is refused" "$(arg_after --net-default)" deny
has "4 GB" "$(grep '^<run>' "$FAKE/calls")" "<-m><4G>"
is "no folder, port or socket shared" "$(grep -cE '<(-v|--volume|--mount-[a-z]*|-p|--port|--vsock|--trust-host-cas|--net)>' "$FAKE/calls")" 0
is "the login is named, not given" "$(tr -s ' \n' ' ' < "$FAKE/secret-conf")" "CLAUDE_CODE_OAUTH_TOKEN: value: store: box/claude allow: [api.anthropic.com] substitution: headers: true header_fields: [authorization] "
;;
out) # --- Code out
fresh; before="$(snapshot)"; objs="$(objects)"; new_box claude; talk; work new
is "nothing in the repo before pull" "$(snapshot)$(objects)" "$before$objs"
files() { snapshot | grep -v "refs/heads/box/"; }
run pull "$id"; is "box pull works" "$rc" 0
is "pull makes the branch" "$(git -C "$repo" rev-parse "box/$id")" "$(git -C "$w" rev-parse HEAD)"
is "pull changes no checked-out file, other branch, hook or config" "$(files)" "$before"
work newer; run pull "${id%%-*}"
is "pull again, by the start of the id" "$(git -C "$repo" rev-parse "box/$id")" "$(git -C "$w" rev-parse HEAD)"
git -C "$w" commit -q --amend -m rewritten; old="$(git -C "$repo" rev-parse "box/$id")"; run pull "$id"
is "rewritten history doesn't replace the branch" "$rc $(git -C "$repo" rev-parse "box/$id")" "1 $old"
fresh; new_box claude; run pull "$id"
is "nothing to pull is said, not an error" "$rc $(git -C "$repo" branch --list 'box/*')" "0 "
;;
back) # --- Coming back
fresh; new_box claude
seq="$(printf '%s' "$out" | tr -d '\r' | grep -a -o '7577;[^\\]*' | head -1)"
argv="$(printf '%s' "$seq" | sed 's/.*argv=\([^:]*\).*/\1/')"
is "Rex is told box --resume <id>" "$(IFS=,; for a in $argv; do printf '%s' "$a" | base64 -D; printf ' '; done)" "$box --resume $id "
is "a finished agent's VM is stopped, and kept" "$(cat "$FAKE/vm/box-$id/state")" Stopped
talk; : > "$FAKE/agent"; run --resume "$id" "go on"
is "resume starts it again, in its conversation" "$rc $(cat "$FAKE/agent")" "0 claude --dangerously-skip-permissions --resume $id go on"
run --resume 11111111-1111-1111-1111-111111111111; is "an unknown id is refused" "$rc" 1
run ls; has "ls shows it" "$out" "$id"
# What msb logs of refusals (0.8.7's own lines): a faked name keeps its address.
cat > "$FAKE/log" <<'LOG'
2026-12-31T13:35:04.082140Z DEBUG microsandbox_network::engine::dns::forwarder: DNS query denied by network policy domain=example.com
2026-12-31T13:35:04.082214Z DEBUG microsandbox_network::engine::dns::forwarder: DNS query denied by network policy domain=example.com
2026-12-31T13:35:05.000000Z DEBUG microsandbox_network::engine::tls::proxy: TLS egress denied by domain policy sni=registry.npmjs.org dst=192.0.2.7:443
LOG
mkdir -p "$HOME/.microsandbox"; ln -s "$FAKE/vm" "$HOME/.microsandbox/sandboxes"; run --resume "$id"
has "refusals are listed, a faked name with its address" "$out" "refused: example.com, registry.npmjs.org at 192.0.2.7:443 ("
has "and it says what isn't listed" "$out" "mostly not listed"
# A pull can change box while one is open: here, while its agent runs.
cp -R "$root/.bin" "$tmp/bin2"; echo "$tmp/bin2/box" > "$FAKE/edit"; box="$tmp/bin2/box"; run --resume "$id"
is "box can be changed while it is open" "$rc $(printf '%s\n' "$out" | grep -c -e EOF -e syntax -e 'not found')" "0 0"
;;
limits) # --- pi, memory, one at a time
fresh; new_box pi --memory 8G hello
is "pi's network list is exact" "$(arg_after --net-rule)" "allow@ai-gateway.vercel.sh:tcp:443,allow@registry.npmjs.org:tcp:443"
has "--memory" "$(grep '^<run>' "$FAKE/calls")" "<-m><8G>"
is "pi keeps the box's id" "$(cat "$FAKE/agent")" "pi --approve --session-id $id hello"
fresh; echo 17179869184 > "$FAKE/memsize"; new_box claude; echo Running > "$FAKE/vm/box-$id/state"
run claude; is "one at a time on a 16 GB Mac" "$rc $(grep -c '^<run>' "$FAKE/calls")" "1 1"
has "and it names the one running" "$out" "$id"
echo 34359738368 > "$FAKE/memsize"; run claude; is "more on a bigger one" "$rc" 0
;;
rm) # --- rm, when all is saved
fresh; new_box claude; talk; work kept; tip="$(git -C "$w" rev-parse HEAD)"; before="$(snapshot)$(objects)"
run rm "$id"; is "rm deletes a saved box" "$rc $(vm)" "0 gone"
is "rm puts nothing in the repo" "$(snapshot)$(objects)" "$before"
is "the commits are in the bundle" "$(git bundle list-heads "$HOME/.local/state/box/$id/commits.bundle" "refs/heads/box/$id" | cut -d' ' -f1)" "$tip"
has "the conversation is saved" "$(tar -tzf "$HOME/.local/state/box/$id/conversation.tgz")" "$id.jsonl"
run ls; case "$out" in *"$id"*) bad "ls leaves out a deleted box" ;; *) ok "ls leaves out a deleted box" ;; esac
fresh; new_box claude; talk; work x; git -C "$w" checkout -q --detach; work loose; tip="$(git -C "$w" rev-parse HEAD)"; run rm "$id"
is "a detached commit is saved too" "$rc $(git bundle list-heads "$HOME/.local/state/box/$id/commits.bundle" HEAD | cut -d' ' -f1)" "0 $tip"
fresh; new_box claude; run rm "$id"; is "a box never talked to can go" "$rc $(vm)" "0 gone"
;;
keeps-work) # --- rm, with work that isn't committed
fresh; new_box claude; talk; work x; echo more >> "$w/a.txt"; keeps "rm keeps it: an edited file"
fresh; new_box claude; talk; work x; echo new > "$w/untracked"; keeps "rm keeps it: an untracked file"
fresh; new_box claude; talk; work x; echo more >> "$w/a.txt"; git -C "$w" stash -q; keeps "rm keeps it: a stash"
;;
keeps-saves) # --- rm, when a save or a check fails
fresh; new_box claude; talk; work x; touch "$FAKE/hold"; (run --resume "$id") & held=$!
for i in $(seq 1 50); do pgrep -f " exec -t .* box-$id -- " >/dev/null && break; sleep 0.1; done
keeps "rm keeps it: an agent is still in it"; rm -f "$FAKE/hold"; wait $held
run rm "$id"; is "  and lets it go once that has ended" "$rc $(vm)" "0 gone"
fresh; new_box claude; talk; work x; echo "bundle create" > "$FAKE/fail"; keeps "rm keeps it: the bundle fails"
fresh; new_box claude; talk; work x; echo "tar " > "$FAKE/fail"; keeps "rm keeps it: saving the conversation fails"
fresh; new_box claude; talk; work x; echo "status --porcelain" > "$FAKE/fail"; keeps "rm keeps it: it can't tell what is uncommitted"
fresh; new_box claude; talk; work x; echo "start" > "$FAKE/fail"; keeps "rm keeps it: it won't start"
fresh; new_box claude; talk; work x; rm -rf "$HOME/.local/state/box/$id/commits.bundle"; mkdir -p "$HOME/.local/state/box/$id/commits.bundle/x"; keeps "rm keeps it: the bundle can't be written"
;;
esac

# --- The token --------------------------------------------------------------
cat "$FAKE"/calls "$FAKE/secret-conf" "$tmp/all-output" > "$tmp/seen"; find "$HOME/.local/state/box" -type f -exec cat {} + >> "$tmp/seen"
is "$group: no token in any argument, output or saved file" "$(grep -ac -e "$token" -e "$OSC7577_TOKEN" "$tmp/seen")" 0
is "box never reads the keychain" "$(cat "$box" "$root"/.bin/lib/box-*.sh | grep -cE 'security (find|dump)|secret (get|show)')" 0

[ $fails = 0 ] || { echo "$group: $fails failed"; exit 1; }
