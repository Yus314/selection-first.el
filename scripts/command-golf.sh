#!/usr/bin/env bash
set -euo pipefail
root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
if [[ ${SELECTION_FIRST_GOLF_NIX_ENV:-} != 1 ]]; then
  exec nix develop "path:$root" -c env SELECTION_FIRST_GOLF_NIX_ENV=1 \
    SELECTION_FIRST_GOLF_PINNED_ENV=1 bash "$0" "$@"
fi
mode=report
case ${1:-} in
  --strict) mode=strict; shift ;;
  --check) mode=check; shift ;;
  --table) mode=table; shift ;;
esac
[[ $# == 0 ]] || { printf 'usage: %s [--strict|--check|--table]\n' "$0" >&2; exit 2; }
tmp=$(mktemp -d "${TMPDIR:-/tmp}/selection-first-command-golf.XXXXXX")
trap 'rm -rf -- "$tmp"' EXIT
emacs --batch --quick -L "$root/lisp" -L "$root/test" \
  -l "$root/test/selection-first-command-golf-test.el" \
  --eval "(selection-first-command-golf-write-kakoune-manifest \"$tmp/manifest.json\")"
${BASH:-bash} "$root/scripts/kakoune-command-golf.sh" "$tmp/manifest.json" "$tmp/kakoune-results.jsonl"
SELECTION_FIRST_KAKOUNE_RESULTS="$tmp/kakoune-results.jsonl" \
  emacs --batch --quick -L "$root/lisp" -L "$root/test" \
  -l "$root/test/selection-first-command-golf-test.el" \
  --eval '(selection-first-command-golf-report)' >"$tmp/report.jsonl"
if [[ $mode == table ]]; then
  jq -r '
    if .type == "case" then
      [ .id, (.selection_first_events|tojson), (.kakoune_events|tojson),
        .selection_first_count, .kakoune_count, .delta,
        .selection_first_modified, .kakoune_modified,
        .selection_first_prefixes, .kakoune_prefixes,
        .selection_first_provenance, .kakoune_provenance,
        .minimality.selection_first.status, .minimality.selection_first.basis,
        (.minimality.selection_first.review_revision // "not-reviewed"),
        .minimality.kakoune.status, .minimality.kakoune.basis,
        (.minimality.kakoune.review_revision // "not-reviewed"), .result_digest ] | @tsv
    else empty end' "$tmp/report.jsonl" |
    { printf 'ID\tSF EVENTS\tKAK EVENTS\tSF#\tKAK#\tDELTA\tSF MOD\tKAK MOD\tSF PREFIX\tKAK PREFIX\tSF PROV\tKAK PROV\tSF MIN\tSF BASIS\tSF REVIEW\tKAK MIN\tKAK BASIS\tKAK REVIEW\tRESULT DIGEST\n'; cat; }
  jq -r 'select(.type == "summary") |
    "summary: required=\(.required_inventory) specified=\(.specified) provisional=\(.provisional_requirements) positive=\(.positive_deltas) metric=\(.metric_gate) parity=\(.parity_claim) release=\(.release_gate)"' \
    "$tmp/report.jsonl"
else
  cat "$tmp/report.jsonl"
fi
positive=$(jq -r 'select(.type == "summary") | .positive_deltas' "$tmp/report.jsonl")
provisional=$(jq -r 'select(.type == "summary") | .provisional_requirements' "$tmp/report.jsonl")
if [[ $mode == check && $positive -gt 0 ]]; then
  printf 'command-golf metric gate: %s executable case(s) have a positive delta\n' "$positive" >&2
  exit 1
fi
if [[ $mode == strict && ( $positive -gt 0 || $provisional -gt 0 ) ]]; then
  [[ $positive -eq 0 ]] || printf 'strict command-golf metric failure: %s positive delta(s)\n' "$positive" >&2
  [[ $provisional -eq 0 ]] || printf 'strict command-golf claim blocker: %s provisional/deferred requirement(s)\n' "$provisional" >&2
  exit 1
fi
