# Sourced by ~/.bin/box: every call to microsandbox (msb) is here, so that another
# VM tool could take its place. `vm` is a VM's name; commands run in it as `node`.
#
# msb is pinned (install.sh). Its keychain entries can be read by that exact build
# only: after a new msb, each login has to be stored again.
MSB="${BOX_MSB:-$HOME/.microsandbox/bin/msb}"

vm_ready() { [ -x "$MSB" ] || die "no msb at $MSB: run ~/.dotfiles/install.sh"; }

# Prints the state of every VM, "name state" a line, the state in lower case.
vm_list() { "$MSB" ls --format json | jq -r '.[] | "\(.name) \(.status | ascii_downcase)"'; }

# Prints running, stopped, … or none. Fails when msb can't say.
vm_state() { # vm
  local all; all="$(vm_list)" || return 1
  printf '%s\n' "$all" | awk -v n="$1" '$1 == n { s = $2 } END { print s ? s : "none" }'
}

# The one definition of what a box may reach and which login it gets. The login is
# a name in msb's keychain store: msb swaps it in on the Mac, only on the way to
# that address and only in those headers. Inside there is a placeholder.
vm_create() { # vm image memory address variable login headers file-to-copy path-inside
  local conf rc=0; conf="$(mktemp "${TMPDIR:-/tmp}/box-login.XXXXXX")"
  printf '%s:\n  value:\n    store: %s\n  allow: [%s]\n  substitution:\n    headers: true\n    header_fields: [%s]\n' \
    "$5" "$6" "$4" "$7" > "$conf"
  # Port and interception both matter: without them a refused address looks open.
  # The debug log is the only place 0.8.7 writes what it refused (vm_blocked).
  "$MSB" run -q -d -n "$1" --from-snapshot "$2" -c 4 -m "$3" --root-disk 20G \
    --net-default deny --net-rule "allow@$4:tcp:443,allow@registry.npmjs.org:tcp:443" --tls-intercept \
    --secret-conf "$conf" --log-level debug --copy-file "$8:$9" -- sleep infinity >/dev/null || rc=$?
  rm -f "$conf"; return $rc
}

vm_start() { "$MSB" start -q "$1" >/dev/null; }
vm_stop() { "$MSB" stop -q "$1" >/dev/null; }
vm_delete() { "$MSB" rm -q "$1" >/dev/null; }

vm_run() { # vm words...: run it, with its output here
  local vm="$1"; shift
  "$MSB" exec --no-tty --no-stdin -u node -e HOME=/home/node "$vm" -- "$@"
}
vm_terminal() { # vm folder words...: run it in this terminal
  local vm="$1" dir="$2"; shift 2
  "$MSB" exec -t -u node -w "$dir" -e HOME=/home/node -e COLORTERM=truecolor "$vm" -- "$@"
}

# Whether an agent is in it, in some terminal of this Mac: 0 yes, 1 no, else unknown.
vm_attached() { pgrep -f " exec -t .* $1 -- " >/dev/null; }

# What it was refused, one a line: a site's name, or "name at address:port" when it
# went to an address itself, where the name is only what it claimed. 0.8.7 logs no
# other port of a bare address (the mini's 22, say). When a release has
# `--record-events network` and `msb events`, use those here.
vm_blocked() { # vm
  cat "${MSB_HOME:-$HOME/.microsandbox}/sandboxes/$1/logs"/runtime.log* 2>/dev/null |
    sed -nE 's/.*DNS query denied.* domain=([^ ]+).*/\1/p; s/.*TLS egress denied.* sni=([^ ]+) dst=([^ ]+).*/\1 at \2/p' | sort -u
}

vm_image_exists() { "$MSB" snap ls "$1" >/dev/null 2>&1; }

# Makes the image: a VM from Node's own, the recipe run in it, a snapshot of that.
vm_image_build() { # image recipe
  local vm="$1-build" rc=0
  "$MSB" run -q -d -n "$vm" --replace -c 4 -m 4G "$BOX_BASE_IMAGE" --copy-file "$2:/recipe.sh" -- sleep 3600 >/dev/null || return 1
  { "$MSB" exec --no-tty --no-stdin "$vm" -- bash /recipe.sh && "$MSB" stop -q "$vm" >/dev/null &&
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
