# Build one project's printable STLs in models/ from its OpenSCAD sources in scad/.
#
# Managed by the copier-scad template: `copier update` overwrites this file.
# Put project-specific settings and rules in the project's parts.mk instead.
#
# Run from the project directory. The repo Makefile includes this file
# (single-project repo) or runs it once per project (monorepo):
#   make -C <project> -f <repo>/tools/scad.mk <target>
#
#   make              re-export any STL whose sources changed
#   make -B           re-export every STL
#   make check        build every part and evaluate the assemblies; fail on any warning
#   make verify       rebuild every STL and fail if its geometry differs from the committed one
#   make 3mf          refresh the meshes in models/*.3mf slicer projects from the STLs
#   make deps         fetch external libraries (hook: add prerequisites in parts.mk)
#   make list         print the parts, variants and assemblies
#   make clean        remove generated STLs and build/
#
# Every .scad directly in scad/ is a part (exported to models/<name>.stl)
# unless it is listed in NON_PARTS. Parts are exported with --hardwarnings, so
# a missing include, unknown variable/module, failed assert or non-manifold
# result fails the build instead of silently producing a broken STL.
#
# Dependencies come from OpenSCAD itself (-d depfiles in build/deps/), so a
# part only rebuilds when a file it actually includes/uses changes.

# Directory holding compare_stls.py / orca3mf.py (this file's directory)
# (expanded now, before parts.mk and depfiles are appended to MAKEFILE_LIST)
SCAD_MK        := $(abspath $(lastword $(MAKEFILE_LIST)))
ifndef SCAD_TOOLS
SCAD_TOOLS     := $(patsubst %/,%,$(dir $(SCAD_MK)))
endif

OPENSCAD       ?= openscad
PYTHON         ?= python3
OPENSCAD_FLAGS ?= --backend=manifold
EXPORT_FORMAT  ?= binstl

SCAD_DIR   := scad
MODELS_DIR := models
DEPS_DIR   := build/deps

# Top-level .scad files that are not printable parts
NON_PARTS := params common assembly

# Files evaluated by `make check` (to CSG, no full render)
ASSEMBLIES := $(wildcard $(SCAD_DIR)/assembly.scad)

# Extended regex: warnings matching it are ignored by `make check`
# (e.g. noise from a third-party library). Empty = ignore nothing.
CHECK_IGNORE :=

# Variants: one source exported several times with -D overrides.
#   VARIANTS += plunger_with_disc
#   plunger_with_disc_SRC  := plunger
#   plunger_with_disc_ARGS := -D disc_indent_enabled=true
VARIANTS :=

-include parts.mk

PARTS ?= $(filter-out $(NON_PARTS),$(basename $(notdir $(wildcard $(SCAD_DIR)/*.scad))))
STLS  := $(PARTS:%=$(MODELS_DIR)/%.stl) $(VARIANTS:%=$(MODELS_DIR)/%.stl)

# Extensions from child templates (e.g. copier-kicad-scad): extra rules,
# targets and prerequisites, appended without forking this file.
-include $(sort $(wildcard $(SCAD_TOOLS)/scad.d/*.mk))

EXPORT = $(OPENSCAD) $(OPENSCAD_FLAGS) --hardwarnings -q --export-format=$(EXPORT_FORMAT)

.PHONY: all check check-assemblies verify 3mf deps list clean
.DEFAULT_GOAL := all

all: $(STLS)

$(MODELS_DIR)/%.stl: $(SCAD_DIR)/%.scad | $(MODELS_DIR) $(DEPS_DIR)
	$(EXPORT) -d $(DEPS_DIR)/$*.d -o $@ $<

define variant_rule
$(MODELS_DIR)/$(1).stl: $(SCAD_DIR)/$$($(1)_SRC).scad | $(MODELS_DIR) $(DEPS_DIR)
	$$(EXPORT) $$($(1)_ARGS) -d $(DEPS_DIR)/$(1).d -o $$@ $$<
endef
$(foreach v,$(VARIANTS),$(eval $(call variant_rule,$(v))))

$(MODELS_DIR) $(DEPS_DIR):
	mkdir -p $@

-include $(wildcard $(DEPS_DIR)/*.d)

check: all check-assemblies

# Evaluating to CSG runs all the module/variable code (so unknown variables,
# modules, includes and asserts are reported) without the cost of a render.
check-assemblies:
	@set -e; for f in $(ASSEMBLIES); do \
	  tmp=$$(mktemp --suffix=.csg); \
	  status=0; out=$$($(OPENSCAD) -o $$tmp $$f 2>&1) || status=$$?; rm -f $$tmp; \
	  warn=$$(printf '%s\n' "$$out" | grep -E 'WARNING|ERROR' $(if $(CHECK_IGNORE),| grep -vE '$(CHECK_IGNORE)') || true); \
	  if [ $$status -ne 0 ] || [ -n "$$warn" ]; then printf '%s\n' "$$out"; echo "$$f: FAILED"; exit 1; fi; \
	  echo "$$f: OK"; \
	done

# Geometry comparison rather than byte comparison: different OpenSCAD builds
# triangulate the same part differently. In CI the working tree is the
# commit, so this catches STLs that weren't re-exported after a source change.
verify:
	rm -rf build/committed
	mkdir -p build/committed
	cp $(MODELS_DIR)/*.stl build/committed/ 2>/dev/null || true
	$(MAKE) --no-print-directory -f $(SCAD_MK) -B all
	$(PYTHON) -I $(SCAD_TOOLS)/compare_stls.py build/committed $(MODELS_DIR)

3mf: all
	@for p in $(wildcard $(MODELS_DIR)/*.3mf); do $(PYTHON) -I $(SCAD_TOOLS)/orca3mf.py update $$p || exit 1; done

deps:

list:
	@echo "parts:      $(PARTS)"
	@echo "variants:   $(VARIANTS)"
	@echo "assemblies: $(ASSEMBLIES)"

clean:
	rm -f $(STLS)
	rm -rf build
