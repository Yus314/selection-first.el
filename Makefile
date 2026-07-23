.PHONY: test compile benchmark smoke golf check

test:
	./scripts/test.sh

compile:
	./scripts/byte-compile.sh

benchmark:
	./scripts/benchmark.sh

smoke:
	./scripts/smoke.sh

golf:
	./scripts/command-golf.sh

check: test compile smoke benchmark
