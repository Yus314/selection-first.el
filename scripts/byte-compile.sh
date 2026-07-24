#!/usr/bin/env bash
set -euo pipefail

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cp "$root"/lisp/*.el "$tmp"/

emacs --batch --quick -L "$tmp" \
  --eval '(setq byte-compile-error-on-warn t)' \
  -f batch-byte-compile "$tmp"/*.el

# Exercise the compiled facade so a missing module dependency cannot hide
# behind successful per-file compilation.
emacs --batch --quick -L "$tmp" \
  --eval "(progn (require 'selection-batch) (unless (functionp 'selection-batch-object-select) (error \"compiled text-object API missing\")))"
