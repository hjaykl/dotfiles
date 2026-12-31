# Sourced by ~/.bin/mcp-gateway: what turns the list of servers and roles into the rules
# agentgateway goes by, who has a key, and which sites and logins the gateway gets.
# A change here waits for Jacob's own approval (.board/his-paths), so only that is here.

# The list with this machine's own over it, checked; or says what is wrong with it.
list() {
  local own="$conf/local.json"; [ -e "$own" ] || own=/dev/null
  [ -f "$conf/servers.json" ] || die "no list at $conf/servers.json"
  jq -s '
    def wrong($why): "mcp-gateway: \($why)\n" | halt_error(1);
    def only($where; $names): if type != "object" then wrong("\($where) has to be { … }") else . end
      | (keys_unsorted - $names) as $odd | if $odd != [] then wrong("\($where) has no setting \"\($odd[0])\"") else . end;
    def like($where; $re): if type == "string" and test("\\A(" + $re + ")\\z") then . else wrong("\($where) is missing or not usable: \(tojson)") end;
    def name($what): like($what; "[a-z][a-z0-9-]*");
    def tool($where): like($where; "[A-Za-z0-9_.-]+");
    (if .[0] | has("gateway") or has("near") then wrong("gateway and near belong in local.json") else . end)
    | .[0] * (.[1] // {}) | only("the list"; ["servers", "roles", "gateway", "near"])
    | (.servers // {} | to_entries | map(select(.value == null).key)) as $off
    | .servers = (.servers // {} | with_entries(select(.value != null))) | .roles = (.roles // {} | with_entries(select(.value != null)))
    | (.servers | keys) as $there
    | (.near // [] | if type == "array" then .[] else wrong("near has to be [ … ]") end | like("near"; "([a-z0-9-]+[.])+[a-z][a-z0-9-]*") | empty),
      (.servers | to_entries[] | (.key | name("a server name")) as $s | .value | only($s; ["url", "login", "header", "pages"])
        | (.url | like("\($s).url"; "[!-~]+")), (.login // "none" | like("\($s).login"; "[A-Za-z0-9][A-Za-z0-9._/-]*")),
          (.header // "x" | like("\($s).header"; "[A-Za-z0-9-]+")),
          (.pages // {} | to_entries[] | (.key | tool("\($s).pages")), (.value | like("\($s).pages"; "[A-Za-z_][A-Za-z0-9_]*"))) | empty),
      (.roles | to_entries[] | (.key | name("a role name")) as $r | .value | only($r; ["box", "may"])
        | (.may // {} | to_entries[] | .key as $s
            | (if ($there + $off | index($s)) then empty else wrong("\($r) may use \"\($s)\", which is no server in the list") end),
              (.value | if . == "*" then empty elif type == "array" then .[] | tool("\($r).may.\($s)") else wrong("\($r).may.\($s) has to be [ … ] or \"*\"") end)) | empty),
      (.roles |= map_values(.box = (.box == true) | .may = (.may // {} | with_entries(select(.key as $s | $there | index($s))))))
    | if .servers == {} or .roles == {} then wrong("the list has no server, or no role") else . end' "$conf/servers.json" "$own"
}

# A key for each role that has none. Only its hash is kept here, for the gateway; the key
# goes to msb's store for a box's role, and else to a file, as an agent outside has to read it.
make_keys() { # list
  local role box key hash
  touch "$state/hashes"
  printf %s "$1" | jq -r '.roles | to_entries[] | "\(.key) \(.value.box)"' | while read -r role box; do
    ! grep -q "^$role $box " "$state/hashes" || continue
    key="$(openssl rand -hex 32)" || die "no key for $role"
    rm -f "$state/key-$role"
    if [ "$box" = true ]; then
      printf %s "$key" | vm_login_store "$(role_login "$role")" || die "msb didn't store the key of $role"
    else
      printf '%s\n' "$key" > "$state/key-$role"
    fi
    hash="$(printf %s "$key" | shasum -a 256 | cut -d' ' -f1)"
    { grep -v "^$role " "$state/hashes" || true; echo "$role $box $hash"; } > "$state/hashes.new"; mv "$state/hashes.new" "$state/hashes"
  done
}

# Who a file of callers lets in, checked: "MACHINE ROLE HASH" a line.
callers() { # list file
  local all="$1" m r h rest seen=" "
  [ -f "$2" ] || die "no callers at $2"
  while read -r m r h rest || [ -n "$m" ]; do
    case "$m" in "" | \#*) continue ;; esac
    [[ $m =~ ^[a-z0-9][a-z0-9-]*$ && $h =~ ^[0-9a-f]{64}$ && -z $rest ]] || die "$2: not MACHINE ROLE HASH: $m $r"
    printf %s "$all" | jq -e --arg r "$r" '.roles | has($r)' >/dev/null || die "$2: $m: no role $r in the list"
    case "$seen" in *" $h "*) die "$2: $m $r has the key of another" ;; esac
    seen="$seen$h "; echo "$m $r $h"
  done < "$2"
  [ "$seen" != " " ] || die "$2 lets nobody in"
}

# Writes what a start needs: config.json (agentgateway's), sites and logins (vm_serve's).
make_config() { # [callers]: without, this Mac's own
  local all keys name url login header allowed="" host port path site var; all="$(list)" || exit 1
  if [ $# -gt 0 ]; then keys="$(callers "$all" "$1")" || exit 1
  else make_keys "$all"; keys="$(awk '{ print "local", $1, $3 }' "$state/hashes")"; fi
  : > "$state/sites.new"; : > "$state/logins.new"
  # shellcheck disable=SC2034
  local box_settings="$conf" # site() names it when it refuses an address
  while IFS=$'\t' read -r name url login header; do
    site "$url"
    [ -n "$path" ] || die "$name.url has no path after the name: most end in /mcp"
    echo "$site" >> "$state/sites.new"
    [ "$login" = - ] || { var="LOGIN_$(printf %s "$name" | tr 'a-z-' 'A-Z_')"; echo "$var $login $host $header" >> "$state/logins.new"; }
  done <<EOF
$(printf %s "$all" | jq -r '.servers | to_entries[] | [.key, .value.url, .value.login // "-", .value.header // "authorization"] | @tsv')
EOF
  printf %s "$all" | jq --arg keys "$keys" --argjson port "$mcp_port" '
    ($keys | split("\n") | map(select(. != "") | split(" "))) as $keys
    | .roles as $roles
    # A name with a dot in it whose last part is no number, and not one a home network gives out.
    | "(?i)^https?://([a-z0-9-]+[.])+[a-z][a-z0-9-]*(:[0-9]+)?([/?#].*)?$" as $public
    | "(?i)^https?://[^/?#]*[.](local|localhost|internal|lan|home|localdomain|home[.]arpa|ts[.]net)(:[0-9]+)?([/?#]|$)" as $near
    | (.near // []) as $names
    | "(?i)^https?://([^/?#]*[.])?(\($names | map(gsub("[.]"; "[.]")) | join("|")))(:[0-9]+)?([/?#]|$)" as $mine
    | {
      config: { adminAddr: "off", statsAddr: "off", readinessAddr: "off", logging: { format: "json" }, session: { key: "disabled" } },
      gateways: { default: { port: $port } },
      frontendPolicies: { accessLog: { add: { role: "apiKey.role", machine: "apiKey.machine", agent: "request.headers[\"x-agent\"]" } } },
      mcp: {
        prefixMode: "always", statefulMode: "stateless",
        policies: {
          # Without these two it serves everyone.
          apiKey: { mode: "strict", keys: [$keys[] | select(.[1] as $r | $roles | has($r)) | { keyHash: "sha256:\(.[2])", metadata: { role: .[1], machine: .[0] } }] },
          mcpAuthorization: { rules: ([$roles | to_entries[] | .key as $r | .value.may | to_entries[]
            | { allow: ("apiKey.role == \($r | tojson) && mcp.tool.target == \(.key | tojson)" + (if .value == "*" then "" else " && mcp.tool.name in \(.value | tojson)" end)) }]
            + [{ require: "has(apiKey.role)" }]) },
          # Not a rule above: those are not shown the arguments, and let the call through.
          mcpGuardrails: { processors: [.servers | to_entries[] | .key as $s | .value.pages // {} | to_entries[] | "mcp.params.arguments.\(.value)" as $a | {
            kind: "expression", methods: { "tools/call": "request" }, reject: "refused: not the address of a public page",
            condition: "mcp.tool.target == \($s | tojson) && mcp.tool.name == \(.key | tojson) && !(has(mcp.params.arguments) && has(\($a)) && type(\($a)) == string && \($a).matches(\($public | tojson)) && !\($a).matches(\($near | tojson))\(if $names != [] then " && !\($a).matches(\($mine | tojson))" else "" end))" }] }
        },
        targets: [.servers | to_entries[] | { name: .key, mcp: { host: .value.url } }
          # X-Agent is for the log here: it names folders of his.
          + { policies: { requestHeaderModifier: ({ remove: ["x-agent", "cookie"] }
            + (if .value.login then { set: { (.value.header // "authorization"):
              ((if .value.header then "" else "Bearer " end) + "$LOGIN_" + (.key | ascii_upcase | gsub("-"; "_"))) } } else {} end)) } }]
      } }' > "$state/config.json.new"
  mv "$state/sites.new" "$state/sites"; mv "$state/logins.new" "$state/logins"; mv "$state/config.json.new" "$state/config.json"
}
