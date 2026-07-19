#!/usr/bin/env bash
set -euo pipefail

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
emacs_bin=${EMACS_BIN:-/home/kaki/worktrees/emacs-extra-cursors/src/emacs}
export SELECTION_FIRST_GUI_LOG=${SELECTION_FIRST_GUI_LOG:-/tmp/selection-first-native-gui-smoke.log}
rm -f "$SELECTION_FIRST_GUI_LOG"

exec xvfb-run -a "$emacs_bin" --quick \
  -L "$root/lisp" \
  -l "$root/test/selection-first-native-gui-smoke.el"
