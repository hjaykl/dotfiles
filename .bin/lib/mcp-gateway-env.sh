# Sourced by ~/.bin/mcp-gateway, ~/.bin/box and install.sh, and by a home server that
# builds the same gateway from this repo: what they have to agree on.
# Linux's agentgateway, for arm64.
AGENTGATEWAY_VERSION=1.9.0
AGENTGATEWAY_SHA256=7eeb2ae5cd373e01a01decff8372191011cecbde9134b63325a43246b6a42a8a
mcp_port="${MCP_GATEWAY_PORT:-17760}"
state="${XDG_STATE_HOME:-$HOME/.local/state}/mcp-gateway"
mcp_conf="${XDG_CONFIG_HOME:-$HOME/.config}/mcp-gateway"
role_login() { echo "mcp-role/$1"; } # the name of a role's key in msb's store

# Where this Mac's agents find the gateway: mcp_url. For one on another machine
# ("gateway" in local.json) mcp_site is its host:port and mcp_host its name, else empty.
mcp_where() {
  local at=""
  mcp_url="http://127.0.0.1:$mcp_port/mcp" mcp_site="" mcp_host=""
  [ ! -e "$mcp_conf/local.json" ] || at="$(jq -r '.gateway // empty' "$mcp_conf/local.json")" || die "$mcp_conf/local.json can't be used"
  [ -n "$at" ] || return 0
  [[ $at =~ ^https://(([a-z0-9-]+\.)+[a-z][a-z0-9-]*)(:([1-9][0-9]{0,4}))?/[A-Za-z0-9._~/-]+$ ]] ||
    die "$mcp_conf/local.json: gateway has to be like https://mcp.example.com/mcp"
  mcp_url="$at" mcp_host="${BASH_REMATCH[1]}"; mcp_site="$mcp_host:${BASH_REMATCH[4]:-443}"
}

# Whether this Mac has a key for a role that a box can be given.
role_in_box() { grep -q "^$1 true " "$state/hashes" 2>/dev/null; } # role
