;;; selection-first-task15-test.el --- Task15 object frontend tests -*- lexical-binding: t; -*-

(require 'ert)
(require 'cl-lib)
(require 'selection-first)

(defmacro selection-first-task15--with-buffer (text &rest body)
  (declare (indent 1) (debug t))
  `(with-temp-buffer
     (buffer-enable-undo)
     (insert ,text)
     (goto-char (point-min))
     (selection-first-mode 1)
     (unwind-protect (progn ,@body)
       (selection-first-mode -1)
       (when selection-batch--session
         (selection-batch--cleanup selection-batch--session nil t)))))

(defun selection-first-task15--select (anchor cursor)
  (goto-char cursor)
  (set-mark anchor)
  (setq mark-active t)
  (activate-mark))

(defun selection-first-task15--triples ()
  (mapcar (lambda (selection)
            (list (selection-batch-snapshot-selection-id selection)
                  (selection-batch-snapshot-selection-anchor selection)
                  (selection-batch-snapshot-selection-cursor selection)))
          (append (selection-batch-snapshot-selections
                   (selection-first-current-snapshot)) nil)))

(defun selection-first-task15--macro (keys)
  (save-window-excursion
    (switch-to-buffer (current-buffer))
    (execute-kbd-macro (kbd keys))))

(defun selection-first-task15--corrupt-object-recipe
    (_symbol new-value operation _where)
  "Corrupt NEW-VALUE during a watcher OPERATION for rollback testing."
  (when (and (eq operation 'set) (vectorp new-value))
    (aset new-value 1 'WORD)))

(ert-deftest selection-first-object-key-inventory-is-closed-unique-and-unshadowed ()
  (should (= 4 (length selection-first--object-prefixes)))
  (should (= 13 (length selection-first--object-suffixes)))
  (should (= 52 (length selection-first--object-grammar)))
  (let ((keys (mapcar #'car selection-first--grammar)))
    (should (= (length keys) (length (delete-dups (copy-sequence keys))))))
  (dolist (prefix '("z" "Z" "M-z" "M-Z"))
    (should (keymapp (lookup-key selection-first-normal-map (kbd prefix)))))
  (dolist (entry selection-first--object-grammar)
    (should (eq (lookup-key selection-first-normal-map (kbd (car entry)))
                (cadr entry)))
    (should (commandp (cadr entry))))
  (should (eq (lookup-key selection-first-normal-map (kbd "M-o"))
              #'selection-first-repeat-object))
  (should (eq (lookup-key selection-first-normal-map (kbd "."))
              #'selection-first-repeat))
  (should (eq (lookup-key selection-first-normal-map (kbd "M-."))
              #'selection-first-repeat-find)))

(ert-deftest selection-first-object-every-prefix-and-suffix-executes-real-macro ()
  (let ((cases '(("w" "foo" 2 "foo") ("W" "α+β" 2 "α+β")
                 ("n" "-12" 2 "-12") ("p" "aa\n\n" 2 "aa\n")
                 ("u" "f(a, b)" 6 "b" ", b")
                 ("i" "\n  a\n\nnext\n" 3 "  a\n" "\n  a\n\n")
                 ("\"" "\"x\"" 2 "x") ("'" "'x'" 2 "x")
                 ("`" "`x`" 2 "x") ("(" "(x)" 2 "x")
                 ("[" "[x]" 2 "x") ("{" "{x}" 2 "x")
                 ("<" "<x>" 2 "x"))))
    (dolist (prefix selection-first--object-prefixes)
      (pcase-let ((`(,prefix-key ,inner ,extend . ,_) prefix))
        (dolist (case cases)
          (pcase-let ((`(,suffix ,text ,cursor ,inner-text ,whole-text) case))
            (selection-first-task15--with-buffer text
              (selection-first-task15--select cursor cursor)
              (selection-first-task15--macro (concat prefix-key " " suffix))
              (let* ((selection (aref (selection-batch-snapshot-selections
                                       (selection-first-current-snapshot)) 0))
                     (selected (buffer-substring-no-properties
                                (selection-batch-selection-beginning selection)
                                (selection-batch-selection-end selection))))
                (if extend
                    (should (> (length selected) 0))
                  (should (equal selected
                                 (if (or inner (memq (aref selection-first--last-object-recipe 1)
                                                     '(word WORD)))
                                     inner-text (or whole-text text)))))
                (when extend
                  (should (= cursor
                             (selection-batch-snapshot-selection-anchor selection))))
                (should (equal inner (aref selection-first--last-object-recipe 2)))
                (should (equal extend (aref selection-first--last-object-recipe 3)))))))))))

(ert-deftest selection-first-object-recipe-is-position-free-defensive-and-repeats-current-location ()
  (selection-first-task15--with-buffer "one two three"
    (selection-first-task15--select 2 2)
    (selection-first-task15--macro "z w")
    (should (equal [selection-first-object word t nil 1]
                   selection-first--last-object-recipe))
    (should-not (cl-some (lambda (value)
                           (or (bufferp value) (markerp value) (commandp value)
                               (selection-batch-snapshot-p value)))
                         (append selection-first--last-object-recipe nil)))
    (let ((external (copy-sequence selection-first--last-object-recipe)))
      (aset external 1 'WORD)
      (should (eq 'word (aref selection-first--last-object-recipe 1))))
    (selection-first-task15--select 10 10)
    (selection-first-task15--macro "M-o")
    (should (equal "three" (buffer-substring-no-properties
                             (region-beginning) (region-end))))
    (should (= 2 (length selection-first--selection-history)))))

(ert-deftest selection-first-object-count-nesting-and-repeat-retain-count ()
  (selection-first-task15--with-buffer "(a (b) c) xx (d (e) f)"
    (selection-first-task15--select 5 5)
    (selection-first-task15--macro "M-2 Z (")
    (should (equal "(a (b) c)" (buffer-substring-no-properties
                                 (region-beginning) (region-end))))
    (should (= 2 (aref selection-first--last-object-recipe 4)))
    (selection-first-task15--select 18 18)
    (selection-first-task15--macro "M-o")
    (should (equal "(d (e) f)" (buffer-substring-no-properties
                                 (region-beginning) (region-end))))))

(ert-deftest selection-first-object-failure-preserves-selection-history-and-recipe ()
  (selection-first-task15--with-buffer "(ok) (broken"
    (selection-first-task15--select 2 2)
    (selection-first-task15--macro "Z (")
    (let ((before (selection-first-current-snapshot))
          (history (copy-tree selection-first--selection-history))
          (recipe (copy-sequence selection-first--last-object-recipe)))
      (selection-first-task15--select 8 8)
      (setq before (selection-first-current-snapshot)
            history (copy-tree selection-first--selection-history))
      (should-error (selection-first-task15--macro "Z (") :type 'user-error)
      (should (equal before (selection-first-current-snapshot)))
      (should (equal history selection-first--selection-history))
      (should (equal recipe selection-first--last-object-recipe))
      (should-error (selection-first-task15--macro "M-o") :type 'user-error)
      (should (equal recipe selection-first--last-object-recipe)))))

(ert-deftest selection-first-object-plural-collision-rolls-back-and-keeps-primary ()
  (selection-first-task15--with-buffer "(abc) xx"
    (selection-first-install-ranges '((primary 2 2) (other 4 4)) 'primary)
    (let ((before (selection-first-current-snapshot)))
      (should-error (selection-first-task15--macro "Z (") :type 'user-error)
      (should (equal before (selection-first-current-snapshot)))
      (should (eq 'primary
                  (selection-batch-snapshot-primary-id
                   (selection-first-current-snapshot))))
      (should-not selection-first--last-object-recipe))))

(ert-deftest selection-first-object-watcher-corruption-rolls-back-everything ()
  (selection-first-task15--with-buffer "foo bar"
    (selection-first-task15--select 2 2)
    (let ((before (selection-first-current-snapshot))
          (history (copy-tree selection-first--selection-history)))
      (add-variable-watcher 'selection-first--last-object-recipe
                            #'selection-first-task15--corrupt-object-recipe)
      (unwind-protect
          (should-error (selection-first-task15--macro "z w"))
        (remove-variable-watcher 'selection-first--last-object-recipe
                                 #'selection-first-task15--corrupt-object-recipe))
      (should (equal before (selection-first-current-snapshot)))
      (should (equal history selection-first--selection-history))
      (should-not selection-first--last-object-recipe))))

(ert-deftest selection-first-object-narrowing-unicode-and-direction-survive-frontend ()
  (selection-first-task15--with-buffer "out (日本語) out"
    (narrow-to-region 5 10)
    (selection-first-task15--select 9 7)
    (selection-first-task15--macro "z (")
    (should (equal '((0 9 6))
                   (selection-first-task15--triples)))
    (should (equal "日本語" (buffer-substring-no-properties
                              (region-beginning) (region-end))))))

(provide 'selection-first-task15-test)
;;; selection-first-task15-test.el ends here
