;;; selection-first-test.el --- Meow-independent frontend tests -*- lexical-binding: t; -*-

(require 'ert)
(require 'cl-lib)
(require 'selection-first)
(require 'selection-first-task15-test)
(require 'selection-first-task18-test)
(require 'org)
(require 'org-indent)

(defmacro selection-first-test--with-buffer (text &rest body)
  (declare (indent 1) (debug t))
  `(with-temp-buffer
     (buffer-enable-undo)
     (insert ,text)
     (undo-boundary)
     (goto-char (point-min))
     (selection-first-mode 1)
     (unwind-protect (progn ,@body)
       (selection-first-mode -1)
       (when selection-batch--session
         (selection-batch--cleanup selection-batch--session nil t)))))

(defun selection-first-test--select (anchor cursor)
  (goto-char cursor)
  (set-mark anchor)
  (setq mark-active t)
  (activate-mark))

(defun selection-first-test--triples ()
  (mapcar
   (lambda (selection)
     (list (selection-batch-snapshot-selection-id selection)
           (selection-batch-snapshot-selection-anchor selection)
           (selection-batch-snapshot-selection-cursor selection)))
   (append (selection-batch-snapshot-selections
            (selection-first-current-snapshot)) nil)))

(defun selection-first-test--selection-state ()
  "Capture exact frontend and installed selection state for atomicity tests."
  (list :snapshot (selection-first-current-snapshot)
        :point (point)
        :mark (mark t)
        :mark-active mark-active
        :session selection-batch--session
        :history (copy-tree selection-first--selection-history)
        :redo (copy-tree selection-first--selection-redo)))

(defmacro selection-first-test--with-org-indent-buffer (text &rest body)
  (declare (indent 1) (debug t))
  `(with-temp-buffer
     (insert ,text)
     (org-mode)
     (org-indent-mode 1)
     (buffer-enable-undo)
     (setq buffer-undo-list nil)
     (goto-char (point-min))
     (selection-first-mode 1)
     (unwind-protect (progn ,@body)
       (selection-first-mode -1)
       (when selection-batch--session
         (selection-batch--cleanup selection-batch--session nil t))
       (org-indent-mode -1))))

(defun selection-first-test--org-indent-signature ()
  "Return line-prefix and wrap-prefix values throughout the buffer."
  (let (result)
    (dotimes (offset (buffer-size) (nreverse result))
      (let ((position (1+ offset)))
        (push (list (get-text-property position 'line-prefix)
                    (get-text-property position 'wrap-prefix))
              result)))))

(defvar selection-first-test--native-observation nil)

(defvar selection-first-test--switch-destination nil)

(defvar selection-first-test--unowned-command-calls 0)

(defvar selection-first-test--org-outer-advice-calls 0)

(defun selection-first-test--org-suppressing-outer-advice (_function &rest _arguments)
  "Suppress Org's refresh to test fail-closed advice-chain validation."
  (cl-incf selection-first-test--org-outer-advice-calls)
  'suppressed)

(defun selection-first-test--unowned-command ()
  "Record an unsupported command-loop dispatch and mutate at point."
  (interactive)
  (cl-incf selection-first-test--unowned-command-calls)
  (insert "UNOWNED"))

(defun selection-first-test--insert-unrelated ()
  "Insert text for command-boundary undo tests."
  (interactive)
  (insert "later"))

(defun selection-first-test--native-edit-and-switch ()
  "Edit the source buffer and switch to the configured test destination."
  (interactive)
  (insert "X")
  (switch-to-buffer selection-first-test--switch-destination))

(defun selection-first-test--native-prompt-and-edit (text)
  "Read TEXT recursively and insert it in the source buffer."
  (interactive "sNative text: ")
  (insert text))

(defun selection-first-test--native-edit-and-error ()
  "Edit the source buffer and signal an error."
  (interactive)
  (insert "E")
  (error "native test error"))

(defun selection-first-test--native-edit-and-quit ()
  "Edit the source buffer and signal quit."
  (interactive)
  (insert "Q")
  (signal 'quit nil))

(defun selection-first-test--disabled-native-command ()
  "Record an execution that disabled-command handling should prevent."
  (interactive)
  (setq selection-first-test--native-observation 'executed))

(defun selection-first-test--native-prefix-target (argument)
  "Record native prefix dispatch state with numeric prefix ARGUMENT."
  (interactive "p")
  (setq selection-first-test--native-observation
        (list :argument argument
              :state selection-first--state
              :this this-command
              :real real-this-command
              :keys (this-command-keys-vector)
              :region (and mark-active
                           (cons (region-beginning) (region-end))))))

(ert-deftest selection-first-singleton-and-plural-share-snapshot-boundary ()
  (selection-first-test--with-buffer "aa bb aa"
    (selection-first-test--select 1 3)
    (should (equal '((0 1 3)) (selection-first-test--triples)))
    (selection-first-gather-same-all)
    (should (selection-batch-active-p))
    (should (equal '((0 1 3) (1 7 9))
                   (selection-first-test--triples)))))

(ert-deftest selection-first-plural-to-single-transform-demotes-to-native-region ()
  (selection-first-test--with-buffer "abcdef"
    (selection-first-install-ranges '((a 3 1) (b 4 6)) 'a)
    (should (selection-batch-active-p))
    (selection-first--apply-transform
     (lambda (snapshot)
       (let ((first (aref (selection-batch-snapshot-selections snapshot) 0)))
         (selection-batch-snapshot-with-selections
          snapshot (vector first)
          (selection-batch-snapshot-selection-id first)))))
    (should-not (selection-batch-active-p))
    (should (= (point) 1))
    (should (= (mark) 3))
    (should mark-active)
    (should (equal '((0 3 1)) (selection-first-test--triples)))))

(ert-deftest selection-first-install-rejects-stale-live-generation ()
  (selection-first-test--with-buffer "aa aa"
    (selection-first-test--select 1 3)
    (selection-first-gather-same-all)
    (let ((stale (selection-first-current-snapshot)))
      (selection-first-reverse)
      (let ((current (selection-first-current-snapshot)))
        (should-error (selection-first-install-snapshot stale) :type 'user-error)
        (should (equal current (selection-first-current-snapshot)))))))

(ert-deftest selection-first-incremental-gather-adds-and-promotes-primary ()
  (selection-first-test--with-buffer "aa x aa y aa"
    (selection-first-test--select 1 3)
    (selection-first-gather-same-next)
    (should (selection-batch-active-p))
    (should (equal '((0 1 3) ("occurrence-0" 6 8))
                   (selection-first-test--triples)))
    (should (equal "occurrence-0"
                   (selection-batch-snapshot-primary-id
                    (selection-first-current-snapshot))))
    (selection-first-gather-same-next)
    (should (equal '((0 1 3)
                     ("occurrence-0" 6 8)
                     ("occurrence-1" 11 13))
                   (selection-first-test--triples)))
    (should (equal "occurrence-1"
                   (selection-batch-snapshot-primary-id
                    (selection-first-current-snapshot))))))

(ert-deftest selection-first-incremental-gather-failure-is-atomic ()
  (selection-first-test--with-buffer "aa x aa"
    (selection-first-test--select 1 3)
    (selection-first-gather-same-next)
    (let ((before (selection-first-current-snapshot)))
      (should-error (selection-first-gather-same-next) :type 'user-error)
      (should (equal before (selection-first-current-snapshot))))))

(ert-deftest selection-first-incremental-gather-previous-promotes-singleton ()
  (selection-first-test--with-buffer "aa x aa"
    (selection-first-test--select 6 8)
    (selection-first-gather-same-previous)
    (should (equal '(("occurrence-0" 1 3) (0 6 8))
                   (selection-first-test--triples)))
    (should (equal "occurrence-0"
                   (selection-batch-snapshot-primary-id
                    (selection-first-current-snapshot))))))

(ert-deftest selection-first-selection-history-roundtrips-across-cardinality ()
  (selection-first-test--with-buffer "aa x aa y aa"
    (let ((text (buffer-string)))
      (selection-first-test--select 1 3)
      (selection-first-gather-same-next)
      (should (selection-batch-active-p))
      (selection-first-selection-undo)
      (should-not (selection-batch-active-p))
      (should (equal '((0 1 3)) (selection-first-test--triples)))
      (selection-first-selection-redo)
      (should (equal '((0 1 3) ("occurrence-0" 6 8))
                     (selection-first-test--triples)))
      (selection-first-gather-same-next)
      (let* ((three (selection-first-current-snapshot))
             (three-triples (selection-first-test--triples))
             (three-primary (selection-batch-snapshot-primary-id three)))
        (selection-first-selection-undo)
        (let ((undo-generation
               (selection-batch-snapshot-generation
                (selection-first-current-snapshot))))
          (should (> undo-generation
                     (selection-batch-snapshot-generation three)))
          (should (equal '((0 1 3) ("occurrence-0" 6 8))
                         (selection-first-test--triples)))
          (selection-first-selection-redo)
          (let ((redone (selection-first-current-snapshot)))
            (should (equal three-triples (selection-first-test--triples)))
            (should (equal three-primary
                           (selection-batch-snapshot-primary-id redone)))
            (should (> (selection-batch-snapshot-generation redone)
                       undo-generation))))
        (should (equal text (buffer-string)))))))

(ert-deftest selection-first-selection-history-failure-is-atomic ()
  (selection-first-test--with-buffer "aa x aa"
    (selection-first-test--select 1 3)
    (let ((before (selection-first-current-snapshot)))
      (should-error (selection-first-selection-undo) :type 'user-error)
      (should-error (selection-first-selection-redo) :type 'user-error)
      (should (equal before (selection-first-current-snapshot))))))

(ert-deftest selection-first-new-transform-after-undo-clears-redo ()
  (selection-first-test--with-buffer "aa x aa"
    (selection-first-test--select 1 3)
    (selection-first-gather-same-next)
    (selection-first-selection-undo)
    (should selection-first--selection-redo)
    (selection-first-reverse)
    (should-not selection-first--selection-redo)
    (should-error (selection-first-selection-redo) :type 'user-error)))

(ert-deftest selection-first-failed-plan-preserves-frontend-history ()
  (selection-first-test--with-buffer "aa x aa y aa"
    (selection-first-test--select 1 3)
    (selection-first-gather-same-next)
    (selection-first-gather-same-next)
    (selection-first-selection-undo)
    (let ((before (selection-first-current-snapshot))
          (history (copy-sequence selection-first--selection-history))
          (redo (copy-sequence selection-first--selection-redo)))
      (should-error (selection-first-replace 3) :type 'wrong-type-argument)
      (should (equal before (selection-first-current-snapshot)))
      (should (equal history selection-first--selection-history))
      (should (equal redo selection-first--selection-redo)))))

(ert-deftest selection-first-successful-noop-text-plan-clears-history ()
  (selection-first-test--with-buffer "abcd"
    (selection-first-install-ranges '((a 1 2) (b 3 4)) 'a)
    (selection-first--apply-transform
     (lambda (snapshot)
       (selection-batch-snapshot-with-selections
        snapshot
        (vconcat
         (mapcar
          (lambda (selection)
            (selection-batch-snapshot-selection-create
             :id (selection-batch-snapshot-selection-id selection)
             :anchor (min (selection-batch-snapshot-selection-anchor selection)
                          (selection-batch-snapshot-selection-cursor selection))
             :cursor (min (selection-batch-snapshot-selection-anchor selection)
                          (selection-batch-snapshot-selection-cursor selection))))
          (append (selection-batch-snapshot-selections snapshot) nil)))
        (selection-batch-snapshot-primary-id snapshot))))
    (should selection-first--selection-history)
    (let ((tick (buffer-chars-modified-tick)))
      (selection-first-delete)
      (should (= tick (buffer-chars-modified-tick))))
    (should-not selection-first--selection-history)
    (should-not selection-first--selection-redo)))

(ert-deftest selection-first-keep-regexp-demotes-and-history-restores-plural ()
  (selection-first-test--with-buffer "aa bb cc"
    (selection-first-install-ranges '((a 1 3) (b 4 6) (c 7 9)) 'b)
    (selection-first-keep-regexp "bb")
    (should-not (selection-batch-active-p))
    (should (equal '((0 4 6)) (selection-first-test--triples)))
    (selection-first-selection-undo)
    (should (equal '((a 1 3) (b 4 6) (c 7 9))
                   (selection-first-test--triples)))
    (selection-first-selection-redo)
    (should-not (selection-batch-active-p))
    (should (equal '((0 4 6)) (selection-first-test--triples)))))

(ert-deftest selection-first-regexp-refinement-prompt-and-failure-are-safe ()
  (selection-first-test--with-buffer "aa bb cc"
    (selection-first-install-ranges '((a 1 3) (b 4 6) (c 7 9)) 'b)
    (let ((calls 0))
      (cl-letf (((symbol-function 'selection-batch-read-regexp)
                 (lambda (_prompt)
                   (setq calls (1+ calls))
                   "bb")))
        (call-interactively #'selection-first-keep-regexp))
      (should (= calls 1)))
    (let ((before (selection-first-current-snapshot))
          (history selection-first--selection-history))
      (should-error (selection-first-drop-regexp ".") :type 'user-error)
      (should (equal before (selection-first-current-snapshot)))
      (should (equal history selection-first--selection-history)))))

(ert-deftest selection-first-per-selection-regexp-families-history-and-demotion ()
  (selection-first-test--with-buffer "aa,bb xx cc,dd"
    (selection-first-install-ranges '((a 1 6) (b 10 15)) 'b)
    (selection-first-select-regexp "[a-z]+")
    (should (equal '((a 1 3) ("regexp-0" 4 6)
                     (b 10 12) ("regexp-1" 13 15))
                   (selection-first-test--triples)))
    (should (eq 'b (selection-batch-snapshot-primary-id
                    (selection-first-current-snapshot))))
    (should (= 1 (length selection-first--selection-history)))
    (selection-first-selection-undo)
    (should (equal '((a 1 6) (b 10 15)) (selection-first-test--triples)))
    (selection-first-split-regexp ",")
    (should (equal '((a 1 3) ("regexp-0" 4 6)
                     (b 10 12) ("regexp-1" 13 15))
                   (selection-first-test--triples)))
    (selection-first-keep-regexp "^cc$")
    (should-not (selection-batch-active-p))
    (should (equal '((0 10 12)) (selection-first-test--triples)))
    (selection-first-selection-undo)
    (selection-first-drop-regexp "^cc$")
    (should (equal '((a 1 3) ("regexp-0" 4 6) ("regexp-1" 13 15))
                   (selection-first-test--triples)))))

(ert-deftest selection-first-regexp-prompt-keeps-original-installed-and-is-quit-safe ()
  (selection-first-test--with-buffer "aa,bb xx cc,dd"
    (selection-first-install-ranges '((a 1 6) (b 10 15)) 'b)
    (let ((before (selection-first-test--selection-state)))
      (cl-letf (((symbol-function 'selection-batch-read-regexp)
                 (lambda (_prompt)
                   (should (eq (plist-get before :session) selection-batch--session))
                   (should (equal (plist-get before :snapshot)
                                  (selection-first-current-snapshot)))
                   (signal 'quit nil))))
        (should (condition-case nil
                    (progn (call-interactively #'selection-first-select-regexp) nil)
                  (quit t))))
      (should (equal before (selection-first-test--selection-state))))))

(ert-deftest selection-first-regexp-prompt-rejects-races-and-is-history-atomic ()
  (dolist (mutation '(narrow tick))
    (selection-first-test--with-buffer "aa,bb xx cc,dd"
      (selection-first-install-ranges '((a 1 6) (b 10 15)) 'a)
      (let ((before-history selection-first--selection-history))
        (cl-letf (((symbol-function 'selection-first--read-regexp)
                   (lambda (_prompt)
                     (if (eq mutation 'narrow)
                         (narrow-to-region 1 14)
                       (let ((inhibit-modification-hooks t))
                         (goto-char (point-max)) (insert "!")))
                     "[a-z]+")))
          (should-error (call-interactively #'selection-first-select-regexp)
                        :type 'user-error))
        (should (eq before-history selection-first--selection-history))))))

(ert-deftest selection-first-regexp-family-real-command-loop-dispatch ()
  (dolist (case '(("M-s a a RET" ((a 1 3) (c 7 9)))
                  ("M-S , RET" ((0 1 3) ("regexp-0" 4 6) ("regexp-1" 7 9)))
                  ("M-k ^ a a $ RET" ((a 1 3) (c 7 9)))
                  ("M-K ^ b b $ RET" ((a 1 3) (c 7 9)))))
    (selection-first-test--with-buffer "aa,bb,aa"
      (selection-first-install-ranges
       (if (string-prefix-p "M-S" (car case))
           '((a 1 9))
         '((a 1 3) (b 4 6) (c 7 9)))
       'a)
      (save-window-excursion
        (switch-to-buffer (current-buffer))
        (execute-kbd-macro (kbd (car case))))
      (should (equal (cadr case) (selection-first-test--triples))))))

(ert-deftest selection-first-regexp-grammar-is-unique-and-prefix-open-world-safe ()
  (let ((keys (mapcar #'car selection-first--grammar)))
    (should (= (length keys) (length (delete-dups (copy-sequence keys)))))
    (dolist (binding '(("M-s" . selection-first-select-regexp)
                       ("M-S" . selection-first-split-regexp)
                       ("M-k" . selection-first-keep-regexp)
                       ("M-K" . selection-first-drop-regexp)
                       ("SPC s" . selection-first-select-regexp)
                       ("SPC S" . selection-first-split-regexp)
                       ("SPC k" . selection-first-keep-regexp)
                       ("SPC d" . selection-first-drop-regexp)))
      (should (eq (lookup-key selection-first-normal-map (kbd (car binding)))
                  (cdr binding))))
    (dolist (key keys)
      (dolist (other keys)
        (unless (equal key other)
          (let ((key-vector (vconcat (kbd key)))
                (other-vector (vconcat (kbd other))))
            (should-not
             (and (<= (length key-vector) (length other-vector))
                  (equal key-vector
                         (cl-subseq other-vector 0 (length key-vector)))))))))))

(ert-deftest selection-first-regexp-search-real-keys-and-position-free-repeat ()
  (selection-first-test--with-buffer "a 11 b 22 c 33"
    (selection-first-install-ranges '((a 1 1) (b 7 7)) 'b)
    (should (eq (key-binding (kbd "/"))
                #'selection-first-search-regexp-forward))
    (selection-first-search-regexp-forward "[0-9]+")
    (should (equal '((a 3 5) (b 8 10))
                   (selection-first-test--triples)))
    (should
     (equal '(:regexp "[0-9]+" :direction forward :extend nil :count 1)
            selection-first--last-regexp-search-recipe))
    (selection-first-install-ranges '((a 1 1) (b 7 7)) 'b)
    (should (eq (key-binding (kbd "M-r"))
                #'selection-first-repeat-regexp-search))
    (selection-first-repeat-regexp-search)
    (should (equal '((a 3 5) (b 8 10))
                   (selection-first-test--triples)))))

(ert-deftest selection-first-regexp-search-key-family-resolves-uniquely ()
  (dolist (binding
           '(("/" . selection-first-search-regexp-forward)
             ("M-/" . selection-first-search-regexp-backward)
             ("C-/" . selection-first-search-regexp-forward-extend)
             ("C-M-/" . selection-first-search-regexp-backward-extend)
             ("M-r" . selection-first-repeat-regexp-search)))
    (should (eq (lookup-key selection-first-normal-map (kbd (car binding)))
                (cdr binding))))
  (let ((vectors (mapcar (lambda (key) (vconcat (kbd key)))
                         '("/" "M-/" "C-/" "C-M-/" "M-r"))))
    (should (= (length vectors) (length (delete-dups vectors))))))

(ert-deftest selection-first-regexp-search-prompt-quit-and-race-are-atomic ()
  (selection-first-test--with-buffer "a 11"
    (selection-first-test--select 1 1)
    (let ((before (selection-first-test--triples))
          (selection-first--last-regexp-search-recipe '(:old t)))
      (let (quit-seen)
        (cl-letf (((symbol-function 'selection-first--read-regexp)
                   (lambda (&rest _) (signal 'quit nil))))
          (condition-case nil
              (command-execute
               (lookup-key selection-first-normal-map (kbd "/")))
            (quit (setq quit-seen t))))
        (should quit-seen))
      (should (equal before (selection-first-test--triples)))
      (should (equal '(:old t) selection-first--last-regexp-search-recipe)))
    (let ((before (selection-first-test--triples))
          (text (buffer-string)))
      (cl-letf (((symbol-function 'selection-first--read-regexp)
                 (lambda (&rest _) (insert "!") "[0-9]+")))
        (should-error
         (command-execute
          (lookup-key selection-first-normal-map (kbd "/")))
         :type 'user-error))
      (should (equal before (selection-first-test--triples)))
      (should (equal text (buffer-string))))))

(ert-deftest selection-first-regexp-search-repeat-history-watcher-is-fully-atomic ()
  (selection-first-test--with-buffer "a1 b2 c3"
    (selection-first-test--select 1 1)
    (selection-first-search-regexp-forward "[0-9]")
    (selection-first-install-ranges '((a 1 1) (b 4 4)) 'b)
    (setq selection-first--selection-history '(old-history)
          selection-first--selection-redo '(old-redo))
    (let* ((before (selection-first--publication-state))
           (undo-before (copy-tree buffer-undo-list))
           (register-before (copy-tree selection-batch-register))
           (recipe-before
            (copy-tree selection-first--last-regexp-search-recipe))
           callback-ran
           (watcher
            (lambda (_symbol _new operation _where)
              (when (eq operation 'set)
                (setq callback-ran t)
                (error "hostile regexp repeat history watcher")))))
      (add-variable-watcher 'selection-first--selection-history watcher)
      (unwind-protect
          (should-error (selection-first-repeat-regexp-search)
                        :type 'error)
        (remove-variable-watcher 'selection-first--selection-history watcher))
      (should callback-ran)
      (should (selection-first--publication-state-equal-p before nil))
      (should (equal undo-before buffer-undo-list))
      (should (equal register-before selection-batch-register))
      (should (equal recipe-before
                     selection-first--last-regexp-search-recipe)))))

(ert-deftest selection-first-regexp-search-view-failure-restores-all-domains ()
  (selection-first-test--with-buffer "a1 b2"
    (selection-first-install-ranges '((a 1 1) (b 4 4)) 'b)
    (setq selection-first--selection-history '(old-history)
          selection-first--selection-redo '(old-redo)
          selection-first--last-regexp-search-recipe '(:old recipe))
    (let* ((before (selection-first--publication-state))
           (undo-before (copy-tree buffer-undo-list))
           (register-before (copy-tree selection-batch-register))
           callback-ran)
      (cl-letf (((symbol-value 'selection-batch--view-refresh-function)
                 (lambda (&rest _)
                   (setq callback-ran t)
                   (error "hostile regexp search view"))))
        (should-error
         (selection-first-search-regexp-forward "[0-9]")
         :type 'error))
      (should callback-ran)
      (should (selection-first--publication-state-equal-p before nil))
      (should (equal undo-before buffer-undo-list))
      (should (equal register-before selection-batch-register))
      (should (equal "a1 b2" (buffer-string))))))

(ert-deftest selection-first-regexp-search-repeat-progresses-and-boundary-is-atomic ()
  (selection-first-test--with-buffer "1 2 3"
    (selection-first-test--select 6 6)
    (selection-first-search-regexp-backward "[0-9]+")
    (should (equal '((0 5 6)) (selection-first-test--triples)))
    (selection-first-repeat-regexp-search)
    (should (equal '((0 3 4)) (selection-first-test--triples)))
    (selection-first-repeat-regexp-search)
    (should (equal '((0 1 2)) (selection-first-test--triples)))
    (let ((before (selection-first--publication-state))
          (undo-before (copy-tree buffer-undo-list))
          (register-before (copy-tree selection-batch-register)))
      (should-error (selection-first-repeat-regexp-search) :type 'user-error)
      (should (selection-first--publication-state-equal-p before nil))
      (should (equal undo-before buffer-undo-list))
      (should (equal register-before selection-batch-register)))))

(ert-deftest selection-first-text-plan-is-selection-history-barrier ()
  (selection-first-test--with-buffer "aa x aa y aa"
    (let ((text (buffer-string)))
      (selection-first-test--select 1 3)
      (selection-first-gather-same-all)
      (selection-first-reverse)
      (should selection-first--selection-history)
      (should-not (selection-batch--session-history selection-batch--session))
      (selection-first-replace "zz")
      (should-not selection-first--selection-history)
      (should-not selection-first--selection-redo)
      (should-not (selection-batch--session-history selection-batch--session))
      (should-not (selection-batch--session-redo selection-batch--session))
      (let ((before (selection-first-current-snapshot))
            (changed (buffer-string)))
        (should-error (selection-first-selection-undo) :type 'user-error)
        (should (equal before (selection-first-current-snapshot)))
        (should (equal changed (buffer-string))))
      (selection-first-undo)
      (should (equal text (buffer-string))))))

(ert-deftest selection-first-foreign-history-failure-preserves-owner ()
  (let ((owner (generate-new-buffer " *selection-first-history-owner*"))
        (other (generate-new-buffer " *selection-first-history-other*")))
    (unwind-protect
        (progn
          (with-current-buffer owner
            (insert "aa x aa y aa z aa")
            (selection-first-mode 1)
            (selection-first-test--select 1 3)
            (selection-first-gather-same-next)
            (selection-first-gather-same-next)
            (selection-first-gather-same-next)
            (selection-first-selection-undo))
          (let ((snapshot (with-current-buffer owner
                            (selection-first-current-snapshot)))
                (history (with-current-buffer owner
                           (copy-sequence
                            selection-first--selection-history)))
                (redo (with-current-buffer owner
                        (copy-sequence
                         selection-first--selection-redo))))
            (should history)
            (should redo)
            (with-current-buffer other
              (insert "bb")
              (selection-first-mode 1)
              (should-error (selection-first-selection-undo)
                            :type 'user-error)
              (should-error (selection-first-selection-redo)
                            :type 'user-error))
            (should (selection-batch-active-p))
            (should (eq owner
                        (selection-batch--session-buffer
                         selection-batch--session)))
            (with-current-buffer owner
              (should (equal snapshot (selection-first-current-snapshot)))
              (should (equal history selection-first--selection-history))
              (should (equal redo selection-first--selection-redo)))))
      (when selection-batch--session
        (with-current-buffer (selection-batch--session-buffer
                              selection-batch--session)
          (selection-batch-collapse)))
      (kill-buffer owner)
      (kill-buffer other))))

(ert-deftest selection-first-stale-local-history-preserves-foreign-owner ()
  (let ((stale (generate-new-buffer " *selection-first-stale-history*"))
        (owner (generate-new-buffer " *selection-first-live-owner*")))
    (unwind-protect
        (progn
          (with-current-buffer stale
            (insert "aa x aa")
            (selection-first-mode 1)
            (selection-first-test--select 1 3)
            (selection-first-gather-same-next))
          (with-current-buffer owner
            (insert "bb x bb")
            (selection-first-mode 1)
            (selection-first-test--select 1 3)
            (selection-first-gather-same-next))
          (let ((owner-snapshot
                 (with-current-buffer owner
                   (selection-first-current-snapshot))))
            (with-current-buffer stale
              (goto-char (point-max))
              (insert "!")
              (should-error (selection-first-selection-undo)
                            :type 'user-error))
            (should (selection-batch-active-p))
            (should (eq owner (selection-batch-owner-buffer)))
            (with-current-buffer owner
              (should (equal owner-snapshot
                             (selection-first-current-snapshot))))))
      (when selection-batch--session
        (with-current-buffer (selection-batch-owner-buffer)
          (selection-batch-collapse)))
      (kill-buffer stale)
      (kill-buffer owner))))

(ert-deftest selection-first-forward-and-backward-char-transform-all-selections ()
  (selection-first-test--with-buffer "abcdef"
    (selection-first-install-ranges '((a 1 2) (b 4 5)) 'a)
    (selection-first-forward-char)
    (should (equal '((a 2 3) (b 5 6)) (selection-first-test--triples)))
    (selection-first-backward-char)
    (should (equal '((a 2 1) (b 5 4)) (selection-first-test--triples)))))

(ert-deftest selection-first-primary-rotation-preserves-set-and-projects-native-primary ()
  (selection-first-test--with-buffer "abcdefghij"
    (selection-first-install-ranges '((left 4 2) (middle 5 7) (right 10 8)) 'left)
    (let ((text (buffer-string))
          (triples (selection-first-test--triples)))
      (selection-first-primary-next)
      (should (equal triples (selection-first-test--triples)))
      (should (eq 'middle (selection-batch-snapshot-primary-id
                           (selection-first-current-snapshot))))
      (should (= 7 (point)))
      (should (= 5 (mark)))
      (selection-first-primary-previous)
      (should (eq 'left (selection-batch-snapshot-primary-id
                         (selection-first-current-snapshot))))
      (should (= 2 (point)))
      (should (= 4 (mark)))
      (should (equal text (buffer-string))))))

(ert-deftest selection-first-primary-rotation-keys-wrap-and-history-roundtrips ()
  (selection-first-test--with-buffer "abcdefghij"
    (selection-first-install-ranges '((a 1 3) (b 4 6) (c 9 7)) 'c)
    (let ((triples (selection-first-test--triples)))
      (command-execute (key-binding (kbd "]")))
      (should (eq 'a (selection-batch-snapshot-primary-id
                      (selection-first-current-snapshot))))
      (should (equal triples (selection-first-test--triples)))
      (command-execute (key-binding (kbd "[")))
      (should (eq 'c (selection-batch-snapshot-primary-id
                      (selection-first-current-snapshot))))
      (should (equal triples (selection-first-test--triples)))
      (selection-first-selection-undo)
      (should (eq 'a (selection-batch-snapshot-primary-id
                      (selection-first-current-snapshot))))
      (should (equal triples (selection-first-test--triples)))
      (selection-first-selection-redo)
      (should (eq 'c (selection-batch-snapshot-primary-id
                      (selection-first-current-snapshot))))
      (should (equal triples (selection-first-test--triples))))))

(ert-deftest selection-first-primary-rotation-singleton-is-semantic-noop ()
  (selection-first-test--with-buffer "abc"
    (selection-first-test--select 3 1)
    (let ((before (selection-first-current-snapshot)))
      (selection-first-primary-next)
      (selection-first-primary-previous)
      (should-not (selection-batch-active-p))
      (should (equal before (selection-first-current-snapshot)))
      (should-not selection-first--selection-history))))

(ert-deftest selection-first-primary-rotation-inactive-mark-is-exact-noop ()
  (selection-first-test--with-buffer "abc"
    (goto-char 2)
    (set-marker (mark-marker) nil)
    (setq mark-active nil
          selection-first--selection-history nil
          selection-first--selection-redo nil)
    (dolist (action (list #'selection-first-primary-next
                          #'selection-first-primary-previous
                          (lambda () (command-execute (key-binding (kbd "]"))))
                          (lambda () (command-execute (key-binding (kbd "["))))))
      (funcall action)
      (should (= 2 (point)))
      (should-not (mark t))
      (should-not mark-active)
      (should-not (selection-batch-active-p))
      (should-not selection-first--selection-history)
      (should-not selection-first--selection-redo))))

(ert-deftest selection-first-rotation-history-is-frontend-owned-only ()
  (selection-first-test--with-buffer "abcdef"
    (selection-first-install-ranges '((a 1 3) (b 4 6)) 'a)
    (selection-first-primary-next)
    (should selection-first--selection-history)
    (should-not (selection-batch--session-history selection-batch--session))
    (should-not (selection-batch--session-redo selection-batch--session))
    (selection-first-selection-undo)
    (should selection-first--selection-redo)
    (should-not (selection-batch--session-history selection-batch--session))
    (should-not (selection-batch--session-redo selection-batch--session))
    (selection-first-selection-redo)
    (should-not (selection-batch--session-history selection-batch--session))
    (should-not (selection-batch--session-redo selection-batch--session))))

(ert-deftest selection-first-invalid-history-limit-blocks-rotate-before-mutation ()
  (dolist (invalid '(bad -1))
    (selection-first-test--with-buffer "abcdef"
      (selection-first-install-ranges '((a 1 3) (b 4 6)) 'a)
      (let ((before (selection-first-test--selection-state))
            (selection-batch-history-limit invalid))
        (should-error (selection-first-primary-next) :type 'user-error)
        (should (equal before (selection-first-test--selection-state)))))))

(ert-deftest selection-first-invalid-history-limit-blocks-gather-before-promotion ()
  (dolist (invalid '(bad -1))
    (selection-first-test--with-buffer "aa aa"
      (selection-first-test--select 1 3)
      (let ((before (selection-first-test--selection-state))
            (selection-batch-history-limit invalid))
        (should-error (selection-first-gather-same-all) :type 'user-error)
        (should (equal before (selection-first-test--selection-state)))))))

(ert-deftest selection-first-invalid-history-limit-blocks-undo-before-mutation ()
  (dolist (invalid '(bad -1))
    (selection-first-test--with-buffer "abcdef"
      (selection-first-install-ranges '((a 1 3) (b 4 6)) 'a)
      (selection-first-primary-next)
      (let ((before (selection-first-test--selection-state))
            (selection-batch-history-limit invalid))
        (should-error (selection-first-selection-undo) :type 'user-error)
        (should (equal before (selection-first-test--selection-state)))))))

(ert-deftest selection-first-invalid-history-limit-blocks-redo-before-mutation ()
  (dolist (invalid '(bad -1))
    (selection-first-test--with-buffer "abcdef"
      (selection-first-install-ranges '((a 1 3) (b 4 6)) 'a)
      (selection-first-primary-next)
      (selection-first-selection-undo)
      (let ((before (selection-first-test--selection-state))
            (selection-batch-history-limit invalid))
        (should-error (selection-first-selection-redo) :type 'user-error)
        (should (equal before (selection-first-test--selection-state)))))))

(ert-deftest selection-first-primary-rotation-refresh-failure-compensates ()
  (selection-first-test--with-buffer "abcdefghij"
    (selection-first-install-ranges '((a 1 3) (b 4 6) (c 9 7)) 'a)
    (let ((before (selection-first-current-snapshot))
          (history (copy-sequence selection-first--selection-history))
          (calls 0)
          (refresh (symbol-function 'selection-batch--refresh-derived-view)))
      (cl-letf (((symbol-function 'selection-batch--refresh-derived-view)
                 (lambda (session)
                   (cl-incf calls)
                   (if (= calls 1) (error "injected refresh failure")
                     (funcall refresh session)))))
        (should-error (selection-first-primary-next) :type 'error))
      (should (= calls 2))
      (should (equal before (selection-first-current-snapshot)))
      (should (equal history selection-first--selection-history))
      (should (= 3 (point)))
      (should (= 1 (mark))))))

(ert-deftest selection-first-extend-and-reverse-preserve-main-and-direction ()
  (selection-first-test--with-buffer "abcdef"
    (selection-first-install-ranges '((a 2 3) (b 4 5)) 'b)
    (selection-first-forward-char-extend)
    (should (equal '((a 2 4) (b 4 6)) (selection-first-test--triples)))
    (should (eq 'b (selection-batch-snapshot-primary-id
                    (selection-first-current-snapshot))))
    (selection-first-reverse)
    (should (equal '((a 4 2) (b 6 4)) (selection-first-test--triples)))))

(ert-deftest selection-first-word-motion-uses-each-selection-cursor ()
  (selection-first-test--with-buffer "one two three"
    (selection-first-install-ranges '((a 1 1) (b 5 5)) 'a)
    (selection-first-forward-word)
    (should (equal '((a 1 4) (b 5 8)) (selection-first-test--triples)))
    (selection-first-backward-word)
    (should (equal '((a 4 1) (b 8 5)) (selection-first-test--triples)))))

(ert-deftest selection-first-line-motion-preserves-per-selection-goal-columns ()
  (selection-first-test--with-buffer "abcd\nxy\n12345\n"
    (selection-first-install-ranges '((a 2 2) (b 4 4)) 'a)
    (let ((last-command 'ignore))
      (selection-first-next-line))
    (should (equal '((a 7 7) (b 8 8)) (selection-first-test--triples)))
    (let ((last-command 'selection-first-next-line))
      (selection-first-next-line))
    (should (equal '((a 10 10) (b 12 12))
                   (selection-first-test--triples)))
    (let ((last-command 'selection-first-next-line))
      (selection-first-previous-line))
    (should (equal '((a 7 7) (b 8 8))
                   (selection-first-test--triples)))))

(ert-deftest selection-first-line-extend-retains-anchor-and-goal-column ()
  (selection-first-test--with-buffer "abc\nxyz\n"
    (selection-first-install-ranges '((a 1 3)) 'a)
    (let ((last-command 'ignore))
      (selection-first-next-line-extend))
    (should (equal '((0 1 7)) (selection-first-test--triples)))
    (let ((last-command 'selection-first-next-line-extend))
      (selection-first-previous-line-extend))
    (should (equal '((0 1 3)) (selection-first-test--triples)))))

(ert-deftest selection-first-line-motion-is-all-or-nothing-at-boundary ()
  (selection-first-test--with-buffer "a\nb"
    (selection-first-install-ranges '((a 1 1) (b 3 3)) 'a)
    (let ((before (selection-first-test--triples))
          (selection-first--vertical-run '(:sentinel old))
          (last-command 'ignore))
      (should-error (selection-first-previous-line) :type 'user-error)
      (should (equal before (selection-first-test--triples)))
      (should (equal '(:sentinel old) selection-first--vertical-run)))))

(ert-deftest selection-first-line-motion-uses-display-columns-without-insertion ()
  (selection-first-test--with-buffer "\t日x\nab\n\t日x"
    (let ((before (buffer-string)))
      (selection-first-install-ranges '((a 3 3)) 'a)
      (let ((last-command 'ignore))
        (selection-first-next-line))
      (should (equal '((0 7 7)) (selection-first-test--triples)))
      (let ((last-command 'selection-first-next-line))
        (selection-first-next-line))
      (should (equal '((0 10 10)) (selection-first-test--triples)))
      (should (equal before (buffer-string))))))

(ert-deftest selection-first-line-motion-resets-goal-after-other-command ()
  (selection-first-test--with-buffer "abcd\nx\nwxyz\n"
    (selection-first-install-ranges '((a 4 4)) 'a)
    (let ((last-command 'ignore))
      (selection-first-next-line))
    (should (equal '((0 7 7)) (selection-first-test--triples)))
    (let ((last-command 'ignore))
      (selection-first-next-line))
    (should (equal '((0 9 9)) (selection-first-test--triples)))))

(ert-deftest selection-first-line-motion-respects-narrowing-boundary ()
  (selection-first-test--with-buffer "a\nbc\ndef"
    (narrow-to-region 3 (point-max))
    (selection-first-install-ranges '((a 3 3)) 'a)
    (let ((before (selection-first-test--triples))
          (last-command 'ignore))
      (should-error (selection-first-previous-line) :type 'user-error)
      (should (equal before (selection-first-test--triples))))))

(ert-deftest selection-first-plural-line-extend-rejects-overlap-atomically ()
  (selection-first-test--with-buffer "ab\ncd"
    (selection-first-install-ranges '((a 1 1) (b 2 2)) 'a)
    (let ((before (selection-first-test--triples))
          (last-command 'ignore))
      (should-error (selection-first-next-line-extend) :type 'user-error)
      (should (equal before (selection-first-test--triples))))))

(ert-deftest selection-first-line-motion-rejects-coincident-clamped-carets ()
  (selection-first-test--with-buffer "abcdef\nx\nabcdef"
    (selection-first-install-ranges '((a 5 5) (b 6 6)) 'a)
    (let ((before (selection-first-test--triples))
          (selection-first--vertical-run '(:sentinel old))
          (last-command 'ignore))
      (should-error (selection-first-next-line) :type 'user-error)
      (should (equal before (selection-first-test--triples)))
      (should (equal '(:sentinel old) selection-first--vertical-run)))))

(ert-deftest selection-first-line-motion-rejects-stale-run-fingerprint ()
  (selection-first-test--with-buffer "abcd\nx\nwxyz\n"
    (selection-first-install-ranges '((a 4 4)) 'a)
    (let ((last-command 'ignore))
      (selection-first-next-line))
    (should selection-first--vertical-run)
    ;; Replace the singleton with the same canonical ID at a different cursor.
    (selection-first-install-ranges '((fresh 6 6)) 'fresh)
    (let ((last-command 'selection-first-next-line))
      (selection-first-next-line))
    (should (equal '((0 8 8)) (selection-first-test--triples)))))

(ert-deftest selection-first-mode-toggle-clears-vertical-run ()
  (selection-first-test--with-buffer "ab\ncd"
    (selection-first-install-ranges '((a 1 1)) 'a)
    (let ((last-command 'ignore))
      (selection-first-next-line))
    (should selection-first--vertical-run)
    (selection-first-mode -1)
    (should-not selection-first--vertical-run)
    (selection-first-mode 1)
    (should-not selection-first--vertical-run)))

(ert-deftest selection-first-planned-delete-keeps-normal-state-and-one-undo-unit ()
  (selection-first-test--with-buffer "aa bb aa"
    (selection-first-test--select 1 3)
    (selection-first-gather-same-all)
    (selection-first-delete)
    (should (equal " bb " (buffer-string)))
    (should (eq selection-first--state 'normal))
    (selection-first-undo)
    (should (equal "aa bb aa" (buffer-string)))
    (should-not (selection-batch-active-p))))

(ert-deftest selection-first-singleton-insert-targets-normalized-boundaries ()
  (dolist (case '((selection-first-insert nil 1)
                  (selection-first-append nil 3)
                  (selection-first-insert t 1)
                  (selection-first-append t 3)))
    (pcase-let ((`(,command ,reverse-p ,expected) case))
      (selection-first-test--with-buffer "abc"
        (selection-first-test--select 1 3)
        (when reverse-p
          (selection-first-reverse))
        (funcall command)
        (should (eq selection-first--state 'insert))
        (should-not mark-active)
        (should (= expected (point)))))))

(ert-deftest selection-first-scalar-insert-hands-off-to-native-command-loop ()
  (selection-first-test--with-buffer "abc"
    (selection-first-test--select 1 2)
    (selection-first-insert)
    (should (eq selection-first--state 'insert))
    (should-not mark-active)
    (should (= 1 (point)))
    (insert "日")
    (selection-first-exit-insert)
    (should (eq selection-first--state 'normal))
    (should (equal "日abc" (buffer-string)))
    (should (equal (list (list 0 2 2))
                   (selection-first-test--triples)))))

(ert-deftest selection-first-scalar-append-retains-native-command-loop ()
  (selection-first-test--with-buffer "abc"
    (selection-first-test--select 1 2)
    (selection-first-append)
    (should (eq selection-first--state 'insert))
    (should (= 2 (point)))
    (insert "Z")
    (selection-first-exit-insert)
    (should (equal "aZbc" (buffer-string)))))

(ert-deftest selection-first-singleton-collapse-finalizes-command-loop-typing ()
  (selection-first-test--with-buffer "abc"
    (setq-local undo-limit 37)
    (setq-local undo-strong-limit 41)
    (setq-local undo-outer-limit 43)
    (selection-first-test--select 1 2)
    (save-window-excursion
      (switch-to-buffer (current-buffer))
      (execute-kbd-macro (kbd "i x")))
    (should (eq selection-first--state 'insert))
    (should selection-first--typing-episode)
    (command-execute #'selection-first-collapse)
    (should (eq selection-first--state 'normal))
    (should-not selection-first--typing-episode)
    (should (equal '(37 41 43)
                   (list undo-limit undo-strong-limit undo-outer-limit)))
    (undo-boundary)
    (command-execute #'selection-first-test--insert-unrelated)
    (undo-boundary)
    (should (equal "xlaterabc" (buffer-string)))
    (selection-first-undo)
    (should (equal "xabc" (buffer-string)))
    (let ((last-command 'undo))
      (selection-first-undo))
    (should (equal "abc" (buffer-string)))))

(ert-deftest selection-first-public-typing-exits-enforce-state-invariant ()
  (dolist (case '((singleton exit-insert normal nil)
                  (plural exit-batch-insert normal t)
                  (singleton collapse normal nil)
                  (plural collapse normal nil)
                  (singleton native-once normal nil)
                  (plural native-once normal nil)
                  (singleton undo normal nil)
                  (plural undo normal nil)
                  (singleton mode-disable nil nil)
                  (plural mode-disable nil nil)))
    (pcase-let ((`(,kind ,exit ,expected-state ,retain-session) case))
      (selection-first-test--with-buffer "abc"
        (setq-local undo-limit 37)
        (if (eq kind 'singleton)
            (progn
              (selection-first-test--select 1 2)
              (selection-first-insert)
              (insert "x"))
          (selection-first-install-ranges '((a 1 1) (b 3 3)) 'a)
          (selection-first-insert)
          (selection-first-batch-insert-string "x"))
        (should selection-first--typing-episode)
        (pcase exit
          ('exit-insert (selection-first-exit-insert))
          ('exit-batch-insert (selection-first-exit-batch-insert))
          ('collapse (selection-first-collapse))
          ('native-once (selection-first-native-once #'ignore))
          ('undo (selection-first-undo))
          ('mode-disable (selection-first-mode -1)))
        (should (eq selection-first--state expected-state))
        (should-not selection-first--typing-episode)
        (should (= undo-limit 37))
        (should (eq (selection-first--own-session-p) retain-session))))))

(ert-deftest selection-first-plural-insert-targets-normalized-boundaries ()
  (dolist (case '((selection-first-insert nil ((a 1 1) (b 4 4)))
                  (selection-first-append nil ((a 3 3) (b 6 6)))
                  (selection-first-insert t ((a 1 1) (b 4 4)))
                  (selection-first-append t ((a 3 3) (b 6 6)))))
    (pcase-let ((`(,command ,reverse-p ,expected) case))
      (selection-first-test--with-buffer "aa aa"
        (selection-first-install-ranges '((a 1 3) (b 4 6)) 'a)
        (when reverse-p
          (selection-first-reverse))
        (funcall command)
        (should (eq selection-first--state 'batch-insert))
        (should (equal expected (selection-first-test--triples)))
        (should (= 2 (selection-batch-count)))))))

(ert-deftest selection-first-plural-insert-uses-spatial-semantics-for-mixed-directions ()
  (dolist (case '((selection-first-insert ((forward 1 1) (reverse 4 4)))
                  (selection-first-append ((forward 3 3) (reverse 6 6)))))
    (pcase-let ((`(,command ,expected) case))
      (selection-first-test--with-buffer "aa aa"
        (selection-first-install-ranges
         '((forward 1 3) (reverse 6 4)) 'reverse)
        (funcall command)
        (should (eq selection-first--state 'batch-insert))
        (should (equal expected (selection-first-test--triples)))
        (should (eq 'reverse
                    (selection-batch-snapshot-primary-id
                     (selection-first-current-snapshot))))))))

(ert-deftest selection-first-insert-and-append-preserve-empty-carets ()
  (dolist (command '(selection-first-insert selection-first-append))
    (selection-first-test--with-buffer "abc"
      (selection-first-install-ranges '((left 1 1) (right 4 4)) 'right)
      (funcall command)
      (should (eq selection-first--state 'batch-insert))
      (should (equal '((left 1 1) (right 4 4))
                     (selection-first-test--triples)))
      (should (eq 'right
                  (selection-batch-snapshot-primary-id
                   (selection-first-current-snapshot)))))))

(ert-deftest selection-first-batch-insert-literal-multichar-unicode-and-advance ()
  (selection-first-test--with-buffer "ab cd"
    (selection-first-install-ranges '((a 1 1) (b 4 4)) 'a)
    (selection-first-insert)
    (selection-first-batch-insert-string "日🙂")
    (should (equal "日🙂ab 日🙂cd" (buffer-string)))
    (should (equal '((a 3 3) (b 8 8)) (selection-first-test--triples)))))

(ert-deftest selection-first-batch-insert-command-loop-printable-newline-and-exit ()
  (selection-first-test--with-buffer "a\nb\n"
    (selection-first-install-ranges '((a 1 1) (b 3 3)) 'a)
    (save-window-excursion
      (switch-to-buffer (current-buffer))
      (execute-kbd-macro (kbd "i X RET Y <escape>")))
    (should (equal "X\nYa\nX\nYb\n" (buffer-string)))
    (should (eq selection-first--state 'normal))
    (should (= 2 (selection-batch-count)))))

(ert-deftest selection-first-duplicate-lines-then-insert-selection-indices ()
  (selection-first-test--with-buffer "a\nb\nc\n"
    (selection-first-test--select 1 2)
    (save-window-excursion
      (switch-to-buffer (current-buffer))
      (execute-kbd-macro (kbd "M-2 C i C-r # . SPC <escape>")))
    (should (equal "1. a\n2. b\n3. c\n" (buffer-string)))
    (should (equal '[(register selection-index) (string ".") (string " ")]
                   (selection-batch-recipe-arguments
                    selection-first--last-repeat-recipe)))
    (selection-first-install-ranges '((left 1 1) (right 6 6)) 'right)
    (selection-first-repeat)
    (should (equal "1. 1. a\n2. 2. b\n3. c\n" (buffer-string)))
    (selection-first-undo)
    (should (equal "1. a\n2. b\n3. c\n" (buffer-string)))
    (let ((last-command 'undo)) (selection-first-undo))
    (should (equal "a\nb\nc\n" (buffer-string)))))

(ert-deftest selection-first-batch-insert-numeric-sequence-register ()
  (selection-first-test--with-buffer "@@@@@ @@@@@ @@@@@ @@@@@"
    (selection-first-install-ranges
     '((a 1 6) (b 7 12) (c 13 18) (d 19 24)) 'c)
    (save-window-excursion
      (switch-to-buffer (current-buffer))
      (execute-kbd-macro (kbd "c C-r n 10000 RET <escape>")))
    (should (equal "10000 10001 10002 10003" (buffer-string)))
    (should
     (equal '[(register selection-sequence 10000 1 nil)]
            (selection-batch-recipe-arguments
             selection-first--last-repeat-recipe)))
    (selection-first-install-ranges '((left 13 18) (right 19 24)) 'right)
    (selection-first-repeat)
    (should (equal "10000 10001 10000 10001" (buffer-string)))
    (selection-first-undo)
    (should (equal "10000 10001 10002 10003" (buffer-string)))))

(ert-deftest selection-first-numeric-sequence-spec-is-data-only-and-bounded ()
  (should (equal '(10000 1 nil)
                 (selection-first--parse-numeric-sequence-spec "10000")))
  (should (equal '(-3 2 4)
                 (selection-first--parse-numeric-sequence-spec "-3:2:4")))
  (dolist (spec '("" "1:0" "1:2:0" "1:2:1025" "1:2:3:4"
                  "1e3" "(+ 1 2)" "1:%s"))
    (should-error (selection-first--parse-numeric-sequence-spec spec)
                  :type 'user-error)))

(ert-deftest selection-first-numeric-sequence-prompt-failure-retains-batch-owner ()
  (selection-first-test--with-buffer "aa bb"
    (selection-first-install-ranges '((a 1 3) (b 4 6)) 'a)
    (selection-first-change)
    (cl-letf (((symbol-function 'selection-first--read-string)
               (lambda (&rest _) (signal 'quit nil))))
      (should
       (eq 'quit
           (condition-case nil
               (selection-first--read-batch-string "Numeric sequence: ")
             (quit 'quit)))))
    (should (eq selection-first--state 'batch-insert))
    (should selection-first--batch-insert-active)
    (should (selection-first--own-session-p))
    (should-error (selection-first-batch-insert-register ?n "1:0")
                  :type 'user-error)
    (selection-first-batch-insert-string "X")
    (selection-first-exit-batch-insert)
    (should (equal "X X" (buffer-string)))))

(ert-deftest selection-first-project-following-lines-materializes-display-columns ()
  (selection-first-test--with-buffer "abc\nx\nz\n"
    (selection-first-install-ranges '((source 2 3)) 'source)
    (save-window-excursion
      (switch-to-buffer (current-buffer))
      (execute-kbd-macro (kbd "M-2 C-M-c")))
    (should (equal "abc\nx \nz \n" (buffer-string)))
    (should (equal '((2 3) (6 7) (9 10))
                   (mapcar #'cdr (selection-first-test--triples))))
    (let* ((snapshot (selection-first-current-snapshot))
           (selections (selection-batch-snapshot-selections snapshot)))
      (should (equal (selection-batch-snapshot-primary-id snapshot)
                     (selection-batch-snapshot-selection-id
                      (aref selections 2)))))
    (should (eq 'project-lines
                (selection-batch-recipe-operator
                 selection-first--last-repeat-recipe)))
    (selection-first-undo)
    (should (equal "abc\nx\nz\n" (buffer-string)))))

(ert-deftest selection-first-project-lines-repeat-replans-direction-and-count ()
  (selection-first-test--with-buffer "abc\nx\nz\n"
    (selection-first-install-ranges '((source 2 3)) 'source)
    (selection-first-project-following-lines 1)
    (selection-first-install-ranges '((source 3 4)) 'source)
    (selection-first-repeat)
    (should (equal "abc\nx  \nz\n" (buffer-string)))
    (should (equal '(following 1 0)
                   (selection-batch-recipe-arguments
                    selection-first--last-repeat-recipe)))
    (selection-first-undo)
    (should (equal "abc\nx \nz\n" (buffer-string)))))

(ert-deftest selection-first-project-lines-shared-target-pads-once ()
  (selection-first-test--with-buffer "abcd\nx\n"
    (selection-first-install-ranges '((left 2 3) (right 4 5)) 'right)
    (selection-first-project-following-lines 1)
    (should (equal "abcd\nx   \n" (buffer-string)))
    (should (equal '((2 3) (7 8) (4 5) (9 10))
                   (mapcar #'cdr (selection-first-test--triples))))))

(ert-deftest selection-first-transaction-map-chains-canonical-commands ()
  (selection-first-test--with-buffer "a b"
    (selection-first-install-ranges '((a 1 2) (b 3 4)) 'b)
    (save-window-excursion
      (switch-to-buffer (current-buffer))
      (execute-kbd-macro (kbd "M-k . RET R |")))
    (should (equal "| |" (buffer-string)))
    (should (= 2 (selection-batch-count)))
    (should (eq #'selection-first-paste
                (lookup-key selection-batch--transaction-map (kbd "y"))))))

(ert-deftest selection-first-open-line-count-command-loop-repeat-and-undo ()
  (selection-first-test--with-buffer "x\n"
    (selection-first-install-ranges '((source 1 2)) 'source)
    (save-window-excursion
      (switch-to-buffer (current-buffer))
      (execute-kbd-macro (kbd "M-3 O")))
    (should (equal "\n\n\nx\n" (buffer-string)))
    (should (equal '(3)
                   (selection-batch-recipe-arguments
                    selection-first--last-repeat-recipe)))
    (selection-first-undo)
    (should (equal "x\n" (buffer-string)))
    (selection-first-install-ranges '((source 1 2)) 'source)
    (selection-first-repeat)
    (should (equal "\n\n\nx\n" (buffer-string)))))

(ert-deftest selection-first-project-lines-offset-command-loop-and-left-boundary ()
  (selection-first-test--with-buffer "abc\nx\nx\n"
    (selection-first-install-ranges '((source 3 4)) 'source)
    (save-window-excursion
      (switch-to-buffer (current-buffer))
      (execute-kbd-macro (kbd "M-2 C-M-n - 1 RET")))
    (should (equal "abc\nx \nx\n" (buffer-string)))
    (should (equal '((3 4) (6 7) (8 9))
                   (mapcar #'cdr (selection-first-test--triples))))
    (should (equal '(following 2 -1)
                   (selection-batch-recipe-arguments
                    selection-first--last-repeat-recipe))))
  (selection-first-test--with-buffer "a\nx\n"
    (selection-first-install-ranges '((source 1 2)) 'source)
    (let ((before (selection-first-test--selection-state)))
      (should-error (selection-first-project-following-lines-offset 1 -1)
                    :type 'user-error)
      (should (equal "a\nx\n" (buffer-string)))
      (should (equal before (selection-first-test--selection-state))))))

(ert-deftest selection-first-project-lines-supports-logical-line-stride ()
  (selection-first-test--with-buffer "a\nb\nc\nd\ne\nf\ng\nh\ni\nj\n"
    (selection-first-install-ranges '((source 1 2)) 'source)
    (save-window-excursion
      (switch-to-buffer (current-buffer))
      (execute-kbd-macro (kbd "M-3 C-M-n 0 : 3 RET")))
    (should
     (equal '((1 2) (7 8) (13 14) (19 20))
            (mapcar #'cdr (selection-first-test--triples))))
    (should (equal '(following 3 0 3)
                   (selection-batch-recipe-arguments
                    selection-first--last-repeat-recipe)))
    (selection-first-install-ranges '((source 19 20)) 'source)
    (selection-first-project-preceding-lines-offset 3 0 3)
    (should
     (equal '((19 20) (13 14) (7 8) (1 2))
            (mapcar #'cdr (selection-first-test--triples))))
    (selection-first-install-ranges '((source 19 20)) 'source)
    (selection-first-repeat)
    (should
     (equal '((19 20) (13 14) (7 8) (1 2))
            (mapcar #'cdr (selection-first-test--triples))))))

(ert-deftest selection-first-projection-stride-spec-is-data-only ()
  (should (equal '(0 1) (selection-first--parse-projection-step-spec "0")))
  (should (equal '(-2 5) (selection-first--parse-projection-step-spec "-2:5")))
  (dolist (spec '("" "1:0" "1:-2" "1:2:3" "1e2" "(+ 1 2)"))
    (should-error (selection-first--parse-projection-step-spec spec)
                  :type 'user-error)))

(ert-deftest selection-first-prompted-projection-hands-off-to-batch-insert-map ()
  (selection-first-test--with-buffer "a\nb\n"
    (save-window-excursion
      (switch-to-buffer (current-buffer))
      (execute-kbd-macro
       (kbd "g ^ a $ RET M-1 C-M-n 0 : 1 RET E a SPC x M-RET g x RET")))
    (should (equal "a x\nb x\n" (buffer-string)))
    (should (eq selection-first--state 'normal))))

(ert-deftest selection-first-project-preceding-lines-preserves-reverse-direction ()
  (selection-first-test--with-buffer "x\ny\nabc\n"
    (selection-first-install-ranges '((source 8 7)) 'source)
    (selection-first-project-preceding-lines 2)
    (should (equal "x  \ny  \nabc\n" (buffer-string)))
    (should (equal '((12 11) (8 7) (4 3))
                   (mapcar #'cdr (selection-first-test--triples))))))

(ert-deftest selection-first-project-lines-invalid-and-read-only-are-atomic ()
  (dolist (case '((empty ((source 2 2)))
                  (multiline ((source 1 5)))))
    (selection-first-test--with-buffer "abc\nx\n"
      (selection-first-install-ranges (cadr case) 'source)
      (let ((before (selection-first-test--selection-state)))
        (should-error (selection-first-project-following-lines 1)
                      :type 'user-error)
        (should (equal "abc\nx\n" (buffer-string)))
        (should (equal before (selection-first-test--selection-state))))))
  (selection-first-test--with-buffer "abc\nx\n"
    (selection-first-install-ranges '((source 2 3)) 'source)
    (setq buffer-read-only t)
    (let ((before (selection-first-test--selection-state)))
      (should-error (selection-first-project-following-lines 1)
                    :type 'user-error)
      (should (equal "abc\nx\n" (buffer-string)))
      (should (equal before (selection-first-test--selection-state))))))

(ert-deftest selection-first-project-lines-no-padding-is-read-only-safe ()
  (selection-first-test--with-buffer "abc\nxyz\nabc\nxyz\n"
    (selection-first-install-ranges '((first 2 3) (second 10 11)) 'second)
    (setq buffer-read-only t)
    (selection-first-project-following-lines 1)
    (should (equal "abc\nxyz\nabc\nxyz\n" (buffer-string)))
    (should (equal '((2 3) (6 7) (10 11) (14 15))
                   (mapcar #'cdr (selection-first-test--triples))))))

(ert-deftest selection-first-project-lines-rejects-tab-interior-atomically ()
  (selection-first-test--with-buffer "ab\n\tX\n"
    (setq-local tab-width 8)
    (selection-first-install-ranges '((source 2 3)) 'source)
    (let ((before (selection-first-test--selection-state)))
      (should-error (selection-first-project-following-lines 1)
                    :type 'user-error)
      (should (equal "ab\n\tX\n" (buffer-string)))
      (should (equal before (selection-first-test--selection-state))))))

(ert-deftest selection-first-project-lines-wide-glyph-boundaries ()
  (selection-first-test--with-buffer "ab\n猫X\n"
    (selection-first-install-ranges '((source 2 3)) 'source)
    (let ((before (selection-first-test--selection-state)))
      (should-error (selection-first-project-following-lines 1)
                    :type 'user-error)
      (should (equal "ab\n猫X\n" (buffer-string)))
      (should (equal before (selection-first-test--selection-state)))))
  (selection-first-test--with-buffer "abc\n猫XY\n"
    (selection-first-install-ranges '((source 3 4)) 'source)
    (selection-first-project-following-lines 1)
    (should (equal '((3 4) (6 7))
                   (mapcar #'cdr (selection-first-test--triples))))))

(ert-deftest selection-first-project-lines-omits-eof-and-rejects-overlap ()
  (selection-first-test--with-buffer "a\nb"
    (selection-first-test--select 3 4)
    (let ((before (selection-first-test--selection-state)))
      (selection-first-project-following-lines 1)
      (should (equal before (selection-first-test--selection-state)))))
  (selection-first-test--with-buffer "a\na"
    (selection-first-install-ranges '((first 1 2) (second 3 4)) 'second)
    (let ((before (selection-first-test--selection-state)))
      (should-error (selection-first-project-following-lines 1)
                    :type 'user-error)
      (should (equal before (selection-first-test--selection-state))))))

(ert-deftest selection-first-batch-insert-special-and-typed-registers ()
  (selection-first-test--with-buffer "aa bb"
    (selection-first-install-ranges '((a 1 3) (b 4 6)) 'b)
    (save-window-excursion
      (switch-to-buffer (current-buffer))
      (execute-kbd-macro (kbd "i C-r . : <escape>")))
    (should (equal "aa:aa bb:bb" (buffer-string)))
    ;; Selection contents are semantic: repeat resolves the current set rather
    ;; than retaining source positions or stale strings.
    (selection-first-install-ranges '((a 1 3) (b 7 9)) 'b)
    (selection-first-repeat)
    (should (equal "aa:aa:aa bb:bb:bb" (buffer-string))))
  (selection-first-test--with-buffer "a b"
    (selection-first-install-ranges '((a 1 1) (b 3 3)) 'a)
    (setq selection-batch-register
          (selection-batch-text-vector-create
           :values ["X" "YZ"] :primary-index 1 :metadata '(:test typed)))
    (save-window-excursion
      (switch-to-buffer (current-buffer))
      (execute-kbd-macro (kbd "i C-r \" <escape>")))
    (should (equal "Xa YZb" (buffer-string)))
    (should (selection-batch-text-vector-p
             (cadr (aref (selection-batch-recipe-arguments
                          selection-first--last-repeat-recipe)
                         0))))))

(ert-deftest selection-first-batch-register-insert-cardinality-failure-is-atomic ()
  (selection-first-test--with-buffer "a b"
    (selection-first-install-ranges '((a 1 1) (b 3 3)) 'a)
    (setq selection-batch-register
          (selection-batch-text-vector-create
           :values ["1" "2" "3"] :primary-index 0 :metadata nil))
    (selection-first-insert)
    (let ((before (selection-first-test--selection-state))
          (episode selection-first--typing-episode)
          (undo buffer-undo-list))
      (should-error (selection-first-batch-insert-register ?\")
                    :type 'user-error)
      (should (equal "a b" (buffer-string)))
      (should (equal before (selection-first-test--selection-state)))
      (should (eq episode selection-first--typing-episode))
      (should-not (selection-first--typing-episode-intents episode))
      (should (eq undo buffer-undo-list)))))

(ert-deftest selection-first-batch-register-postcommit-callback-is-atomic ()
  (selection-first-test--with-buffer "a b"
    (selection-first-install-ranges '((a 1 1) (b 3 3)) 'a)
    (selection-first-insert)
    (setq selection-first--selection-history '(:sentinel))
    (let ((before-triples (selection-first-test--triples))
          (before-primary (selection-batch-snapshot-primary-id
                           (selection-first-current-snapshot)))
          (before-history (copy-tree selection-first--selection-history))
          (before-redo (copy-tree selection-first--selection-redo))
          (episode selection-first--typing-episode)
          (undo buffer-undo-list)
          (calls 0))
      (cl-letf (((symbol-function 'selection-first--clear-selection-history)
                 (lambda ()
                   (cl-incf calls)
                   (error "injected postcommit callback failure"))))
        (should-error (selection-first-batch-insert-register ?#)
                      :type 'error))
      (should (= calls 1))
      (should (equal "a b" (buffer-string)))
      (should (equal before-triples (selection-first-test--triples)))
      (should (equal before-primary
                     (selection-batch-snapshot-primary-id
                      (selection-first-current-snapshot))))
      (should (equal before-history selection-first--selection-history))
      (should (equal before-redo selection-first--selection-redo))
      (should (eq episode selection-first--typing-episode))
      (should-not (selection-first--typing-episode-intents episode))
      (should (eq selection-first--state 'batch-insert))
      (should (eq undo buffer-undo-list)))))

(ert-deftest selection-first-org-indent-batch-command-loop-is-supported ()
  (selection-first-test--with-org-indent-buffer "* A\nbody\n* B\nbody\n"
    (selection-first-install-ranges '((a 5 5) (b 14 14)) 'a)
    (save-window-excursion
      (switch-to-buffer (current-buffer))
      (execute-kbd-macro (kbd "i X <escape>")))
    (should (equal "* A\nXbody\n* B\nXbody\n" (buffer-string)))
    (should (eq selection-first--state 'normal))
    (should (= 2 (selection-batch-count)))))

(ert-deftest selection-first-org-indent-properties-refresh-after-rollback ()
  (selection-first-test--with-org-indent-buffer "* A\nbody\n* B\nbody\n"
    (org-indent-refresh-maybe (point-min) (point-max) 0)
    (let ((before-text (buffer-string))
          (before-properties (selection-first-test--org-indent-signature))
          (original selection-batch--plan-primitive-edit-function)
          (original-rollback
           (symbol-function 'selection-batch-org--rollback-refresh))
          (calls 0)
          properties-differed
          rollback-called)
      (selection-first-install-ranges '((a 1 1) (b 10 10)) 'a)
      (selection-first-insert)
      (let ((selection-batch--plan-primitive-edit-function
             (lambda (edit)
               (cl-incf calls)
               (if (= calls 2)
                   (progn
                     (setq properties-differed
                           (not (equal before-properties
                                       (selection-first-test--org-indent-signature))))
                     (error "injected second primitive failure"))
                 (funcall original edit)))))
        (cl-letf (((symbol-function 'selection-batch-org--rollback-refresh)
                   (lambda ()
                     (setq rollback-called t)
                     (funcall original-rollback))))
          (should-error (selection-first-batch-insert-string "*")
                        :type 'error)))
      (should (= calls 2))
      (should properties-differed)
      (should rollback-called)
      (should (equal before-text (buffer-string)))
      (should (equal before-properties
                     (selection-first-test--org-indent-signature))))))

(ert-deftest selection-first-org-indent-rollback-refresh-widens-and-recomputes ()
  (selection-first-test--with-org-indent-buffer "* A\nbody\n* B\nbody\n"
    (org-indent-refresh-maybe (point-min) (point-max) 0)
    (let ((expected (selection-first-test--org-indent-signature)))
      (with-silent-modifications
        (put-text-property 14 15 'line-prefix "STALE")
        (put-text-property 14 15 'wrap-prefix "STALE"))
      (narrow-to-region 1 10)
      (selection-batch-org--rollback-refresh)
      (should (= (point-min) 1))
      (should (= (point-max) 10))
      (save-restriction
        (widen)
        (should (equal expected
                       (selection-first-test--org-indent-signature)))))))

(ert-deftest selection-first-org-indent-adapter-rejects-changed-inner-chain ()
  (selection-first-test--with-org-indent-buffer "* A\nbody\n* B\nbody\n"
    (selection-first-install-ranges '((a 5 5) (b 14 14)) 'a)
    (selection-first-insert)
    (let ((selection-batch-org--raw-refresh-function #'ignore)
          (before (buffer-string)))
      (should-error (selection-first-batch-insert-string "X") :type 'error)
      (should (equal before (buffer-string))))))

(ert-deftest selection-first-org-indent-adapter-rejects-suppressing-outer-advice ()
  (selection-first-test--with-org-indent-buffer "* A\nbody\n* B\nbody\n"
    (selection-first-install-ranges '((a 5 5) (b 14 14)) 'a)
    (selection-first-insert)
    (let ((before (buffer-string))
          (selection-first-test--org-outer-advice-calls 0))
      (advice-add 'org-indent-refresh-maybe :around
                  #'selection-first-test--org-suppressing-outer-advice)
      (unwind-protect
          (progn
            (should-error (selection-first-batch-insert-string "X")
                          :type 'error)
            (should (equal before (buffer-string)))
            ;; Validation runs before the first primitive, so suppression is
            ;; detected without invoking the foreign advice at all.
            (should (= 0 selection-first-test--org-outer-advice-calls)))
        (advice-remove 'org-indent-refresh-maybe
                       #'selection-first-test--org-suppressing-outer-advice)))))

(ert-deftest selection-first-org-indent-adapter-unloads-cleanly ()
  (unwind-protect
      (progn
        (should (advice-member-p #'selection-batch-org--refresh-around
                                 'org-indent-refresh-maybe))
        (unload-feature 'selection-batch-org t)
        (should-not (advice-member-p #'selection-batch-org--refresh-around
                                     'org-indent-refresh-maybe)))
    (require 'selection-batch-org))
  (should (advice-member-p #'selection-batch-org--refresh-around
                           'org-indent-refresh-maybe)))

(ert-deftest selection-first-org-indent-unload-is-atomic-during-apply ()
  (require 'org-indent)
  (selection-batch-org--install)
  (let ((hook-before (copy-sequence after-load-functions))
        (registry-before (copy-sequence selection-batch--property-adapters))
        (adapter-before selection-batch-org--adapter)
        (raw-before selection-batch-org--raw-refresh-function)
        (reason-before selection-batch-org--disabled-reason))
    (let ((selection-batch--plan-application-active t))
      (should-error (selection-batch-org-unload-function) :type 'error))
    (should (equal hook-before after-load-functions))
    (should (equal registry-before selection-batch--property-adapters))
    (should (eq adapter-before selection-batch-org--adapter))
    (should (eq raw-before selection-batch-org--raw-refresh-function))
    (should (equal reason-before selection-batch-org--disabled-reason))
    (should (advice-member-p #'selection-batch-org--refresh-around
                             'org-indent-refresh-maybe))))

(ert-deftest selection-first-org-indent-deferred-install-retries-cleanly ()
  (let ((installed selection-batch-org--adapter))
    (unwind-protect
        (progn
          (advice-remove 'org-indent-refresh-maybe
                         #'selection-batch-org--refresh-around)
          (selection-batch--unregister-property-adapter installed)
          (setq selection-batch-org--adapter nil
                selection-batch-org--raw-refresh-function nil)
          (add-hook 'after-load-functions #'selection-batch-org--after-load)
          (let ((selection-batch--plan-application-active t))
            (should-error (selection-batch-org--after-load) :type 'error))
          (should (memq #'selection-batch-org--after-load after-load-functions))
          (should-not selection-batch-org--adapter)
          (should-not selection-batch-org--raw-refresh-function)
          (should-not (advice-member-p #'selection-batch-org--refresh-around
                                       'org-indent-refresh-maybe))
          (selection-batch-org--after-load)
          (should selection-batch-org--adapter)
          (should (memq selection-batch-org--adapter
                        selection-batch--property-adapters))
          (should (advice-member-p #'selection-batch-org--refresh-around
                                   'org-indent-refresh-maybe))
          (should-not (memq #'selection-batch-org--after-load
                            after-load-functions)))
      (unless selection-batch-org--adapter
        (selection-batch-org--install)))))

(defun selection-first-test--org-adapter-state ()
  "Capture every mutable part of the Org adapter lifecycle."
  (list (copy-sequence after-load-functions)
        (copy-sequence selection-batch--property-adapters)
        (symbol-function 'org-indent-refresh-maybe)
        selection-batch-org--adapter
        selection-batch-org--raw-refresh-function
        selection-batch-org--disabled-reason))

(ert-deftest selection-first-org-indent-install-rolls-back-late-registration-error ()
  (let ((installed selection-batch-org--adapter))
    (unwind-protect
        (progn
          (advice-remove 'org-indent-refresh-maybe
                         #'selection-batch-org--refresh-around)
          (selection-batch--unregister-property-adapter installed)
          (setq selection-batch-org--adapter nil
                selection-batch-org--raw-refresh-function nil)
          (add-hook 'after-load-functions #'selection-batch-org--after-load)
          (let ((before (selection-first-test--org-adapter-state))
                (register (symbol-function
                           'selection-batch--register-property-adapter)))
            (cl-letf (((symbol-function 'selection-batch--register-property-adapter)
                       (lambda (&rest arguments)
                         (apply register arguments)
                         (error "late registration failure"))))
              (should-error (selection-batch-org--after-load) :type 'error))
            (should (equal before (selection-first-test--org-adapter-state))))
          (selection-batch-org--after-load)
          (should (memq selection-batch-org--adapter
                        selection-batch--property-adapters))
          (should (advice-member-p #'selection-batch-org--refresh-around
                                   'org-indent-refresh-maybe)))
      (unless selection-batch-org--adapter
        (selection-batch-org--install)))))

(ert-deftest selection-first-org-indent-install-rolls-back-late-advice-error ()
  (let ((installed selection-batch-org--adapter))
    (unwind-protect
        (progn
          (advice-remove 'org-indent-refresh-maybe
                         #'selection-batch-org--refresh-around)
          (selection-batch--unregister-property-adapter installed)
          (setq selection-batch-org--adapter nil
                selection-batch-org--raw-refresh-function nil)
          (add-hook 'after-load-functions #'selection-batch-org--after-load)
          (let ((before (selection-first-test--org-adapter-state))
                (add (symbol-function 'advice-add)))
            (cl-letf (((symbol-function 'advice-add)
                       (lambda (&rest arguments)
                         (apply add arguments)
                         (error "late advice failure"))))
              (should-error (selection-batch-org--after-load) :type 'error))
            (should (equal before (selection-first-test--org-adapter-state))))
          (selection-batch-org--after-load)
          (should (memq selection-batch-org--adapter
                        selection-batch--property-adapters))
          (should (advice-member-p #'selection-batch-org--refresh-around
                                   'org-indent-refresh-maybe)))
      (unless selection-batch-org--adapter
        (selection-batch-org--install)))))

(ert-deftest selection-first-org-indent-unload-rolls-back-late-unregister-error ()
  (selection-batch-org--install)
  (let ((before (selection-first-test--org-adapter-state))
        (unregister (symbol-function
                     'selection-batch--unregister-property-adapter)))
    (cl-letf (((symbol-function 'selection-batch--unregister-property-adapter)
               (lambda (adapter)
                 (funcall unregister adapter)
                 (error "late unregister failure"))))
      (should-error (selection-batch-org-unload-function) :type 'error))
    (should (equal before (selection-first-test--org-adapter-state)))
    (selection-batch-org--validate selection-batch-org--adapter)))

(ert-deftest selection-first-batch-insert-command-loop-rejects-unsupported-keys ()
  (dolist (keys '("C-k" "TAB" "C-/" "C-x u" "C-c z"))
    (selection-first-test--with-buffer "abc def"
      (selection-first-install-ranges '((a 1 1) (b 5 5)) 'a)
      (selection-first-insert)
      (local-set-key (kbd "C-c z") #'selection-first-test--unowned-command)
      (let ((before (selection-first-current-snapshot))
            (selection-first-test--unowned-command-calls 0))
        (save-window-excursion
          (switch-to-buffer (current-buffer))
          (should-error (execute-kbd-macro (kbd keys)) :type 'user-error))
        (should (equal "abc def" (buffer-string)))
        (should (equal before (selection-first-current-snapshot)))
        (should (eq selection-first--state 'batch-insert))
        (should (= 0 selection-first-test--unowned-command-calls))))))

(ert-deftest selection-first-batch-insert-backward-and-forward-delete ()
  (selection-first-test--with-buffer "abc def"
    (selection-first-install-ranges '((a 2 2) (b 6 6)) 'a)
    (selection-first-insert)
    (selection-first-batch-delete-backward)
    (should (equal "bc ef" (buffer-string)))
    (should (equal '((a 1 1) (b 4 4)) (selection-first-test--triples)))
    (selection-first-batch-delete-forward)
    (should (equal "c f" (buffer-string)))
    (should (equal '((a 1 1) (b 3 3)) (selection-first-test--triples)))))

(ert-deftest selection-first-batch-delete-boundary-and-read-only-are-atomic ()
  (selection-first-test--with-buffer "abc"
    (selection-first-install-ranges '((a 1 1) (b 3 3)) 'a)
    (selection-first-insert)
    (let ((before (selection-first-current-snapshot)))
      (should-error (selection-first-batch-delete-backward) :type 'user-error)
      (should (equal "abc" (buffer-string)))
      (should (equal before (selection-first-current-snapshot)))))
  (selection-first-test--with-buffer "abcd"
    (put-text-property 2 3 'read-only t)
    (selection-first-install-ranges '((a 1 1) (b 2 2)) 'a)
    (selection-first-insert)
    (let ((before (selection-first-current-snapshot)))
      (should-error (selection-first-batch-delete-forward) :type 'user-error)
      (should (equal "abcd" (buffer-string)))
      (should (equal before (selection-first-current-snapshot))))))

(ert-deftest selection-first-batch-delete-backward-rejects-adjacent-caret-collapse ()
  (selection-first-test--with-buffer "abcd"
    (selection-first-install-ranges '((a 2 2) (b 3 3)) 'a)
    (selection-first-insert)
    (let ((before (selection-first-current-snapshot)))
      (should-error (selection-first-batch-delete-backward) :type 'user-error)
      (should (equal "abcd" (buffer-string)))
      (should (equal before (selection-first-current-snapshot)))
      (selection-first-batch-insert-string "X")
      (should (equal "aXbXcd" (buffer-string))))))

(ert-deftest selection-first-batch-delete-forward-rejects-adjacent-caret-collapse ()
  (selection-first-test--with-buffer "abcd"
    (selection-first-install-ranges '((a 2 2) (b 3 3)) 'a)
    (selection-first-insert)
    (let ((before (selection-first-current-snapshot)))
      (should-error (selection-first-batch-delete-forward) :type 'user-error)
      (should (equal "abcd" (buffer-string)))
      (should (equal before (selection-first-current-snapshot)))
      (selection-first-batch-insert-string "X")
      (should (equal "aXbXcd" (buffer-string))))))

(ert-deftest selection-first-batch-entry-rejects-same-normalized-boundaries ()
  (dolist (case '((selection-first-insert ((range 1 3) (caret 1 1)))
                  (selection-first-append ((range 1 3) (caret 3 3)))))
    (pcase-let ((`(,command ,ranges) case))
      (selection-first-test--with-buffer "abc"
        (selection-first-install-ranges ranges (caar ranges))
        (let ((before (selection-first-current-snapshot)))
          (should-error (funcall command) :type 'user-error)
          (should (eq selection-first--state 'normal))
          (should (equal before (selection-first-current-snapshot)))
          (should (equal "abc" (buffer-string))))))))

(ert-deftest selection-first-batch-intent-rejects-external-edit-away-from-carets ()
  (selection-first-test--with-buffer "abc def"
    (selection-first-install-ranges '((a 1 1) (b 5 5)) 'a)
    (selection-first-insert)
    (goto-char (point-max))
    (insert "!")
    (should-error (selection-first-batch-insert-string "x") :type 'user-error)
    (should (equal "abc def!" (buffer-string)))
    (should (eq selection-first--state 'normal))
    (should-not selection-first--typing-episode)
    (should-not (selection-batch-active-p))))

(ert-deftest selection-first-batch-fingerprint-rejects-session-transform-and-clears ()
  (selection-first-test--with-buffer "abc def"
    (selection-first-install-ranges '((a 1 1) (b 5 5)) 'a)
    (selection-first-insert)
    (let ((fingerprint selection-first--batch-insert-fingerprint))
      (should fingerprint)
      (selection-batch-apply-transform
       (lambda (snapshot)
         (selection-batch-snapshot-with-selections
          snapshot (selection-batch-snapshot-selections snapshot) 'b)))
      (should-error (selection-first-batch-insert-string "x") :type 'user-error)
      (should-not selection-first--batch-insert-fingerprint)
      (should-not selection-first--typing-episode)
      (should-not (selection-batch-active-p))
      (should (eq selection-first--state 'normal)))))

(ert-deftest selection-first-failed-batch-entry-preserves-history-and-redo ()
  (selection-first-test--with-buffer "abcd"
    (selection-first-install-ranges '((a 1 2) (b 2 2)) 'a)
    (selection-first-reverse)
    (selection-first-reverse)
    (selection-first-selection-undo)
    (let ((history (copy-sequence selection-first--selection-history))
          (redo (copy-sequence selection-first--selection-redo)))
      (should history)
      (should redo)
      (should-error (selection-first-append) :type 'user-error)
      (should (equal history selection-first--selection-history))
      (should (equal redo selection-first--selection-redo))
      (should (eq selection-first--state 'normal)))))

(ert-deftest selection-first-batch-intent-error-and-quit-roll-back-session ()
  (dolist (condition '(error quit))
    (selection-first-test--with-buffer "abc def"
      (selection-first-install-ranges '((a 1 1) (b 5 5)) 'a)
      (selection-first-insert)
      (let* ((before (selection-first-current-snapshot))
             (before-triples (selection-first-test--triples))
             (before-generation (selection-batch-snapshot-generation before))
             (calls 0)
            (selection-batch--plan-primitive-edit-function
             (lambda (edit)
               (cl-incf calls)
               (if (= calls 2)
                   (signal condition nil)
                 (selection-batch--plan-primitive-edit edit)))))
        (let (caught)
          (condition-case err
              (selection-first-batch-insert-string "x")
            ((error quit) (setq caught (car err))))
          (should (eq caught condition)))
        (should (equal "abc def" (buffer-string)))
        ;; Emacs modification ticks are monotonic even after rollback; the
        ;; session's semantic state and generation are restored.
        (should (equal before-triples (selection-first-test--triples)))
        (should (= before-generation
                   (selection-batch-snapshot-generation
                    (selection-first-current-snapshot))))
        (should (eq selection-first--state 'batch-insert))
        (selection-first-batch-insert-string "y")
        (should (equal "yabc ydef" (buffer-string)))))))

(ert-deftest selection-first-batch-delete-error-resynchronizes-fingerprint ()
  (dolist (command '(selection-first-batch-delete-backward
                     selection-first-batch-delete-forward))
    (selection-first-test--with-buffer "abc def"
      (selection-first-install-ranges '((a 2 2) (b 6 6)) 'a)
      (selection-first-insert)
      (setq selection-first--selection-history '(old-history)
            selection-first--selection-redo '(old-redo))
      (let ((before (selection-first-current-snapshot))
            (episode selection-first--typing-episode)
            (history selection-first--selection-history)
            (redo selection-first--selection-redo)
            (backend-recipe selection-batch-last-recipe)
            (central selection-first--last-repeat-recipe)
            (calls 0)
            (selection-batch--plan-primitive-edit-function
             (lambda (edit)
               (cl-incf calls)
               (if (= calls 2)
                   (error "injected delete failure")
                 (selection-batch--plan-primitive-edit edit)))))
        (should-error (funcall command) :type 'error)
        (should (equal "abc def" (buffer-string)))
        (should (equal before (selection-first-current-snapshot)))
        (should (eq episode selection-first--typing-episode))
        (should (eq history selection-first--selection-history))
        (should (eq redo selection-first--selection-redo))
        (should (eq backend-recipe selection-batch-last-recipe))
        (should (eq central selection-first--last-repeat-recipe)))
      (should (eq selection-first--state 'batch-insert))
      (should (equal selection-first--batch-insert-fingerprint
                     (selection-first--batch-fingerprint)))
      (selection-first-batch-insert-string "X")
      (should (equal "aXbc dXef" (buffer-string)))
      (selection-first-exit-batch-insert)
      (selection-first-undo)
      (should (equal "abc def" (buffer-string))))))

(ert-deftest selection-first-batch-insert-typing-episode-one-undo-unit ()
  (selection-first-test--with-buffer "a b"
    (goto-char (point-max))
    (insert "!")
    (undo-boundary)
    (selection-first-install-ranges '((a 1 1) (b 3 3)) 'a)
    (save-window-excursion
      (switch-to-buffer (current-buffer))
      (execute-kbd-macro (kbd "i x y RET DEL z <escape>")))
    (selection-first-undo)
    (should (equal "a b!" (buffer-string)))
    (should-not (selection-batch-active-p))
    (should (eq selection-first--state 'normal))
    (let ((last-command 'undo))
      (selection-first-undo))
    (should (equal "a b" (buffer-string)))))

(ert-deftest selection-first-long-typing-episode-survives-undo-truncation ()
  (selection-first-test--with-buffer "a b"
    (setq-local undo-limit 80)
    (setq-local undo-strong-limit 100)
    (setq-local undo-outer-limit 120)
    (selection-first-install-ranges '((a 1 1) (b 3 3)) 'a)
    (save-window-excursion
      (switch-to-buffer (current-buffer))
      (execute-kbd-macro
       (kbd (concat "i " (mapconcat #'identity
                                     (make-list 100 "0123456789") " ")
                    " <escape>"))))
    (should (equal (list undo-limit undo-strong-limit undo-outer-limit)
                   '(80 100 120)))
    (selection-first-undo)
    (should (equal "a b" (buffer-string)))))

(ert-deftest selection-first-batch-append-typing-episode-one-undo-unit ()
  (selection-first-test--with-buffer "a b"
    (selection-first-install-ranges '((a 1 2) (b 3 4)) 'a)
    (save-window-excursion
      (switch-to-buffer (current-buffer))
      (execute-kbd-macro (kbd "a x y <escape>")))
    (should (equal "axy bxy" (buffer-string)))
    (selection-first-undo)
    (should (equal "a b" (buffer-string)))))

(ert-deftest selection-first-batch-insert-zero-edit-typing-episode ()
  (dolist (key '("i" "a"))
    (selection-first-test--with-buffer "a b"
      (goto-char (point-max))
      (insert "!")
      (undo-boundary)
      (selection-first-install-ranges '((a 1 1) (b 3 3)) 'a)
      (save-window-excursion
        (switch-to-buffer (current-buffer))
        (execute-kbd-macro (kbd (concat key " <escape>"))))
      (selection-first-undo)
      (should (equal "a b" (buffer-string))))))

(ert-deftest selection-first-batch-insert-c-g-aborts-repeat-publication ()
  (selection-first-test--with-buffer "a b"
    (selection-first-install-ranges '((a 1 1) (b 3 3)) 'a)
    (selection-first-delete)
    (let ((old selection-first--last-repeat-recipe))
      (save-window-excursion
        (switch-to-buffer (current-buffer))
        (execute-kbd-macro (kbd "i x C-g")))
      (should (eq selection-first--state 'normal))
      (should (equal old selection-first--last-repeat-recipe))
      (should (equal "xa xb" (buffer-string)))
      (selection-first-undo)
      (should (equal "a b" (buffer-string))))))

(ert-deftest selection-first-batch-insert-failed-intent-stays-in-episode ()
  (selection-first-test--with-buffer "a b"
    (selection-first-install-ranges '((a 1 1) (b 3 3)) 'a)
    (selection-first-insert)
    (selection-first-batch-insert-string "x")
    (let ((calls 0)
          (selection-batch--plan-primitive-edit-function
           (lambda (edit)
             (cl-incf calls)
             (if (= calls 2)
                 (error "injected intent failure")
               (selection-batch--plan-primitive-edit edit)))))
      (should-error (selection-first-batch-insert-string "BAD") :type 'error))
    (selection-first-batch-insert-string "z")
    (selection-first-exit-batch-insert)
    (should (equal "xza xzb" (buffer-string)))
    (selection-first-undo)
    (should (equal "a b" (buffer-string)))))

(ert-deftest selection-first-change-grammar-and-help ()
  (should (eq (lookup-key selection-first-normal-map (kbd "c"))
              #'selection-first-change))
  (with-temp-buffer
    (let ((standard-output (current-buffer)))
      (selection-first--print-help)
      (should (string-match-p "Delete selections and enter insertion"
                              (buffer-string))))))

(ert-deftest selection-first-change-singleton-command-loop-and-undo ()
  (selection-first-test--with-buffer "input.file"
    (selection-first-test--select 1 3)
    (save-window-excursion
      (switch-to-buffer (current-buffer))
      (execute-kbd-macro (kbd "c o u t <escape>")))
    (should (equal "output.file" (buffer-string)))
    (should (eq selection-first--state 'normal))
    (selection-first-undo)
    (should (equal "input.file" (buffer-string)))
    (should-not (selection-batch-active-p))))

(ert-deftest selection-first-change-plural-command-loop-and-undo ()
  (selection-first-test--with-buffer "in.in"
    (selection-first-install-ranges '((a 1 3) (b 4 6)) 'a)
    (save-window-excursion
      (switch-to-buffer (current-buffer))
      (execute-kbd-macro (kbd "c o u t <escape>")))
    (should (equal "out.out" (buffer-string)))
    (should (eq selection-first--state 'normal))
    (selection-first-undo)
    (should (equal "in.in" (buffer-string)))))

(ert-deftest selection-first-change-empty-selections-enter-insertion ()
  (selection-first-test--with-buffer "ab"
    (selection-first-test--select 2 2)
    (selection-first-change)
    (should (eq selection-first--state 'insert))
    (selection-first-exit-insert))
  (selection-first-test--with-buffer "ab"
    (selection-first-install-ranges '((a 1 1) (b 3 3)) 'a)
    (selection-first-change)
    (should (eq selection-first--state 'batch-insert))
    (should (= 2 (selection-batch-count)))
    (selection-first-exit-batch-insert)))

(ert-deftest selection-first-change-plan-failure-leaves-frontend-unchanged ()
  (selection-first-test--with-buffer "abcd"
    (selection-first-install-ranges '((a 1 2) (b 2 3)) 'a)
    (let ((before (selection-first-current-snapshot))
          (undo-before buffer-undo-list))
      (should-error (selection-first-change) :type 'user-error)
      (should (equal "abcd" (buffer-string)))
      (should (equal before (selection-first-current-snapshot)))
      (should (eq undo-before buffer-undo-list))
      (should-not selection-first--typing-episode)
      (should (eq selection-first--state 'normal)))))

(ert-deftest selection-first-undo-finalizes-live-typing-episode ()
  (selection-first-test--with-buffer "a b"
    (selection-first-install-ranges '((a 1 1) (b 3 3)) 'a)
    (selection-first-insert)
    (selection-first-batch-insert-string "x")
    (selection-first-batch-insert-string "y")
    (selection-first-undo)
    (should (equal "a b" (buffer-string)))
    (should-not selection-first--typing-episode)
    (should-not (selection-batch-active-p))
    (should (eq selection-first--state 'normal))))

(ert-deftest selection-first-singleton-insert-and-append-typing-episodes ()
  (dolist (fixture '(("i" 1 "xy\nZabc") ("a" 2 "axy\nZbc")))
    (selection-first-test--with-buffer "abc"
      (selection-first-test--select 1 2)
      (save-window-excursion
        (switch-to-buffer (current-buffer))
        (execute-kbd-macro
         (kbd (format "%s x y RET Z <escape>" (car fixture)))))
      (should (equal (nth 2 fixture) (buffer-string)))
      (selection-first-undo)
      (should (equal "abc" (buffer-string)))
      (should-not selection-first--typing-episode))))

(ert-deftest selection-first-mode-disable-finalizes-typing-episode ()
  (selection-first-test--with-buffer "a b"
    (selection-first-install-ranges '((a 1 1) (b 3 3)) 'a)
    (selection-first-insert)
    (selection-first-batch-insert-string "x")
    (selection-first-mode -1)
    (should-not selection-first--typing-episode)
    (should-not (selection-batch-active-p))
    (selection-first-mode 1)
    (selection-first-undo)
    (should (equal "a b" (buffer-string)))))

(ert-deftest selection-first-major-mode-change-finalizes-typing-episode ()
  (selection-first-test--with-buffer "a b"
    (selection-first-install-ranges '((a 1 1) (b 3 3)) 'a)
    (selection-first-insert)
    (selection-first-batch-insert-string "x")
    (undo-boundary)
    (selection-first-batch-insert-string "y")
    (undo-boundary)
    (fundamental-mode)
    (should-not selection-first--typing-episode)
    (should-not (selection-batch-active-p))
    (selection-first-undo)
    (should (equal "a b" (buffer-string)))))

(ert-deftest selection-first-finalization-error-and-quit-clean-up ()
  (dolist (condition '((error "injected amalgamation error") (quit)))
    (selection-first-test--with-buffer "a b"
      (selection-first-install-ranges '((a 1 1) (b 3 3)) 'a)
      (selection-first-insert)
      (selection-first-batch-insert-string "x")
      (cl-letf (((symbol-function 'undo-amalgamate-change-group)
                 (lambda (_) (signal (car condition) (cdr condition)))))
        (let ((caught (condition-case err
                          (progn (selection-first-exit-batch-insert) nil)
                        (error err)
                        (quit err))))
          (should (eq (car caught) (car condition)))))
      (should-not selection-first--typing-episode)
      (should-not (selection-batch-active-p))
      (should (eq selection-first--state 'normal)))))

(ert-deftest selection-first-mode-disable-amalgamation-error-cleans-up ()
  (selection-first-test--with-buffer "a b"
    (selection-first-install-ranges '((a 1 1) (b 3 3)) 'a)
    (selection-first-insert)
    (selection-first-batch-insert-string "x")
    (cl-letf (((symbol-function 'undo-amalgamate-change-group)
               (lambda (_) (error "injected disable finalization"))))
      (should-error (selection-first-mode -1) :type 'error))
    (should-not selection-first-mode)
    (should-not selection-first--typing-episode)
    (should-not (selection-batch-active-p))
    (should-not selection-first--state)))

(ert-deftest selection-first-typing-finalization-is-idempotent ()
  (selection-first-test--with-buffer "a b"
    (selection-first-install-ranges '((a 1 1) (b 3 3)) 'a)
    (selection-first-insert)
    (selection-first-batch-insert-string "x")
    (selection-first--finalize-typing-episode)
    (selection-first--finalize-typing-episode)
    (selection-first--set-state 'normal)
    (selection-first-undo)
    (should (equal "a b" (buffer-string)))))

(ert-deftest selection-first-fingerprint-drift-terminates-and-remains-undoable ()
  (selection-first-test--with-buffer "a b"
    (selection-first-install-ranges '((a 1 1) (b 3 3)) 'a)
    (selection-first-insert)
    (selection-first-batch-insert-string "x")
    (narrow-to-region 1 (1- (point-max)))
    (should-error (selection-first-batch-insert-string "y") :type 'user-error)
    (widen)
    (should-not selection-first--typing-episode)
    (should-not (selection-batch-active-p))
    (should (eq selection-first--state 'normal))
    (selection-first-undo)
    (should (equal "a b" (buffer-string)))))

(ert-deftest selection-first-change-postcommit-transition-error-is-undoable ()
  (selection-first-test--with-buffer "old rest"
    (selection-first-test--select 1 4)
    (let ((original-state (symbol-function 'selection-first--set-state))
          (original-amalgamate
           (symbol-function 'undo-amalgamate-change-group))
          (amalgamations 0))
      (cl-letf (((symbol-function 'selection-first--set-state)
                 (lambda (state)
                   (if (eq state 'insert)
                       (error "injected frontend transition")
                     (funcall original-state state))))
                ((symbol-function 'undo-amalgamate-change-group)
                 (lambda (handle)
                   (cl-incf amalgamations)
                   (funcall original-amalgamate handle))))
        (should-error (selection-first-change) :type 'error))
      (should (= amalgamations 1)))
    (should-not selection-first--typing-episode)
    (should-not (selection-batch-active-p))
    (should (eq selection-first--state 'normal))
    (selection-first-undo)
    (should (equal "old rest" (buffer-string)))))

(ert-deftest selection-first-change-repeat-clears-selection-history ()
  (selection-first-test--with-buffer "aa bb"
    (selection-first-test--select 1 3)
    (selection-first-forward-char)
    (selection-first-change)
    (selection-first-exit-insert)
    (selection-first-test--select 2 4)
    (setq selection-first--selection-history
          (list (selection-first-current-snapshot)))
    (selection-first-repeat)
    (should-not selection-first--selection-history)))

(ert-deftest selection-first-typing-entry-prepare-failure-restores-frontend ()
  (selection-first-test--with-buffer "a b"
    (setq-local undo-limit 37)
    (setq-local undo-strong-limit 41)
    (setq-local undo-outer-limit 4096)
    (selection-first-install-ranges '((a 1 1) (b 3 3)) 'a)
    (let ((before-limits
           (list undo-limit undo-strong-limit undo-outer-limit))
          (before-locality
           (mapcar #'local-variable-p
                   '(undo-limit undo-strong-limit undo-outer-limit))))
      (cl-letf (((symbol-function 'prepare-change-group)
                 (lambda () (error "injected prepare failure"))))
        (should-error (selection-first-insert) :type 'error))
      (should-not selection-first--typing-episode)
      (should-not selection-first--batch-insert-fingerprint)
      (should (eq selection-first--state 'normal))
      (should selection-first--normal-active)
      (should-not selection-first--batch-insert-active)
      (should (equal (list undo-limit undo-strong-limit undo-outer-limit)
                     before-limits))
      (should (equal
               (mapcar #'local-variable-p
                       '(undo-limit undo-strong-limit undo-outer-limit))
               before-locality)))))

(ert-deftest selection-first-plural-prepare-failure-restores-directed-set ()
  (selection-first-test--with-buffer "abcdef"
    (setq-local undo-limit 37)
    (setq-local undo-strong-limit 41)
    (setq-local undo-outer-limit 4096)
    (selection-first-install-ranges
     '((forward 1 3) (reverse 6 4)) 'reverse)
    (selection-first-forward-char)
    (let ((before (selection-first-current-snapshot))
          (before-history selection-first--selection-history)
          (before-redo selection-first--selection-redo)
          (before-limits
           (list undo-limit undo-strong-limit undo-outer-limit)))
      (cl-letf (((symbol-function 'prepare-change-group)
                 (lambda () (error "injected prepare failure"))))
        (should-error (selection-first-insert) :type 'error))
      (should (equal before (selection-first-current-snapshot)))
      (should (eq before-history selection-first--selection-history))
      (should (eq before-redo selection-first--selection-redo))
      (should-not selection-first--typing-episode)
      (should-not selection-first--batch-insert-fingerprint)
      (should (eq selection-first--state 'normal))
      (should (equal before-limits
                     (list undo-limit undo-strong-limit undo-outer-limit))))))

(ert-deftest selection-first-singleton-prepare-failure-restores-directed-set ()
  (selection-first-test--with-buffer "abcdef"
    (setq-local undo-limit 37)
    (setq-local undo-strong-limit 41)
    (setq-local undo-outer-limit 4096)
    ;; A reverse-directed singleton exercises point/mark projection as well as
    ;; the semantic snapshot and selection-only history.
    (selection-first-test--select 6 3)
    (let ((seed (selection-first-current-snapshot)))
      (setq selection-first--selection-history (list seed)
            selection-first--selection-redo (list seed)))
    (let ((before (selection-first-current-snapshot))
          (before-point (point))
          (before-mark (mark t))
          (before-mark-active mark-active)
          (before-history selection-first--selection-history)
          (before-redo selection-first--selection-redo)
          (before-limits
           (list undo-limit undo-strong-limit undo-outer-limit)))
      (cl-letf (((symbol-function 'prepare-change-group)
                 (lambda () (error "injected prepare failure"))))
        (should-error (selection-first-insert) :type 'error))
      (should (equal before (selection-first-current-snapshot)))
      (should (= before-point (point)))
      (should (= before-mark (mark t)))
      (should (eq before-mark-active mark-active))
      (should (eq before-history selection-first--selection-history))
      (should (eq before-redo selection-first--selection-redo))
      (should-not selection-first--typing-episode)
      (should-not selection-first--batch-insert-fingerprint)
      (should (eq selection-first--state 'normal))
      (should (equal before-limits
                     (list undo-limit undo-strong-limit undo-outer-limit))))))

(ert-deftest selection-first-foreign-takeover-clears-typing-episode ()
  (let ((owner (generate-new-buffer " *selection-first-episode-owner*"))
        (foreign (generate-new-buffer " *selection-first-episode-foreign*")))
    (unwind-protect
        (progn
          (with-current-buffer owner
            (buffer-enable-undo)
            (setq-local undo-limit 37)
            (setq-local undo-strong-limit 41)
            (setq-local undo-outer-limit 4096)
            (insert "a b")
            (selection-first-mode 1)
            (selection-first-install-ranges '((a 1 1) (b 3 3)) 'a)
            (selection-first-insert)
            (selection-first-batch-insert-string "x"))
          (with-current-buffer foreign
            (insert "zz")
            (selection-first-mode 1)
            (selection-first-install-ranges '((a 1 1) (b 2 2)) 'a))
          (with-current-buffer owner
            (should-not selection-first--typing-episode)
            (should-not selection-first--batch-insert-fingerprint)
            (should (eq selection-first--state 'normal))
            (should selection-first--normal-active)
            (should-not selection-first--batch-insert-active)
            (should (equal (list undo-limit undo-strong-limit undo-outer-limit)
                           '(37 41 4096)))))
      (when (buffer-live-p owner) (kill-buffer owner))
      (when (buffer-live-p foreign) (kill-buffer foreign))
      (when selection-batch--session
        (selection-batch--cleanup selection-batch--session nil t)))))

(ert-deftest selection-first-typing-episode-tolerates-disabled-undo ()
  (with-temp-buffer
    (insert "a b")
    (buffer-disable-undo)
    (selection-first-mode 1)
    (unwind-protect
        (progn
          (selection-first-install-ranges '((a 1 1) (b 3 3)) 'a)
          (selection-first-insert)
          (selection-first-batch-insert-string "x")
          (selection-first-exit-batch-insert)
          (should (equal "xa xb" (buffer-string)))
          (should-not selection-first--typing-episode))
      (selection-first-mode -1)
      (when selection-batch--session
        (selection-batch--cleanup selection-batch--session nil t)))))

(ert-deftest selection-first-batch-self-insert-rejects-rebound-control-event ()
  (selection-first-test--with-buffer "a b"
    (let ((old (local-key-binding (kbd "C-k"))))
      (unwind-protect
          (progn
            (local-set-key (kbd "C-k") #'selection-first-batch-self-insert)
            (selection-first-install-ranges '((a 1 1) (b 3 3)) 'a)
            (selection-first-insert)
            (let ((before (selection-first-current-snapshot))
                  (window (selected-window))
                  (old-buffer (window-buffer (selected-window))))
              (unwind-protect
                  (progn
                    (set-window-buffer window (current-buffer))
                    (condition-case nil
                        (execute-kbd-macro (kbd "C-k"))
                      (error nil)))
                (set-window-buffer window old-buffer))
              (should (equal "a b" (buffer-string)))
              (should (equal before (selection-first-current-snapshot)))
              (should (eq selection-first--state 'batch-insert))))
        (local-set-key (kbd "C-k") old)))))

(ert-deftest selection-first-native-once-collapses-calls-once-and-reimports ()
  (selection-first-test--with-buffer "aa aa"
    (selection-first-test--select 1 3)
    (selection-first-gather-same-all)
    (let ((calls 0))
      (selection-first-native-once
       (lambda ()
         (interactive)
         (setq calls (1+ calls))
         (goto-char (point-max))
         (deactivate-mark)))
      (should (= 1 calls))
      (should-not (selection-batch-active-p))
      (should (eq selection-first--state 'normal))
      (should (equal (list (list 0 (point-max) (point-max)))
                     (selection-first-test--triples))))))

(ert-deftest selection-first-singleton-native-once-finalizes-typing-episode ()
  (selection-first-test--with-buffer "abc"
    (setq-local undo-limit 37)
    (setq-local undo-strong-limit 41)
    (setq-local undo-outer-limit 43)
    (setq buffer-undo-list nil)
    (selection-first-test--select 1 2)
    (selection-first-insert)
    (insert "x")
    (undo-boundary)
    ;; Exercise command dispatch with the same interactive reader used by M-x.
    (cl-letf (((symbol-function 'read-command)
               (lambda (&rest _) #'ignore)))
      (command-execute #'selection-first-native-once))
    (should (eq selection-first--state 'normal))
    (should-not selection-first--typing-episode)
    (should (equal '(37 41 43)
                   (list undo-limit undo-strong-limit undo-outer-limit)))
    (undo-boundary)
    (command-execute #'selection-first-test--insert-unrelated)
    (undo-boundary)
    (should (equal "xlaterabc" (buffer-string)))
    (selection-first-undo)
    (should (equal "xabc" (buffer-string)))
    (let ((last-command 'undo))
      (selection-first-undo))
    (should (equal "abc" (buffer-string)))))

(ert-deftest selection-first-singleton-native-key-once-finalizes-on-quit ()
  (dolist (entry '(selection-first-insert
                   selection-first-append
                   selection-first-change))
    (selection-first-test--with-buffer "abc"
      (setq-local undo-limit 37)
      (selection-first-test--select 1 2)
      (funcall entry)
      (insert "x")
      (let ((caught
             (cl-letf (((symbol-function 'read-key-sequence)
                        (lambda (&rest _) (signal 'quit nil))))
               (condition-case err
                   (progn (selection-first-native-key-once) nil)
                 (quit err)))))
        (should (eq (car caught) 'quit)))
      (should (eq selection-first--state 'normal))
      (should-not selection-first--typing-episode)
      (should (= undo-limit 37)))))

(ert-deftest selection-first-mode-has-stable-dvp-grammar-without-meow ()
  (should (eq (lookup-key selection-first-normal-map (kbd "d"))
              #'selection-first-backward-char))
  (should (eq (lookup-key selection-first-normal-map (kbd "n"))
              #'selection-first-forward-char))
  (should (eq (lookup-key selection-first-normal-map (kbd "t"))
              #'selection-first-previous-line))
  (should (eq (lookup-key selection-first-normal-map (kbd "s"))
              #'selection-first-next-line))
  (should (eq (lookup-key selection-first-normal-map (kbd "T"))
              #'selection-first-previous-line-extend))
  (should (eq (lookup-key selection-first-normal-map (kbd "S"))
              #'selection-first-next-line-extend))
  (should (eq (lookup-key selection-first-normal-map (kbd "x"))
              #'selection-first-copy))
  (should (eq (lookup-key selection-first-normal-map (kbd "y"))
              #'selection-first-paste))
  (should (eq (lookup-key selection-first-normal-map (kbd "SPC a"))
              #'selection-first-gather-same-all))
  (should (eq (lookup-key selection-first-normal-map (kbd "SPC n"))
              #'selection-first-gather-same-next))
  (should (eq (lookup-key selection-first-normal-map (kbd "SPC p"))
              #'selection-first-gather-same-previous))
  (should (eq (lookup-key selection-first-normal-map (kbd "I"))
              #'selection-first-insert-before-all))
  (should (eq (lookup-key selection-first-normal-map (kbd "A"))
              #'selection-first-insert-after-all))
  (should (eq (lookup-key selection-first-normal-map (kbd "."))
              #'selection-first-repeat))
  (should (eq (lookup-key selection-first-normal-map (kbd "SPC u"))
              #'selection-first-selection-undo))
  (should (eq (lookup-key selection-first-normal-map (kbd "SPC U"))
              #'selection-first-selection-redo))
  (should (eq (lookup-key selection-first-normal-map (kbd "u"))
              #'selection-first-undo))
  (should (eq (lookup-key selection-first-normal-map [remap self-insert-command])
              #'selection-first-undefined-key)))

(ert-deftest selection-first-global-turn-on-obeys-buffer-policy ()
  (with-temp-buffer
    (fundamental-mode)
    (selection-first--turn-on)
    (should selection-first-mode)
    (selection-first-mode -1))
  (with-temp-buffer
    (special-mode)
    (selection-first--turn-on)
    (should-not selection-first-mode))
  (with-temp-buffer
    (setq buffer-read-only t)
    (selection-first--turn-on)
    (should-not selection-first-mode)))

(ert-deftest selection-first-disable-collapses-live-set-without-losing-primary ()
  (selection-first-test--with-buffer "aa aa"
    (selection-first-test--select 1 3)
    (selection-first-gather-same-all)
    (selection-first-mode -1)
    (should-not (selection-batch-active-p))
    (should mark-active)
    (should (equal '(1 . 3) (cons (region-beginning) (region-end))))))

(ert-deftest selection-first-fixed-insertion-and-repeat-use-atomic-backend ()
  (selection-first-test--with-buffer "aa aa"
    (selection-first-install-ranges '((a 1 3) (b 4 6)) 'a)
    (selection-first-insert-before-all "<")
    (should (equal "<aa <aa" (buffer-string)))
    (selection-first-repeat)
    (should (equal "<<aa <<aa" (buffer-string)))
    (should-not selection-first--selection-history)
    (should-not selection-first--selection-redo))
  (selection-first-test--with-buffer "aa aa"
    (selection-first-install-ranges '((a 1 3) (b 4 6)) 'a)
    (selection-first-insert-after-all ">")
    (should (equal "aa> aa>" (buffer-string)))))

(ert-deftest selection-first-fixed-insertion-prompts-through-safe-reader ()
  (selection-first-test--with-buffer "aa aa"
    (selection-first-install-ranges '((a 1 3) (b 4 6)) 'a)
    (let ((calls 0))
      (cl-letf (((symbol-function 'selection-batch-read-string)
                 (lambda (_prompt &optional _initial)
                   (setq calls (1+ calls))
                   "!")))
        (call-interactively #'selection-first-insert-after-all))
      (should (= calls 1))
      (should (equal "aa! aa!" (buffer-string))))))

(ert-deftest selection-first-repeat-copy-keeps-history-and-missing-recipe-is-atomic ()
  (selection-first-test--with-buffer "aa aa"
    (selection-first-install-ranges '((a 1 3) (b 4 6)) 'a)
    (selection-first-reverse)
    (selection-first-copy)
    (let ((history (copy-sequence selection-first--selection-history)))
      (selection-first-repeat)
      (should (equal history selection-first--selection-history))))
  (selection-first-test--with-buffer "aa"
    (selection-first-test--select 1 3)
    (let ((selection-batch-last-recipe nil)
          (before (selection-first-current-snapshot)))
      (should-error (selection-first-repeat) :type 'user-error)
      (should-not (selection-batch-active-p))
      (should (equal before (selection-first-current-snapshot))))))

(ert-deftest selection-first-vector-copy-and-paste-use-existing-atomic-backend ()
  (selection-first-test--with-buffer "aa bb aa"
    (selection-first-test--select 1 3)
    (selection-first-gather-same-all)
    (selection-first-copy)
    (selection-first-replace "X")
    (should (equal "X bb X" (buffer-string)))
    (selection-first-paste)
    (should (equal "aa bb aa" (buffer-string)))))

(ert-deftest selection-first-singleton-native-text-command-clears-history ()
  (let* ((window (selected-window))
         (old (window-buffer window))
         (buffer (generate-new-buffer " *selection-first-native-barrier*"))
         (kill-ring nil)
         (kill-ring-yank-pointer nil))
    (unwind-protect
        (progn
          (set-window-buffer window buffer)
          (with-current-buffer buffer
            (insert "aa bb cc")
            (selection-first-mode 1)
            (selection-first-install-ranges '((a 1 3) (b 4 6) (c 7 9)) 'b)
            (selection-first-keep-regexp "bb")
            (should selection-first--selection-history)
            (execute-kbd-macro (kbd "C-k"))
            (should (equal "aa bb" (buffer-string)))
            (should-not selection-first--selection-history)
            (should-not selection-first--selection-redo)))
      (set-window-buffer window old)
      (when (buffer-live-p buffer)
        (kill-buffer buffer)))))

(ert-deftest selection-first-native-edit-switch-clears-source-history ()
  (let* ((window (selected-window))
         (old-buffer (window-buffer window))
         (source (generate-new-buffer " *selection-first-switch-source*"))
         (destination (generate-new-buffer " *selection-first-switch-destination*"))
         (key (kbd "C-c C-z"))
         (old-binding (lookup-key global-map key)))
    (unwind-protect
        (progn
          (define-key global-map key
                      #'selection-first-test--native-edit-and-switch)
          (setq selection-first-test--switch-destination destination)
          (set-window-buffer window source)
          (with-current-buffer source
            (insert "aa bb cc")
            (selection-first-mode 1)
            (selection-first-install-ranges '((a 1 3) (b 4 6) (c 7 9)) 'b)
            (selection-first-keep-regexp "bb")
            (should selection-first--selection-history))
          (execute-kbd-macro key)
          (should (eq destination (window-buffer window)))
          (with-current-buffer source
            (should (equal "aa bbX cc" (buffer-string)))
            (should-not selection-first--selection-history)
            (should-not selection-first--selection-redo)))
      (define-key global-map key old-binding)
      (setq selection-first-test--switch-destination nil)
      (set-window-buffer window old-buffer)
      (dolist (buffer (list source destination))
        (when (buffer-live-p buffer)
          (kill-buffer buffer))))))

(ert-deftest selection-first-native-prompt-edit-clears-history ()
  (let* ((window (selected-window))
         (old-buffer (window-buffer window))
         (source (generate-new-buffer " *selection-first-prompt-source*"))
         (key (kbd "C-c C-p"))
         (old-binding (lookup-key global-map key)))
    (unwind-protect
        (progn
          (define-key global-map key #'selection-first-test--native-prompt-and-edit)
          (set-window-buffer window source)
          (with-current-buffer source
            (insert "aa bb cc")
            (selection-first-mode 1)
            (selection-first-install-ranges '((a 1 3) (b 4 6) (c 7 9)) 'b)
            (selection-first-keep-regexp "bb")
            (should selection-first--selection-history))
          (execute-kbd-macro (vconcat key (kbd "Z RET")))
          (with-current-buffer source
            (should (equal "aa bbZ cc" (buffer-string)))
            (should-not selection-first--selection-history)))
      (define-key global-map key old-binding)
      (set-window-buffer window old-buffer)
      (when (buffer-live-p source)
        (kill-buffer source)))))

(ert-deftest selection-first-native-error-and-quit-clear-history ()
  (dolist (case '((selection-first-test--native-edit-and-error error "aa bbE cc")
                  (selection-first-test--native-edit-and-quit quit "aa bbQ cc")))
    (selection-first-test--with-buffer "aa bb cc"
      (selection-first-install-ranges '((a 1 3) (b 4 6) (c 7 9)) 'b)
      (selection-first-keep-regexp "bb")
      (should selection-first--selection-history)
      (let ((caught
             (condition-case condition
                 (progn
                   (command-execute (car case))
                   nil)
               (error condition)
               (quit condition))))
        (should (eq (car caught) (cadr case))))
      (should (equal (caddr case) (buffer-string)))
      (should-not selection-first--selection-history)
      (should-not selection-first--selection-redo))))

(ert-deftest selection-first-native-command-execute-preserves-emacs-semantics ()
  (selection-first-test--with-buffer "abc"
    (let ((selection-first-test--native-observation nil)
          (disabled-command-function
           (lambda (&rest _)
             (setq selection-first-test--native-observation 'disabled)))
          (old-disabled
           (get 'selection-first-test--disabled-native-command 'disabled)))
      (unwind-protect
          (progn
            (put 'selection-first-test--disabled-native-command 'disabled t)
            (command-execute 'selection-first-test--disabled-native-command)
            (should (eq selection-first-test--native-observation 'disabled)))
        (put 'selection-first-test--disabled-native-command 'disabled old-disabled)))
    (let ((window (selected-window))
          (old-buffer (window-buffer (selected-window))))
      (unwind-protect
          (progn
            (set-window-buffer window (current-buffer))
            (local-set-key (kbd "<f14>")
                           #'selection-first-test--native-prefix-target)
            (fset 'selection-first-test--keyboard-macro (kbd "<f14>"))
            (setq selection-first-test--native-observation nil)
            (command-execute 'selection-first-test--keyboard-macro)
            (should (eq (plist-get selection-first-test--native-observation :this)
                        #'selection-first-test--native-prefix-target)))
        (set-window-buffer window old-buffer)
        (fmakunbound 'selection-first-test--keyboard-macro)))))

(ert-deftest selection-first-plural-native-command-execute-preserves-emacs-semantics ()
  (selection-first-test--with-buffer "aa aa"
    (selection-first-test--select 1 3)
    (selection-first-gather-same-all)
    (let ((selection-first-test--native-observation nil)
          (disabled-command-function
           (lambda (&rest _)
             (setq selection-first-test--native-observation 'disabled)))
          (old-disabled
           (get 'selection-first-test--disabled-native-command 'disabled)))
      (unwind-protect
          (progn
            (put 'selection-first-test--disabled-native-command 'disabled t)
            (command-execute 'selection-first-test--disabled-native-command)
            (should (eq selection-first-test--native-observation 'disabled))
            (should (selection-batch-active-p)))
        (put 'selection-first-test--disabled-native-command 'disabled old-disabled)))
    (let ((window (selected-window))
          (old-buffer (window-buffer (selected-window))))
      (unwind-protect
          (progn
            (set-window-buffer window (current-buffer))
            (local-set-key (kbd "<f14>")
                           #'selection-first-test--native-prefix-target)
            (fset 'selection-first-test--plural-keyboard-macro (kbd "<f14>"))
            (setq selection-first-test--native-observation nil)
            (command-execute 'selection-first-test--plural-keyboard-macro)
            (should (eq (plist-get selection-first-test--native-observation :this)
                        #'selection-first-test--native-prefix-target))
            (should-not (selection-batch-active-p)))
        (set-window-buffer window old-buffer)
        (fmakunbound 'selection-first-test--plural-keyboard-macro)))))

(ert-deftest selection-first-singleton-normal-allows-unspecified-native-command ()
  (should (eq (lookup-key selection-first-normal-map (kbd ":"))
              #'selection-first-native-key-once))
  (should-not (memq 'delete-backward-char selection-first--normal-commands))
  (should (advice-member-p #'selection-first--around-command-execute
                           #'command-execute)))

(ert-deftest selection-first-command-execute-advice-unload-reload-safe ()
  (unwind-protect
      (progn
        (unload-feature 'selection-first t)
        (should-not (advice-member-p #'selection-first--around-command-execute
                                     #'command-execute))
        (load "selection-first" nil nil)
        (should (advice-member-p #'selection-first--around-command-execute
                                 #'command-execute)))
    (unless (featurep 'selection-first)
      (load "selection-first" nil nil))))

(ert-deftest selection-first-emulation-registrations-unload-reload-safe ()
  (let ((normal 'selection-first--emulation-alist)
        (batch 'selection-first--batch-emulation-alist))
    (unwind-protect
        (progn
          (should (= 1 (cl-count normal emulation-mode-map-alists)))
          (should (= 1 (cl-count batch emulation-mode-map-alists)))
          (unload-feature 'selection-first t)
          (should-not (memq normal emulation-mode-map-alists))
          (should-not (memq batch emulation-mode-map-alists))
          (load "selection-first" nil nil)
          (should (= 1 (cl-count normal emulation-mode-map-alists)))
          (should (= 1 (cl-count batch emulation-mode-map-alists)))
          (with-temp-buffer
            (selection-first-mode 1)
            (unwind-protect
                (progn
                  (should (memq selection-first-normal-map
                                (current-active-maps)))
                  (selection-first--set-state 'batch-insert)
                  (should (memq selection-first-batch-insert-map
                                (current-active-maps))))
              (selection-first-mode -1))))
      (unless (featurep 'selection-first)
        (load "selection-first" nil nil)))))

(ert-deftest selection-first-unload-finalizes-live-plural-typing-and-reloads ()
  (let ((episode-buffer
         (generate-new-buffer " *selection-first-unload-episode*"))
        (manual-buffer
         (generate-new-buffer " *selection-first-unload-manual*"))
        (before "a b")
        (advice-function #'selection-first--around-command-execute))
    (unwind-protect
        (progn
          (selection-first-global-mode 1)
          (with-current-buffer manual-buffer
            (fundamental-mode)
            (selection-first-mode 1))
          (with-current-buffer episode-buffer
            (fundamental-mode)
            (buffer-enable-undo)
            (insert before)
            (setq buffer-undo-list nil)
            (setq-local undo-limit 37)
            (setq-local undo-strong-limit 41)
            (setq-local undo-outer-limit 4096)
            (selection-first-install-ranges '((a 1 1) (b 3 3)) 'a)
            (selection-first-insert)
            (selection-first-batch-insert-string "x")
            (selection-first-batch-insert-string "y")
            (should selection-first--typing-episode)
            (should (selection-batch-active-p))
            (should (eq (selection-batch-owner-buffer) episode-buffer))
            (should (eq (lookup-key selection-batch--transaction-map (kbd "y"))
                        #'selection-first-paste))
            (unload-feature 'selection-first t)
            (should-not (featurep 'selection-first))
            (should-not (lookup-key selection-batch--transaction-map (kbd "y")))
            (should (eq (lookup-key selection-batch--transaction-map (kbd "q"))
                        #'selection-batch-collapse))
            (should-not (advice-member-p advice-function #'command-execute))
            (should-not (bound-and-true-p selection-first-global-mode))
            (should-not (memq 'selection-first-global-mode-enable-in-buffer
                              after-change-major-mode-hook))
            (should-not selection-batch--session)
            (should-not (bound-and-true-p selection-first-mode))
            (should-not (bound-and-true-p selection-first--typing-episode))
            (should-not (bound-and-true-p selection-first--state))
            (should-not (memq 'selection-first--buffer-lifecycle-exit
                              kill-buffer-hook))
            (should-not (memq 'selection-first--buffer-lifecycle-exit
                              change-major-mode-hook))
            (should-not (memq 'selection-batch--lifecycle-exit
                              kill-buffer-hook))
            (should-not (memq 'selection-batch--lifecycle-exit
                              before-revert-hook))
            (should (equal (list undo-limit undo-strong-limit undo-outer-limit)
                           '(37 41 4096)))
            (dolist (variable
                     '(undo-limit undo-strong-limit undo-outer-limit))
              (should (local-variable-p variable))))
          (with-current-buffer manual-buffer
            (should-not (bound-and-true-p selection-first-mode))
            (should-not (bound-and-true-p selection-first--state))
            (should-not (memq 'selection-first--buffer-lifecycle-exit
                              kill-buffer-hook)))
          (load "selection-first" nil nil)
          (with-current-buffer episode-buffer
            (undo-only 1)
            (should (equal (buffer-string) before))
            (selection-first-mode 1)
            (should selection-first-mode)
            (selection-first-mode -1)))
      (unless (featurep 'selection-first)
        (load "selection-first" nil nil))
      (when (bound-and-true-p selection-first-global-mode)
        (selection-first-global-mode -1))
      (dolist (buffer (list episode-buffer manual-buffer))
        (when (buffer-live-p buffer)
          (with-current-buffer buffer
            (when (bound-and-true-p selection-first-mode)
              (selection-first-mode -1)))
          (kill-buffer buffer))))))

(ert-deftest selection-first-unload-surfaces-first-error-after-all-cleanup ()
  (let ((first (generate-new-buffer " *selection-first-unload-first*"))
        (second (generate-new-buffer " *selection-first-unload-second*"))
        (original-discard
         (symbol-function 'selection-first--discard-typing-episode))
        (advice-function #'selection-first--around-command-execute)
        visited)
    (unwind-protect
        (progn
          (dolist (buffer (list first second))
            (with-current-buffer buffer
              (fundamental-mode)
              (selection-first-mode 1)))
          (cl-letf (((symbol-function 'selection-first--discard-typing-episode)
                     (lambda (episode)
                       (push (current-buffer) visited)
                       (funcall original-discard episode)
                       (when (eq (current-buffer) first)
                         (error "first unload teardown failure")))))
            (let ((error
                   (should-error (selection-first-unload-function)
                                 :type 'error)))
              (should (equal (error-message-string error)
                             "first unload teardown failure"))))
          (should (memq first visited))
          (should (memq second visited))
          (dolist (buffer (list first second))
            (with-current-buffer buffer
              (should-not selection-first-mode)
              (should-not selection-first--state)
              (should-not (memq #'selection-first--buffer-lifecycle-exit
                                kill-buffer-hook))))
          (should-not (advice-member-p advice-function #'command-execute)))
      ;; Reloading while the feature remains provided reinstalls global advice.
      (load "selection-first" nil nil)
      (dolist (buffer (list first second))
        (when (buffer-live-p buffer)
          (with-current-buffer buffer
            (when selection-first-mode (selection-first-mode -1)))
          (kill-buffer buffer))))))

(ert-deftest selection-first-plural-native-command-uses-safe-handoff ()
  (selection-first-test--with-buffer "aa aa"
    (selection-first-test--select 1 3)
    (selection-first-gather-same-all)
    (command-execute 'delete-char)
    (should (equal "aaaa" (buffer-string)))
    (should-not (selection-batch-active-p))
    (should (eq selection-first--state 'normal))))

(ert-deftest selection-first-focus-handlers-preserve-plural-session ()
  (selection-first-test--with-buffer "aa aa"
    (selection-first-test--select 1 3)
    (selection-first-gather-same-all)
    (let ((before (selection-first-current-snapshot))
          calls)
      (cl-letf (((symbol-function 'handle-focus-out)
                 (lambda () (interactive) (push 'out calls)))
                ((symbol-function 'handle-focus-in)
                 (lambda () (interactive) (push 'in calls))))
        (command-execute 'handle-focus-out)
        (command-execute 'handle-focus-in))
      (should (equal '(in out) calls))
      (should (selection-batch-active-p))
      (should (equal before (selection-first-current-snapshot)))
      ;; An ordinary unspecified native command still takes ownership.
      (command-execute 'ignore)
      (should-not (selection-batch-active-p))
      (should (eq selection-first--state 'normal)))))

(ert-deftest selection-first-plural-frontend-alias-retains-atomic-semantics ()
  (unwind-protect
      (progn
        (defalias 'selection-first-test--delete-alias #'selection-first-delete)
        (selection-first-test--with-buffer "aa aa"
          (selection-first-test--select 1 3)
          (selection-first-gather-same-all)
          (command-execute 'selection-first-test--delete-alias)
          (should (equal " " (buffer-string)))
          (should (selection-batch-active-p))))
    (fmakunbound 'selection-first-test--delete-alias)))

(ert-deftest selection-first-invalid-command-preserves-plural-session ()
  (selection-first-test--with-buffer "aa aa"
    (selection-first-test--select 1 3)
    (selection-first-gather-same-all)
    (let ((before (selection-first-current-snapshot)))
      (should-error (command-execute 42) :type 'wrong-type-argument)
      (should (selection-batch-active-p))
      (should (equal before (selection-first-current-snapshot))))))

(ert-deftest selection-first-unowned-prefix-preserves-native-command-loop ()
  (let* ((window (selected-window))
         (old (window-buffer window))
         (buffer (generate-new-buffer " *selection-first-prefix-fallback*"))
         (map (make-sparse-keymap)))
    (define-key map (kbd "z e") #'selection-first-test--native-prefix-target)
    (unwind-protect
        (progn
          (set-window-buffer window buffer)
          (with-current-buffer buffer
            (use-local-map map)
            (insert "aa aa")
            (selection-first-mode 1)
            (let ((selection-first-test--native-observation nil))
              (execute-kbd-macro (kbd "z e"))
              (should (equal
                       '(:argument 1 :state normal
                         :this selection-first-test--native-prefix-target
                         :real selection-first-test--native-prefix-target
                         :keys [122 101]
                         :region nil)
                       selection-first-test--native-observation))
              (selection-first-test--select 1 3)
              (selection-first-gather-same-all)
              (setq selection-first-test--native-observation nil)
              (execute-kbd-macro (kbd "z e"))
              (should (equal
                       '(:argument 1 :state normal
                         :this selection-first-test--native-prefix-target
                         :real selection-first-test--native-prefix-target
                         :keys [122 101]
                         :region (1 . 3))
                       selection-first-test--native-observation))
              (should-not (selection-batch-active-p)))
            (should (eq selection-first--state 'normal))))
      (set-window-buffer window old)
      (when (buffer-live-p buffer)
        (with-current-buffer buffer
          (selection-first-mode -1))
        (kill-buffer buffer)))))

(ert-deftest selection-first-normal-map-wins-real-key-resolution ()
  (let* ((window (selected-window))
         (old (window-buffer window))
         (buffer (generate-new-buffer " *selection-first-key-resolution*")))
    (unwind-protect
        (progn
          (set-window-buffer window buffer)
          (with-current-buffer buffer
            (fundamental-mode)
            (selection-first-mode 1)
            (should (advice-member-p #'selection-first--around-command-execute
                                     #'command-execute))
            (should (eq (key-binding (kbd "n")) #'selection-first-forward-char))
            (should (eq (key-binding (kbd "a")) #'selection-first-append))
            (should (keymapp (key-binding (kbd "z"))))
            (should (commandp (key-binding (kbd "z w"))))
            (should (eq (key-binding (kbd "C-k")) #'kill-line))
            (insert "abc")
            (goto-char (point-min))
            (execute-kbd-macro (kbd "C-k"))
            (should (equal "" (buffer-string)))))
      (set-window-buffer window old)
      (kill-buffer buffer))))

(ert-deftest selection-first-line-motion-runs-through-real-command-loop ()
  (let* ((window (selected-window))
         (old (window-buffer window))
         (buffer (generate-new-buffer " *selection-first-line-command-loop*")))
    (unwind-protect
        (progn
          (set-window-buffer window buffer)
          (with-current-buffer buffer
            (fundamental-mode)
            (insert "abcd\nx\nwxyz\n")
            (selection-first-mode 1)
            (selection-first-install-ranges '((a 4 4)) 'a)
            (let ((last-command 'ignore))
              (execute-kbd-macro (kbd "s s t"))
              (should (eq last-command #'selection-first-previous-line)))
            (should (equal '((0 7 7)) (selection-first-test--triples)))))
      (set-window-buffer window old)
      (when (buffer-live-p buffer)
        (kill-buffer buffer)))))

(ert-deftest selection-first-incremental-gather-runs-through-command-loop ()
  (let* ((window (selected-window))
         (old (window-buffer window))
         (buffer (generate-new-buffer " *selection-first-gather-command-loop*")))
    (unwind-protect
        (progn
          (set-window-buffer window buffer)
          (with-current-buffer buffer
            (fundamental-mode)
            (insert "aa x aa y aa")
            (selection-first-mode 1)
            (selection-first-install-ranges '((a 1 3)) 'a)
            (execute-kbd-macro (kbd "SPC n SPC n"))
            (should (equal '((0 1 3)
                             ("occurrence-0" 6 8)
                             ("occurrence-1" 11 13))
                           (selection-first-test--triples)))
            (should (equal "occurrence-1"
                           (selection-batch-snapshot-primary-id
                            (selection-first-current-snapshot))))))
      (set-window-buffer window old)
      (when (buffer-live-p buffer)
        (kill-buffer buffer)))))

(ert-deftest selection-first-selection-history-runs-through-command-loop ()
  (let* ((window (selected-window))
         (old (window-buffer window))
         (buffer (generate-new-buffer " *selection-first-history-command-loop*")))
    (unwind-protect
        (progn
          (set-window-buffer window buffer)
          (with-current-buffer buffer
            (fundamental-mode)
            (insert "aa x aa y aa")
            (selection-first-mode 1)
            (selection-first-install-ranges '((a 1 3)) 'a)
            (execute-kbd-macro (kbd "SPC n SPC n SPC u"))
            (should (equal '((0 1 3) ("occurrence-0" 6 8))
                           (selection-first-test--triples)))
            (execute-kbd-macro (kbd "SPC U"))
            (should (equal '((0 1 3)
                             ("occurrence-0" 6 8)
                             ("occurrence-1" 11 13))
                           (selection-first-test--triples)))
            (should (equal "aa x aa y aa" (buffer-string)))))
      (set-window-buffer window old)
      (when (buffer-live-p buffer)
        (kill-buffer buffer)))))

(ert-deftest selection-first-plural-motion-is-all-or-nothing-at-boundary ()
  (selection-first-test--with-buffer "abc"
    (selection-first-install-ranges '((a 1 2) (b 3 4)) 'a)
    (let ((before (selection-first-test--triples)))
      (should-error (selection-first-forward-char) :type 'user-error)
      (should (equal before (selection-first-test--triples))))))

(ert-deftest selection-first-normal-predicate-requires-enabled-mode ()
  (with-temp-buffer
    (selection-first--set-state 'normal)
    (should (eq selection-first--state 'normal))
    (should-not selection-first--normal-active)))

(ert-deftest selection-first-foreign-session-is-collapsed-before-current-buffer-use ()
  (let ((a (generate-new-buffer " *selection-first-a*"))
        (b (generate-new-buffer " *selection-first-b*")))
    (unwind-protect
        (progn
          (with-current-buffer a
            (insert "aa aa")
            (selection-first-mode 1)
            (selection-first-test--select 1 3)
            (selection-first-gather-same-all)
            (should (selection-batch-active-p)))
          (with-current-buffer b
            (insert "bb")
            (goto-char 2)
            (selection-first-mode 1)
            (let ((snapshot (selection-first-current-snapshot)))
              (should (eq b (selection-batch-snapshot-buffer snapshot)))
              (should (= 1 (length (selection-batch-snapshot-selections snapshot))))))
          (should-not (selection-batch-active-p))
          (with-current-buffer a
            (should mark-active)
            (should (equal '(1 . 3) (cons (region-beginning) (region-end))))))
      (when selection-batch--session
        (with-current-buffer (selection-batch--session-buffer selection-batch--session)
          (selection-batch-collapse)))
      (kill-buffer a)
      (kill-buffer b))))

(ert-deftest selection-first-failed-singleton-operation-demotes-created-session ()
  (selection-first-test--with-buffer "abc"
    (selection-first-test--select 1 2)
    (let ((selection-batch-register nil))
      (should-error (selection-first-paste) :type 'user-error))
    (should-not (selection-batch-active-p))
    (should mark-active)
    (should (equal '(1 . 2) (cons (region-beginning) (region-end))))))

(ert-deftest selection-first-native-once-restores-source-not-destination-state ()
  (let ((source (generate-new-buffer " *selection-first-source*"))
        (destination (generate-new-buffer " *selection-first-destination*")))
    (unwind-protect
        (progn
          (with-current-buffer source
            (insert "a")
            (selection-first-mode 1)
            (selection-first-native-once
             (lambda ()
               (interactive)
               (set-buffer destination))))
          (with-current-buffer source
            (should (eq selection-first--state 'normal))
            (should selection-first--normal-active))
          (with-current-buffer destination
            (should-not selection-first--state)
            (should-not selection-first--normal-active)))
      (kill-buffer source)
      (kill-buffer destination))))

(ert-deftest selection-first-rejects-foreign-singleton-snapshot ()
  (let ((source (generate-new-buffer " *selection-first-snapshot-source*"))
        (destination (generate-new-buffer " *selection-first-snapshot-destination*"))
        snapshot)
    (unwind-protect
        (progn
          (with-current-buffer source
            (insert "abc")
            (goto-char 2)
            (setq snapshot (selection-first-current-snapshot)))
          (with-current-buffer destination
            (insert "xyz")
            (goto-char 3)
            (should-error (selection-first-install-snapshot snapshot)
                          :type 'user-error)
            (should (= 3 (point)))
            (should-not mark-active)))
      (kill-buffer source)
      (kill-buffer destination))))

(ert-deftest selection-first-interactive-singleton-replace-uses-native-reader ()
  (selection-first-test--with-buffer "abc"
    (selection-first-test--select 1 2)
    (let ((native-calls 0)
          (batch-calls 0))
      (cl-letf (((symbol-function 'read-string)
                 (lambda (&rest _)
                   (cl-incf native-calls)
                   "X"))
                ((symbol-function 'selection-batch-read-string)
                 (lambda (&rest _)
                   (cl-incf batch-calls)
                   (ert-fail "singleton prompt used session reader"))))
        (call-interactively #'selection-first-replace))
      (should (= native-calls 1))
      (should (= batch-calls 0))
      (should (equal "Xbc" (buffer-string)))
      (should-not (selection-batch-active-p)))))

(ert-deftest selection-first-interactive-singleton-replace-quit-is-no-op ()
  (selection-first-test--with-buffer "abc"
    (selection-first-test--select 1 2)
    (let ((before (selection-first-current-snapshot))
          (quit-seen nil))
      (cl-letf (((symbol-function 'read-string)
                 (lambda (&rest _) (signal 'quit nil))))
        (condition-case nil
            (call-interactively #'selection-first-replace)
          (quit (setq quit-seen t))))
      (should quit-seen)
      (should (equal "abc" (buffer-string)))
      (should-not (selection-batch-active-p))
      (should (equal before (selection-first-current-snapshot))))))

(ert-deftest selection-first-interactive-plural-replace-uses-safe-reader ()
  (selection-first-test--with-buffer "aa aa"
    (selection-first-test--select 1 3)
    (selection-first-gather-same-all)
    (let ((native-calls 0)
          (batch-calls 0))
      (cl-letf (((symbol-function 'read-string)
                 (lambda (&rest _)
                   (cl-incf native-calls)
                   (ert-fail "plural prompt bypassed safe reader")))
                ((symbol-function 'selection-batch-read-string)
                 (lambda (&rest _)
                   (cl-incf batch-calls)
                   "X")))
        (call-interactively #'selection-first-replace))
      (should (= native-calls 0))
      (should (= batch-calls 1))
      (should (equal "X X" (buffer-string))))))

(ert-deftest selection-first-native-key-once-resolves-under-passthrough-state ()
  (selection-first-test--with-buffer "abc"
    (let ((seen-state nil)
          (calls 0))
      (cl-letf (((symbol-function 'read-key-sequence)
                 (lambda (&rest _)
                   (setq seen-state selection-first--state)
                   (kbd "C-e")))
                ((symbol-function 'key-binding)
                 (lambda (&rest _)
                   (lambda ()
                     (interactive)
                     (cl-incf calls)
                     (goto-char (point-max))))))
        (selection-first-native-key-once))
      (should (eq seen-state 'passthrough))
      (should (= calls 1))
      (should (= (point) (point-max)))
      (should (eq selection-first--state 'normal)))))

(ert-deftest selection-first-grammar-drives-map-guard-and-help ()
  (dolist (entry selection-first--grammar)
    (pcase-let ((`(,key ,command ,_category ,_description) entry))
      (should (eq (lookup-key selection-first-normal-map (kbd key)) command))
      (should (memq command selection-first--normal-commands))))
  (with-temp-buffer
    (let ((standard-output (current-buffer)))
      (selection-first--print-help)
      (goto-char (point-min))
      (should (search-forward "SPC a" nil t))
      (goto-char (point-min))
      (should (search-forward "]" nil t))
      (should (search-forward "Next primary" nil t))
      (should (search-forward "Native key sequence" nil t)))))

(ert-deftest selection-first-lighter-shows-state-and-cardinality ()
  (selection-first-test--with-buffer "aa aa"
    (should (equal " Sel N:1" (selection-first--lighter)))
    (selection-first-test--select 1 3)
    (selection-first-gather-same-all)
    (should (equal " Sel N:1/2" (selection-first--lighter)))
    (selection-first-primary-next)
    (should (equal " Sel N:2/2" (selection-first--lighter)))
    (selection-first-insert)
    (should (equal " Sel BI:2/2" (selection-first--lighter)))
    (selection-first-exit-batch-insert)
    (selection-first-collapse)
    (selection-first-insert)
    (should (equal " Sel I" (selection-first--lighter)))
    (selection-first-exit-insert)))

(ert-deftest selection-first-grammar-reinitialization-replaces-active-map ()
  (let ((original-grammar selection-first--grammar)
        (old-map selection-first-normal-map))
    (unwind-protect
        (progn
          (setq selection-first--grammar
                (append original-grammar
                        '(("z" ignore "Test" "Reload sentinel"))))
          (selection-first--initialize-grammar-state)
          (should-not (eq old-map selection-first-normal-map))
          (should (eq (lookup-key selection-first-normal-map (kbd "z"))
                      #'ignore))
          (should (eq (lookup-key selection-batch--transaction-map (kbd "z"))
                      #'ignore))
          (should (memq #'ignore selection-first--normal-commands))
          (should (eq (cdar selection-first--emulation-alist)
                      selection-first-normal-map)))
      (setq selection-first--grammar original-grammar)
      (selection-first--initialize-grammar-state))
    (should-not (lookup-key selection-batch--transaction-map (kbd "z")))))

(ert-deftest selection-first-native-handoff-disables-ineligible-source ()
  (selection-first-test--with-buffer "abc"
    (selection-first-native-once
     (lambda ()
       (interactive)
       (setq buffer-read-only t)))
    (should buffer-read-only)
    (should-not selection-first-mode)
    (should-not selection-first--state)
    (should-not selection-first--normal-active)))

(ert-deftest selection-first-gather-regexp-grammar-and-help ()
  (should (eq (lookup-key selection-first-normal-map (kbd "g"))
              #'selection-first-gather-regexp))
  (with-temp-buffer
    (let ((standard-output (current-buffer)))
      (selection-first--print-help)
      (should (string-match-p
               "g[[:space:]]+Gather[[:space:]]+Gather regexp matches in accessible text"
               (buffer-string))))))

(ert-deftest selection-first-gather-regexp-singleton-and-plural-history ()
  (selection-first-test--with-buffer "foo xx foo"
    (selection-first-test--select 1 4)
    (let ((before (selection-first-current-snapshot)))
      (selection-first-gather-regexp "xx")
      (should (equal '((0 5 7)) (selection-first-test--triples)))
      (should-not (selection-batch-active-p))
      (should (= 1 (length selection-first--selection-history)))
      (should (equal before (car selection-first--selection-history))))
    (selection-first-gather-regexp "foo")
    (should (equal '((0 1 4) (1 8 11)) (selection-first-test--triples)))
    (should (selection-batch-active-p))
    (should (= 2 (length selection-first--selection-history)))))

(ert-deftest selection-first-gather-regexp-no-result-is-atomic ()
  (selection-first-test--with-buffer "foo xx foo"
    (selection-first-install-ranges '((a 1 4) (b 8 11)) 'a)
    (selection-first-reverse)
    (let ((before (selection-first-test--selection-state)))
      (should-error (selection-first-gather-regexp "absent") :type 'user-error)
      (should (equal before (selection-first-test--selection-state))))))

(ert-deftest selection-first-gather-regexp-dispatches-through-real-command-loop ()
  (selection-first-test--with-buffer "foo xx foo"
    (save-window-excursion
      (switch-to-buffer (current-buffer))
      (execute-kbd-macro (kbd "g f o o RET")))
    (should (equal '((0 1 4) (1 8 11)) (selection-first-test--triples)))
    (should (= 1 (length selection-first--selection-history)))))

(ert-deftest selection-first-split-lines-grammar-and-help ()
  (should (eq (lookup-key selection-first-normal-map (kbd "l"))
              #'selection-first-split-lines))
  (with-temp-buffer
    (let ((standard-output (current-buffer)))
      (selection-first--print-help)
      (should (string-match-p
               "l[[:space:]]+Selection[[:space:]]+Split selections into logical lines"
               (buffer-string))))))

(ert-deftest selection-first-split-lines-singleton-and-plural-history ()
  (selection-first-test--with-buffer "aa\nbb xx\nyy"
    (selection-first-test--select 1 6)
    (selection-first-split-lines)
    (should (equal '((0 1 3) ("split-0" 4 6))
                   (selection-first-test--triples)))
    (should (= 1 (length selection-first--selection-history)))
    (selection-first-install-ranges '((a 1 6) (b 11 7)) 'b)
    (setq selection-first--selection-history nil)
    (selection-first-split-lines)
    (should (equal '((a 1 3) ("split-0" 4 6)
                     (b 9 7) ("split-1" 11 10))
                   (selection-first-test--triples)))
    (should (= 1 (length selection-first--selection-history)))
    (should (eq 'b (selection-batch-snapshot-primary-id
                    (selection-first-current-snapshot))))))

(ert-deftest selection-first-split-lines-failure-is-atomic ()
  (selection-first-test--with-buffer "aa\nbb"
    (selection-first-install-ranges '((a 1 3) (b 4 6)) 'a)
    (selection-first-reverse)
    (let ((before (selection-first-test--selection-state)))
      (cl-letf (((symbol-function 'selection-batch-transform-split-lines)
                 (lambda (_snapshot) (user-error "injected split failure"))))
        (should-error (selection-first-split-lines) :type 'user-error))
      (should (equal before (selection-first-test--selection-state))))))

(ert-deftest selection-first-split-lines-dispatches-through-real-command-loop ()
  (selection-first-test--with-buffer "aa\nbb"
    (selection-first-test--select 1 6)
    (save-window-excursion
      (switch-to-buffer (current-buffer))
      (execute-kbd-macro (kbd "l")))
    (should (equal '((0 1 3) ("split-0" 4 6))
                   (selection-first-test--triples)))
    (should (= 1 (length selection-first--selection-history)))))

(ert-deftest selection-first-merge-overlapping-grammar-and-help ()
  (should (eq (lookup-key selection-first-normal-map (kbd "m"))
              #'selection-first-merge-overlapping))
  (with-temp-buffer
    (let ((standard-output (current-buffer)))
      (selection-first--print-help)
      (should (string-match-p
               "m[[:space:]]+Selection[[:space:]]+Merge overlapping selections"
               (buffer-string))))))

(ert-deftest selection-first-merge-overlapping-delegates-to-pure-transform ()
  (let (seen)
    (cl-letf (((symbol-function 'selection-first--apply-transform)
               (lambda (transform &rest arguments)
                 (setq seen (cons transform arguments))
                 'merged)))
      (should (eq 'merged (selection-first-merge-overlapping))))
    (should (equal (list #'selection-batch-transform-merge) seen))))

(ert-deftest selection-first-merge-overlapping-singleton-and-adjacent-plural-noop ()
  (selection-first-test--with-buffer "abcdef"
    (selection-first-test--select 1 3)
    (selection-first-merge-overlapping)
    (should (equal '((0 1 3)) (selection-first-test--triples)))
    (should-not selection-first--selection-history)
    (selection-first-install-ranges '((a 1 3) (b 3 5)) 'a)
    (selection-first-merge-overlapping)
    (should (equal '((a 1 3) (b 3 5)) (selection-first-test--triples)))
    (should-not selection-first--selection-history)))

(ert-deftest selection-first-merge-overlapping-failure-is-atomic ()
  (selection-first-test--with-buffer "abcdef"
    (selection-first-install-ranges '((a 1 3) (b 4 6)) 'a)
    (selection-first-reverse)
    (let ((before (selection-first-test--selection-state)))
      (cl-letf (((symbol-function 'selection-batch-transform-merge)
                 (lambda (_snapshot) (user-error "injected merge failure"))))
        (should-error (selection-first-merge-overlapping) :type 'user-error))
      (should (equal before (selection-first-test--selection-state))))))

(ert-deftest selection-first-merge-overlapping-dispatches-through-real-command-loop ()
  (selection-first-test--with-buffer "abcdef"
    (selection-first-install-ranges '((a 1 3) (b 3 5)) 'a)
    (save-window-excursion
      (switch-to-buffer (current-buffer))
      (execute-kbd-macro (kbd "m")))
    (should (equal '((a 1 3) (b 3 5)) (selection-first-test--triples)))
    (should-not selection-first--selection-history)))

(ert-deftest selection-first-case-grammar-and-help ()
  (dolist (entry '(("U" selection-first-uppercase "Uppercase selections")
                   ("M-l" selection-first-lowercase "Lowercase selections")
                   ("M-c" selection-first-capitalize "Capitalize selections")))
    (should (eq (lookup-key selection-first-normal-map (kbd (car entry)))
                (cadr entry)))
    (with-temp-buffer
      (let ((standard-output (current-buffer)))
        (selection-first--print-help)
        (should (string-match-p (nth 2 entry) (buffer-string)))))))

(ert-deftest selection-first-case-commands-use-batch-boundary ()
  (dolist (entry '((selection-first-uppercase selection-batch-uppercase)
                   (selection-first-lowercase selection-batch-lowercase)
                   (selection-first-capitalize selection-batch-capitalize)))
    (let (seen)
      (cl-letf (((symbol-function 'selection-first--call-batch-command)
                 (lambda (&rest arguments) (setq seen arguments) 'changed)))
        (should (eq 'changed (funcall (car entry)))))
      (should (equal (list (cadr entry) t t) seen)))))

(ert-deftest selection-first-case-singleton-and-plural-clear-history-after-success ()
  (dolist (entry '((selection-first-uppercase "ab CD" "AB CD" "AB CD")
                   (selection-first-lowercase "AB cd" "ab cd" "ab cd")
                   (selection-first-capitalize "ab CD" "Ab CD" "Ab Cd")))
    (selection-first-test--with-buffer (nth 1 entry)
      (selection-first-test--select 1 3)
      (selection-first-reverse)
      (funcall (car entry))
      (should (equal (nth 2 entry) (buffer-string)))
      (should-not selection-first--selection-history)
      (should-not (selection-batch-active-p)))
    (selection-first-test--with-buffer (nth 1 entry)
      (selection-first-install-ranges '((a 1 3) (b 4 6)) 'a)
      (selection-first-reverse)
      (funcall (car entry))
      (should (equal (nth 3 entry) (buffer-string)))
      (should-not selection-first--selection-history)
      (should (selection-batch-active-p)))))

(ert-deftest selection-first-case-failure-preserves-text-selection-and-history ()
  (dolist (entry '((selection-first-uppercase selection-batch-uppercase)
                   (selection-first-lowercase selection-batch-lowercase)
                   (selection-first-capitalize selection-batch-capitalize)))
    (selection-first-test--with-buffer "ab CD"
      (selection-first-install-ranges '((a 1 3) (b 4 6)) 'a)
      (selection-first-reverse)
      (let ((before (selection-first-test--selection-state))
            (text (buffer-string)))
        (cl-letf (((symbol-function (cadr entry))
                   (lambda () (user-error "injected case failure"))))
          (should-error (funcall (car entry)) :type 'user-error))
        (should (equal text (buffer-string)))
        (should (equal before (selection-first-test--selection-state)))))))

(ert-deftest selection-first-case-commands-dispatch-through-real-command-loop ()
  (dolist (entry '(("U" "ab CD" "AB CD")
                   ("M-l" "AB cd" "ab cd")
                   ("M-c" "ab CD" "Ab Cd")))
    (selection-first-test--with-buffer (nth 1 entry)
      (selection-first-install-ranges '((a 1 3) (b 4 6)) 'a)
      (selection-first-reverse)
      (save-window-excursion
        (switch-to-buffer (current-buffer))
        (execute-kbd-macro (kbd (car entry))))
      (should (equal (nth 2 entry) (buffer-string)))
      (should-not selection-first--selection-history))))

(ert-deftest selection-first-case-read-only-failure-rolls-back-text-and-frontend-state ()
  (dolist (command '(selection-first-uppercase selection-first-lowercase
                     selection-first-capitalize))
    (selection-first-test--with-buffer "ab CD"
      (selection-first-install-ranges '((a 1 3) (b 4 6)) 'a)
      (selection-first-reverse)
      (add-text-properties 4 6 '(read-only t))
      (let ((before (selection-first-test--selection-state))
            (text (buffer-string)))
        ;; The transactional preflight deliberately converts the low-level
        ;; text property failure into a stable user-facing error.
        (should-error (funcall command) :type 'user-error)
        (should (equal text (buffer-string)))
        (should (equal before (selection-first-test--selection-state)))))))

(ert-deftest selection-first-task8-grammar-help-and-dogfood-slots ()
  (dolist (entry '(("h" selection-first-line-beginning)
                   ("H" selection-first-line-beginning-extend)
                   ("e" selection-first-line-end)
                   ("E" selection-first-line-end-extend)
                   ("v" selection-first-whole-line)
                   ("V" selection-first-whole-line-with-newline)
                   ("%" selection-first-whole-buffer)
                   ("M-;" selection-first-collapse-cursors)
                   ("M-m" selection-first-merge-contiguous)
                   ("," selection-first-keep-primary)
                   ("M-," selection-first-drop-primary)))
    (should (eq (lookup-key selection-first-normal-map (kbd (car entry)))
                (cadr entry))))
  (with-temp-buffer
    (let ((standard-output (current-buffer)))
      (selection-first--print-help)
      (dolist (description '("logical line beginning" "including newline"
                             "accessible buffer" "directed cursors"
                             "Keep only primary" "Drop primary"))
        (should (string-match-p description (buffer-string)))))))

(ert-deftest selection-first-task8-line-shapes-singleton-plural-and-unicode ()
  (selection-first-test--with-buffer "αβ\nlast"
    (selection-first-test--select 2 2)
    (selection-first-line-beginning)
    (should (equal '((0 2 1)) (selection-first-test--triples)))
    (selection-first-selection-undo)
    (selection-first-line-end-extend)
    (should (equal '((0 2 3)) (selection-first-test--triples)))
    (selection-first-whole-line-with-newline)
    (should (equal '((0 1 4)) (selection-first-test--triples)))
    (should (= 2 (length selection-first--selection-history))))
  (selection-first-test--with-buffer "aa\nbb"
    (selection-first-install-ranges '((a 1 2) (b 6 4)) 'b)
    (selection-first-whole-line)
    (should (equal '((a 1 3) (b 6 4)) (selection-first-test--triples)))
    (should (eq 'b (selection-batch-snapshot-primary-id
                    (selection-first-current-snapshot))))))

(ert-deftest selection-first-task8-whole-buffer-obeys-narrowing-and-direction ()
  (selection-first-test--with-buffer "xx\nαβ\nzz"
    (narrow-to-region 4 7)
    (selection-first-install-ranges '((a 5 4) (b 6 7)) 'a)
    (selection-first-whole-buffer)
    (should-not (selection-batch-active-p))
    (should (equal '((0 7 4)) (selection-first-test--triples)))
    (should (= 1 (length selection-first--selection-history)))))

(ert-deftest selection-first-task8-collapse-duplicate-and-sole-drop-are-atomic ()
  (selection-first-test--with-buffer "abcdef"
    (selection-first-install-ranges '((a 1 3) (b 5 3) (c 6 7)) 'b)
    (selection-first-reverse)
    (selection-first-reverse)
    (let ((before (selection-first-test--selection-state)))
      (should-error (selection-first-collapse-cursors) :type 'user-error)
      (should (equal before (selection-first-test--selection-state)))))
  (selection-first-test--with-buffer "abc"
    (selection-first-test--select 1 2)
    (selection-first-reverse)
    (let ((before (selection-first-test--selection-state)))
      (should-error (selection-first-drop-primary) :type 'user-error)
      (should (equal before (selection-first-test--selection-state))))))

(ert-deftest selection-first-task8-primary-and-contiguous-transforms ()
  (selection-first-test--with-buffer "abcdef"
    (selection-first-install-ranges '((a 1 3) (b 3 5) (c 5 7)) 'c)
    (selection-first-merge-contiguous)
    (should (equal '((0 1 7)) (selection-first-test--triples)))
    (selection-first-selection-undo)
    (selection-first-drop-primary)
    (should (equal '((a 1 3) (b 3 5)) (selection-first-test--triples)))
    (should (eq 'a (selection-batch-snapshot-primary-id
                    (selection-first-current-snapshot))))
    (selection-first-keep-primary)
    (should-not (selection-batch-active-p))
    (should (equal '((0 1 3)) (selection-first-test--triples)))))

(ert-deftest selection-first-task8-real-command-loop-dispatch ()
  (dolist (case '(("h" ((0 2 1)))
                  ("e" ((0 2 3)))
                  ("v" ((0 1 3)))
                  ("V" ((0 1 4)))
                  ("%" ((0 1 8)))))
    (selection-first-test--with-buffer "αβ\nlast"
      (selection-first-test--select 2 2)
      (save-window-excursion
        (switch-to-buffer (current-buffer))
        (execute-kbd-macro (kbd (car case))))
      (should (equal (cadr case) (selection-first-test--triples)))))
  (selection-first-test--with-buffer "abcdef"
    (selection-first-install-ranges '((a 1 2) (b 4 3)) 'a)
    (save-window-excursion
      (switch-to-buffer (current-buffer))
      (execute-kbd-macro (kbd "M-;")))
    (should (equal '((a 2 2) (b 3 3)) (selection-first-test--triples)))))

(ert-deftest selection-first-canonical-grammar-is-unique-and-prefix-consistent ()
  (let ((entries selection-first--grammar) seen)
    (dolist (entry entries)
      (let* ((key (car entry)) (vector (vconcat (kbd key))))
        (should-not (member vector seen))
        (push vector seen)
        (should (eq (lookup-key selection-first-normal-map vector) (cadr entry)))))
    (dolist (left entries)
      (dolist (right entries)
        (unless (eq left right)
          (let ((a (vconcat (kbd (car left)))) (b (vconcat (kbd (car right)))))
            (when (and (< (length a) (length b))
                       (equal a (cl-subseq b 0 (length a))))
              (ert-fail (format "Grammar command %s prefixes %s"
                                (car left) (car right))))))))))

(ert-deftest selection-first-task9-find-till-singleton-and-plural ()
  (selection-first-test--with-buffer "a1x2x3"
    (selection-first-test--select 1 2)
    (selection-first-find-forward ?x)
    (should (equal '((0 1 4)) (selection-first-test--triples)))
    (selection-first-till-forward ?x)
    (should (equal '((0 3 5)) (selection-first-test--triples))))
  (selection-first-test--with-buffer "a1x2x3--a4x5x6"
    (selection-first-install-ranges '((a 1 2) (b 9 10)) 'b)
    (selection-first-find-forward ?x)
    (should (equal '((a 1 4) (b 9 12)) (selection-first-test--triples)))
    (should (eq 'b (selection-batch-snapshot-primary-id
                    (selection-first-current-snapshot))))))

(ert-deftest selection-first-task9-backward-find-till-and-extend-retains-anchor ()
  (selection-first-test--with-buffer "a1x2x3"
    (selection-first-test--select 7 7)
    (selection-first-find-backward ?x)
    (should (equal '((0 7 5)) (selection-first-test--triples)))
    (selection-first-till-backward-extend ?x)
    (should (equal '((0 7 4)) (selection-first-test--triples))))
  (selection-first-test--with-buffer "a1x2x3"
    (selection-first-test--select 2 2)
    (selection-first-find-forward-extend ?x)
    (should (equal '((0 2 4)) (selection-first-test--triples)))
    (selection-first-till-forward-extend ?x)
    (should (equal '((0 2 5)) (selection-first-test--triples)))))

(ert-deftest selection-first-matching-pair-command-loop-direction-extend-and-history ()
  (dolist (case '((")" 1 1 ((0 3 6)))
                  ("(" 8 8 ((0 6 3)))
                  ("M-)" 1 2 ((0 1 6)))
                  ("M-(" 8 8 ((0 8 3)))))
    (pcase-let ((`(,keys ,anchor ,cursor ,expected) case))
      (selection-first-test--with-buffer "x (a) y"
        (selection-first-test--select anchor cursor)
        (let ((before-text (buffer-string))
              (before-undo (copy-tree buffer-undo-list)))
          (save-window-excursion
            (switch-to-buffer (current-buffer))
            (execute-kbd-macro (kbd keys)))
          (should (equal expected (selection-first-test--triples)))
          (should (= 1 (length selection-first--selection-history)))
          (should (equal before-text (buffer-string)))
          (should (equal before-undo buffer-undo-list)))))))

(ert-deftest selection-first-task9-missing-target-and-overlap-are-atomic ()
  (selection-first-test--with-buffer "x--x"
    (selection-first-install-ranges '((a 1 2) (b 4 5)) 'a)
    (let ((before (selection-first-test--selection-state)))
      (should-error (selection-first-find-forward ?x) :type 'user-error)
      (should (equal before (selection-first-test--selection-state)))))
  (selection-first-test--with-buffer "a-x-x"
    (selection-first-install-ranges '((a 1 2) (b 3 4)) 'a)
    (let ((before (selection-first-test--selection-state)))
      (should-error (selection-first-find-forward ?x) :type 'user-error)
      (should (equal before (selection-first-test--selection-state))))))

(ert-deftest selection-first-task9-repeat-is-position-free-success-only-and-history-owned ()
  (selection-first-test--with-buffer "a-x-a-x-a"
    (selection-first-test--select 1 2)
    (selection-first-find-forward ?x)
    (let ((recipe (copy-tree selection-first--last-find-recipe))
          (history-length (length selection-first--selection-history)))
      (should (equal '(:character 120 :direction forward :inclusive t :extend nil
                       :count 1)
                     recipe))
      (should-not (cl-some (lambda (value)
                            (or (bufferp value) (markerp value) (overlayp value)))
                          recipe))
      (selection-first-repeat-find)
      (should (equal '((0 3 8)) (selection-first-test--triples)))
      (should (= (1+ history-length)
                 (length selection-first--selection-history)))
      (let ((after-success (selection-first-current-snapshot)))
        (should-error (selection-first-repeat-find) :type 'user-error)
        (should (equal after-success (selection-first-current-snapshot)))
        (should (equal recipe selection-first--last-find-recipe))))))

(ert-deftest selection-first-task9-failed-direct-find-does-not-replace-recipe ()
  (selection-first-test--with-buffer "a-x"
    (selection-first-test--select 1 2)
    (selection-first-find-forward ?x)
    (let ((recipe (copy-tree selection-first--last-find-recipe))
          (before (selection-first-test--selection-state)))
      (should-error (selection-first-find-forward ?q) :type 'user-error)
      (should (equal recipe selection-first--last-find-recipe))
      (should (equal before (selection-first-test--selection-state))))))

(ert-deftest selection-first-task9-prompt-quit-is-atomic-and-uses-safe-reader ()
  (selection-first-test--with-buffer "a-x"
    (selection-first-install-ranges '((a 1 2) (b 3 4)) 'a)
    (let ((before (selection-first-test--selection-state)) calls)
      (cl-letf (((symbol-function 'selection-batch-safe-prompt)
                 (lambda (&rest _arguments)
                   (setq calls (1+ (or calls 0)))
                   (signal 'quit nil))))
        (let (caught)
          (condition-case nil
              (call-interactively #'selection-first-find-forward)
            (quit (setq caught t)))
          (should caught)))
      (should (= calls 1))
      (should (equal before (selection-first-test--selection-state)))
      (should-not selection-first--last-find-recipe))))

(ert-deftest selection-first-task9-real-command-loop-covers-every-family ()
  (dolist (case '(("f x" 2 2 ((0 2 4)))
                  ("F x" 2 2 ((0 2 4)))
                  ("C-f x" 2 2 ((0 2 3)))
                  ("C-S-f x" 2 2 ((0 2 3)))
                  ("M-f x" 7 7 ((0 7 5)))
                  ("M-F x" 7 7 ((0 7 5)))
                  ("C-M-f x" 7 7 ((0 7 6)))
                  ("C-M-S-f x" 7 7 ((0 7 6)))))
    (selection-first-test--with-buffer "a1x2x3"
      (selection-first-test--select (nth 1 case) (nth 2 case))
      (save-window-excursion
        (switch-to-buffer (current-buffer))
        (execute-kbd-macro (kbd (car case))))
      (should (equal (nth 3 case) (selection-first-test--triples)))))
  (selection-first-test--with-buffer "a-x-a-x"
    (selection-first-test--select 1 2)
    (save-window-excursion
      (switch-to-buffer (current-buffer))
      (execute-kbd-macro (kbd "f x M-.")))
    (should (equal '((0 3 8)) (selection-first-test--triples)))))

(ert-deftest selection-first-task11-counted-character-one-and-many ()
  (selection-first-test--with-buffer "abcdefghijklmnop"
    (selection-first-install-ranges '((a 1 2) (b 4 5)) 'b)
    (selection-first-forward-char 1)
    (should (equal '((a 2 3) (b 5 6)) (selection-first-test--triples)))
    (should (= 1 (length selection-first--selection-history)))
    (selection-first-forward-char 3)
    (should (equal '((a 5 6) (b 8 9)) (selection-first-test--triples)))
    (should (= 2 (length selection-first--selection-history)))
    (selection-first-backward-char 2)
    (should (equal '((a 4 3) (b 7 6)) (selection-first-test--triples)))
    (should (eq 'b (selection-batch-snapshot-primary-id
                    (selection-first-current-snapshot))))))

(ert-deftest selection-first-task11-counted-character-atomic-boundary-and-count-validation ()
  (dolist (count '(0 -1 bad 1.5))
    (selection-first-test--with-buffer "abc"
      (selection-first-test--select 1 2)
      (let ((before (selection-first-test--selection-state)))
        (should-error (selection-first-forward-char count) :type 'user-error)
        (should (equal before (selection-first-test--selection-state))))))
  (selection-first-test--with-buffer "abcdef"
    (selection-first-install-ranges '((a 1 2) (b 5 6)) 'a)
    (let ((before (selection-first-test--selection-state)))
      (should-error (selection-first-forward-char 2) :type 'user-error)
      (should (equal before (selection-first-test--selection-state))))))

(ert-deftest selection-first-task11-counted-find-is-nth-target-and-position-free ()
  (selection-first-test--with-buffer "a-x-x-x--a-x-x-x"
    (selection-first-install-ranges '((a 1 2) (b 10 11)) 'b)
    (selection-first-find-forward ?x 2)
    (should (equal '((a 1 6) (b 10 15)) (selection-first-test--triples)))
    (should (= 1 (length selection-first--selection-history)))
    (should (equal '(:character 120 :direction forward :inclusive t
                     :extend nil :count 2)
                   selection-first--last-find-recipe))
    (should-not (cl-some (lambda (value)
                           (or (bufferp value) (markerp value) (overlayp value)))
                         selection-first--last-find-recipe))))

(ert-deftest selection-first-task11-counted-find-backward-till-and-failure-preserve-state ()
  (selection-first-test--with-buffer "x-x-x-a"
    (selection-first-test--select 8 8)
    (selection-first-till-backward ?x 2)
    (should (equal '((0 8 4)) (selection-first-test--triples)))
    (let ((recipe (copy-tree selection-first--last-find-recipe))
          (history (copy-sequence selection-first--selection-history))
          (before (selection-first-test--selection-state)))
      (should-error (selection-first-find-backward ?x 9) :type 'user-error)
      (should (equal before (selection-first-test--selection-state)))
      (should (equal history selection-first--selection-history))
      (should (equal recipe selection-first--last-find-recipe)))))

(ert-deftest selection-first-task11-real-command-loop-numeric-argument ()
  (selection-first-test--with-buffer "abcdefghijklmnop"
    (selection-first-test--select 1 2)
    (save-window-excursion
      (switch-to-buffer (current-buffer))
      (execute-kbd-macro (kbd "M-1 M-0 n")))
    (should (equal '((0 11 12)) (selection-first-test--triples))))
  (selection-first-test--with-buffer "a-x-x-x"
    (selection-first-test--select 1 2)
    (save-window-excursion
      (switch-to-buffer (current-buffer))
      (execute-kbd-macro (kbd "M-2 f x")))
    (should (equal '((0 1 6)) (selection-first-test--triples)))))

(ert-deftest selection-first-task11-plural-real-numeric-prefix-keeps-session-atomic ()
  (selection-first-test--with-buffer "abcdefghijklmnop"
    (selection-first-install-ranges '((a 1 2) (b 4 5)) 'b)
    (save-window-excursion
      (switch-to-buffer (current-buffer))
      (execute-kbd-macro (kbd "M-2 n")))
    (should (selection-first--own-session-p))
    (should (equal '((a 3 4) (b 6 7))
                   (selection-first-test--triples)))
    (should (= 1 (length selection-first--selection-history))))
  (selection-first-test--with-buffer "abcdefghijklmnop"
    (selection-first-install-ranges '((a 1 2) (b 4 5)) 'b)
    (save-window-excursion
      (switch-to-buffer (current-buffer))
      (execute-kbd-macro (kbd "C-u 2 n")))
    (should (selection-first--own-session-p))
    (should (equal '((a 3 4) (b 6 7))
                   (selection-first-test--triples))))
  (selection-first-test--with-buffer "a-x-x-x--a-x-x-x"
    (selection-first-install-ranges '((a 1 2) (b 10 11)) 'b)
    (save-window-excursion
      (switch-to-buffer (current-buffer))
      (execute-kbd-macro (kbd "M-2 f x")))
    (should (selection-first--own-session-p))
    (should (equal '((a 1 6) (b 10 15))
                   (selection-first-test--triples)))
    (should (= 1 (length selection-first--selection-history))))
  (selection-first-test--with-buffer "abcdef"
    (selection-first-install-ranges '((a 1 2) (b 4 5)) 'b)
    (let ((before (selection-first-test--selection-state))
          (history (copy-sequence selection-first--selection-history)))
      (save-window-excursion
        (switch-to-buffer (current-buffer))
        (should-error (execute-kbd-macro (kbd "M-0 n"))
                      :type 'user-error))
      (should (selection-first--own-session-p))
      (should (equal before (selection-first-test--selection-state)))
      (should (equal history selection-first--selection-history)))))

(ert-deftest selection-first-typed-repeat-requires-a-published-recipe ()
  (selection-first-test--with-buffer "abc"
    (setq selection-first--last-repeat-recipe nil)
    (let ((before (selection-first-test--selection-state))
          (undo-before buffer-undo-list))
      (should-error (selection-first-repeat) :type 'user-error)
      (should (equal before (selection-first-test--selection-state)))
      (should (eq undo-before buffer-undo-list)))))

(ert-deftest selection-first-typed-repeat-insert-broadcasts-to-current-snapshot ()
  (selection-first-test--with-buffer "a b c"
    (selection-first-install-ranges '((a 1 1) (b 3 3)) 'a)
    (save-window-excursion
      (switch-to-buffer (current-buffer))
      (execute-kbd-macro (kbd "i X <escape>")))
    (should (equal "Xa Xb c" (buffer-string)))
    (let ((recipe selection-first--last-repeat-recipe))
      (should (eq 'insert (selection-batch-recipe-operator recipe)))
      (should (eq 'selection-first-typing
                  (selection-batch-recipe-adapter-id recipe)))
      (should (= 1 (selection-batch-recipe-count recipe)))
      (should (equal '[(string "X")]
                     (selection-batch-recipe-arguments recipe))))
    ;; The repeat replans at new positions and a different cardinality.
    (selection-first-install-ranges '((only 7 7)) 'only)
    (save-window-excursion
      (switch-to-buffer (current-buffer))
      (execute-kbd-macro (kbd ".")))
    (should (equal "Xa Xb Xc" (buffer-string)))
    (selection-first-undo)
    (should (equal "Xa Xb c" (buffer-string)))
    (let ((last-command 'undo)) (selection-first-undo))
    (should (equal "a b c" (buffer-string)))))

(ert-deftest selection-first-typed-repeat-append-and-change ()
  (dolist (case '(("a" append "aaZ bb" ((next 5 7)) "aaZ bbZ")
                  ("c" change "Z bb" ((next 3 5)) "Z Z")))
    (pcase-let ((`(,key ,kind ,after ,ranges ,repeated) case))
      (selection-first-test--with-buffer "aa bb"
        (selection-first-test--select 1 3)
        (save-window-excursion
          (switch-to-buffer (current-buffer))
          (execute-kbd-macro (kbd (format "%s Z <escape>" key))))
        (should (equal after (buffer-string)))
        (should (eq kind (selection-batch-recipe-operator
                          selection-first--last-repeat-recipe)))
        (selection-first-install-ranges ranges 'next)
        (selection-first-repeat)
        (should (equal repeated (buffer-string)))
        ;; Repeat and the original typing episode are two explicit undo units.
        (selection-first-undo)
        (should (equal after (buffer-string)))
        (let ((last-command 'undo)) (selection-first-undo))
        (should (equal "aa bb" (buffer-string)))))))

(ert-deftest selection-first-typed-repeat-replans-normalized-reversed-boundaries ()
  (dolist (case '(("i" "Xabcd Xefgh")
                  ("a" "abcXd efgXh")))
    (pcase-let ((`(,key ,expected) case))
      (selection-first-test--with-buffer "abcd efgh"
        (selection-first-test--select 4 1)
        (save-window-excursion
          (switch-to-buffer (current-buffer))
          (execute-kbd-macro (kbd (format "%s X <escape>" key))))
        (selection-first-install-ranges '((next 10 7)) 'next)
        (selection-first-repeat)
        (should (equal expected (buffer-string)))))))

(ert-deftest selection-first-typed-repeat-records-ordered-intent-types ()
  (selection-first-test--with-buffer "abc def"
    (selection-first-install-ranges '((a 2 2) (b 6 6)) 'a)
    (save-window-excursion
      (switch-to-buffer (current-buffer))
      (execute-kbd-macro (kbd "i X RET Y DEL C-d Z <escape>")))
    (should (equal "aX\nZc dX\nZf" (buffer-string)))
    (should (equal '[(string "X") (newline) (string "Y")
                     (backward-delete 1) (forward-delete 1) (string "Z")]
                   (selection-batch-recipe-arguments
                    selection-first--last-repeat-recipe)))))

(ert-deftest selection-first-zero-edit-episode-preserves-previous-recipe ()
  (selection-first-test--with-buffer "abc"
    (selection-first-test--select 1 2)
    (selection-first-replace "old")
    (let ((old selection-first--last-repeat-recipe))
      (save-window-excursion
        (switch-to-buffer (current-buffer))
        (execute-kbd-macro (kbd "i <escape>")))
      (should (eq old selection-first--last-repeat-recipe)))))

(ert-deftest selection-first-failed-repeat-preserves-state-recipe-and-history ()
  (selection-first-test--with-buffer "abc"
    (setq selection-first--last-repeat-recipe
          (selection-batch-recipe-create
           :operator 'insert
           :arguments '[(string "X") (forward-delete 1)] :count 1
           :cardinality-policy 'broadcast
           :selection-shape '(:input any :result carets)
           :result-policy 'caret :adapter-id 'selection-first-typing))
    (selection-first-install-ranges '((a 1 1) (b 4 4)) 'a)
    (selection-first-reverse)
    (let ((before (selection-first-test--selection-state))
          (recipe selection-first--last-repeat-recipe)
          (history (copy-sequence selection-first--selection-history))
          (redo (copy-sequence selection-first--selection-redo))
          (undo-before buffer-undo-list))
      (should-error (selection-first-repeat) :type 'user-error)
      (should (equal "abc" (buffer-string)))
      (should (equal before (selection-first-test--selection-state)))
      (should (eq recipe selection-first--last-repeat-recipe))
      (should (equal history selection-first--selection-history))
      (should (equal redo selection-first--selection-redo))
      (should (eq undo-before buffer-undo-list)))))

(ert-deftest selection-first-prompt-quit-never-publishes-a-recipe ()
  (selection-first-test--with-buffer "abc"
    (selection-first-test--select 1 2)
    (selection-first-delete)
    (let ((old selection-first--last-repeat-recipe)
          observed)
      (cl-letf (((symbol-function 'selection-first--read-string)
                 (lambda (_prompt)
                   (setq observed selection-first--last-repeat-recipe)
                   (signal 'quit nil))))
        (should (eq 'quit
                    (condition-case err
                        (progn (call-interactively #'selection-first-replace) nil)
                      (quit (car err))))))
      (should (eq old observed))
      (should (eq old selection-first--last-repeat-recipe)))))

(ert-deftest selection-first-operation-failure-preserves-central-recipe ()
  (selection-first-test--with-buffer "abcd"
    (selection-first-test--select 1 2)
    (selection-first-replace "old")
    (let ((old selection-first--last-repeat-recipe))
      (selection-first-install-ranges '((a 1 2) (b 3 4)) 'a)
      (let ((selection-batch--plan-primitive-edit-function
             (lambda (_edit) (error "injected direct operation failure"))))
        (should-error (selection-first-replace "BAD") :type 'error))
      ;; Compensation restores a defensive semantic copy, not object identity.
      (should (equal old selection-first--last-repeat-recipe)))))

(ert-deftest selection-first-late-repeat-primitive-failure-rolls-back-every-domain ()
  (selection-first-test--with-buffer "ab cd"
    (selection-first-install-ranges '((a 1 1) (b 4 4)) 'a)
    (save-window-excursion
      (switch-to-buffer (current-buffer))
      (execute-kbd-macro (kbd "i X <escape>")))
    (selection-first-install-ranges '((a 2 2) (b 6 6)) 'a)
    (selection-first-reverse)
    (let* ((before (selection-first-current-snapshot))
           (before-triples (selection-first-test--triples))
           (before-generation (selection-batch-snapshot-generation before))
           (recipe selection-first--last-repeat-recipe)
           (history (copy-sequence selection-first--selection-history))
           (undo-before buffer-undo-list)
           (calls 0)
           (selection-batch--plan-primitive-edit-function
           (lambda (edit)
             (cl-incf calls)
             (if (= calls 2)
                 (error "injected repeated primitive failure")
               (selection-batch--plan-primitive-edit edit)))))
      (should-error (selection-first-repeat) :type 'error)
      (should (= calls 2))
      (should (equal "Xab Xcd" (buffer-string)))
      (let ((after (selection-first-current-snapshot)))
        ;; Text rollback is still a modification, so its tick is monotonic.
        ;; Compare the restored SelectionSet domains rather than raw snapshots.
        (should (equal before-triples (selection-first-test--triples)))
        (should (= before-generation
                   (selection-batch-snapshot-generation after)))
        (should (equal (selection-batch-snapshot-primary-id before)
                       (selection-batch-snapshot-primary-id after)))
        (should (equal (selection-batch-snapshot-narrowing before)
                       (selection-batch-snapshot-narrowing after)))
        (should (eq (selection-batch-snapshot-buffer before)
                    (selection-batch-snapshot-buffer after))))
      (should (eq recipe selection-first--last-repeat-recipe))
      (should (equal history selection-first--selection-history))
      (should (equal undo-before buffer-undo-list)))))

(ert-deftest selection-first-abandoned-typing-lifecycles-publish-no-partial-recipe ()
  (dolist (exit '(disable kill))
    (let ((buffer (generate-new-buffer " *selection-first-repeat-lifecycle*")))
      (unwind-protect
          (with-current-buffer buffer
            (buffer-enable-undo)
            (insert "abc")
            (goto-char 1)
            (selection-first-mode 1)
            (selection-first-test--select 1 2)
            (selection-first-delete)
            (let ((old selection-first--last-repeat-recipe))
              (selection-first-insert)
              (pcase exit
                ('disable (selection-first-mode -1))
                ('kill (kill-buffer buffer)))
              (when (buffer-live-p buffer)
                (should (eq old selection-first--last-repeat-recipe)))))
        (when (buffer-live-p buffer) (kill-buffer buffer))))))

(ert-deftest selection-first-central-recipe-watcher-rolls-back-fixed-command ()
  (dolist (behavior '(signal mutate))
    (selection-first-test--with-buffer "abcd"
      (selection-first-test--select 1 2)
      (selection-first-delete)
      (selection-first-install-ranges '((a 1 2) (b 3 4)) 'a)
      (selection-first-reverse)
      (let ((old-central selection-first--last-repeat-recipe)
            (old-backend selection-batch-last-recipe)
            (before-triples (selection-first-test--triples))
            (before-generation
             (selection-batch-snapshot-generation
              (selection-first-current-snapshot)))
            (before-point (point)) (before-mark (mark t))
            (history (copy-sequence selection-first--selection-history))
            (redo (copy-sequence selection-first--selection-redo))
            (undo-before buffer-undo-list)
            (watcher (lambda (_symbol new operation _where)
                       (when (eq operation 'set)
                         (pcase behavior
                           ('signal (error "hostile central watcher"))
                           ('mutate
                            (aset new 1 'corrupt)
                            (setq selection-first--selection-history '(corrupt)
                                  selection-first--selection-redo '(corrupt))))))))
        (add-variable-watcher 'selection-first--last-repeat-recipe watcher)
        (unwind-protect
            (should-error (selection-first-replace "X") :type 'error)
          (remove-variable-watcher 'selection-first--last-repeat-recipe watcher))
        (should (equal "bcd" (buffer-string)))
        (should (equal before-triples (selection-first-test--triples)))
        (should (= before-generation
                   (selection-batch-snapshot-generation
                    (selection-first-current-snapshot))))
        (should (= before-point (point)))
        (should (= before-mark (mark t)))
        (should (equal old-backend selection-batch-last-recipe))
        (should (equal old-central selection-first--last-repeat-recipe))
        (should (equal history selection-first--selection-history))
        (should (equal redo selection-first--selection-redo))
        (should (eq undo-before buffer-undo-list))))))

(ert-deftest selection-first-central-recipe-watcher-rejects-typed-publication ()
  (selection-first-test--with-buffer "abc"
    (selection-first-test--select 1 2)
    (selection-first-delete)
    (let ((old selection-first--last-repeat-recipe)
          (watcher (lambda (_symbol _new operation _where)
                     (when (eq operation 'set) (error "typed watcher")))))
      (selection-first-insert)
      (insert "X")
      (add-variable-watcher 'selection-first--last-repeat-recipe watcher)
      (unwind-protect
          (should-error (selection-first-exit-insert) :type 'error)
        (remove-variable-watcher 'selection-first--last-repeat-recipe watcher))
      (should (equal "Xbc" (buffer-string)))
      (should (equal old selection-first--last-repeat-recipe))
      (should-not selection-first--typing-episode)
      (should (eq selection-first--state 'normal)))))

(ert-deftest selection-first-typed-publication-restores-cursor-and-deep-episode ()
  (selection-first-test--with-buffer "abc"
    (selection-first-test--select 1 2)
    (selection-first-insert)
    (insert "X")
    (let* ((episode selection-first--typing-episode)
           (before-changed (selection-first--typing-episode-changed episode))
           (before-point (point))
           (before-mark (mark t))
           (before-mark-active mark-active)
           (watcher
            (lambda (_symbol _new operation _where)
              (when (eq operation 'set)
                (setf (selection-first--typing-episode-changed episode)
                      (not before-changed))
                (setq selection-first--batch-insert-active t)
                (goto-char (point-max))
                (insert "HOSTILE")))))
      (add-variable-watcher 'selection-first--last-repeat-recipe watcher)
      (unwind-protect
          (should-error (selection-first-exit-insert) :type 'user-error)
        (remove-variable-watcher 'selection-first--last-repeat-recipe watcher))
      (should (equal "Xabc" (buffer-string)))
      (should (= before-point (point)))
      (should (equal before-mark (mark t)))
      (should (eq before-mark-active mark-active))
      (should-not selection-first--batch-insert-active)
      (should-not selection-first--typing-episode)
      (should (eq selection-first--state 'normal))
      ;; Compensation leaves the frontend usable for a subsequent transaction.
      (selection-first-test--select 1 2)
      (selection-first-delete)
      (should (equal "abc" (buffer-string))))))

(ert-deftest selection-first-abandoned-edited-typing-preserves-old-recipe ()
  (dolist (exit '(c-g disable))
    (selection-first-test--with-buffer "abc"
      (selection-first-test--select 1 2)
      (selection-first-delete)
      (let ((old selection-first--last-repeat-recipe))
        (selection-first-insert)
        (insert "X")
        (pcase exit
          ('c-g (selection-first-abort-insert))
          ('disable (selection-first-mode -1)))
        (should (equal "Xbc" (buffer-string)))
        (should (equal old selection-first--last-repeat-recipe))
        (should-not selection-first--typing-episode)))))

(ert-deftest selection-first-foreign-handoff-discards-edited-batch-recipe ()
  (selection-first-test--with-buffer "a b"
    (selection-first-install-ranges '((a 1 1) (b 3 3)) 'a)
    (selection-first-delete)
    (let ((old selection-first--last-repeat-recipe))
      (selection-first-insert)
      (selection-first-batch-insert-string "X")
      (with-temp-buffer
        (insert "foreign")
        (goto-char 1)
        (selection-first-current-snapshot))
      (should (equal "Xa Xb" (buffer-string)))
      (should (equal old selection-first--last-repeat-recipe))
      (should-not selection-first--typing-episode))))

(ert-deftest selection-first-killed-edited-typing-preserves-old-recipe ()
  (let ((buffer (generate-new-buffer " *selection-first-kill-edited*")) old observed)
    (unwind-protect
        (with-current-buffer buffer
          (buffer-enable-undo)
          (insert "abc")
          (goto-char 1)
          (selection-first-mode 1)
          (selection-first-test--select 1 2)
          (selection-first-delete)
          (setq old selection-first--last-repeat-recipe)
          (selection-first-insert)
          (insert "X")
          (add-hook 'kill-buffer-hook
                    (lambda () (setq observed selection-first--last-repeat-recipe))
                    t t)
          (kill-buffer buffer))
      (when (buffer-live-p buffer) (kill-buffer buffer)))
    (should (equal old observed))))

(ert-deftest selection-first-task13-grammar-is-open-world-and-command-loop-dispatches ()
  (dolist (binding '(("M-u" . selection-first-redo)
                     ("~" . selection-first-swap-case)
                     ("&" . selection-first-align)
                     ("M-R" . selection-first-capture-template-replace)
                     ("M-t" . selection-first-reshape-register)
                     ("R" . selection-first-replace-characters)
                     ("M-y" . selection-first-paste-before)
                     ("Y" . selection-first-paste-after)
                     ("M-i" . selection-first-insert-line-beginning)
                     ("M-a" . selection-first-insert-line-end)
                     ("O" . selection-first-open-line-above)
                     ("o" . selection-first-open-line-below)
                     ("_" . selection-first-trim-whitespace)
                     ("J" . selection-first-join-lines)
                     (">" . selection-first-indent-lines)
                     ("<" . selection-first-unindent-lines)
                     ("M-p" . selection-first-yank-delete)))
    (should (eq (lookup-key selection-first-normal-map (kbd (car binding)))
                (cdr binding))))
  (let ((keys (mapcar #'car selection-first--grammar)))
    (should (= (length keys) (length (delete-dups (copy-sequence keys))))))
  (selection-first-test--with-buffer "aB 日c"
    (selection-first-install-ranges '((a 1 3) (b 4 6)) 'b)
    (save-window-excursion
      (switch-to-buffer (current-buffer))
      (execute-kbd-macro (kbd "~")))
    (should (equal "Ab 日C" (buffer-string)))
    (should (eq selection-first--state 'normal))))

(ert-deftest selection-first-capture-template-prompts-and-dispatches-real-command-loop ()
  (selection-first-test--with-buffer "aa bb aa"
    (selection-first-test--select 1 3)
    (selection-first-gather-same-all)
    (save-window-excursion
      (switch-to-buffer (current-buffer))
      (execute-kbd-macro (kbd "M-R . * RET X RET")))
    (should (equal "X bb X" (buffer-string)))
    (should (equal '((0 1 2) (1 6 7))
                   (selection-first-test--triples)))
    (should (eq 'capture-template-replace
                (selection-batch-recipe-operator
                 selection-first--last-repeat-recipe)))))

(ert-deftest selection-first-capture-template-repeat-and-one-undo ()
  (selection-first-test--with-buffer "a:1 b:2"
    (selection-first-install-ranges '((a 1 4) (b 5 8)) 'b)
    (selection-first-capture-template-replace
     "\\`\\([a-z]\\):\\([0-9]\\)\\'" "\\2=\\1")
    (should (equal "1=a 2=b" (buffer-string)))
    (selection-first-undo)
    (should (equal "a:1 b:2" (buffer-string)))
    (selection-first-install-ranges '((a 1 4) (b 5 8)) 'b)
    (selection-first-repeat)
    (should (equal "1=a 2=b" (buffer-string)))
    (selection-first-undo)
    (should (equal "a:1 b:2" (buffer-string)))))

(ert-deftest selection-first-capture-template-prompt-quit-is-exact-no-op ()
  (dolist (quit-at '(regexp template))
    (selection-first-test--with-buffer "a:1 b:2"
      (selection-first-install-ranges '((a 1 4) (b 5 8)) 'b)
      (selection-first-replace "old")
      (selection-first-install-ranges '((a 1 4) (b 5 8)) 'b)
      (let ((before-text (buffer-string))
            (before (selection-first-current-snapshot))
            (history (copy-tree selection-first--selection-history))
            (redo (copy-tree selection-first--selection-redo))
            (recipe (selection-batch--plan-copy-value
                     selection-first--last-repeat-recipe)))
        (cl-letf (((symbol-function 'selection-first--read-regexp)
                   (lambda (&rest _)
                     (if (eq quit-at 'regexp) (signal 'quit nil)
                       "\\`.*\\'")))
                  ((symbol-function 'selection-first--read-string)
                   (lambda (&rest _)
                     (if (eq quit-at 'template) (signal 'quit nil) "X"))))
          (should
           (eq 'quit
               (condition-case nil
                   (progn
                     (call-interactively
                      #'selection-first-capture-template-replace)
                     nil)
                 (quit 'quit)))))
        (should (equal before-text (buffer-string)))
        (should (equal before (selection-first-current-snapshot)))
        (should (equal history selection-first--selection-history))
        (should (equal redo selection-first--selection-redo))
        (should (equal recipe selection-first--last-repeat-recipe))))))

(ert-deftest selection-first-reshape-register-prompts-and-preserves-editor-domain ()
  (selection-first-test--with-buffer "aa bb"
    (selection-first-install-ranges '((a 1 3) (b 4 6)) 'b)
    (setq selection-batch-register
          (selection-batch-text-vector-create
           :values ["u1" "u2" "v1" "v2"] :primary-index 3
           :metadata '(:source test))
          selection-batch-last-recipe '(:backend old)
          selection-first--last-repeat-recipe '(:central old)
          selection-first--selection-history
          (list (selection-first-current-snapshot))
          selection-first--selection-redo
          (list (selection-first-current-snapshot)))
    (let ((before-text (buffer-string))
          (before (selection-first-current-snapshot))
          (before-undo (copy-tree buffer-undo-list))
          (before-history (copy-tree selection-first--selection-history))
          (before-redo (copy-tree selection-first--selection-redo))
          (before-central (copy-tree selection-first--last-repeat-recipe))
          (before-backend (copy-tree selection-batch-last-recipe)))
      (save-window-excursion
        (switch-to-buffer (current-buffer))
        (execute-kbd-macro
         (kbd "M-t c : 2 RET $ 1 SPC \" $ 2 \" RET")))
      (should (equal ["u1 \"v1\"" "u2 \"v2\""]
                     (selection-batch-text-vector-values
                      selection-batch-register)))
      (should (= 1 (selection-batch-text-vector-primary-index
                    selection-batch-register)))
      (should (equal before-text (buffer-string)))
      (should (equal before (selection-first-current-snapshot)))
      (should (equal before-undo buffer-undo-list))
      (should (equal before-history selection-first--selection-history))
      (should (equal before-redo selection-first--selection-redo))
      (should (equal before-central selection-first--last-repeat-recipe))
      (should (equal before-backend selection-batch-last-recipe)))))

(ert-deftest selection-first-reshape-register-sort-uses-one-prompt ()
  (selection-first-test--with-buffer "a b"
    (selection-first-install-ranges '((a 1 2) (b 3 4)) 'a)
    (setq selection-batch-register
          (selection-batch-text-vector-create
           :values ["10" "2"] :primary-index 0 :metadata nil))
    (let ((before (selection-first--publication-state))
          (prompt-count 0))
      (cl-letf (((symbol-function 'selection-first--read-string)
                 (lambda (&rest _)
                   (setq prompt-count (1+ prompt-count))
                   "s:n:a")))
        (call-interactively #'selection-first-reshape-register))
      (should (= 1 prompt-count))
      (should (equal ["2" "10"]
                     (selection-batch-text-vector-values
                      selection-batch-register)))
      (let ((expected (copy-sequence before)))
        (setq expected
              (plist-put expected :backend-register
                         (selection-batch--plan-copy-value
                          selection-batch-register)))
        (should (selection-first--publication-state-equal-p expected nil))))))

(ert-deftest selection-first-reshape-register-permutation-uses-one-prompt ()
  (selection-first-test--with-buffer "a b"
    (selection-first-install-ranges '((a 1 2) (b 3 4)) 'a)
    (setq selection-batch-register
          (selection-batch-text-vector-create
           :values ["left" "right"] :primary-index 0 :metadata nil))
    (let ((before (selection-first--publication-state))
          (prompt-count 0))
      (cl-letf (((symbol-function 'selection-first--read-string)
                 (lambda (&rest _)
                   (setq prompt-count (1+ prompt-count))
                   "p:f")))
        (call-interactively #'selection-first-reshape-register))
      (should (= 1 prompt-count))
      (should (equal ["right" "left"]
                     (selection-batch-text-vector-values
                      selection-batch-register)))
      (let ((expected (copy-sequence before)))
        (setq expected
              (plist-put expected :backend-register
                         (selection-batch--plan-copy-value
                          selection-batch-register)))
        (should (selection-first--publication-state-equal-p expected nil))))))

(ert-deftest selection-first-reshape-register-prompt-quit-is-exact-no-op ()
  (dolist (quit-at '(shape template))
    (selection-first-test--with-buffer "a b"
      (selection-first-install-ranges '((a 1 2) (b 3 4)) 'b)
      (setq selection-batch-register
            (selection-batch-text-vector-create
             :values ["a" "b"] :primary-index 1 :metadata '(:safe yes)))
      (let ((before (selection-first--publication-state)))
        (cl-letf (((symbol-function 'selection-first--read-string)
                   (let ((count 0))
                     (lambda (&rest _)
                       (setq count (1+ count))
                       (if (or (and (eq quit-at 'shape) (= count 1))
                               (and (eq quit-at 'template) (= count 2)))
                           (signal 'quit nil)
                         "c:2")))))
          (should
           (eq 'quit
               (condition-case nil
                   (progn
                     (call-interactively #'selection-first-reshape-register)
                     nil)
                 (quit 'quit)))))
        (should (selection-first--publication-state-equal-p before nil))))))

(ert-deftest selection-first-reshape-register-cross-domain-watcher-rolls-back ()
  (skip-unless (fboundp 'add-variable-watcher))
  (selection-first-test--with-buffer "a b"
    (selection-first-install-ranges '((a 1 2) (b 3 4)) 'b)
    (setq selection-batch-register
          (selection-batch-text-vector-create
           :values ["a" "b"] :primary-index 1 :metadata '(:safe yes))
          selection-batch-last-recipe '(:old recipe))
    (let ((before-text (buffer-string))
          (before-ranges (selection-first-test--triples))
          (before-primary
           (selection-batch-snapshot-primary-id
            (selection-first-current-snapshot)))
          (before-register
           (selection-batch--plan-copy-value selection-batch-register))
          (before-recipe (copy-tree selection-batch-last-recipe))
          (before-history (copy-tree selection-first--selection-history))
          (before-redo (copy-tree selection-first--selection-redo))
          (watcher
           (lambda (_symbol _new operation _where)
             (when (eq operation 'set)
               (goto-char (point-min))
               (insert "X")))))
      (add-variable-watcher 'selection-batch-register watcher)
      (unwind-protect
          (progn
            (should-error
             (selection-first-reshape-register "r:2" "$2$1"))
            (should (equal before-text (buffer-string)))
            (should (equal before-ranges (selection-first-test--triples)))
            (should (equal before-primary
                           (selection-batch-snapshot-primary-id
                            (selection-first-current-snapshot))))
            (should (equal before-register selection-batch-register))
            (should (equal before-recipe selection-batch-last-recipe))
            (should (equal before-history selection-first--selection-history))
            (should (equal before-redo selection-first--selection-redo))
            (selection-first--assert-current-snapshot-context
             (selection-first-current-snapshot)))
        (remove-variable-watcher 'selection-batch-register watcher)))))

(ert-deftest selection-first-align-display-columns-direction-repeat-and-undo ()
  (selection-first-test--with-buffer "x = 1\nlong = 2\n"
    (selection-first-install-ranges '((a 3 4) (b 13 12)) 'b)
    (save-window-excursion
      (switch-to-buffer (current-buffer))
      (execute-kbd-macro (kbd "&")))
    (should (equal "x    = 1\nlong = 2\n" (buffer-string)))
    (should (equal '((a 6 7) (b 16 15))
                   (selection-first-test--triples)))
    (should (equal 'b (selection-batch-snapshot-primary-id
                      (selection-first-current-snapshot))))
    (should (eq 'align-selection-starts
                (selection-batch-recipe-operator
                 selection-first--last-repeat-recipe)))
    (selection-first-install-ranges '((a 6 7) (b 16 15)) 'b)
    (selection-first-repeat)
    (should (equal "x    = 1\nlong = 2\n" (buffer-string)))
    (selection-first-undo)
    (should (equal "x = 1\nlong = 2\n" (buffer-string)))))

(ert-deftest selection-first-align-uses-directed-cursor-characters ()
  (selection-first-test--with-buffer "abX\nabcdX\nabcX\n"
    (selection-first-install-ranges '((a 1 3) (b 9 5) (c 11 14)) 'b)
    (selection-first-align)
    (should (equal " abX\n  abcdX\nabcX\n" (buffer-string)))
    (should (equal '((a 2 4) (b 12 8) (c 14 17))
                   (selection-first-test--triples)))
    (should (equal '(2 2 2)
                   (mapcar
                    (lambda (selection)
                      (save-excursion
                        (goto-char
                         (selection-batch-selection-directed-cursor-position
                          selection))
                        (current-column)))
                    (append (selection-batch-snapshot-selections
                             (selection-first-current-snapshot)) nil))))))

(ert-deftest selection-first-align-uses-display-columns-for-tabs-and-unicode ()
  (selection-first-test--with-buffer "\t= a\n日x= b\n"
    (setq-local tab-width 8)
    (selection-first-install-ranges '((a 2 3) (b 9 8)) 'b)
    (selection-first-align)
    (should (equal "\t= a\n日x     = b\n" (buffer-string)))
    (should (equal '((a 2 3) (b 14 13))
                   (selection-first-test--triples)))))

(ert-deftest selection-first-align-plans-display-columns-in-owner-buffer ()
  (selection-first-test--with-buffer "\t= a\nxx= b\n"
    (setq-local tab-width 8)
    (selection-first-install-ranges '((a 2 3) (b 8 9)) 'a)
    (let ((source (selection-first-current-snapshot)) plan)
      (with-temp-buffer
        (setq-local tab-width 2)
        (setq plan (selection-batch--plan-align-selection-starts source)))
      (selection-batch-apply-plan plan))
    (should (equal "\t= a\nxx      = b\n" (buffer-string)))
    (should (equal '((a 2 3) (b 14 15))
                   (selection-first-test--triples)))))

(ert-deftest selection-first-align-read-only-insertion-fails-atomically ()
  (selection-first-test--with-buffer "x = 1\nlong = 2\n"
    (put-text-property 2 3 'read-only t)
    (selection-first-install-ranges '((a 3 4) (b 12 13)) 'b)
    (let ((before (selection-first-test--selection-state))
          (text (buffer-substring (point-min) (point-max)))
          (recipe selection-first--last-repeat-recipe))
      (should-error (selection-first-align) :type 'user-error)
      (should (equal text (buffer-substring (point-min) (point-max))))
      (should (equal before (selection-first-test--selection-state)))
      (should (equal recipe selection-first--last-repeat-recipe)))))

(ert-deftest selection-first-align-ignores-read-only-on-zero-padding-edit ()
  (selection-first-test--with-buffer "x =\nlong =\n"
    (put-text-property 9 10 'read-only t)
    (selection-first-install-ranges '((a 3 4) (b 10 11)) 'b)
    (selection-first-align)
    (should (equal "x    =\nlong =\n" (buffer-string)))
    (should (equal '((a 6 7) (b 13 14))
                   (selection-first-test--triples)))))

(ert-deftest selection-first-align-all-zero-padding-is-read-only-safe ()
  (selection-first-test--with-buffer "x =\ny =\n"
    (selection-first-install-ranges '((a 3 4) (b 7 8)) 'b)
    (setq buffer-read-only t)
    (selection-first-align)
    (should (equal "x =\ny =\n" (buffer-string)))
    (should (equal '((a 3 4) (b 7 8))
                   (selection-first-test--triples)))))

(ert-deftest selection-first-gather-providers-use-current-post-edit-generation ()
  (dolist (gather '(regexp same-all))
    (selection-first-test--with-buffer "x = x\nlong = x\n"
      (selection-first-install-ranges '((a 3 4) (b 12 13)) 'b)
      (selection-first-align)
      (pcase gather
        ('regexp (selection-first-gather-regexp "x"))
        ('same-all (selection-first-gather-same-all)))
      (should (= (if (eq gather 'regexp) 3 2)
                 (length (selection-batch-snapshot-selections
                          (selection-first-current-snapshot))))))))

(ert-deftest selection-first-gather-rejects-provider-result-after-context-change ()
  (dolist (provider '(selection-batch-provider-regexp
                      selection-batch-provider-current-same-text))
    (selection-first-test--with-buffer "x = x\nlong = x\n"
      (selection-first-install-ranges '((a 3 4) (b 12 13)) 'b)
      (selection-first-align)
      (let ((original (symbol-function provider))
            (history (copy-tree selection-first--selection-history))
            (redo (copy-tree selection-first--selection-redo))
            (generation (selection-batch--session-generation
                         selection-batch--session)))
        (cl-letf (((symbol-function provider)
                   (lambda (&rest arguments)
                     (prog1 (apply original arguments)
                       (let ((inhibit-modification-hooks t))
                         (goto-char (point-min))
                         (insert "Z"))))))
          (should-error
           (if (eq provider 'selection-batch-provider-regexp)
               (selection-first-gather-regexp "x")
             (selection-first-gather-same-all))
           :type 'user-error))
        (should (equal history selection-first--selection-history))
        (should (equal redo selection-first--selection-redo))
        (should (= generation (selection-batch--session-generation
                               selection-batch--session)))))))

(ert-deftest selection-first-gather-rejects-provider-result-after-narrowing-change ()
  (selection-first-test--with-buffer "x x\n"
    (selection-first-install-ranges '((a 1 2) (b 3 4)) 'a)
    (let ((original (symbol-function 'selection-batch-provider-regexp))
          (history (copy-tree selection-first--selection-history)))
      (cl-letf (((symbol-function 'selection-batch-provider-regexp)
                 (lambda (&rest arguments)
                   (prog1 (apply original arguments)
                     (narrow-to-region 2 (point-max))))))
        (should-error (selection-first-gather-regexp "x") :type 'user-error))
      (should (equal history selection-first--selection-history)))))

(ert-deftest selection-first-gather-context-stamp-survives-constructor-race ()
  (selection-first-test--with-buffer "x x\n"
    (selection-first-install-ranges '((a 1 2) (b 3 4)) 'a)
    (let* ((before (selection-first-current-snapshot))
           (result (selection-batch-provider-regexp "x" 'accessible))
           (original
            (symbol-function 'selection-batch-provider-snapshot-in-context))
           candidate)
      (cl-letf (((symbol-function 'selection-batch-provider-snapshot-in-context)
                 (lambda (provider-result source)
                   (prog1 (funcall original provider-result source)
                     (let ((inhibit-modification-hooks t))
                       (goto-char (point-min))
                       (insert "Z"))))))
        (setq candidate
              (selection-first--snapshot-provider-result before result)))
      (should (= (selection-batch-snapshot-buffer-tick before)
                 (selection-batch-snapshot-buffer-tick candidate)))
      (should-error (selection-first-install-snapshot candidate)
                    :type 'user-error))))

(ert-deftest selection-first-align-groups-same-line-selections-by-ordinal ()
  (selection-first-test--with-buffer "= =\nxx=\n"
    (selection-first-install-ranges '((a 1 2) (b 3 4) (c 7 8)) 'b)
    (selection-first-align)
    (should (equal "  = =\nxx=\n" (buffer-string)))
    (should (equal '((a 3 4) (b 5 6) (c 9 10))
                   (selection-first-test--triples)))
    (should (equal 'b (selection-batch-snapshot-primary-id
                      (selection-first-current-snapshot))))))

(ert-deftest selection-first-align-processes-each-same-line-ordinal ()
  (selection-first-test--with-buffer
      "a=____b=\naaaa=__b=\naa=______b=\n"
    (selection-first-install-ranges
     '((a 2 3) (b 8 9) (c 14 15) (d 18 19) (e 22 23) (f 30 31)) 'd)
    (selection-first-align)
    (should (equal
             "a   =____b  =\naaaa=__b    =\naa  =______b=\n"
             (buffer-string)))
    (let ((columns
           (mapcar
            (lambda (selection)
              (save-excursion
                (goto-char
                 (selection-batch-selection-directed-cursor-position selection))
                (current-column)))
            (append (selection-batch-snapshot-selections
                     (selection-first-current-snapshot)) nil))))
      (should (equal '(4 12 4 12 4 12) columns)))
    (should (equal 'd (selection-batch-snapshot-primary-id
                      (selection-first-current-snapshot))))))

(ert-deftest selection-first-align-rejects-multiline-atomically ()
  (selection-first-test--with-buffer "= =\nx\n"
    (selection-first-install-ranges '((a 1 5) (b 5 6)) 'b)
    (let ((before (selection-first-test--selection-state))
          (text (buffer-string))
          (recipe selection-first--last-repeat-recipe))
      (should-error (selection-first-align) :type 'user-error)
      (should (equal text (buffer-string)))
      (should (equal before (selection-first-test--selection-state)))
      (should (equal recipe selection-first--last-repeat-recipe)))))

(ert-deftest selection-first-align-rejects-empty-selections-atomically ()
  (selection-first-test--with-buffer "a\nlong\n"
    (selection-first-install-ranges '((a 1 1) (b 3 3)) 'b)
    (let ((before (selection-first-test--selection-state)))
      (should-error (selection-first-align) :type 'user-error)
      (should (equal before (selection-first-test--selection-state))))))

(ert-deftest selection-first-align-recomputes-tabs-between-same-line-ordinals ()
  (selection-first-test--with-buffer "=\t=\nlong=\n"
    (selection-first-install-ranges '((a 1 2) (b 3 4) (c 9 10)) 'b)
    (selection-first-align)
    (should (equal "    =\t=\nlong=\n" (buffer-string)))
    (should (equal '(4 8 4)
                   (mapcar
                    (lambda (selection)
                      (save-excursion
                        (goto-char
                         (selection-batch-selection-directed-cursor-position
                          selection))
                        (current-column)))
                    (append (selection-batch-snapshot-selections
                             (selection-first-current-snapshot)) nil))))))

(ert-deftest selection-first-align-handles-tab-inside-forward-selection ()
  (selection-first-test--with-buffer "\tX\nabcdefghijX\n"
    (selection-first-install-ranges '((a 1 3) (b 4 15)) 'b)
    (selection-first-align)
    (should (equal "  \tX\nabcdefghijX\n" (buffer-string)))
    (should (equal '(8 10)
                   (mapcar
                    (lambda (selection)
                      (save-excursion
                        (goto-char
                         (selection-batch-selection-directed-cursor-position
                          selection))
                        (current-column)))
                    (append (selection-batch-snapshot-selections
                             (selection-first-current-snapshot)) nil))))))

(ert-deftest selection-first-align-planning-does-not-run-global-change-hooks ()
  (selection-first-test--with-buffer "x =\nlong =\n"
    (selection-first-install-ranges '((a 3 4) (b 10 11)) 'b)
    (let ((called nil)
          (hook (lambda (&rest _) (setq called t))))
      (unwind-protect
          (progn
            (add-hook 'before-change-functions hook)
            (selection-batch--plan-align-selection-starts
             (selection-first-current-snapshot))
            (should-not called))
        (remove-hook 'before-change-functions hook)))))

(ert-deftest selection-first-task13-repeat-and-one-undo-use-central-typed-recipe ()
  (selection-first-test--with-buffer "ab cd ef"
    (selection-first-install-ranges '((a 1 3) (b 4 6)) 'a)
    (selection-first-replace-characters ?λ)
    (should (equal "λλ λλ ef" (buffer-string)))
    (should (eq 'replace-characters
                (selection-batch-recipe-operator
                 selection-first--last-repeat-recipe)))
    (selection-first-install-ranges '((c 7 9)) 'c)
    (selection-first-repeat)
    (should (equal "λλ λλ λλ" (buffer-string)))
    (selection-first-undo)
    (should (equal "λλ λλ ef" (buffer-string)))))

(ert-deftest selection-first-task13-redo-unavailable-after-singleton-typing-is-normal ()
  (selection-first-test--with-buffer "ab"
    (setq buffer-undo-list nil)
    (selection-first-test--select 1 2)
    (save-window-excursion
      (switch-to-buffer (current-buffer))
      (execute-kbd-macro (kbd "i X")))
    (let ((before (selection-first-current-snapshot))
          (history (copy-tree selection-first--selection-history))
          (selection-redo (copy-tree selection-first--selection-redo)))
      (should selection-first--typing-episode)
      (should (eq selection-first--state 'insert))
      (undo-boundary)
      (should-error (selection-first-redo) :type 'user-error)
      (should (equal "Xab" (buffer-string)))
      (should (eq selection-first--state 'normal))
      (should selection-first--normal-active)
      (should-not selection-first--typing-episode)
      (should (equal history selection-first--selection-history))
      (should (equal selection-redo selection-first--selection-redo))
      (should (equal (selection-batch-snapshot-selections before)
                     (selection-batch-snapshot-selections
                      (selection-first-current-snapshot))))
      (should (eq 'insert
                  (selection-batch-recipe-operator
                   selection-first--last-repeat-recipe)))
      (selection-first-undo)
      (should (equal "ab" (buffer-string))))))

(ert-deftest selection-first-task13-redo-unavailable-after-batch-typing-is-normal ()
  (selection-first-test--with-buffer "ab"
    (setq buffer-undo-list nil)
    (selection-first-install-ranges '((a 1 1) (b 3 3)) 'b)
    (selection-first-insert)
    (selection-first-batch-insert-string "X")
    (let ((before (selection-first-current-snapshot))
          (history (copy-tree selection-first--selection-history))
          (selection-redo (copy-tree selection-first--selection-redo)))
      (should selection-first--typing-episode)
      (should (eq selection-first--state 'batch-insert))
      (undo-boundary)
      (should-error (selection-first-redo) :type 'user-error)
      (should (equal "XabX" (buffer-string)))
      (should (eq selection-first--state 'normal))
      (should selection-first--normal-active)
      (should-not selection-first--typing-episode)
      (should (selection-batch-active-p))
      (should (equal history selection-first--selection-history))
      (should (equal selection-redo selection-first--selection-redo))
      (should (equal (selection-batch-snapshot-selections before)
                     (selection-batch-snapshot-selections
                      (selection-first-current-snapshot))))
      (should (eq (selection-batch-snapshot-primary-id before)
                  (selection-batch-snapshot-primary-id
                   (selection-first-current-snapshot))))
      (should (eq 'insert
                  (selection-batch-recipe-operator
                   selection-first--last-repeat-recipe)))
      (selection-first-undo)
      (should (equal "ab" (buffer-string))))))

(ert-deftest selection-first-task13-text-redo-finalizes-state-and-restores-one-unit ()
  (selection-first-test--with-buffer "ab"
    (selection-first-test--select 1 3)
    (selection-first-uppercase)
    (should (equal "AB" (buffer-string)))
    (selection-first-undo)
    (should (equal "ab" (buffer-string)))
    (selection-first-redo)
    (should (equal "AB" (buffer-string)))
    (should (eq selection-first--state 'normal))
    (should-not (selection-batch-active-p))))

(ert-deftest selection-first-find-publication-is-watcher-atomic ()
  (dolist (case '((selection-first-find-forward nil ((a 1 1)))
                  (selection-first-till-forward t ((a 1 1) (b 5 5)))))
    (pcase-let ((`(,command ,plural ,ranges) case))
      (dolist (hostility '(signal mutate))
        (selection-first-test--with-buffer "aXa aXa"
          (if plural
              (selection-first-install-ranges ranges 'a)
            (goto-char 1))
          ;; Establish a valid prior recipe, then reset and prove repeat in both
          ;; cardinalities without publishing a new recipe.
          (selection-first-find-forward ?X)
          (if plural
              (selection-first-install-ranges ranges 'a)
            (selection-first-collapse)
            (goto-char 1))
          (selection-first-repeat-find)
          (if plural
              (selection-first-install-ranges ranges 'a)
            (selection-first-collapse)
            (goto-char 1))
          (setq selection-first--last-find-recipe
                '(:character ?a :direction backward :inclusive t
                  :extend nil :count 1)
                selection-first--selection-history '(old-history)
                selection-first--selection-redo '(old-redo)
                selection-first--last-repeat-recipe '(central old)
                selection-first--last-object-recipe '(object old))
          (let* ((before (selection-first-current-snapshot))
                 (before-triples (selection-first-test--triples))
                 (before-generation
                  (selection-batch-snapshot-generation before))
                 (before-owned (selection-first--own-session-p))
                 (before-state selection-first--state)
                 (watcher
                  (lambda (_symbol new operation _where)
                    (when (eq operation 'set)
                      (setq selection-first--selection-history '(corrupt)
                            selection-first--selection-redo '(corrupt)
                            selection-first--last-repeat-recipe '(central corrupt)
                            selection-first--last-object-recipe '(object corrupt))
                      (if (eq hostility 'signal)
                          (error "hostile find watcher")
                        (setcar (cdr new) ?z))))))
            (add-variable-watcher 'selection-first--last-find-recipe watcher)
            (unwind-protect
                (should-error (funcall command ?X) :type 'error)
              (remove-variable-watcher
               'selection-first--last-find-recipe watcher))
            (should (equal before-triples (selection-first-test--triples)))
            (should (= before-generation
                       (selection-batch-snapshot-generation
                        (selection-first-current-snapshot))))
            (should (eq before-owned (selection-first--own-session-p)))
            (should (eq before-state selection-first--state))
            (should (equal '(old-history) selection-first--selection-history))
            (should (equal '(old-redo) selection-first--selection-redo))
            (should (equal '(central old)
                           selection-first--last-repeat-recipe))
            (should (equal '(object old) selection-first--last-object-recipe))
            (should (equal '(:character ?a :direction backward :inclusive t
                             :extend nil :count 1)
                           selection-first--last-find-recipe))))))))

(ert-deftest selection-first-find-watcher-rejects-every-transaction-domain ()
  (let ((mutators
         (list
          (cons 'history (lambda () (setq selection-first--selection-history '(hostile))))
          (cons 'redo (lambda () (setq selection-first--selection-redo '(hostile))))
          (cons 'central (lambda () (setq selection-first--last-repeat-recipe '(hostile))))
          (cons 'object (lambda () (setq selection-first--last-object-recipe '(hostile))))
          (cons 'state (lambda () (setq selection-first--state 'insert)))
          (cons 'fingerprint (lambda () (setq selection-first--batch-insert-fingerprint '(hostile))))
          (cons 'vertical (lambda () (setq selection-first--vertical-run '(hostile))))
          (cons 'normal (lambda () (setq selection-first--normal-active
                                        (not selection-first--normal-active))))
          (cons 'register (lambda () (setq selection-batch-register '(hostile))))
          (cons 'backend-recipe (lambda () (setq selection-batch-last-recipe '(hostile))))
          (cons 'generation (lambda () (cl-incf (selection-batch--session-generation
                                                 selection-batch--session))))
          (cons 'lifecycle (lambda () (setf (selection-batch--session-state
                                             selection-batch--session) 'suspended)))
          (cons 'backend-history
                (lambda () (setf (selection-batch--session-history
                                  selection-batch--session) '(hostile))))
          (cons 'backend-redo
                (lambda () (setf (selection-batch--session-redo
                                  selection-batch--session) '(hostile))))
          (cons 'primary
                (lambda () (setf (selection-batch--session-primary-id
                                  selection-batch--session) 'hostile)))
          (cons 'selection-id
                (lambda ()
                  (setf (selection-batch--live-selection-id
                         (aref (selection-batch--session-selections
                                selection-batch--session) 0)) 'hostile)))
          (cons 'selections
                (lambda ()
                  (setf (selection-batch--session-selections
                         selection-batch--session) [])))
          (cons 'point (lambda () (goto-char (point-max))))
          (cons 'mark (lambda () (set-mark (point-max)) (setq mark-active t)))
          (cons 'restriction (lambda () (narrow-to-region 2 (point-max))))
          (cons 'modified (lambda () (set-buffer-modified-p
                                      (not (buffer-modified-p)))))
          (cons 'batch-active (lambda () (setq selection-first--batch-insert-active t)))
          (cons 'session (lambda () (setq selection-batch--session nil)))
          (cons 'text (lambda () (goto-char (point-max)) (insert "HOSTILE"))))))
    (dolist (case mutators)
      (let ((mutate (cdr case)))
       (ert-info ((format "domain %S" (car case)))
        (selection-first-test--with-buffer "aXa aXa"
        (selection-first-install-ranges '((a 1 1) (b 5 5)) 'a)
        (setq selection-first--last-find-recipe
              '(:character ?a :direction backward :inclusive t
                :extend nil :count 1)
              selection-first--selection-history '(old-history)
              selection-first--selection-redo '(old-redo)
              selection-first--last-repeat-recipe '(central old)
              selection-first--last-object-recipe '(object old)
              selection-first--batch-insert-fingerprint '(fingerprint old)
              selection-first--vertical-run '(vertical old))
        (let ((before (selection-first-test--triples))
              (generation (selection-batch-snapshot-generation
                           (selection-first-current-snapshot)))
              (watcher (lambda (_symbol _new operation _where)
                         (when (eq operation 'set) (funcall mutate)))))
          (add-variable-watcher 'selection-first--last-find-recipe watcher)
          (unwind-protect
              (should-error (selection-first-till-forward ?X) :type 'user-error)
            (remove-variable-watcher 'selection-first--last-find-recipe watcher))
          (should (equal "aXa aXa" (buffer-string)))
          (should (selection-first--own-session-p))
          (should (equal before (selection-first-test--triples)))
          (should (= generation (selection-batch-snapshot-generation
                                 (selection-first-current-snapshot))))
          (should (equal '(old-history) selection-first--selection-history))
          (should (equal '(old-redo) selection-first--selection-redo))
          (should (equal '(central old) selection-first--last-repeat-recipe))
          (should (equal '(object old) selection-first--last-object-recipe))
          (should (equal '(fingerprint old)
                         selection-first--batch-insert-fingerprint))
          (should (equal '(vertical old) selection-first--vertical-run)))))))))

(ert-deftest selection-first-find-till-and-repeat-succeed-in-both-cardinalities ()
  (dolist (command '(selection-first-find-forward selection-first-till-forward
                     selection-first-find-backward selection-first-till-backward))
    (dolist (plural '(nil t))
      (selection-first-test--with-buffer "aXa aXa"
        (if plural
            (selection-first-install-ranges
             (if (memq command '(selection-first-find-backward
                                  selection-first-till-backward))
                 '((a 4 4) (b 8 8))
               '((a 1 1) (b 5 5))) 'a)
          (goto-char (if (memq command '(selection-first-find-backward
                                         selection-first-till-backward))
                         4 1)))
        (funcall command ?X)
        (let ((published (selection-batch--plan-copy-value
                          selection-first--last-find-recipe)))
          (if plural
              (selection-first-install-ranges
               (if (memq command '(selection-first-find-backward
                                    selection-first-till-backward))
                   '((a 4 4) (b 8 8))
                 '((a 1 1) (b 5 5))) 'a)
            (selection-first-collapse)
            (goto-char (if (memq command '(selection-first-find-backward
                                           selection-first-till-backward))
                           4 1)))
          (selection-first-repeat-find)
          (should (equal published selection-first--last-find-recipe)))))))

(ert-deftest selection-first-find-publication-does-not-alias-watcher-input ()
  (selection-first-test--with-buffer "aXa"
    (goto-char 1)
    (let* (published
           (watcher (lambda (_symbol new operation _where)
                     (when (eq operation 'set) (setq published new)))))
      (add-variable-watcher 'selection-first--last-find-recipe watcher)
      (unwind-protect (selection-first-find-forward ?X)
        (remove-variable-watcher 'selection-first--last-find-recipe watcher))
      (should (equal published selection-first--last-find-recipe))
      (should-not (eq published selection-first--last-find-recipe)))))

(ert-deftest selection-first-find-publication-restores-native-hook-membership ()
  (dolist (hook '(post-command-hook window-configuration-change-hook
                  window-buffer-change-functions))
    (let ((saved-default (copy-sequence (default-value hook))))
      (unwind-protect
          (progn
            (remove-hook hook #'selection-batch--reconcile-window-cursors)
            (add-hook hook #'ignore)
            (setq selection-batch--window-cursor-hooks-installed-p nil)
            (selection-batch--install-window-cursor-hooks)
            (let ((expected (copy-sequence (default-value hook))))
              (dolist (hostility '(remove duplicate reorder local))
                (selection-first-test--with-buffer "aXa"
                  (goto-char 1)
                  (let* ((expected-local-p (local-variable-p hook))
                         (mutate
                          (lambda ()
                            (pcase hostility
                              ('remove
                               (remove-hook
                                hook #'selection-batch--reconcile-window-cursors))
                              ('duplicate
                               (set-default
                                hook
                                (cons #'selection-batch--reconcile-window-cursors
                                      (default-value hook))))
                              ('reorder
                               (set-default
                                hook
                                (append
                                 (delq #'selection-batch--reconcile-window-cursors
                                       (copy-sequence (default-value hook)))
                                 (list #'selection-batch--reconcile-window-cursors))))
                              ('local
                               (add-hook
                                hook #'selection-batch--reconcile-window-cursors
                                nil t)))))
                         (watcher
                          (lambda (_symbol _new operation _where)
                            (when (eq operation 'set) (funcall mutate)))))
                    (add-variable-watcher
                     'selection-first--last-find-recipe watcher)
                    (unwind-protect
                        (should-error (selection-first-find-forward ?X)
                                      :type 'user-error)
                      (remove-variable-watcher
                       'selection-first--last-find-recipe watcher))
                    (should (equal expected (default-value hook)))
                    (should (eq expected-local-p
                                (local-variable-p hook))))))))
        (set-default hook saved-default)))))

(ert-deftest selection-first-find-publication-deep-restores-overlay-properties ()
  (selection-first-test--with-buffer "aXa aXa"
    (selection-first-install-ranges '((a 1 1) (b 5 5)) 'a)
    (let* ((overlay (make-overlay 2 3 (current-buffer)))
           (priority (cons nil 27))
           (shared (list :deep (vector (list 'old))))
           (nested (list shared shared))
           (session selection-batch--session)
           (watcher
            (lambda (_symbol _new operation _where)
              (when (eq operation 'set)
                (setcdr priority 99)
                (setcar (aref (cadr shared) 0) 'hostile)))))
      (overlay-put overlay 'selection-batch-owned t)
      (overlay-put overlay 'selection-batch-role 'secondary)
      (overlay-put overlay 'priority priority)
      (overlay-put overlay 'selection-first-nested nested)
      (setf (selection-batch--session-overlays session) (list overlay))
      (add-variable-watcher 'selection-first--last-find-recipe watcher)
      (unwind-protect
          (should-error
           (selection-first--publish-watched-recipe
            'selection-first--last-find-recipe '(:character ?X) "hostile overlay")
           :type 'user-error)
        (remove-variable-watcher 'selection-first--last-find-recipe watcher))
      (should (eq overlay (car (selection-batch--session-overlays session))))
      (should (equal '(nil . 27) (overlay-get overlay 'priority)))
      (let ((restored (overlay-get overlay 'selection-first-nested)))
        (should (equal '((:deep [(old)]) (:deep [(old)])) restored))
        (should (eq (car restored) (cadr restored)))))))

(ert-deftest selection-first-find-publication-restores-live-marker-slot-identities ()
  (dolist (slot '(anchor cursor))
    (selection-first-test--with-buffer "aXa aXa"
      (selection-first-install-ranges '((primary 1 1) (secondary 5 7)) 'primary)
      (let* ((session selection-batch--session)
             (live (aref (selection-batch--session-selections session) 1))
             (old-anchor (selection-batch--live-selection-anchor-marker live))
             (old-cursor (selection-batch--live-selection-cursor-marker live))
             (old (if (eq slot 'anchor) old-anchor old-cursor))
             (position (marker-position old))
             (hostile (set-marker (make-marker) 2 (current-buffer)))
             (watcher
              (lambda (_symbol _new operation _where)
                (when (eq operation 'set)
                  (set-marker old 3)
                  (set-marker-insertion-type old (not (marker-insertion-type old)))
                  (if (eq slot 'anchor)
                      (setf (selection-batch--live-selection-anchor-marker live) hostile)
                    (setf (selection-batch--live-selection-cursor-marker live) hostile))
                  (setf (selection-batch--live-selection-id live) 'hostile
                        (selection-batch--session-primary-id session) 'hostile)))))
        (set-marker-insertion-type old t)
        (add-variable-watcher 'selection-first--last-find-recipe watcher)
        (unwind-protect
            (should-error (selection-first-till-forward ?X) :type 'user-error)
          (remove-variable-watcher 'selection-first--last-find-recipe watcher))
        (should (eq old-anchor
                    (selection-batch--live-selection-anchor-marker live)))
        (should (eq old-cursor
                    (selection-batch--live-selection-cursor-marker live)))
        (should (= position (marker-position old)))
        (should (marker-insertion-type old))
        (should (eq 'secondary (selection-batch--live-selection-id live)))
        (should (eq 'primary (selection-batch--session-primary-id session)))
        (should-not (memq hostile
                          (list (selection-batch--live-selection-anchor-marker live)
                                (selection-batch--live-selection-cursor-marker live))))))))

(ert-deftest selection-first-find-publication-detects-identity-only-marker-swap ()
  (dolist (slot '(anchor cursor))
    (selection-first-test--with-buffer "aXa aXa"
      (selection-first-install-ranges '((primary 1 1) (secondary 5 7)) 'primary)
      (let* ((live (aref (selection-batch--session-selections
                          selection-batch--session)
                         1))
             (old (if (eq slot 'anchor)
                      (selection-batch--live-selection-anchor-marker live)
                    (selection-batch--live-selection-cursor-marker live)))
             (hostile (make-marker))
             (calls 0)
             (watcher
              (lambda (_symbol _new operation _where)
                (when (eq operation 'set)
                  (cl-incf calls)
                  (set-marker hostile (marker-position old) (marker-buffer old))
                  (set-marker-insertion-type hostile (marker-insertion-type old))
                  (if (eq slot 'anchor)
                      (setf (selection-batch--live-selection-anchor-marker live)
                            hostile)
                    (setf (selection-batch--live-selection-cursor-marker live)
                          hostile))))))
        (add-variable-watcher 'selection-first--last-find-recipe watcher)
        (unwind-protect
            (should-error
             (selection-first--publish-watched-recipe
              'selection-first--last-find-recipe '(:character ?X)
              "identity-only marker")
             :type 'user-error)
          (remove-variable-watcher 'selection-first--last-find-recipe watcher))
        (should (= 1 calls))
        (should (eq old
                    (if (eq slot 'anchor)
                        (selection-batch--live-selection-anchor-marker live)
                      (selection-batch--live-selection-cursor-marker live))))
        (should-not (eq hostile
                        (selection-batch--live-selection-anchor-marker live)))
        (should-not (eq hostile
                        (selection-batch--live-selection-cursor-marker live)))))))

(ert-deftest selection-first-number-object-dispatches-through-real-command-loop ()
  (selection-first-test--with-buffer "x = -120; y = 7"
    (selection-first-test--select 6 6)
    (save-window-excursion
      (switch-to-buffer (current-buffer))
      (execute-kbd-macro (kbd "z n")))
    (should (equal '((0 5 9)) (selection-first-test--triples)))
    (should (equal [selection-first-object number t nil 1]
                   selection-first--last-object-recipe))))

(ert-deftest selection-first-number-object-plural-history-repeat-and-failure-contract ()
  (selection-first-test--with-buffer "a=-12 b=34 c=56"
    (selection-first-install-ranges '((a 4 4) (b 10 9)) 'b)
    (let ((text (buffer-string)) (undo buffer-undo-list))
      (save-window-excursion
        (switch-to-buffer (current-buffer))
        (execute-kbd-macro (kbd "Z n")))
      (should (equal '((a 3 6) (b 11 9))
                     (selection-first-test--triples)))
      (should (eq 'b (selection-batch-snapshot-primary-id
                      (selection-first-current-snapshot))))
      (should (equal text (buffer-string)))
      (should (eq undo buffer-undo-list))
      (selection-first-selection-undo)
      (should (equal '((a 4 4) (b 10 9))
                     (selection-first-test--triples)))
      (selection-first-selection-redo)
      (should (equal '((a 3 6) (b 11 9))
                     (selection-first-test--triples))))
    (selection-first-install-ranges '((next 14 14)) 'next)
    (selection-first-repeat-object)
    (should (equal '((0 14 16)) (selection-first-test--triples)))
    (let ((before (selection-first-test--selection-state))
          (recipe (copy-sequence selection-first--last-object-recipe)))
      (selection-first-install-ranges '((bad 12 12)) 'bad)
      (setq before (selection-first-test--selection-state))
      (should-error (selection-first-repeat-object) :type 'user-error)
      (should (equal before (selection-first-test--selection-state)))
      (should (equal recipe selection-first--last-object-recipe)))
    (let ((before (selection-first-test--selection-state)))
      (should-error (selection-first-select-object 'number t nil 2)
                    :type 'user-error)
      (should (equal before (selection-first-test--selection-state))))))

(ert-deftest selection-first-paragraph-object-plural-history-repeat-and-failure-contract ()
  (selection-first-test--with-buffer "aa\nbb\n\n\nccc\n\ndd\n"
    (selection-first-install-ranges '((a 2 2) (b 11 10)) 'b)
    (let ((text (buffer-string)) (undo buffer-undo-list))
      (save-window-excursion
        (switch-to-buffer (current-buffer))
        (execute-kbd-macro (kbd "Z p")))
      (should (equal '((a 1 9) (b 14 9))
                     (selection-first-test--triples)))
      (should (eq 'b (selection-batch-snapshot-primary-id
                      (selection-first-current-snapshot))))
      (should (equal text (buffer-string)))
      (should (eq undo buffer-undo-list))
      (selection-first-selection-undo)
      (should (equal '((a 2 2) (b 11 10))
                     (selection-first-test--triples)))
      (selection-first-selection-redo)
      (should (equal '((a 1 9) (b 14 9))
                     (selection-first-test--triples))))
    (selection-first-install-ranges '((next 15 15)) 'next)
    (selection-first-repeat-object)
    (should (equal '((0 14 17)) (selection-first-test--triples)))
    (let ((before (selection-first-test--selection-state))
          (recipe (copy-sequence selection-first--last-object-recipe)))
      (should-error (selection-first-select-object 'paragraph t nil 2)
                    :type 'user-error)
      (should (equal before (selection-first-test--selection-state)))
      (should (equal recipe selection-first--last-object-recipe)))))

(ert-deftest selection-first-argument-object-all-prefixes-use-real-command-loop ()
  (dolist (case '(("z u" (0 7 9) t nil)
                  ("Z u" (0 6 10) nil nil)
                  ("M-z u" (0 8 9) t t)
                  ("M-Z u" (0 8 10) nil t)))
    (selection-first-test--with-buffer "f(aa, bb, cc)"
      (selection-first-test--select 8 8)
      (save-window-excursion
        (switch-to-buffer (current-buffer))
        (execute-kbd-macro (kbd (car case))))
      (should (equal (list (cadr case)) (selection-first-test--triples)))
      (should
       (equal (vector 'selection-first-object 'argument
                      (nth 2 case) (nth 3 case) 1)
              selection-first--last-object-recipe)))))

(ert-deftest selection-first-argument-object-plural-history-repeat-and-failure-contract ()
  (selection-first-test--with-buffer "f(a, bb) g(cc, d)"
    (selection-first-install-ranges '((a 3 3) (b 17 16)) 'b)
    (let ((text (buffer-string)) (undo buffer-undo-list))
      (save-window-excursion
        (switch-to-buffer (current-buffer))
        (execute-kbd-macro (kbd "z u")))
      (should (equal '((a 3 4) (b 17 16))
                     (selection-first-test--triples)))
      (should (eq 'b (selection-batch-snapshot-primary-id
                      (selection-first-current-snapshot))))
      (should (equal text (buffer-string)))
      (should (eq undo buffer-undo-list))
      (selection-first-selection-undo)
      (should (equal '((a 3 3) (b 17 16))
                     (selection-first-test--triples)))
      (selection-first-selection-redo)
      (should (equal '((a 3 4) (b 17 16))
                     (selection-first-test--triples))))
    (selection-first-install-ranges '((next 13 13)) 'next)
    (selection-first-repeat-object)
    (should (equal '((0 12 14)) (selection-first-test--triples)))
    (let ((before (selection-first-test--selection-state))
          (history (copy-tree selection-first--selection-history))
          (redo (copy-tree selection-first--selection-redo))
          (recipe (copy-sequence selection-first--last-object-recipe))
          (undo buffer-undo-list)
          (text (buffer-string)))
      (selection-first-install-ranges '((bad 10 10)) 'bad)
      (setq before (selection-first-test--selection-state)
            history (copy-tree selection-first--selection-history)
            redo (copy-tree selection-first--selection-redo))
      (should-error (selection-first-repeat-object) :type 'user-error)
      (should (equal before (selection-first-test--selection-state)))
      (should (equal history selection-first--selection-history))
      (should (equal redo selection-first--selection-redo))
      (should (equal recipe selection-first--last-object-recipe))
      (should (equal text (buffer-string)))
      (should (eq undo buffer-undo-list)))))

(ert-deftest selection-first-indent-block-plural-history-repeat-and-failure-contract ()
  (selection-first-test--with-buffer "root\n  a\nnext\n  b\nend\n"
    (selection-first-install-ranges '((a 8 8) (b 18 17)) 'b)
    (let ((text (buffer-string)) (undo buffer-undo-list))
      (save-window-excursion
        (switch-to-buffer (current-buffer))
        (execute-kbd-macro (kbd "z i")))
      (should (equal '((a 6 10) (b 19 15))
                     (selection-first-test--triples)))
      (should (eq 'b (selection-batch-snapshot-primary-id
                      (selection-first-current-snapshot))))
      (should (equal text (buffer-string)))
      (should (eq undo buffer-undo-list))
      (selection-first-selection-undo)
      (should (equal '((a 8 8) (b 18 17))
                     (selection-first-test--triples)))
      (selection-first-selection-redo)
      (should (equal '((a 6 10) (b 19 15))
                     (selection-first-test--triples))))
    (selection-first-install-ranges '((next 8 8)) 'next)
    (selection-first-repeat-object)
    (should (equal '((0 6 10)) (selection-first-test--triples)))
    (let ((before (selection-first-test--selection-state))
          (history (copy-tree selection-first--selection-history))
          (redo (copy-tree selection-first--selection-redo))
          (recipe (copy-sequence selection-first--last-object-recipe)))
      (should-error (selection-first-select-object 'indent-block t nil 2)
                    :type 'user-error)
      (should (equal before (selection-first-test--selection-state)))
      (should (equal history selection-first--selection-history))
      (should (equal redo selection-first--selection-redo))
      (should (equal recipe selection-first--last-object-recipe)))))

(ert-deftest selection-first-counted-word-move-and-extend-family ()
  (selection-first-test--with-buffer "one two three four five six"
    (selection-first-test--select 1 1)
    (selection-first-forward-word 1)
    (should (equal '((0 1 4)) (selection-first-test--triples)))
    (selection-first-forward-word 2)
    (should (equal '((0 4 14)) (selection-first-test--triples)))
    (selection-first-backward-word 3)
    (should (equal '((0 14 1)) (selection-first-test--triples))))
  (selection-first-test--with-buffer "one two three four"
    (selection-first-install-ranges '((a 9 15)) 'a)
    (selection-first-backward-word-extend 2)
    (should (equal '((0 9 5)) (selection-first-test--triples)))
    (selection-first-forward-word-extend 3)
    (should (equal '((0 9 19)) (selection-first-test--triples)))))

(ert-deftest selection-first-counted-word-preserves-logical-order-primary-and-direction ()
  (selection-first-test--with-buffer "one two three four five six seven"
    (let ((table (make-syntax-table)))
      (dotimes (offset 26)
        (modify-syntax-entry (+ ?a offset) "w" table)
        (modify-syntax-entry (+ ?A offset) "w" table))
      (modify-syntax-entry ?\s " " table)
      (set-syntax-table table))
    (setq-local forward-word-function nil)
    (selection-first-install-ranges '((late 29 24) (early 1 4)) 'late)
    (selection-first-forward-word-extend 1)
    (should (equal '((late 29 28) (early 1 8))
                   (selection-first-test--triples)))
    (should (eq 'late (selection-batch-snapshot-primary-id
                       (selection-first-current-snapshot))))
    (selection-first-backward-word 2)
    (should (equal '((late 28 20) (early 8 1))
                   (selection-first-test--triples)))))

(ert-deftest selection-first-counted-word-uses-unicode-mode-syntax-and-narrowing ()
  (selection-first-test--with-buffer "猫 犬 鳥"
    (selection-first-test--select 1 1)
    (selection-first-forward-word 3)
    (should (equal '((0 1 6)) (selection-first-test--triples))))
  (selection-first-test--with-buffer "aa-bb cc"
    (let ((table (copy-syntax-table (syntax-table))))
      (modify-syntax-entry ?- "w" table)
      (set-syntax-table table)
      (selection-first-test--select 1 1)
      (selection-first-forward-word)
      (should (equal '((0 1 6)) (selection-first-test--triples)))))
  (selection-first-test--with-buffer "xx one two yy"
    (narrow-to-region 4 12)
    (selection-first-test--select 4 4)
    (selection-first-forward-word 2)
    (should (equal '((0 4 11)) (selection-first-test--triples)))
    (let ((before (selection-first-test--selection-state)))
      (should-error (selection-first-forward-word 2) :type 'user-error)
      (should (equal before (selection-first-test--selection-state))))))

(ert-deftest selection-first-counted-word-rejects-invalid-boundary-and-collision-atomically ()
  (dolist (count '(0 -1 bad 1.5))
    (selection-first-test--with-buffer "one two"
      (selection-first-test--select 1 1)
      (let ((before (selection-first-test--selection-state)))
        (should-error (selection-first-forward-word count) :type 'user-error)
        (should (equal before (selection-first-test--selection-state))))))
  (selection-first-test--with-buffer "one two three"
    (selection-first-install-ranges '((a 1 1) (b 5 5)) 'b)
    (let ((before (selection-first-test--selection-state)))
      (should-error (selection-first-forward-word 2) :type 'user-error)
      (should (equal before (selection-first-test--selection-state))))))

(ert-deftest selection-first-counted-word-rejects-exact-duplicate-results-atomically ()
  (selection-first-test--with-buffer "one two three"
    (selection-first-install-ranges '((range 1 4) (caret 4 4)) 'caret)
    (let ((before (selection-first-test--selection-state))
          (calls 0)
          (target (symbol-function 'selection-first--word-target)))
      (cl-letf (((symbol-function 'selection-first--word-target)
                 (lambda (cursor direction count)
                   (cl-incf calls)
                   (funcall target cursor direction count))))
        (should-error (selection-first-forward-word 1) :type 'user-error))
      (should (= 2 calls))
      (should (equal before (selection-first-test--selection-state))))))

(ert-deftest selection-first-counted-word-transform-rejects-stale-context ()
  (dolist (mutation '(tick narrowing))
    (selection-first-test--with-buffer "one two three"
      (selection-first-test--select 1 1)
      (let ((snapshot (selection-first-current-snapshot)))
        (if (eq mutation 'tick)
            (insert "x")
          (narrow-to-region 2 (point-max)))
        (should-error (selection-first--word-motion snapshot 1 nil 1)
                      :type 'user-error)))))

(ert-deftest selection-first-counted-word-real-prefix-grammar-and-help ()
  (dolist (binding '(("b" . selection-first-backward-word)
                     ("w" . selection-first-forward-word)
                     ("B" . selection-first-backward-word-extend)
                     ("W" . selection-first-forward-word-extend)))
    (should (eq (lookup-key selection-first-normal-map (kbd (car binding)))
                (cdr binding)))
    (should (= 1 (length (kbd (car binding))))))
  (let ((keys (mapcar #'car selection-first--grammar)))
    (dolist (key '("b" "w" "B" "W"))
      (should (= 1 (cl-count key keys :test #'equal)))))
  (selection-first-test--with-buffer "one two three four"
    (selection-first-test--select 1 1)
    (save-window-excursion
      (switch-to-buffer (current-buffer))
      (execute-kbd-macro (kbd "M-3 W")))
    (should (equal '((0 1 14)) (selection-first-test--triples)))))

(ert-deftest selection-first-counted-word-history-view-failure-and-nonmutation ()
  (selection-first-test--with-buffer "one two three four"
    (selection-first-install-ranges '((a 1 1) (b 15 15)) 'b)
    (let ((text (buffer-string))
          (undo buffer-undo-list)
          (register-alist '((?q . "kept")))
          (kill-ring '("kept"))
          (kill-ring-yank-pointer nil))
      (setq kill-ring-yank-pointer kill-ring)
      (selection-first-forward-word-extend 1)
      (should (equal '((a 1 4) (b 15 19))
                     (selection-first-test--triples)))
      (selection-first-selection-undo)
      (should (equal '((a 1 1) (b 15 15))
                     (selection-first-test--triples)))
      (selection-first-selection-redo)
      (should (equal '((a 1 4) (b 15 19))
                     (selection-first-test--triples)))
      (should (equal text (buffer-string)))
      (should (eq undo buffer-undo-list))
      (should (equal '((?q . "kept")) register-alist))
      (should (equal '("kept") kill-ring))))
  (selection-first-test--with-buffer "one two three four"
    (selection-first-install-ranges '((a 1 1) (b 15 15)) 'b)
    (let ((before (selection-first-test--selection-state))
          (calls 0)
          (refresh (symbol-function 'selection-batch--refresh-derived-view)))
      (cl-letf (((symbol-function 'selection-batch--refresh-derived-view)
                 (lambda (session)
                   (cl-incf calls)
                   (if (= calls 1) (error "injected refresh failure")
                     (funcall refresh session)))))
        (should-error (selection-first-forward-word-extend 1) :type 'error))
      (should (= calls 2))
      (should (equal before (selection-first-test--selection-state))))))

(ert-deftest selection-first-duplicate-lines-singleton-direction-count-and-history ()
  (selection-first-test--with-buffer "ab\ncd\nef\ngh"
    (setq buffer-undo-list nil)
    (selection-first-test--select 1 2)
    (let ((text (buffer-string))
          (undo buffer-undo-list)
          (selection-batch-register '(kept))
          (register-alist '((?q . "kept")))
          (kill-ring '("kept")))
      (selection-first-duplicate-following-lines 2)
      (should (equal '((0 1 2) (1 4 5) (2 7 8))
                     (selection-first-test--triples)))
      (should (equal 2 (selection-batch-snapshot-primary-id
                        (selection-first-current-snapshot))))
      (should (= 1 (length selection-first--selection-history)))
      (should (equal text (buffer-string)))
      (should (eq undo buffer-undo-list))
      (should (equal '(kept) selection-batch-register))
      (should (equal '((?q . "kept")) register-alist))
      (should (equal '("kept") kill-ring))))
  (selection-first-test--with-buffer "abc\nABC"
    (selection-first-install-ranges '((forward 1 3)) 'forward)
    (selection-first-duplicate-following-lines)
    (should (equal '((0 1 3) (1 5 7))
                   (selection-first-test--triples))))
  (selection-first-test--with-buffer "abc\nABC"
    (selection-first-install-ranges '((backward 3 1)) 'backward)
    (selection-first-duplicate-following-lines)
    (should (equal '((0 3 1) (1 7 5))
                   (selection-first-test--triples)))))

(ert-deftest selection-first-duplicate-lines-skips-short-and-uses-height-stride ()
  (selection-first-test--with-buffer "abcd\nx\nABCD\nWXYZ"
    (selection-first-install-ranges '((source 4 5)) 'source)
    (selection-first-duplicate-following-lines)
    (should (equal '((0 4 5) (1 11 12))
                   (selection-first-test--triples))))
  (selection-first-test--with-buffer "ab\ncd\nef\ngh\nij\nkl"
    (selection-first-install-ranges '((source 2 6)) 'source)
    (selection-first-duplicate-following-lines 2)
    (should (equal '((0 2 6) (1 8 12) (2 14 18))
                   (selection-first-test--triples)))))

(ert-deftest selection-first-duplicate-lines-plural-primary-order-ids-and-collision ()
  (selection-first-test--with-buffer "abcd\nABCD\nwxyz\nWXYZ"
    (selection-first-install-ranges '((5 3 4) (0 1 2)) 5)
    (selection-first-duplicate-following-lines 2)
    (should (equal '((0 1 2) (5 3 4) (3 6 7) (1 8 9)
                     (4 11 12) (2 13 14))
                   (selection-first-test--triples)))
    (should (equal 2 (selection-batch-snapshot-primary-id
                      (selection-first-current-snapshot))))))

(ert-deftest selection-first-duplicate-preceding-lines-count-and-boundary-noop ()
  (selection-first-test--with-buffer "ab\ncd\nef\ngh"
    (selection-first-install-ranges '((source 10 11)) 'source)
    (selection-first-duplicate-preceding-lines 2)
    (should (equal '((2 4 5) (1 7 8) (0 10 11))
                   (selection-first-test--triples)))
    (should (equal 2 (selection-batch-snapshot-primary-id
                      (selection-first-current-snapshot)))))
  (dolist (command '(selection-first-duplicate-following-lines
                     selection-first-duplicate-preceding-lines))
    (selection-first-test--with-buffer "only"
      (selection-first-test--select 1 2)
      (let ((before (selection-first-test--selection-state)))
        (funcall command)
        (should (equal before (selection-first-test--selection-state)))))))

(ert-deftest selection-first-duplicate-lines-collisions-reject-atomically ()
  (dolist (ranges '(((a 1 2) (b 5 6))
                    ((a 1 4) (b 6 8))))
    (selection-first-test--with-buffer "abc\nabc\nabc"
      (selection-first-install-ranges ranges 'a)
      (let ((before (selection-first-test--selection-state))
            (text (buffer-string))
            (undo buffer-undo-list))
        (should-error (selection-first-duplicate-following-lines)
                      :type 'user-error)
        (should (equal before (selection-first-test--selection-state)))
        (should (equal text (buffer-string)))
        (should (eq undo buffer-undo-list))))))

(ert-deftest selection-first-duplicate-lines-display-narrowing-and-grammar ()
  (selection-first-test--with-buffer "\t猫x\n\t犬x\n\t鳥x"
    (narrow-to-region 1 9)
    (selection-first-install-ranges '((source 2 4)) 'source)
    (selection-first-duplicate-following-lines)
    (should (equal '((0 2 4) (1 6 8))
                   (selection-first-test--triples)))
    (should (equal "\t猫x\n\t犬x\n\t鳥x"
                   (save-restriction
                     (widen)
                     (buffer-substring-no-properties 1 (point-max))))))
  (dolist (binding '(("C" . selection-first-duplicate-following-lines)
                     ("M-C" . selection-first-duplicate-preceding-lines)))
    (should (eq (lookup-key selection-first-normal-map (kbd (car binding)))
                (cdr binding)))
    (should (= 1 (length (kbd (car binding))))))
  (let ((keys (mapcar #'car selection-first--grammar)))
    (should (= 1 (cl-count "C" keys :test #'equal)))
    (should (= 1 (cl-count "M-C" keys :test #'equal))))
  (selection-first-test--with-buffer "a\nb\nc"
    (selection-first-test--select 1 2)
    (save-window-excursion
      (switch-to-buffer (current-buffer))
      (execute-kbd-macro (kbd "M-2 C")))
    (should (equal '((0 1 2) (1 3 4) (2 5 6))
                   (selection-first-test--triples))))
  (selection-first-test--with-buffer "a\nb\nc"
    (selection-first-test--select 5 6)
    (save-window-excursion
      (switch-to-buffer (current-buffer))
      (execute-kbd-macro (kbd "M-C")))
    (should (equal '((1 3 4) (0 5 6))
                   (selection-first-test--triples)))))

(ert-deftest selection-first-duplicate-lines-copies-newline-characters ()
  (selection-first-test--with-buffer "ab\ncd\nef\n"
    (selection-first-install-ranges '((newline 3 4)) 'newline)
    (selection-first-duplicate-following-lines)
    (should (equal '((0 3 4) (1 6 7))
                   (selection-first-test--triples))))
  (selection-first-test--with-buffer "ab\ncd\nef\n"
    (selection-first-install-ranges '((line 1 4)) 'line)
    (selection-first-duplicate-following-lines)
    (should (equal '((0 1 4) (1 4 7))
                   (selection-first-test--triples)))))

(ert-deftest selection-first-duplicate-lines-boundary-noop-preserves-logical-order ()
  (selection-first-test--with-buffer "a\nbc"
    (selection-first-install-ranges '((b 4 5) (a 3 4)) 'b)
    (let ((before (selection-first-test--selection-state))
          (history selection-first--selection-history))
      (selection-first-duplicate-following-lines)
      (should (equal before (selection-first-test--selection-state)))
      (should (eq history selection-first--selection-history)))))

(provide 'selection-first-test)
;;; selection-first-test.el ends here
