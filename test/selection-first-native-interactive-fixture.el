;;; selection-first-native-interactive-fixture.el --- X11 command-loop fixture -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Yus314
;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:
;; Start a real graphical Emacs with this file, send `SPC a', `n', and `]' through
;; X11, then call `selection-first-native-interactive-verify' through
;; emacsclient.  No personal configuration or document contents are used.

;;; Code:

(require 'selection-first)
(require 'server)

(declare-function window-extra-cursors nil (&optional window))

(defconst selection-first-native-interactive--log-file
  (or (getenv "SELECTION_FIRST_INTERACTIVE_LOG")
      "/tmp/selection-first-native-interactive.log"))

(defun selection-first-native-interactive--log (line)
  "Append content-free LINE to the fixture log."
  (write-region (concat line "\n") nil
                selection-first-native-interactive--log-file t 'silent))

(defun selection-first-native-interactive--positions (window)
  "Return extra cursor positions installed in WINDOW."
  (mapcar (lambda (cursor)
            (if (markerp cursor) (marker-position cursor) cursor))
          (window-extra-cursors window)))

(defun selection-first-native-interactive-verify ()
  "Verify the X11-driven command loop, lifecycle cleanup, and exit."
  (condition-case err
      (let* ((owner (get-buffer "*selection-first-native-interactive*"))
             (window (selected-window))
             other away)
        (unless (and owner (eq owner (window-buffer window)))
          (error "interactive owner window is unavailable"))
        (with-current-buffer owner
          (unless (and (selection-batch-active-p)
                       (selection-first--own-session-p)
                       (= 3 (selection-batch-count)))
            (error "interactive plural session is not live"))
          (unless (and (= 10 (point)) (= 9 (mark)))
            (error "interactive primary did not rotate to the second selection"))
          (unless (equal '(4 16)
                         (selection-first-native-interactive--positions window))
            (error "interactive rotated extra endpoints differ"))
          (unless (eq 'box (window-cursor-type window))
            (error "interactive primary cursor is not box"))
          (setq away (generate-new-buffer " *selection-first-native-away*"))
          (setq other (split-window window nil 'right))
          (set-window-buffer other away)
          (select-window other)
          (run-hooks 'post-command-hook)
          (unless (and (null (window-extra-cursors window))
                       (eq 'bar (window-cursor-type window)))
            (error "interactive ownership leave did not clean up"))
          (select-window window)
          (run-hooks 'post-command-hook)
          (unless (and (equal '(4 16)
                              (selection-first-native-interactive--positions window))
                       (eq 'box (window-cursor-type window)))
            (error "interactive owner return did not reinstall"))
          (selection-first-collapse)
          (unless (and (null (window-extra-cursors window))
                       (eq 'bar (window-cursor-type window)))
            (error "interactive final cleanup did not restore"))
          (when (window-live-p other) (delete-window other))
          (when (buffer-live-p away) (kill-buffer away))
          (selection-first-native-interactive--log
           "ok command-loop=1 rotation=1 extras=2 leave-return=1 cleanup=1")))
    ((error quit)
     (selection-first-native-interactive--log
      (format "fail type=%S data=%S" (car err) (cdr err)))
     (kill-emacs 1)))
  (kill-emacs 0))

(let ((buffer (get-buffer-create "*selection-first-native-interactive*")))
  (switch-to-buffer buffer)
  (erase-buffer)
  (insert "aa xx aa yy aa z")
  (goto-char 3)
  (set-mark 1)
  (setq mark-active t)
  (selection-first-mode 1)
  ;; Give primary and extra physical cursors a unique, stable pixel signature.
  ;; Disable blinking so screenshot timing cannot hide either cursor class.
  (set-cursor-color "#ff1744")
  (blink-cursor-mode -1)
  (set-window-cursor-type (selected-window) 'bar)
  (set-frame-name "selection-first-native-interactive")
  (unless (server-running-p server-name)
    (server-start))
  (selection-first-native-interactive--log "ready"))

(provide 'selection-first-native-interactive-fixture)
;;; selection-first-native-interactive-fixture.el ends here
