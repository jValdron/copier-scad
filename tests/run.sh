#!/usr/bin/env bash
# Render the template with defaults and exercise the generated build.
#
#   tests/run.sh            (needs copier, openscad, make, python3, git)
#
# Uses the working tree of this repo (uncommitted changes included).
set -euo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

render() { # dest [extra copier args...]
  local dest=$1; shift
  copier copy --quiet --defaults --vcs-ref=HEAD "$@" "$repo" "$dest" 2>/dev/null \
    || copier copy --quiet --defaults "$@" "$repo" "$dest"
}

echo "== with example"
p=$work/with-example
render "$p"
cd "$p"
test -f LICENSE && test -f scad/CLAUDE.md && test -f .copier-answers.yml
make list
make check
test -s models/example.stl
make verify

# A stale STL must fail verify
echo "== stale STL is caught"
sed -i 's/^box_h = 20;/box_h = 25;/' scad/params.scad
cp models/example.stl build/stale.stl
make -s >/dev/null
cp build/stale.stl models/example.stl
if make verify >/dev/null 2>&1; then echo "verify should have failed"; exit 1; fi
echo "verify failed as expected"

# A warning must fail the build
echo "== warnings fail the build"
echo 'undefined_module_xyz();' >>scad/example.scad
if make -B >/dev/null 2>&1; then echo "build should have failed on warning"; exit 1; fi
echo "build failed as expected"

# Variants from parts.mk
echo "== variants"
sed -i '/undefined_module_xyz/d' scad/example.scad
cat >>parts.mk <<'EOF'
VARIANTS += example_tall
example_tall_SRC  := example
example_tall_ARGS := -D box_h=40
EOF
make
test -s models/example_tall.stl

echo "== without example"
p=$work/bare
render "$p" -d include_example=false -d license=none
cd "$p"
test ! -e LICENSE && test ! -e scad/params.scad
make list
make check

echo "ALL OK"
