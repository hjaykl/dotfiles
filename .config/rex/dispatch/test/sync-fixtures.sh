#!/bin/sh
# Copy the contracts' fixtures beside the Lua tests, with the commit they came from in VERSION.
# Never edit the copy: change the contracts and run this again.
#   DISPATCH_CONTRACTS   the contracts folder (default ~/Dev/dispatch/contracts)
# Left out: jobs/ and schedule/, which only the TypeScript app's tests read.
set -eu
from=${DISPATCH_CONTRACTS:-$HOME/Dev/dispatch/contracts}
here=$(cd "$(dirname "$0")" && pwd)
[ -f "$from/fixtures/runs/index.json" ] || { echo "no contracts at $from" >&2; exit 1; }
version=$(git -C "$from" rev-parse HEAD)
[ -z "$(git -C "$from" status --porcelain -- fixtures)" ] || version="$version with uncommitted changes"

new=$here/fixtures.new
rm -rf "$new"
mkdir "$new"
for part in README.md text-vectors.json runs rex reporters raw; do cp -R "$from/fixtures/$part" "$new/"; done
echo "$version" > "$new/VERSION"
rm -rf "$here/fixtures"
mv "$new" "$here/fixtures"
echo "fixtures from $version"
