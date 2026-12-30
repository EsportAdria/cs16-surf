#!/usr/bin/env bash
# Compiles the plugin and builds the release zip a CS 1.6 server installs from the panel.
# Usage: scripts/build-release.sh <game server image> <version> <output dir>
# The image brings AMX Mod X, ReAPI's includes and the 32-bit libraries the compiler needs.
set -euo pipefail
image=$1 version=$2; mkdir -p "$3"; out=$(realpath "$3")
root=$(realpath "$(dirname "$0")/..")
stage=$(mktemp -d); trap 'rm -rf "$stage"' EXIT
cp -r "$root/cstrike/addons" "$stage/"
base=$stage/addons/amxmodx
mkdir -p "$base/plugins" "$base/scripting/ea_surf"
cp "$root/LICENSE" "$base/scripting/ea_surf/"
docker run --rm --user "$(id -u):$(id -g)" -v "$base:/plugin" --entrypoint /bin/bash "$image" -ec '
  cp -r /opt/cs16-addons/addons/amxmodx/scripting /tmp/compiler
  cp /plugin/scripting/ea_surf.sma /tmp/compiler/
  cd /tmp/compiler
  ./amxxpc ea_surf.sma -o/plugin/plugins/ea_surf.amxx
  [ -s /plugin/plugins/ea_surf.amxx ]'
find "$stage" -exec touch -d "@$(git -C "$root" log -1 --format=%ct)" {} +
zip=$out/cs16-surf-$version.zip; rm -f "$zip"
cd "$stage" && find addons -type f | LC_ALL=C sort | zip -q -X "$zip" -@
sha256sum "$zip"; stat -c %s "$zip"
