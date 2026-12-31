# Sourced by ~/.bin/box: every call to microsandbox (msb) is here, so that another
# VM tool could take its place. `vm` is a VM's name; commands run in it as `node`.
#
# msb is pinned (install.sh). Its keychain entries can be read by that exact build
# only: after a new msb, each login has to be stored again.
MSB="${BOX_MSB:-$HOME/.microsandbox/bin/msb}"

VM_MAC=host.microsandbox.internal # this Mac's name in a VM

vm_ready() { [ -x "$MSB" ] || die "no msb at $MSB: run ~/.dotfiles/install.sh"; }

# Prints the state of every VM, "name state" a line, the state in lower case.
vm_list() { "$MSB" ls --format json | jq -r '.[] | "\(.name) \(.status | ascii_downcase)"'; }

# Prints running, stopped, … or none. Fails when msb can't say.
vm_state() { # vm
  local all; all="$(vm_list)" || return 1
  printf '%s\n' "$all" | awk -v n="$1" '$1 == n { s = $2 } END { print s ? s : "none" }'
}

# The one definition of what a box may reach and which logins it gets. A login is
# a name in msb's keychain store: msb swaps it in on the Mac, only on the way to
# that host and only in those headers. Inside there is a placeholder.
#   sites:  "host:port" a line, with " private" after one that may be on a private address
#   logins: "variable name-in-the-store host headers" a line
#   root:   a certificate file to believe besides the Mac's own, or empty
#   socket: a Unix socket on the Mac that it may use (vm_socket), or empty
#   environment: a NAME=value for all that runs in it, or empty
#   browser: the one of its browser's gate (vm_browser), or empty
# The root is for msb's own way out: inside, every certificate is msb's, so the VM needs
# none of the Mac's (--trust-host-cas).
vm_create() { # vm image memory sites logins file-to-copy path-inside root socket environment browser
  local conf rules ports="" p rc=0; conf="$(mktemp "${TMPDIR:-/tmp}/box-login.XXXXXX")"
  vm_logins "$5" > "$conf"
  rules="$(printf '%s\n' "$4" | vm_rules)"
  # msb looks inside port 443 only, unless told of others.
  for p in $(printf '%s\n' "$4" | grep -v "^$VM_MAC:" | awk '{ sub(/.*:/, "", $1) } $1 != 443 && !seen[$1]++ { print $1 }'); do
    ports="${ports:---tls-intercept-port 443} --tls-intercept-port $p"
  done
  case "$rules" in *deny@*) ports="$ports --no-dns-rebind-protection" ;; esac
  # Port and interception both matter: without them a refused address looks open.
  # The debug log is the only place 0.8.7 writes what it refused (vm_blocked).
  # In a process group of its own, so that a Ctrl-C or a closed tab doesn't reach it: cut
  # short while it copies the image, msb leaves a half-made VM of another name
  # (archive-stage-…). Who is interrupted waits for vm_creating, and deletes after that.
  set -m
  # shellcheck disable=SC2086
  "$MSB" run -q -d -n "$1" --from-snapshot "$2" -c 4 -m "$3" --root-disk 20G \
    --net-default deny --net-rule "$rules" --tls-intercept $ports ${8:+--tls-upstream-ca-cert "$8"} ${9:+--vsock "$9:5000"} ${10:+-e "${10}"} ${11:+--vsock "${11}:5001"} \
    --secret-conf "$conf" --log-level debug --copy-file "$6:$7" -- sleep infinity >/dev/null </dev/null &
  vm_creating=$!
  set +m
  wait "$vm_creating" || rc=$?
  vm_creating=""
  rm -f "$conf"; return $rc
}

# By itself msb gives no private address for any name, and can only be told to for all
# of them. The first rule that fits counts, so: the private sites that are allowed, then
# no private address, then the rest. (Its `private` leaves out 100.64.0.0/10, which is
# Tailscale's; `host` can't be in the list, as that stops DNS.)
# A port of this Mac is allowed as `host`: by its name msb refuses it.
vm_rules() { # sites on stdin
  awk -v mac="$VM_MAC:" '{ rule = "allow@" $1; sub(/:[0-9]+$/, ":tcp&", rule) }
    index($1, mac) == 1 { sub(/@.*:tcp/, "@host:tcp", rule); own = own rule ","; next }
    $2 == "private" { first = first rule ","; next } { rest = rest "," rule }
    END { print own first (first ? "deny@private,deny@100.64.0.0/10,deny@link-local,deny@loopback,deny@meta" : "") (first ? rest : substr(rest, 2)) }'
}

# msb's description of logins (vm_create's), each as a name in its store.
vm_logins() { # logins
  [ -n "$1" ] || echo '{}' # an empty file is an error to msb
  printf '%s\n' "$1" | while read -r variable login host headers; do
    [ -n "$variable" ] || continue
    printf '%s:\n  value:\n    store: %s\n  allow: [%s]\n  substitution:\n    headers: true\n    header_fields: [%s]\n' \
      "$variable" "$login" "$host" "$headers"
    # Plain http, which is right to this Mac itself only: it never leaves it.
    [ "$host" != "$VM_MAC" ] || printf '  require_tls_identity: false\n'
  done
}

# Runs one program in a VM of its own, until it ends, with its output here: for
# mcp-gateway. It reaches the sites and nothing else, and is reached at one port of this
# Mac, by this Mac only. Incoming has to be allowed apart: --net-default denies it too.
vm_serve() { # vm image sites logins port root program its-config
  local conf rules rc=0; conf="$(mktemp "${TMPDIR:-/tmp}/box-login.XXXXXX")"
  vm_logins "$4" > "$conf"; rules="$(printf '%s\n' "$3" | sort -u | vm_rules)"
  # shellcheck disable=SC2046
  "$MSB" run -q --stream -n "$1" --replace -c 1 -m 256M --net-default-egress deny --net-default-ingress allow --net-rule "$rules" \
    --tls-intercept $(printf '%s\n' "$3" | sed 's/.*://' | sort -u | sed 's/^/--tls-intercept-port /') ${6:+--tls-upstream-ca-cert "$6"} \
    --secret-conf "$conf" -p "127.0.0.1:$5:$5" --mount-file "$7:/program:ro" --mount-file "$8:/config.json:ro" \
    "$2" -- /program -f /config.json || rc=$?
  rm -f "$conf"; return $rc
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
