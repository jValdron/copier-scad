# Project-specific build settings, included by the Makefile.
# Owned by this project: `copier update` leaves it alone.
#
# Every scad/*.scad not in NON_PARTS is exported automatically. Examples:
#
#   NON_PARTS += helpers                    # scad/helpers.scad is not a part
#   ASSEMBLIES += scad/exploded.scad        # also evaluate this in `make check`
#   CHECK_IGNORE := libraries/|\.bolts/     # ignore warnings from third-party libs
#
#   # Export one source several ways with -D overrides
#   VARIANTS += plunger_with_disc
#   plunger_with_disc_SRC  := plunger
#   plunger_with_disc_ARGS := -D disc_indent_enabled=true
#
#   # External library, fetched by `make deps` (CI runs it before building)
#   export OPENSCADPATH := $(CURDIR)/.libs$(if $(OPENSCADPATH),:$(OPENSCADPATH))
#   deps: .libs/BOLTS.scad
#   .libs/BOLTS.scad:
#   	...curl + sha256sum -c + tar...
