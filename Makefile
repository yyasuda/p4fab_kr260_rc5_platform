# P4Fab KR260 Linux platform.  Every output goes to a new path under OUT.
SOURCE_DIR ?= $(CURDIR)/downloads
JOBS       ?= $(shell nproc)
LAYOUT     ?= single
.PHONY: help check-host fetch-source kernel package verify test
help:
	@echo 'make check-host'; echo 'make fetch-source [SOURCE_DIR=..]'; echo 'make kernel OUT=.. [SOURCE_DIR=..]'
	@echo 'make package OUT=.. BASE_INITRD=.. [LAYOUT=single|split]'; echo 'make verify RELEASE=..'; echo 'make test'
need = $(if $($(1)),,$(error $(1) is required))
check-host: ; scripts/check-host.sh
fetch-source: ; scripts/fetch-source.sh "$(SOURCE_DIR)"
kernel: check-host
	$(call need,OUT)scripts/prepare-source.sh "$(SOURCE_DIR)" "$(OUT)/source"
	scripts/build-kernel.sh "$(OUT)/source" "$(OUT)/obj" "$(OUT)/out" "$(JOBS)"
package:
	$(call need,OUT)$(call need,BASE_INITRD)scripts/package-platform.sh "$(OUT)/source" "$(OUT)/obj" "$(OUT)/out" "$(BASE_INITRD)" "$(LAYOUT)" "$(OUT)/platform-$(LAYOUT)"
verify: ; $(call need,RELEASE)scripts/verify-release.sh "$(RELEASE)"
test: ; tests/run.sh
