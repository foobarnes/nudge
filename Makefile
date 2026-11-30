SHELL := /bin/bash
.DEFAULT_GOAL := help

PACKAGE_DIR := Packages/NudgeKit
APP_NAME    := Nudge
# Debug builds are a separate app, "Nudge Dev" (its own bundle ID), so they never touch the installed release.
# Bundle and process names come from PRODUCT_NAME / EXECUTABLE_NAME in project.yml.
DEV_BUNDLE  := Nudge Dev
DEV_PROCESS := Nudge PRs Dev
DERIVED     := $(PWD)/DerivedData
DEV_APP     := $(DERIVED)/Build/Products/Debug/$(DEV_BUNDLE).app
# Each worktree's dev build is its own instance: its own bundle ID (so its own settings) and its own menu bar tag.
# Defaults to the worktree folder name, cleaned to the characters a bundle ID allows.
INSTANCE    ?= $(shell printf %s "$(notdir $(CURDIR))" | tr -c 'A-Za-z0-9-' '-')
# Optional free-text name for this run, shown in the menu bar instead of the instance (e.g. LABEL="pill snap fix").
LABEL       ?=
ARGS        ?=

.PHONY: help bootstrap gen build test run stop stop-all dmg clean

help: ## Show this help
	@grep -hE '^[a-zA-Z_-]+:.*?## ' $(MAKEFILE_LIST) | awk 'BEGIN{FS=":.*?## "}{printf "  \033[36m%-12s\033[0m %s\n", $$1, $$2}'

bootstrap: ## Install tooling and generate the Xcode project
	brew bundle --file=Brewfile
	$(MAKE) gen

gen: ## Generate Nudge.xcodeproj from project.yml
	@xcodegen generate --spec project.yml --quiet && echo "Generated $(APP_NAME).xcodeproj"

build: gen ## Build the dev app (Debug)
	xcodebuild -project $(APP_NAME).xcodeproj -scheme $(APP_NAME) -configuration Debug -derivedDataPath $(DERIVED) -quiet build \
		NUDGE_INSTANCE=$(INSTANCE)

test: ## Run the package test suite
	cd $(PACKAGE_DIR) && swift test

# Without LABEL, asks for one in a terminal (Enter skips) before the build, so you can walk away while it builds.
# Never asks when stdin isn't a terminal, so an agent's background `make run` doesn't block.
run: ## Build and run this worktree's dev app in the foreground, with LABEL="..." and ARGS; Ctrl-C quits
	@label="$(LABEL)"; \
	if [ -z "$$label" ] && [ -t 0 ]; then read -r -p "Name this run (optional, Enter to skip): " label; fi; \
	$(MAKE) --no-print-directory build stop && \
	{ "$(DEV_APP)/Contents/MacOS/$(DEV_PROCESS)" $${label:+-NudgeLabel "$$label"} $(ARGS) || true; }

stop: ## Quit this worktree's dev build (never other worktrees' or the installed release)
	@# Anchored: a running `make run` shell has the app's path in its command line too, and must not match.
	@pkill -f "^$(DEV_APP)/Contents/MacOS/" && echo "Stopped the $(INSTANCE) dev build" || true

stop-all: ## Quit every running dev build, from any worktree (never the installed release)
	@pkill -x "$(DEV_PROCESS)" && echo "Stopped running dev builds" || true

dmg: gen ## Build Release into build/ and package an unsigned build/Nudge.dmg (doesn't install or launch)
	xcodebuild -project $(APP_NAME).xcodeproj -scheme $(APP_NAME) -configuration Release -derivedDataPath $(PWD)/build/DerivedData -quiet build
	scripts/make-dmg.sh "$(PWD)/build/DerivedData/Build/Products/Release/$(APP_NAME).app" $(PWD)/build/$(APP_NAME).dmg

clean: stop ## Quit dev builds, then remove build output and the generated project
	rm -rf $(DERIVED) $(APP_NAME).xcodeproj $(PACKAGE_DIR)/.build
