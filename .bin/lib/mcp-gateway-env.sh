# Sourced by ~/.bin/mcp-gateway and ~/.bin/box: what the two have to agree on.
mcp_port="${MCP_GATEWAY_PORT:-17760}"
state="${XDG_STATE_HOME:-$HOME/.local/state}/mcp-gateway"
role_login() { echo "mcp-role/$1"; } # the name of a role's key in msb's store

# Whether this Mac's gateway has a key for a role that a box can be given.
role_in_box() { grep -q "^$1 true " "$state/hashes" 2>/dev/null; } # role
