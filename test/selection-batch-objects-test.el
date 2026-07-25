;;; selection-batch-objects-test.el --- Pure conservative object tests -*- lexical-binding: t; -*-

(require 'ert)
(require 'cl-lib)
(require 'selection-batch-objects)

(defun selection-batch-objects-test--snapshot (buffer triples primary)
  (with-current-buffer buffer
    (selection-batch-snapshot-create
     :buffer buffer :buffer-tick (buffer-chars-modified-tick) :generation 7
     :primary-id primary :narrowing (cons (point-min) (point-max))
     :selections
     (vconcat
      (mapcar (lambda (triple)
                (selection-batch-snapshot-selection-create
                 :id (nth 0 triple) :anchor (nth 1 triple) :cursor (nth 2 triple)))
              triples)))))

(defun selection-batch-objects-test--ranges (snapshot)
  (mapcar (lambda (selection)
            (list (selection-batch-snapshot-selection-id selection)
                  (selection-batch-snapshot-selection-anchor selection)
                  (selection-batch-snapshot-selection-cursor selection)))
          (append (selection-batch-snapshot-selections snapshot) nil)))

(defmacro selection-batch-objects-test--with (text triples primary &rest body)
  (declare (indent 3) (debug t))
  `(with-temp-buffer
     (insert ,text)
     (goto-char (point-min))
     (let ((snapshot (selection-batch-objects-test--snapshot
                      (current-buffer) ,triples ,primary)))
       ,@body)))

(ert-deftest selection-batch-object-module-and-api-exist ()
  (should (featurep 'selection-batch-objects))
  (should (equal '(snapshot kind inner-p &optional count extend)
                 (help-function-arglist #'selection-batch-object-select t))))

(ert-deftest selection-batch-object-word-is-syntax-table-based-and-unicode-aware ()
  (selection-batch-objects-test--with "élan_日本 + x" '((id 3 3)) 'id
    (should (equal '((id 1 8))
                   (selection-batch-objects-test--ranges
                    (selection-batch-object-select snapshot 'word nil)))))
  (selection-batch-objects-test--with "foo-bar 日本語" '((id 2 2)) 'id
    (modify-syntax-entry ?- "w")
    ;; Rebuild after changing the syntax table: context and positions are stable.
    (setq snapshot (selection-batch-objects-test--snapshot
                    (current-buffer) '((id 2 2)) 'id))
    (should (equal '((id 1 8))
                   (selection-batch-objects-test--ranges
                    (selection-batch-object-select snapshot 'word t))))))

(ert-deftest selection-batch-object-WORD-is-whitespace-delimited ()
  (selection-batch-objects-test--with "α+β\t日本! next" '((id 3 3)) 'id
    (should (equal '((id 1 4))
                   (selection-batch-objects-test--ranges
                    (selection-batch-object-select snapshot 'WORD nil))))))

(ert-deftest selection-batch-object-number-selects-standalone-signed-integer ()
  (selection-batch-objects-test--with "value = -120;" '((id 11 11)) 'id
    (should (equal '((id 9 13))
                   (selection-batch-objects-test--ranges
                    (selection-batch-object-select snapshot 'number t)))))
  (dolist (text '("12, next" "12. Next"))
    (selection-batch-objects-test--with text '((id 2 2)) 'id
      (should (equal '((id 1 3))
                     (selection-batch-objects-test--ranges
                      (selection-batch-object-select snapshot 'number t)))))))

(ert-deftest selection-batch-object-number-v1-boundaries-and-identical-inner-whole ()
  (dolist (cursor '(1 2 3 4))
    (selection-batch-objects-test--with "123;" `((id ,cursor ,cursor)) 'id
      (should (equal '((id 1 4))
                     (selection-batch-objects-test--ranges
                      (selection-batch-object-select snapshot 'number t))))
      (should (equal '((id 1 4))
                     (selection-batch-objects-test--ranges
                      (selection-batch-object-select snapshot 'number nil))))))
  (dolist (text '("+12" "12.3" "1e3" "0x12" "x12" "12x" "--12" "１２"))
    (selection-batch-objects-test--with text '((id 2 2)) 'id
      (should-error (selection-batch-object-select snapshot 'number t)
                    :type 'user-error)))
  ;; Every numeric fragment and its half-open endpoint must reject rather than
  ;; turning an unsupported numeric form into a partial number object.
  (dolist (case '(("1e3" 1 3 4)
                  ("0x12" 1 3 4 5)
                  ("1'000" 1 3 4 5 6)
                  ("1,000" 1 3 4 5 6)))
    (let ((text (car case)))
      (dolist (cursor (cdr case))
        (selection-batch-objects-test--with text `((id ,cursor ,cursor)) 'id
          (should-error (selection-batch-object-select snapshot 'number t)
                        :type 'user-error)))))
  ;; Identifier adjacency is an ASCII lexical contract, not a mode-dependent
  ;; consequence of the owner buffer's current syntax table.
  (selection-batch-objects-test--with "x12" '((id 2 2)) 'id
    (modify-syntax-entry ?x ".")
    (should-error (selection-batch-object-select snapshot 'number t)
                  :type 'user-error)))

(ert-deftest selection-batch-object-number-plural-preserves-logical-state ()
  (selection-batch-objects-test--with
      "-12 and 34" '((second 11 9) (first 2 2)) 'second
    (let ((result (selection-batch-object-select snapshot 'number nil)))
      (should (equal '((second 11 9) (first 1 4))
                     (selection-batch-objects-test--ranges result)))
      (should (eq 'second (selection-batch-snapshot-primary-id result))))))

(ert-deftest selection-batch-object-number-failures-are-atomic-and-context-owned ()
  (selection-batch-objects-test--with "12 12" '((a 2 2) (b 2 2)) 'b
    (let ((text (buffer-string)) (undo buffer-undo-list))
      (should-error (selection-batch-object-select snapshot 'number t)
                    :type 'user-error)
      (should (equal text (buffer-string)))
      (should (eq undo buffer-undo-list))))
  (selection-batch-objects-test--with "12" '((id 1 1)) 'id
    (should-error (selection-batch-object-select snapshot 'number t 2)
                  :type 'user-error)
    (insert "x")
    (should-error (selection-batch-object-select snapshot 'number t)
                  :type 'user-error))
  (selection-batch-objects-test--with "xx 12 yy" '((id 4 4)) 'id
    (let ((owner (current-buffer)))
      (with-temp-buffer
        (insert "not a number")
        (let ((result (selection-batch-object-select snapshot 'number t)))
          (should (eq owner (selection-batch-snapshot-buffer result)))
          (should (equal '((id 4 6))
                         (selection-batch-objects-test--ranges result))))))))

(ert-deftest selection-batch-object-paragraph-inner-whole-and-boundaries ()
  (let ((text "aa\nbb\n\n\nccc\n\ndd\n"))
    (dolist (cursor '(1 2 3 4 5 6 7))
      (selection-batch-objects-test--with text `((id ,cursor ,cursor)) 'id
        (should (equal '((id 1 7))
                       (selection-batch-objects-test--ranges
                        (selection-batch-object-select snapshot 'paragraph t))))
        (should (equal '((id 1 9))
                       (selection-batch-objects-test--ranges
                        (selection-batch-object-select snapshot 'paragraph nil))))))
    (selection-batch-objects-test--with text '((id 8 8)) 'id
      (should (equal '((id 9 13))
                     (selection-batch-objects-test--ranges
                      (selection-batch-object-select snapshot 'paragraph t)))))
    (selection-batch-objects-test--with text '((id 10 10)) 'id
      (should (equal '((id 9 13))
                     (selection-batch-objects-test--ranges
                      (selection-batch-object-select snapshot 'paragraph t))))
      (should (equal '((id 9 14))
                     (selection-batch-objects-test--ranges
                      (selection-batch-object-select snapshot 'paragraph nil)))))
    (selection-batch-objects-test--with text '((id 15 15)) 'id
      (should (equal '((id 14 17))
                     (selection-batch-objects-test--ranges
                      (selection-batch-object-select snapshot 'paragraph t))))
      (should (equal '((id 14 17))
                     (selection-batch-objects-test--ranges
                      (selection-batch-object-select snapshot 'paragraph nil))))))
  ;; Spaces and tabs do not silently become paragraph separators.
  (selection-batch-objects-test--with "aa\n \t\n\nbb\n" '((id 5 5)) 'id
    (should (equal '((id 1 7))
                   (selection-batch-objects-test--ranges
                    (selection-batch-object-select snapshot 'paragraph t))))
    (should (equal '((id 1 8))
                   (selection-batch-objects-test--ranges
                    (selection-batch-object-select snapshot 'paragraph nil)))))

  ;; A singleton separator is both first and last; previous half-open boundary
  ;; precedence keeps it attached to the previous paragraph.
  (selection-batch-objects-test--with "aa\n\nbb" '((id 4 4)) 'id
    (should (equal '((id 1 4))
                   (selection-batch-objects-test--ranges
                    (selection-batch-object-select snapshot 'paragraph t))))
    (should (equal '((id 1 5))
                   (selection-batch-objects-test--ranges
                    (selection-batch-object-select snapshot 'paragraph nil)))))
  ;; At BOF there is no previous paragraph, so a leading singleton separator
  ;; selects the following paragraph, including when BOF is a narrowing edge.
  (selection-batch-objects-test--with "\naa" '((id 1 1)) 'id
    (should (equal '((id 2 4))
                   (selection-batch-objects-test--ranges
                    (selection-batch-object-select snapshot 'paragraph t)))))
  (with-temp-buffer
    (insert "xx\naa")
    (narrow-to-region 3 6)
    (let ((snapshot (selection-batch-objects-test--snapshot
                     (current-buffer) '((id 3 3)) 'id)))
      (should (equal '((id 4 6))
                     (selection-batch-objects-test--ranges
                      (selection-batch-object-select snapshot 'paragraph t)))))))

(ert-deftest selection-batch-object-paragraph-plural-and-failures-are-atomic ()
  (selection-batch-objects-test--with
      "aa\nbb\n\nccc\n" '((second 12 10) (first 2 2)) 'second
    (let ((result (selection-batch-object-select snapshot 'paragraph t)))
      (should (equal '((second 12 8) (first 1 7))
                     (selection-batch-objects-test--ranges result)))
      (should (eq 'second (selection-batch-snapshot-primary-id result)))))
  (selection-batch-objects-test--with "aa\nbb\n" '((a 2 2) (b 5 5)) 'b
    (let ((text (buffer-string)) (undo buffer-undo-list))
      (should-error (selection-batch-object-select snapshot 'paragraph t)
                    :type 'user-error)
      (should (equal text (buffer-string)))
      (should (eq undo buffer-undo-list))))
  (selection-batch-objects-test--with "aa\n\n\n\nbb\n" '((id 5 5)) 'id
    (should-error (selection-batch-object-select snapshot 'paragraph t)
                  :type 'user-error)
    (should-error (selection-batch-object-select snapshot 'paragraph t 2)
                  :type 'user-error)))

(ert-deftest selection-batch-object-argument-freezes-inner-whole-and-boundaries ()
  (let ((text "f( aa,  bb,\n cc )"))
    ;; First, middle, and last inner arguments trim spaces/newlines.
    (dolist (case '((4 4 6) (10 9 11) (15 14 16)))
      (selection-batch-objects-test--with
          text `((id ,(car case) ,(car case))) 'id
        (should
         (equal `((id ,(nth 1 case) ,(nth 2 case)))
                (selection-batch-objects-test--ranges
                 (selection-batch-object-select snapshot 'argument t))))))
    ;; Whole follows pinned Kakoune ownership: first owns following separator
    ;; and blanks, middle owns its following separator, last owns preceding one.
    (dolist (case '((4 3 9) (10 7 12) (15 11 17)))
      (selection-batch-objects-test--with
          text `((id ,(car case) ,(car case))) 'id
        (should
         (equal `((id ,(nth 1 case) ,(nth 2 case)))
                (selection-batch-objects-test--ranges
                 (selection-batch-object-select snapshot 'argument nil))))))
    ;; Opening chooses first, a separator chooses the preceding argument,
    ;; following whitespace chooses the next, and closing/its half-open end
    ;; choose the last argument.
    (dolist (case '((2 4 6) (6 4 6) (7 9 11) (11 9 11)
                    (17 14 16) (18 14 16)))
      (selection-batch-objects-test--with
          text `((id ,(car case) ,(car case))) 'id
        (should
         (equal `((id ,(nth 1 case) ,(nth 2 case)))
                (selection-batch-objects-test--ranges
                 (selection-batch-object-select snapshot 'argument t))))))))

(ert-deftest selection-batch-object-argument-nesting-count-and-syntax-awareness ()
  (let ((text "outer(a, inner([x, y], {z; q}), c)"))
    ;; The innermost argument at count one and the containing outer argument at
    ;; count two work uniformly across (), [], {}, commas, and semicolons.
    (selection-batch-objects-test--with text '((id 20 20)) 'id
      (should (equal '((id 20 21))
                     (selection-batch-objects-test--ranges
                      (selection-batch-object-select snapshot 'argument t 1))))
      (should (equal '((id 16 22))
                     (selection-batch-objects-test--ranges
                      (selection-batch-object-select snapshot 'argument t 2))))
      (should (equal '((id 10 31))
                     (selection-batch-objects-test--ranges
                      (selection-batch-object-select snapshot 'argument t 3))))))
  (selection-batch-objects-test--with
      "f(\"a,b\", x /* ; [ ] */, y)" '((id 5 5) (other 17 17)) 'other
    (c-mode)
    (setq snapshot (selection-batch-objects-test--snapshot
                    (current-buffer) '((id 5 5) (other 17 17)) 'other))
    (should
     (equal '((id 3 8) (other 10 23))
            (selection-batch-objects-test--ranges
             (selection-batch-object-select snapshot 'argument t))))))

(ert-deftest selection-batch-object-argument-rejects-empty-malformed-and-collisions ()
  ;; Any empty slot invalidates the indexed container, even when the directed
  ;; cursor is on a different, nonempty neighbor.
  (dolist (case '(("f(,x)" 4) ("f(x,)" 3) ("f(x,,y)" 6)))
    (selection-batch-objects-test--with
        (car case) `((id ,(cadr case) ,(cadr case))) 'id
      (should-error (selection-batch-object-select snapshot 'argument t)
                    :type 'user-error)))
  (dolist (case '(("f()" 2) ("f(,x)" 2) ("f(x,,y)" 5)
                  ("f(x,)" 5) ("f(x" 3) ("f([x}, y)" 4)))
    (selection-batch-objects-test--with
        (car case) `((id ,(cadr case) ,(cadr case))) 'id
      (should-error (selection-batch-object-select snapshot 'argument t)
                    :type 'user-error)))
  (selection-batch-objects-test--with
      "f(a, b)" '((a 3 3) (b 4 4)) 'b
    (let ((text (buffer-string)) (undo buffer-undo-list))
      (should-error (selection-batch-object-select snapshot 'argument t)
                    :type 'user-error)
      (should (equal text (buffer-string)))
      (should (eq undo buffer-undo-list))))
  (selection-batch-objects-test--with "f(a, b)" '((id 3 3)) 'id
    (let ((owner (current-buffer)))
      (with-temp-buffer
        (insert "f(wrong)")
        (let ((result (selection-batch-object-select snapshot 'argument nil)))
          (should (eq owner (selection-batch-snapshot-buffer result)))
          (should (= 7 (selection-batch-snapshot-generation result))))))
    (narrow-to-region 2 (point-max))
    (should-error (selection-batch-object-select snapshot 'argument t)
                  :type 'user-error)))

(ert-deftest selection-batch-object-argument-ignores-comment-start-separator ()
  (selection-batch-objects-test--with
      "f(a; comment, ignored\n b)" '((id 24 24)) 'id
    (emacs-lisp-mode)
    ;; Rebuild after installing the owner syntax table.
    (let ((snapshot (selection-batch-objects-test--snapshot
                     (current-buffer) '((id 24 24)) 'id)))
      (should (equal '((id 3 25))
                     (selection-batch-objects-test--ranges
                      (selection-batch-object-select snapshot 'argument t)))))))

(ert-deftest selection-batch-object-indent-block-inner-whole-and-blank-inheritance ()
  (let ((text "root\n\n  a\n    deep\n  b\n\nnext\n"))
    (dolist (cursor '(9 22 24))
      (selection-batch-objects-test--with text `((id ,cursor ,cursor)) 'id
        (should (equal '((id 7 24))
                       (selection-batch-objects-test--ranges
                        (selection-batch-object-select snapshot 'indent-block t))))
        (should (equal '((id 6 25))
                       (selection-batch-objects-test--ranges
                        (selection-batch-object-select snapshot 'indent-block nil))))))
    (selection-batch-objects-test--with text '((id 15 15)) 'id
      (should (equal '((id 11 20))
                     (selection-batch-objects-test--ranges
                      (selection-batch-object-select snapshot 'indent-block t)))))
    ;; A blank line inherits the nearest previous nonblank indentation; at the
    ;; first separator this therefore selects the enclosing top-level block.
    (selection-batch-objects-test--with text '((id 6 6)) 'id
      (should (equal '((id 1 30))
                     (selection-batch-objects-test--ranges
                      (selection-batch-object-select snapshot 'indent-block t)))))))

(ert-deftest selection-batch-object-indent-block-tabs-owner-and-failures ()
  (let ((owner (generate-new-buffer " *selection-indent-owner*")))
    (unwind-protect
        (with-current-buffer owner
          (insert "root\n\tchild\n\t  deep\nnext\n")
          (setq-local tab-width 4)
          (let ((snapshot (selection-batch-objects-test--snapshot
                           owner '((id 8 8)) 'id)))
            (with-temp-buffer
              (setq-local tab-width 16)
              (let ((result (selection-batch-object-select
                             snapshot 'indent-block t)))
                (should (eq owner (selection-batch-snapshot-buffer result)))
                (should (equal '((id 6 21))
                               (selection-batch-objects-test--ranges result)))))))
      (when (buffer-live-p owner) (kill-buffer owner))))
  (selection-batch-objects-test--with " \t\n" '((id 2 2)) 'id
    (should-error (selection-batch-object-select snapshot 'indent-block t)
                  :type 'user-error))
  (selection-batch-objects-test--with "root\n  a\nnext\n" '((id 8 8)) 'id
    (should-error (selection-batch-object-select snapshot 'indent-block t 2)
                  :type 'user-error))
  (selection-batch-objects-test--with
      "root\n  a\n  b\nnext\n" '((a 8 8) (b 12 12)) 'b
    (let ((text (buffer-string)) (undo buffer-undo-list))
      (should-error (selection-batch-object-select snapshot 'indent-block t)
                    :type 'user-error)
      (should (equal text (buffer-string)))
      (should (eq undo buffer-undo-list)))))

(ert-deftest selection-batch-object-indent-block-boundary-regressions ()
  (selection-batch-objects-test--with "\n\n  a\nnext\n" '((lead 1 1)) 'lead
    (should (equal '((lead 3 7))
                   (selection-batch-objects-test--ranges
                    (selection-batch-object-select snapshot 'indent-block t))))
    (should (equal '((lead 1 7))
                   (selection-batch-objects-test--ranges
                    (selection-batch-object-select snapshot 'indent-block nil)))))
  (dolist (case '(("root\n  a\n" 10 6 10)
                  ("root\n  a" 9 6 9)))
    (selection-batch-objects-test--with
        (nth 0 case) `((eof ,(nth 1 case) ,(nth 1 case))) 'eof
      (let ((result (selection-batch-object-select snapshot 'indent-block t)))
        (should (equal `((eof ,(nth 2 case) ,(nth 3 case)))
                       (selection-batch-objects-test--ranges result)))
        (should (eq 'eof (selection-batch-snapshot-primary-id result))))))
  (with-temp-buffer
    (insert "xxroot\n  a\nnextyy")
    (narrow-to-region 3 16)
    (let* ((snapshot (selection-batch-objects-test--snapshot
                      (current-buffer) '((narrow 10 10)) 'narrow))
           (result (selection-batch-object-select snapshot 'indent-block t)))
      (should (equal '((narrow 8 12))
                     (selection-batch-objects-test--ranges result)))
      (should (equal '(3 . 16)
                     (selection-batch--snapshot-narrowing result))))))

(ert-deftest selection-batch-object-quotes-handle-odd-even-backslash-parity ()
  ;; The first interior quote has one backslash and is escaped.
  (selection-batch-objects-test--with "\"a \\\" b\" tail" '((id 7 7)) 'id
    (should (equal '((id 1 9))
                   (selection-batch-objects-test--ranges
                    (selection-batch-object-select snapshot 'double-quote nil))))
    (should (equal '((id 2 8))
                   (selection-batch-objects-test--ranges
                    (selection-batch-object-select snapshot 'double-quote t)))))
  ;; Two backslashes make the following quote a real closing delimiter.
  (selection-batch-objects-test--with "\"a \\\\\" rest" '((id 2 2)) 'id
    (should (equal '((id 1 7))
                   (selection-batch-objects-test--ranges
                    (selection-batch-object-select snapshot 'double-quote nil))))))

(ert-deftest selection-batch-object-all-quote-families-and-empty-inner ()
  (dolist (case '((single-quote "''") (grave-quote "``")
                  (double-quote "\"\"")))
    (selection-batch-objects-test--with (cadr case) '((id 1 1)) 'id
      (should (equal '((id 2 2))
                     (selection-batch-objects-test--ranges
                      (selection-batch-object-select snapshot (car case) t)))))))

(ert-deftest selection-batch-object-delimiter-families-and-point-on-either-edge ()
  (dolist (case '((parentheses "(x)") (brackets "[x]")
                  (braces "{x}") (angles "<x>")))
    (dolist (cursor '(1 3))
      (selection-batch-objects-test--with (cadr case) `((id ,cursor ,cursor)) 'id
        (should (equal '((id 1 4))
                       (selection-batch-objects-test--ranges
                        (selection-batch-object-select snapshot (car case) nil))))))))

(ert-deftest selection-batch-object-nesting-count-is-innermost-outward ()
  (selection-batch-objects-test--with "(a (b) c)" '((id 5 5)) 'id
    (should (equal '((id 4 7))
                   (selection-batch-objects-test--ranges
                    (selection-batch-object-select snapshot 'parentheses nil 1))))
    (should (equal '((id 2 9))
                   (selection-batch-objects-test--ranges
                    (selection-batch-object-select snapshot 'parentheses t 2))))))

(ert-deftest selection-batch-object-replace-retains-direction-id-primary-and-context ()
  (selection-batch-objects-test--with "zero (abc) end" '((back 9 7)) 'back
    (let ((result (selection-batch-object-select snapshot 'parentheses nil)))
      (should (equal '((back 11 6))
                     (selection-batch-objects-test--ranges result)))
      (should (equal 'back (selection-batch-snapshot-primary-id result)))
      (should (= 7 (selection-batch-snapshot-generation result)))
      (should (eq (current-buffer) (selection-batch-snapshot-buffer result)))
      (should (equal (selection-batch-snapshot-narrowing snapshot)
                     (selection-batch-snapshot-narrowing result))))))

(ert-deftest selection-batch-object-extend-retains-anchor-and-direction ()
  (selection-batch-objects-test--with
      "(abc) xx [def]" '((forward 3 4) (back 13 12)) 'back
    (should (equal '((forward 3 5) (back 13 11))
                   (selection-batch-objects-test--ranges
                    (selection-batch-object-select
                     snapshot 'word nil nil t))))))

(ert-deftest selection-batch-object-is-pure-and-does-not-install-state ()
  (selection-batch-objects-test--with "one two" '((id 2 2)) 'id
    (let ((text (buffer-string))
          (tick (buffer-chars-modified-tick))
          (point-before (point))
          (selection-batch--session nil))
      (selection-batch-object-select snapshot 'word nil)
      (should (equal text (buffer-string)))
      (should (= tick (buffer-chars-modified-tick)))
      (should (= point-before (point)))
      (should-not selection-batch--session))))

(ert-deftest selection-batch-object-plural-is-independent-and-preserves-order ()
  (selection-batch-objects-test--with "(one) [two]" '((second 9 9) (first 3 3)) 'second
    (let ((result (selection-batch-object-select snapshot 'word nil)))
      (should (equal '((second 8 11) (first 2 5))
                     (selection-batch-objects-test--ranges result)))
      (should (eq 'second (selection-batch-snapshot-primary-id result))))))

(ert-deftest selection-batch-object-plural-rejects-overlap-and-exact-collision ()
  (dolist (triples '(((a 2 2) (b 4 4)) ((a 2 2) (b 2 2))))
    (selection-batch-objects-test--with "(abc)" triples 'a
      (should-error (selection-batch-object-select snapshot 'parentheses nil)
                    :type 'user-error))))

(ert-deftest selection-batch-object-respects-live-narrowing ()
  (with-temp-buffer
    (insert "outside (内) outside")
    (narrow-to-region 9 12)
    (let ((snapshot (selection-batch-objects-test--snapshot
                     (current-buffer) '((id 10 10)) 'id)))
      (should (equal '((id 9 12))
                     (selection-batch-objects-test--ranges
                      (selection-batch-object-select
                       snapshot 'parentheses nil)))))))

(ert-deftest selection-batch-object-rejects-malformed-and-unclosed-relevant-objects ()
  (selection-batch-objects-test--with "(abc" '((id 3 3)) 'id
    (should-error (selection-batch-object-select snapshot 'parentheses nil)
                  :type 'user-error))
  (selection-batch-objects-test--with "\"abc" '((id 3 3)) 'id
    (should-error (selection-batch-object-select snapshot 'double-quote nil)
                  :type 'user-error))
  (selection-batch-objects-test--with "<abc" '((id 3 3)) 'id
    (should-error (selection-batch-object-select snapshot 'angles nil)
                  :type 'user-error)))

(ert-deftest selection-batch-object-rejects-invalid-count-kind-and-flags ()
  (selection-batch-objects-test--with "(x)" '((id 2 2)) 'id
    (dolist (count '(0 -1 1.5 nope))
      (should-error (selection-batch-object-select
                     snapshot 'parentheses nil count)))
    (should-error (selection-batch-object-select snapshot 'unknown nil))
    (should-error (selection-batch-object-select snapshot 'parentheses 'yes))
    (should-error (selection-batch-object-select snapshot 'word nil 2))))

(ert-deftest selection-batch-object-rejects-stale-tick-and-narrowing ()
  (selection-batch-objects-test--with "word" '((id 2 2)) 'id
    (insert "changed")
    (should-error (selection-batch-object-select snapshot 'word nil)
                  :type 'user-error))
  (selection-batch-objects-test--with "(x) tail" '((id 2 2)) 'id
    (narrow-to-region 1 4)
    (should-error (selection-batch-object-select snapshot 'parentheses nil)
                  :type 'user-error)))

(ert-deftest selection-batch-object-rejects-dead-buffer ()
  (let ((buffer (generate-new-buffer " *selection-object-dead*")) snapshot)
    (with-current-buffer buffer
      (insert "word")
      (setq snapshot (selection-batch-objects-test--snapshot
                      buffer '((id 2 2)) 'id)))
    (kill-buffer buffer)
    (should-error (selection-batch-object-select snapshot 'word nil)
                  :type 'user-error)))

;;; selection-batch-objects-test.el ends here
