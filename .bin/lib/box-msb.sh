# Sourced by ~/.bin/box and ~/.bin/mcp-gateway, which set `lib`: every call to microsandbox
# (msb) is here and in box-reach.sh, so that another VM tool could take its place. `vm` is a VM's name; commands run in it as `node`.
#
# msb is pinned (install.sh). Its keychain entries can be read by that exact build
# only: after a new msb, each login has to be stored again.
MSB="${BOX_MSB:-$HOME/.microsandbox/bin/msb}"

VM_MAC=host.microsandbox.internal # this Mac's name in a VM

# What a VM may reach, and which logins it gets: vm_create and vm_serve.
# shellcheck source=box-reach.sh
. "$lib/box-reach.sh"

vm_ready() { [ -x "$MSB" ] || die "no msb at $MSB: run ~/.dotfiles/install.sh"; }

# Prints the state of every VM, "name state" a line, the state in lower case.
vm_list() { "$MSB" ls --format json | jq -r '.[] | "\(.name) \(.status | ascii_downcase)"'; }

# Prints running, stopped, … or none. Fails when msb can't say.
vm_state() { # vm
  local all; all="$(vm_list)" || return 1
  printf '%s\n' "$all" | awk -v n="$1" '$1 == n { s = $2 } END { print s ? s : "none" }'
}

vm_image_pull() { "$MSB" pull -q ${2:+--ca-certs "$2"} "$1" >/dev/null; } # image root

vm_login_store() { "$MSB" secret set --value-stdin "$1" >/dev/null; } # name; the login on stdin
# How to store a login, for a message.
vm_login_how() { printf '%s secret set %s' "$MSB" "$1"; }

vm_start() { "$MSB" start -q "$1" >/dev/null; }
vm_stop() { "$MSB" stop -q "$1" >/dev/null; }
vm_kill() { "$MSB" rm -q -f "$1" >/dev/null; } # stops and deletes it, whatever runs in it
vm_delete() { "$MSB" rm -q "$1" >/dev/null; }

vm_run() { # vm words...: run it, with its output here
  local vm="$1"; shift
  "$MSB" exec --no-tty --no-stdin -u node -e HOME=/home/node "$vm" -- "$@"
}
# Puts the socket vm_create was given at /run/box.sock inside, and its browser's at
# /run/browser.sock. After each start: msb doesn't run it again. As root, so that the agent
# can't put another in its place. -t: how long an answer may take once the asker has ended
# its side; by itself socat gives it 0.5 s. The browser's takes many connections at once.
vm_socket() { vm_listen "$1" /run/box.sock 5000; } # vm
vm_browser() { vm_listen "$1" /run/browser.sock 5001; } # vm
vm_listen() { # vm path port
  "$MSB" exec -q -d "$1" -- socat -t 600 "UNIX-LISTEN:$2,fork,unlink-early,mode=666,backlog=128" "VSOCK-CONNECT:2:$3" >/dev/null &&
    vm_run "$1" sh -c "for i in \$(seq 50); do [ ! -S $2 ] || exit 0; sleep 0.1; done; exit 1"
}
# Puts files of the Mac in a folder of the VM, as root's, for all to read and run.
vm_put() { # vm folder files...
  local vm="$1" dir="$2" f; shift 2
  "$MSB" exec --no-tty --no-stdin "$vm" -- mkdir -p "$dir" || return 1
  for f in "$@"; do "$MSB" cp -q "$f" "$vm:$dir/${f##*/}" >/dev/null || return 1; done
  "$MSB" exec --no-tty --no-stdin "$vm" -- chmod -R a+rX,go-w "$dir"
}
vm_command() { "$MSB" exec --no-tty --no-stdin "$1" -- sh -c 'chmod 755 "$1"; ln -sfn "$1" "/usr/local/bin/$2"' sh "$2" "$3"; } # vm path name
vm_drop_file() { "$MSB" exec --no-tty --no-stdin "$1" -- rm -f "$2"; } # vm path: as root, whose file it is
vm_terminal() { # vm folder words...: run it in this terminal
  local vm="$1" dir="$2"; shift 2
  "$MSB" exec -t -u node -w "$dir" -e HOME=/home/node -e COLORTERM=truecolor "$vm" -- "$@"
}

# Whether an agent is in it, in some terminal of this Mac: 0 yes, 1 no, else unknown.
# The [t] keeps it from finding another such look.
vm_attached() { pgrep -f " exec -[t] .* $1 -- " >/dev/null; }

# What it was refused, one a line: a site's name, or "name at address:port" when it
# went to an address itself, where the name is only what it claimed. 0.8.7 logs no
# other port of a bare address (the mini's 22, say). When a release has
# `--record-events network` and `msb events`, use those here.
vm_blocked() { # vm
  cat "${MSB_HOME:-$HOME/.microsandbox}/sandboxes/$1/logs"/runtime.log* 2>/dev/null |
    sed -nE 's/.*DNS query denied.* domain=([^ ]+).*/\1/p; s/.*TLS egress denied.* sni=([^ ]+) dst=([^ ]+).*/\1 at \2/p' | sort -u
}

vm_image_exists() { "$MSB" snap ls "$1" >/dev/null 2>&1; }

# Makes an image: a VM from Node's own, or from another image of ours, the recipe run in it,
# a snapshot of that.
# With a root certificate (vm_create's), msb is in between here too, so that npm in the
# VM needs to know of msb only.
vm_image_build() { # image recipe root from
  local vm="$1-build" rc=0
  [ -z "$3" ] || [ -n "${4:-}" ] || "$MSB" pull -q --ca-certs "$3" "$BOX_BASE_IMAGE" >/dev/null || return 1
  if [ -n "${4:-}" ]; then set -- "$1" "$2" "$3" --from-snapshot "$4" --root-disk 8G; else set -- "$1" "$2" "$3" "$BOX_BASE_IMAGE"; fi
  "$MSB" run -q -d -n "$vm" --replace -c 4 -m 4G ${3:+--tls-intercept --tls-upstream-ca-cert "$3"} "${@:4}" --copy-file "$2:/${2##*/}" -- sleep 3600 >/dev/null || return 1
  { "$MSB" exec --no-tty --no-stdin "$vm" -- bash "/${2##*/}" && "$MSB" stop -q "$vm" >/dev/null &&
    "$MSB" snap create -q "$1" --sandbox "$vm" --name ready >/dev/null; } || rc=1
  "$MSB" stop -q "$vm" >/dev/null 2>&1; "$MSB" rm -q "$vm" >/dev/null 2>&1
  return $rc
}

# Removes the images whose names start so, but this one. A VM made
# from one still starts without it.
vm_images_drop() { # start image-to-keep
  local n
  "$MSB" snap ls --format json | jq -r '.[].name' | while read -r n; do
    case "$n" in "$2") ;; "$1"*) "$MSB" snap rm -q --all "$n" >/dev/null 2>&1 </dev/null || true ;; esac
  done
}
