PREFIX ?= $(HOME)/.local
BINDIR ?= $(PREFIX)/bin
BINARY := .build/release/fmctl
SWIFT ?= /usr/bin/swift

.PHONY: buil
build: ## build the project
	$(SWIFT) build

.PHONY: release
release: ## build the project in release mode
	$(SWIFT) build -c release

.PHONY: test
test: ## run the tests
	$(SWIFT) test

.PHONY: install
install: release ## install the binary to $(BINDIR)
	mkdir -p "$(BINDIR)"
	install -m 755 "$(BINARY)" "$(BINDIR)/fmctl"
	@echo "Installed fmctl to $(BINDIR)/fmctl"
	@"$(BINDIR)/fmctl" --version

.PHONY: uninstall
uninstall: ## uninstall the binary from $(BINDIR)
	rm -f "$(BINDIR)/fmctl"

.PHONY: clean
clean: ## clean the build artifacts
	$(SWIFT) package clean

.PHONY: help
help: ## show this help
	@awk 'BEGIN {FS = ":.*?## "} /^[a-zA-Z_0-9-]+:.*?## / {printf "\033[36m%-20s\033[0m %s\n", $$1, $$2}' $(MAKEFILE_LIST) | sort

.DEFAULT_GOAL := help
