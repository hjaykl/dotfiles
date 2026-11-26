# Reads this machine's settings (see settings.example). vb-as and agent-session load this
# file with `.`; it is not run by itself.
#
#   setting board_url              prints the value, or stops with a message if it is not set
#   setting rex_session board      prints the value, or "board" if it is not set
#
# The file is ~/.config/vb/settings. VB_SETTINGS names another one, for rehearsing against a
# throwaway board.
settings=${VB_SETTINGS:-$HOME/.config/vb/settings}
[ -r "$settings" ] || { echo "no settings file at $settings (see settings.example)" >&2; exit 2; }

setting() {
  _v=$(sed -n "s/^$1=//p" "$settings" | head -n 1 | sed 's/[[:space:]]*$//')
  [ -n "$_v" ] || _v=${2-}
  [ -n "$_v" ] || { echo "$settings has no line starting $1=" >&2; return 2; }
  case $_v in "~/"*) _v=$HOME/${_v#"~/"} ;; esac
  printf '%s\n' "$_v"
}

# `vb` is a Node program and a session is Claude Code. Rex's server, and a tab it opens, do
# not read ~/.zshrc, so neither is on their PATH the way it is in your own shell. Add the
# usual places. If node is still missing it came from nvm: use nvm's newest.
PATH="$HOME/.local/bin:/opt/homebrew/bin:$PATH"
if ! command -v node >/dev/null 2>&1; then
  _n=$(ls -d "$HOME"/.nvm/versions/node/*/bin 2>/dev/null | sort -V | tail -n 1)
  [ -n "$_n" ] && PATH="$_n:$PATH"
fi
export PATH
