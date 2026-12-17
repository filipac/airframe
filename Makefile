.PHONY: build check test test-release try

build:
	./scripts/build.sh

check:
	./scripts/try.sh --check

test:
	./scripts/test.sh

test-release:
	./scripts/test.sh release

try:
	./scripts/try.sh
