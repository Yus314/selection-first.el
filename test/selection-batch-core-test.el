;;; selection-batch-core-test.el --- Core tests -*- lexical-binding: t; -*-

(require 'ert)
(require 'cl-lib)
(require 'selection-batch-core)

(defun selection-batch-test--selection (id anchor cursor)
  (selection-batch-snapshot-selection-create
   :id id :anchor anchor :cursor cursor))

(defun selection-batch-test--snapshot (buffer triples &optional primary generation)
  (with-current-buffer buffer
    (selection-batch-snapshot-create
     :buffer buffer :buffer-tick (buffer-chars-modified-tick)
     :generation (or generation 0) :primary-id (or primary (caar triples))
     :narrowing (cons (point-min) (point-max))
     :selections
     (vconcat (mapcar (lambda (triple)
                        (apply #'selection-batch-test--selection triple))
                      triples)))))

(defmacro selection-batch-test--with-buffer (text &rest body)
  (declare (indent 1) (debug t))
  `(with-temp-buffer
     (insert ,text)
     (goto-char (point-min))
     (unwind-protect (progn ,@body)
       (when selection-batch--session
         (selection-batch--cleanup selection-batch--session nil t)))))

(defun selection-batch-test--triples (snapshot)
  (mapcar (lambda (selection)
            (list (selection-batch-snapshot-selection-id selection)
                  (selection-batch-snapshot-selection-anchor selection)
                  (selection-batch-snapshot-selection-cursor selection)))
          (append (selection-batch-snapshot-selections snapshot) nil)))

(ert-deftest selection-batch-value-model-derived-accessors ()
  (dolist (case '((2 5 2 5 t nil nil)
                  (5 2 2 5 nil t nil)
                  (3 3 3 3 t nil t)))
    (pcase-let ((`(,anchor ,cursor ,beginning ,end ,forward ,backward ,empty) case))
      (let ((selection (selection-batch-test--selection 7 anchor cursor)))
        (should (= beginning (selection-batch-selection-beginning selection)))
        (should (= end (selection-batch-selection-end selection)))
        (should (eq forward (selection-batch-selection-forward-p selection)))
        (should (eq backward (selection-batch-selection-backward-p selection)))
        (should (eq empty (selection-batch-selection-empty-p selection)))
        (should (= 7 (selection-batch-snapshot-selection-id selection)))))))

(ert-deftest selection-batch-snapshot-equality-is-by-value ()
  (selection-batch-test--with-buffer "abcdef"
    (let ((a (selection-batch-test--snapshot (current-buffer) '((1 2 5)) 1))
          (b (selection-batch-test--snapshot (current-buffer) '((1 2 5)) 1)))
      (should (equal a b))
      (should-not (eq a b)))))

(ert-deftest selection-batch-session-primary-is-projected-without-markers ()
  (selection-batch-test--with-buffer "abcdef"
    (selection-batch-install-snapshot
     (selection-batch-test--snapshot (current-buffer) '((p 2 5) (s 3 6)) 'p))
    (let* ((session selection-batch--session)
           (primary (selection-batch--live-by-id session 'p))
           (secondary (selection-batch--live-by-id session 's)))
      (should (eq (current-buffer) (selection-batch--session-buffer session)))
      (should-not (selection-batch--live-selection-anchor-marker primary))
      (should-not (selection-batch--live-selection-cursor-marker primary))
      (should (markerp (selection-batch--live-selection-anchor-marker secondary)))
      (should (= 5 (point)))
      (should (= 2 (mark t)))
      (should mark-active)
      (should (equal '((p 2 5) (s 3 6))
                     (selection-batch-test--triples
                      (selection-batch-current-snapshot)))))))

(ert-deftest selection-batch-empty-primary-establishes-explicit-mark ()
  (selection-batch-test--with-buffer "abc"
    (goto-char 2)
    (set-marker (mark-marker) nil)
    (selection-batch-install-snapshot
     (selection-batch-test--snapshot (current-buffer) '((p 2 2)) 'p) t)
    (should (= 2 (mark t)))
    (should mark-active)))

(ert-deftest selection-batch-unset-installed-primary-mark-is-invariant-error ()
  (selection-batch-test--with-buffer "abc"
    (selection-batch-install-snapshot
     (selection-batch-test--snapshot (current-buffer) '((p 2 2) (s 1 2)) 'p) t)
    (set-marker (mark-marker) nil)
    (should-error (selection-batch-current-snapshot) :type 'user-error)
    (should-not selection-batch--session)))

(ert-deftest selection-batch-primary-rotation-rehomes-markers ()
  (selection-batch-test--with-buffer "abcdef"
    (selection-batch-install-snapshot
     (selection-batch-test--snapshot (current-buffer) '((a 1 2) (b 4 6)) 'a))
    (selection-batch-apply-transform #'selection-batch-transform-rotate-primary)
    (let ((a (selection-batch--live-by-id selection-batch--session 'a))
          (b (selection-batch--live-by-id selection-batch--session 'b)))
      (should (markerp (selection-batch--live-selection-anchor-marker a)))
      (should-not (selection-batch--live-selection-anchor-marker b))
      (should (= 6 (point)))
      (should (= 4 (mark t))))))

(ert-deftest selection-batch-projection-refuses-foreign-current-buffer ()
  (selection-batch-test--with-buffer "abc"
    (let ((owner (current-buffer)))
      (selection-batch-install-snapshot
       (selection-batch-test--snapshot owner '((a 1 2)) 'a))
      (with-temp-buffer
        (should-error
         (selection-batch--project-primary selection-batch--session 1 1)
         :type 'user-error))
      (should (eq owner (selection-batch--session-buffer selection-batch--session))))))

(ert-deftest selection-batch-normalization-table ()
  (selection-batch-test--with-buffer "abcdefghij"
    (dolist (case
             '((duplicate ((a 1 3) (b 1 3)) a reject ((a 1 3)) a)
               (adjacent ((a 1 3) (b 3 5)) a reject ((a 1 3) (b 3 5)) a)
               (merge ((a 1 5) (b 3 7)) a merge ((a 1 7)) a)
               (nested ((a 1 8) (b 3 5)) b merge ((b 1 8)) b)
               (duplicate-primary ((a 1 3) (b 1 3)) b reject ((b 1 3)) b)))
      (pcase-let ((`(,_ ,triples ,primary ,policy ,expected ,expected-primary) case))
        (let* ((input (selection-batch-test--snapshot
                       (current-buffer) triples primary))
               (original (copy-tree (selection-batch-test--triples input)))
               (result (selection-batch-normalize-snapshot input policy)))
          (should (equal expected (selection-batch-test--triples result)))
          (should (equal expected-primary
                         (selection-batch-snapshot-primary-id result)))
          (should (equal original (selection-batch-test--triples input))))))))

(ert-deftest selection-batch-normalization-rejects-overlap-and-empty-set ()
  (selection-batch-test--with-buffer "abcdefghij"
    (should-error
     (selection-batch-normalize-snapshot
      (selection-batch-test--snapshot (current-buffer) '((a 1 5) (b 2 3)) 'a)
      'reject)
     :type 'user-error)
    (let ((old (selection-batch-test--snapshot (current-buffer) '((a 1 2)) 'a)))
      (selection-batch-install-snapshot old)
      (should-error (selection-batch--filtered-snapshot old nil) :type 'user-error)
      (should (equal '((a 1 2))
                     (selection-batch-test--triples
                      (selection-batch-current-snapshot)))))))

(ert-deftest selection-batch-filter-primary-inherits-next-then-wrap ()
  (selection-batch-test--with-buffer "abcdef"
    (let* ((snapshot (selection-batch-test--snapshot
                      (current-buffer) '((a 1 2) (b 2 3) (c 3 4)) 'b))
           (next (selection-batch--filtered-snapshot
                  snapshot (list (aref (selection-batch-snapshot-selections snapshot) 0)
                                 (aref (selection-batch-snapshot-selections snapshot) 2))))
           (wrapped (selection-batch--filtered-snapshot
                     snapshot (list (aref (selection-batch-snapshot-selections snapshot) 0)))))
      (should (eq 'c (selection-batch-snapshot-primary-id next)))
      (should (eq 'a (selection-batch-snapshot-primary-id wrapped))))))

(ert-deftest selection-batch-filter-primary-successor-wraps-to-first-survivor ()
  (selection-batch-test--with-buffer "abcdef"
    (let* ((snapshot (selection-batch-test--snapshot
                      (current-buffer) '((a 1 2) (b 2 3) (c 3 4)) 'c))
           (selections (selection-batch-snapshot-selections snapshot))
           (result (selection-batch--filtered-snapshot
                    snapshot (list (aref selections 0) (aref selections 1)))))
      (should (eq 'a (selection-batch-snapshot-primary-id result))))))

(ert-deftest selection-batch-cleanup-collapse-and-cancel-policies ()
  (selection-batch-test--with-buffer "abcdef"
    (selection-batch-install-snapshot
     (selection-batch-test--snapshot (current-buffer) '((a 2 4) (b 4 6)) 'a))
    (let ((marker (selection-batch--live-selection-anchor-marker
                   (selection-batch--live-by-id selection-batch--session 'b))))
      (selection-batch-collapse)
      (should-not selection-batch--session)
      (should-not (marker-buffer marker))
      (should mark-active)
      (should (= 2 (mark t)))
      (selection-batch-install-snapshot
       (selection-batch-test--snapshot (current-buffer) '((a 2 4)) 'a))
      (selection-batch-cancel)
      (should-not mark-active))))

(ert-deftest selection-batch-cleanup-is-idempotent ()
  (selection-batch-test--with-buffer "abc"
    (selection-batch-install-snapshot
     (selection-batch-test--snapshot (current-buffer) '((a 1 2)) 'a))
    (let ((session selection-batch--session))
      (selection-batch--cleanup session nil t)
      (selection-batch--cleanup session nil t)
      (should-not selection-batch--session))))

(ert-deftest selection-batch-stale-secondary-marker-cleans-session ()
  (selection-batch-test--with-buffer "abc"
    (selection-batch-install-snapshot
     (selection-batch-test--snapshot (current-buffer) '((a 1 2) (b 2 3)) 'a))
    (set-marker (selection-batch--live-selection-anchor-marker
                 (selection-batch--live-by-id selection-batch--session 'b)) nil)
    (should-error (selection-batch-current-snapshot) :type 'user-error)
    (should-not selection-batch--session)))

(ert-deftest selection-batch-buffer-lifecycle-hooks-clean ()
  (dolist (hook '(before-revert-hook change-major-mode-hook))
    (selection-batch-test--with-buffer "abc"
      (selection-batch-install-snapshot
       (selection-batch-test--snapshot (current-buffer) '((a 1 2) (b 2 3)) 'a))
      (run-hooks hook)
      (should-not selection-batch--session)))
  (let ((buffer (generate-new-buffer " *selection-batch-kill*")) marker)
    (with-current-buffer buffer
      (insert "abc")
      (selection-batch-install-snapshot
       (selection-batch-test--snapshot buffer '((a 1 2) (b 2 3)) 'a))
      (setq marker (selection-batch--live-selection-anchor-marker
                    (selection-batch--live-by-id selection-batch--session 'b))))
    (kill-buffer buffer)
    (should-not selection-batch--session)
    (should-not (marker-buffer marker))))

(ert-deftest selection-batch-provider-region-contract ()
  (selection-batch-test--with-buffer "abcdef"
    (goto-char 5) (set-mark 2) (setq mark-active t)
    (let ((result (selection-batch-provider-region)))
      (should (equal '((0 2 5))
                     (selection-batch-test--triples
                      (selection-batch-provider-snapshot result)))))
    (setq mark-active nil)
    (should-error (selection-batch-provider-region) :type 'user-error)
    (should (equal '((0 5 5))
                   (selection-batch-test--triples
                    (selection-batch-provider-snapshot
                     (selection-batch-provider-region t)))))))

(ert-deftest selection-batch-provider-same-text-directions ()
  (selection-batch-test--with-buffer "foo x foo y foo"
    (should (equal '((0 1 4) (1 7 10) (2 13 16))
                   (selection-batch-test--triples
                    (selection-batch-provider-snapshot
                     (selection-batch-provider-same-text "foo" 'all)))))
    (should (equal '((1 7 10))
                   (selection-batch-test--triples
                    (selection-batch-provider-snapshot
                     (selection-batch-provider-same-text "foo" 'next 5)))))
    (should (equal '((1 7 10))
                   (selection-batch-test--triples
                    (selection-batch-provider-snapshot
                     (selection-batch-provider-same-text "foo" 'previous 12)))))))

(ert-deftest selection-batch-provider-regexp-region-zero-width-and-no-match ()
  (selection-batch-test--with-buffer "ab ab"
    (goto-char 3) (set-mark 1) (setq mark-active t)
    (should (equal '((0 1 3))
                   (selection-batch-test--triples
                    (selection-batch-provider-snapshot
                     (selection-batch-provider-regexp "a." 'region)))))
    (let ((empty (selection-batch-provider-regexp "\\_<" 'accessible)))
      (should (> (length (selection-batch-provider-result-selections empty)) 0))
      (dolist (selection (append (selection-batch-provider-result-selections empty) nil))
        (should (selection-batch-selection-empty-p selection))))
    (let ((old (selection-batch-test--snapshot (current-buffer) '((old 1 2)) 'old)))
      (selection-batch-install-snapshot old)
      (should-error
       (selection-batch-provider-snapshot
        (selection-batch-provider-regexp "z+" 'accessible))
       :type 'user-error)
      (should (equal '((old 1 2))
                     (selection-batch-test--triples
                      (selection-batch-current-snapshot)))))))

(ert-deftest selection-batch-providers-respect-narrowing-and-multibyte ()
  (selection-batch-test--with-buffer "外 日本 外 日本"
    (narrow-to-region 6 (point-max))
    (let ((matches (selection-batch-provider-same-text "日本" 'all)))
      (should (equal '((0 8 10))
                     (selection-batch-test--triples
                      (selection-batch-provider-snapshot matches)))))))

(ert-deftest selection-batch-add-same-occurrence-is-incremental-and-primary ()
  (selection-batch-test--with-buffer "aa x aa y aa"
    (let* ((start (selection-batch-test--snapshot
                   (current-buffer) '((origin 1 3)) 'origin))
           (second (selection-batch-transform-add-same start 'next))
           (third (selection-batch-transform-add-same second 'next)))
      (should (equal '((origin 1 3) ("occurrence-0" 6 8))
                     (selection-batch-test--triples second)))
      (should (equal "occurrence-0"
                     (selection-batch-snapshot-primary-id second)))
      (should (equal '((origin 1 3)
                       ("occurrence-0" 6 8)
                       ("occurrence-1" 11 13))
                     (selection-batch-test--triples third)))
      (should (equal "occurrence-1"
                     (selection-batch-snapshot-primary-id third)))
      (should-error (selection-batch-transform-add-same third 'previous)
                    :type 'user-error))))

(ert-deftest selection-batch-add-same-previous-sorts-and-preserves-direction ()
  (selection-batch-test--with-buffer "aa x aa y aa"
    (let* ((start (selection-batch-test--snapshot
                   (current-buffer) '((source 8 6)) 'source))
           (result (selection-batch-transform-add-same start 'previous)))
      (should (equal '(("occurrence-0" 1 3) (source 8 6))
                     (selection-batch-test--triples result)))
      (should (equal "occurrence-0"
                     (selection-batch-snapshot-primary-id result))))))

(ert-deftest selection-batch-add-same-rejects-invalid-or-missing-match ()
  (selection-batch-test--with-buffer "aa bb aa"
    (let ((mixed (selection-batch-test--snapshot
                  (current-buffer) '((a 1 3) (b 4 6)) 'a))
          (empty (selection-batch-test--snapshot
                  (current-buffer) '((a 1 1)) 'a))
          (last (selection-batch-test--snapshot
                 (current-buffer) '((a 7 9)) 'a)))
      (should-error (selection-batch-transform-add-same mixed 'next)
                    :type 'user-error)
      (should-error (selection-batch-transform-add-same empty 'next)
                    :type 'user-error)
      (should-error (selection-batch-transform-add-same last 'next)
                    :type 'user-error)
      (should-error (selection-batch-transform-add-same last 'sideways)
                    :type 'user-error)))
  (selection-batch-test--with-buffer "aa aa aa"
    (narrow-to-region 4 (point-max))
    (let* ((start (selection-batch-test--snapshot
                   (current-buffer) '((a 4 6)) 'a))
           (result (selection-batch-transform-add-same start 'next)))
      (should (equal '((a 4 6) ("occurrence-0" 7 9))
                     (selection-batch-test--triples result))))))

(ert-deftest selection-batch-add-same-rejects-stale-tick-and-scope ()
  (selection-batch-test--with-buffer "aa aa aa"
    (let ((stale (selection-batch-test--snapshot
                  (current-buffer) '((a 1 3)) 'a)))
      (goto-char (point-max))
      (insert "!")
      (should-error (selection-batch-transform-add-same stale 'next)
                    :type 'user-error))
    (narrow-to-region 1 6)
    (let ((narrowed (selection-batch-test--snapshot
                     (current-buffer) '((a 1 3)) 'a)))
      (widen)
      (should-error (selection-batch-transform-add-same narrowed 'next)
                    :type 'user-error))))

(ert-deftest selection-batch-add-same-avoids-explicit-id-collision ()
  (selection-batch-test--with-buffer "aa aa"
    (let ((result
           (selection-batch-transform-add-same
            (selection-batch-test--snapshot
             (current-buffer) '(("occurrence-0" 1 3)) "occurrence-0")
            'next)))
      (should (equal '(("occurrence-0" 1 3) ("occurrence-1" 4 6))
                     (selection-batch-test--triples result)))
      (should (equal "occurrence-1"
                     (selection-batch-snapshot-primary-id result))))))

(ert-deftest selection-batch-provider-lines-final-line-without-newline ()
  (selection-batch-test--with-buffer "aa\nbb"
    (should (equal '((0 1 3) (1 4 6))
                   (selection-batch-test--triples
                    (selection-batch-provider-snapshot
                     (selection-batch-provider-lines)))))))

(ert-deftest selection-batch-transformers-keep-drop-reverse-merge ()
  (selection-batch-test--with-buffer "foo xx bar yy"
    (let ((snapshot (selection-batch-test--snapshot
                     (current-buffer) '((a 1 4) (b 5 7) (c 8 11)) 'b)))
      (should (equal '((a 1 4) (c 8 11))
                     (selection-batch-test--triples
                      (selection-batch-transform-keep-regexp snapshot "[a-z]\\{3\\}"))))
      (should (equal '((b 5 7))
                     (selection-batch-test--triples
                      (selection-batch-transform-drop-regexp snapshot "[a-z]\\{3\\}"))))
      (should (equal '((a 4 1) (b 7 5) (c 11 8))
                     (selection-batch-test--triples
                      (selection-batch-transform-reverse snapshot)))))
    (let ((overlap (selection-batch-test--snapshot
                    (current-buffer) '((a 1 5) (b 3 7)) 'b)))
      (should (equal '((b 1 7))
                     (selection-batch-test--triples
                      (selection-batch-transform-merge overlap)))))))

(ert-deftest selection-batch-transform-select-regexp-is-per-source-directed-and-primary ()
  (selection-batch-test--with-buffer "α1,β2\nx3;y4"
    (let* ((source (selection-batch-test--snapshot
                    (current-buffer) '((a 6 1) (b 7 12)) 'b))
           (result (selection-batch-transform-select-regexp
                    source "[[:alpha:]]")))
      (should (equal '((a 2 1) ("regexp-0" 5 4)
                       (b 7 8) ("regexp-1" 10 11))
                     (selection-batch-test--triples result)))
      (should (eq 'b (selection-batch-snapshot-primary-id result)))
      (should (equal '((a 6 1) (b 7 12))
                     (selection-batch-test--triples source))))))

(ert-deftest selection-batch-transform-select-regexp-zero-width-and-partial-no-match ()
  (selection-batch-test--with-buffer "one , two"
    (let* ((source (selection-batch-test--snapshot
                    (current-buffer) '((a 1 4) (b 5 6) (c 7 10)) 'b))
           (result (selection-batch-transform-select-regexp source "\\_<")))
      (should (equal '((a 1 1) (c 7 7))
                     (selection-batch-test--triples result)))
      (should (eq 'c (selection-batch-snapshot-primary-id result))))
    (should-error
     (selection-batch-transform-select-regexp
      (selection-batch-test--snapshot (current-buffer) '((a 5 6)) 'a) "z+")
     :type 'user-error)))

(ert-deftest selection-batch-transform-split-regexp-half-open-pieces ()
  (selection-batch-test--with-buffer "aa,bb;cc|dd"
    (let* ((source (selection-batch-test--snapshot
                    (current-buffer) '((a 9 1) (b 10 12)) 'a))
           (result (selection-batch-transform-split-regexp source "[,;]")))
      (should (equal '((a 3 1) ("regexp-0" 6 4)
                       ("regexp-1" 9 7) (b 10 12))
                     (selection-batch-test--triples result)))
      (should (eq 'a (selection-batch-snapshot-primary-id result))))
    (should (equal '((a 1 3))
                   (selection-batch-test--triples
                    (selection-batch-transform-split-regexp
                     (selection-batch-test--snapshot
                      (current-buffer) '((a 1 4)) 'a) ","))))
    (should (equal '((a 4 6))
                   (selection-batch-test--triples
                    (selection-batch-transform-split-regexp
                     (selection-batch-test--snapshot
                      (current-buffer) '((a 3 6)) 'a) ","))))
    (should (equal '((a 10 12) (b 12 12))
                   (selection-batch-test--triples
                    (selection-batch-transform-split-regexp
                     (selection-batch-test--snapshot
                      (current-buffer) '((a 10 12) (b 12 12)) 'b) ","))))))

(ert-deftest selection-batch-regexp-transforms-reject-bad-patterns-and-collisions ()
  (selection-batch-test--with-buffer "aa,aa"
    (let ((source (selection-batch-test--snapshot
                   (current-buffer) '((a 1 3) (b 4 6)) 'a)))
      (dolist (transform '(selection-batch-transform-select-regexp
                           selection-batch-transform-split-regexp
                           selection-batch-transform-keep-regexp
                           selection-batch-transform-drop-regexp))
        (should-error (funcall transform source "") :type 'user-error)
        (should-error (funcall transform source "[") :type 'invalid-regexp))
      (should-error (selection-batch-transform-split-regexp source "\\_<")
                    :type 'user-error))
    (let ((overlap (selection-batch-test--snapshot
                    (current-buffer) '((a 1 6) (b 1 3)) 'a)))
      (should-error (selection-batch-transform-select-regexp overlap "aa")
                    :type 'user-error))))

(ert-deftest selection-batch-regexp-filter-uses-snapshot-buffer-environment ()
  (let ((owner (generate-new-buffer " *selection-batch-regexp-owner*")))
    (unwind-protect
        (let (snapshot)
          (with-current-buffer owner
            (insert "AA")
            (setq-local case-fold-search nil)
            (setq snapshot
                  (selection-batch-test--snapshot owner '((a 1 3)) 'a)))
          (with-temp-buffer
            (setq-local case-fold-search t)
            (should-error
             (selection-batch-transform-keep-regexp snapshot "aa")
             :type 'user-error)
            (should (equal '((a 1 3))
                           (selection-batch-test--triples
                            (selection-batch-transform-drop-regexp
                             snapshot "aa"))))))
      (kill-buffer owner))))

(ert-deftest selection-batch-regexp-transforms-reject-stale-context ()
  (selection-batch-test--with-buffer "aa,bb"
    (let ((stale (selection-batch-test--snapshot
                  (current-buffer) '((a 1 3) (b 4 6)) 'a)))
      (insert "!")
      (dolist (transform '(selection-batch-transform-select-regexp
                           selection-batch-transform-split-regexp
                           selection-batch-transform-keep-regexp
                           selection-batch-transform-drop-regexp))
        (should-error (funcall transform stale "a") :type 'user-error)))))

(ert-deftest selection-batch-transform-split-lines ()
  (selection-batch-test--with-buffer "aa\nbb\ncc"
    (let ((result (selection-batch-transform-split-lines
                   (selection-batch-test--snapshot
                    (current-buffer) '((a 1 6)) 'a))))
      (should (equal '((a 1 3) ("split-0" 4 6))
                     (selection-batch-test--triples result))))))

(ert-deftest selection-batch-rotate-primary-forward-and-backward ()
  (selection-batch-test--with-buffer "abc"
    (let* ((snapshot (selection-batch-test--snapshot
                      (current-buffer) '((a 1 1) (b 2 2) (c 3 3)) 'a))
           (forward (selection-batch-transform-rotate-primary snapshot))
           (backward (selection-batch-transform-rotate-primary snapshot t)))
      (should (eq 'b (selection-batch-snapshot-primary-id forward)))
      (should (eq 'c (selection-batch-snapshot-primary-id backward))))))

(ert-deftest selection-batch-direct-primary-rotation-retains-backend-history ()
  (selection-batch-test--with-buffer "abc"
    (selection-batch-install-snapshot
     (selection-batch-test--snapshot
      (current-buffer) '((a 1 1) (b 2 2) (c 3 3)) 'a))
    (selection-batch-apply-transform #'selection-batch-transform-rotate-primary)
    (should (eq 'b (selection-batch-snapshot-primary-id
                    (selection-batch-current-snapshot))))
    (should (= 1 (length (selection-batch--session-history
                          selection-batch--session))))
    (selection-batch-selection-undo)
    (should (eq 'a (selection-batch-snapshot-primary-id
                    (selection-batch-current-snapshot))))
    (should (= 1 (length (selection-batch--session-redo
                          selection-batch--session))))
    (selection-batch-selection-redo)
    (should (eq 'b (selection-batch-snapshot-primary-id
                    (selection-batch-current-snapshot))))))

(ert-deftest selection-batch-history-noop-failure-and-redo-clearing ()
  (selection-batch-test--with-buffer "abc"
    (selection-batch-install-snapshot
     (selection-batch-test--snapshot (current-buffer) '((a 1 2) (b 2 3)) 'a))
    (selection-batch-apply-transform #'identity)
    (should-not (selection-batch--session-history selection-batch--session))
    (should-error
     (selection-batch-apply-transform
      (lambda (_snapshot) (user-error "failed")))
     :type 'user-error)
    (should-not (selection-batch--session-history selection-batch--session))
    (selection-batch-apply-transform #'selection-batch-transform-reverse)
    (selection-batch-selection-undo)
    (should (selection-batch--session-redo selection-batch--session))
    (selection-batch-apply-transform #'selection-batch-transform-rotate-primary)
    (should-not (selection-batch--session-redo selection-batch--session))))

(ert-deftest selection-batch-history-is-bounded-and-integer-only ()
  (selection-batch-test--with-buffer "abc"
    (let ((selection-batch-history-limit 2))
      (selection-batch-install-snapshot
       (selection-batch-test--snapshot (current-buffer) '((a 1 2) (b 2 3)) 'a))
      (dotimes (_ 3)
        (selection-batch-apply-transform #'selection-batch-transform-rotate-primary))
      (should (= 2 (length (selection-batch--session-history selection-batch--session))))
      (dolist (snapshot (selection-batch--session-history selection-batch--session))
        (dolist (selection (append (selection-batch-snapshot-selections snapshot) nil))
          (should (integerp (selection-batch-snapshot-selection-anchor selection)))
          (should (integerp (selection-batch-snapshot-selection-cursor selection))))
        (should-not (cl-some #'markerp (flatten-tree snapshot)))))))

(ert-deftest selection-batch-history-rejects-noninteger-limit ()
  (selection-batch-test--with-buffer "abc"
    (let ((selection-batch-history-limit 1.5))
      (selection-batch-install-snapshot
       (selection-batch-test--snapshot (current-buffer) '((a 1 2) (b 2 3)) 'a))
      (should-error
       (selection-batch-apply-transform #'selection-batch-transform-rotate-primary)
       :type 'user-error)
      (should-not (selection-batch--session-history selection-batch--session)))))

(ert-deftest selection-batch-history-undo-redo-roundtrip ()
  (selection-batch-test--with-buffer "abc"
    (selection-batch-install-snapshot
     (selection-batch-test--snapshot (current-buffer) '((a 1 2) (b 2 3)) 'a))
    (selection-batch-apply-transform #'selection-batch-transform-reverse)
    (should (equal '((a 2 1) (b 3 2))
                   (selection-batch-test--triples (selection-batch-current-snapshot))))
    (selection-batch-selection-undo)
    (should (equal '((a 1 2) (b 2 3))
                   (selection-batch-test--triples (selection-batch-current-snapshot))))
    (selection-batch-selection-redo)
    (should (equal '((a 2 1) (b 3 2))
                   (selection-batch-test--triples (selection-batch-current-snapshot))))))

(ert-deftest selection-batch-public-snapshot-slots-are-read-only ()
  (let ((selection (selection-batch-test--selection 'a 1 2)))
    (should-error
     (eval `(setf (selection-batch-snapshot-selection-anchor ,selection) 9)))))

(ert-deftest selection-batch-public-ownership-facade-collapses-foreign-owner ()
  (let ((owner (generate-new-buffer " *selection-batch-public-owner*")))
    (unwind-protect
        (progn
          (with-current-buffer owner
            (insert "abc")
            (selection-batch-install-snapshot
             (selection-batch-test--snapshot owner '((a 1 2) (b 2 3)) 'a)))
          (should (eq owner (selection-batch-owner-buffer)))
          (should (selection-batch-owned-by-p owner))
          (should-not (selection-batch-owned-by-p (current-buffer)))
          (selection-batch-collapse-owner)
          (should-not (selection-batch-active-p))
          (with-current-buffer owner
            (should (= (point) 2))
            (should (= (mark) 1))))
      (when (selection-batch-active-p)
        (selection-batch-collapse-owner))
      (kill-buffer owner))))

(ert-deftest selection-batch-public-snapshot-replacement-is-defensive ()
  (selection-batch-test--with-buffer "abc"
    (let* ((source (selection-batch-test--snapshot
                    (current-buffer) '((a 1 2) (b 2 3)) 'a))
           (replacement (vector (selection-batch-test--selection '(id) 3 2)))
           (result (selection-batch-snapshot-with-selections
                    source replacement '(id))))
      (setcar (selection-batch-snapshot-selection-id (aref replacement 0)) 'mutated)
      (aset replacement 0 (selection-batch-test--selection 'other 1 1))
      (should (equal '((id) 3 2)
                     (let ((selection
                            (aref (selection-batch-snapshot-selections result) 0)))
                       (list (selection-batch-snapshot-selection-id selection)
                             (selection-batch-snapshot-selection-anchor selection)
                             (selection-batch-snapshot-selection-cursor selection))))))))

(ert-deftest selection-batch-public-snapshot-replacement-distinguishes-nil-primary ()
  (selection-batch-test--with-buffer "abc"
    (let* ((source (selection-batch-test--snapshot
                    (current-buffer) '((a 1 2)) 'a))
           (nil-id (selection-batch-test--selection nil 1 2))
           (result (selection-batch-snapshot-with-selections
                    source (vector nil-id) nil)))
      (should-not (selection-batch-snapshot-primary-id result))
      (should-not (selection-batch-snapshot-selection-id
                   (aref (selection-batch-snapshot-selections result) 0))))))

(ert-deftest selection-batch-normalization-merges-transitive-overlap-chain ()
  (selection-batch-test--with-buffer "abcdefghijklmnop"
    (let ((result
           (selection-batch-normalize
            (selection-batch-test--snapshot
             (current-buffer) '((wide 1 11) (nested 2 4) (tail 10 14)) 'tail)
            'merge)))
      (should (equal '((tail 1 14))
                     (selection-batch-test--triples
                      (selection-batch-normalization-snapshot result))))
      (should (equal '(wide nested tail)
                     (plist-get (selection-batch-normalization-diagnostics result)
                                :merged-ids))))))

(ert-deftest selection-batch-install-replaces-the-single-owner-safely ()
  (let ((first (generate-new-buffer " *selection-first*"))
        (second (generate-new-buffer " *selection-second*"))
        old-marker)
    (unwind-protect
        (progn
          (with-current-buffer first
            (insert "abc")
            (selection-batch-install-snapshot
             (selection-batch-test--snapshot first '((a 1 2) (b 2 3)) 'a))
            (setq old-marker
                  (selection-batch--live-selection-anchor-marker
                   (selection-batch--live-by-id selection-batch--session 'b))))
          (with-current-buffer second
            (insert "xyz")
            (selection-batch-install-snapshot
             (selection-batch-test--snapshot second '((x 1 2)) 'x)))
          (should (eq second (selection-batch--session-buffer selection-batch--session)))
          (should-not (marker-buffer old-marker)))
      (when selection-batch--session
        (selection-batch--cleanup selection-batch--session nil t))
      (kill-buffer first)
      (kill-buffer second))))

(ert-deftest selection-batch-cleanup-destroys-derived-artifacts-once ()
  (selection-batch-test--with-buffer "abc"
    (selection-batch-install-snapshot
     (selection-batch-test--snapshot (current-buffer) '((a 1 2)) 'a))
    (let ((overlay (make-overlay 1 2))
          (calls 0)
          (session selection-batch--session))
      (setf (selection-batch--session-overlays session) (list overlay)
            (selection-batch--session-transient-exit-function session)
            (lambda () (setq calls (1+ calls))))
      (selection-batch--cleanup session nil t)
      (selection-batch--cleanup session nil t)
      (should-not (overlay-buffer overlay))
      (should (= 1 calls)))))

(ert-deftest selection-batch-transform-refresh-failure-restores-live-state ()
  (selection-batch-test--with-buffer "abcdef"
    (selection-batch-install-snapshot
     (selection-batch-test--snapshot (current-buffer)
                                     '((primary 1 3) (secondary 4 6)) 'primary))
    (let* ((session selection-batch--session)
           (before (selection-batch-current-snapshot))
           (old-live (selection-batch--session-selections session))
           (old-generation (selection-batch--session-generation session))
           candidate-live)
      (cl-letf (((symbol-value 'selection-batch--view-refresh-function)
                 (lambda (candidate)
                   (unless candidate-live
                     (setq candidate-live
                           (selection-batch--session-selections candidate)))
                   (error "injected refresh failure"))))
        (should-error
         (selection-batch-apply-transform #'selection-batch-transform-reverse)
         :type 'error))
      (should (eq session selection-batch--session))
      (should (eq old-live (selection-batch--session-selections session)))
      (should (= old-generation (selection-batch--session-generation session)))
      (should (equal before (selection-batch-current-snapshot)))
      (should-not (selection-batch--session-history session))
      (dolist (selection (append candidate-live nil))
        (dolist (marker (list (selection-batch--live-selection-anchor-marker selection)
                              (selection-batch--live-selection-cursor-marker selection)))
          (when (markerp marker) (should-not (marker-buffer marker))))))))

(ert-deftest selection-batch-initial-install-refresh-failure-leaves-no-zombie ()
  (selection-batch-test--with-buffer "abcdef"
    (let (candidate marker)
      (cl-letf (((symbol-value 'selection-batch--view-refresh-function)
                 (lambda (session)
                   (setq candidate session
                         marker (selection-batch--live-selection-anchor-marker
                                 (selection-batch--live-by-id session 'secondary)))
                   (error "injected refresh failure"))))
        (should-error
         (selection-batch-install-snapshot
          (selection-batch-test--snapshot (current-buffer)
                                          '((primary 1 3) (secondary 4 6)) 'primary))
         :type 'error))
      (should candidate)
      (should-not selection-batch--session)
      (should-not (marker-buffer marker))
      (dolist (hook '(kill-buffer-hook before-revert-hook change-major-mode-hook))
        (should-not (memq #'selection-batch--lifecycle-exit (symbol-value hook)))))))

(ert-deftest selection-batch-replacement-refresh-failure-restores-old-owner ()
  (let ((old-buffer (generate-new-buffer " *selection-old-owner*"))
        (new-buffer (generate-new-buffer " *selection-new-owner*"))
        old-session old-snapshot old-marker candidate-marker)
    (unwind-protect
        (progn
          (with-current-buffer old-buffer
            (insert "abcdef")
            (selection-batch-install-snapshot
             (selection-batch-test--snapshot
              old-buffer '((old 1 3) (old-secondary 4 6)) 'old))
            (setq old-session selection-batch--session
                  old-snapshot (selection-batch-current-snapshot)
                  old-marker (selection-batch--live-selection-anchor-marker
                              (selection-batch--live-by-id old-session 'old-secondary))))
          (with-current-buffer new-buffer
            (insert "uvwxyz")
            (cl-letf (((symbol-value 'selection-batch--view-refresh-function)
                       (lambda (session)
                         (setq candidate-marker
                               (selection-batch--live-selection-anchor-marker
                                (selection-batch--live-by-id session 'new-secondary)))
                         (error "injected refresh failure"))))
              (should-error
               (selection-batch-install-snapshot
                (selection-batch-test--snapshot
                 new-buffer '((new 1 3) (new-secondary 4 6)) 'new))
               :type 'error)))
          (should (eq old-session selection-batch--session))
          (with-current-buffer old-buffer
            (should (equal old-snapshot (selection-batch-current-snapshot)))
            (should (memq #'selection-batch--lifecycle-exit kill-buffer-hook)))
          (should (marker-buffer old-marker))
          (should-not (marker-buffer candidate-marker)))
      (when selection-batch--session
        (selection-batch--cleanup selection-batch--session nil t))
      (kill-buffer old-buffer)
      (kill-buffer new-buffer))))

(ert-deftest selection-batch-cleanup-continues-after-view-destroy-error ()
  (selection-batch-test--with-buffer "abcdef"
    (selection-batch-install-snapshot
     (selection-batch-test--snapshot (current-buffer)
                                     '((primary 1 3) (secondary 4 6)) 'primary))
    (let* ((session selection-batch--session)
           (marker (selection-batch--live-selection-anchor-marker
                    (selection-batch--live-by-id session 'secondary)))
           (overlay (make-overlay 1 2))
           (exit-calls 0))
      (setf (selection-batch--session-overlays session) (list overlay)
            (selection-batch--session-transient-exit-function session)
            (lambda () (setq exit-calls (1+ exit-calls))))
      (cl-letf (((symbol-value 'selection-batch--view-destroy-function)
                 (lambda (_candidate) (error "injected destroy failure"))))
        (should-error (selection-batch--cleanup session nil t) :type 'error))
      (should-not selection-batch--session)
      (should-not (marker-buffer marker))
      (should-not (overlay-buffer overlay))
      (should (= 1 exit-calls))
      (dolist (hook '(kill-buffer-hook before-revert-hook change-major-mode-hook))
        (should-not (memq #'selection-batch--lifecycle-exit (symbol-value hook)))))))

(ert-deftest selection-batch-empty-regexp-terminates-at-character-boundaries ()
  (selection-batch-test--with-buffer "日本"
    (let ((result (selection-batch-provider-regexp "" 'accessible)))
      (should (equal '((0 1 1) (1 2 2) (2 3 3))
                     (selection-batch-test--triples
                      (selection-batch-provider-snapshot result)))))))

(ert-deftest selection-batch-split-lines-preserves-source-ids-and-direction ()
  (selection-batch-test--with-buffer "aa\nbb xx\nyy"
    (let ((result
           (selection-batch-transform-split-lines
            (selection-batch-test--snapshot
             (current-buffer) '((a 1 6) (b 11 7)) 'b))))
      (should (equal '((a 1 3) ("split-0" 4 6)
                       (b 9 7) ("split-1" 11 10))
                     (selection-batch-test--triples result)))
      (should (eq 'b (selection-batch-snapshot-primary-id result))))))

(ert-deftest selection-batch-split-lines-does-not-collide-with-existing-ids ()
  (selection-batch-test--with-buffer "aa\nbb\ncc"
    (let* ((snapshot (selection-batch-test--snapshot
                      (current-buffer) '((a 1 6) ("split-0" 7 9)) 'a))
           (result (selection-batch-transform-split-lines snapshot))
           (ids (mapcar #'selection-batch-snapshot-selection-id
                        (append (selection-batch-snapshot-selections result) nil))))
      (should (equal '(a "split-1" "split-0") ids))
      (should (= (length ids) (length (delete-dups (copy-sequence ids))))))))

(ert-deftest selection-batch-normalization-empty-does-not-break-overlap-group ()
  (selection-batch-test--with-buffer "abcdefghij"
    (let ((snapshot (selection-batch-test--snapshot
                     (current-buffer) '((a 1 6) (empty 3 3) (b 4 8)) 'a)))
      (should-error (selection-batch-normalize-snapshot snapshot 'reject)
                    :type 'user-error)
      (should (equal '((a 1 8) (empty 3 3))
                     (selection-batch-test--triples
                      (selection-batch-normalize-snapshot snapshot 'merge)))))))

(ert-deftest selection-batch-snapshot-defensively-copies-compound-slots ()
  (selection-batch-test--with-buffer "abcdef"
    (let* ((selection (selection-batch-test--selection 'a 1 3))
           (input-selections (vector selection))
           (input-narrowing (cons 1 7))
           (snapshot (selection-batch-snapshot-create
                      :buffer (current-buffer) :buffer-tick 0 :generation 0
                      :primary-id 'a :narrowing input-narrowing
                      :selections input-selections)))
      ;; Mutating constructor arguments cannot alter the snapshot.
      (aset input-selections 0 (selection-batch-test--selection 'bad 2 4))
      (setcar input-narrowing 2)
      (should (equal '((a 1 3)) (selection-batch-test--triples snapshot)))
      (should (equal '(1 . 7) (selection-batch-snapshot-narrowing snapshot)))
      ;; Nor can mutating values returned by public accessors.
      (let ((exposed-selections (selection-batch-snapshot-selections snapshot))
            (exposed-narrowing (selection-batch-snapshot-narrowing snapshot)))
        (aset exposed-selections 0 (selection-batch-test--selection 'bad 3 5))
        (setcdr exposed-narrowing 6))
      (should (equal '((a 1 3)) (selection-batch-test--triples snapshot)))
      (should (equal '(1 . 7) (selection-batch-snapshot-narrowing snapshot))))))

(ert-deftest selection-batch-split-lines-obeys-half-open-end ()
  (selection-batch-test--with-buffer "aa\nbb"
    (let ((result (selection-batch-transform-split-lines
                   (selection-batch-test--snapshot
                    (current-buffer) '((a 1 4)) 'a))))
      (should (equal '((a 1 3)) (selection-batch-test--triples result))))))

(ert-deftest selection-batch-same-text-previous-includes-match-ending-at-origin ()
  (selection-batch-test--with-buffer "foo bar foo"
    (should (equal '((0 1 4))
                   (selection-batch-test--triples
                    (selection-batch-provider-snapshot
                     (selection-batch-provider-same-text "foo" 'previous 4)))))))

(ert-deftest selection-batch-snapshot-deep-copies-compound-identifiers ()
  (selection-batch-test--with-buffer "abc"
    (let* ((id (list 'compound (vector (copy-sequence "id"))))
           (snapshot (selection-batch-snapshot-create
                      :buffer (current-buffer) :buffer-tick 0 :generation 0
                      :primary-id id :narrowing (cons 1 4)
                      :selections
                      (vector (selection-batch-test--selection id 1 2)))))
      (aset (aref (cadr id) 0) 0 ?X)
      (let* ((exposed (aref (selection-batch-snapshot-selections snapshot) 0))
             (exposed-id (selection-batch-snapshot-selection-id exposed))
             (exposed-primary (selection-batch-snapshot-primary-id snapshot)))
        (aset (aref (cadr exposed-id) 0) 0 ?Y)
        (aset (aref (cadr exposed-primary) 0) 0 ?Z))
      (should (equal '(compound ["id"])
                     (selection-batch-snapshot-primary-id snapshot)))
      (should (equal '(compound ["id"])
                     (selection-batch-snapshot-selection-id
                      (aref (selection-batch-snapshot-selections snapshot) 0)))))))

(ert-deftest selection-batch-dead-owner-is-pruned-before-query-and-first-install ()
  (let ((dead (generate-new-buffer " *selection-batch-dead-owner*")))
    (with-current-buffer dead
      (insert "abc")
      (selection-batch-install-snapshot
       (selection-batch-test--snapshot dead '((a 1 2) (b 2 3)) 'a))
      (remove-hook 'kill-buffer-hook #'selection-batch--lifecycle-exit t))
    (kill-buffer dead)
    (should-not (selection-batch-active-p))
    (should-not selection-batch--session)
    (selection-batch-test--with-buffer "xy"
      (selection-batch-install-snapshot
       (selection-batch-test--snapshot (current-buffer) '((x 1 2)) 'x))
      (should (selection-batch-active-p)))))

(ert-deftest selection-batch-task8-line-and-buffer-transforms-are-half-open ()
  (selection-batch-test--with-buffer "αβ\nlast"
    (let ((forward (selection-batch-test--snapshot
                    (current-buffer) '((a 2 2)) 'a)))
      (should (equal '((a 2 1))
                     (selection-batch-test--triples
                      (selection-batch-transform-line-boundary
                       forward 'beginning nil))))
      (should (equal '((a 2 3))
                     (selection-batch-test--triples
                      (selection-batch-transform-line-boundary
                       forward 'end nil))))
      (should (equal '((a 2 1))
                     (selection-batch-test--triples
                      (selection-batch-transform-line-boundary
                       (selection-batch-test--snapshot
                        (current-buffer) '((a 2 3)) 'a)
                       'beginning t)))))
    (let ((backward (selection-batch-test--snapshot
                     (current-buffer) '((a 2 1)) 'a)))
      (should (equal '((a 3 1))
                     (selection-batch-test--triples
                      (selection-batch-transform-whole-lines backward nil))))
      (should (equal '((a 4 1))
                     (selection-batch-test--triples
                      (selection-batch-transform-whole-lines backward t)))))
    (let ((final (selection-batch-test--snapshot
                  (current-buffer) '((a 8 4)) 'a)))
      (should (equal '((a 8 4))
                     (selection-batch-test--triples
                      (selection-batch-transform-whole-lines final t)))))
    (save-restriction
      (narrow-to-region 4 8)
      (let ((narrowed (selection-batch-test--snapshot
                       (current-buffer) '((p 5 4) (s 6 7)) 'p)))
        (should (equal '((p 8 4))
                       (selection-batch-test--triples
                        (selection-batch-transform-whole-buffer narrowed))))
        (should (eq 'p (selection-batch-snapshot-primary-id
                        (selection-batch-transform-whole-buffer narrowed))))))))

(ert-deftest selection-batch-task8-whole-line-coalesces-same-line-directions ()
  (selection-batch-test--with-buffer "abcd\n"
    (let* ((mixed (selection-batch-test--snapshot
                   (current-buffer) '((a 1 2) (b 4 3)) 'b))
           (mixed-result (selection-batch-transform-whole-lines mixed t)))
      ;; The primary member represents a coalesced line and retains direction.
      (should (equal '((b 6 1))
                     (selection-batch-test--triples mixed-result)))
      (should (eq 'b (selection-batch-snapshot-primary-id mixed-result))))
    (let* ((same-direction (selection-batch-test--snapshot
                            (current-buffer) '((a 1 2) (b 3 4)) 'b))
           (same-result (selection-batch-transform-whole-lines
                         same-direction t)))
      (should (equal '((b 1 6))
                     (selection-batch-test--triples same-result)))
      (should (eq 'b (selection-batch-snapshot-primary-id same-result))))))

(ert-deftest selection-batch-task8-empty-buffer-and-eof-lines ()
  (selection-batch-test--with-buffer ""
    (let ((snapshot (selection-batch-test--snapshot
                     (current-buffer) '((p 1 1)) 'p)))
      (dolist (transform (list (lambda (value)
                                (selection-batch-transform-whole-lines value nil))
                              (lambda (value)
                                (selection-batch-transform-whole-lines value t))
                              #'selection-batch-transform-whole-buffer))
        (should (equal '((p 1 1))
                       (selection-batch-test--triples
                        (funcall transform snapshot))))))))

(ert-deftest selection-batch-task8-collapse-preserves-ids-and-rejects-duplicates ()
  (selection-batch-test--with-buffer "abcdef"
    (let ((snapshot (selection-batch-test--snapshot
                     (current-buffer) '((a 1 3) (b 5 3) (c 4 6)) 'b)))
      (should-error (selection-batch-transform-collapse-cursors snapshot)
                    :type 'user-error))
    (let* ((snapshot (selection-batch-test--snapshot
                      (current-buffer) '((a 1 2) (b 4 3) (c 4 6)) 'b))
           (collapsed (selection-batch-transform-collapse-cursors snapshot)))
      (should (equal '((a 2 2) (b 3 3) (c 6 6))
                     (selection-batch-test--triples collapsed)))
      (should (eq 'b (selection-batch-snapshot-primary-id collapsed)))
      (should-not (equal (selection-batch-test--triples collapsed)
                         (selection-batch-test--triples
                          (selection-batch-transform-reverse snapshot)))))))

(ert-deftest selection-batch-task8-explicit-merge-policies-distinguish-adjacency ()
  (selection-batch-test--with-buffer "abcdefghij"
    (let ((snapshot (selection-batch-test--snapshot
                     (current-buffer) '((a 1 3) (b 3 5) (c 4 7)) 'b)))
      (should (equal '((a 1 3) (b 3 7))
                     (selection-batch-test--triples
                      (selection-batch-transform-merge-overlapping snapshot))))
      (should (equal '((b 1 7))
                     (selection-batch-test--triples
                      (selection-batch-transform-merge-contiguous snapshot))))
      (should (eq 'b (selection-batch-snapshot-primary-id
                      (selection-batch-transform-merge-contiguous snapshot)))))))

(ert-deftest selection-batch-task8-primary-transforms-preserve-survivors-and-wrap ()
  (selection-batch-test--with-buffer "abcdef"
    (let* ((snapshot (selection-batch-test--snapshot
                      (current-buffer) '((a 1 2) (b 4 3) (c 5 6)) 'c))
           (kept (selection-batch-transform-keep-primary snapshot))
           (dropped (selection-batch-transform-drop-primary snapshot)))
      (should (equal '((c 5 6)) (selection-batch-test--triples kept)))
      (should (equal '((a 1 2) (b 4 3))
                     (selection-batch-test--triples dropped)))
      (should (eq 'a (selection-batch-snapshot-primary-id dropped)))
      (let ((seen nil) (current dropped))
        (dotimes (_ (length (selection-batch-snapshot-selections dropped)))
          (push (selection-batch-snapshot-primary-id current) seen)
          (setq current (selection-batch-transform-rotate-primary current)))
        (should (equal '(a b) (sort seen
                                    (lambda (left right)
                                      (string< (symbol-name left)
                                               (symbol-name right))))))))
    (should-error
     (selection-batch-transform-drop-primary
      (selection-batch-test--snapshot (current-buffer) '((only 1 2)) 'only))
     :type 'user-error)))

(ert-deftest selection-batch-find-character-forward-find-till-move-extend ()
  (selection-batch-test--with-buffer "a1x2x3"
    (let ((snapshot (selection-batch-test--snapshot
                     (current-buffer) '((a 1 2) (b 4 5)) 'b)))
      (should (equal '((a 1 4) (b 4 6))
                     (selection-batch-test--triples
                      (selection-batch-transform-find-character
                       snapshot ?x 'forward t nil))))
      (should (equal '((a 1 3) (b 4 5))
                     (selection-batch-test--triples
                      (selection-batch-transform-find-character
                       snapshot ?x 'forward nil nil))))
      (should (equal '((a 1 4) (b 4 6))
                     (selection-batch-test--triples
                      (selection-batch-transform-find-character
                       snapshot ?x 'forward t t)))))))

(ert-deftest selection-batch-find-character-backward-find-till-move-extend ()
  (selection-batch-test--with-buffer "x1x2x3x4x"
    (let ((snapshot (selection-batch-test--snapshot
                     (current-buffer) '((a 10 10) (b 6 5)) 'a)))
      (should (equal '((a 10 7) (b 6 3))
                     (selection-batch-test--triples
                      (selection-batch-transform-find-character
                       snapshot ?x 'backward t nil))))
      (should (equal '((a 10 8) (b 6 4))
                     (selection-batch-test--triples
                      (selection-batch-transform-find-character
                       snapshot ?x 'backward nil nil))))
      (should (equal '((a 10 7) (b 6 3))
                     (selection-batch-test--triples
                      (selection-batch-transform-find-character
                       snapshot ?x 'backward t t)))))))

(ert-deftest selection-batch-find-character-skips-the-directed-cursor-character ()
  ;; Pinned Kakoune increments/decrements before testing.  In half-open form,
  ;; the current character is cursor-1 for forward selections and cursor for
  ;; backward selections; neither may satisfy the find.
  (selection-batch-test--with-buffer "xxxx"
    (let ((snapshot (selection-batch-test--snapshot
                     (current-buffer) '((forward 1 2)))))
      (should (equal '((forward 1 3))
                     (selection-batch-test--triples
                      (selection-batch-transform-find-character
                       snapshot ?x 'forward t nil)))))
    (let ((snapshot (selection-batch-test--snapshot
                     (current-buffer) '((backward 4 3)))))
      (should (equal '((backward 4 2))
                     (selection-batch-test--triples
                      (selection-batch-transform-find-character
                       snapshot ?x 'backward t nil)))))))

(ert-deftest selection-batch-match-pair-supports-all-raw-delimiter-families ()
  (selection-batch-test--with-buffer "(){}[]<>"
    (let ((snapshot
           (selection-batch-test--snapshot
            (current-buffer) '((p 1 1) (b 3 3) (s 5 5) (a 7 7)) 's)))
      (should
       (equal '((p 1 3) (b 3 5) (s 5 7) (a 7 9))
              (selection-batch-test--triples
               (selection-batch-transform-match-pair
                snapshot 'forward nil)))))))

(ert-deftest selection-batch-match-pair-is-nested-raw-and-directional ()
  (selection-batch-test--with-buffer "x \"(a(b)c)\" y"
    (let ((forward
           (selection-batch-test--snapshot
            (current-buffer) '((id 1 1)) 'id))
          (backward
           (selection-batch-test--snapshot
            (current-buffer) '((id 14 14)) 'id)))
      ;; Delimiters inside strings remain structural, matching pinned Kakoune's
      ;; raw codepoint scan rather than syntax-aware `scan-sexps'.
      (should (equal '((id 4 11))
                     (selection-batch-test--triples
                      (selection-batch-transform-match-pair
                       forward 'forward nil))))
      (should (equal '((id 11 4))
                     (selection-batch-test--triples
                      (selection-batch-transform-match-pair
                       backward 'backward nil)))))))

(ert-deftest selection-batch-match-pair-extend-and-plural-failure-are-atomic ()
  (selection-batch-test--with-buffer "x(a) y"
    (let ((snapshot
           (selection-batch-test--snapshot
            (current-buffer) '((ok 1 2) (missing 7 7)) 'missing)))
      (should-error
       (selection-batch-transform-match-pair snapshot 'forward t)
       :type 'user-error)
      (should (equal '((ok 1 2) (missing 7 7))
                     (selection-batch-test--triples snapshot))))))

(ert-deftest selection-batch-match-pair-extend-merges-inclusive-directions ()
  (selection-batch-test--with-buffer "x (a) y"
    (let ((source
           (selection-batch-test--snapshot
            (current-buffer) '((id 4 5)) 'id)))
      ;; The one-character source is both forward and backward in Kakoune's
      ;; inclusive model.  A closing delimiter produces a backward pair and
      ;; raises the inclusive anchor before half-open conversion.
      (should
       (equal '((id 6 3))
              (selection-batch-test--triples
               (selection-batch-transform-match-pair
                source 'forward t))))
      ;; Searching backward first finds the opening delimiter, whose forward
      ;; pair lowers the inclusive anchor.
      (should
       (equal '((id 3 6))
              (selection-batch-test--triples
               (selection-batch-transform-match-pair
                source 'backward t)))))))

(ert-deftest selection-batch-find-character-is-atomic-for-missing-plural-target ()
  (selection-batch-test--with-buffer "x--x"
    (let* ((snapshot (selection-batch-test--snapshot
                      (current-buffer) '((a 1 2) (b 4 5))))
           (original (copy-tree (selection-batch-test--triples snapshot))))
      (should-error (selection-batch-transform-find-character
                     snapshot ?x 'forward t nil)
                    :type 'user-error)
      (should (equal original (selection-batch-test--triples snapshot))))))

(ert-deftest selection-batch-find-character-rejects-duplicate-results ()
  (selection-batch-test--with-buffer "a--x"
    (let* ((snapshot (selection-batch-test--snapshot
                      (current-buffer) '((a 1 2) (b 1 1)) 'b))
           (original (copy-tree (selection-batch-test--triples snapshot))))
      (should-error (selection-batch-transform-find-character
                     snapshot ?x 'forward t nil)
                    :type 'user-error)
      (should (equal original (selection-batch-test--triples snapshot)))
      (should (eq 'b (selection-batch-snapshot-primary-id snapshot))))))

(ert-deftest selection-batch-find-character-honors-eol-eof-narrowing-and-unicode ()
  (selection-batch-test--with-buffer "α→β\nζ"
    (let ((snapshot (selection-batch-test--snapshot
                     (current-buffer) '((unicode 1 2)))))
      (should (equal '((unicode 1 5))
                     (selection-batch-test--triples
                      (selection-batch-transform-find-character
                       snapshot ?\n 'forward t nil)))))
    (let ((snapshot (selection-batch-test--snapshot
                     (current-buffer) '((eol 3 4)))))
      (should (equal '((eol 3 5))
                     (selection-batch-test--triples
                      (selection-batch-transform-find-character
                       snapshot ?\n 'forward t nil)))))
    (narrow-to-region 2 6)
    (let ((snapshot (selection-batch-test--snapshot
                     (current-buffer) '((unicode 2 3)))))
      (should (equal '((unicode 2 4))
                     (selection-batch-test--triples
                      (selection-batch-transform-find-character
                       snapshot ?β 'forward t nil))))
      (widen)
      (should-error (selection-batch-transform-find-character
                     snapshot ?β 'forward t nil)
                    :type 'user-error))))

(ert-deftest selection-batch-find-character-rejects-stale-tick-and-invalid-recipe ()
  (selection-batch-test--with-buffer "abcx"
    (let ((snapshot (selection-batch-test--snapshot
                     (current-buffer) '((a 1 2)))))
      (insert "!")
      (should-error (selection-batch-transform-find-character
                     snapshot ?x 'forward t nil)
                    :type 'user-error))
    (let ((snapshot (selection-batch-test--snapshot
                     (current-buffer) '((a 1 2)))))
      (dolist (arguments '(("x" forward t nil) (?x sideways t nil)))
        (should-error
         (apply #'selection-batch-transform-find-character snapshot arguments)
         :type 'user-error)))))

(ert-deftest selection-batch-regexp-search-forward-backward-replace-extend-count ()
  (selection-batch-test--with-buffer "aa 11 bb 22 cc 33"
    (let ((source (selection-batch-test--snapshot
                   (current-buffer) '((a 1 2) (b 7 7)) 'b)))
      (should
       (equal '((a 10 12) (b 16 18))
              (selection-batch-test--triples
               (selection-batch-transform-search-regexp
                source "[0-9]+" 'forward nil 2)))))
    (let ((source (selection-batch-test--snapshot
                   (current-buffer) '((a 18 18)) 'a)))
      (should
       (equal '((a 18 16))
              (selection-batch-test--triples
               (selection-batch-transform-search-regexp
                source "[0-9]+" 'backward t 2)))))))

(ert-deftest selection-batch-regexp-search-preserves-replace-direction-and-primary ()
  (selection-batch-test--with-buffer "aa 11 bb 22"
    (let* ((source (selection-batch-test--snapshot
                    (current-buffer) '((forward 1 2) (backward 12 10)) 'backward))
           (result (selection-batch-transform-search-regexp
                    source "[0-9]+" 'forward nil 1)))
      (should (equal '((forward 4 6) (backward 12 10))
                     (selection-batch-test--triples result)))
      (should (eq 'backward (selection-batch-snapshot-primary-id result))))))

(ert-deftest selection-batch-regexp-search-rejects-zero-width-missing-collision-and-stale ()
  (selection-batch-test--with-buffer "a 11 b 22"
    (let ((source (selection-batch-test--snapshot
                   (current-buffer) '((a 1 1) (b 3 3)) 'b)))
      (dolist (regexp '("\\_<" "z+"))
        (should-error
         (selection-batch-transform-search-regexp
          source regexp 'forward nil 1)
         :type 'user-error))
      (should-error
       (selection-batch-transform-search-regexp
        source "[0-9]+" 'forward nil 1)
       :type 'user-error))
    (let ((stale (selection-batch-test--snapshot
                  (current-buffer) '((a 1 1)) 'a)))
      (goto-char (point-max))
      (insert "!")
      (should-error
       (selection-batch-transform-search-regexp
       stale "[0-9]+" 'forward nil 1)
       :type 'user-error))))

(ert-deftest selection-batch-regexp-search-backward-uses-native-repeated-search ()
  (selection-batch-test--with-buffer "aaa"
    (let ((source (selection-batch-test--snapshot
                   (current-buffer) '((a 4 4)) 'a)))
      (should
       (equal '((a 3 4))
              (selection-batch-test--triples
               (selection-batch-transform-search-regexp
                source "a+" 'backward nil 1))))
      (should
       (equal '((a 2 3))
              (selection-batch-test--triples
               (selection-batch-transform-search-regexp
                source "a+" 'backward nil 2))))))
  (selection-batch-test--with-buffer "ababa"
    (let ((source (selection-batch-test--snapshot
                   (current-buffer) '((a 6 6)) 'a)))
      (should
       (equal '((a 4 6))
              (selection-batch-test--triples
               (selection-batch-transform-search-regexp
                source "aba\\|ba" 'backward nil 1)))))))

(ert-deftest selection-batch-regexp-search-rejects-only-requested-zero-width-match ()
  (selection-batch-test--with-buffer "\n x"
    (let ((source (selection-batch-test--snapshot
                   (current-buffer) '((a 4 4)) 'a)))
      (should
       (equal '((a 3 4))
              (selection-batch-test--triples
               (selection-batch-transform-search-regexp
                source "^\\|x" 'backward nil 1)))))))

(ert-deftest selection-batch-regexp-search-backward-preserves-moved-direction-and-logical-order ()
  (selection-batch-test--with-buffer "a1--b2--c3"
    (let* ((source (selection-batch-test--snapshot
                    (current-buffer)
                    '((logical-first 11 11) (logical-second 8 7))
                    'logical-first))
           (result (selection-batch-transform-search-regexp
                    source "[0-9]" 'backward nil 1)))
      (should
       (equal '((logical-first 10 11) (logical-second 7 6))
              (selection-batch-test--triples result)))
      (should (eq 'logical-first
                  (selection-batch-snapshot-primary-id result))))))

(ert-deftest selection-batch-regexp-search-boundaries-narrowing-and-staleness ()
  (selection-batch-test--with-buffer "#a1b2#"
    (narrow-to-region 2 7)
    (let ((at-bof (selection-batch-test--snapshot
                   (current-buffer) '((a 2 2)) 'a))
          (at-eof (selection-batch-test--snapshot
                   (current-buffer) '((b 7 7)) 'b)))
      (should
       (equal '((a 3 4))
              (selection-batch-test--triples
               (selection-batch-transform-search-regexp
                at-bof "[0-9]" 'forward nil 1))))
      (should
       (equal '((b 5 6))
              (selection-batch-test--triples
               (selection-batch-transform-search-regexp
                at-eof "[0-9]" 'backward nil 1))))
      (widen)
      (should-error
       (selection-batch-transform-search-regexp
        at-eof "[0-9]" 'backward nil 1)
       :type 'user-error))))

(ert-deftest selection-batch-regexp-search-distinguishes-duplicate-and-overlap ()
  (selection-batch-test--with-buffer "a--XX--b"
    (let ((duplicate (selection-batch-test--snapshot
                      (current-buffer) '((a 1 1) (b 2 2)) 'b))
          (overlap (selection-batch-test--snapshot
                    (current-buffer) '((a 1 1) (b 3 3)) 'a)))
      (should-error
       (selection-batch-transform-search-regexp
        duplicate "XX" 'forward nil 1)
       :type 'user-error)
      (should-error
       (selection-batch-transform-search-regexp
       overlap "XX" 'forward t 1)
       :type 'user-error))))

(ert-deftest selection-batch-regexp-search-repeat-progresses-past-replace-range ()
  (selection-batch-test--with-buffer "11 22 33"
    (dolist (case
             '((forward forward (1 1) (1 3) (4 6))
               (backward forward (3 1) (3 1) (6 4))
               (forward backward (9 9) (8 9) (7 8))
               (backward backward (9 7) (6 5) (5 4))))
      (pcase-let ((`(,source-direction ,search-direction
                     (,anchor ,cursor) (,first-anchor ,first-cursor)
                     (,next-anchor ,next-cursor))
                   case))
        (let* ((source (selection-batch-test--snapshot
                        (current-buffer)
                        `((a ,anchor ,cursor)) 'a))
               (first (selection-batch-transform-search-regexp
                       source "[0-9]+" search-direction nil 1))
               (next (selection-batch-transform-search-regexp
                      first "[0-9]+" search-direction nil 1 t)))
          (should (eq source-direction
                      (if (< anchor cursor) 'forward
                        (if (> anchor cursor) 'backward 'forward))))
          (should (equal `((a ,first-anchor ,first-cursor))
                         (selection-batch-test--triples first)))
          (should (equal `((a ,next-anchor ,next-cursor))
                         (selection-batch-test--triples next))))))))

(ert-deftest selection-batch-regexp-search-repeat-extend-and-count-boundaries ()
  (selection-batch-test--with-buffer "11 22 33"
    (let* ((forward-source (selection-batch-test--snapshot
                            (current-buffer) '((a 1 1)) 'a))
           (forward-first (selection-batch-transform-search-regexp
                           forward-source "[0-9]+" 'forward t 1))
           (forward-next (selection-batch-transform-search-regexp
                          forward-first "[0-9]+" 'forward t 1 t))
           (backward-source (selection-batch-test--snapshot
                             (current-buffer) '((b 9 9)) 'b))
           (backward-first (selection-batch-transform-search-regexp
                            backward-source "[0-9]+" 'backward t 1))
           (backward-next (selection-batch-transform-search-regexp
                           backward-first "[0-9]+" 'backward t 1 t)))
      (should (equal '((a 1 6))
                     (selection-batch-test--triples forward-next)))
      (should (equal '((b 9 7))
                     (selection-batch-test--triples backward-next)))
      (should
       (equal '((a 7 9))
              (selection-batch-test--triples
               (selection-batch-transform-search-regexp
                forward-first "[0-9]+" 'forward nil 2 t))))
      (should-error
       (selection-batch-transform-search-regexp
        forward-next "[0-9]+" 'forward t 2 t)
       :type 'user-error)
      (should-error
       (selection-batch-transform-search-regexp
        backward-next "[0-9]+" 'backward t 5 t)
       :type 'user-error))))

(provide 'selection-batch-core-test)
;;; selection-batch-core-test.el ends here
