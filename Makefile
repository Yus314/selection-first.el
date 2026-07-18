.PHONY: test compile benchmark smoke check

test:
	./scripts/test.sh

compile:
	./scripts/byte-compile.sh

benchmark:
	./scripts/benchmark.sh

smoke:
	./scripts/smoke.sh

check: test compile smoke benchmark
