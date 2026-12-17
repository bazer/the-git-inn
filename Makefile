BEND ?= $(if $(wildcard .tools/bin/bend),.tools/bin/bend,bend)
ifneq ($(wildcard .tools/bin/bendtt),)
export BENDTT ?= $(CURDIR)/.tools/bin/bendtt
endif
export BEND_NO_TELEMETRY = 1

PREFIX ?= $(HOME)/.local
DESTDIR ?=
REFERENCE_CLI ?=

.PHONY: mutation test verify demo build install integration integration-native integration-cli compare

test: properties
	$(BEND) proofs/PROOF.bend
	$(BEND) proofs/SYNC_PROOF.bend
	$(BEND) proofs/SESSION_PROOF.bend
	$(BEND) tests/tests.bend
	$(BEND) tests/session.bend
	$(BEND) tests/cleanup.bend

verify: properties
	$(BEND) proofs/PROOF.bend --verdict
	$(BEND) proofs/SYNC_PROOF.bend --verdict
	$(BEND) proofs/SESSION_PROOF.bend --verdict
	$(BEND) tests/tests.bend
	$(BEND) tests/session.bend
	$(BEND) tests/cleanup.bend

.PHONY: properties replay-properties property-mutation
properties:
	$(BEND) tests/properties.bend

replay-properties:
	$(BEND) tests/properties.bend -- "$$STEPS"

property-mutation:
	bash tests/property-mutation.sh "$(BEND)"

mutation:
	bash tests/mutation.sh "$(BEND)"

demo:
	$(BEND) tests/example.bend

build: bin/git-inn

RUNTIME := $(shell find src -type f -name '*.bend')

.PHONY: FORCE
bin/identity: FORCE
	mkdir -p bin
	sh scripts/identity.sh "$(BEND)" >$@.tmp
	cmp -s $@.tmp $@ || mv $@.tmp $@
	rm -f $@.tmp

bin/git-inn: $(RUNTIME) Makefile scripts/native.sh bin/identity
	PATH="$(CURDIR)/.tools/bin:$$PATH" bash scripts/native.sh "$(BEND)" $(RUNTIME)

install: build
	install -Dm755 bin/git-inn "$(DESTDIR)$(PREFIX)/bin/git-inn"

compare: build
	bash tests/compare.sh ./bin/git-inn "$(REFERENCE_CLI)"

integration:
	$(MAKE) integration-cli CLI=./git-inn

integration-native: build
	bash tests/install.sh
	$(MAKE) integration-cli CLI=./bin/git-inn

CLI ?= ./git-inn
# Source CI assigns these round-robin. Separate the room and cleanup fixtures.
SUITES := integration sessions session-integrity sync fetch migrations import views discovery zones watch policies setup expand recovery instructions sandbox room t3 output maintenance cli set-sync cleanup helpers inspection return-locks
CHECKS := $(addprefix check-,$(SUITES))
.PHONY: $(CHECKS) list-suites

list-suites:
	@printf '%s\n' $(SUITES)

# Start real-time terminal and synchronization fixtures before shorter tests.
LONG_CHECKS := check-watch check-set-sync check-maintenance check-sessions check-cleanup check-room check-return-locks
integration-cli: $(filter $(LONG_CHECKS),$(CHECKS)) $(filter-out $(LONG_CHECKS),$(CHECKS))

# The native CI runner can emit its JS reference alongside other suites.
# Only the cross-runtime view comparison needs to wait for this build.
ifneq (,$(filter ci-reference,$(MAKECMDGOALS)))
.PHONY: ci-reference
ci-reference:
	mkdir -p bin
	$(BEND) src/main.bend -o bin/source.js
	./tests/git-inn --help >/dev/null

check-views: ci-reference
check-views: export INN_TEST_REFERENCE := $(CURDIR)/tests/git-inn
endif

check-watch:
	python3 tests/watch.py "$(CLI)"

$(filter-out check-watch,$(CHECKS)): check-%:
	bash "tests/$*.sh" "$(CLI)"

.PHONY: sandbox
sandbox: build
	python3 tests/sandbox.py

.PHONY: check-version
check-version: build
	bash tests/version.sh "$(BEND)"

.PHONY: package check-package
TAG ?= v$(shell cat VERSION)
REVISION ?= $(shell git rev-parse HEAD)
package: build
	bash scripts/package.sh "$(TAG)" "$(REVISION)" "$(BEND)"

check-package: build
	bash tests/package.sh "$(BEND)"

# Opt-in experiment. Keep cli and its generators out of the shipped binary.
.PHONY: check-cli-probe
check-cli-probe: bin/cli-probe
	bash tests/cli-probe.sh ./bin/cli-probe

bin/cli-probe: experiments/cli/main.bend
	mkdir -p bin
	PATH="$(CURDIR)/.tools/bin:$$PATH" $(BEND) $< -o $@

# Separate experiment. Keep MCP imports outside the CLI source tree.
.PHONY: build-mcp check-mcp
build-mcp: bin/mcp.js

bin/mcp.js: $(wildcard experiments/mcp/*.bend) $(RUNTIME)
	mkdir -p bin
	$(BEND) experiments/mcp/main.bend -o $@

check-mcp: build
	$(MAKE) build-mcp
	python3 tests/mcp.py

.PHONY: check-completions check-vocabulary
check-vocabulary:
	mkdir -p bin
	$(BEND) scripts/completion-vocabulary.bend >bin/completion-vocabulary
	sed -n '/^# BEGIN GENERATED$$/,/^# END GENERATED$$/{ /^#/!p; }' completions/candidates.bash | cmp - bin/completion-vocabulary

check-completions: check-vocabulary
	bash tests/completions.sh "$(CLI)"

.PHONY: check-source-cache
check-source-cache:
	python3 tests/source-cache.py

.PHONY: check-docs
check-docs: build
	python3 tests/docs.py ./bin/git-inn
