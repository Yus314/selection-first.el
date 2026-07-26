#!/usr/bin/env bash
set -euo pipefail
root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
tmp=$(mktemp -d "${TMPDIR:-/tmp}/selection-first-vimgolf-test.XXXXXX")
trap 'rm -rf -- "$tmp"' EXIT
corpus="$tmp/corpus"
manifest="$tmp/selection-first-manifest.json"
mkdir -p "$corpus/case-a" "$corpus/case-b"
printf 'a\nb\nc\n' >"$corpus/case-a/in"
printf '1. a\n2. b\n3. c\n' >"$corpus/case-a/out"
printf '2Ci<c-r>#.<space><esc><space>q\n' >"$corpus/case-a/cmd"
printf 'one two\n' >"$corpus/case-b/in"
printf 'one two\n' >"$corpus/case-b/out"
printf '<space>q\n' >"$corpus/case-b/cmd"

input_sha=$(sha256sum "$corpus/case-a/in"); input_sha=${input_sha%% *}
output_sha=$(sha256sum "$corpus/case-a/out"); output_sha=${output_sha%% *}
command_sha=$(sha256sum "$corpus/case-a/cmd"); command_sha=${command_sha%% *}
jq -nc \
  --arg input_sha "$input_sha" \
  --arg output_sha "$output_sha" \
  --arg command_sha "$command_sha" \
  '{schema:"selection-first-vimgolf-manifest-v1",cases:[{
     id:"case-a",input_sha256:$input_sha,output_sha256:$output_sha,
     command_sha256:$command_sha,
     events:["M-2","C","i","C-r","#",".","SPC","M-RET"],
     oracle:"final-bytes-only",note:"reviewed synthetic translation"}]}' \
  >"$manifest"

SELECTION_FIRST_VIMGOLF_MANIFEST="$manifest" \
  "${BASH:-bash}" "$root/scripts/vimgolf-corpus.sh" --inventory "$corpus" \
  >"$tmp/report.jsonl"
jq -e -s '
  length == 3 and
  .[0].type == "case" and .[0].id == "case-a" and
  .[0].kakoune.total_events == 10 and
  .[0].kakoune.edit_events == 8 and
  .[0].save_exit.events == 2 and
  .[0].selection_first.status == "supported" and
  .[0].selection_first.events == 8 and
  .[0].selection_first.run_status == "not-run" and
  .[0].selection_first.oracle == "final-bytes-only" and
  (.[0].input_sha256 | test("^[0-9a-f]{64}$")) and
  .[1].type == "case" and .[1].id == "case-b" and
  .[1].kakoune.total_events == 2 and
  .[1].kakoune.edit_events == 0 and
  .[1].selection_first.status == "unsupported" and
  .[1].selection_first.events == null and
  .[2].type == "summary" and
  .[2].cases == 2 and .[2].kakoune_edit_events == 8 and
  .[2].save_exit_events == 4 and
  .[2].selection_first_supported == 1 and
  .[2].selection_first_unsupported == 1 and
  .[2].parity_claim == "blocked"
' "$tmp/report.jsonl" >/dev/null

required_ids="$tmp/required-ids.txt"
printf '%s\n' 'case-a' >"$required_ids"
SELECTION_FIRST_VIMGOLF_MANIFEST="$manifest" \
  SELECTION_FIRST_VIMGOLF_REQUIRED_IDS="$required_ids" \
  "${BASH:-bash}" "$root/scripts/vimgolf-corpus.sh" --inventory "$corpus" \
  >"$tmp/required-ids.jsonl"
jq '.cases = []' "$manifest" >"$tmp/empty-required-manifest.json"
set +e
SELECTION_FIRST_VIMGOLF_MANIFEST="$tmp/empty-required-manifest.json" \
  SELECTION_FIRST_VIMGOLF_REQUIRED_IDS="$required_ids" \
  "${BASH:-bash}" "$root/scripts/vimgolf-corpus.sh" --inventory "$corpus" \
  >"$tmp/empty-required.stdout" 2>"$tmp/empty-required.stderr"
empty_required_rc=$?
set -e
[[ $empty_required_rc == 2 &&
   $(<"$tmp/empty-required.stderr") == *'manifest required-ID set mismatch'* ]] || {
  printf 'required-ID deletion failed to close the capability gate\n' >&2
  exit 1
}

# The runner locale is semantic input: plain C makes Kakoune's word/regexp
# handling reject accented letters.  Exercise a complete Unicode case whenever
# this test is already running with the pinned comparator in PATH.
if command -v kak >/dev/null &&
   [[ $(kak -version) == *018d402301696834f4ff8443b3cd3df70c13a137 ]]; then
  SELECTION_FIRST_VIMGOLF_NIX_ENV=1 \
    SELECTION_FIRST_VIMGOLF_MANIFEST="$manifest" \
    "${BASH:-bash}" "$root/scripts/vimgolf-corpus.sh" --run "$corpus" \
    >"$tmp/run.jsonl"
  jq -e -s '
    .[0].id == "case-a" and
    .[0].kakoune.run_status == "passed" and
    .[0].selection_first.run_status == "passed" and
    .[1].id == "case-b" and
    .[1].selection_first.run_status == "not-run" and
    .[-1].kakoune.passed == 2 and .[-1].kakoune.failed == 0 and
    .[-1].selection_first.passed == 1 and
    .[-1].selection_first.failed == 0 and
    .[-1].selection_first.error == 0 and
    .[-1].selection_first.timeout == 0
  ' "$tmp/run.jsonl" >/dev/null

  mismatch="$tmp/mismatch-corpus"
  mismatch_manifest="$tmp/mismatch-manifest.json"
  mkdir -p "$mismatch/case-a"
  cp "$corpus/case-a/in" "$corpus/case-a/cmd" "$mismatch/case-a/"
  printf 'deliberate mismatch\n' >"$mismatch/case-a/out"
  mismatch_output_sha=$(sha256sum "$mismatch/case-a/out")
  mismatch_output_sha=${mismatch_output_sha%% *}
  jq --arg digest "$mismatch_output_sha" \
    '.cases[0].output_sha256 = $digest' "$manifest" >"$mismatch_manifest"
  set +e
  SELECTION_FIRST_VIMGOLF_NIX_ENV=1 \
    SELECTION_FIRST_VIMGOLF_MANIFEST="$mismatch_manifest" \
    "${BASH:-bash}" "$root/scripts/vimgolf-corpus.sh" --run "$mismatch" \
    >"$tmp/mismatch.jsonl" 2>"$tmp/mismatch.stderr"
  mismatch_rc=$?
  set -e
  [[ $mismatch_rc == 1 ]] || {
    printf 'byte mismatch returned unexpected status: %s\n' "$mismatch_rc" >&2
    exit 1
  }
  jq -e -s '
    .[0].selection_first.run_status == "failed" and
    .[-1].selection_first.failed == 1 and .[-1].type == "summary"
  ' "$tmp/mismatch.jsonl" >/dev/null

  error_manifest="$tmp/error-manifest.json"
  jq '.cases[0].events = ["!"]' "$manifest" >"$error_manifest"
  set +e
  SELECTION_FIRST_VIMGOLF_NIX_ENV=1 \
    SELECTION_FIRST_VIMGOLF_MANIFEST="$error_manifest" \
    "${BASH:-bash}" "$root/scripts/vimgolf-corpus.sh" --run "$corpus" \
    >"$tmp/error.jsonl" 2>"$tmp/error.stderr"
  error_rc=$?
  set -e
  [[ $error_rc == 1 ]] || {
    printf 'command-loop error returned unexpected status: %s\n' "$error_rc" >&2
    exit 1
  }
  jq -e -s '
    .[0].selection_first.run_status == "error" and
    .[-1].selection_first.error == 1 and .[-1].type == "summary"
  ' "$tmp/error.jsonl" >/dev/null

  # `pre-command-hook' errors are caught by Emacs and do not prevent the
  # resolved command.  Exercise the runner's command-execute boundary directly
  # so a native escape is rejected before it can prompt or modify the fixture.
  native_work="$tmp/native-work"
  native_events="$tmp/native-events.json"
  cp "$corpus/case-a/in" "$native_work"
  printf '%s\n' '["M-x"]' >"$native_events"
  set +e
  SELECTION_FIRST_VIMGOLF_WORK="$native_work" \
    SELECTION_FIRST_VIMGOLF_EVENTS="$native_events" \
    timeout 5 emacs --batch --quick -L "$root/lisp" \
      -l "$root/test/selection-first-vimgolf-runner.el" \
      >"$tmp/native.stdout" 2>"$tmp/native.stderr"
  native_rc=$?
  set -e
  [[ $native_rc != 0 && $native_rc != 124 ]] || {
    printf 'native command audit did not fail closed: %s\n' "$native_rc" >&2
    exit 1
  }
  cmp -s "$corpus/case-a/in" "$native_work" || {
    printf 'native command audit changed the disposable fixture\n' >&2
    exit 1
  }
  [[ $(<"$tmp/native.stderr") == *'selection-first-native-once'* ]] || {
    printf 'native command audit failed for the wrong reason\n' >&2
    exit 1
  }

  cp "$corpus/case-a/in" "$native_work"
  printf '%s\n' '["M-RET"]' >"$native_events"
  set +e
  SELECTION_FIRST_VIMGOLF_WORK="$native_work" \
    SELECTION_FIRST_VIMGOLF_EVENTS="$native_events" \
    timeout 5 emacs --batch --quick -L "$root/lisp" \
      -l "$root/test/selection-first-vimgolf-runner.el" \
      >"$tmp/normal-mret.stdout" 2>"$tmp/normal-mret.stderr"
  normal_mret_rc=$?
  set -e
  [[ $normal_mret_rc != 0 && $normal_mret_rc != 124 ]] || {
    printf 'normal-state M-RET did not fail closed: %s\n' "$normal_mret_rc" >&2
    exit 1
  }
  cmp -s "$corpus/case-a/in" "$native_work" || {
    printf 'normal-state M-RET changed the disposable fixture\n' >&2
    exit 1
  }

  colon_work="$tmp/colon-work"
  colon_events="$tmp/colon-events.json"
  printf 'a\n' >"$colon_work"
  printf '%s\n' '["i","COLON","<escape>"]' >"$colon_events"
  SELECTION_FIRST_VIMGOLF_WORK="$colon_work" \
    SELECTION_FIRST_VIMGOLF_EVENTS="$colon_events" \
    emacs --batch --quick -L "$root/lisp" \
      -l "$root/test/selection-first-vimgolf-runner.el" \
      >"$tmp/colon.stdout" 2>"$tmp/colon.stderr"
  printf ':a\n' >"$tmp/colon-expected"
  cmp -s "$tmp/colon-expected" "$colon_work" || {
    printf 'COLON payload token decoded incorrectly\n' >&2
    exit 1
  }

  printf 'a\n' >"$colon_work"
  printf '%s\n' '["COLON"]' >"$colon_events"
  set +e
  SELECTION_FIRST_VIMGOLF_WORK="$colon_work" \
    SELECTION_FIRST_VIMGOLF_EVENTS="$colon_events" \
    timeout 5 emacs --batch --quick -L "$root/lisp" \
      -l "$root/test/selection-first-vimgolf-runner.el" \
      >"$tmp/colon-native.stdout" 2>"$tmp/colon-native.stderr"
  colon_native_rc=$?
  set -e
  [[ $colon_native_rc != 0 && $colon_native_rc != 124 ]] || {
    printf 'normal-state COLON did not fail closed: %s\n' "$colon_native_rc" >&2
    exit 1
  }
  printf 'a\n' >"$tmp/colon-original"
  cmp -s "$tmp/colon-original" "$colon_work" || {
    printf 'normal-state COLON changed the disposable fixture\n' >&2
    exit 1
  }
  [[ $(<"$tmp/colon-native.stderr") == *'selection-first-native-key-once'* ]] || {
    printf 'normal-state COLON failed for the wrong reason\n' >&2
    exit 1
  }

  capture_work="$tmp/capture-work"
  capture_events="$tmp/capture-events.json"
  printf 'a' >"$capture_work"
  printf '%s\n' '["%","M-R",".","RET","BACKSLASH","&","X","RET"]' >"$capture_events"
  SELECTION_FIRST_VIMGOLF_WORK="$capture_work" \
    SELECTION_FIRST_VIMGOLF_EVENTS="$capture_events" \
    emacs --batch --quick -L "$root/lisp" \
      -l "$root/test/selection-first-vimgolf-runner.el" \
      >"$tmp/capture.stdout" 2>"$tmp/capture.stderr"
  printf 'aX' >"$tmp/capture-expected"
  cmp -s "$tmp/capture-expected" "$capture_work" || {
    printf 'BACKSLASH capture-template payload decoded incorrectly\n' >&2
    exit 1
  }

  printf 'a' >"$capture_work"
  printf '%s\n' '["BACKSLASH"]' >"$capture_events"
  set +e
  SELECTION_FIRST_VIMGOLF_WORK="$capture_work" \
    SELECTION_FIRST_VIMGOLF_EVENTS="$capture_events" \
    timeout 5 emacs --batch --quick -L "$root/lisp" \
      -l "$root/test/selection-first-vimgolf-runner.el" \
      >"$tmp/backslash-native.stdout" 2>"$tmp/backslash-native.stderr"
  backslash_native_rc=$?
  set -e
  [[ $backslash_native_rc != 0 && $backslash_native_rc != 124 ]] || {
    printf 'normal-state BACKSLASH did not fail closed: %s\n' "$backslash_native_rc" >&2
    exit 1
  }
  printf 'a' >"$tmp/backslash-original"
  cmp -s "$tmp/backslash-original" "$capture_work" || {
    printf 'normal-state BACKSLASH changed the disposable fixture\n' >&2
    exit 1
  }

  quoted_tab_work="$tmp/quoted-tab-work"
  quoted_tab_events="$tmp/quoted-tab-events.json"
  printf 'a\n' >"$quoted_tab_work"
  printf '%s\n' '["%","M-i","C-q","TAB","RET"]' >"$quoted_tab_events"
  SELECTION_FIRST_VIMGOLF_WORK="$quoted_tab_work" \
    SELECTION_FIRST_VIMGOLF_EVENTS="$quoted_tab_events" \
    emacs --batch --quick -L "$root/lisp" \
      -l "$root/test/selection-first-vimgolf-runner.el" \
      >"$tmp/quoted-tab.stdout" 2>"$tmp/quoted-tab.stderr"
  printf '\ta\n' >"$tmp/quoted-tab-expected"
  cmp -s "$tmp/quoted-tab-expected" "$quoted_tab_work" || {
    printf 'C-q TAB prompt payload decoded incorrectly\n' >&2
    exit 1
  }

  quoted_newline_work="$tmp/quoted-newline-work"
  quoted_newline_events="$tmp/quoted-newline-events.json"
  printf 'a\n' >"$quoted_newline_work"
  printf '%s\n' '["M-i","C-q","C-j","RET"]' >"$quoted_newline_events"
  SELECTION_FIRST_VIMGOLF_WORK="$quoted_newline_work" \
    SELECTION_FIRST_VIMGOLF_EVENTS="$quoted_newline_events" \
    emacs --batch --quick -L "$root/lisp" \
      -l "$root/test/selection-first-vimgolf-runner.el" \
      >"$tmp/quoted-newline.stdout" 2>"$tmp/quoted-newline.stderr"
  printf '\na\n' >"$tmp/quoted-newline-expected"
  cmp -s "$tmp/quoted-newline-expected" "$quoted_newline_work" || {
    printf 'C-q C-j prompt payload decoded incorrectly\n' >&2
    exit 1
  }

  printf 'a\n' >"$quoted_newline_work"
  printf '%s\n' '["C-j"]' >"$quoted_newline_events"
  set +e
  SELECTION_FIRST_VIMGOLF_WORK="$quoted_newline_work" \
    SELECTION_FIRST_VIMGOLF_EVENTS="$quoted_newline_events" \
    timeout 5 emacs --batch --quick -L "$root/lisp" \
      -l "$root/test/selection-first-vimgolf-runner.el" \
      >"$tmp/quoted-newline-native.stdout" 2>"$tmp/quoted-newline-native.stderr"
  quoted_newline_native_rc=$?
  set -e
  [[ $quoted_newline_native_rc != 0 && $quoted_newline_native_rc != 124 ]] || {
    printf 'normal-state C-j did not fail closed: %s\n' "$quoted_newline_native_rc" >&2
    exit 1
  }
  printf 'a\n' >"$tmp/quoted-newline-original"
  cmp -s "$tmp/quoted-newline-original" "$quoted_newline_work" || {
    printf 'normal-state C-j changed the disposable fixture\n' >&2
    exit 1
  }
  [[ $(<"$tmp/quoted-newline-native.stderr") == *'resolved outside modal grammar: electric-newline-and-maybe-indent'* ]] || {
    printf 'normal-state C-j failed for the wrong reason\n' >&2
    exit 1
  }

  printf 'a\n' >"$quoted_tab_work"
  printf '%s\n' '["C-q"]' >"$quoted_tab_events"
  set +e
  SELECTION_FIRST_VIMGOLF_WORK="$quoted_tab_work" \
    SELECTION_FIRST_VIMGOLF_EVENTS="$quoted_tab_events" \
    timeout 5 emacs --batch --quick -L "$root/lisp" \
      -l "$root/test/selection-first-vimgolf-runner.el" \
      >"$tmp/quoted-tab-native.stdout" 2>"$tmp/quoted-tab-native.stderr"
  quoted_tab_native_rc=$?
  set -e
  [[ $quoted_tab_native_rc != 0 && $quoted_tab_native_rc != 124 ]] || {
    printf 'normal-state C-q did not fail closed: %s\n' "$quoted_tab_native_rc" >&2
    exit 1
  }
  printf 'a\n' >"$tmp/quoted-tab-original"
  cmp -s "$tmp/quoted-tab-original" "$quoted_tab_work" || {
    printf 'normal-state C-q changed the disposable fixture\n' >&2
    exit 1
  }
  [[ $(<"$tmp/quoted-tab-native.stderr") == *'resolved outside modal grammar: quoted-insert'* ]] || {
    printf 'normal-state C-q failed for the wrong reason\n' >&2
    exit 1
  }

  printf 'a\n' >"$quoted_tab_work"
  printf '%s\n' '["i","C-q","TAB","<escape>"]' >"$quoted_tab_events"
  set +e
  SELECTION_FIRST_VIMGOLF_WORK="$quoted_tab_work" \
    SELECTION_FIRST_VIMGOLF_EVENTS="$quoted_tab_events" \
    timeout 5 emacs --batch --quick -L "$root/lisp" \
      -l "$root/test/selection-first-vimgolf-runner.el" \
      >"$tmp/quoted-tab-typing.stdout" 2>"$tmp/quoted-tab-typing.stderr"
  quoted_tab_typing_rc=$?
  set -e
  [[ $quoted_tab_typing_rc != 0 && $quoted_tab_typing_rc != 124 ]] || {
    printf 'typing-state C-q did not fail closed: %s\n' "$quoted_tab_typing_rc" >&2
    exit 1
  }
  cmp -s "$tmp/quoted-tab-original" "$quoted_tab_work" || {
    printf 'typing-state C-q changed the disposable fixture\n' >&2
    exit 1
  }
  [[ $(<"$tmp/quoted-tab-typing.stderr") == *'resolved outside modal grammar: quoted-insert'* ]] || {
    printf 'typing-state C-q failed for the wrong reason\n' >&2
    exit 1
  }

  unicode="$tmp/unicode"
  empty_manifest="$tmp/empty-manifest.json"
  mkdir -p "$unicode/unicode-word"
  printf 'ô' >"$unicode/unicode-word/in"
  printf 'X\n' >"$unicode/unicode-word/out"
  printf '%%s\\w<ret>rX<space>q\n' >"$unicode/unicode-word/cmd"
  printf '%s\n' '{"schema":"selection-first-vimgolf-manifest-v1","cases":[]}' \
    >"$empty_manifest"
  SELECTION_FIRST_VIMGOLF_NIX_ENV=1 \
    SELECTION_FIRST_VIMGOLF_MANIFEST="$empty_manifest" \
    "${BASH:-bash}" "$root/scripts/vimgolf-corpus.sh" --run "$unicode" \
    >"$tmp/unicode.jsonl"
  jq -e -s '.[0].kakoune.run_status == "passed" and
            .[-1].kakoune.passed == 1 and .[-1].kakoune.failed == 0' \
    "$tmp/unicode.jsonl" >/dev/null
fi

assert_manifest_rejected() {
  local expected=$1
  if SELECTION_FIRST_VIMGOLF_MANIFEST="$manifest" \
       "${BASH:-bash}" "$root/scripts/vimgolf-corpus.sh" --inventory "$corpus" \
       >"$tmp/rejected.stdout" 2>"$tmp/rejected.stderr"; then
    printf 'invalid manifest unexpectedly passed: %s\n' "$expected" >&2
    exit 1
  fi
  [[ $(<"$tmp/rejected.stderr") == *"$expected"* ]] || {
    printf 'manifest failed for the wrong reason; expected: %s\n' "$expected" >&2
    exit 1
  }
}

cp "$manifest" "$tmp/valid-manifest.json"
jq '.cases += [.cases[0]]' "$tmp/valid-manifest.json" >"$manifest"
assert_manifest_rejected 'duplicate challenge id'

jq '.cases[0].id = "unknown-case"' "$tmp/valid-manifest.json" >"$manifest"
assert_manifest_rejected 'unknown challenge id: unknown-case'

jq '.cases[0].events = ["M-x"]' "$tmp/valid-manifest.json" >"$manifest"
assert_manifest_rejected 'inadmissible selection-first event token'

jq '.cases[0].events = ["a\nb"]' "$tmp/valid-manifest.json" >"$manifest"
assert_manifest_rejected 'inadmissible selection-first event token'

jq '.cases[0].events = [":"]' "$tmp/valid-manifest.json" >"$manifest"
assert_manifest_rejected 'inadmissible selection-first event token'

jq '.cases[0].events = ["COLON"]' "$tmp/valid-manifest.json" >"$manifest"
SELECTION_FIRST_VIMGOLF_MANIFEST="$manifest" \
  "${BASH:-bash}" "$root/scripts/vimgolf-corpus.sh" --inventory "$corpus" \
    >"$tmp/colon-report.jsonl"
jq -e -s '
  .[0].selection_first.status == "supported" and
  .[0].selection_first.events == 1
' "$tmp/colon-report.jsonl" >/dev/null

jq '.cases[0].events = ["C-q"]' "$tmp/valid-manifest.json" >"$manifest"
SELECTION_FIRST_VIMGOLF_MANIFEST="$manifest" \
  "${BASH:-bash}" "$root/scripts/vimgolf-corpus.sh" --inventory "$corpus" \
    >"$tmp/quoted-tab-report.jsonl"
jq -e -s '
  .[0].selection_first.status == "supported" and
  .[0].selection_first.events == 1
' "$tmp/quoted-tab-report.jsonl" >/dev/null

jq '.cases[0].events = ["C-j"]' "$tmp/valid-manifest.json" >"$manifest"
SELECTION_FIRST_VIMGOLF_MANIFEST="$manifest" \
  "${BASH:-bash}" "$root/scripts/vimgolf-corpus.sh" --inventory "$corpus" \
    >"$tmp/quoted-newline-report.jsonl"
jq -e -s '
  .[0].selection_first.status == "supported" and
  .[0].selection_first.events == 1
' "$tmp/quoted-newline-report.jsonl" >/dev/null

jq '.cases[0].events = ["M-R", "BACKSLASH"]' "$tmp/valid-manifest.json" >"$manifest"
SELECTION_FIRST_VIMGOLF_MANIFEST="$manifest" \
  "${BASH:-bash}" "$root/scripts/vimgolf-corpus.sh" --inventory "$corpus" \
    >"$tmp/capture-report.jsonl"
jq -e -s '
  .[0].selection_first.status == "supported" and
  .[0].selection_first.events == 2
' "$tmp/capture-report.jsonl" >/dev/null

jq '.cases[0].events = ["C-x"]' "$tmp/valid-manifest.json" >"$manifest"
assert_manifest_rejected 'save/exit or native escape event is forbidden'

jq 'del(.cases[0].input_sha256)' "$tmp/valid-manifest.json" >"$manifest"
assert_manifest_rejected 'invalid selection-first manifest schema'

jq '.cases[0].output_sha256 = ("0" * 64)' "$tmp/valid-manifest.json" >"$manifest"
assert_manifest_rejected 'fixture digest mismatch: case-a'

cp "$tmp/valid-manifest.json" "$manifest"

rm "$corpus/case-b/out"
if SELECTION_FIRST_VIMGOLF_MANIFEST="$manifest" \
   "${BASH:-bash}" "$root/scripts/vimgolf-corpus.sh" --inventory "$corpus" \
     >"$tmp/missing.stdout" 2>"$tmp/missing.stderr"; then
  printf 'missing out file unexpectedly passed\n' >&2
  exit 1
fi
[[ $(<"$tmp/missing.stderr") == *'case-b: missing in, out, or cmd'* ]] || {
  printf 'missing file failed for the wrong reason\n' >&2
  exit 1
}

printf 'one two\n' >"$corpus/case-b/out"
printf 'q\n' >"$corpus/case-b/cmd"
if SELECTION_FIRST_VIMGOLF_MANIFEST="$manifest" \
   "${BASH:-bash}" "$root/scripts/vimgolf-corpus.sh" --inventory "$corpus" \
     >"$tmp/suffix.stdout" 2>"$tmp/suffix.stderr"; then
  printf 'missing save/exit suffix unexpectedly passed\n' >&2
  exit 1
fi
[[ $(<"$tmp/suffix.stderr") == *'case-b: cmd lacks exact <space>q suffix'* ]] || {
  printf 'suffix failure had the wrong diagnostic\n' >&2
  exit 1
}

for secret in '1. a' 'one two' 'deliberate mismatch'; do
  for sink in "$tmp"/*.jsonl "$tmp"/*.stderr; do
    [[ -f $sink ]] || continue
    if grep -Fq -- "$secret" "$sink"; then
      printf 'report leaked fixture payload: %s (%s)\n' "$secret" "$sink" >&2
      exit 1
    fi
  done
done

printf 'vimgolf corpus inventory tests passed\n'
