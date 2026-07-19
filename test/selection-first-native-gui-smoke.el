;;; selection-first-native-gui-smoke.el --- Real native GUI smoke -*- lexical-binding: t; -*-

(require 'cl-lib)
(require 'selection-first)

(declare-function window-extra-cursors nil (&optional window))

(defconst selection-first-native-gui-smoke--log-file
  (or (getenv "SELECTION_FIRST_GUI_LOG")
      "/tmp/selection-first-native-gui-smoke.log"))

(defun selection-first-native-gui-smoke--log (line)
  "Append content-free LINE to the smoke log."
  (write-region (concat line "\n") nil
                selection-first-native-gui-smoke--log-file t 'silent))

(defun selection-first-native-gui-smoke--positions (window)
  "Return native extra cursor positions for WINDOW."
  (mapcar (lambda (cursor)
            (if (markerp cursor) (marker-position cursor) cursor))
          (window-extra-cursors window)))

(defun selection-first-native-gui-smoke--assert (value message)
  "Signal MESSAGE unless VALUE is non-nil."
  (unless value (error "%s" message)))

(defun selection-first-native-gui-smoke-run ()
  "Exercise selection-first's real native cursor integration and exit."
  (condition-case err
      (let ((owner (generate-new-buffer " *selection-first-native-owner*"))
            (away (generate-new-buffer " *selection-first-native-away*"))
            (window (selected-window))
            other)
        (unwind-protect
            (progn
              (selection-first-native-gui-smoke--assert
               (display-graphic-p) "fixture requires a graphical display")
              (dolist (primitive '(set-window-extra-cursors window-extra-cursors
                                   set-window-cursor-type window-cursor-type))
                (selection-first-native-gui-smoke--assert
                 (fboundp primitive) "patched cursor primitive is unavailable"))
              (set-window-buffer window owner)
              (select-window window)
              (set-window-cursor-type window 'bar)
              (with-current-buffer owner
                (insert "abcdefghijklmnop")
                (selection-first-mode 1)
                ;; Directed secondaries cover forward/reverse and
                ;; nonempty/empty shapes through the public frontend API.
                (selection-first-install-ranges
                 '((primary 2 4) (forward 5 8) (reverse 12 10) (empty 14 14))
                 'primary)
                (redisplay t)
                (selection-first-native-gui-smoke--assert
                 (equal '(8 10 14)
                        (selection-first-native-gui-smoke--positions window))
                 "native endpoints differ from directed secondary cursors")
                (selection-first-native-gui-smoke--assert
                 (eq 'box (window-cursor-type window))
                 "primary window cursor is not a box")
                ;; Exercise the real normal-state keymap and command-loop
                ;; ownership before yielding to redisplay/timers.
                (execute-kbd-macro (kbd "n"))
                (redisplay t)
                (let ((positions
                       (selection-first-native-gui-smoke--positions window)))
                  (selection-first-native-gui-smoke--assert
                   (equal '(9 13 15) positions)
                   (format "native endpoints after motion: %S" positions)))
                (selection-first-primary-next)
                (redisplay t)
                (selection-first-native-gui-smoke--assert
                 (and (= 9 (point)) (= 8 (mark)))
                 "normal point/mark did not project the rotated primary")
                (selection-first-native-gui-smoke--assert
                 (equal '(5 13 15)
                        (selection-first-native-gui-smoke--positions window))
                 "rotated extras do not exclude new/include old primary")
                (when-let* ((pause-text (getenv "SELECTION_FIRST_GUI_PAUSE"))
                            (pause (string-to-number pause-text)))
                  (selection-first-native-gui-smoke--log
                   (format "visual-ready active=%s owner=%s count=%s"
                           (if (selection-batch-active-p) 1 0)
                           (if (selection-first--own-session-p) 1 0)
                           (if (selection-batch-active-p)
                               (selection-batch-count) 0)))
                  ;; Hold the already-redisplayed frame for screenshot capture.
                  ;; Real command-loop idle behavior is covered separately by
                  ;; selection-first-native-interactive-fixture.el via X11.
                  (sleep-for pause)
                  (selection-first-native-gui-smoke--assert
                   (and (selection-batch-active-p)
                        (selection-first--own-session-p)
                        (= 4 (selection-batch-count)))
                   "plural session did not survive a real GUI event-loop wait")
                  (selection-first-native-gui-smoke--log
                   "visual-resume active=1 owner=1 count=4"))
                (setq other (split-window window nil 'right))
                (set-window-buffer other away)
                (select-window other)
                (run-hooks 'post-command-hook)
                (selection-first-native-gui-smoke--assert
                 (null (window-extra-cursors window))
                 "extras remained on a window after ownership leave")
                (selection-first-native-gui-smoke--assert
                 (eq 'bar (window-cursor-type window))
                 "primary cursor was not restored on ownership leave")
                (select-window window)
                (run-hooks 'post-command-hook)
                (redisplay t)
                (selection-first-native-gui-smoke--assert
                 (equal '(5 13 15)
                        (selection-first-native-gui-smoke--positions window))
                 "extras were not reinstalled on owner return")
                (selection-first-native-gui-smoke--assert
                 (eq 'box (window-cursor-type window))
                 "primary box was not reinstalled on owner return")
                (selection-first-collapse)
                (selection-first-native-gui-smoke--assert
                 (null (window-extra-cursors window))
                 "extras remained after session cleanup")
                (selection-first-native-gui-smoke--assert
                 (eq 'bar (window-cursor-type window))
                 "primary cursor type was not restored after cleanup")
                (selection-first-native-gui-smoke--log
                 "ok extras=3 motion=1 rotation=1 leave-return=1 cleanup=1")))
          (when selection-batch--session
            (ignore-errors (selection-first-collapse)))
          (when (window-live-p other) (delete-window other))
          (when (buffer-live-p owner) (kill-buffer owner))
          (when (buffer-live-p away) (kill-buffer away))))
    ((error quit)
     (selection-first-native-gui-smoke--log
      (format "fail type=%S data=%S" (car err) (cdr err)))
     (kill-emacs 1)))
  (kill-emacs 0))

(selection-first-native-gui-smoke-run)

;;; selection-first-native-gui-smoke.el ends here
