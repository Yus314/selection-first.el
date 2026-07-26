.PHONY: test compile benchmark smoke golf command-golf command-golf-table \
	vimgolf-corpus-test vimgolf-inventory vimgolf-run check

GOLF_DIR ?= $(HOME)/golf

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

vimgolf-corpus-test:
	bash test/vimgolf-corpus-test.sh

vimgolf-inventory:
	bash scripts/vimgolf-corpus.sh --inventory "$(GOLF_DIR)"

vimgolf-run:
	bash scripts/vimgolf-corpus.sh --run "$(GOLF_DIR)"

check: test compile smoke benchmark command-golf vimgolf-corpus-test
