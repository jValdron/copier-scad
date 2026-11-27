# scad-copier

A [Copier](https://copier.readthedocs.io/) template for OpenSCAD projects: sources in `scad/`, printable STLs in `models/`, a Makefile that exports and verifies them, and GitHub Actions CI that fails when a committed STL is stale or a part emits a warning.

## Use it

```sh
copier copy ~/dev/scad-copier my-project          # or gh:jValdron/scad-copier once pushed
cd my-project && git init && make check
```

Pull later template changes (Makefile, tools, CI, scad conventions) into a project:

```sh
copier update            # from inside the project; needs a tagged template commit
```

## What a project gets

| Path | Owner | What it is |
|---|---|---|
| `Makefile` | template | `make`, `check`, `verify`, `3mf`, `deps`, `list`, `clean` |
| `parts.mk` | project | `NON_PARTS`, variants (`-D` overrides), extra assemblies, library fetching |
| `scad/CLAUDE.md` | template | OpenSCAD layout, style and printing conventions (imported by `CLAUDE.md`) |
| `CLAUDE.md`, `README.md`, `LICENSE` | project | Written once, then yours |
| `scad/{params,common,example,assembly}.scad` | project | Optional starter (`include_example`) |
| `tools/compare_stls.py` | template | Geometry diff (bbox + volume) between two STL dirs |
| `tools/orca3mf.py` | template | Create / refresh OrcaSlicer `.3mf` projects from STLs |
| `tools/install-openscad.sh` | template | Installs the latest OpenSCAD nightly AppImage (CI) |
| `.github/workflows/build.yml` | template | `make deps verify check-assemblies`, uploads STLs |

"Project"-owned files are listed in `_skip_if_exists` in `copier.yml`, so `copier update` never overwrites them. Everything else is refreshed on update; change it here, not in the project.

## Build behaviour

- Every `scad/*.scad` not in `NON_PARTS` (default `params common assembly`) is a part, exported to `models/<name>.stl`.
- Exports use `--backend=manifold --hardwarnings --export-format=binstl`: any warning, failed `assert()` or non-manifold result fails the build, and binary STLs are ~5× smaller in git.
- Dependencies come from OpenSCAD's own `-d` depfiles, so a part rebuilds only when something it includes or uses changes.
- `make verify` rebuilds everything and compares geometry, not bytes, with the STLs on disk; different OpenSCAD builds triangulate differently.

## Developing the template

```sh
tests/run.sh     # renders the template (working tree, dirty changes included) and runs the generated build
```

Tag releases (`git tag v0.2.0`) so projects can `copier update` to them.
