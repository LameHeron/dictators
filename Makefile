# Dictators: build and run shortcuts.
# Run `make` or `make help` to list the targets.
# Override the Godot binary with GODOT=/path/to/godot.
 
GODOT     ?= godot
GAME      := apps/desktop
MAPEDITOR := apps/mapeditor
MAP       ?=
FILTER    ?=
SIM_TURNS ?= 250
SIM_CIVS  ?= 5
MCP_PORT  ?= 8765
LINK      ?=
NAME      ?=
 
.DEFAULT_GOAL := help
.PHONY: help data import run run-map mapeditor edit edit-mapeditor test sim \
        screenshots build build-fast build-macos build-windows build-linux build-all \
        clean clean-all webrtc signaling test-net deploy-signaling mcp mcp-http test-mcp
 
help: ## Show this help
	@echo "Usage: make <target> [VAR=value]"
	@echo
	@grep -E '^[a-zA-Z_-]+:.*?## ' $(MAKEFILE_LIST) | \
		awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[36m%-16s\033[0m %s\n", $$1, $$2}'
	@echo
	@echo "Variables: GODOT=$(GODOT) MAP=<scenario.yaml> FILTER=<test name> SIM_TURNS=$(SIM_TURNS) SIM_CIVS=$(SIM_CIVS)"
 
data: ## Build game data (YAML -> validation -> JSON)
	tools/build_data
 
import: data ## Import both Godot projects headless (registers class_name scripts)
	$(GODOT) --headless --path $(GAME) --import >/dev/null 2>&1 || true
	$(GODOT) --headless --path $(MAPEDITOR) --import >/dev/null 2>&1 || true
 
run: import ## Run the game (imports first so new class_name scripts are registered)
	$(GODOT) --path $(GAME)
 
run-map: import ## Run the game on a map: make run-map MAP=scenarios/four_kingdoms.yaml
	@test -n "$(MAP)" || { echo "Set MAP, e.g. make run-map MAP=scenarios/four_kingdoms.yaml" >&2; exit 1; }
	$(GODOT) --path $(GAME) -- --map=$(MAP)
 
mapeditor: data ## Run the map editor
	$(GODOT) --path $(MAPEDITOR)
 
edit: data ## Open the game project in the Godot editor
	$(GODOT) -e --path $(GAME)
 
edit-mapeditor: data ## Open the map editor project in the Godot editor
	$(GODOT) -e --path $(MAPEDITOR)
 
test: ## Build data and run gdcore tests headless (FILTER=name to narrow)
	GODOT=$(GODOT) tools/run_tests.sh $(FILTER)
 
webrtc: ## Download the WebRTC extension for direct play (apps/desktop/addons/webrtc)
	tools/fetch_webrtc.sh

signaling: import ## Local signaling server for direct play on ws://0.0.0.0:8787
	$(GODOT) --headless --path $(GAME) -s res://addons/gdcore/net/signaling_main.gd -- 8787

test-net: import ## Live network check: host and client over WebRTC (local signaling) and LAN
	$(GODOT) --headless --path $(GAME) -s res://addons/gdcore/tests/net_live.gd -- online
	$(GODOT) --headless --path $(GAME) -s res://addons/gdcore/tests/net_live.gd -- lan

mcp: ## AI friend's seat over MCP on stdio for an MCP client (run `make import` once first; see docs/mcp.md)
	@$(GODOT) --headless --quiet --path $(GAME) -- --mcp $(if $(LINK),--mcp-join=$(LINK)) $(if $(NAME),--mcp-name=$(NAME))

mcp-http: import ## AI friend's seat over MCP at http://127.0.0.1:$(MCP_PORT)/mcp (LINK=, NAME= optional)
	$(GODOT) --headless --quiet --path $(GAME) -- --mcp-http=$(MCP_PORT) $(if $(LINK),--mcp-join=$(LINK)) $(if $(NAME),--mcp-name=$(NAME))

test-mcp: import ## Live MCP check: a host and the AI friend's seat play a turn over ENet and HTTP
	$(GODOT) --headless --path $(GAME) -s res://addons/gdcore/tests/mcp_live.gd

deploy-signaling: ## Deploy the signaling server to Cloudflare Workers (tools/signaling)
	cd tools/signaling && npx wrangler deploy

sim: data ## Long all-AI game statistics (SIM_TURNS, SIM_CIVS)
	$(GODOT) --headless --path $(GAME) -s res://addons/gdcore/tests/sim.gd -- $(SIM_TURNS) $(SIM_CIVS)
 
screenshots: ## Smoke-tour screenshots at several window sizes into build/screenshots
	GODOT=$(GODOT) tools/screenshots.sh
 
build: ## Release build: data, tests, macOS .app and .dmg in build/
	GODOT=$(GODOT) tools/build_release.sh
 
build-fast: ## Release build without running tests
	GODOT=$(GODOT) tools/build_release.sh --skip-tests

build-macos: ## Export macOS: build/Dictators.app and .dmg (no tests)
	GODOT=$(GODOT) tools/build_release.sh --skip-tests macos

build-windows: ## Export Windows x86_64: build/windows/Dictators.exe and .zip (no tests)
	GODOT=$(GODOT) tools/build_release.sh --skip-tests windows

build-linux: ## Export Linux x86_64: build/linux/Dictators.x86_64 and .tar.gz (no tests)
	GODOT=$(GODOT) tools/build_release.sh --skip-tests linux

build-all: ## Tests once, then export macOS, Windows and Linux
	GODOT=$(GODOT) tools/build_release.sh all
 
clean: ## Remove release builds and generated data
	rm -rf build assets/build
 
clean-all: clean ## Also remove Godot import caches and the Python venv
	rm -rf $(GAME)/.godot $(MAPEDITOR)/.godot tools/.venv
 