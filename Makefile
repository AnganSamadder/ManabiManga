SHELL := /bin/bash
.DEFAULT_GOAL := help

REPO_ROOT := $(abspath $(dir $(lastword $(MAKEFILE_LIST))))
IOS_PROJECT := $(REPO_ROOT)/ios/ManabiManga.xcodeproj
DERIVED_DATA ?= $(REPO_ROOT)/.build/DerivedData
JOBS ?= 2
SIMULATOR_ID ?=

.PHONY: help open build test test-python dictionary

help:
	@echo 'make open                         Open the root Xcode workspace'
	@echo 'make build                        Build for a generic iOS simulator'
	@echo 'make test SIMULATOR_ID=<UDID>      Run iOS unit tests on that simulator'
	@echo 'make test-python                  Run dictionary and signing checks'
	@echo 'make dictionary                   Download JMdict and rebuild the dictionary'

open:
	open "$(REPO_ROOT)/ManabiManga.xcworkspace"

build:
	xcodebuild build -project "$(IOS_PROJECT)" -scheme ManabiManga \
		-destination 'generic/platform=iOS Simulator' \
		-derivedDataPath "$(DERIVED_DATA)" -jobs "$(JOBS)" CODE_SIGNING_ALLOWED=NO

test:
	@test -n "$(SIMULATOR_ID)" || { echo 'Usage: make test SIMULATOR_ID=<UDID>' >&2; exit 2; }
	xcodebuild test -project "$(IOS_PROJECT)" -scheme ManabiManga \
		-destination "platform=iOS Simulator,id=$(SIMULATOR_ID)" \
		-derivedDataPath "$(DERIVED_DATA)" -jobs "$(JOBS)" \
		-only-testing:ManabiMangaTests -parallel-testing-enabled NO CODE_SIGNING_ALLOWED=NO

test-python:
	/usr/bin/python3 -m unittest discover -s "$(REPO_ROOT)/ios/scripts" -p 'test_*.py' -v

dictionary:
	/usr/bin/python3 "$(REPO_ROOT)/scripts/build_jmdict_db.py"
