#!/usr/bin/env bash
set -euo pipefail
root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
if [[ ${SELECTION_FIRST_GOLF_NIX_ENV:-} != 1 ]]; then
  exec nix develop "path:$root" -c env SELECTION_FIRST_GOLF_NIX_ENV=1 bash "$0" "$@"
fi
mode=report
if [[ ${1:-} == --strict ]]; then mode=strict; shift; fi
[[ $# == 0 ]] || { printf 'usage: %s [--strict]\n' "$0" >&2; exit 2; }
tmp=$(mktemp -d "${TMPDIR:-/tmp}/selection-first-command-golf.XXXXXX")
trap 'rm -rf -- "$tmp"' EXIT
emacs --batch --quick -L "$root/lisp" -L "$root/test" \
  -l "$root/test/selection-first-command-golf-test.el" \
  --eval "(selection-first-command-golf-write-kakoune-manifest \"$tmp/manifest.json\")"
"$root/scripts/kakoune-command-golf.sh" "$tmp/manifest.json" "$tmp/kakoune-results.jsonl"
SELECTION_FIRST_KAKOUNE_RESULTS="$tmp/kakoune-results.jsonl" \
  emacs --batch --quick -L "$root/lisp" -L "$root/test" \
  -l "$root/test/selection-first-command-golf-test.el" \
  --eval '(selection-first-command-golf-report)' >"$tmp/report.jsonl"
cat "$tmp/report.jsonl"
if [[ $mode == strict ]] && jq -e 'select(.type == "summary" and .release_gate == "blocked")' \
    "$tmp/report.jsonl" >/dev/null; then
  printf 'strict command-golf gate: blocked by provisional requirements or positive deltas\n' >&2
  exit 1
fi
