#!/usr/bin/env bash
# Render the template with defaults and exercise the generated build.
#
#   tests/run.sh            (needs copier, openscad, make, python3, git)
#
# Uses the working tree of this repo (uncommitted changes included).
set -euo pipefail

# TEMPLATE: render another template (e.g. a child of this one) instead.
repo=${TEMPLATE:-$(cd "$(dirname "$0")/.." && pwd)}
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

# `make 3mf` must not rewrite a project whose meshes didn't change
echo "== 3mf update leaves unchanged projects alone"
python3 -I - "$work/tpl.3mf" <<'EOF'
import sys, zipfile
with zipfile.ZipFile(sys.argv[1], "w") as z:
    z.writestr("Metadata/project_settings.config", '{"printable_area": ["0x0", "220x0", "220x220", "0x220"]}')
    z.writestr("3D/3dmodel.model", "<model/>")
EOF
python3 -I tools/orca3mf.py create models/example.3mf --template "$work/tpl.3mf" models/example.stl >/dev/null
before=$(md5sum <models/example.3mf)
make 3mf | grep -q 'up to date' || { echo "update should report up to date"; exit 1; }
test "$(md5sum <models/example.3mf)" = "$before" || { echo "unchanged 3mf was rewritten"; exit 1; }
sed -i 's/^box_h = 25;/box_h = 30;/' scad/params.scad
make 3mf | grep -q '^updated' || { echo "changed mesh not refreshed"; exit 1; }
test "$(md5sum <models/example.3mf)" != "$before" || { echo "changed mesh not written"; exit 1; }
echo "3mf OK"

echo "== without example"
p=$work/bare
render "$p" -d include_example=false -d license=none
cd "$p"
test ! -e LICENSE && test ! -e scad/params.scad
make list
make check

# Re-applying the template keeps project-owned files and restores
# template-owned ones (including scad/CLAUDE.md, which shares a basename
# with the project-owned root CLAUDE.md)
echo "== recopy: project files kept, template files restored"
p=$work/recopy
render "$p"
cd "$p"
for f in CLAUDE.md README.md parts.mk scad/params.scad; do echo "# local edit" >>"$f"; done
for f in scad/CLAUDE.md Makefile; do echo "# local edit" >>"$f"; done
copier recopy --quiet --defaults --overwrite --vcs-ref=HEAD 2>/dev/null
for f in CLAUDE.md README.md parts.mk scad/params.scad; do
  tail -1 "$f" | grep -q '# local edit' || { echo "$f: project edit was overwritten"; exit 1; }
done
for f in scad/CLAUDE.md Makefile; do
  ! tail -1 "$f" | grep -q '# local edit' || { echo "$f: template file was not restored"; exit 1; }
done
echo "ownership OK"

# `copier update` leaves project-owned files alone: a deleted starter stays
# deleted, edits are kept, and turning include_example off deletes nothing.
# Template-owned files still update. Needs a tagged template commit, so the
# working tree is committed into a copy of the repo.
echo "== update: project files neither recreated nor deleted"
g() { git -c user.name=test -c user.email=test@example.com "$@"; }
t=$work/tpl
cp -a "$repo" "$t"
g -C "$t" add -A && g -C "$t" commit -q --allow-empty -m wip && g -C "$t" tag v99.0.0
p=$work/updated
copier copy --quiet --defaults --vcs-ref=v99.0.0 "$t" "$p"
cd "$p"
g init -q && g add -A && g commit -qm init
rm scad/example.scad
echo "// local edit" >>scad/params.scad
g commit -qam edit
echo "# v99.0.1" >>"$t/template/.gitignore"
g -C "$t" commit -qam v99.0.1 && g -C "$t" tag v99.0.1
copier update --quiet --defaults --vcs-ref=v99.0.1 2>/dev/null
test ! -e scad/example.scad || { echo "deleted starter was recreated"; exit 1; }
tail -1 scad/params.scad | grep -q '// local edit' || { echo "project edit was lost"; exit 1; }
tail -1 .gitignore | grep -q '# v99.0.1' || { echo "template file was not updated"; exit 1; }
g commit -qam update
copier update --quiet --defaults --vcs-ref=v99.0.1 -d include_example=false 2>/dev/null
test "$(git status --porcelain)" = " M .copier-answers.yml" || { git status --short; echo "include_example=false touched project files"; exit 1; }
echo "update OK"

echo "== monorepo"
m=$work/mono
render "$m" -d layout=monorepo -d license=none
cd "$m"
test -f OPENSCAD.md && test -f tools/scad.mk && test ! -e scad && test ! -e parts.mk
grep -q '@OPENSCAD.md' CLAUDE.md
# Two projects, one nested inside the other, built from the single-layout example
mkdir -p area/box/scad area/box/nested/scad
cp "$work"/with-example/scad/{params,common,example}.scad area/box/scad/
sed -i '/undefined_module_xyz/d; s/^box_h = 25;/box_h = 20;/' area/box/scad/*.scad
cp area/box/scad/{params,common,example}.scad area/box/nested/scad/
cat >area/box/nested/parts.mk <<'EOF'
VARIANTS += example_tall
example_tall_SRC  := example
example_tall_ARGS := -D box_h=40
EOF
test "$(make -s projects | tr '\n' ' ')" = "area/box area/box/nested "
make
test -s area/box/models/example.stl && test -s area/box/nested/models/example_tall.stl
make check
make verify
list_out=$(make -s list); printf "%s\n" "$list_out" | grep -q example_tall
# One project
make clean >/dev/null && make area/box/nested >/dev/null
test -s area/box/nested/models/example.stl && test ! -e area/box/models/example.stl
make >/dev/null
# A failing project doesn't stop the others, and the run fails
echo 'undefined_module_xyz();' >>area/box/scad/example.scad
out=$(make -B 2>&1) && { echo "monorepo build should have failed"; exit 1; }
printf '%s\n' "$out" | grep -q 'FAILED (all): area/box$' || { printf '%s\n' "$out"; echo "failure not reported"; exit 1; }
test -s area/box/nested/models/example_tall.stl
echo "monorepo OK"

echo "ALL OK"
