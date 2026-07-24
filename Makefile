.PHONY: test compile benchmark smoke golf command-golf command-golf-table check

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

command-golf:
	./scripts/command-golf.sh --check

command-golf-table:
	./scripts/command-golf.sh --table

check: test compile smoke benchmark command-golf
