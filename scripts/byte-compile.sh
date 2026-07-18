#!/usr/bin/env bash
set -euo pipefail

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cp "$root"/lisp/*.el "$tmp"/

emacs --batch --quick -L "$tmp" \
  --eval '(setq byte-compile-error-on-warn t)' \
  -f batch-byte-compile "$tmp"/*.el
