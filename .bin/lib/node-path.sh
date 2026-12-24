# Sourced (sh or zsh), for what Rex starts by itself: puts Node on PATH where it
# comes only from nvm. nvm is set up in .zshrc, which such a program never reads,
# so without this a board runner has no node or npm. A node already on PATH stays
# the one used, and nvm's folder goes last. nvm's default is looked up each time,
# so a new Node counts from the next start. Never fails; does nothing without nvm.
_nvm=${NVM_DIR:-$HOME/.nvm}
if ! command -v node >/dev/null 2>&1 && [ -d "$_nvm/versions/node" ]; then
  # "default" can name another alias ("lts/*", then "lts/krypton"), and that a version.
  _v=default _n=0
  while [ "$_n" -lt 5 ] && [ -f "$_nvm/alias/$_v" ]; do
    _v=$(head -n 1 "$_nvm/alias/$_v")
    _n=$((_n + 1))
  done
  _v=${_v#v}
  # The version itself; or the newest installed of "24" or "24.18"; or, for one that
  # isn't installed ("node", an LTS that came out since), the newest there is.
  for _want in "$_v" ""; do
    _found=$(ls "$_nvm/versions/node" | sed -n 's/^v//p' | sort -t. -k1,1n -k2,2n -k3,3n |
      awk -v w="$_want" 'w == "" || $0 == w || index($0, w ".") == 1 { l = $0 } END { print l }')
    [ -n "$_found" ] && [ -x "$_nvm/versions/node/v$_found/bin/node" ] && break
    _found=
  done
  [ -n "$_found" ] && PATH="$PATH:$_nvm/versions/node/v$_found/bin" && export PATH
fi
unset _nvm _v _n _want _found
:
