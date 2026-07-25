#!/usr/bin/env bash
set -euo pipefail
root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
tmp=$(mktemp -d "${TMPDIR:-/tmp}/selection-first-kak-negative.XXXXXX")
trap 'rm -rf -- "$tmp"' EXIT

emacs --batch --quick -L "$root/lisp" -L "$root/test" \
  -l "$root/test/selection-first-command-golf-test.el" \
  --eval "(selection-first-command-golf-write-kakoune-manifest \"$tmp/all.json\")"
jq '.cases |= map(select(.id == "vector-copy"))' "$tmp/all.json" >"$tmp/base.json"

assert_no_hidden_material() {
  local label=$1
  shift
  local file secret
  for file in "$@"; do
    [[ -e $file ]] || continue
    for secret in BETA ccc; do
      if grep -Fq -- "$secret" "$file"; then
        printf '%s leaked register payload through %s\n' "$label" "$(basename "$file")" >&2
        exit 1
      fi
    done
  done
}

expect_register_failure() {
  local name=$1 filter=$2 expected=$3
  jq "$filter" "$tmp/base.json" >"$tmp/$name.json"
  if "${BASH:-bash}" "$root/scripts/kakoune-command-golf.sh" "$tmp/$name.json" "$tmp/$name.results" \
       >"$tmp/$name.stdout" 2>"$tmp/$name.stderr"; then
    printf '%s mutation unexpectedly passed\n' "$name" >&2
    exit 1
  fi
  [[ $(<"$tmp/$name.stderr") == *"$expected"* ]] || {
    printf '%s mutation failed for the wrong reason: ' "$name" >&2
    tr '\n' ' ' <"$tmp/$name.stderr" >&2
    printf '\n' >&2
    exit 1
  }
  assert_no_hidden_material "$name" \
    "$tmp/$name.stdout" "$tmp/$name.stderr" "$tmp/$name.results"
}

expect_register_failure value \
  '.cases[0].register_oracle.element_sha256[0] = "0000000000000000000000000000000000000000000000000000000000000000"' \
  'ordered register element digest differs'
expect_register_failure order \
  '.cases[0].register_oracle.element_sha256 |= [.[1], .[0], .[2]]' \
  'ordered register element digest differs'
expect_register_failure count \
  '.cases[0].register_oracle.count = 2 | .cases[0].register_oracle.element_sha256 |= .[0:2]' \
  'ordered register element count differs'

# A second vector case must not reuse the first case's digest file.  Changing the
# first fixture byte preserves descriptors but changes the first copied value.
printf 'Z--BETA--ccc--DELTA!\n' >"$tmp/isolation.fixture"
isolation_base64=$(base64 <"$tmp/isolation.fixture" | tr -d '\n')
jq --arg payload "$isolation_base64" '
  .cases as $cases
  | .cases = [
      $cases[0],
      ($cases[0]
       | .id = "vector-copy-isolation"
       | .fixture_base64 = $payload
       | .expected_base64 = $payload
       | .execution_digest = "0000000000000000000000000000000000000000000000000000000000000000")
    ]' "$tmp/base.json" >"$tmp/isolation.json"
if "${BASH:-bash}" "$root/scripts/kakoune-command-golf.sh" \
     "$tmp/isolation.json" "$tmp/isolation.results" \
     >"$tmp/isolation.stdout" 2>"$tmp/isolation.stderr"; then
  printf 'ordered register case isolation unexpectedly passed\n' >&2
  exit 1
fi
[[ $(<"$tmp/isolation.stderr") == *'ordered register element digest differs'* ]] || {
  printf 'ordered register case isolation failed for the wrong reason\n' >&2
  exit 1
}
assert_no_hidden_material isolation \
  "$tmp/isolation.stdout" "$tmp/isolation.stderr" "$tmp/isolation.results"

# Exercise Kakoune's shell-quoted register atoms with whitespace, quotes,
# backslash, shell metacharacters, line boundaries, and Unicode.
printf 'a b\nq\047"\\\nλ$()`\n' >"$tmp/atoms.fixture"
atoms_base64=$(base64 <"$tmp/atoms.fixture" | tr -d '\n')
atom_one=$(printf 'a b' | sha256sum | cut -d' ' -f1)
atom_two=$(printf 'q\047"\\' | sha256sum | cut -d' ' -f1)
atom_three=$(printf 'λ$()`' | sha256sum | cut -d' ' -f1)
jq --arg payload "$atoms_base64" \
   --arg one "$atom_one" --arg two "$atom_two" --arg three "$atom_three" '
  .cases = [(.cases[0]
    | .id = "vector-copy-register-atoms"
    | .fixture_base64 = $payload
    | .expected_base64 = $payload
    | .initial_selection = "1.1,1.3 2.1,2.4 3.1,3.6"
    | .expected_selection_desc = "1.1,1.3 2.1,2.4 3.1,3.5"
    | .register_oracle.count = 3
    | .register_oracle.element_sha256 = [$one, $two, $three]
    | .execution_digest = "0000000000000000000000000000000000000000000000000000000000000000")]' \
  "$tmp/base.json" >"$tmp/atoms.json"
"${BASH:-bash}" "$root/scripts/kakoune-command-golf.sh" \
  "$tmp/atoms.json" "$tmp/atoms.results" \
  >"$tmp/atoms.stdout" 2>"$tmp/atoms.stderr"
for sink in "$tmp/atoms.stdout" "$tmp/atoms.stderr" "$tmp/atoms.results"; do
  for secret in 'a b' 'λ$()`' "$atom_one" "$atom_two" "$atom_three"; do
    if grep -Fq -- "$secret" "$sink"; then
      printf 'register atom probe leaked hidden material through %s\n' "$(basename "$sink")" >&2
      exit 1
    fi
  done
done

printf 'ordered register negative tests: value/order/count/isolation rejected; atom parsing passed\n'
