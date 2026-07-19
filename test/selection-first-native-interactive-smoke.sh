#!/usr/bin/env bash
set -euo pipefail

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
emacs_root=${EMACS_ROOT:-/home/kaki/worktrees/emacs-extra-cursors}
emacs_bin=${EMACS_BIN:-${emacs_root}/src/emacs}
emacsclient_bin=${EMACSCLIENT_BIN:-${emacs_root}/lib-src/emacsclient}
screenshot=${SCREENSHOT:-/tmp/selection-first-native-command-loop.png}
state_dir=$(mktemp -d /tmp/selection-first-native-interactive.XXXXXX)
server_name=selection-first-native-interactive-$$
log=$state_dir/interactive.log
export HOME=$state_dir
export XDG_CONFIG_HOME=$state_dir/config
export XDG_CACHE_HOME=$state_dir/cache
export XDG_STATE_HOME=$state_dir/state
export XDG_RUNTIME_DIR=$state_dir/runtime
mkdir -p "$XDG_CONFIG_HOME" "$XDG_CACHE_HOME" "$XDG_STATE_HOME" "$XDG_RUNTIME_DIR"
export SELECTION_FIRST_INTERACTIVE_LOG=$log
rm -f "$log"

emacs_pid=
cleanup() {
  "$emacsclient_bin" -s "$server_name" --eval '(kill-emacs 0)' >/dev/null 2>&1 || true
  if [[ -n $emacs_pid ]]; then kill "$emacs_pid" >/dev/null 2>&1 || true; fi
  rm -rf "$state_dir"
}
trap cleanup EXIT

"$emacs_bin" -Q -L "$root/lisp" \
  --eval "(setq server-name \"$server_name\")" \
  -l "$root/test/selection-first-native-interactive-fixture.el" &
emacs_pid=$!

for _ in $(seq 1 200); do
  [[ -f $log ]] && grep -q '^ready$' "$log" && break
  sleep 0.05
done
grep -q '^ready$' "$log"

window_id=
for _ in $(seq 1 200); do
  mapfile -t ids < <(xdotool search --onlyvisible \
    --name '^selection-first-native-interactive$' 2>/dev/null || true)
  if ((${#ids[@]})); then window_id=${ids[0]}; break; fi
  sleep 0.05
done
[[ -n $window_id ]]

# These are actual X11 key events, not direct Lisp calls: gather all equal
# selections through `SPC a', move all selections through `n', then rotate the
# primary through `]'.
xdotool windowfocus --sync "$window_id" \
  key --window "$window_id" --delay 150 --clearmodifiers space a \
  key --window "$window_id" --delay 150 --clearmodifiers n \
  key --window "$window_id" --delay 150 --clearmodifiers bracketright
import -window "$window_id" "$screenshot"
# Pixels prove that all three cursor boxes remain rendered after rotation. Role
# identity is established separately by the fixture's Lisp point/mark and
# `window-extra-cursors' assertions.
pixel_result=$(python3 "$root/test/assert-physical-cursors.py" \
  "$screenshot" '32:71,80:71,128:71')

# Validation checks the still-live state before cleaning ownership and killing
# Emacs.  emacsclient transport status is not authoritative when the evaluated
# function intentionally terminates the server.
"$emacsclient_bin" -s "$server_name" --eval \
  '(selection-first-native-interactive-verify)' >/dev/null 2>&1 || true
wait "$emacs_pid" || true
emacs_pid=

last_line=$(python -c 'import sys; print(open(sys.argv[1]).read().splitlines()[-1])' "$log")
printf '%s %s screenshot=%s\n' "$last_line" "$pixel_result" "$screenshot"
[[ $last_line == ok\ * ]]
