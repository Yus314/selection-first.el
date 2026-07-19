#!/usr/bin/env bash
set -euo pipefail

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
emacs_root=${EMACS_ROOT:-/home/kaki/worktrees/emacs-extra-cursors}
emacs_bin=${EMACS_BIN:-${emacs_root}/src/emacs}
emacsclient_bin=${EMACSCLIENT_BIN:-${emacs_root}/lib-src/emacsclient}
server_name=selection-first-physical-qualification-$$
state_dir=$(mktemp -d /tmp/selection-first-physical-daemon.XXXXXX)
export HOME=$state_dir
export XDG_CONFIG_HOME=$state_dir/config
export XDG_CACHE_HOME=$state_dir/cache
export XDG_STATE_HOME=$state_dir/state
export XDG_RUNTIME_DIR=$state_dir/runtime
mkdir -p "$XDG_CONFIG_HOME" "$XDG_CACHE_HOME" "$XDG_STATE_HOME" "$XDG_RUNTIME_DIR"
export SELECTION_FIRST_GUI_LOG=$state_dir/gui-smoke.log

cleanup() {
  "$emacsclient_bin" -s "$server_name" --eval '(kill-emacs 0)' >/dev/null 2>&1 || true
  rm -rf "$state_dir"
}
trap cleanup EXIT

"$emacs_bin" -Q --daemon="$server_name" -L "$root/lisp"

for _ in $(seq 1 100); do
  if "$emacsclient_bin" -s "$server_name" --eval t >/dev/null 2>&1; then
    break
  fi
  sleep 0.05
done
"$emacsclient_bin" -s "$server_name" --eval t >/dev/null

# Create a real graphical frame inside the named daemon.  Loading the GUI
# fixture runs real selection-first commands and deliberately terminates the
# daemon after writing content-free success/failure evidence.
set +e
"$emacsclient_bin" -s "$server_name" --eval \
  "(progn
     (select-frame-set-input-focus (make-frame-on-display (getenv \"DISPLAY\")))
     (load-file \"$root/test/selection-first-native-gui-smoke.el\"))" \
  >/dev/null 2>&1
client_status=$?
set -e

for _ in $(seq 1 100); do
  if ! "$emacsclient_bin" -s "$server_name" --eval t >/dev/null 2>&1; then
    break
  fi
  sleep 0.05
done

# The fixture is authoritative because killing the daemon disconnects the
# client and its exit status is transport-dependent.
test -f "$SELECTION_FIRST_GUI_LOG"
last_line=$(python -c 'import sys; print(open(sys.argv[1]).read().splitlines()[-1])' \
  "$SELECTION_FIRST_GUI_LOG")
printf 'daemon-client-status=%s %s\n' "$client_status" "$last_line"
[[ $last_line == ok\ * ]]
