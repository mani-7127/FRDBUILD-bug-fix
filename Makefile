help: Makefile
	@echo " Choose a command to run :"
	@sed -n 's/^##//p' $< | column -t -s ':' |  sed -e 's/^/ /'

## plugins: build all command plugins
plugins:
	go build -ldflags="-s -w" -buildmode=plugin -o commands/g0.so commands/g0/g0.go
	go build -ldflags="-s -w" -buildmode=plugin -o commands/g01.so commands/g01/g01.go
	go build -ldflags="-s -w" -buildmode=plugin -o commands/divide360.so commands/divide360/divide360.go
	go build -ldflags="-s -w" -buildmode=plugin -o commands/divide360EnableDisable.so commands/divide360EnableDisable/divide360EnableDisable.go
	go build -ldflags="-s -w" -buildmode=plugin -o commands/rpm.so commands/rpm/rpm.go
	go build -ldflags="-s -w" -buildmode=plugin -o commands/moveRotary.so commands/moveRotary/moveRotary.go
	go build -ldflags="-s -w" -buildmode=plugin -o commands/loopStart.so commands/loopStart/loopStart.go
	go build -ldflags="-s -w" -buildmode=plugin -o commands/loopEnd.so commands/loopEnd/loopEnd.go
	go build -ldflags="-s -w" -buildmode=plugin -o commands/invalidCommand.so commands/invalidCommand/invalidCommand.go
	go build -ldflags="-s -w" -buildmode=plugin -o commands/g68.so commands/g68/g68.go
	go build -ldflags="-s -w" -buildmode=plugin -o commands/g69.so commands/g69/g69.go
	go build -ldflags="-s -w" -buildmode=plugin -o commands/g90.so commands/g90/g90.go
	go build -ldflags="-s -w" -buildmode=plugin -o commands/g91.so commands/g91/g91.go
	go build -ldflags="-s -w" -buildmode=plugin -o commands/delay.so commands/delay/delay.go
	go build -ldflags="-s -w" -buildmode=plugin -o commands/m30.so commands/m30/m30.go
	go build -ldflags="-s -w" -buildmode=plugin -o commands/m99.so commands/m99/m99.go
	go build -ldflags="-s -w" -buildmode=plugin -o  commands/g17.so commands/g17/g17.go
	go build -ldflags="-s -w" -buildmode=plugin -o  commands/workoffset.so commands/workoffset/workoffset.go

## main: build main.go
main:
	go build -ldflags="-s -w -X 'main.BuildTime=$$(date)'" -o jamun main.go
	chmod 777 ./jamun

## c: build the ethercat c abstraction library	
c:
	gcc -o libethercatinterface.so -Wall -g -shared -fPIC ethercatinterface.c -I/opt/etherlab/include /opt/etherlab/lib/libethercat.a

## exec: execute the compiled main application
exec:
	sudo systemctl stop jamun || true
	sleep 2
	sudo env LD_LIBRARY_PATH=$(PWD):/opt/etherlab/lib GOGC=500 chrt -f 80 ./jamun || true
	@if [ -f /home/pi/rtc_updates/current_update ] || [ -f /home/pi/rtc_updates/pending_rollback ]; then \
		echo ">>> Pending OTA/Rollback detected — running pre_start_ota.sh..."; \
		sudo bash /mnt/app/jamun/scripts/pre_start_ota.sh; \
		echo ">>> Done. Run make exec again to start jamun on updated files."; \
	fi

## run: call go run on main.go
run:
	go run main.go

## rb: run binary, build main.go and execute the file
rb: main exec

## all: build plugins and main application code
all: plugins main

## clean: clean all the executables, plugins and every thing in the release folder
clean:
	rm ./jamun
	rm ./commands/*.so
	rm -rf ./release

## test-legacy-noop: original placeholder target, kept for compatibility.
## Use test-unit / test-integration / test-all-safe below for real tests.
test-legacy-noop:
	$(echo "test")
	$(echo "mode: \"rel\"" > ./configs/envconfig.yaml)

# ============================================================================
# Test suite (merged from test_environment13 — see TESTING_TODO.md and
# MOTORDRIVER_FOLLOWUP.md at the repo root for what is/isn't covered yet)
# ============================================================================

## test-unit: run unit tests (pure logic, no hardware) — files tagged with go:build unit
test-unit:
	# Packages with unit tests today:
	#   helper            — float/binary helpers, position finder
	#   configparser      — YAML parsers, error definitions
	#   datatypes         — Command and ExecutionContext methods
	#   executors         — parser-layer tests only (see TESTING_TODO.md)
	#   channels, settings, clientcommunication
	#   motordriver/statusnotifier
	# motordriver itself has NO unit tests yet — see MOTORDRIVER_FOLLOWUP.md.
	# Listed here so it picks them up automatically once added; until then
	# `go test` reports "no test files" for it, which is not a failure.
	go test -tags=unit ./motordriver/... ./helper/... ./configparser/... ./datatypes/... ./executors/... ./channels ./settings ./clientcommunication -count=1 -v

## test-integration: run integration tests with fakes only (no EtherCAT hardware)
test-integration:
	# Scope: integration tests exercise parser + executor orchestration with
	# fake command handlers, plus the full REST API and all 22 G-code command
	# plugins. They must not touch the EtherCAT bus or move motors.
	go test -tags=integration ./executors ./configparser ./restapi ./commands/moveRotary ./commands/g90 ./commands/g91 ./commands/m30 ./commands/m99 ./commands/g68 ./commands/g69 ./commands/g01 ./commands/loopStart ./commands/loopEnd ./commands/workoffset ./commands/invalidCommand ./commands/divide360 ./commands/g0 ./commands/g17 ./commands/rpm ./commands/delay ./commands/divide360EnableDisable -count=1 -v

## test-e2e: run end-to-end tests against the live jamun app (must be running on port 5000)
## Usage: make test-e2e
##        E2E_BASE_URL=http://localhost:5000 make test-e2e
test-e2e:
	go test -tags=e2e -v -timeout 120s ./e2e/...

## test-coverage: run safe test coverage reports for unit and integration slices
## Tip: add GOFLAGS=-mod=vendor to use vendored deps offline
test-coverage:
	go test -tags=unit ./motordriver/... ./helper/... ./configparser/... ./datatypes/... ./executors/... ./settings/... ./channels ./clientcommunication -coverprofile=coverage-unit.out
	go test -tags=integration ./executors ./configparser ./restapi ./settings ./commands/moveRotary ./commands/g90 ./commands/g91 ./commands/m30 ./commands/m99 ./commands/g68 ./commands/g69 ./commands/g01 ./commands/loopStart ./commands/loopEnd ./commands/workoffset ./commands/invalidCommand ./commands/divide360 ./commands/g0 ./commands/g17 ./commands/rpm ./commands/delay ./commands/divide360EnableDisable -coverprofile=coverage-integration.out
	@echo "Coverage files written: coverage-unit.out coverage-integration.out"
	@echo "Open with: go tool cover -html=coverage-unit.out"

## test-coverage-full: run complete coverage including hardware motion phases.
## Requires hardware connected, EtherCAT master running, and fin_signal=0.
## NOTE: motordriver hardware/unit phases are thin right now — see
## MOTORDRIVER_FOLLOWUP.md before relying on this for CGo-path coverage.
##
## Usage:
##   MOTION_TEST_RANGE_DEG=3 MOTION_TIMEOUT_S=30 make test-coverage-full
test-coverage-full:
	MOTION_TEST_RANGE_DEG=$(or $(MOTION_TEST_RANGE_DEG),3) \
	MOTION_TIMEOUT_S=$(or $(MOTION_TIMEOUT_S),30) \
	bash scripts/test-all-report.sh full
	@echo ""
	@echo "Full coverage report generated in test-reports/latest/"
	@echo "Open merged report:"
	@echo "  go tool cover -html=test-reports/latest/coverage-merged.out"

## test-all-safe: run all tests that must be safe on a developer machine
test-all-safe: test-unit test-integration test-race

## test-race: run race detector on pure-Go packages (no CGo/hardware dependency)
## Skips automatically on kernels where ThreadSanitizer is unsupported (e.g. Raspberry Pi OS
## with 39-bit VMA — TSan requires 48-bit). Run on a standard Linux/macOS machine for full checks.
test-race:
	@if go test -race -tags=unit ./datatypes/... -count=1 -run TestReset_ClearsAllTransientState 2>&1 | grep -q "unsupported VMA"; then \
		echo "SKIP test-race: ThreadSanitizer unsupported on this kernel (VMA range mismatch)"; \
	else \
		go test -race -tags=unit ./helper/... ./configparser/... ./datatypes/... ./executors/... -count=1 && \
		go test -race -tags=integration ./executors ./configparser ./restapi ./commands/moveRotary ./commands/g90 ./commands/g91 ./commands/m30 ./commands/m99 ./commands/g68 ./commands/g69 ./commands/g01 ./commands/loopStart ./commands/loopEnd ./commands/workoffset ./commands/invalidCommand ./commands/divide360 -count=1; \
	fi

## test-hardware: run read-only hardware smoke tests. Requires ALLOW_HARDWARE_TESTS=1. No motion.
test-hardware:
	@./scripts/test-hardware-readonly.sh

## test-report: run safe tests once and generate HTML/Markdown/JSON reports
.PHONY: test-report
test-report:
	@bash scripts/test-all-report.sh safe

## test-report-hardware: run hardware motion tests and generate reports
.PHONY: test-report-hardware
test-report-hardware:
	@bash scripts/test-all-report.sh hardware-motion

## test-report-full: run safe tests, read-only hardware tests, and motion tests
.PHONY: test-report-full
test-report-full:
	@bash scripts/test-all-report.sh full

## package: build plugins and main program then package them for release, expect VERSION as param, eg. make package VERSION=1.0.33.0
package: all
	$(if $(VERSION),,$(error Version should not be empty, provide a version e.g. make package VERSION=1.0.0))
	$(eval fileName := jamun_v$(VERSION))
	$(eval dir_path := ./release/$(fileName))
	mkdir -p "./release"
	mkdir -p "$(dir_path)"
	# ── ROOT FILES ──────────────────────────────────────────────
	cp ./jamun                        "$(dir_path)/jamun"
	cp ./jamun.service                "$(dir_path)/jamun.service"
	cp ./ethercatinterface.h          "$(dir_path)/ethercatinterface.h"
	cp ./ethercatinterface.c          "$(dir_path)/ethercatinterface.c"
	cp ./ethercatinterface.o          "$(dir_path)/ethercatinterface.o"
	cp ./libethercatinterface.so      "$(dir_path)/libethercatinterface.so"
	echo "$(VERSION)"               > "$(dir_path)/version.txt"
	# ── commands/ — only .so files (no .go / no subfolders) ────
	mkdir -p "$(dir_path)/commands"
	cp ./commands/delay.so                    "$(dir_path)/commands/"
	cp ./commands/divide360.so                "$(dir_path)/commands/"
	cp ./commands/divide360EnableDisable.so   "$(dir_path)/commands/"
	cp ./commands/g0.so                       "$(dir_path)/commands/"
	cp ./commands/g01.so                      "$(dir_path)/commands/"
	cp ./commands/g17.so                      "$(dir_path)/commands/"
	cp ./commands/g68.so                      "$(dir_path)/commands/"
	cp ./commands/g69.so                      "$(dir_path)/commands/"
	cp ./commands/g90.so                      "$(dir_path)/commands/"
	cp ./commands/g91.so                      "$(dir_path)/commands/"
	cp ./commands/invalidCommand.so           "$(dir_path)/commands/"
	cp ./commands/loopEnd.so                  "$(dir_path)/commands/"
	cp ./commands/loopStart.so                "$(dir_path)/commands/"
	cp ./commands/m30.so                      "$(dir_path)/commands/"
	cp ./commands/m99.so                      "$(dir_path)/commands/"
	cp ./commands/moveRotary.so               "$(dir_path)/commands/"
	cp ./commands/rpm.so                      "$(dir_path)/commands/"
	cp ./commands/workoffset.so               "$(dir_path)/commands/"
	# ── configs/ — all config files, envconfig.yaml forced ─────
	mkdir -p "$(dir_path)/configs"
	cp ./configs/M700.yml                                    "$(dir_path)/configs/"
	cp ./configs/a6minas.yml                                 "$(dir_path)/configs/"
	#//cp ./configs/code.json                                   "$(dir_path)/configs/"
	cp ./configs/device-configuration.yml                    "$(dir_path)/configs/"
	cp ./configs/error_definition.txt                        "$(dir_path)/configs/"
	cp ./configs/execution.yml                               "$(dir_path)/configs/"
	# //cp ./configs/faq.json                                    "$(dir_path)/configs/"
	# //cp ./configs/support.json                                "$(dir_path)/configs/"
	# //cp ./configs/remote-logs-479604-35c0d4e2fe37.json        "$(dir_path)/configs/"
	echo 'ui: "v2"'                        > "$(dir_path)/configs/envconfig.yaml"
	# ── scripts/ — all shell scripts ───────────────────────────
	mkdir -p "$(dir_path)/scripts"
	cp ./scripts/apply_ota.sh               "$(dir_path)/scripts/"
	cp ./scripts/pre_start_ota.sh           "$(dir_path)/scripts/"
	cp ./scripts/setup_permissions.sh       "$(dir_path)/scripts/"
	cp ./scripts/start.sh                   "$(dir_path)/scripts/"
	cp ./scripts/hotspot.sh                 "$(dir_path)/scripts/"
	cp ./scripts/tunnel.sh                  "$(dir_path)/scripts/"
	cp ./scripts/wifi.sh                    "$(dir_path)/scripts/"
	cp ./scripts/rollback.sh                "$(dir_path)/scripts/"
	# ── www_v2/ — full folder copy ──────────────────────────────
	mkdir -p "$(dir_path)/www_v2"
	cp -r ./www_v2/. "$(dir_path)/www_v2/"
	# ── permissions + package ───────────────────────────────────
	chmod -R 777 "$(dir_path)"
	du -sh "$(dir_path)"
	cd ./release && tar -cvzf "$(fileName).tar.gz" "$(fileName)"
	rm -rf "$(dir_path)"
	cp "./release/$(fileName).tar.gz" /home/pi/ftp/

## install: copy files to Pi and run setup_permissions.sh automatically. Usage: make install PI=pi@192.168.1.100
install:
	$(if $(PI),,$(error Provide Pi address e.g. make install PI=pi@192.168.1.100))
	@echo ">>> Copying files to $(PI)..."
	ssh $(PI) "sudo mkdir -p /mnt/app/jamun/scripts"
	scp ./scripts/*.sh $(PI):/tmp/
	ssh $(PI) "sudo cp /tmp/*.sh /mnt/app/jamun/scripts/ && sudo chmod 777 /mnt/app/jamun/scripts/*.sh"
	scp ./jamun $(PI):/tmp/jamun
	ssh $(PI) "sudo cp /tmp/jamun /mnt/app/jamun/jamun && sudo chmod 777 /mnt/app/jamun/jamun"
	scp ./libethercatinterface.so $(PI):/tmp/libethercatinterface.so
	ssh $(PI) "sudo cp /tmp/libethercatinterface.so /mnt/app/jamun/libethercatinterface.so && sudo chmod 777 /mnt/app/jamun/libethercatinterface.so"
	@echo ">>> Running setup_permissions.sh on $(PI)..."
	ssh $(PI) "sudo bash /mnt/app/jamun/scripts/setup_permissions.sh"
	@echo ">>> Done. $(PI) is ready for OTA."
	
## push: push the release to release server
push:
    ifeq ($(VERSION),)
		$(error Version should not be empty, provide a version e.g. make release VERSION=1.0.0)
    endif
	~/gosrc/src/release-cli/release-cli release -z /home/pi/gosrc/src/EtherCAT/release/jamun_v$(VERSION).tar.gz -p ebaf0856-606e-11eb-95b7-00155da1e406 -v \"$(VERSION)\" -c "v1"

testread:
	@read module; \
	@echo "$$module";

## compress: Compress the files. Should install upx (sudo apt-get install upx)	
compress:
	chmod +x ./commands/*.so
	upx -9 -k ./commands/*.so
	upx -9 -k ./jamun
	rm -rf ./commands/*.so~
	rm -rf ./*.~