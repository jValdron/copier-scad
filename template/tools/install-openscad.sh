#!/usr/bin/env bash
# Install the newest OpenSCAD nightly AppImage (CI helper).
#
# Ubuntu's packaged OpenSCAD is from 2021 (no manifold backend), so use a
# nightly snapshot. Old snapshots get pruned from files.openscad.org, so this
# picks whatever is newest rather than pinning one. `make verify` compares
# geometry, not bytes, so a different OpenSCAD build doesn't cause false
# failures.
#
# Prints OPENSCAD=... and QT_QPA_PLATFORM=... lines; in GitHub Actions they
# are appended to $GITHUB_ENV.
set -euo pipefail

dest=${RUNNER_TEMP:-${TMPDIR:-/tmp}}/openscad

# Runtime libraries the AppImage needs (Debian/Ubuntu runners)
if command -v apt-get >/dev/null; then
  sudo=$([ "$(id -u)" = 0 ] || echo sudo)
  $sudo apt-get update -qq
  $sudo apt-get install -y -qq libgl1 libegl1 libopengl0 libglu1-mesa libfontconfig1 >/dev/null
fi

name=$(curl -fsSL https://files.openscad.org/snapshots/ \
  | grep -oE 'OpenSCAD-[0-9]{4}\.[0-9]{2}\.[0-9]{2}-x86_64\.AppImage' | sort -uV | tail -1)
echo "Using $name" >&2

mkdir -p "$dest"
cd "$dest"
curl -fsSLo openscad.AppImage "https://files.openscad.org/snapshots/$name"
chmod +x openscad.AppImage
./openscad.AppImage --appimage-extract >/dev/null

env_lines="OPENSCAD=$dest/squashfs-root/AppRun
QT_QPA_PLATFORM=offscreen"
echo "$env_lines"
if [ -n "${GITHUB_ENV:-}" ]; then
  echo "$env_lines" >>"$GITHUB_ENV"
fi
