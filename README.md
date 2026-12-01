# copier-scad

A [Copier](https://copier.readthedocs.io/) template for OpenSCAD projects: sources in `scad/`, printable STLs in `models/`, a Makefile that exports and verifies them, and GitHub Actions CI that fails when a committed STL is stale or a part emits a warning.

Two layouts (the `layout` question):

- **single**: one project per repo, with `scad/` and `models/` at the root.
- **monorepo**: many projects in one repo. Any directory with a `scad/` subdirectory is a project (`<project>/scad/` → `<project>/models/`), and projects can nest. The root `make` runs every project, or one (`make flyball/shagger`).

## Use it

```sh
copier copy gh:jValdron/copier-scad my-project    # or a local checkout path
cd my-project && git init && make check
```

Pull later template changes (Makefile, tools, CI, scad conventions) into a project:

```sh
copier update            # from inside the project; needs a tagged template commit
```

## What a project gets

| Path | Owner | What it is |
|---|---|---|
| `Makefile` | template | `make`, `check`, `verify`, `3mf`, `deps`, `list`, `clean` (monorepo: run in every project, plus `make <project>` and `make projects`) |
| `tools/scad.mk` | template | The per-project build rules the `Makefile` includes (single) or runs in each project (monorepo) |
| `parts.mk` / `<project>/parts.mk` | project | `NON_PARTS`, variants (`-D` overrides), extra assemblies, library fetching. Optional per project in a monorepo. |
| `scad/CLAUDE.md` / `OPENSCAD.md` | template | OpenSCAD layout, style and printing conventions, imported by `CLAUDE.md` (single / monorepo) |
| `CLAUDE.md`, `README.md`, `LICENSE` | project | Written once, then yours |
| `scad/{params,common,example,assembly}.scad` | project | Optional starter (`include_example`, single layout only) |
| `tools/compare_stls.py` | template | Geometry diff (bbox + volume) between two STL dirs |
| `tools/orca3mf.py` | template | Create / refresh OrcaSlicer `.3mf` projects from STLs |
| `tools/install-openscad.sh` | template | Installs the latest OpenSCAD nightly AppImage (CI) |
| `.tool-versions` | template | Pins `copier` for asdf / mise, so `copier update` works in the project |
| `.github/workflows/build.yml` | template | `make deps verify check-assemblies`, uploads STLs |

"Project"-owned files are written by the first `copier copy` only: `copier.yml` lists them in `_skip_if_exists` (so `copier recopy` keeps them) and in `_exclude` on update, so `copier update` never overwrites, recreates or deletes them. Delete the starter files you don't want; they stay deleted. Everything else is refreshed on update; change it here, not in the project.

## Build behaviour

- Every `scad/*.scad` not in `NON_PARTS` (default `params common assembly`) is a part, exported to `models/<name>.stl`.
- Exports use `--backend=manifold --hardwarnings --export-format=binstl`: any warning, failed `assert()` or non-manifold result fails the build, and binary STLs are ~5× smaller in git.
- Dependencies come from OpenSCAD's own `-d` depfiles, so a part rebuilds only when something it includes or uses changes.
- `make verify` rebuilds everything and compares geometry, not bytes, with the STLs on disk; different OpenSCAD builds triangulate differently.

## Developing the template

```sh
tests/run.sh     # renders the template (working tree, dirty changes included) and runs the generated build
```

Text shared by several template files lives in `partials/` (outside `template/`, so it's never copied) and is pulled in with `{% include 'partials/...' %}`.

Child templates extend this one rather than forking it (e.g. [copier-kicad-scad](https://github.com/jValdron/copier-kicad-scad), which vendors this repo as a submodule):

- `tools/scad.mk` includes every `tools/scad.d/*.mk` after `STLS` is set, so a child can add targets, rules and prerequisites (`all: ...`, `verify: ...`, `$(STLS): | ...`).
- `TEMPLATE=<path> tests/run.sh` runs this suite against another template, so a child can check it still behaves like this one.

Tag releases (`git tag v0.2.0`) so projects can `copier update` to them.
