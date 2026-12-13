BEND ?= $(if $(wildcard .tools/bin/bend),.tools/bin/bend,bend)
ifneq ($(wildcard .tools/bin/bendtt),)
export BENDTT ?= $(CURDIR)/.tools/bin/bendtt
endif
export BEND_NO_TELEMETRY = 1

PREFIX ?= $(HOME)/.local
DESTDIR ?=
REFERENCE_CLI ?=

.PHONY: mutation test verify demo build install integration integration-native integration-cli compare

test:
	$(BEND) proofs/PROOF.bend
	$(BEND) proofs/SYNC_PROOF.bend
	$(BEND) proofs/SESSION_PROOF.bend
	$(BEND) tests/tests.bend
	$(BEND) tests/session.bend
	$(BEND) tests/cleanup.bend

verify:
	$(BEND) proofs/PROOF.bend --verdict
	$(BEND) proofs/SYNC_PROOF.bend --verdict
	$(BEND) proofs/SESSION_PROOF.bend --verdict
	$(BEND) tests/tests.bend
	$(BEND) tests/session.bend
	$(BEND) tests/cleanup.bend

mutation:
	bash tests/mutation.sh "$(BEND)"

demo:
	$(BEND) tests/example.bend

build: bin/git-inn

RUNTIME_DIRS := application cli domain git storage terminal
RUNTIME := main.bend $(shell find $(RUNTIME_DIRS) -type f -name '*.bend')

bin/git-inn: $(RUNTIME) Makefile
	mkdir -p bin
	PATH="$(CURDIR)/.tools/bin:$$PATH" $(BEND) main.bend -o $@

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
SUITES := integration sessions session-integrity sync fetch migrations import views discovery zones watch policies setup expand recovery instructions sandbox room
CHECKS := $(addprefix check-,$(SUITES))
.PHONY: $(CHECKS)

integration-cli: $(CHECKS)

check-watch:
	python3 tests/watch.py "$(CLI)"

$(filter-out check-watch,$(CHECKS)): check-%:
	bash "tests/$*.sh" "$(CLI)"

.PHONY: sandbox
sandbox: build
	python3 tests/sandbox.py
