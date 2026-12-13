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
	$(BEND) PROOF.bend
	$(BEND) SYNC_PROOF.bend
	$(BEND) tests.bend
	$(BEND) tests/cleanup.bend

verify:
	$(BEND) PROOF.bend --verdict
	$(BEND) SYNC_PROOF.bend --verdict
	$(BEND) tests.bend
	$(BEND) tests/cleanup.bend

mutation:
	bash tests/mutation.sh "$(BEND)"

demo:
	$(BEND) example.bend

build: bin/git-inn

bin/git-inn: $(wildcard *.bend) Makefile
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
integration-cli:
	bash tests/integration.sh "$(CLI)"
	bash tests/sync.sh "$(CLI)"
	bash tests/fetch.sh "$(CLI)"
	bash tests/migrations.sh "$(CLI)"
	bash tests/import.sh "$(CLI)"
	bash tests/views.sh "$(CLI)"
	bash tests/discovery.sh "$(CLI)"
	bash tests/zones.sh "$(CLI)"
	python3 tests/watch.py "$(CLI)"
