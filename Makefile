# rmcp-memex Makefile
# ============================================================================
# Service management, build, and maintenance targets
# Created by vetcoders (c)2026
# ============================================================================
#
# RAM DISK MODE (512GB workstation):
#   make ramdisk-up    - Create 50GB RAM disk, copy DB, start service
#   make ramdisk-down  - Sync to disk, unmount RAM disk, stop service
#   make snapshot      - Sync RAM disk to disk (backup)
#
# ============================================================================

SHELL := /bin/bash
BINARY := rmcp-memex
INSTALL_PATH := $(HOME)/.cargo/bin/$(BINARY)
LAUNCHD_LABEL := com.vetcoders.rmcp-memex
LEGACY_LABEL := ai.libraxis.rmcp-memex
LAUNCHD_PLIST := $(HOME)/Library/LaunchAgents/$(LAUNCHD_LABEL).plist

# Disk paths
DB_PATH_DISK := $(HOME)/.rmcp-servers/rmcp-memex/lancedb
ifeq ($(shell test ! -d "$(DB_PATH_DISK)" && test -d "$(HOME)/.ai-memories/lancedb" && echo legacy),legacy)
DB_PATH_DISK := $(HOME)/.ai-memories/lancedb
endif
LOG_DIR := $(HOME)/.rmcp-servers/rmcp-memex/logs
HTTP_PORT := 8987

# RAM disk config (50GB = 104857600 blocks of 512 bytes)
# Older snapshot loops keep polling MemexRAM even after a detach.
RAMDISK_NAME := MemexRAM-v2
LEGACY_MOUNT := /Volumes/MemexRAM
RAMDISK_SIZE_GB := 50
RAMDISK_BLOCKS := $(shell echo $$(($(RAMDISK_SIZE_GB) * 1024 * 1024 * 2)))
RAMDISK_MOUNT := /Volumes/$(RAMDISK_NAME)
DB_PATH_RAM := $(RAMDISK_MOUNT)/lancedb
ramdb = bash scripts/ramdisk-db.sh $(1) "$(RAMDISK_MOUNT)" "$(DB_PATH_DISK)" "$(DB_PATH_RAM)"

# Auto-detect: use RAM disk if mounted, otherwise disk
DB_PATH := $(shell if [ -d "$(RAMDISK_MOUNT)" ]; then echo "$(DB_PATH_RAM)"; else echo "$(DB_PATH_DISK)"; fi)

.PHONY: help build install start stop restart status logs health dashboard clean optimize \
        ramdisk-create ramdisk-load ramdisk-up ramdisk-down snapshot ramdisk-status auto-snapshot

# ============================================================================
# HELP
# ============================================================================

help: ## Show this help
	@echo "rmcp-memex Management"
	@echo "===================="
	@grep -E '^[a-zA-Z_-]+:.*?## .*$$' $(MAKEFILE_LIST) | sort | awk 'BEGIN {FS = ":.*?## "}; {printf "\033[36m%-15s\033[0m %s\n", $$1, $$2}'

# ============================================================================
# BUILD & INSTALL
# ============================================================================

build: ## Build release binary
	cargo build --release

install: build ## Build and install to ~/.cargo/bin
	@cp ./target/release/$(BINARY) $(INSTALL_PATH)
	@echo "Installed to $(INSTALL_PATH)"

# ============================================================================
# SERVICE MANAGEMENT (launchd)
# ============================================================================

.PHONY: check-legacy-volume check-service-db
check-legacy-volume:
	@if [ -d "$(LEGACY_MOUNT)" ]; then \
		echo "RAM disk: finish the legacy session before starting a new one" >&2; exit 1; \
	fi

check-service-db: check-legacy-volume
	@if [ -d "$(RAMDISK_MOUNT)" ]; then $(call ramdb,check); fi

start: check-service-db ## Start memex service via launchd
	@if lsof -i :$(HTTP_PORT) >/dev/null 2>&1; then \
		echo "Service already running on port $(HTTP_PORT)"; \
	else \
		label="$(LAUNCHD_LABEL)"; plist="$(LAUNCHD_PLIST)"; \
		legacy="$(HOME)/Library/LaunchAgents/$(LEGACY_LABEL).plist"; \
		if [ ! -f "$$plist" ] && [ -f "$$legacy" ]; then \
			label="$(LEGACY_LABEL)"; plist="$$legacy"; \
		fi; \
		launchctl bootstrap gui/$$(id -u) "$$plist" 2>/dev/null || \
		launchctl kickstart "gui/$$(id -u)/$$label" 2>/dev/null || \
		{ "$(INSTALL_PATH)" serve --db-path "$(DB_PATH)" --http-port $(HTTP_PORT) --http-only & }; \
		sleep 3; \
		echo "Started memex on port $(HTTP_PORT)"; \
	fi

stop: ## Stop memex service
	@failed=0; for label in $(LAUNCHD_LABEL) $(LEGACY_LABEL); do \
		service="gui/$$(id -u)/$$label"; \
		if ! launchctl bootout "$$service" 2>/dev/null && launchctl print "$$service" >/dev/null 2>&1; then \
			echo "Could not unload $$label" >&2; failed=1; \
		fi; \
	done; exit $$failed
	@-pkill -f "$(BINARY) serve" 2>/dev/null
	@echo "Stopped memex service"

restart: check-service-db ## Restart memex service
	@$(MAKE) stop
	@sleep 2
	@$(MAKE) start

status: ## Show service status
	@echo "=== Launchd Status ==="
	@launchctl list 2>/dev/null | grep -E "rmcp|memex" || echo "No launchd service"
	@echo ""
	@echo "=== Port $(HTTP_PORT) ==="
	@lsof -i :$(HTTP_PORT) 2>/dev/null || echo "Port $(HTTP_PORT) not in use"
	@echo ""
	@echo "=== Health Check ==="
	@curl -s --max-time 2 http://localhost:$(HTTP_PORT)/health 2>/dev/null || echo "Server not responding"

health: ## Quick health check
	@curl -s --max-time 3 http://localhost:$(HTTP_PORT)/health | jq . 2>/dev/null || echo "Server not responding"

logs: ## Tail server logs
	@tail -f $(LOG_DIR)/rmcp-memex.stderr.log

logs-error: ## Show recent errors in logs
	@grep -iE "error|panic|fail" $(LOG_DIR)/rmcp-memex.stderr.log | tail -20

# ============================================================================
# DASHBOARD & UI
# ============================================================================

dashboard: ## Open dashboard in browser
	@open http://localhost:$(HTTP_PORT)/

# ============================================================================
# RAM DISK (512GB workstation - full DB in RAM)
# ============================================================================

ramdisk-create: check-legacy-volume ## Create 50GB RAM disk (requires sudo for mount)
	@if [ -d "$(RAMDISK_MOUNT)" ]; then \
		echo "RAM disk already exists at $(RAMDISK_MOUNT)"; \
	else \
		echo "Creating $(RAMDISK_SIZE_GB)GB RAM disk..."; \
		DEVICE=$$(hdiutil attach -nomount ram://$(RAMDISK_BLOCKS)); \
		diskutil erasevolume HFS+ "$(RAMDISK_NAME)" $$DEVICE; \
		echo "RAM disk created at $(RAMDISK_MOUNT)"; \
	fi

ramdisk-load: check-legacy-volume ## Copy LanceDB from disk to a fresh RAM disk
	@$(call ramdb,load)

ramdisk-up: ramdisk-create ## Create RAM disk, load DB, start service
	@$(call ramdb,preflight)
	@$(MAKE) stop
	@$(MAKE) ramdisk-load
	@sleep 1
	@echo "Starting memex with RAM disk..."
	@"$(INSTALL_PATH)" serve --db-path "$(DB_PATH_RAM)" --http-port $(HTTP_PORT) --http-only &
	@sleep 3
	@echo ""
	@echo "=== MEMEX RAM MODE ==="
	@echo "RAM disk:  $(RAMDISK_MOUNT) ($(RAMDISK_SIZE_GB)GB)"
	@echo "DB path:   $(DB_PATH_RAM)"
	@echo "Dashboard: http://localhost:$(HTTP_PORT)/"
	@echo ""
	@echo "IMPORTANT: Run 'make snapshot' periodically to save to disk!"

snapshot: ## Sync RAM disk to disk (backup)
	@$(call ramdb,snapshot)
	@echo "Snapshot saved to $(DB_PATH_DISK)"

ramdisk-down: ## Stop, sync to disk and unmount RAM disk
	@$(call ramdb,check)
	@$(MAKE) stop
	@$(MAKE) snapshot
	@hdiutil detach "$(RAMDISK_MOUNT)"

ramdisk-status: ## Show RAM disk status
	@echo "=== RAM Disk Status ==="
	@if [ -d "$(RAMDISK_MOUNT)" ]; then \
		echo "Status: MOUNTED"; \
		echo "Mount:  $(RAMDISK_MOUNT)"; \
		echo "Size:   $$(df -h $(RAMDISK_MOUNT) | tail -1 | awk '{print $$2}')"; \
		echo "Used:   $$(df -h $(RAMDISK_MOUNT) | tail -1 | awk '{print $$3}')"; \
		echo "Free:   $$(df -h $(RAMDISK_MOUNT) | tail -1 | awk '{print $$4}')"; \
		echo "DB:     $$(du -sh $(DB_PATH_RAM) 2>/dev/null | cut -f1 || echo 'empty')"; \
	else \
		echo "Status: NOT MOUNTED"; \
		echo "Run 'make ramdisk-up' to enable RAM mode"; \
	fi
	@echo ""
	@echo "=== Disk Backup ==="
	@echo "Path: $(DB_PATH_DISK)"
	@echo "Size: $$(du -sh $(DB_PATH_DISK) 2>/dev/null | cut -f1 || echo 'empty')"

auto-snapshot: ## Start background snapshot daemon (every 15 min)
	@$(call ramdb,check)
	@mkdir -p "$(LOG_DIR)"
	@(while sleep 900; do \
		if $(call ramdb,snapshot); then echo "$$(date): Auto-snapshot complete"; \
		else $(call ramdb,check) || exit 1; echo "$$(date): Snapshot failed, retrying next interval"; fi; \
	done) >> "$(LOG_DIR)/snapshot.log" 2>&1 & echo "Auto-snapshot daemon started (PID: $$!)"

# ============================================================================
# DATABASE MAINTENANCE
# ============================================================================

optimize: ## Optimize LanceDB (compact + cleanup)
	$(INSTALL_PATH) optimize --db-path $(DB_PATH)

stats: ## Show database stats
	$(INSTALL_PATH) stats --db-path $(DB_PATH)

namespaces: ## List all namespaces
	$(INSTALL_PATH) namespaces --stats --db-path $(DB_PATH)

# ============================================================================
# DEVELOPMENT
# ============================================================================

dev: ## Run in development mode (foreground, debug logs)
	RUST_LOG=debug cargo run -- serve --db-path $(DB_PATH) --http-port $(HTTP_PORT) --http-only

test: ## Run tests
	cargo test

check: ## Run cargo check
	cargo check

clean: ## Clean build artifacts
	cargo clean

# ============================================================================
# QUICK COMMANDS
# ============================================================================

up: install restart ## Build, install, and restart service
	@echo "Service updated and restarted"

down: stop ## Alias for stop

ps: status ## Alias for status

ram: ramdisk-up ## Full RAM mode: create disk, load DB, start service + auto-snapshot
	@echo ""
	@$(MAKE) auto-snapshot
	@echo "=== MEMEX FULL RAM MODE ACTIVE ==="
	@echo "All 25GB+ in RAM. Auto-snapshot every 15 min."
	@echo "Run 'make ramdisk-down' before shutdown!"
