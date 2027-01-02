# Sourced by box (and mcp-gateway, where there is one), which set `lib`: every call to microsandbox
# (msb) is here and in box-reach.sh, so that another VM tool could take its place. `vm` is a VM's name; commands run in it as `node`.
#
# msb is pinned, with its checksum, as it is beta. Its keychain entries can be read by that
# exact build only: after a new msb, each login has to be stored again. Its own installer isn't
# used: it takes the newest and edits .zshrc.
MSB_VERSION=0.8.7
MSB_SHA256=1956b5435c507b37953a03042d4ef9b82a9874a7016432a893552cd927f8a37f
# MSB_HOME is msb's own variable: its VMs and images are in there, and msb itself. Its logins
# aren't: they are in the keychain, one for all such folders, unless MSB_SECRET_STORE=file.
msb_home="${MSB_HOME:-$HOME/.microsandbox}"
MSB="${BOX_MSB:-$msb_home/bin/msb}"

VM_MAC=host.microsandbox.internal # this Mac's name in a VM

# What a VM may reach, and which logins it gets: vm_create and vm_serve.
# shellcheck source=box-reach.sh
. "$lib/box-reach.sh"

vm_ready() { [ -x "$MSB" ] || die "no msb at $MSB: run box setup"; }

# Puts the pinned msb in its folder, unless it is there. A new file each time, not written
# over the old one, which a VM may be running from.
vm_install() {
  local was tmp rc=0
  [ -z "${BOX_MSB:-}" ] || return 0 # one of the caller's own
  was="$("$MSB" --version 2>/dev/null)" || was=""
  [ "$was" != "msb $MSB_VERSION" ] || { say "microsandbox $MSB_VERSION is there"; return 0; }
  say "installing microsandbox $MSB_VERSION in $msb_home"
  tmp="$(mktemp -d "${TMPDIR:-/tmp}/box-msb.XXXXXX")" || return 1
  { curl -fsSL -o "$tmp/msb.tar.gz" "https://github.com/superradcompany/microsandbox/releases/download/v$MSB_VERSION/microsandbox-darwin-aarch64.tar.gz" &&
    { echo "$MSB_SHA256  $tmp/msb.tar.gz" | shasum -a 256 -c - >/dev/null 2>&1 || { say "the download isn't the one that is pinned, so it isn't used"; false; }; } &&
    tar -xzf "$tmp/msb.tar.gz" -C "$tmp" &&
    (umask 077; mkdir -p "$msb_home/bin" "$msb_home/lib") &&
    install -m 755 "$tmp"/libkrunfw.*.dylib "$msb_home/lib/" &&
    (cd "$tmp" && ln -sfn libkrunfw.*.dylib "$msb_home/lib/libkrunfw.dylib") &&
    install -m 755 "$tmp/msb" "$msb_home/bin/msb"; } || rc=1
  rm -rf "$tmp"
  [ $rc = 0 ] || return 1
  [ -z "$was" ] || say "it was $was, whose logins this one can't read: store each again (box login)"
}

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
# Whether there is a login of this name: 0 yes, 1 no, else unknown. It asks the keychain for
# the entry and never for what is in it (no -w, no -g), so macOS has nothing to ask either.
vm_login_stored() { # name
  local how mode dir rc=0
  how="$("$MSB" secret status --format json 2>/dev/null)" || return 2
  mode="$(jq -r .mode <<< "$how")" || return 2
  case "$mode" in
    keyring) security find-generic-password -s dev.microsandbox.secret -a "$1" >/dev/null 2>&1 || rc=$?
      case $rc in 0) ;; 44) return 1 ;; *) return 2 ;; esac ;; # 44: no such entry
    file) dir="$(jq -r .file_dir <<< "$how")"; [ -f "$dir/user/$(printf %s "$1" | shasum -a 256 | cut -d' ' -f1)" ] ;;
    *) return 2 ;;
  esac
}

# 9>&-: what goes on running after this must not hold the box's lock (box: lock). Here, on msb
# itself, and not on a call of vm_start: for a function, macOS's bash 3.2 keeps a copy of 9 as
# 10, which msb would then have. vm_create has the same.
vm_start() { "$MSB" start -q "$1" >/dev/null 9>&-; }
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
# Puts the one port of this Mac that vm_create was told of on the VM's own loopback, by the same
# number: fx takes plain http to nothing else. After each start, and as root, as vm_socket. Not
# socat: msb puts a login in only where the request names this Mac as its host, and a program
# that asks its loopback names that. An answer that the asker no longer wants is cut at once.
vm_port() { # vm port
  # shellcheck disable=SC2016
  "$MSB" exec -q -d "$1" -- node -e 'const http = require("http"), { pipeline } = require("stream"), [, port, mac] = process.argv
    http.createServer((q, a) => {
      const up = http.request({ host: mac, port, path: q.url, method: q.method, headers: { ...q.headers, host: `${mac}:${port}` }, agent: false },
        (r) => { a.writeHead(r.statusCode, r.headers).flushHeaders(); pipeline(r, a, () => {}) })
      up.on("error", () => (a.headersSent ? a.destroy() : a.writeHead(502).end(`box: nothing answers at port ${port} of the Mac`)))
      a.on("close", () => up.destroy())
      q.pipe(up)
    }).listen(port, "127.0.0.1")' "$2" "$VM_MAC" >/dev/null &&
    vm_run "$1" bash -c 'for i in $(seq 50); do ! (exec 3<>"/dev/tcp/127.0.0.1/$1") 2>/dev/null || exit 0; sleep 0.1; done; exit 1' bash "$2"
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
# Git takes whose commits they are from its environment before all else but --author: fx's model
# once wrote `git -c user.name=fx commit`, which the clone's own settings don't hold against.
vm_terminal() { # vm folder name email words...: run it in this terminal; no name: git's settings
  local vm="$1" dir="$2" name="$3" email="$4"; shift 4
  "$MSB" exec -t -u node -w "$dir" -e HOME=/home/node -e COLORTERM=truecolor \
    ${name:+-e "GIT_AUTHOR_NAME=$name" -e "GIT_AUTHOR_EMAIL=$email" -e "GIT_COMMITTER_NAME=$name" -e "GIT_COMMITTER_EMAIL=$email"} "$vm" -- "$@"
}

# Whether an agent is in it, in some terminal of this Mac: 0 yes, 1 no, else unknown.
# The [t] keeps it from finding another such look.
vm_attached() { pgrep -f " exec -[t] .* $1 -- " >/dev/null; }

# What it was refused, one a line: a site's name, or "name at address:port" when it
# went to an address itself, where the name is only what it claimed. 0.8.7 logs no
# other port of a bare address (another machine's 22, say). When a release has
# `--record-events network` and `msb events`, use those here.
vm_blocked() { # vm
  cat "$msb_home/sandboxes/$1/logs"/runtime.log* 2>/dev/null |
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
