#!/usr/bin/env bash
set -euo pipefail

[[ $# == 2 ]] || { printf 'usage: %s MANIFEST RESULTS\n' "$0" >&2; exit 2; }
manifest=$1 results=$2
root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
revision=018d402301696834f4ff8443b3cd3df70c13a137
for tool in jq base64 cmp timeout; do
  command -v "$tool" >/dev/null || { printf 'required tool is unavailable: %s\n' "$tool" >&2; exit 2; }
done
timeout_bin=$(command -v timeout)
[[ -z ${KAKOUNE:-} ]] || {
  printf 'KAKOUNE override is forbidden: executable provenance must come from the pinned flake derivation\n' >&2
  exit 2
}
if [[ ${SELECTION_FIRST_GOLF_PINNED_ENV:-} == 1 && -n ${NIX_BUILD_TOP:-} ]]; then
  kak=$(command -v kak) || { printf 'pinned Kakoune is absent from the gate environment\n' >&2; exit 2; }
else
  out=$(nix build "path:${root}#kakoune-command-golf" --no-link --print-out-paths)
  source_out=$(nix build "path:${root}#kakoune-command-golf-source" --no-link --print-out-paths)
  drv=$(nix path-info --derivation "$out")
  source_drv=$(nix path-info --derivation "$source_out")
  source_drv_name=${source_drv#/nix/store/}
  [[ $(realpath "$out/bin/kak") == "$out"/* ]] || {
    printf 'Kakoune executable is outside the pinned package output\n' >&2
    exit 2
  }
  nix derivation show "$drv" | jq -e --arg source_drv "$source_drv_name" \
    '.derivations | to_entries | length == 1
     and (.[0].value.inputs.drvs | has($source_drv))' >/dev/null || {
    printf 'Kakoune derivation does not reference the pinned fixed-output source derivation\n' >&2
    exit 2
  }
  kak="$out/bin/kak"
fi
version=$($kak -version)
actual=${version##* }
actual=${actual#v}
[[ $actual == "$revision" ]] || {
  printf 'expected Kakoune %s, actual binary reports %s\n' "$revision" "$actual" >&2; exit 2;
}
[[ $(jq -r '.schema' "$manifest") == selection-first-command-golf-v1 ]] || exit 2
[[ $(jq -r '.revision' "$manifest") == "$revision" ]] || exit 2

tmp=$(mktemp -d "${TMPDIR:-/tmp}/selection-first-kak-golf.XXXXXX")
trap 'rm -rf -- "$tmp"' EXIT
: >"$results"
count=$(jq '.cases | length' "$manifest")
for ((index=0; index<count; index++)); do
  case_json=$(jq -c ".cases[$index]" "$manifest")
  id=$(jq -r '.id' <<<"$case_json")
  execution_digest=$(jq -r '.execution_digest' <<<"$case_json")
  initial=$(jq -r '.initial_selection' <<<"$case_json")
  expected_desc=$(jq -r '.expected_selection_desc' <<<"$case_json")
  keys=$(jq -r '.events | join("")' <<<"$case_json")
  undo=$(jq -r '.check_undo' <<<"$case_json")
  empty_register=$(jq -r '.check_empty_register' <<<"$case_json")
  [[ $id =~ ^[A-Za-z0-9-]+$ ]] || { printf 'unsafe manifest id\n' >&2; exit 2; }
  [[ $execution_digest =~ ^[0-9a-f]{64}$ ]] || {
    printf '%s: invalid execution digest\n' "$id" >&2; exit 2;
  }
  [[ $initial =~ ^[0-9.,[:space:]]+$ && $expected_desc =~ ^[0-9.,[:space:]]+$ ]] || {
    printf '%s: unsafe selection descriptor\n' "$id" >&2; exit 2;
  }
  while IFS= read -r event; do
    [[ $event == '~' || $event == '`' || $event == '<a-`>' || $event == '"' || $event == 'λ' ||
       $event == '(' || $event == ')' || $event == '[' || $event == ']' ||
       $event == '{' || $event == '}' || $event == '<' || $event == '>' ||
       $event =~ ^[[:alnum:]_.,%+/@\<\>\;*=-]+$ ]] || {
      printf '%s: event manifest contains unsupported syntax: %s\n' "$id" "$event" >&2; exit 2;
    }
  done < <(jq -r '.events[]' <<<"$case_json")
  jq -r '.fixture_base64' <<<"$case_json" | base64 --decode >"$tmp/fixture"
  jq -r '.expected_base64' <<<"$case_json" | base64 --decode >"$tmp/expected"
  cp "$tmp/fixture" "$tmp/work"
  command="select ${initial}; execute-keys '${keys}'; evaluate-commands %sh{ printf '%s' \"\$kak_selections_char_desc\" > '${tmp}/result.desc'; : %val{selections_char_desc}; }; evaluate-commands %sh{ printf '%s' %reg{\"} > '${tmp}/result.reg'; }; write -force '${tmp}/result.final'"
  if [[ $undo == true ]]; then
    command+="; execute-keys u; write -force '${tmp}/result.undo'"
  fi
  command+='; quit!'
  "$timeout_bin" 20 "$kak" -n -ui dummy -e "$command" "$tmp/work"
  cmp -s "$tmp/expected" "$tmp/result.final" || { printf '%s: final bytes differ\n' "$id" >&2; exit 1; }
  [[ $(<"$tmp/result.desc") == "$expected_desc" ]] || {
    printf '%s: selection descriptor differs: %s\n' "$id" "$(<"$tmp/result.desc")" >&2; exit 1;
  }
  if [[ $empty_register == true && -s "$tmp/result.reg" ]]; then
    printf '%s: non-yanking register changed\n' "$id" >&2; exit 1
  fi
  if [[ $undo == true ]]; then
    cmp -s "$tmp/fixture" "$tmp/result.undo" || {
      printf '%s: one undo did not restore fixture\n' "$id" >&2; exit 1;
    }
  fi
  jq -nc --arg schema selection-first-command-golf-v1 --arg id "$id" --arg revision "$revision" \
    --arg execution_digest "$execution_digest" \
    '{schema:$schema,type:"kakoune-case",id:$id,revision:$revision,execution_digest:$execution_digest,passed:true}' >>"$results"
done
jq -nc --arg schema selection-first-command-golf-v1 --arg revision "$revision" --argjson count "$count" \
  '{schema:$schema,type:"kakoune-summary",revision:$revision,executable_cases:$count}' >>"$results"
