#!/usr/bin/env bash
# test/mcp-gateway.sh: the parts of .bin/mcp-gateway, in a temporary HOME.
#   list    what the list may say, a machine's own file over it, the keys (a fake msb)
#   setup   what it writes for launchd, Claude Code and pi (fakes of launchctl, claude and curl)
#   real    the real agentgateway with the config made from the real list, in a VM of msb's with
#           no network, before a made-up MCP server: who is refused, and what the log says.
#           Needs msb and agentgateway (install.sh, or MCP_GATEWAY_BIN), and no key.
set -uo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"; groups="list setup real"
if [ $# -eq 0 ]; then
  logs="$(mktemp -d)"; trap 'rm -rf "$logs"' EXIT; pids=""; failed=0
  for g in $groups; do "$0" "$g" > "$logs/$g" 2>&1 & pids="$pids $!"; done
  for p in $pids; do wait "$p" || failed=1; done
  for g in $groups; do cat "$logs/$g"; done
  [ $failed = 0 ] && echo "all passed" || { echo "some failed"; exit 1; }
  exit
fi
group="$1"; case " $groups " in *" $group "*) ;; *) echo "no group $group: $groups" >&2; exit 2 ;; esac
export MCP_GATEWAY_BIN="${MCP_GATEWAY_BIN:-$HOME/.local/share/mcp-gateway/agentgateway}"; msb="$HOME/.microsandbox/bin/msb"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT; tmp="$(cd "$tmp" && pwd -P)"
realhome="$HOME"; export HOME="$tmp/home" BOX_MSB="$tmp/bin/msb" MCP_GATEWAY_PORT=18790 FAKE="$tmp/fake"
unset XDG_CONFIG_HOME XDG_STATE_HOME MCP_ROLE MCP_GATEWAY_LABEL
gw="$root/.bin/mcp-gateway" conf="$HOME/.config/mcp-gateway" state="$HOME/.local/state/mcp-gateway" fails=0
mkdir -p "$conf" "$tmp/bin" "$FAKE/store"; cp "$root/.config/mcp-gateway/servers.json" "$conf/"
cat > "$tmp/bin/msb" <<'S'
#!/bin/bash
echo "$*" >> "$FAKE/calls"
[ "$1 $2" != "secret set" ] || cat > "$FAKE/store/$(echo "$4" | tr / _)"
S
printf '#!/bin/sh\n' > "$tmp/bin/dscacheutil"; chmod +x "$tmp/bin"/*; export PATH="$tmp/bin:$PATH"
ok() { echo "ok   $1"; }
bad() { echo "FAIL $1"; fails=$((fails + 1)); }
is() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1: got '$2', wanted '$3'"; fi; }
has() { case "$2" in *"$3"*) ok "$1" ;; *) bad "$1: no '$3' in: $2" ;; esac; }
make() { out="$("$gw" config 2>&1)"; rc=$?; }
hash() { shasum -a 256 | cut -d' ' -f1; }

case "$group" in
list)
make; is "the list in the repo can be used" "$rc $out" "0 "
is "it reaches the search server only" "$(cat "$state/sites")" "mcp.kagi.com:443"
is "its key is named, not given" "$(cat "$state/logins") $(jq -r '.mcp.targets[0].policies.requestHeaderModifier.set.authorization' "$state/config.json")" 'LOGIN_WEB mcp/kagi mcp.kagi.com authorization Bearer $LOGIN_WEB'
is "no key, no service" "$(jq -r .mcp.policies.apiKey.mode "$state/config.json")" strict
is "a box's role has its key in msb's store only" "$(ls "$FAKE/store" "$state" | grep -E 'role|key-' | xargs)" "mcp-role_implementer mcp-role_reviewer key-lead key-scheduled"
is "  the one the gateway knows" "$(hash < "$FAKE/store/mcp-role_reviewer")" "$(awk '$1 == "reviewer" { print $3 }' "$state/hashes")"
is "  and no key is in an argument or in the config" "$(cat "$FAKE/calls" "$state/config.json" "$state/hashes" | grep -cF -e "$(cat "$FAKE/store/mcp-role_reviewer")" -e "$(cat "$state/key-lead")")" 0
is "what is written is for him only" "$(find "$state" -type f -perm +077)" ""
is "an agent outside is lead, unless told" "$("$gw" header | sed 's/Bearer //') $(MCP_ROLE=scheduled "$gw" header --json | jq -r .Authorization)" "$(cat "$state/key-lead") Bearer $(cat "$state/key-scheduled")"
for r in reviewer nobody ../key-lead; do MCP_ROLE=$r "$gw" header >/dev/null 2>&1; is "  and gets no other key: $r" $? 1; done
before="$(cat "$state/hashes")"; make; is "the keys stay the same" "$(cat "$state/hashes")" "$before"
# One edit, one file: a new server and a new role.
jq '.servers.other = {url: "https://other.example.com:8443/x/mcp", login: "mcp/other", header: "X-Key"} | .roles.lead.may.other = "*" | .roles.helper = {may: {other: ["a"]}}' "$root/.config/mcp-gateway/servers.json" > "$conf/servers.json"; make
is "a second server takes one edit" "$rc $(jq -r '.mcp.targets | map(.name) | join(" ")' "$state/config.json") $(tail -1 "$state/sites") $(tail -1 "$state/logins")" "0 web other other.example.com:8443 LOGIN_OTHER mcp/other other.example.com X-Key"
is "  its key goes bare in its own header" "$(jq -c '.mcp.targets[1].policies.requestHeaderModifier.set' "$state/config.json")" '{"X-Key":"$LOGIN_OTHER"}'
is "  a role may use all of it, or some" "$(jq -r '.mcp.policies.mcpAuthorization.rules[].allow // empty | select(contains("other"))' "$state/config.json" | tr '\n' ';')" 'apiKey.role == "lead" && mcp.tool.target == "other";apiKey.role == "helper" && mcp.tool.target == "other" && mcp.tool.name in ["a"];'
is "  and the new role gets a key" "$(grep -c '^helper false ' "$state/hashes") $(jq '.mcp.policies.apiKey.keys | length' "$state/config.json")" "1 5"
# A machine's own.
echo '{"servers":{"web":null},"roles":{"scheduled":null}}' > "$conf/local.json"; make
is "a machine can leave a server and a role out" "$rc $(jq -r '[.mcp.targets[].name, (.mcp.policies.apiKey.keys[].metadata.role)] | join(" ")' "$state/config.json")" "0 other implementer reviewer lead helper"
is "  and still knows who is local" "$(jq -r '[.mcp.policies.apiKey.keys[].metadata.machine] | unique | join(" ")' "$state/config.json")" local
rm "$conf/local.json"; cp "$root/.config/mcp-gateway/servers.json" "$conf/"; make; rule() { jq -r '.mcp.policies.mcpGuardrails.processors[0].condition' "$state/config.json"; }
is "with no names of a home network there is no rule for them" "$(rule | grep -o matches | wc -l | tr -d ' ')" 2
echo '{"near":["home.example.com","b.example.org"]}' > "$conf/local.json"; make
has "with some, their pages are refused too" "$rc $(rule)" '([^/?#]*[.])?(home[.]example[.]com|b[.]example[.]org)'
for w in '"a.b"' '[""]' '["a.b|c.d"]' '["*.a.b"]' '[1]'; do echo "{\"near\":$w}" > "$conf/local.json"; make; is "  not names: $w" "$rc" 1; done
rm "$conf/local.json"
for w in '"gateway":"https://a.example.com/mcp"' '"near":["a.b"]'; do echo "{$w,$(tail -c +2 "$root/.config/mcp-gateway/servers.json")" > "$conf/servers.json"; make; has "only in a machine's own file: ${w%%:*}" "$rc $out" "1 mcp-gateway: gateway and near belong in local.json"; done
# For a gateway elsewhere: callers by machine, and nobody else.
cp "$root/.config/mcp-gateway/servers.json" "$conf/"; a="$(printf a | hash)" b="$(printf b | hash)"
callers() { printf "$1" > "$tmp/callers"; out="$("$gw" config "$tmp/callers" 2>&1)"; rc=$?; }
callers "# who\nnorth lead $a\n\nsouth lead $b\n"
is "a file of callers is who is let in, by machine" "$rc $(jq -rc '[.mcp.policies.apiKey.keys[] | .metadata.machine, .metadata.role, .keyHash]' "$state/config.json")" "0 [\"north\",\"lead\",\"sha256:$a\",\"south\",\"lead\",\"sha256:$b\"]"
callers "south lead $b"; is "  a line out, a caller out" "$rc $(jq -r '.mcp.policies.apiKey.keys[].metadata.machine' "$state/config.json")" "0 south"
before="$(cat "$state/config.json")"
for w in "# nobody" "north lead" "north nobody $a" "north lead $a more" "north lead short" "north lead $a\nsouth lead $a" "North lead $a"; do
  callers "$w\n"; is "  refused: ${w:0:24}" "$rc $([ "$before" = "$(cat "$state/config.json")" ] && echo kept)" "1 kept"
done
for w in "$tmp/none" ""; do "$gw" config "$w" >/dev/null 2>&1; is "  refused: no such file: '${w##*/}'" "$? $([ "$before" = "$(cat "$state/config.json")" ] && echo kept)" "1 kept"; done
is "a Mac tells its own, by hash" "$("$gw" hashes north | awk '$2 == "lead"')" "north lead $(hash < <(tr -d '\n' < "$state/key-lead"))"
callers "$("$gw" hashes north)\n"; is "  a role since gone is left out, and the rest can be used as it is" "$rc $(jq '.mcp.policies.apiKey.keys | length' "$state/config.json")" "0 4"
line() { jq -nc --arg r "$1" --arg s "$2" '{scope:"request",time:"2026-01-01T00:00:0\($s)Z",agent:"a \",\"role\":null,",tool:"t","http.method":"POST"} + (if $r == "" then {reason:"APIKeyAuth","http.status":401,error:"x"} else {role:$r,machine:"m","mcp.method.name":"initialize","http.status":500,error:"mcp: upstream error: no route"} end)'; }
printf '#!/bin/bash\n%s\n' "$(declare -f line); line '' 1; line lead 2; line '' 3; sleep 1" > "$tmp/agw2"; chmod +x "$tmp/agw2";
LOGIN_WEB=x MCP_GATEWAY_BIN="$tmp/agw2" "$gw" serve --here >/dev/null 2>&1
is "a try with no key is kept apart, and a call to a server that isn't there is kept" "$(wc -l < "$state/nokey.log" | tr -d ' ') $(jq -r '"\(.role) \(.allowed)"' "$state/calls.log")" "2 lead true"
is "  and the log shows both, in order" "$("$gw" log 5 | cut -f1-3 | cut -c18- | xargs)" "01Z REFUSED - 02Z allowed lead@m 03Z REFUSED -"
echo '{"mcp":{"policies":{"apiKey":{"mode":"strict","keys":[]},"mcpAuthorization":{"rules":[{}]}}}}' > "$state/config.json"
"$gw" serve --here >/dev/null 2>&1; is "with no keys it doesn't start" $? 1; rm "$state/config.json"; "$gw" serve --here >/dev/null 2>&1; is "  nor with no config" $? 1
make; "$gw" serve --here >"$tmp/out" 2>&1; is "  nor without a server's key" "$? $(grep -c LOGIN_WEB "$tmp/out")" "1 1"
# One that goes on when nobody reads its log, as the real one may.
printf '%s\n' '#!/bin/bash' "trap '' PIPE; echo \$\$ > '$tmp/agw.pid'" 'while :; do echo "{}" 2>/dev/null; sleep 0.2; done' > "$tmp/bin/agw"; chmod +x "$tmp/bin/agw"
here() { rm -f "$tmp/agw.pid"; LOGIN_WEB=x MCP_GATEWAY_BIN="$tmp/bin/agw" "$gw" serve --here >"$tmp/out" 2>&1 & here=$!; for _ in $(seq 50); do [ ! -s "$tmp/agw.pid" ] || break; sleep 0.1; done; sleep 0.5; agw="$(cat "$tmp/agw.pid")"; }
gone() { for _ in $(seq 20); do kill -0 "$agw" 2>/dev/null || { echo gone; return; }; sleep 0.1; done; kill -9 "$agw"; echo there; }
here; kill "$here"; wait "$here"; is "told to stop, it takes agentgateway with it" "$? $(gone)" "0 gone"
chmod 400 "$state/calls.log"; here 2>/dev/null; is "with a log it can't write to it doesn't serve either" "$(gone)" gone; wait "$here"; is "  and ends" $? 1; chmod 600 "$state/calls.log"
here; pkill -9 -g "$(ps -o pgid= -p "$agw" | tr -d ' ')" jq; is "with no log it doesn't serve" "$(gone)" gone; wait "$here"; is "  and ends" $? 1
echo '{' > "$conf/local.json"; "$gw" header >/dev/null 2>&1; is "an agent has its key whatever a machine's own file says" $? 0; rm "$conf/local.json"
no() { printf '%s' "$2" > "$conf/servers.json"; before="$(cat "$state/config.json")"; make; is "refused: $1" "$rc $([ "$before" = "$(cat "$state/config.json")" ] && echo kept)" "1 kept"; has "  and says why" "$out" "$3"; }
r='"roles":{"lead":{"may":{"a":"*"}}}'
no "an empty list" '{"servers":{},"roles":{}}' "no server"
no "no JSON" '{"servers":' "parse error"
no "a server on plain http" '{"servers":{"a":{"url":"http://a.example.com/mcp"}},'"$r}" "plain http"
no "a server on this Mac" '{"servers":{"a":{"url":"https://localhost/mcp"}},'"$r}" "not a public site"
no "a server by number" '{"servers":{"a":{"url":"https://10.0.0.1/mcp"}},'"$r}" "is a number"
no "a setting there isn't" '{"servers":{"a":{"url":"https://a.example.com/mcp","key":"x"}},'"$r}" 'no setting "key"'
no "a role for a server that isn't there" '{"servers":{"b":{"url":"https://a.example.com/mcp"}},'"$r}" "no server in the list"
no "a tool's name that could change a rule" '{"servers":{"a":{"url":"https://a.example.com/mcp"}},"roles":{"lead":{"may":{"a":["x\"] || true"]}}}}' "not usable"
;;
setup)
cat > "$tmp/bin/claude" <<'S'
#!/bin/bash
[ "$2" != get ] || exit 1
printf '%s\n' "$@" > "$FAKE/claude"
S
printf '#!/bin/bash\necho "$*" >> "$FAKE/launchctl"; [ "$1" != print ]\n' > "$tmp/bin/launchctl"
printf '#!/bin/bash\nprintf 401\n' > "$tmp/bin/curl"; chmod +x "$tmp/bin"/*; printf '#!/bin/sh\n' > "$tmp/agw"; chmod +x "$tmp/agw"
mkdir -p "$HOME/.pi/agent"; echo '{"mcpServers":{"mine":{"url":"https://a.example.com/mcp"}}}' > "$HOME/.pi/agent/mcp.json"
out="$(MCP_GATEWAY_BIN="$tmp/agw" "$gw" setup 2>&1)"; is "setup works" $? 0
plist="$HOME/Library/LaunchAgents/dev.dotfiles.mcp-gateway.plist"
is "launchd starts it at login, and again" "$(plutil -extract RunAtLoad raw "$plist") $(plutil -extract KeepAlive raw "$plist") $(plutil -extract ProgramArguments.1 raw "$plist") $(grep -c '^bootstrap' "$FAKE/launchctl")" "true true serve 1"
is "claude is told, for every folder" "$(sed -n '2,5p' "$FAKE/claude" | xargs) $(sed -n 6p "$FAKE/claude" | jq -r '.url, .headers["X-Agent"]' | xargs)" 'add-json --scope user tools http://127.0.0.1:18790/mcp claude ${PWD}'
is "  its helper gives the key" "$(bash -c "$(sed -n 6p "$FAKE/claude" | jq -r .headersHelper)" | jq -r .Authorization)" "Bearer $(cat "$state/key-lead")"
is "pi too, and keeps what it had" "$(jq -r '.mcpServers | keys | join(" ")' "$HOME/.pi/agent/mcp.json")" "mine tools"
is "  its command gives the key" "$(bash -c "$(jq -r '.mcpServers.tools.headers.Authorization[1:]' "$HOME/.pi/agent/mcp.json")")" "Bearer $(cat "$state/key-lead")"
# The same Mac, told of a gateway elsewhere, and back.
echo '{"gateway":"https://mcp.example.com/mcp"}' > "$conf/local.json"; echo '{"mcpServers":{"tools":{"url":"http://127.0.0.1:18790/mcp"}}}' > "$HOME/.claude.json"
out="$(MCP_GATEWAY_BIN="$tmp/none" "$gw" setup 2>&1)"; is "with a gateway elsewhere setup needs no agentgateway" "$?" 0
is "  nothing runs here any more" "$([ -e "$plist" ] || echo gone) $(tail -1 "$FAKE/launchctl" | cut -d' ' -f1)" "gone bootout"
is "  and both are told its address" "$(sed -n 6p "$FAKE/claude" | jq -r .url) $(jq -r .mcpServers.tools.url "$HOME/.pi/agent/mcp.json") $(jq -r '.mcpServers | keys | join(" ")' "$HOME/.pi/agent/mcp.json")" "https://mcp.example.com/mcp https://mcp.example.com/mcp mine tools"
"$gw" serve >/dev/null 2>&1; is "  serve refuses" $? 1
for w in http://mcp.example.com/mcp https://10.0.0.1/mcp https://mcp.example.com 'https://a.example.com/x y'; do
  jq -n --arg w "$w" '{gateway: $w}' > "$conf/local.json"; "$gw" status >/dev/null 2>&1; is "  not an address for it: $w" $? 1; done
rm "$conf/local.json"; out="$(MCP_GATEWAY_BIN="$tmp/agw" "$gw" setup 2>&1)"; is "  taken out, this Mac's own is back" "$? $([ -e "$plist" ] && echo there) $(jq -r .mcpServers.tools.url "$HOME/.pi/agent/mcp.json")" "0 there http://127.0.0.1:18790/mcp"
is "no key is written down for either" "$(cat "$FAKE/claude" "$HOME/.pi/agent/mcp.json" "$plist" | grep -cF "$(cat "$state/key-lead")")" 0
;;
real)
[ -x "$MCP_GATEWAY_BIN" ] && [ -x "$msb" ] || { echo "FAIL real: needs msb and agentgateway (install.sh)"; exit 1; }
echo '{"roles":{"idle":{"may":{}}}}' > "$conf/local.json"; make; is "the config is made" "$rc $out" "0 "
in="$tmp/in"; mkdir "$in"; vm="test-mcp-gateway-$$"
jq '.mcp.targets[].mcp.host = "http://127.0.0.1:9000/mcp"' "$state/config.json" > "$in/config.json"
cat > "$in/try.mjs" <<'S'
import http from "node:http"; import fs from "node:fs"; import { spawn } from "node:child_process";
// A made-up search server: says what key it was sent, and which page it would have read.
let read = 0; const sent = new Set();
const server = http.createServer((q, s) => { Object.keys(q.headers).forEach(h => sent.add(h)); let b = ""; q.on("data", d => b += d); q.on("end", () => {
  const m = JSON.parse(b || "{}"); if (m.id === undefined) return s.writeHead(202).end();
  if (m.params?.arguments?.fail) return s.writeHead(403).end("no");
  if (m.method === "tools/call") read++;
  const result = m.method === "initialize" ? { protocolVersion: "2025-06-18", capabilities: { tools: {} }, serverInfo: { name: "x", version: "1" } }
    : m.method === "tools/list" ? { tools: ["kagi_search_fetch", "kagi_extract", "secret_tool"].map(name => ({ name, inputSchema: { type: "object" } })) }
    : { content: [{ type: "text", text: "ANSWER " + q.headers.authorization }] };
  s.writeHead(200, { "content-type": "application/json" }).end(JSON.stringify({ jsonrpc: "2.0", id: m.id, result })); }); }); server.listen(9000, "127.0.0.1");
const log = fs.openSync("/tmp/log", "w"); spawn("/program", ["-f", "/in/config.json"], { stdio: ["ignore", log, log] });
const keys = JSON.parse(process.env.KEYS), url = "http://127.0.0.1:18790/mcp";
for (let i = 0; i < 100 && !(await fetch(url).catch(() => 0)); i++) await new Promise(r => setTimeout(r, 100));
const ask = (who, method, params = {}) => send(who, JSON.stringify({ jsonrpc: "2.0", id: 1, method, params }));
const send = async (who, body) => { const r = await fetch(url, { method: "POST", headers: { "content-type": "application/json", accept: "application/json, text/event-stream", "x-agent": "test " + who, cookie: "a=b", ...(who !== "nokey" ? { authorization: "Bearer " + (keys[who] || keys.implementer) } : {}) }, body }); return r.status + " " + (await r.text()).replace(/^event: message\ndata: /, "").trim(); };
const out = {}, call = (who, name, args = {}) => ask(who, "tools/call", { name: "web_" + name, arguments: args });
out.nokey = await call("nokey", "kagi_search_fetch", { query: "x" }); out.wrong = await call("wrong", "kagi_search_fetch", { query: "x" });
out.idle = await call("idle", "kagi_search_fetch", { query: "x" }); out.idleList = await ask("idle", "tools/list"); out.other = await call("implementer", "secret_tool"); 
const raw = args => `{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"web_kagi_extract",${args}}}`;
out.unlisted = await ask("unlisted", "tools/call", { name: "gitea_list", arguments: {} }); out.bare = await ask("bare", "tools/call", { name: "kagi_extract", arguments: {} });
out.twice = await send("twice", raw('"arguments":{"url":"https://example.com"},"arguments":{"url":"http://127.0.0.1/"}'));
out.garbage = await send("garbage", "{"); out.batch = await send("batch", "[" + raw('"arguments":{"url":"http://127.0.0.1/"}') + "]");
out.readBefore = read;
await fetch(url, { headers: { accept: "text/event-stream", "x-agent": "test get", authorization: "Bearer " + keys.implementer }, signal: AbortSignal.timeout(500) }).catch(() => 0);
out.broken = await ask("broken", "tools/call", { name: "web_kagi_search_fetch", arguments: { fail: true } });
out.search = await call("implementer", "kagi_search_fetch", { query: "x" }); out.list = await ask("reviewer", "tools/list");
out.pages = {}; for (const p of JSON.parse(process.env.PAGES)) { const n = read, a = await call("reviewer", "kagi_extract", p); out.pages[JSON.stringify(p)] = read > n ? "read" : a.includes("refused: not the address") ? "refused" : a; }
out.sent = [...sent]; server.close(); server.closeAllConnections(); out.away = await call("away", "kagi_search_fetch", { query: "x" });
await new Promise(r => setTimeout(r, 300)); console.log(JSON.stringify(out)); console.log("LOG"); console.log(fs.readFileSync("/tmp/log", "utf8")); process.exit();
S
near='{"url":"http://127.0.0.1/"} {"url":"http://127.1/"} {"url":"http://2130706433/"} {"url":"http://0x7f.0.0.1/"} {"url":"http://0x7f000001/"} {"url":"http://[::1]/"} {"url":"http://[::ffff:10.0.0.1]/"} {"url":"http://localhost:8080/"} {"url":"http://localhost./"} {"url":"http://a.localhost/"} {"url":"http://192.168.1.1/admin"} {"url":"http://10.0.0.5:5000"} {"url":"http://172.16.0.1/"} {"url":"http://169.254.169.254/latest"} {"url":"http://100.100.100.100/"} {"url":"http://printer.local/"} {"url":"http://printer.LOCAL./"} {"url":"http://nas/"} {"url":"http://router.lan:80/"} {"url":"http://pi.home.arpa/"} {"url":"https://mini.tail1234.ts.net/"} {"url":"https://a.example.com@127.0.0.1/"} {"url":"https://a.example.com\\@127.0.0.1/"} {"url":" http://127.0.0.1/"} {"url":"file:///etc/passwd"} {"url":"example.com"} {"url":["http://127.0.0.1/"]} {"URL":"http://127.0.0.1/"} {}'
far='{"url":"https://example.com"} {"url":"https://EXAMPLE.com:8443/a?b=http://127.0.0.1#c"} {"url":"http://docs.local.example.com/x"} {"url":"https://en.wikipedia.org/wiki/Localhost"}'
printf %s "$near $far" | sed 's/} {/}\n{/g' | jq -sc . > "$in/pages"
jq -n --arg i "$(cat "$FAKE/store/mcp-role_implementer")" --arg r "$(cat "$FAKE/store/mcp-role_reviewer")" --arg d "$(cat "$state/key-idle")" '{implementer: $i, reviewer: $r, idle: $d, wrong: "not-a-key"}' > "$in/keys"
# The VM is msb's own, so in the real HOME. No network, no login from the store.
HOME="$realhome" "$msb" run -q --stream -n "$vm" -c 2 -m 512M --no-net --mount-dir "$in:/in:ro" --mount-file "$MCP_GATEWAY_BIN:/program:ro" node:24-trixie-slim -- \
  sh -c 'export LOGIN_WEB=the-search-key KEYS="$(cat /in/keys)" PAGES="$(cat /in/pages)"; exec node /in/try.mjs' </dev/null > "$tmp/out" 2> "$tmp/err" || { bad "the VM ran"; tail -5 "$tmp/err"; }
HOME="$realhome" "$msb" rm -q "$vm" >/dev/null 2>&1
r="$(sed '/^LOG$/,$d' "$tmp/out")"; sed '1,/^LOG$/d' "$tmp/out" | "$gw" calls 2>/dev/null > "$tmp/calls"
v() { jq -r ".$1" <<< "$r"; }
c() { jq -r "select(.agent == \"test $1\") | [.allowed, .role, .server, .tool] | map(tostring) | join(\" \")" "$tmp/calls" | sort | uniq -c | xargs; }
is "no key is refused" "$(v nokey)" "401 authentication failed"
is "  and logged" "$(c nokey)" "1 false null null null"
is "a wrong key is refused" "$(v wrong)" "401 authentication failed"
is "  and logged" "$(c wrong)" "1 false null null null"
has "a role that may use nothing is refused" "$(v idle)" "unknown resource"
is "  and logged" "$(c idle)" "1 false idle web kagi_search_fetch"
is "  and is shown no tool" "$(v idleList | sed 's/^200 //' | jq -c .result.tools)" "[]"
has "a tool the list leaves out is refused" "$(v other)" "unknown resource"
for w in unlisted bare twice garbage batch; do
  is "a call it can't place is refused: $w" "$(v $w | cut -c1)" 4
  is "  and logged as refused, once" "$(jq -r "select(.agent == \"test $w\") | .allowed" "$tmp/calls" | xargs)" false
done
has "  with its role, and the server it asked for" "$(jq -r 'select(.agent == "test unlisted") | "\(.role) \(.why)"' "$tmp/calls")" "implementer mcp: invalid request parameters: unknown service gitea"
is "a call that the server itself turns down was allowed" "$(c broken)" "1 true implementer web kagi_search_fetch"
is "listening for messages is no call" "$(c get)" ""
is "none of those reached the server" "$(v readBefore)" 0
has "a role that may search does, with the server's key added" "$(v search)" "ANSWER Bearer the-search-key"
is "  and in no request who asks, or a cookie" "$(v 'sent | map(select(. == "authorization" or . == "x-agent" or . == "cookie")) | join(" ")')" authorization
is "  and both are logged" "$(c implementer)" "1 false implementer web secret_tool 1 true implementer web kagi_search_fetch"
is "a call to a server that isn't there fails" "$(v away | cut -c1)" 5
is "  and is logged, as allowed, with why" "$(jq -r 'select(.agent == "test away") | "\(.allowed) \(.role) \(has("why"))"' "$tmp/calls")" "true implementer true"
is "a role is shown its tools only" "$(v list | sed 's/^200 //' | jq -r '[.result.tools[].name] | join(" ")')" "web_kagi_search_fetch web_kagi_extract"
while read -r p; do is "no page near here: $p" "$(jq -r --arg p "$(jq -c . <<< "$p")" '.pages[$p]' <<< "$r")" refused; done <<< "$(sed 's/} {/}\n{/g' <<< "$near")"
while read -r p; do is "a public page: $p" "$(jq -r --arg p "$(jq -c . <<< "$p")" '.pages[$p]' <<< "$r")" read; done <<< "$(sed 's/} {/}\n{/g' <<< "$far")"
is "a page's refusal is logged as one" "$(c reviewer)" "$(grep -o '} {' <<< "$near" | wc -l | awk '{ print $1 + 1 }') false reviewer web kagi_extract $(grep -o '} {' <<< "$far" | wc -l | awk '{ print $1 + 1 }') true reviewer web kagi_extract"
is "the log has no key, no answer, no question" "$(grep -c -e ANSWER -e the-search-key -e not-a-key -e example.com -e "$(cat "$state/key-idle")" "$tmp/calls")" 0
is "each line says when" "$(jq -r '.time | test("^20..-..-..T")' "$tmp/calls" | sort -u)" true
;;
esac
[ -z "${KEEP:-}" ] || cp "$tmp/out" "$KEEP"
[ $fails = 0 ] || { echo "$group: $fails failed"; exit 1; }
