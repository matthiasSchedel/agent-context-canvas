PROJECT := ContextCanvas/ContextCanvas.xcodeproj
SCHEME := ContextCanvas
CONFIGURATION ?= Debug
DESTINATION ?= platform=macOS
OPEN ?= open

XCODEBUILD := xcodebuild -project "$(PROJECT)" -scheme "$(SCHEME)" -configuration "$(CONFIGURATION)" -destination "$(DESTINATION)"

.PHONY: help build run test dmg

help:
	@echo "Available targets:"
	@echo "  make build    Build the app via xcodebuild"
	@echo "  make run      Open latest built app (builds first if needed)"
	@echo "  make test     Run tests if a test target exists"
	@echo "  make dmg      Build Release app and package a distributable DMG"

build:
	@$(XCODEBUILD) build

run:
	@APP_PATH=""; \
	for CANDIDATE in $$(ls -td $$HOME/Library/Developer/Xcode/DerivedData/ContextCanvas-*/Build/Products/$(CONFIGURATION)/ContextCanvas.app 2>/dev/null); do \
		if [ -x "$$CANDIDATE/Contents/MacOS/ContextCanvas" ]; then \
			APP_PATH="$$CANDIDATE"; \
			break; \
		fi; \
	done; \
	if [ -z "$$APP_PATH" ]; then \
		echo "No existing build found for $(CONFIGURATION); running make build..."; \
		$(MAKE) build; \
		for CANDIDATE in $$(ls -td $$HOME/Library/Developer/Xcode/DerivedData/ContextCanvas-*/Build/Products/$(CONFIGURATION)/ContextCanvas.app 2>/dev/null); do \
			if [ -x "$$CANDIDATE/Contents/MacOS/ContextCanvas" ]; then \
				APP_PATH="$$CANDIDATE"; \
				break; \
			fi; \
		done; \
	fi; \
	if [ -z "$$APP_PATH" ]; then \
		echo "Could not locate built app in DerivedData"; \
		exit 1; \
	fi; \
	if [ ! -d "$$APP_PATH" ]; then \
		echo "Built app not found at: $$APP_PATH"; \
		exit 1; \
	fi; \
	$(OPEN) "$$APP_PATH"

test:
	@if [ -f "ContextCanvas/Package.swift" ]; then \
		cd ContextCanvas && \
		mkdir -p .home .build/ModuleCache && \
		HOME=$$(pwd)/.home \
		CLANG_MODULE_CACHE_PATH=$$(pwd)/.build/ModuleCache \
		SWIFTPM_MODULECACHE_OVERRIDE=$$(pwd)/.build/ModuleCache \
		swift test --disable-sandbox; \
	elif xcodebuild -list -project "$(PROJECT)" | grep -qE 'Tests|UITests'; then \
		$(XCODEBUILD) test; \
	else \
		echo "No integration test harness found; skipping."; \
	fi

dmg:
	@./ContextCanvas/scripts/package_dmg.sh
