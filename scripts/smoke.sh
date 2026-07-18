#!/usr/bin/env bash
set -euo pipefail

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)

exec emacs --batch --quick \
  -L "$root/lisp" -L "$root/test" \
  -l "$root/test/selection-batch-minimal-smoke-test.el" \
  -f ert-run-tests-batch-and-exit
