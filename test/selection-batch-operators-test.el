;;; selection-batch-operators-test.el --- Fixed operator tests -*- lexical-binding: t; -*-

(require 'ert)
(require 'cl-lib)
(require 'selection-batch-operators)

(defun selection-batch-operators-test--snapshot (buffer triples primary)
  (with-current-buffer buffer
    (selection-batch-snapshot-create
     :buffer buffer :buffer-tick (buffer-chars-modified-tick) :generation 0
     :primary-id primary :narrowing (cons (point-min) (point-max))
     :selections
     (vconcat
      (mapcar (lambda (triple)
                (apply #'selection-batch-snapshot-selection-create
                       (cl-mapcan #'list '(:id :anchor :cursor) triple)))
              triples)))))

(defmacro selection-batch-operators-test--with-session (text triples primary &rest body)
  (declare (indent 3) (debug t))
  `(with-temp-buffer
     (buffer-enable-undo)
     (insert ,text)
     (setq buffer-undo-list nil)
     (goto-char (point-min))
     (let ((selection-batch-register nil)
           (selection-batch-last-recipe nil))
       (unwind-protect
           (progn
             (selection-batch-install-snapshot
              (selection-batch-operators-test--snapshot
               (current-buffer) ,triples ,primary))
             ,@body)
         (when selection-batch--session
           (ignore-errors
             (selection-batch--cleanup selection-batch--session nil t)))))))

(defun selection-batch-operators-test--ranges ()
  (mapcar (lambda (selection)
            (list (selection-batch-snapshot-selection-id selection)
                  (selection-batch-snapshot-selection-anchor selection)
                  (selection-batch-snapshot-selection-cursor selection)))
          (append (selection-batch-snapshot-selections
                   (selection-batch-current-snapshot)) nil)))

(ert-deftest selection-batch-copy-preserves-order-direction-empty-multibyte-and-text ()
  (selection-batch-operators-test--with-session
      "ab日本z" '((ascii 1 3) (jp 5 3) (empty 6 6)) 'jp
    (let ((before (buffer-string))
          (tick (buffer-chars-modified-tick)))
      (selection-batch-copy)
      (should (equal before (buffer-string)))
      (should (= tick (buffer-chars-modified-tick)))
      (should (selection-batch-text-vector-p selection-batch-register))
      (should (equal ["ab" "日本" ""]
                     (selection-batch-text-vector-values selection-batch-register)))
      (should (= 1 (selection-batch-text-vector-primary-index
                    selection-batch-register))))))

(ert-deftest selection-batch-delete-keeps-adjacent-separate-and-merges-overlap ()
  (selection-batch-operators-test--with-session
      "abcdef" '((a 1 3) (b 3 5)) 'a
    (selection-batch-delete)
    (should (equal "ef" (buffer-string)))
    (should (equal '((a 1 1) (b 1 1))
                   (selection-batch-operators-test--ranges))))
  (selection-batch-operators-test--with-session
      "abcdef" '((a 1 4) (b 3 6)) 'b
    (selection-batch-delete)
    (should (equal "f" (buffer-string)))
    (should (equal '((b 1 1)) (selection-batch-operators-test--ranges)))))

(ert-deftest selection-batch-delete-empty-is-defined-no-op-caret ()
  (selection-batch-operators-test--with-session "abc" '((a 2 2)) 'a
    (selection-batch-delete)
    (should (equal "abc" (buffer-string)))
    (should (equal '((a 2 2)) (selection-batch-operators-test--ranges)))))

(ert-deftest selection-batch-change-plan-preserves-cardinality-as-unique-carets ()
  (selection-batch-operators-test--with-session
      "ab cd" '((a 1 3) (b 4 6)) 'a
    (selection-batch-change-to-carets)
    (should (equal " " (buffer-string)))
    (should (equal '((a 1 1) (b 2 2))
                   (selection-batch-operators-test--ranges)))))

(ert-deftest selection-batch-change-plan-rejects-colliding-results ()
  (selection-batch-operators-test--with-session
      "abcd" '((a 1 2) (b 2 3)) 'a
    (let ((before (selection-batch-current-snapshot)))
      (should-error (selection-batch-change-to-carets) :type 'user-error)
      (should (equal "abcd" (buffer-string)))
      (should (equal before (selection-batch-current-snapshot))))))

(ert-deftest selection-batch-delete-absorbs-contained-carets-half-open ()
  ;; The beginning and interior of [2,5) are deleted.  Their empty selections
  ;; are absorbed instead of becoming colliding no-op edits.
  (dolist (position '(2 3))
    (selection-batch-operators-test--with-session
        "abcdef" `((range 2 5) (inside ,position ,position)) 'range
      (selection-batch-delete)
      (should (equal "aef" (buffer-string)))
      (should (equal 'range
                     (selection-batch-snapshot-primary-id
                      (selection-batch-current-snapshot))))
      (should (equal '((range 2 2))
                     (selection-batch-operators-test--ranges)))))
  ;; If the absorbed caret was primary, its ID deterministically represents
  ;; the merged delete component and remains primary.
  (selection-batch-operators-test--with-session
      "abcdef" '((range 2 5) (inside 3 3)) 'inside
    (selection-batch-delete)
    (should (equal "aef" (buffer-string)))
    (should (eq 'inside
                (selection-batch-snapshot-primary-id
                 (selection-batch-current-snapshot))))
    (should (equal '((inside 2 2))
                   (selection-batch-operators-test--ranges)))))

(ert-deftest selection-batch-delete-preserves-standalone-and-end-boundary-carets ()
  ;; A caret at 5 is outside the half-open deletion [2,5), while the caret at 1
  ;; is standalone.  Both survive and are translated by the deletion.
  (selection-batch-operators-test--with-session
      "abcdef" '((range 2 5) (before 1 1) (end 5 5)) 'end
    (selection-batch-delete)
    (should (equal "aef" (buffer-string)))
    (should (eq 'end
                (selection-batch-snapshot-primary-id
                 (selection-batch-current-snapshot))))
    (should (equal '((range 2 2) (before 1 1) (end 2 2))
                   (selection-batch-operators-test--ranges)))))

(ert-deftest selection-batch-replace-preserves-direction-and-selects-multibyte-result ()
  (selection-batch-operators-test--with-session
      "ab cd" '((forward 1 3) (backward 6 4)) 'forward
    (selection-batch-replace "日本")
    (should (equal "日本 日本" (buffer-string)))
    (should (equal '((forward 1 3) (backward 6 4))
                   (selection-batch-operators-test--ranges)))))

(ert-deftest selection-batch-replace-overlap-rejects-before-mutation ()
  (selection-batch-operators-test--with-session
      "abcdef" '((a 1 4) (b 3 6)) 'a
    (let ((before (selection-batch-current-snapshot)))
      (should-error (selection-batch-replace "X") :type 'user-error)
      (should (equal "abcdef" (buffer-string)))
      (should (equal before (selection-batch-current-snapshot))))))

(ert-deftest selection-batch-replace-interactive-prompts-exactly-once ()
  (selection-batch-operators-test--with-session "aa bb" '((a 1 3) (b 4 6)) 'a
    (let ((calls 0))
      (cl-letf (((symbol-function 'selection-batch-read-string)
                 (lambda (&rest _) (cl-incf calls) "X")))
        (call-interactively #'selection-batch-replace))
      (should (= calls 1))
      (should (equal "X X" (buffer-string))))))

(ert-deftest selection-batch-case-operators-cover-properties-and-capitalization ()
  (dolist (case '((selection-batch-uppercase "AB CD")
                  (selection-batch-lowercase "ab cd")
                  (selection-batch-capitalize "Ab Cd")))
    (selection-batch-operators-test--with-session
        "ab CD" '((a 1 3) (b 4 6)) 'a
      (put-text-property 1 3 'selection-batch-test 'kept)
      (funcall (car case))
      (should (equal (cadr case) (buffer-string)))
      (should-not (get-text-property 1 'selection-batch-test)))))

(ert-deftest selection-batch-fixed-insertion-handles-direction-empty-and-results ()
  (selection-batch-operators-test--with-session
      "abcd" '((back 3 1) (empty 5 5)) 'back
    (selection-batch-insert-before "日")
    (should (equal "日abcd日" (buffer-string)))
    (should (equal '((back 2 1) (empty 6 7))
                   (selection-batch-operators-test--ranges))))
  (selection-batch-operators-test--with-session "abcd" '((back 3 1)) 'back
    (selection-batch-insert-after "Z")
    (should (equal "abZcd" (buffer-string)))
    (should (equal '((back 4 3)) (selection-batch-operators-test--ranges)))))

(ert-deftest selection-batch-same-position-pairwise-paste-follows-logical-order ()
  (selection-batch-operators-test--with-session "x" '((a 1 1) (b 1 1)) 'a
    (setq selection-batch-register
          (selection-batch-text-vector-create
           :values ["A" "B"] :primary-index 0 :metadata nil))
    (selection-batch-paste)
    (should (equal "ABx" (buffer-string)))
    (should (equal '((a 1 2) (b 2 3))
                   (selection-batch-operators-test--ranges)))))

(ert-deftest selection-batch-register-is-defensive-and-preserves-properties ()
  (let* ((text (propertize "x" 'face 'bold))
         (values (vector text))
         (metadata (list :nested (vector "safe")))
         (register (selection-batch-text-vector-create
                    :values values :primary-index 0 :metadata metadata)))
    (aset text 0 ?y)
    (aset values 0 "bad")
    (aset (cadr metadata) 0 "bad")
    (let ((out (aref (selection-batch-text-vector-values register) 0)))
      (should (equal "x" out))
      (should (eq 'bold (get-text-property 0 'face out))))
    (should (equal '(:nested ["safe"])
                   (selection-batch-text-vector-metadata register)))
    (should-error (selection-batch-text-vector-create
                   :values '("not-vector") :primary-index 0))
    (let ((unsafe (propertize "x" 'selection-batch-test
                              (copy-marker 1))))
      (unwind-protect
          (should-error
           (selection-batch-text-vector-create
            :values (vector unsafe) :primary-index 0 :metadata nil))
        (set-marker (get-text-property 0 'selection-batch-test unsafe) nil)))))

(ert-deftest selection-batch-reshape-register-column-major-preserves-properties-and-primary ()
  (let* ((a (propertize "a" 'selection-batch-test 'kept))
         (selection-batch-register
          (selection-batch-text-vector-create
           :values (vector a "b" "c" "d" "e" "f")
           :primary-index 4 :metadata '(:source fixture))))
    (selection-batch-reshape-register "c:2" "$1<$2>$$")
    (should (equal ["a<d>$" "b<e>$" "c<f>$"]
                   (selection-batch-text-vector-values
                    selection-batch-register)))
    (should (= 1 (selection-batch-text-vector-primary-index
                  selection-batch-register)))
    (should (eq 'kept
                (get-text-property
                 0 'selection-batch-test
                 (aref (selection-batch-text-vector-values
                        selection-batch-register) 0))))
    (should
     (equal '(:source selection-batch-reshape
              :layout column-major :arity 2 :rows 3
              :input-metadata (:source fixture))
            (selection-batch-text-vector-metadata
             selection-batch-register)))))

(ert-deftest selection-batch-reshape-register-row-major-and-multidigit-placeholder ()
  (let ((selection-batch-register
         (selection-batch-text-vector-create
          :values ["a" "b" "c" "d" "e" "f"]
          :primary-index 4 :metadata nil)))
    (selection-batch-reshape-register "r:2" "$2:$1")
    (should (equal ["b:a" "d:c" "f:e"]
                   (selection-batch-text-vector-values
                    selection-batch-register)))
    (should (= 2 (selection-batch-text-vector-primary-index
                  selection-batch-register))))
  (let ((selection-batch-register
         (selection-batch-text-vector-create
          :values ["0" "1" "2" "3" "4" "5" "6" "7" "8" "9"]
          :primary-index 9 :metadata nil)))
    (selection-batch-reshape-register "r:10" "$10/$1/$$")
    (should (equal ["9/0/$"]
                   (selection-batch-text-vector-values
                    selection-batch-register)))))

(ert-deftest selection-batch-reshape-register-stable-numeric-sort-preserves-primary ()
  (let* ((first-two (propertize "2" 'selection-batch-test 'first))
         (primary-two (propertize "2" 'selection-batch-test 'primary))
         (selection-batch-register
          (selection-batch-text-vector-create
           :values (vector "10" first-two primary-two "-1")
           :primary-index 2 :metadata '(:origin sort-test)))
         (selection-batch-last-recipe '(:old recipe)))
    (selection-batch-reshape-register "s:n:a" nil)
    (let ((values (selection-batch-text-vector-values selection-batch-register))
          (metadata (selection-batch-text-vector-metadata
                     selection-batch-register)))
      (should (equal ["-1" "2" "2" "10"] values))
      (should (eq 'first
                  (get-text-property 0 'selection-batch-test (aref values 1))))
      (should (eq 'primary
                  (get-text-property 0 'selection-batch-test (aref values 2))))
      (should (= 2 (selection-batch-text-vector-primary-index
                    selection-batch-register)))
      (should (equal '(:old recipe) selection-batch-last-recipe))
      (should (equal 'numeric (plist-get metadata :sort-kind)))
      (should (equal 'ascending (plist-get metadata :sort-direction))))))

(ert-deftest selection-batch-reshape-register-cyclic-permutation-preserves-content-primary ()
  (let* ((primary (propertize "b" 'selection-batch-test 'primary))
         (selection-batch-register
          (selection-batch-text-vector-create
           :values (vector "a" primary "c")
           :primary-index 1 :metadata '(:origin permutation))))
    (selection-batch-reshape-register "p:f" nil)
    (should (equal ["c" "a" "b"]
                   (selection-batch-text-vector-values
                    selection-batch-register)))
    (should (= 2 (selection-batch-text-vector-primary-index
                  selection-batch-register)))
    (should (eq 'primary
                (get-text-property
                 0 'selection-batch-test
                 (aref (selection-batch-text-vector-values
                        selection-batch-register) 2))))
    (selection-batch-reshape-register "p:b" nil)
    (should (equal ["a" "b" "c"]
                   (selection-batch-text-vector-values
                    selection-batch-register)))
    (should (= 1 (selection-batch-text-vector-primary-index
                  selection-batch-register)))
    (should-error (selection-batch-reshape-register "p:x" nil)
                  :type 'user-error)
    (dolist (shape '("p:F" "p:B"))
      (let ((before selection-batch-register))
        (should-error (selection-batch-reshape-register shape nil)
                      :type 'user-error)
        (should (eq before selection-batch-register))))))

(ert-deftest selection-batch-reshape-register-lexical-sort-and-invalid-numeric-are-atomic ()
  (let ((selection-batch-register
         (selection-batch-text-vector-create
          :values ["b" "a" "c"] :primary-index 0 :metadata nil)))
    (selection-batch-reshape-register "s:l:d" nil)
    (should (equal ["c" "b" "a"]
                   (selection-batch-text-vector-values
                    selection-batch-register)))
    (should (= 1 (selection-batch-text-vector-primary-index
                  selection-batch-register)))
    (let ((before selection-batch-register))
      (should-error (selection-batch-reshape-register "s:n:a" nil))
      (should (equal before selection-batch-register)))))

(ert-deftest selection-batch-reshape-register-invalid-input-is-atomic ()
  (dolist (arguments '(("x:2" "$1")
                       ("C:1" "$1")
                       ("R:1" "$1")
                       ("s:N:a" nil)
                       ("s:n:A" nil)
                       ("c:0" "$1")
                       ("c:2" "$1")
                       ("r:3" "$4")
                       ("r:3" "$0")
                       ("r:3" "$")))
    (let* ((selection-batch-register
            (selection-batch-text-vector-create
             :values ["a" "b" "c"] :primary-index 1
             :metadata '(:safe ["yes"])))
           (before selection-batch-register))
      (should-error
       (apply #'selection-batch-reshape-register arguments))
      (should (eq before selection-batch-register))
      (should (equal ["a" "b" "c"]
                     (selection-batch-text-vector-values
                      selection-batch-register))))))

(ert-deftest selection-batch-reshape-register-watcher-mutation-rolls-back ()
  (skip-unless (fboundp 'add-variable-watcher))
  (dolist (behavior '(register recipe))
    (let* ((selection-batch-register
            (selection-batch-text-vector-create
             :values ["a" "b"] :primary-index 1 :metadata '(:old yes)))
           (selection-batch-last-recipe '(:old recipe))
           (before-register selection-batch-register)
           (before-recipe (copy-tree selection-batch-last-recipe))
           (watcher
            (lambda (_symbol new operation _where)
              (when (and (eq operation 'set)
                         (selection-batch-text-vector-p new))
                (pcase behavior
                  ('register
                   (aset (selection-batch--text-vector-values new)
                         0 "corrupted"))
                  ('recipe
                   (setq selection-batch-last-recipe '(:corrupted recipe))))))))
      (add-variable-watcher 'selection-batch-register watcher)
      (unwind-protect
          (progn
            (should-error
             (selection-batch-reshape-register "r:2" "$2$1"))
            (should (equal (selection-batch-text-vector-values before-register)
                           (selection-batch-text-vector-values
                            selection-batch-register)))
            (should (equal before-recipe selection-batch-last-recipe)))
        (remove-variable-watcher 'selection-batch-register watcher)))))

(ert-deftest selection-batch-paste-broadcasts-one-and-pairs-n ()
  (selection-batch-operators-test--with-session "aa bb" '((a 1 3) (b 4 6)) 'a
    (selection-batch-import-scalar "日")
    (selection-batch-paste)
    (should (equal "日 日" (buffer-string))))
  (selection-batch-operators-test--with-session "aa bb" '((a 1 3) (b 4 6)) 'a
    (setq selection-batch-register
          (selection-batch-text-vector-create
           :values ["X" "YZ"] :primary-index 1 :metadata nil))
    (selection-batch-paste)
    (should (equal "X YZ" (buffer-string)))))

(ert-deftest selection-batch-paste-preserves-register-text-properties ()
  (selection-batch-operators-test--with-session "a" '((a 1 2)) 'a
    (selection-batch-import-scalar
     (propertize "X" 'selection-batch-test 'kept))
    (selection-batch-paste)
    (should (eq 'kept (get-text-property 1 'selection-batch-test)))))

(ert-deftest selection-batch-paste-rejects-other-cardinality-before-planning-or-mutation ()
  (selection-batch-operators-test--with-session "aa bb" '((a 1 3) (b 4 6)) 'a
    (setq selection-batch-register
          (selection-batch-text-vector-create
           :values ["1" "2" "3"] :primary-index 0 :metadata nil))
    (let ((before (selection-batch-current-snapshot)))
      (should-error (selection-batch-paste) :type 'user-error)
      (should (equal "aa bb" (buffer-string)))
      (should (equal before (selection-batch-current-snapshot))))))

(ert-deftest selection-batch-scalar-import-never-splits-and-bridge-joins-explicitly ()
  (selection-batch-operators-test--with-session "aa bb" '((a 1 3) (b 4 6)) 'a
    (selection-batch-import-scalar "x\ny")
    (selection-batch-paste)
    (should (equal "x\ny x\ny" (buffer-string)))
    (setq selection-batch-register
          (selection-batch-text-vector-create
           :values ["a" "b"] :primary-index 0 :metadata nil))
    (let ((kill-ring nil))
      (should (equal "a|b" (selection-batch-register-to-kill-ring "|")))
      (should (equal "a|b" (current-kill 0))))))

(ert-deftest selection-batch-kill-ring-bridge-prompts-through-suspending-reader-once ()
  (selection-batch-operators-test--with-session "a" '((a 1 2)) 'a
    (setq selection-batch-register
          (selection-batch-text-vector-create
           :values ["a" "b"] :primary-index 0 :metadata nil))
    (let ((batch-calls 0)
          (raw-calls 0)
          (kill-ring nil))
      (cl-letf (((symbol-function 'selection-batch-read-string)
                 (lambda (&rest _)
                   (cl-incf batch-calls)
                   "|"))
                ((symbol-function 'read-string)
                 (lambda (&rest _)
                   (cl-incf raw-calls)
                   (ert-fail "raw reader bypassed transaction suspension"))))
        (should (equal "a|b"
                       (call-interactively
                        #'selection-batch-register-to-kill-ring))))
      (should (= 1 batch-calls))
      (should (= 0 raw-calls)))))

(ert-deftest selection-batch-recipe-is-defensive-and-position-free ()
  (let* ((argument (copy-sequence "x"))
         (recipe (selection-batch-recipe-create
                  :operator 'replace :arguments (list argument)
                  :cardinality-policy 'one-per-selection :result-policy 'select
                  :adapter-id 'fixed)))
    (aset argument 0 ?y)
    (should (equal '("x") (selection-batch-recipe-arguments recipe)))
    (should-not
     (cl-labels ((unsafe (value)
                   (cond ((markerp value) t)
                         ((selection-batch-snapshot-selection-p value) t)
                         ((consp value) (or (unsafe (car value)) (unsafe (cdr value))))
                         ((vectorp value) (cl-some #'unsafe (append value nil))))))
       (unsafe recipe)))))

(ert-deftest selection-batch-recipe-rejects-live-position-values-recursively ()
  (selection-batch-operators-test--with-session "abc" '((a 1 2) (b 2 3)) 'a
    (let* ((snapshot (selection-batch-current-snapshot))
           (selection (aref (selection-batch-snapshot-selections snapshot) 0))
           (live (aref (selection-batch--session-selections
                        selection-batch--session) 1))
           (marker (selection-batch--live-selection-anchor-marker live)))
      (dolist (unsafe (list marker selection snapshot live
                            (list :nested (vector snapshot))))
        (should-error
         (selection-batch-recipe-create
          :operator 'replace :arguments (list unsafe))
         :type 'user-error))
      ;; Ordinary numbers are semantic arguments, not implicit positions.
      (let ((recipe (selection-batch-recipe-create
                     :operator 'numeric :arguments '(42 (:count 7))
                     :cardinality-policy 2 :result-policy 'select
                     :adapter-id 9)))
        (should (equal '(42 (:count 7))
                       (selection-batch-recipe-arguments recipe)))
        (should (= 2 (selection-batch-recipe-cardinality-policy recipe)))
        (should (= 9 (selection-batch-recipe-adapter-id recipe))))
      ;; Accessors revalidate private storage rather than leaking corruption.
      (let ((recipe (selection-batch-recipe-create :operator 'copy)))
        (aset recipe 2 (list marker))
        (should-error (selection-batch-recipe-arguments recipe)
                      :type 'user-error)))))

(ert-deftest selection-batch-repeat-replans-current-selections ()
  (selection-batch-operators-test--with-session "aa bb" '((a 1 3) (b 4 6)) 'a
    (selection-batch-replace "X")
    (selection-batch-apply-transform
     (lambda (snapshot)
       (selection-batch-snapshot-create
        :buffer (current-buffer) :buffer-tick (buffer-chars-modified-tick)
        :generation (selection-batch-snapshot-generation snapshot)
        :primary-id 'a :narrowing (cons (point-min) (point-max))
        :selections (vector
                     (selection-batch-snapshot-selection-create
                      :id 'a :anchor 3 :cursor 4)))))
    (selection-batch-repeat)
    (should (equal "X X" (buffer-string)))
    (should (equal '((a 3 4)) (selection-batch-operators-test--ranges)))))

(ert-deftest selection-batch-repeat-revalidates-paste-cardinality ()
  (selection-batch-operators-test--with-session "aa bb" '((a 1 3) (b 4 6)) 'a
    (setq selection-batch-register
          (selection-batch-text-vector-create
           :values ["X" "Y"] :primary-index 0 :metadata nil))
    (selection-batch-paste)
    (selection-batch-apply-transform
     (lambda (snapshot)
       (selection-batch-snapshot-create
        :buffer (current-buffer) :buffer-tick (buffer-chars-modified-tick)
        :generation (selection-batch-snapshot-generation snapshot)
        :primary-id 'a :narrowing (cons (point-min) (point-max))
        :selections (vector
                     (selection-batch-snapshot-selection-create
                      :id 'a :anchor 1 :cursor 2)))))
    (let ((before (buffer-string)))
      (should-error (selection-batch-repeat) :type 'user-error)
      (should (equal before (buffer-string))))))

(ert-deftest selection-batch-selection-undo-never-undoes-text ()
  (selection-batch-operators-test--with-session "abc" '((a 1 2) (b 2 3)) 'a
    (selection-batch-apply-transform #'selection-batch-transform-reverse)
    (selection-batch-selection-undo)
    (should (equal "abc" (buffer-string)))
    (should (equal '((a 1 2) (b 2 3))
                   (selection-batch-operators-test--ranges)))))

(ert-deftest selection-batch-text-plan-clears-selection-history-and-redo ()
  (selection-batch-operators-test--with-session "abc" '((a 1 2) (b 2 3)) 'a
    (selection-batch-apply-transform #'selection-batch-transform-reverse)
    (selection-batch-apply-transform #'selection-batch-transform-rotate-primary)
    (selection-batch-selection-undo)
    (should (selection-batch--session-history selection-batch--session))
    (should (selection-batch--session-redo selection-batch--session))
    (selection-batch-replace "X")
    (should-not (selection-batch--session-history selection-batch--session))
    (should-not (selection-batch--session-redo selection-batch--session))
    (should-error (selection-batch-selection-undo) :type 'user-error)
    (should-error (selection-batch-selection-redo) :type 'user-error)))

(ert-deftest selection-batch-safe-text-undo-collapses-stale-secondary-state ()
  (selection-batch-operators-test--with-session "abc" '((a 1 2) (b 2 3)) 'a
    (selection-batch-replace "X")
    (selection-batch-undo)
    (should (equal "abc" (buffer-string)))
    (should-not selection-batch--session)))

(ert-deftest selection-batch-operator-failure-rolls-back-text-register-and-recipe ()
  (selection-batch-operators-test--with-session "abc" '((a 1 2)) 'a
    (setq selection-batch-register
          (selection-batch-text-vector-create
           :values ["old"] :primary-index 0 :metadata nil)
          selection-batch-last-recipe
          (selection-batch-recipe-create :operator 'copy))
    (let ((old-register selection-batch-register)
          (old-recipe selection-batch-last-recipe)
          (selection-batch--plan-refresh-view-function
           (lambda (&rest _) (error "injected operator failure"))))
      (should-error (selection-batch-replace "X"))
      (should (equal "abc" (buffer-string)))
      (should (equal old-register selection-batch-register))
      (should (equal old-recipe selection-batch-last-recipe)))))

(ert-deftest selection-batch-compensation-restores-deep-copied-typed-values ()
  (selection-batch-operators-test--with-session "abc" '((a 1 2)) 'a
    (let* ((register-text (propertize "safe-register" 'face 'bold))
           (recipe-text (propertize "safe-recipe" 'face 'italic))
           (selection-batch-register
            (selection-batch-text-vector-create
             :values (vector register-text) :primary-index 0
             :metadata (list :nested (vector (copy-sequence "metadata")))))
           (selection-batch-last-recipe
            (selection-batch-recipe-create
             :operator 'replace :arguments (list recipe-text)
             :cardinality-policy 'one-per-selection :result-policy 'select
             :adapter-id 'fixed))
           (mutated nil)
           (selection-batch--plan-refresh-view-function
            (lambda (&rest _) (error "injected typed compensation failure"))))
      (add-hook 'after-change-functions
                (lambda (&rest _)
                  (unless mutated
                    (setq mutated t)
                    (aset (aref (selection-batch--text-vector-values
                                 selection-batch-register) 0) 0 ?X)
                    (aset (car (selection-batch--recipe-arguments
                                selection-batch-last-recipe)) 0 ?Y)))
                nil t)
      (should-error (selection-batch-replace "X") :type 'error)
      (should (selection-batch-text-vector-p selection-batch-register))
      (should (selection-batch-recipe-p selection-batch-last-recipe))
      (let ((restored-register
             (aref (selection-batch-text-vector-values
                    selection-batch-register) 0))
            (restored-recipe
             (car (selection-batch-recipe-arguments
                   selection-batch-last-recipe))))
        (should (equal "safe-register" restored-register))
        (should (eq 'bold (get-text-property 0 'face restored-register)))
        (should (equal "safe-recipe" restored-recipe))
        (should (eq 'italic (get-text-property 0 'face restored-recipe))))
      (should (equal "abc" (buffer-string))))))

(ert-deftest selection-batch-supported-operators-are-remapped-without-final-keys ()
  (dolist (command '(selection-batch-copy selection-batch-delete
                     selection-batch-replace selection-batch-uppercase
                     selection-batch-lowercase selection-batch-capitalize
                     selection-batch-insert-before selection-batch-insert-after
                     selection-batch-paste selection-batch-repeat))
    (should (eq command
                (lookup-key selection-batch--transaction-map
                            (vector 'remap command))))))

(ert-deftest selection-batch-register-deep-copies-property-values-and-rejects-live-metadata ()
  (selection-batch-operators-test--with-session "ab" '((a 1 2)) 'a
    (let* ((property-value (vector (copy-sequence "safe")))
           (text (propertize "x" 'selection-batch-nested property-value))
           (register (selection-batch-text-vector-create
                      :values (vector text) :primary-index 0 :metadata nil)))
      (aset (aref property-value 0) 0 ?X)
      (let* ((first (aref (selection-batch-text-vector-values register) 0))
             (property (get-text-property 0 'selection-batch-nested first)))
        (should (equal ["safe"] property))
        (aset (aref property 0) 0 ?Y))
      (should (equal ["safe"]
                     (get-text-property
                      0 'selection-batch-nested
                      (aref (selection-batch-text-vector-values register) 0)))))
    (let* ((snapshot (selection-batch-current-snapshot))
           (selection (aref (selection-batch-snapshot-selections snapshot) 0))
           (live (aref (selection-batch--session-selections
                        selection-batch--session) 0))
           (marker (copy-marker 1)))
      (unwind-protect
          (dolist (unsafe (list marker snapshot selection live
                                (list :nested (vector marker))))
            (should-error
             (selection-batch-text-vector-create
              :values ["x"] :primary-index 0 :metadata unsafe)
             :type 'user-error))
        (set-marker marker nil)))))

(ert-deftest selection-batch-repeat-paste-uses-captured-vector-not-current-register ()
  (selection-batch-operators-test--with-session "aa bb" '((a 1 3) (b 4 6)) 'a
    (setq selection-batch-register
          (selection-batch-text-vector-create
           :values ["X" "Y"] :primary-index 0 :metadata '(:source test)))
    (selection-batch-paste)
    (setq selection-batch-register
          (selection-batch-text-vector-create
           :values ["wrong"] :primary-index 0 :metadata nil))
    (selection-batch-repeat)
    (should (equal "X Y" (buffer-string)))))

(ert-deftest selection-batch-task13-character-and-case-plans-are-unicode-aware ()
  (selection-batch-operators-test--with-session
      "a日 Bz" '((a 1 3) (b 4 6)) 'b
    (selection-batch-swap-case)
    (should (equal "A日 bZ" (buffer-string)))
    (selection-batch-replace-characters ?λ)
    (should (equal "λλ λλ" (buffer-string)))
    (should (equal '((a 1 3) (b 4 6))
                   (selection-batch-operators-test--ranges)))))

(ert-deftest selection-batch-task13-paste-adjacent-broadcast-and-pairwise ()
  (selection-batch-operators-test--with-session
      "aa bb" '((a 1 3) (b 4 6)) 'a
    (setq selection-batch-register
          (selection-batch-text-vector-create
           :values ["X" "Y"] :primary-index 0 :metadata nil))
    (selection-batch-paste-before)
    (should (equal "Xaa Ybb" (buffer-string)))
    (should (equal '((a 1 2) (b 5 6))
                   (selection-batch-operators-test--ranges)))))

(ert-deftest selection-batch-task13-line-plans-use-original-coordinates ()
  (dolist (case '((selection-batch-insert-line-beginning "X" "X  a\nX  b\n")
                  (selection-batch-insert-line-end "!" "  a!\n  b!\n")
                  (selection-batch-open-line-above "\n  a\n\n  b\n")
                  (selection-batch-open-line-below "  a\n\n  b\n\n")))
    (selection-batch-operators-test--with-session
        "  a\n  b\n" '((a 3 4) (b 7 8)) 'b
      (if (= (length case) 3)
          (funcall (car case) (cadr case))
        (funcall (car case)))
      (should (equal (car (last case)) (buffer-string))))))

(ert-deftest selection-batch-task13-trim-join-indent-and-unindent ()
  (selection-batch-operators-test--with-session
      "  a \n  b  " '((a 1 5) (b 6 11)) 'a
    (selection-batch-trim-whitespace)
    (should (equal "a\nb" (buffer-string))))
  (selection-batch-operators-test--with-session
      "a\n  b\n" '((a 1 6)) 'a
    (selection-batch-join-lines)
    (should (equal "a b\n" (buffer-string))))
  (selection-batch-operators-test--with-session
      "a\n  b\n" '((a 1 2) (b 3 5)) 'b
    (selection-batch-indent-lines "  ")
    (should (equal "  a\n    b\n" (buffer-string)))
    (selection-batch-unindent-lines 2)
    (should (equal "a\n  b\n" (buffer-string)))))

(ert-deftest selection-batch-task13-line-plans-dedupe-logical-lines-purely ()
  (with-temp-buffer
    (insert "aa\nbb\ncc")
    (let* ((source (selection-batch-operators-test--snapshot
                    (current-buffer)
                    '((first 1 2) (primary 3 2) (middle 4 6) (last 7 9))
                    'primary))
           (planners
            (list
             (lambda () (selection-batch--plan-line-insert
                         source "X" nil 'insert-line-beginning))
             (lambda () (selection-batch--plan-line-insert
                         source "!" t 'insert-line-end))
             (lambda () (selection-batch--plan-open-line source nil))
             (lambda () (selection-batch--plan-open-line source t))
             (lambda () (selection-batch--plan-line-transform
                         source 'indent-lines
                         (lambda (text) (concat ">" text)) '(">"))))))
      (dolist (planner planners)
        (let* ((one (funcall planner))
               (two (funcall planner))
               (result (selection-batch-plan-result-policy one))
               (selections (append
                            (selection-batch-snapshot-selections result) nil)))
          (should (equal one two))
          (should (= 3 (length (selection-batch-plan-edits one))))
          (should (equal '(primary middle last)
                         (mapcar #'selection-batch-snapshot-selection-id
                                 selections)))
          (should (eq 'primary
                      (selection-batch-snapshot-primary-id result)))
          (should-not (selection-batch-selection-forward-p (car selections)))
          (should (cl-every #'selection-batch-selection-forward-p
                            (cdr selections))))))))

(ert-deftest selection-batch-task13-line-commands-dedupe-and-repeat-once-per-line ()
  (dolist (case '((selection-batch-insert-line-beginning "X"
                   "Xaa\nXbb\nXcc" "XXaa\nXXbb\nXXcc")
                  (selection-batch-insert-line-end "!"
                   "aa!\nbb!\ncc!" "aa!!\nbb!!\ncc!!")
                  (selection-batch-open-line-above nil
                   "\naa\n\nbb\n\ncc" "\n\naa\n\n\nbb\n\n\ncc")
                  (selection-batch-open-line-below nil
                   "aa\n\nbb\n\ncc\n" "aa\n\n\nbb\n\n\ncc\n\n")
                  (selection-batch-indent-lines ">"
                   ">aa\n>bb\n>cc" ">>aa\n>>bb\n>>cc")))
    (pcase-let ((`(,command ,argument ,once ,twice) case))
      (selection-batch-operators-test--with-session
          "aa\nbb\ncc" '((first 1 2) (primary 3 2) (middle 4 6) (last 7 9))
          'primary
        (if argument (funcall command argument) (funcall command))
        (should (equal once (buffer-string)))
        (should (= 3 (selection-batch-count)))
        (should (equal '(primary middle last)
                       (mapcar #'car (selection-batch-operators-test--ranges))))
        (should (eq 'primary
                    (selection-batch-snapshot-primary-id
                     (selection-batch-current-snapshot))))
        (should-not (selection-batch-selection-forward-p
                     (aref (selection-batch-snapshot-selections
                            (selection-batch-current-snapshot)) 0)))
        (selection-batch-repeat)
        (should (equal twice (buffer-string)))
        (should (= 3 (selection-batch-count)))))))

(ert-deftest selection-batch-task13-open-below-distinguishes-final-empty-line ()
  (selection-batch-operators-test--with-session "a\n" '((text 1 2) (empty 3 3)) 'empty
    (selection-batch-open-line-below)
    (should (equal "a\n\n\n" (buffer-string)))
    (should (= 2 (selection-batch-count)))
    (should (equal '(text empty)
                   (mapcar #'car (selection-batch-operators-test--ranges))))
    (should (eq 'empty
                (selection-batch-snapshot-primary-id
                 (selection-batch-current-snapshot))))))

(ert-deftest selection-batch-task13-line-dedupe-honors-narrowing-and-eof ()
  (with-temp-buffer
    (buffer-enable-undo)
    (insert "OUT\naa\nbb\nTAIL")
    (narrow-to-region 5 10)
    (unwind-protect
        (progn
          (selection-batch-install-snapshot
           (selection-batch-operators-test--snapshot
            (current-buffer) '((a 5 6) (duplicate 7 6) (eof 8 10)) 'duplicate))
          (selection-batch-open-line-below)
          (widen)
          (should (equal "OUT\naa\n\nbb\n\nTAIL" (buffer-string)))
          (should (= 2 (selection-batch-count)))
          (should (eq 'duplicate
                      (selection-batch-snapshot-primary-id
                       (selection-batch-current-snapshot)))))
      (when selection-batch--session
        (ignore-errors (selection-batch--cleanup selection-batch--session nil t))))))

(ert-deftest selection-batch-task13-yank-delete-updates-typed-vector-atomically ()
  (selection-batch-operators-test--with-session
      "aa bb" '((a 1 3) (b 4 6)) 'b
    (selection-batch-yank-delete)
    (should (equal " " (buffer-string)))
    (should (equal ["aa" "bb"]
                   (selection-batch-text-vector-values selection-batch-register)))
    (should (= 1 (selection-batch-text-vector-primary-index
                  selection-batch-register)))))

(ert-deftest selection-batch-task13-late-failure-rolls-back-text-register-recipe-and-state ()
  (selection-batch-operators-test--with-session
      "aa bb" '((a 1 3) (b 4 6)) 'a
    (setq selection-batch-register 'old selection-batch-last-recipe 'old-recipe)
    (let ((before (selection-batch-current-snapshot)))
      (cl-letf (((symbol-function 'selection-batch--commit-watched-globals)
                 (lambda (&rest _) (error "late"))))
        (should-error (selection-batch-yank-delete)))
      (should (equal "aa bb" (buffer-string)))
      (should (equal (selection-batch-snapshot-selections before)
                     (selection-batch-snapshot-selections
                      (selection-batch-current-snapshot))))
      (should (eq (selection-batch-snapshot-primary-id before)
                  (selection-batch-snapshot-primary-id
                   (selection-batch-current-snapshot))))
      (should (eq selection-batch-register 'old))
      (should (eq selection-batch-last-recipe 'old-recipe)))))

(ert-deftest selection-batch-capture-template-replace-preserves-selection-identity ()
  (selection-batch-operators-test--with-session
      "alice:7 βob:42" '((first 1 8) (primary 15 9)) 'primary
    (selection-batch-capture-template-replace
     "\\`\\([^:]+\\):\\([0-9]+\\)\\'" "\\2=\\1")
    (should (equal "7=alice 42=βob" (buffer-string)))
    (should (equal '((first 1 8) (primary 15 9))
                   (selection-batch-operators-test--ranges)))
    (should (eq 'primary
                (selection-batch-snapshot-primary-id
                 (selection-batch-current-snapshot))))
    (should (equal '("\\`\\([^:]+\\):\\([0-9]+\\)\\'" "\\2=\\1")
                   (selection-batch-recipe-arguments
                    selection-batch-last-recipe)))))

(ert-deftest selection-batch-capture-template-replace-rejects-one-mismatch-atomically ()
  (selection-batch-operators-test--with-session
      "a:1 nope" '((match 1 4) (mismatch 5 9)) 'mismatch
    (setq selection-batch-register 'old-register
          selection-batch-last-recipe 'old-recipe)
    (let ((before (selection-batch-current-snapshot))
          (undo-before buffer-undo-list)
          (tick (buffer-chars-modified-tick)))
      (should-error
       (selection-batch-capture-template-replace
        "\\`\\([^:]+\\):\\([0-9]+\\)\\'" "\\2=\\1")
       :type 'user-error)
      (should (equal "a:1 nope" (buffer-string)))
      (should (= tick (buffer-chars-modified-tick)))
      (should (eq undo-before buffer-undo-list))
      (should (equal before (selection-batch-current-snapshot)))
      (should (eq 'old-register selection-batch-register))
      (should (eq 'old-recipe selection-batch-last-recipe)))))

(ert-deftest selection-batch-capture-template-replace-requires-full-match ()
  (selection-batch-operators-test--with-session "xa:1y" '((one 1 6)) 'one
    (should-error
     (selection-batch-capture-template-replace
      "\\([a-z]+\\):\\([0-9]+\\)" "\\2=\\1")
     :type 'user-error)
    (should (equal "xa:1y" (buffer-string)))))

(ert-deftest selection-batch-capture-template-replace-allows-empty-template ()
  (selection-batch-operators-test--with-session "a:1 b:2" '((a 1 4) (b 5 8)) 'b
    (selection-batch-capture-template-replace
     "\\`[a-z]:[0-9]\\'" "")
    (should (equal " " (buffer-string)))
    (should (equal '((a 1 1) (b 2 2))
                   (selection-batch-operators-test--ranges)))
    (should (eq 'b
                (selection-batch-snapshot-primary-id
                 (selection-batch-current-snapshot))))))

(ert-deftest selection-batch-capture-template-replace-rejects-invalid-input-before-mutation ()
  (dolist (case '(("" "X" user-error)
                  ("[" "X" invalid-regexp)
                  ("\\`\\(a\\)\\'" "\\" error)))
    (pcase-let ((`(,regexp ,template ,type) case))
      (selection-batch-operators-test--with-session "a" '((one 1 2)) 'one
        (let ((before (selection-batch-current-snapshot))
              (tick (buffer-chars-modified-tick)))
          (should-error
           (selection-batch-capture-template-replace regexp template)
           :type type)
          (should (equal "a" (buffer-string)))
          (should (= tick (buffer-chars-modified-tick)))
          (should (equal before (selection-batch-current-snapshot))))))))

(ert-deftest selection-batch-capture-template-replace-never-evaluates-template ()
  (selection-batch-operators-test--with-session "a" '((one 1 2)) 'one
    (let ((eval-called nil))
      (cl-letf (((symbol-function 'eval)
                 (lambda (&rest _)
                   (setq eval-called t)
                   (error "Template evaluation attempted"))))
        (should-error
         (selection-batch-capture-template-replace
          "\\`\\(a\\)\\'" "\\,(progn (error \\\"executed\\\"))")))
      (should-not eval-called)
      (should (equal "a" (buffer-string))))))

(ert-deftest selection-batch-capture-template-replace-validates-stale-context-before-reading ()
  (with-temp-buffer
    (insert "a:1")
    (let ((source
           (selection-batch-operators-test--snapshot
            (current-buffer) '((one 1 4)) 'one)))
      (insert "!")
      (should-error
       (selection-batch--plan-capture-template-replace
        source "\\`\\([a-z]\\):\\([0-9]\\)\\'" "\\2=\\1")
       :type 'user-error)
      (should (equal "a:1!" (buffer-string))))))

(provide 'selection-batch-operators-test)
;;; selection-batch-operators-test.el ends here
