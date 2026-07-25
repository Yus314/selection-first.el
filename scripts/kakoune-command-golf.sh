#!/usr/bin/env bash
set -euo pipefail

[[ $# == 2 ]] || { printf 'usage: %s MANIFEST RESULTS\n' "$0" >&2; exit 2; }
manifest=$1 results=$2
root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
revision=018d402301696834f4ff8443b3cd3df70c13a137
for tool in jq base64 cmp timeout sha256sum; do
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
  undo_policy=$(jq -r '.undo_policy' <<<"$case_json")
  register_policy=$(jq -r '.register_oracle.policy' <<<"$case_json")
  [[ $id =~ ^[A-Za-z0-9-]+$ ]] || { printf 'unsafe manifest id\n' >&2; exit 2; }
  [[ $execution_digest =~ ^[0-9a-f]{64}$ ]] || {
    printf '%s: invalid execution digest\n' "$id" >&2; exit 2;
  }
  [[ $initial =~ ^[0-9.,[:space:]]+$ && $expected_desc =~ ^[0-9.,[:space:]]+$ ]] || {
    printf '%s: unsafe selection descriptor\n' "$id" >&2; exit 2;
  }
  [[ $undo_policy == none || $undo_policy == undo-restores-initial ||
     $undo_policy == text-undo-entry-absent ]] || {
    printf '%s: invalid undo policy\n' "$id" >&2; exit 2;
  }
  [[ $(jq -r '.register_oracle.register' <<<"$case_json") == '"' ]] || {
    printf '%s: invalid comparison register\n' "$id" >&2; exit 2;
  }
  if [[ $register_policy == empty ]]; then
    jq -e '.register_oracle | type == "object" and length == 2 and
           .policy == "empty" and .register == "\""' <<<"$case_json" >/dev/null || {
      printf '%s: malformed empty-register policy\n' "$id" >&2; exit 2;
    }
  elif [[ $register_policy == ordered-vector-sha256 ]]; then
    jq -e '.register_oracle | type == "object" and length == 4 and
           .policy == "ordered-vector-sha256" and .register == "\"" and
           (.count | type == "number" and . > 0 and floor == .) and
           (.element_sha256 | type == "array") and
           (.element_sha256 | length) == .count and
           all(.element_sha256[]; type == "string" and test("^[0-9a-f]{64}$"))' \
      <<<"$case_json" >/dev/null || {
      printf '%s: malformed ordered-register policy\n' "$id" >&2; exit 2;
    }
  else
    printf '%s: unsupported register policy\n' "$id" >&2; exit 2
  fi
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
  if [[ $register_policy == ordered-vector-sha256 ]]; then
    # These paths are shared by all cases in this manifest.  Reset them so a
    # prior vector case can never satisfy a later case's digest comparison.
    : >"$tmp/register.count"
    : >"$tmp/register.sha256"
  fi
  command="select ${initial}"
  if [[ $undo_policy == text-undo-entry-absent ]]; then
    command+="; evaluate-commands %sh{ printf '%s %s' \"\$kak_timestamp\" \"\$kak_history_id\" > '${tmp}/state.before'; : %val{timestamp} %val{history_id}; }"
  fi
  if [[ $register_policy == ordered-vector-sha256 ]]; then
    # Preserve every execute-keys default register except the declared comparison
    # register. Kakoune supplies shell-quoted register atoms; only this fixed
    # script evaluates that trusted quoting, never shell text from the manifest.
    command+="; execute-keys -save-regs '/|^@:' '${keys}'"
  else
    command+="; execute-keys '${keys}'"
  fi
  command+="; evaluate-commands %sh{ printf '%s' \"\$kak_selections_char_desc\" > '${tmp}/result.desc'; : %val{selections_char_desc}; }"
  if [[ $register_policy == ordered-vector-sha256 ]]; then
    command+="; evaluate-commands %sh{ eval \"set -- \$kak_quoted_reg_dquote\"; printf '%s\\n' \"\$#\" > '${tmp}/register.count'; for value do digest=\$(printf '%s' \"\$value\" | sha256sum); printf '%.64s\\n' \"\$digest\" >> '${tmp}/register.sha256'; done; : %reg{dquote}; }"
  else
    command+="; evaluate-commands %sh{ printf '%s' %reg{\"} > '${tmp}/result.reg'; }"
  fi
  if [[ $undo_policy == text-undo-entry-absent ]]; then
    command+="; evaluate-commands %sh{ printf '%s %s' \"\$kak_timestamp\" \"\$kak_history_id\" > '${tmp}/state.after'; : %val{timestamp} %val{history_id}; }"
  fi
  command+="; write -force '${tmp}/result.final'"
  if [[ $undo_policy == undo-restores-initial ]]; then
    command+="; execute-keys u; write -force '${tmp}/result.undo'"
  fi
  command+='; quit!'
  "$timeout_bin" 20 "$kak" -n -ui dummy -e "$command" "$tmp/work"
  cmp -s "$tmp/expected" "$tmp/result.final" || { printf '%s: final bytes differ\n' "$id" >&2; exit 1; }
  [[ $(<"$tmp/result.desc") == "$expected_desc" ]] || {
    printf '%s: selection descriptor differs: %s\n' "$id" "$(<"$tmp/result.desc")" >&2; exit 1;
  }
  if [[ $register_policy == empty && -s "$tmp/result.reg" ]]; then
    printf '%s: non-yanking register changed\n' "$id" >&2; exit 1
  fi
  if [[ $register_policy == ordered-vector-sha256 ]]; then
    expected_count=$(jq -r '.register_oracle.count' <<<"$case_json")
    [[ $(<"$tmp/register.count") == "$expected_count" ]] || {
      printf '%s: ordered register element count differs\n' "$id" >&2; exit 1;
    }
    mapfile -t actual_digests <"$tmp/register.sha256"
    [[ ${#actual_digests[@]} -eq expected_count ]] || {
      printf '%s: ordered register digest count differs\n' "$id" >&2; exit 1;
    }
    for ((element=0; element<expected_count; element++)); do
      expected_digest=$(jq -r ".register_oracle.element_sha256[$element]" <<<"$case_json")
      [[ ${actual_digests[$element]:-} == "$expected_digest" ]] || {
        printf '%s: ordered register element digest differs\n' "$id" >&2; exit 1;
      }
    done
  fi
  if [[ $undo_policy == undo-restores-initial ]]; then
    cmp -s "$tmp/fixture" "$tmp/result.undo" || {
      printf '%s: one undo did not restore fixture\n' "$id" >&2; exit 1;
    }
  fi
  if [[ $undo_policy == text-undo-entry-absent ]]; then
    cmp -s "$tmp/state.before" "$tmp/state.after" || {
      printf '%s: text timestamp or history id changed\n' "$id" >&2; exit 1;
    }
  fi
  jq -nc --arg schema selection-first-command-golf-v1 --arg id "$id" --arg revision "$revision" \
    --arg execution_digest "$execution_digest" \
    '{schema:$schema,type:"kakoune-case",id:$id,revision:$revision,execution_digest:$execution_digest,passed:true}' >>"$results"
done
jq -nc --arg schema selection-first-command-golf-v1 --arg revision "$revision" --argjson count "$count" \
  '{schema:$schema,type:"kakoune-summary",revision:$revision,executable_cases:$count}' >>"$results"
