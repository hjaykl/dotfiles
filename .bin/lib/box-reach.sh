# Sourced by box-msb.sh: how a VM is started, and with that what it may reach and which
# logins it gets. Which sites and logins those are for a box: box-settings.sh.
# A change here waits for the owner's own approval (.board/his-paths), so only that is here.

# The one definition of what a box may reach and which logins it gets. A login is
# a name in msb's keychain store: msb swaps it in on the Mac, only on the way to
# that host and only in those headers. Inside there is a placeholder.
#   sites:  "host:port" a line, with " private" after one that may be on a private address
#   logins: "variable name-in-the-store host headers" a line
#   root:   a certificate file to believe besides the Mac's own, or empty
#   socket: a Unix socket on the Mac that it may use (vm_socket), or empty
#   environment: a NAME=value for all that runs in it, or empty
#   browser: the one of its browser's gate (vm_browser), or empty
#   cores: how many it has
# The root is for msb's own way out: inside, every certificate is msb's, so the VM needs
# none of the Mac's (--trust-host-cas).
vm_create() { # vm image memory sites logins file-to-copy path-inside root socket environment browser cores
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
  "$MSB" run -q -d -n "$1" --from-snapshot "$2" -c "${12}" -m "$3" --root-disk 20G \
    --net-default deny --net-rule "$rules" --tls-intercept $ports ${8:+--tls-upstream-ca-cert "$8"} ${9:+--vsock "$9:5000"} ${10:+-e "${10}"} ${11:+--vsock "${11}:5001"} \
    --secret-conf "$conf" --log-level debug --copy-file "$6:$7" -- sleep infinity >/dev/null </dev/null 9>&- &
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
