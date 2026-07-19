#!/usr/bin/env bash
set -euo pipefail

repo_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
default_emacs_root=/home/kaki/worktrees/emacs-extra-cursors-explicit-state
emacs_root=${EMACS_ROOT:-$default_emacs_root}
emacs_bin=${EMACS_BIN:-$emacs_root/src/emacs}
mode=interactive

usage() {
  printf '%s\n' \
    'Usage: scripts/human-dogfood.sh [--check]' \
    '' \
    'Launches selection-first in an isolated graphical Emacs using the' \
    'explicit-state extra-cursor prototype.  It does not load personal init' \
    'files or documents.' \
    '' \
    'Environment overrides:' \
    '  EMACS_ROOT=/path/to/emacs-tree' \
    '  EMACS_BIN=/path/to/emacs'
}

case ${1:-} in
  '') ;;
  --check) mode=check ;;
  -h|--help) usage; exit 0 ;;
  *) usage >&2; exit 2 ;;
esac

if [[ ! -x "$emacs_bin" ]]; then
  printf 'Patched Emacs is not executable: %s\n' "$emacs_bin" >&2
  exit 2
fi

fixture=$repo_root/test/selection-first-human-dogfood.el
if [[ ! -r "$fixture" ]]; then
  printf 'Dogfood fixture is missing: %s\n' "$fixture" >&2
  exit 2
fi

runtime_dir=$(mktemp -d "${TMPDIR:-/tmp}/selection-first-dogfood-runtime.XXXXXX")
cleanup() {
  rm -rf -- "$runtime_dir"
}
trap cleanup EXIT INT TERM
chmod 700 "$runtime_dir"
export XDG_RUNTIME_DIR=$runtime_dir

args=(--quick --no-splash -L "$repo_root/lisp" -l "$fixture")

if [[ $mode == check ]]; then
  if ! command -v xvfb-run >/dev/null 2>&1; then
    printf '%s\n' 'xvfb-run is required for --check' >&2
    exit 2
  fi
  export SELECTION_FIRST_HUMAN_DOGFOOD_CHECK=1
  ready_file=$runtime_dir/ready
  export SELECTION_FIRST_HUMAN_DOGFOOD_READY_FILE=$ready_file
  xvfb-run -a "$emacs_bin" "${args[@]}"
  if [[ ! -s $ready_file ]]; then
    printf '%s\n' 'Dogfood fixture exited without a readiness artifact' >&2
    exit 1
  fi
  IFS= read -r ready_line < "$ready_file"
  printf '%s\n' "$ready_line"
else
  "$emacs_bin" "${args[@]}"
fi
