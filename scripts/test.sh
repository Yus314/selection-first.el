#!/usr/bin/env bash
set -euo pipefail

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
lisp=${root}/lisp
test_dir=${root}/test

exec emacs --batch --quick \
  -L "$lisp" -L "$test_dir" \
  -l "$test_dir/selection-batch-load-test.el" \
  -l "$test_dir/selection-batch-core-test.el" \
  -l "$test_dir/selection-batch-plan-test.el" \
  -l "$test_dir/selection-batch-ui-test.el" \
  -l "$test_dir/selection-batch-operators-test.el" \
  -l "$test_dir/selection-batch-objects-test.el" \
  -l "$test_dir/selection-batch-integration-test.el" \
  -l "$test_dir/selection-first-test.el" \
  -l "$test_dir/selection-first-command-golf-corpus.el" \
  -l "$test_dir/selection-first-command-golf-test.el" \
  -f ert-run-tests-batch-and-exit
