#!/usr/bin/env bash
set -euo pipefail
shopt -s extglob nullglob
# Locale is part of Kakoune's word/regexp semantics.  Keep deterministic ASCII
# challenge ordering without degrading Unicode cases to the byte-oriented C
# locale.
export LC_ALL=C.utf8

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
mode=inventory
case ${1:-} in
  --inventory) shift ;;
  --run) mode=run; shift ;;
esac
[[ $# == 1 ]] || {
  printf 'usage: %s [--inventory|--run] GOLF_DIR\n' "$0" >&2
  exit 2
}
corpus=$(realpath "$1")
[[ -d $corpus ]] || { printf 'golf directory does not exist: %s\n' "$corpus" >&2; exit 2; }
default_manifest=$root/test/selection-first-vimgolf-manifest.json
default_required_ids=$root/test/selection-first-vimgolf-required-ids.txt
manifest=${SELECTION_FIRST_VIMGOLF_MANIFEST:-$default_manifest}
required_ids=${SELECTION_FIRST_VIMGOLF_REQUIRED_IDS:-}
if [[ -z $required_ids && $manifest == "$default_manifest" ]]; then
  required_ids=$default_required_ids
fi
[[ -f $manifest ]] || {
  printf 'selection-first manifest does not exist: %s\n' "$manifest" >&2
  exit 2
}
if [[ -n $required_ids && ! -f $required_ids ]]; then
  printf 'selection-first required-ID ledger does not exist: %s\n' "$required_ids" >&2
  exit 2
fi

for tool in base64 jq sha256sum realpath; do
  command -v "$tool" >/dev/null || { printf 'required tool is unavailable: %s\n' "$tool" >&2; exit 2; }
done

if [[ $mode == run && ${SELECTION_FIRST_VIMGOLF_NIX_ENV:-} != 1 ]]; then
  exec nix develop "path:$root" -c env \
    SELECTION_FIRST_VIMGOLF_NIX_ENV=1 \
    SELECTION_FIRST_GOLF_PINNED_ENV=1 \
    bash "$0" --run "$corpus"
fi

revision=018d402301696834f4ff8443b3cd3df70c13a137
kak=
timeout_bin=
if [[ $mode == run ]]; then
  for tool in emacs kak timeout cmp; do
    command -v "$tool" >/dev/null || { printf 'required run tool is unavailable: %s\n' "$tool" >&2; exit 2; }
  done
  kak=$(command -v kak)
  timeout_bin=$(command -v timeout)
  actual=$($kak -version)
  actual=${actual##* }
  actual=${actual#v}
  [[ $actual == "$revision" ]] || {
    printf 'expected pinned Kakoune %s, actual binary reports %s\n' "$revision" "$actual" >&2
    exit 2
  }
fi

count_events() {
  local rest=$1 count=0 token
  while [[ -n $rest ]]; do
    if [[ $rest == '<'* ]]; then
      [[ $rest == *'>'* ]] || return 1
      token=${rest%%\>*}
      token+='>'
      [[ $token != *[$'\n\r\t ']* ]] || return 1
      rest=${rest#"$token"}
    else
      rest=${rest:1}
    fi
    count=$((count + 1))
  done
  printf '%s' "$count"
}

selection_event_admissible_p() {
  local token=$1
  case $token in
    C-x|C-s|C-c)
      printf 'save/exit or native escape event is forbidden: %s\n' "$token" >&2
      return 1
      ;;
    :|M-x) return 1 ;;
    '<escape>'|'<backspace>'|'<delete>'|SPC|RET|TAB|DEL|COLON|DQUOTE|BACKSLASH|C-q|C-j|C-r|C-d|C-g|C-u)
      return 0
      ;;
    M-[0-9]|M--|M-C|M-RET|M-\(|M-\)|C-M-c|C-M-S-c|C-M-n|C-M-p|C-f|C-S-f|M-f|M-F|C-M-f|C-M-S-f|M-.|M-\;|M-,|M-m|M-s|M-/|C-/|C-M-/|M-r|M-R|M-S|M-k|M-K|M-y|M-i|M-a|M-p|M-l|M-c|M-t|M-u|M-o)
      return 0
      ;;
  esac
  [[ ${#token} == 1 && $token != [[:space:]] && $token != [[:cntrl:]] &&
     $token != '"' && $token != \\ ]]
}

declare -A challenge_ids=()
for challenge in "$corpus"/*; do
  [[ -d $challenge ]] || continue
  id=${challenge##*/}
  [[ $id =~ ^[A-Za-z0-9@._-]+$ ]] || { printf 'unsafe challenge id: %s\n' "$id" >&2; exit 2; }
  if [[ ! -f $challenge/in || ! -f $challenge/out || ! -f $challenge/cmd ]]; then
    printf '%s: missing in, out, or cmd\n' "$id" >&2
    exit 2
  fi
  challenge_ids["$id"]=1
done
[[ ${#challenge_ids[@]} -gt 0 ]] || {
  printf 'golf directory contains no challenge directories\n' >&2
  exit 2
}

if ! jq -e '
  type == "object" and
  keys == ["cases","schema"] and
  .schema == "selection-first-vimgolf-manifest-v1" and
  (.cases | type == "array") and
  all(.cases[];
      (type == "object") and
      (((keys - ["command_sha256","events","id","input_sha256","note",
                 "oracle","output_sha256"]) | length) == 0) and
      has("id") and has("input_sha256") and has("output_sha256") and
      has("command_sha256") and has("events") and has("oracle") and
      (.id | (type == "string") and test("^[A-Za-z0-9@._-]+$")) and
      (.input_sha256 | (type == "string") and test("^[0-9a-f]{64}$")) and
      (.output_sha256 | (type == "string") and test("^[0-9a-f]{64}$")) and
      (.command_sha256 | (type == "string") and test("^[0-9a-f]{64}$")) and
      (.events | (type == "array") and (length > 0) and
                 all(.[]; type == "string")) and
      (.oracle == "final-bytes-only") and
      ((has("note") | not) or
       ((.note | type) == "string" and (.note | length) > 0 and
        (.note | contains("\n") | not))))
' "$manifest" >/dev/null; then
  printf 'invalid selection-first manifest schema: %s\n' "$manifest" >&2
  exit 2
fi

duplicate_id=$(jq -r '[.cases[].id] | group_by(.)[] | select(length > 1) | .[0]' \
  "$manifest" | head -n 1)
[[ -z $duplicate_id ]] || {
  printf 'duplicate challenge id in selection-first manifest: %s\n' "$duplicate_id" >&2
  exit 2
}

if [[ -n $required_ids ]]; then
  required_ids_json=$(jq -Rn '[inputs | select(length > 0)]' "$required_ids")
  if ! jq -e --argjson ids "$required_ids_json" '
      ($ids | length > 0) and
      ($ids | all(.[]; test("^[A-Za-z0-9@._-]+$"))) and
      (($ids | unique | length) == ($ids | length)) and
      (([.cases[].id] | sort) == ($ids | sort))
    ' "$manifest" >/dev/null; then
    printf 'selection-first manifest required-ID set mismatch: %s\n' "$required_ids" >&2
    exit 2
  fi
fi

declare -A selection_input_digest=()
declare -A selection_output_digest=()
declare -A selection_command_digest=()
declare -A selection_events=()
declare -A selection_event_count=()
declare -A selection_oracle=()
while IFS=$'\t' read -r id input_sha output_sha command_sha events_b64 oracle; do
  [[ -n ${challenge_ids[$id]+set} ]] || {
    printf 'unknown challenge id: %s\n' "$id" >&2
    exit 2
  }
  events_json=$(printf '%s' "$events_b64" | base64 --decode)
  while IFS= read -r token_b64; do
    token=$(printf '%s' "$token_b64" | base64 --decode)
    if ! selection_event_admissible_p "$token"; then
      if [[ $token != C-x && $token != C-s && $token != C-c ]]; then
        printf 'inadmissible selection-first event token: %s\n' "$token" >&2
      fi
      exit 2
    fi
  done < <(jq -r '.[] | @base64' <<<"$events_json")
  selection_input_digest["$id"]=$input_sha
  selection_output_digest["$id"]=$output_sha
  selection_command_digest["$id"]=$command_sha
  selection_events["$id"]=$events_json
  selection_event_count["$id"]=$(jq 'length' <<<"$events_json")
  selection_oracle["$id"]=$oracle
done < <(jq -r '.cases[] |
  [.id,.input_sha256,.output_sha256,.command_sha256,
   (.events | @base64),.oracle] | @tsv' "$manifest")

source_revision=unknown
source_dirty=null
if git -C "$corpus" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  source_revision=$(git -C "$corpus" rev-parse HEAD)
  if [[ -n $(git -C "$corpus" status --short) ]]; then source_dirty=true; else source_dirty=false; fi
fi

tmp=$(mktemp -d "${TMPDIR:-/tmp}/selection-first-vimgolf.XXXXXX")
trap 'rm -rf -- "$tmp"' EXIT

cases=0
total_events=0
edit_events=0
save_exit_events=0
kak_passed=0
kak_failed=0
kak_not_run=0
selection_unsupported=0
selection_supported=0
selection_passed=0
selection_failed=0
selection_error=0
selection_timeout=0
selection_not_run=0

for challenge in "$corpus"/*; do
  [[ -d $challenge ]] || continue
  id=${challenge##*/}
  cmd_text=$(<"$challenge/cmd")
  [[ $cmd_text != *$'\n'* && $cmd_text != *$'\r'* ]] || {
    printf '%s: cmd must contain exactly one logical line\n' "$id" >&2
    exit 2
  }
  [[ $cmd_text == *'<space>q' ]] || {
    printf '%s: cmd lacks exact <space>q suffix\n' "$id" >&2
    exit 2
  }
  core=${cmd_text%'<space>q'}
  count=$(count_events "$cmd_text") || {
    printf '%s: malformed event token stream\n' "$id" >&2
    exit 2
  }
  core_count=$(count_events "$core") || {
    printf '%s: malformed core event token stream\n' "$id" >&2
    exit 2
  }
  [[ $((count - core_count)) == 2 ]] || {
    printf '%s: save/exit suffix did not decode to two events\n' "$id" >&2
    exit 2
  }

  input_digest=$(sha256sum "$challenge/in"); input_digest=${input_digest%% *}
  output_digest=$(sha256sum "$challenge/out"); output_digest=${output_digest%% *}
  command_digest=$(sha256sum "$challenge/cmd"); command_digest=${command_digest%% *}
  selection_status=unsupported
  selection_count=null
  selection_run_status=not-run
  selection_oracle_label=null
  if [[ -n ${selection_events[$id]+set} ]]; then
    if [[ ${selection_input_digest[$id]} != "$input_digest" ||
          ${selection_output_digest[$id]} != "$output_digest" ||
          ${selection_command_digest[$id]} != "$command_digest" ]]; then
      printf 'fixture digest mismatch: %s\n' "$id" >&2
      exit 2
    fi
    selection_status=supported
    selection_count=${selection_event_count[$id]}
    selection_oracle_label=$(jq -Rn --arg value "${selection_oracle[$id]}" '$value')
    selection_supported=$((selection_supported + 1))
  else
    selection_unsupported=$((selection_unsupported + 1))
  fi
  run_status=not-run
  if [[ $mode == run ]]; then
    cp "$challenge/in" "$tmp/work"
    keys=${cmd_text//\'/\'\'\'\'}
    command="map global user q ':set-option buffer finaleol present;write;kill<ret>'
             try 'exec -with-maps ''$keys'''
             exec i 'did not quit' <esc>
             wq!"
    set +e
    "$timeout_bin" 20 "$kak" "$tmp/work" -ui dummy -n -e "$command" \
      >"$tmp/kak.stdout" 2>"$tmp/kak.stderr"
    rc=$?
    set -e
    if [[ $rc == 124 ]]; then
      run_status=timeout
      kak_failed=$((kak_failed + 1))
    elif [[ $rc != 0 ]]; then
      run_status=error
      kak_failed=$((kak_failed + 1))
    elif cmp -s "$challenge/out" "$tmp/work"; then
      run_status=passed
      kak_passed=$((kak_passed + 1))
    else
      run_status=failed
      kak_failed=$((kak_failed + 1))
    fi
  else
    kak_not_run=$((kak_not_run + 1))
  fi

  if [[ $selection_status == supported ]]; then
    if [[ $mode == run ]]; then
      selection_work="$tmp/selection-$id.work"
      selection_event_file="$tmp/selection-$id.events.json"
      cp "$challenge/in" "$selection_work"
      printf '%s\n' "${selection_events[$id]}" >"$selection_event_file"
      set +e
      SELECTION_FIRST_VIMGOLF_WORK="$selection_work" \
        SELECTION_FIRST_VIMGOLF_EVENTS="$selection_event_file" \
        "$timeout_bin" 20 emacs --batch --quick -L "$root/lisp" \
        -l "$root/test/selection-first-vimgolf-runner.el" \
        >"$tmp/selection-$id.stdout" 2>"$tmp/selection-$id.stderr"
      selection_rc=$?
      set -e
      if [[ $selection_rc == 124 ]]; then
        selection_run_status=timeout
        selection_timeout=$((selection_timeout + 1))
      elif [[ $selection_rc != 0 ]]; then
        selection_run_status=error
        selection_error=$((selection_error + 1))
      elif cmp -s "$challenge/out" "$selection_work"; then
        selection_run_status=passed
        selection_passed=$((selection_passed + 1))
      else
        selection_run_status=failed
        selection_failed=$((selection_failed + 1))
      fi
    else
      selection_not_run=$((selection_not_run + 1))
    fi
  fi

  jq -nc \
    --arg schema selection-first-vimgolf-corpus-v1 \
    --arg id "$id" \
    --arg input_sha256 "$input_digest" \
    --arg output_sha256 "$output_digest" \
    --arg command_sha256 "$command_digest" \
    --arg run_status "$run_status" \
    --arg selection_status "$selection_status" \
    --arg selection_run_status "$selection_run_status" \
    --argjson selection_events "$selection_count" \
    --argjson selection_oracle "$selection_oracle_label" \
    --argjson total "$count" \
    --argjson edit "$core_count" \
    '{schema:$schema,type:"case",id:$id,
      input_sha256:$input_sha256,output_sha256:$output_sha256,
      command_sha256:$command_sha256,
      kakoune:{total_events:$total,edit_events:$edit,run_status:$run_status,
               oracle:"final-bytes-only"},
      save_exit:{events:2,sequence:"<space> q",fixture_mapping:true,
                 finaleol:"present"},
      selection_first:{status:$selection_status,events:$selection_events,
                       run_status:$selection_run_status,oracle:$selection_oracle}}'

  cases=$((cases + 1))
  total_events=$((total_events + count))
  edit_events=$((edit_events + core_count))
  save_exit_events=$((save_exit_events + 2))
done

[[ $cases -gt 0 ]] || { printf 'golf directory contains no challenge directories\n' >&2; exit 2; }

jq -nc \
  --arg schema selection-first-vimgolf-corpus-v1 \
  --arg source_revision "$source_revision" \
  --arg comparator_revision "$revision" \
  --arg mode "$mode" \
  --argjson source_dirty "$source_dirty" \
  --argjson cases "$cases" \
  --argjson total_events "$total_events" \
  --argjson edit_events "$edit_events" \
  --argjson save_events "$save_exit_events" \
  --argjson passed "$kak_passed" \
  --argjson failed "$kak_failed" \
  --argjson not_run "$kak_not_run" \
  --argjson supported "$selection_supported" \
  --argjson unsupported "$selection_unsupported" \
  --argjson selection_passed "$selection_passed" \
  --argjson selection_failed "$selection_failed" \
  --argjson selection_error "$selection_error" \
  --argjson selection_timeout "$selection_timeout" \
  --argjson selection_not_run "$selection_not_run" \
  '{schema:$schema,type:"summary",mode:$mode,
    source_revision:$source_revision,source_dirty:$source_dirty,
    comparator_revision:$comparator_revision,cases:$cases,
    kakoune_total_events:$total_events,kakoune_edit_events:$edit_events,
    save_exit_events:$save_events,
    kakoune:{passed:$passed,failed:$failed,not_run:$not_run},
    selection_first_supported:$supported,
    selection_first_unsupported:$unsupported,
    selection_first:{passed:$selection_passed,failed:$selection_failed,
                     error:$selection_error,timeout:$selection_timeout,
                     not_run:$selection_not_run},
    parity_claim:"blocked"}'

if [[ $mode == run ]]; then
  failed_run=0
  if [[ $kak_failed -gt 0 ]]; then
    printf 'pinned Kakoune baseline failed %s/%s challenge(s)\n' "$kak_failed" "$cases" >&2
    failed_run=1
  fi
  selection_failures=$((selection_failed + selection_error + selection_timeout))
  if [[ $selection_failures -gt 0 ]]; then
    printf 'selection-first failed %s/%s supported challenge(s)\n' \
      "$selection_failures" "$selection_supported" >&2
    failed_run=1
  fi
  exit "$failed_run"
fi
