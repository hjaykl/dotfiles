# Sourced by box: which model, login, registry and other sites a new box gets.
# A change here waits for the owner's own approval (.board/his-paths).
#
# A machine's own are in ~/.config/box/settings.json: a file of that machine, never of
# this repo, which is public. Without it, the defaults below. Every part is optional:
#
#   {
#     "claude": { "address": "https://models.example.com/anthropic",
#                 "variable": "ANTHROPIC_API_KEY", "headers": ["x-api-key"],
#                 "login": "box/claude-work", "model": "claude-opus-5-6" },
#     "pi": { "address": "https://api.business.githubcopilot.com",
#             "variable": "COPILOT_GITHUB_TOKEN", "headers": ["authorization"],
#             "login": "box/copilot", "model": "github-copilot/claude-opus-4.8" },
#     "harnesses": ["claude", "pi", "fx"],
#     "fx": { "address": "http://127.0.0.1:18741/v1", "protocol": "openai-chat-completions",
#             "model": "some-model", "login": "box/fx",
#             "connection": { "model_defaults": { "context_window": 200000, "max_output_tokens": 16000 },
#                             "timeouts": { "first_response_ms": 600000 } } },
#     "registry": { "address": "https://npm.example.com/team", "login": "box/npm" },
#     "reach": ["docs.example.com", "files.example.com:8443"],
#     "private": ["models.example.com:443"],
#     "proxy_root": "~/.config/box/proxy-root.pem"
#   }
#
# variable: what the agent reads its login from. headers: the ones it sends it in.
# login: its name in msb's store (`msb secret set NAME`), never the login itself.
# model: Claude's may be left out; pi's is its provider's name, a slash, the model.
# harnesses: which agents boxes may have here; claude and pi without it. With fx in it,
# `box image` makes an image for fx too, on top of the one that is there.
# fx: the address is what comes before /chat/completions, /responses (openai-responses) or
# /messages (anthropic-messages); without "protocol" it is the first. login may be left out, for
# a model that wants none; headers, where it isn't sent as the protocol has it.
#   A model on this network over plain http goes by a port of this Mac: http://127.0.0.1:PORT,
# where something of yours listens and passes it on, such as
#   socat TCP-LISTEN:18741,bind=127.0.0.1,fork,reuseaddr TCP:the-model's-machine:8000
# A box reaches that one port of the Mac and no other.
#   connection: more of fx's own settings for it. Give it context_window, the model's, or fx
# can't tell when to shorten its conversation. Some 100,000 tokens is the least to work with: at
# 40,000 fx shortened it seven times in nine minutes, went in circles and changed no file.
#   Without "fx" it is Vercel's AI Gateway, with pi's login, and the model fx takes by itself.
# registry: npm's, in place of the public one; its login may be left out.
# reach: more sites. private: the host:port, among those above, that may be on a
# private address (behind a VPN, say). proxy_root: for a network whose proxy opens HTTPS
# and signs it again: its root certificate, a PEM file, believed besides the usual ones.
# Out of the keychain: security find-certificate -c "its name" -p > that file. The file
# has to stay, `box image` uses it too, and no check is turned off. A change is for new boxes: one that is there
# keeps the rules it was made with.
#
# pi on Copilot: what `/login` gives is renewed by pi every half hour or so, and the
# renewed token comes back in an answer, which would put a real one inside. So that
# login can't be used in a box. What can stay outside is a GitHub token sent to Copilot
# as it is (an OAuth one, as `gh auth token` prints, is said to be taken; not tried):
# stored as above, pi sends its placeholder and renews nothing.
box_settings="${XDG_CONFIG_HOME:-$HOME/.config}/box/settings.json"

# Sets, for claude, pi, fx or run. A command (`box run`) gets no model's address and no
# model's login: npm's, and the sites in `reach`.
#   reach     the sites, "host:port" a line, with " private" after one that may be
#   logins    "variable name-in-the-store host headers" a line
#   proxy_root  the certificate's file, or empty
#   harnesses   the agents boxes may have here
#   fx_settings  for fx: what its own settings get, as JSON, or empty
#   model_port  for fx: the port of this Mac its model is at, or empty
#   url model registry registry_login more    what to tell the agent and npm; empty: nothing
settings_for() { # claude|pi|fx|run
  local lines what address variable headers login name extra allowed="" npm=registry.npmjs.org:443
  url="" model="" registry="" registry_login="" more="" proxy_root="" harnesses="claude pi" fx_settings="" model_port=""
  case "$1" in
    claude) reach=api.anthropic.com:443 logins="CLAUDE_CODE_OAUTH_TOKEN box/claude api.anthropic.com authorization" ;;
    pi) reach=ai-gateway.vercel.sh:443 logins="AI_GATEWAY_API_KEY box/ai-gateway ai-gateway.vercel.sh authorization, x-api-key" ;;
    fx) reach=ai-gateway.vercel.sh:443 logins="AI_GATEWAY_API_KEY box/ai-gateway ai-gateway.vercel.sh authorization" ;;
    run) reach="" logins="" ;;
  esac
  if [ -e "$box_settings" ] || [ -L "$box_settings" ]; then
    lines="$(settings_lines "$1")" || die "$box_settings can't be used"
    while IFS=$'\t' read -r what address variable login headers name extra; do
      case "$what" in
        harnesses) harnesses="$address" ;;
        proxy_root)
          proxy_root="${address/#\~\//$HOME/}"
          case "$proxy_root" in /*) ;; *) die "$box_settings: proxy_root: give the whole path, or one from ~/" ;; esac
          grep -q -e '-----BEGIN CERTIFICATE-----' "$proxy_root" 2>/dev/null || die "$box_settings: proxy_root: no certificate (PEM) in $proxy_root"
          ;;
        private) allowed="$allowed $(printf %s "$address" | tr 'A-Z' 'a-z') " ;;
        agent)
          site "$address"; reach="$site"
          url="https://$host$([ "$port" = 443 ] || echo ":$port")$path" model="$name"
          logins="$variable $login $host $headers"
          ;;
        fx) # variable is its protocol here, and a login of - is none
          if [[ $address =~ ^http://(127\.0\.0\.1|localhost):([1-9][0-9]{0,4})(/[A-Za-z0-9._~/%-]*)?$ ]] && [ "${BASH_REMATCH[2]}" -le 65535 ]; then
            model_port="${BASH_REMATCH[2]}" url="$address" host="$VM_MAC" reach="$VM_MAC:$model_port"
          else site "$address"; reach="$site"; url="https://$host$([ "$port" = 443 ] || echo ":$port")$path"; fi
          while [ "${url%/}" != "$url" ]; do url="${url%/}"; done
          logins=""; [ "$login" = - ] || logins="BOX_MODEL_KEY $login $host $headers"
          fx_settings="$(jq -nc --arg url "$url" --arg protocol "$variable" --arg headers "${logins:+$headers}" --arg model "$name" --argjson more "$extra" '
            ($headers | split(", ")) as $in | {provider: "model", models: {model: $model}, providers: {model:
              ({model_defaults: {supports_tool_use: true}} * $more + {base_url: $url, protocol: $protocol}
              + {auth: (if $in | index("authorization") then {type: "bearer", env: "BOX_MODEL_KEY"} else {type: "none"} end)}
              + ($in - ["authorization"] | if . == [] then {} else {headers: (map({(.): {env: "BOX_MODEL_KEY"}}) | add)} end))}}')"
          ;;
        registry)
          site "$address"; npm="$site"
          registry="$host$([ "$port" = 443 ] || echo ":$port")$path/" registry_login="$variable"
          [ -z "$logins" ] || logins="$logins"$'\n'
          [ -z "$variable" ] || logins="${logins}BOX_NPM_LOGIN $variable $host authorization"
          ;;
        reach)
          site "$address"
          [ -z "$path" ] || die "$box_settings: $address: a whole site is reached or not, so leave out $path"
          more="$more$site"$'\n'
          ;;
      esac
    done <<EOF
$lines
EOF
  fi
  reach="$(printf '%s\n%s\n%s' "$reach" "$npm" "$more" |
    awk -v allowed="$allowed" 'NF && !seen[$1]++ { print $1 (index(allowed, " " $1 " ") ? " private" : "") }')"
}

# Adds the gateway to `reach` and `logins`, with the key of one role. After mcp_where.
reach_gateway() { # role
  # One elsewhere may be on a private address: that one name and port, and nothing else there.
  if [ -n "$mcp_site" ]; then reach="$reach"$'\n'"$mcp_site private"
  else reach="$reach"$'\n'"$VM_MAC:$mcp_port" mcp_host="$VM_MAC" mcp_url="http://$VM_MAC:$mcp_port/mcp"; fi
  logins="$logins"$'\n'"BOX_MCP_KEY $(role_login "$1") $mcp_host authorization"
}

# The file's settings for this agent, a line each, tabs between; or says what is wrong
# with it. An agent's four go together: with one left out, a default would send one
# address the login of another.
settings_lines() { # claude|pi|fx|run
  jq -r --arg kind "$1" '
    def wrong($why): "box: \($why)\n" | halt_error(1);
    def only($where; $names): if type != "object" then wrong("\($where) has to be { … }") else . end
      | (keys_unsorted - $names) as $odd | if $odd != [] then wrong("\($where) has no setting \"\($odd[0])\"") else . end;
    def word($where; $like): if type == "string" and test("\\A" + $like + "\\z") then . else wrong("\($where) is missing or not usable: \(tojson)") end;
    def list($where): if . == null then [] elif type == "array" then . else wrong("\($where) has to be [ … ]") end;
    def address($where): word($where; "[!-~]+");
    def login($where): word($where; "[A-Za-z0-9][A-Za-z0-9._/-]*");
    def agent($k): only($k; ["address", "variable", "headers", "login", "model"])
      | ["agent", (.address | address("\($k).address")), (.variable | word("\($k).variable"; "[A-Z_][A-Z0-9_]*")),
        (.login | login("\($k).login")),
        (.headers | list("\($k).headers") | if . == [] then wrong("\($k).headers is missing") else . end
          | map(word("\($k).headers"; "[A-Za-z0-9-]+")) | join(", ")),
        (if $k == "pi" then .model | word("pi.model (provider/model)"; "[A-Za-z0-9._-]+/[!-~]+")
          else .model // "" | word("claude.model"; "[!-~]*") end)];
    def fx: only("fx"; ["address", "protocol", "headers", "login", "model", "connection"])
      | (.protocol // "openai-chat-completions" | word("fx.protocol"; "(openai-chat-completions|openai-responses|anthropic-messages)")) as $protocol
      | ["fx", (.address | address("fx.address")), $protocol, (if has("login") then .login | login("fx.login") else "-" end),
        (.headers // [if $protocol == "anthropic-messages" then "x-api-key" else "authorization" end] | list("fx.headers")
          | if . == [] then wrong("fx.headers is empty") else . end | map(word("fx.headers"; "[A-Za-z0-9-]+") | ascii_downcase) | join(", ")),
        (.model | word("fx.model"; "[!-~]+")),
        (.connection // {} | if type != "object" then wrong("fx.connection has to be { … }") else . end
          | [keys[] | select(IN("base_url", "protocol", "auth", "headers"))] as $own
          | if $own != [] then wrong("fx.connection: \($own[0]) is set beside it, not in it") else tojson end)];
    ["claude", "pi", "fx"] as $agents
    | only("the file"; $agents + ["harnesses", "registry", "reach", "private", "proxy_root"])
    | (.private | list("private") | .[] | word("private (host:port)"; "[A-Za-z0-9.-]+:[0-9]+") | ["private", .]),
      (select(has("proxy_root")) | ["proxy_root", (.proxy_root | word("proxy_root"; "[^\\t\\n]+"))]),
      (["claude", "pi"][] as $k | select(has($k)) | .[$k] | agent($k) | select($k == $kind)),
      (select(has("fx")) | .fx | fx | select($kind == "fx")),
      (select(has("harnesses")) | .harnesses | list("harnesses")
        | if . == [] or . - $agents != [] then wrong("harnesses are of claude, pi and fx, one at least") else ["harnesses", (. as $h | $agents | map(select(IN($h[]))) | join(" "))] end),
      (select(has("registry")) | .registry | only("registry"; ["address", "login"])
        | ["registry", (.address | address("registry.address")), (if has("login") then .login | login("registry.login") else empty end)]),
      (.reach | list("reach") | .[] | address("reach") | ["reach", .])
    | join("\t")' "$box_settings"
}

# Takes an address apart, or refuses it: sets host, port, path, and site, a line of
# `reach`. Reads `allowed`, the private ones the file names.
site() { # address
  local a="$1" at no="$box_settings: $1"
  case "$a" in
    http://*) die "$no is plain http: what is sent could be read on the way, the login too. Use https" ;;
    https://*) a="${a#https://}" ;;
    *://*) die "$no isn't https" ;;
  esac
  path=""; case "$a" in */*) path="/${a#*/}" a="${a%%/*}" ;; esac
  while [ "${path%/}" != "$path" ]; do path="${path%/}"; done
  if [[ $a =~ ^[0-9.]+(:[0-9]+)?$ || $a == \[* ]]; then
    die "$no is a number: a site is checked by its name, on a private address too. Give the name"
  fi
  port=443; case "$a" in *:*) port="${a##*:}" a="${a%:*}" ;; esac
  host="$(printf %s "$a" | tr 'A-Z' 'a-z')"
  case "$host" in *\**) die "$no is a wildcard: it would let a box reach sites nobody named. Name each one" ;; esac
  [[ $port =~ ^[1-9][0-9]{0,4}$ && $port -le 65535 ]] || die "$no has no usable port"
  [[ $path =~ ^[A-Za-z0-9._~/%-]*$ ]] || die "$no has more than a path after the name"
  site="$host:$port"
  case "$allowed" in *" $site "*) site="$site private" ;; esac
  if [ "$site" = "$host:$port" ]; then
    at="$(private_at "$host")"
    [ -z "$at" ] || die "$no is on this network and not a public site ($at). If a box may reach it, add \"$site\" to \"private\""
  fi
  [[ $host =~ ^([a-z0-9]([a-z0-9-]*[a-z0-9])?\.)+[a-z]([a-z0-9-]*[a-z0-9])?$ ]] || die "$no isn't a site's full name"
}

# Prints why a name is a private one: how it ends, or an address it has here and now.
# A name that isn't found is let through: msb refuses it later if it turns out private.
private_at() { # host
  case "$1" in localhost | *.localhost | *.local | *.internal | *.home.arpa) echo "by its name"; return ;; esac
  { dscacheutil -q host -a name "$1" 2>/dev/null || true; } | awk '
    /^ip(v6)?_address:/ && tolower($2) ~ /^(0\.|10\.|127\.|169\.254\.|192\.168\.|172\.(1[6-9]|2[0-9]|3[01])\.|100\.(6[4-9]|[789][0-9]|1[01][0-9]|12[0-7])\.|::1?$|::ffff:|f[cd]|fe[89ab])/ { print $2; exit }'
}
