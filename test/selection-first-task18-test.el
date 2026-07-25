;;; selection-first-task18-test.el --- Directed cursor semantic regressions -*- lexical-binding: t; -*-

(require 'ert)
(require 'selection-first)

(defmacro selection-first-task18--with-buffer (text &rest body)
  (declare (indent 1) (debug t))
  `(with-temp-buffer
     (buffer-enable-undo)
     (insert ,text)
     (setq buffer-undo-list nil)
     (goto-char (point-min))
     (selection-first-mode 1)
     (unwind-protect (progn ,@body)
       (selection-first-mode -1)
       (when selection-batch--session
         (selection-batch--cleanup selection-batch--session nil t)))))

(defun selection-first-task18--select (anchor cursor)
  (goto-char cursor)
  (set-mark anchor)
  (setq mark-active t)
  (activate-mark))

(defun selection-first-task18--triples ()
  (mapcar (lambda (selection)
            (list (selection-batch-snapshot-selection-id selection)
                  (selection-batch-snapshot-selection-anchor selection)
                  (selection-batch-snapshot-selection-cursor selection)))
          (append (selection-batch-snapshot-selections
                   (selection-first-current-snapshot)) nil)))

(defun selection-first-task18--macro (keys)
  (save-window-excursion
    (switch-to-buffer (current-buffer))
    (execute-kbd-macro (kbd keys))))

(ert-deftest selection-first-directed-cursor-helper-defines-nonempty-empty-and-eof ()
  (dolist (case '((1 2 1) (1 4 3) (4 1 1) (3 3 3) (5 5 5)))
    (pcase-let ((`(,anchor ,cursor ,expected) case))
      (should (= expected
                 (selection-batch-selection-directed-cursor-position
                  (selection-batch-snapshot-selection-create
                   :id 'x :anchor anchor :cursor cursor)))))))

(ert-deftest selection-first-insert-and-append-use-normalized-selection-boundaries ()
  (dolist (case '(("ab" 1 2 "i X <escape>" "Xab")
                  ("ab" 1 2 "a X <escape>" "aXb")
                  ("ab" 2 1 "i X <escape>" "Xab")
                  ("ab" 2 1 "a X <escape>" "aXb")
                  ("abcd" 1 4 "i X <escape>" "Xabcd")
                  ("abcd" 1 4 "a X <escape>" "abcXd")
                  ("abcd" 4 1 "i X <escape>" "Xabcd")
                  ("abcd" 4 1 "a X <escape>" "abcXd")))
    (pcase-let ((`(,text ,anchor ,cursor ,keys ,expected) case))
      (selection-first-task18--with-buffer text
        (selection-first-task18--select anchor cursor)
        (selection-first-task18--macro keys)
        (should (equal expected (buffer-string)))
        (should (eq 'normal selection-first--state))))))

(ert-deftest selection-first-plural-normalized-insertion-is-atomic-and-repeatable ()
  (dolist (case '((selection-first-insert "XabXcd")
                  (selection-first-append "aXbcXd")))
    (pcase-let ((`(,command ,expected) case))
      (selection-first-task18--with-buffer "abcd"
        (selection-first-install-ranges '((forward 1 2) (backward 4 3)) 'forward)
        (funcall command)
        (selection-first-task18--macro "X <escape>")
        (should (equal expected (buffer-string)))
        (should (selection-first--own-session-p))
        (selection-first-install-ranges '((forward 1 2) (backward 4 3)) 'forward)
        (selection-first-repeat)
        (should (= 2 (selection-batch-count)))
        (selection-first-undo)
        (should (equal expected (buffer-string)))))))

(ert-deftest selection-first-vertical-motion-starts-at-directed-newline-character ()
  (dolist (case '((1 3 selection-first-next-line ((0 3 3)))
                  (3 2 selection-first-next-line ((0 3 3)))
                  (3 6 selection-first-previous-line ((0 3 3)))
                  (6 5 selection-first-previous-line ((0 3 3)))
                  (1 3 selection-first-next-line-extend ((0 1 4)))
                  (3 2 selection-first-next-line-extend ((0 3 4)))
                  (3 6 selection-first-previous-line-extend ((0 3 4)))
                  (6 5 selection-first-previous-line-extend ((0 6 3)))))
    (pcase-let ((`(,anchor ,cursor ,command ,expected) case))
      (selection-first-task18--with-buffer "a\nb\nc"
        (selection-first-task18--select anchor cursor)
        (let ((last-command 'ignore)) (funcall command))
        (should (equal expected (selection-first-task18--triples)))))))

(ert-deftest selection-first-vertical-motion-keeps-goal-count-and-final-line-semantics ()
  (selection-first-task18--with-buffer "abcd\nx\nYZ"
    (selection-first-task18--select 1 4)
    (let ((last-command 'ignore)) (selection-first-next-line 2))
    (should (equal '((0 9 9)) (selection-first-task18--triples))))
  (selection-first-task18--with-buffer "abcd\nx\nYZ\n"
    (selection-first-task18--select 1 4)
    (let ((last-command 'ignore)) (selection-first-next-line-extend 2))
    (should (equal '((0 1 10)) (selection-first-task18--triples)))))

(ert-deftest selection-first-line-transforms-use-directed-cursor-line ()
  (selection-first-task18--with-buffer "a\nb\nc"
    (selection-first-task18--select 1 3)
    (selection-first-whole-line)
    (should (equal "a" (buffer-substring (region-beginning) (region-end)))))
  (selection-first-task18--with-buffer "a\nb\nc"
    (selection-first-task18--select 1 3)
    (selection-first-line-beginning)
    (should (equal '((0 2 1)) (selection-first-task18--triples)))))

(ert-deftest selection-first-whole-delimiter-and-quote-objects-repeat-from-their-edges ()
  (dolist (case '((parentheses "(x)") (brackets "[x]") (braces "{x}")
                  (angles "<x>") (double-quote "\"x\"")
                  (single-quote "'x'") (grave-quote "`x`")))
    (pcase-let ((`(,kind ,text) case))
      (dolist (direction '(forward backward))
        (selection-first-task18--with-buffer text
          (if (eq direction 'forward)
              (selection-first-task18--select 2 2)
            (selection-first-task18--select 3 2))
          (selection-first-select-object kind nil nil 1)
          (let ((first (selection-first-task18--triples)))
            (selection-first-repeat-object)
            (should (equal first (selection-first-task18--triples)))))))))

(ert-deftest selection-first-inner-nested-and-plural-objects-repeat-with-directed-probes ()
  (selection-first-task18--with-buffer "((x)) ((y))"
    (selection-first-install-ranges '((forward 3 3) (backward 11 10)) 'forward)
    (selection-first-select-object 'parentheses t nil 2)
    (let ((first (selection-first-task18--triples)))
      (selection-first-repeat-object)
      (should (equal first (selection-first-task18--triples)))))
  (selection-first-task18--with-buffer "out (x) out"
    (narrow-to-region 5 8)
    (selection-first-task18--select 6 6)
    (selection-first-select-object 'parentheses nil nil 1)
    (selection-first-repeat-object)
    (should (equal '((0 5 8)) (selection-first-task18--triples)))))

(provide 'selection-first-task18-test)
;;; selection-first-task18-test.el ends here
