;;; selection-first-human-dogfood.el --- Isolated human dogfood fixture -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Yus314
;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:
;; Human-facing fixture for evaluating normalized insertion boundaries, physical cursor
;; rendering, typing episodes, edge glyphs, and window lifecycle without loading
;; personal configuration or documents.  See docs/human-dogfood.md.

;;; Code:

(require 'cl-lib)
(require 'selection-first)

(declare-function window-extra-cursors nil (&optional window))

(defconst selection-first-human-dogfood--buffer
  "*selection-first human dogfood*")
(defconst selection-first-human-dogfood--guide
  "*selection-first dogfood guide*")

(defun selection-first-human-dogfood--range (id needle &optional reverse)
  "Return one range named ID around NEEDLE, reversed when REVERSE is non-nil."
  (goto-char (point-min))
  (unless (search-forward needle nil t)
    (error "Dogfood fixture cannot find %S" needle))
  (let ((beginning (- (point) (length needle)))
        (end (point)))
    (if reverse
        (list id end beginning)
      (list id beginning end))))

(defun selection-first-human-dogfood--install (text specifications primary)
  "Replace the fixture with TEXT and install SPECIFICATIONS with PRIMARY ID.
Each specification is (ID NEEDLE REVERSE-P)."
  (let ((inhibit-read-only t))
    (selection-first-mode -1)
    (erase-buffer)
    (insert text)
    (goto-char (point-min))
    (selection-first-mode 1)
    (selection-first-install-ranges
     (mapcar (lambda (specification)
               (pcase-let ((`(,id ,needle ,reverse) specification))
                 (selection-first-human-dogfood--range id needle reverse)))
             specifications)
     primary)
    (set-buffer-modified-p nil)))

(defun selection-first-human-dogfood-reset-directed ()
  "Reset the fixture to mixed-direction selections for `i', `a', and `;'."
  (interactive)
  (with-current-buffer (get-buffer-create selection-first-human-dogfood--buffer)
    (selection-first-human-dogfood--install
     (concat
      "NORMALIZED INSERTION — edit only this disposable buffer\n\n"
      "alpha  beta  gamma\n\n"
      "alpha is forward, beta is reverse, gamma is forward.\n"
      "`i' inserts before each selection; `a' inserts after it; `;' changes only direction.\n")
     '((alpha "alpha" nil) (beta "beta" t) (gamma "gamma" nil))
     'alpha))
  (pop-to-buffer selection-first-human-dogfood--buffer)
  (message "Directed scenario reset: alpha forward, beta reverse, gamma forward"))

(defun selection-first-human-dogfood-reset-typing ()
  "Reset the fixture to three selected words for typing and one-undo checks."
  (interactive)
  (with-current-buffer (get-buffer-create selection-first-human-dogfood--buffer)
    (buffer-enable-undo)
    (selection-first-human-dogfood--install
     (concat
      "TYPING EPISODES — this buffer is disposable\n\n"
      "cat  dog  fox\n\n"
      "Try `c', type several characters, exit with Escape, then press `u' once.\n"
      "Reset and repeat with `i' and `a'.\n")
     '((cat "cat" nil) (dog "dog" t) (fox "fox" nil))
     'cat)
    (setq buffer-undo-list nil))
  (pop-to-buffer selection-first-human-dogfood--buffer)
  (message "Typing scenario reset: test c/i/a through Escape and one u"))

(defun selection-first-human-dogfood-reset-edges ()
  "Reset the fixture to TAB, wide, RTL, EOL, and EOF display cases."
  (interactive)
  (with-current-buffer (get-buffer-create selection-first-human-dogfood--buffer)
    (selection-first-human-dogfood--install
     (concat
      "DISPLAY EDGES — inspect cursor geometry while moving and scrolling\n\n"
      "TAB:\tcell-end\n"
      "CJK: 日本語と全角文字\n"
      "RTL: שלום עולם\n"
      "EOL: cursor-at-line-end\n"
      "EOF: cursor-at-file-end")
     '((tab "cell-end" nil)
       (cjk "日本語" t)
       (rtl "שלום" nil)
       (eol "cursor-at-line-end" nil)
       (eof "cursor-at-file-end" nil))
     'tab))
  (pop-to-buffer selection-first-human-dogfood--buffer)
  (message "Edge scenario reset: inspect TAB/CJK/RTL/EOL/EOF and scrolling"))

(defun selection-first-human-dogfood--guide-text ()
  "Return the human dogfood checklist text."
  (concat
   "SELECTION-FIRST HUMAN DOGFOOD\n"
   "=============================\n\n"
   "This is an isolated, disposable session.  Personal init and documents are not loaded.\n\n"
   "A. Normalized before/after insertion (current scenario)\n"
   "  1. Confirm 3 equally solid box cursors: primary plus 2 secondary.\n"
   "  2. Confirm beta is reverse: its cursor is on the left endpoint.\n"
   "  3. Press `i', type X, Escape.  X should appear before all selections.\n"
   "  4. Run M-x selection-first-human-dogfood-reset-directed.\n"
   "  5. Press `a', type Y, Escape.  Y should appear after all selections.\n"
   "  6. Reset, note insertion locations, press `;': direction swaps but `i'/`a' locations do not.\n"
   "  7. Reset, note Sel N:1/3, press `]' then `['; cursors cycle and the lighter shows Sel N:2/3 then Sel N:1/3.\n\n"
   "B. One-undo typing episodes\n"
   "  1. M-x selection-first-human-dogfood-reset-typing.\n"
   "  2. Press `c', type a multi-character replacement, then Escape.\n"
   "  3. Press `u' exactly once: the whole episode should revert.\n"
   "  4. Reset and repeat for `i' and `a'.\n\n"
   "C. Display boundaries\n"
   "  1. M-x selection-first-human-dogfood-reset-edges.\n"
   "  2. Inspect TAB, Japanese wide glyphs, RTL text, EOL, and EOF.\n"
   "  3. Use `n'/`d', resize, scroll, and switch windows.\n"
   "  4. C-x 2, select the other window, then return.  Extras must leave/return cleanly.\n\n"
   "D. Record only observations that matter\n"
   "  - Scenario and exact keys\n"
   "  - Expected versus actual behavior\n"
   "  - Whether it is semantic, visual, lifecycle, or performance-related\n"
   "  - Screenshot if visual\n\n"
   "Useful commands\n"
   "  M-x selection-first-human-dogfood-reset-directed\n"
   "  M-x selection-first-human-dogfood-reset-typing\n"
   "  M-x selection-first-human-dogfood-reset-edges\n"
   "  M-x selection-first-help   (`?' also shows the canonical grammar)\n"))

(defun selection-first-human-dogfood--show-guide ()
  "Create and show the dogfood guide without stealing fixture focus."
  (let ((guide (get-buffer-create selection-first-human-dogfood--guide)))
    (with-current-buffer guide
      (let ((inhibit-read-only t))
        (erase-buffer)
        (insert (selection-first-human-dogfood--guide-text))
        (goto-char (point-min))
        (special-mode)))
    (display-buffer-in-side-window
     guide '((side . right) (slot . 0) (window-width . 0.42)))))

(defun selection-first-human-dogfood--automated-check ()
  "Fail fast unless every isolated scenario reaches native-ready state."
  (cl-labels
      ((check (expected-count)
         (let* ((buffer (get-buffer selection-first-human-dogfood--buffer))
                (window (get-buffer-window buffer t))
                (extras (and window (fboundp 'window-extra-cursors)
                             (window-extra-cursors window))))
           (unless (and buffer window
                        (with-current-buffer buffer
                          (and (selection-batch-active-p)
                               (= expected-count (selection-batch-count))))
                        (= (1- expected-count) (length extras))
                        (eq 'box (window-cursor-type window)))
             (error "Dogfood scenario is not native-ready: count=%S window=%S extras=%S"
                    expected-count window extras)))))
    (check 3)
    (selection-first-human-dogfood-reset-typing)
    (check 3)
    (selection-first-human-dogfood-reset-edges)
    (check 5)
    (selection-first-human-dogfood-reset-directed)
    (check 3)
    (let ((line "DOGFOOD_READY scenarios=3 selections=3 extras=2 primary=box isolated=1\n")
          (ready-file (getenv "SELECTION_FIRST_HUMAN_DOGFOOD_READY_FILE")))
      (when ready-file
        (write-region line nil ready-file nil 'silent))
      (princ line))
    (kill-emacs 0)))

(setq inhibit-startup-screen t
      initial-scratch-message nil)
(blink-cursor-mode -1)
(set-cursor-color "#ff1744")
(set-frame-name "selection-first-human-dogfood")
(selection-first-human-dogfood-reset-directed)
(selection-first-human-dogfood--show-guide)
(pop-to-buffer selection-first-human-dogfood--buffer)

(when (getenv "SELECTION_FIRST_HUMAN_DOGFOOD_CHECK")
  (redisplay t)
  (selection-first-human-dogfood--automated-check))

(provide 'selection-first-human-dogfood)
;;; selection-first-human-dogfood.el ends here
