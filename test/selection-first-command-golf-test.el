;;; selection-first-command-golf-test.el --- Executable command golf -*- lexical-binding: t; -*-

(require 'ert)
(require 'json)
(require 'cl-lib)
(require 'selection-first)
(require 'selection-first-command-golf-corpus)

(defconst selection-first-command-golf-semantic-execution-enabled nil
  "Non-nil only after both runners reliably export semantic raw state.")

(defun selection-first-command-golf-event-count (events)
  (unless (and (listp events) events) (error "Events must be a nonempty list"))
  (dolist (token events)
    (unless (and (stringp token) (not (string-empty-p token)))
      (error "Invalid event token"))
    (let ((decoded (condition-case nil (kbd token)
                     (error (error "Invalid event token: %S" token)))))
      (unless (= (length decoded) 1)
        (error "Event token must decode to exactly one input event: %S" token))))
  (length events))

(defconst selection-first-command-golf-shifted-symbol-events
  '("~" "!" "@" "#" "$" "%" "<percent>" "^" "&" "*"
    "(" ")" "_" "+" "{" "}" "|" ":" "\"" "<" ">" "?")
  "Canonical US-keyboard event tokens that require Shift.")

(defun selection-first-command-golf--modified-event-p (token)
  "Return non-nil when canonical event TOKEN uses a modifier."
  (let ((case-fold-search nil))
    (or (string-match-p "\\`[CMSAHs]-" token)
        (string-match-p "\\`<[acms]-" token)
        (string-match-p "\\`[[:upper:]]\\'" token)
        (member token selection-first-command-golf-shifted-symbol-events))))

(defun selection-first-command-golf-modified-count (events)
  (selection-first-command-golf-event-count events)
  (cl-count-if #'selection-first-command-golf--modified-event-p events))

(defun selection-first-command-golf-prefix-transitions (events)
  (selection-first-command-golf-event-count events)
  (cl-loop for token in events for tail on events
           count (and (cdr tail) (member token '("SPC" "<a-i>" "<a-a>")))))

(defun selection-first-command-golf-kakoune-key-stream (events)
  "Return EVENTS as one Kakoune key stream, without injecting separators."
  (selection-first-command-golf-event-count events)
  (mapconcat #'identity events ""))

(defun selection-first-command-golf--observable-entry (case field)
  (or (assq field (plist-get case :observables)) (list field 'strict)))

(defun selection-first-command-golf--undo-policy (case)
  (or (plist-get (cddr (selection-first-command-golf--observable-entry case 'undo))
                 :policy)
      'undo-restores-initial))

(defun selection-first-command-golf--expected-key (case field)
  (if (eq field 'undo)
      (pcase (selection-first-command-golf--undo-policy case)
        ('undo-restores-initial :undo-restores-initial)
        ('text-undo-entry-absent :text-undo-entry-absent)
        (_ (error "Unknown undo policy")))
    (alist-get field '((buffer . :buffer) (selections . :selections)
                       (selected-texts . :selected-texts) (direction . :direction)
                       (primary . :primary-index) (mode . :mode)
                       (registers . :registers)))))

(defun selection-first-command-golf--register-oracle (case)
  (or (plist-get (plist-get case :kakoune) :register-oracle)
      '(:policy empty :register "\"")))

(defun selection-first-command-golf--validate-register-oracle (oracle)
  (let ((policy (plist-get oracle :policy))
        (register (plist-get oracle :register)))
    (unless (and (equal register "\"")
                 (memq policy '(empty ordered-vector-sha256)))
      (error "Malformed register oracle policy"))
    (pcase policy
      ('empty
       (unless (equal oracle '(:policy empty :register "\""))
         (error "Malformed empty register oracle")))
      ('ordered-vector-sha256
       (let ((count (plist-get oracle :count))
             (digests (plist-get oracle :element-sha256)))
         (unless (and (= (length oracle) 8)
                      (integerp count) (> count 0)
                      (listp digests) (= count (length digests))
                      (cl-every (lambda (digest)
                                  (and (stringp digest)
                                       (string-match-p "\\`[0-9a-f]\\{64\\}\\'" digest)))
                                digests))
           (error "Malformed ordered register digest oracle")))))))

(defun selection-first-command-golf-validate-corpus (&optional corpus)
  (let* ((cases (or corpus selection-first-command-golf-corpus))
         (required
          (mapcar #'symbol-name
                  (apply #'append
                         (mapcar (lambda (entry) (copy-sequence (cdr entry)))
                                 selection-first-command-golf--required-inventory))))
         ids)
    (unless cases (error "Command-golf corpus is empty"))
    (dolist (case cases t)
      (let ((id (plist-get case :id)) (status (plist-get case :status)))
        (unless (and (stringp id) (not (string-empty-p id))) (error "Missing case id"))
        (when (member id ids) (error "Duplicate case id: %s" id))
        (unless (member id required) (error "Case is not in required inventory: %s" id))
        (push id ids)
        (when (= (length ids) (length cases))
          (unless (= (length ids) (length required))
            (error "Corpus does not exactly cover required inventory")))
        (unless (memq status '(specified provisional deferred))
          (error "Bad case status: %s" id))
        (if (memq status '(provisional deferred))
            (progn
              (unless (and (plist-get case :reason) (plist-get case :contract))
                (error "%s inventory case lacks reason or contract: %s" status id))
              (dolist (editor '(:selection-first :kakoune))
                (let ((record (plist-get case editor)))
                  (unless (and (eq (plist-get record :status) status)
                               (plist-get record :reason)
                               (not (plist-member record :events))
                               (not (plist-member record :minimality)))
                    (error "Inventory record has executable/count evidence: %s" id)))))
          (dolist (entry (plist-get case :observables))
            (unless (memq (car entry) selection-first-command-golf-observable-fields)
              (error "Unknown observable: %S" (car entry))))
          (dolist (field selection-first-command-golf-observable-fields)
            (pcase-let* ((entry (selection-first-command-golf--observable-entry case field))
                         (policy (cadr entry)) (props (cddr entry))
                         (expected (plist-get case :expected))
                         (key (selection-first-command-golf--expected-key case field)))
              (unless (memq policy '(strict semantic ignored)) (error "Bad observable policy"))
              (when (and (memq policy '(semantic ignored)) (not (plist-get props :reason)))
                (error "%s observable lacks reason" policy))
              (when (eq policy 'semantic)
                (unless selection-first-command-golf-semantic-execution-enabled
                  (error "Semantic corpus records are not executable yet"))
                (unless (and (memq (plist-get props :projection)
                                   selection-first-command-golf-projections)
                             (plist-member props :expected))
                  (error "Semantic observable lacks registered projection or projected oracle")))
              (when (and (eq policy 'strict) (not (plist-member expected key)))
                (error "Missing expected oracle for %s" field))))
          (unless (memq (selection-first-command-golf--undo-policy case)
                        '(undo-restores-initial text-undo-entry-absent))
            (error "Malformed undo policy"))
          (selection-first-command-golf--validate-register-oracle
           (selection-first-command-golf--register-oracle case))
          (dolist (editor '(:selection-first :kakoune))
            (let ((record (plist-get case editor)))
              (selection-first-command-golf-event-count (plist-get record :events))
              (unless (eq (plist-get record :provenance) 'executable)
                (error "Specified record lacks executable provenance"))
              (let ((minimality (plist-get record :minimality)))
                (unless (and (memq (plist-get minimality :status)
                                   '(bounded-search lower-bound reviewed))
                             (plist-get minimality :basis)
                             (equal (plist-get minimality :comparator-revision)
                                    selection-first-command-golf-kakoune-revision)
                             (or (not (eq (plist-get minimality :status) 'reviewed))
                                 (plist-get minimality :review-revision)))
                  (error "Incomplete minimality record"))))))))))

(defun selection-first-command-golf-directed-cursor-locations (sources result editor)
  "Project ordered SOURCES and RESULT to directed Emacs boundaries.
SOURCES are (ANCHOR CURSOR) half-open pairs.  Kakoune RESULT entries are
inclusive (ANCHOR CURSOR) zero-based character offsets; selection-first RESULT
entries are empty boundary pairs.  Return (BOUNDARIES PRIMARY-INDEX)."
  (unless (= (length sources) (length (car result)))
    (error "Projection changed cardinality"))
  (let ((raw (car result)) (primary (cadr result)))
    (unless (and (integerp primary) (<= 0 primary) (< primary (length sources)))
      (error "Projection primary index unavailable"))
    (list
     (cl-mapcar
      (lambda (source final)
        (pcase-let ((`(,anchor ,cursor) source))
          (when (= anchor cursor) (error "Source direction unavailable"))
          (pcase editor
            ('selection-first
             (unless (= (car final) (cadr final)) (error "Result is not a caret"))
             (car final))
            ('kakoune
             (let ((wanted (if (< anchor cursor) (1- cursor) anchor)))
               (unless (and (= (car final) wanted) (= (cadr final) wanted))
                 (error "Wrong directed Kakoune cursor"))
               (if (< anchor cursor) cursor anchor)))
            (_ (error "Unknown editor")))))
      sources raw)
     primary)))

(defun selection-first-command-golf--snapshot (case)
  (let* ((initial (plist-get case :initial))
         (ranges (plist-get initial :ranges)))
    (selection-batch-snapshot-create
     :buffer (current-buffer) :buffer-tick (buffer-chars-modified-tick)
     :generation 0 :primary-id (plist-get initial :primary)
     :narrowing (cons (point-min) (point-max))
     :selections
     (vconcat
      (mapcar (lambda (triple)
                (selection-batch-snapshot-selection-create
                 :id (nth 0 triple) :anchor (nth 1 triple) :cursor (nth 2 triple)))
              ranges)))))

(defun selection-first-command-golf--admissible-command-p (command state)
  (and (not (memq command '(selection-first-native-key-once selection-first-native-once
                            execute-extended-command call-last-kbd-macro)))
       (pcase state
         ('normal (or (selection-first--normal-command-p command)
                      (memq command '(digit-argument universal-argument
                                      universal-argument-more negative-argument))))
         ('batch-insert (selection-first--batch-command-p command))
         ('insert (memq command '(self-insert-command newline newline-and-indent
                                  backward-delete-char-untabify delete-forward-char
                                  selection-first-exit-insert)))
         ('prompt (memq command '(self-insert-command exit-minibuffer
                                  minibuffer-complete-and-exit abort-recursive-edit)))
         (_ nil))))

(defun selection-first-command-golf--capture ()
  (let* ((snapshot (selection-first-current-snapshot))
         (selections (append (selection-batch-snapshot-selections snapshot) nil))
         (primary (selection-batch-snapshot-primary-id snapshot)))
    (list :buffer (buffer-substring-no-properties (point-min) (point-max))
          :selections (mapcar (lambda (s) (list (min (selection-batch-snapshot-selection-anchor s)
                                                       (selection-batch-snapshot-selection-cursor s))
                                                (max (selection-batch-snapshot-selection-anchor s)
                                                     (selection-batch-snapshot-selection-cursor s)))) selections)
          :raw-selections (mapcar (lambda (s) (list (selection-batch-snapshot-selection-anchor s)
                                                     (selection-batch-snapshot-selection-cursor s)))
                                  selections)
          :selected-texts (mapcar (lambda (s)
                                    (buffer-substring-no-properties
                                     (min (selection-batch-snapshot-selection-anchor s)
                                          (selection-batch-snapshot-selection-cursor s))
                                     (max (selection-batch-snapshot-selection-anchor s)
                                          (selection-batch-snapshot-selection-cursor s)))) selections)
          :direction (mapcar (lambda (s) (if (<= (selection-batch-snapshot-selection-anchor s)
                                                  (selection-batch-snapshot-selection-cursor s))
                                              'forward 'backward)) selections)
          :primary-index (cl-position primary selections :key #'selection-batch-snapshot-selection-id :test #'equal)
          :mode selection-first--state
          :registers (list :typed-vector selection-batch-register))))

(defun selection-first-command-golf-run-selection-first (case)
  (when (eq (plist-get (plist-get case :selection-first) :status) 'unsupported)
    (cl-return-from selection-first-command-golf-run-selection-first 'unsupported))
  (let* ((fixture (plist-get case :fixture))
         (initial-registers (plist-get (plist-get case :initial) :registers))
         (selection-batch-register
          (copy-tree (plist-get initial-registers :typed-vector)))
         (selection-batch-last-recipe nil)
         trace)
    (with-temp-buffer
      (buffer-disable-undo) (insert fixture) (buffer-enable-undo) (set-buffer-modified-p nil)
      (save-window-excursion
        (switch-to-buffer (current-buffer))
        (selection-first-mode 1)
        (selection-first-install-snapshot (selection-first-command-golf--snapshot case))
        (unwind-protect
            (let ((advice (lambda (original command &rest args)
                            (let ((state (if (minibufferp) 'prompt selection-first--state)))
                              (push (list state command) trace)
                              (unless (selection-first-command-golf--admissible-command-p command state)
                                (error "Inadmissible command trace: %S" (reverse trace)))
                              (apply original command args)))))
              (advice-add 'command-execute :around advice)
              (unwind-protect
                  (let ((undo-before (copy-tree buffer-undo-list))
                        (tick-before (buffer-chars-modified-tick)))
                  (execute-kbd-macro
                   (kbd (mapconcat #'identity
                                   (plist-get (plist-get case :selection-first) :events) " ")))
                  (let* ((state (selection-first-command-golf--capture))
                         (changed (not (equal fixture (plist-get state :buffer))))
                         (no-text-undo (and (= tick-before (buffer-chars-modified-tick))
                                            (equal undo-before buffer-undo-list)))
                         (undo-ok (if changed
                                      (progn
                                        (undo-only 1)
                                        (equal fixture (buffer-string)))
                                    t)))
                    (setq state (plist-put state :undo-restores-initial undo-ok))
                    (setq state (plist-put state :text-undo-entry-absent no-text-undo))
                    (plist-put state :trace (mapcar #'cadr (reverse trace)))
                    state))
                (advice-remove 'command-execute advice)))
          (when selection-first-mode (selection-first-mode -1))
          (when selection-batch--session
            (selection-batch--cleanup selection-batch--session nil t))
          (when (or selection-first-mode selection-batch--session
                    selection-first--typing-episode)
            (error "Command-golf runner leaked frontend state")))))))

(defun selection-first-command-golf--project (projection sources result editor)
  (pcase projection
    ('directed-cursor-locations
     (selection-first-command-golf-directed-cursor-locations sources result editor))
    (_ (error "Unregistered semantic projection: %S" projection))))

(defun selection-first-command-golf--assert-selection-result (case actual)
  (dolist (field selection-first-command-golf-observable-fields)
    (let* ((entry (selection-first-command-golf--observable-entry case field))
           (policy (cadr entry)) (props (cddr entry))
           (key (selection-first-command-golf--expected-key case field)))
      (pcase policy
        ('strict
         (should (equal (plist-get (plist-get case :expected) key)
                        (plist-get actual key))))
        ('semantic
         (let* ((sources (mapcar #'cdr (plist-get (plist-get case :initial) :ranges)))
                (raw (list (plist-get actual :raw-selections)
                           (plist-get actual :primary-index))))
           (should (equal (plist-get props :expected)
                          (selection-first-command-golf--project
                           (plist-get props :projection) sources raw 'selection-first)))))))))

(ert-deftest selection-first-command-golf-schema-valid ()
  (should (selection-first-command-golf-validate-corpus)))
(ert-deftest selection-first-command-golf-counting-diagnostics ()
  (should (= 3 (selection-first-command-golf-event-count '("SPC" "a" "M-x"))))
  (should (= 1 (selection-first-command-golf-modified-count '("SPC" "a" "M-x"))))
  (should (= 0 (selection-first-command-golf-modified-count '("g" "f" "RET"))))
  (should (= 1 (selection-first-command-golf-modified-count '("U"))))
  (should (= 1 (selection-first-command-golf-modified-count '("~"))))
  (should (= 1 (selection-first-command-golf-modified-count '("<percent>"))))
  (should (= 1 (selection-first-command-golf-modified-count '("_"))))
  (should (= 0 (selection-first-command-golf-modified-count '("`"))))
  (should (= 1 (selection-first-command-golf-modified-count '("M-l"))))
  (should (= 1 (selection-first-command-golf-modified-count '("<a-s>"))))
  (should (= 1 (selection-first-command-golf-prefix-transitions '("SPC" "a"))))
  ;; A packed token used to under-count as one and diagnostics accepted it too.
  (dolist (fn '(selection-first-command-golf-event-count
                selection-first-command-golf-modified-count
                selection-first-command-golf-prefix-transitions))
    (should-error (funcall fn '("n d")))))
(ert-deftest selection-first-command-golf-kakoune-key-stream-has-no-separator-events ()
  ;; Spaces between manifest tokens are real Kakoune input events.  Prompted
  ;; sequences therefore have to be concatenated, not joined with spaces.
  (should (equal "<percent>sfoo<ret>"
                 (selection-first-command-golf-kakoune-key-stream
                  '("<percent>" "s" "f" "o" "o" "<ret>")))))
(ert-deftest selection-first-command-golf-prompt-admissibility-is-closed ()
  (dolist (command '(self-insert-command exit-minibuffer
                     minibuffer-complete-and-exit abort-recursive-edit))
    (should (selection-first-command-golf--admissible-command-p command 'prompt)))
  (dolist (command '(execute-extended-command eval-expression forward-char))
    (should-not (selection-first-command-golf--admissible-command-p command 'prompt))))

(ert-deftest selection-first-command-golf-count-argument-is-normal-only ()
  (dolist (command '(digit-argument universal-argument
                     universal-argument-more negative-argument))
    (should (selection-first-command-golf--admissible-command-p command 'normal))
    (should-not (selection-first-command-golf--admissible-command-p command 'prompt))
    (should-not (selection-first-command-golf--admissible-command-p command 'insert))))
(ert-deftest selection-first-command-golf-schema-rejects-duplicates ()
  (should-error (selection-first-command-golf-validate-corpus
                 (list (car selection-first-command-golf-corpus)
                       (car selection-first-command-golf-corpus)))))

(ert-deftest selection-first-command-golf-schema-enforces-required-id-set ()
  (should-error
   (selection-first-command-golf-validate-corpus
    (cdr selection-first-command-golf-corpus)))
  (let* ((corpus (copy-tree selection-first-command-golf-corpus))
         (first (car corpus)))
    (plist-put first :id "not-a-required-case")
    (should-error (selection-first-command-golf-validate-corpus corpus))))

(ert-deftest selection-first-command-golf-schema-rejects-incomplete-contracts ()
  (let ((base (car selection-first-command-golf-corpus)))
    (dolist (bad
             (list
              (plist-put (copy-tree base) :observables '((bogus strict)))
              (plist-put (copy-tree base) :observables '((buffer ignored)))
              (plist-put (copy-tree base) :observables
                         '((buffer semantic :reason "named but invalid"
                                   :projection bogus)))
              (let ((case (copy-tree base)))
                (plist-put case :expected
                           '(:selections ((2 3)) :selected-texts ("b")
                             :direction (forward) :primary-index 0 :mode normal
                             :registers (:typed-vector nil) :undo-restores-initial t))
                case)
              (let ((case (copy-tree base)))
                (plist-put (plist-get case :kakoune) :minimality nil)
                case)
              (let ((case (copy-tree base)))
                (plist-put case :selection-first nil)
                case)
              (let ((case (copy-tree (cl-find 'provisional selection-first-command-golf-corpus
                                               :key (lambda (it) (plist-get it :status))))))
                (plist-put (plist-get case :kakoune) :events '("w"))
                case)))
      (should-error (selection-first-command-golf-validate-corpus (list bad))))))

(ert-deftest selection-first-command-golf-schema-rejects-malformed-register-oracles ()
  (let ((base (copy-tree
               (cl-find "vector-copy" selection-first-command-golf-corpus
                        :key (lambda (case) (plist-get case :id)) :test #'equal))))
    (dolist (oracle
             '((:policy ordered-vector-sha256 :register "\"" :count 2
                :element-sha256 ("559aead08264d5795d3909718cdd05abd49572e84fe55590eef31a88a08fdffd"))
               (:policy ordered-vector-sha256 :register "\"" :count 1
                :element-sha256 ("not-a-digest"))
               (:policy ordered-vector-sha256 :register a :count 1
                :element-sha256 ("559aead08264d5795d3909718cdd05abd49572e84fe55590eef31a88a08fdffd"))
               (:policy shell :register "\"")))
      (let ((case (copy-tree base)))
        (plist-put (plist-get case :kakoune) :register-oracle oracle)
        (should-error (selection-first-command-golf-validate-corpus (list case))))))
  (let ((case (copy-tree (car selection-first-command-golf-corpus))))
    (plist-put (plist-get case :kakoune) :register-oracle
               '(:policy empty :register "\"" :count 0))
    (should-error (selection-first-command-golf-validate-corpus (list case)))))

(ert-deftest selection-first-command-golf-schema-rejects-malformed-undo-policy ()
  (let ((case (copy-tree (car selection-first-command-golf-corpus))))
    (setf (alist-get 'undo (plist-get case :observables))
          '(undo strict :policy pretend-undo))
    (should-error (selection-first-command-golf-validate-corpus (list case)))))

(ert-deftest selection-first-command-golf-register-fixture-is-isolated ()
  (let* ((case (copy-tree (car selection-first-command-golf-corpus)))
         (selection-batch-register '("outer")))
    (plist-put (plist-get case :initial) :registers '(:typed-vector ("fixture")))
    (let ((actual (selection-first-command-golf-run-selection-first case)))
      (should (equal '("fixture") (plist-get (plist-get actual :registers) :typed-vector)))
      (should (equal '("outer") selection-batch-register)))))

(ert-deftest selection-first-command-golf-manifest-is-generated-from-specified-corpus ()
  (let ((path (make-temp-file "selection-first-golf-manifest")))
    (unwind-protect
        (progn
          (selection-first-command-golf-write-kakoune-manifest path)
          (let* ((json (json-parse-string
                        (with-temp-buffer (insert-file-contents path) (buffer-string))
                        :object-type 'alist :array-type 'list))
                 (records (alist-get 'cases json))
                 (specified-count
                  (cl-count-if (lambda (case)
                                 (eq (plist-get case :status) 'specified))
                               selection-first-command-golf-corpus)))
            (should (= specified-count (length records)))
            (should (equal (mapcar (lambda (case) (plist-get case :id))
                                   (cl-remove-if-not
                                    (lambda (case) (eq (plist-get case :status) 'specified))
                                    selection-first-command-golf-corpus))
                           (mapcar (lambda (record) (alist-get 'id record)) records)))
            (should (equal '("<a-i>" "w")
                           (alist-get 'events (car records))))))
      (delete-file path))))

(ert-deftest selection-first-command-golf-report-executes-and-asserts-corpus ()
  (let* ((case (copy-tree (car selection-first-command-golf-corpus)))
         (selection-first-command-golf-corpus (list case))
         (results (make-temp-file "selection-first-golf-results"))
         (old (getenv "SELECTION_FIRST_KAKOUNE_RESULTS")))
    (unwind-protect
        (progn
          (with-temp-file results
            (insert (json-serialize
                     `((type . "kakoune-case") (id . ,(plist-get case :id))
                       (revision . ,selection-first-command-golf-kakoune-revision)
                       (execution_digest . ,(selection-first-command-golf--kakoune-execution-digest case))
                       (passed . t))) "\n"))
          (setenv "SELECTION_FIRST_KAKOUNE_RESULTS" results)
          (plist-put (plist-get case :expected) :buffer "deliberately wrong\n")
          (should-error (selection-first-command-golf-report)))
      (setenv "SELECTION_FIRST_KAKOUNE_RESULTS" old)
      (delete-file results))))

(ert-deftest selection-first-command-golf-rejects-stale-kakoune-execution-digest ()
  (let* ((original (copy-tree (car selection-first-command-golf-corpus)))
         (results (make-temp-file "selection-first-golf-stale-results"))
         (old (getenv "SELECTION_FIRST_KAKOUNE_RESULTS")))
    (unwind-protect
        (progn
          (with-temp-file results
            (insert (json-serialize
                     `((type . "kakoune-case") (id . ,(plist-get original :id))
                       (revision . ,selection-first-command-golf-kakoune-revision)
                       (execution_digest . ,(selection-first-command-golf--kakoune-execution-digest original))
                       (passed . t))) "\n"))
          (setenv "SELECTION_FIRST_KAKOUNE_RESULTS" results)
          (dolist (changed
                   (list
                    (let ((case (copy-tree original)))
                      (plist-put (plist-get case :kakoune) :events '("h")) case)
                    (let ((case (copy-tree original)))
                      (plist-put (plist-get case :expected) :buffer "changed oracle\n") case)))
            (let ((selection-first-command-golf-corpus (list changed)))
              (should-error (selection-first-command-golf--verified-kakoune-ids)))))
      (setenv "SELECTION_FIRST_KAKOUNE_RESULTS" old)
      (delete-file results))))

(ert-deftest selection-first-command-golf-digest-binds-register-and-undo-policies ()
  (let* ((original (copy-tree
                    (cl-find "vector-copy" selection-first-command-golf-corpus
                             :key (lambda (case) (plist-get case :id)) :test #'equal)))
         (digest (selection-first-command-golf--kakoune-execution-digest original)))
    (dolist (changed
             (list
              (let ((case (copy-tree original)))
                (plist-put (plist-get (plist-get case :kakoune) :register-oracle)
                           :count 2)
                case)
              (let ((case (copy-tree original)))
                (setf (alist-get 'undo (plist-get case :observables))
                      '(undo strict :policy undo-restores-initial))
                case)))
      (should-not (equal digest
                         (selection-first-command-golf--kakoune-execution-digest changed))))
    (let ((json (json-serialize
                 (selection-first-command-golf--report-record original))))
      (should-not (string-match-p "BETA\\|ccc\\|559aead" json)))))

(ert-deftest selection-first-command-golf-projection-directed-boundaries ()
  ;; Forward one-character at BOF and backward wider selection project to the
  ;; same explicit boundary oracle for both raw editor representations.
  (let ((sources '((0 1) (4 2))) (expected '((1 4) 0)))
    (should (equal expected
                   (selection-first-command-golf--project
                    'directed-cursor-locations sources '(((0 0) (4 4)) 0) 'kakoune)))
    (should (equal expected
                   (selection-first-command-golf--project
                    'directed-cursor-locations sources '(((1 1) (4 4)) 0) 'selection-first))))
  ;; Character offsets, rather than bytes, keep a wider Unicode/EOL/EOF case
  ;; direction-aware.  The expected projected value is intentionally explicit.
  (should (equal '((3 8 9) 2)
                 (selection-first-command-golf--project
                  'directed-cursor-locations '((1 3) (8 5) (8 9))
                  '(((2 2) (8 8) (8 8)) 2) 'kakoune)))
  (should-error (selection-first-command-golf-directed-cursor-locations
                 '((0 1)) '(((0 2)) 0) 'kakoune))
  (should-error (selection-first-command-golf-directed-cursor-locations
                 '((0 0)) '(((0 0)) 0) 'selection-first)))
(ert-deftest selection-first-command-golf-rejects-native-escape-hatches ()
  (dolist (command '(selection-first-native-key-once selection-first-native-once
                     execute-extended-command call-last-kbd-macro forward-char))
    (should-not (selection-first-command-golf--admissible-command-p command 'normal))))

(ert-deftest selection-first-command-golf-report-record-is-auditable ()
  (let* ((case (car selection-first-command-golf-corpus))
         (record (selection-first-command-golf--report-record case))
         (sf (plist-get case :selection-first))
         (kak (plist-get case :kakoune)))
    (should (equal (vconcat (plist-get sf :events))
                   (alist-get 'selection_first_events record)))
    (should (equal (vconcat (plist-get kak :events))
                   (alist-get 'kakoune_events record)))
    (should (equal "executable" (alist-get 'selection_first_provenance record)))
    (should (equal "executable" (alist-get 'kakoune_provenance record)))
    (dolist (editor '(selection_first kakoune))
      (let ((minimality (alist-get editor (alist-get 'minimality record))))
        (should (alist-get 'status minimality))
        (should (alist-get 'basis minimality))
        (should (equal selection-first-command-golf-kakoune-revision
                       (alist-get 'comparator_revision minimality)))
        ;; Lower-bound evidence is not an independent review.
        (should (eq :null (alist-get 'review_revision minimality)))))
    (should (string-match-p "\\`[0-9a-f]\\{64\\}\\'"
                            (alist-get 'result_digest record)))))

(ert-deftest selection-first-command-golf-summary-separates-metric-and-claim-blockers ()
  (let ((summary (selection-first-command-golf--summary-record 86 41 45 0)))
    (should (equal "pass" (alist-get 'metric_gate summary)))
    (should (equal "blocked" (alist-get 'parity_claim summary)))
    (should (equal "blocked" (alist-get 'release_gate summary))))
  (let ((summary (selection-first-command-golf--summary-record 86 41 45 1)))
    (should (equal "fail" (alist-get 'metric_gate summary)))
    (should (equal "blocked" (alist-get 'release_gate summary))))
  (let ((summary (selection-first-command-golf--summary-record 86 86 0 1)))
    (should (equal "fail" (alist-get 'metric_gate summary)))
    (should (equal "blocked" (alist-get 'parity_claim summary)))
    (should (equal "blocked" (alist-get 'release_gate summary)))))

(ert-deftest selection-first-command-golf-executable-selection-first-cases ()
  (dolist (case selection-first-command-golf-corpus)
    (when (eq (plist-get (plist-get case :selection-first) :provenance) 'executable)
      (selection-first-command-golf--assert-selection-result
       case (selection-first-command-golf-run-selection-first case)))))

(ert-deftest selection-first-command-golf-rotate-primary-controls-and-wrap ()
  (let ((base (copy-tree
               (cl-find "rotate-primary" selection-first-command-golf-corpus
                        :key (lambda (case) (plist-get case :id)) :test #'equal))))
    (dolist (probe '((b "[" 0) (c "]" 0) (a "[" 2)))
      (let ((case (copy-tree base)))
        (plist-put (plist-get case :initial) :primary (nth 0 probe))
        (plist-put (plist-get case :selection-first) :events (list (nth 1 probe)))
        (plist-put (plist-get case :expected) :primary-index (nth 2 probe))
        (let ((actual (selection-first-command-golf-run-selection-first case)))
          (selection-first-command-golf--assert-selection-result case actual)
          (should (equal (plist-get actual :raw-selections)
                         '((1 3) (9 5) (11 14))))
          (should (eq (car (plist-get actual :trace))
                      (if (equal (nth 1 probe) "]")
                          'selection-first-primary-next
                        'selection-first-primary-previous))))))))

(defun selection-first-command-golf--kakoune-check-undo-p (case)
  (and (eq (cadr (selection-first-command-golf--observable-entry case 'undo))
           'strict)
       (not (equal (plist-get case :fixture)
                   (plist-get (plist-get case :expected) :buffer)))))

(defun selection-first-command-golf--kakoune-undo-policy (case)
  (let ((observable (cadr (selection-first-command-golf--observable-entry case 'undo)))
        (policy (selection-first-command-golf--undo-policy case)))
    (cond
     ((not (eq observable 'strict)) 'none)
     ((eq policy 'text-undo-entry-absent) policy)
     ((selection-first-command-golf--kakoune-check-undo-p case) policy)
     (t 'none))))

(defun selection-first-command-golf--register-manifest-oracle (case)
  (let ((oracle (selection-first-command-golf--register-oracle case)))
    `((policy . ,(symbol-name (plist-get oracle :policy)))
      (register . ,(plist-get oracle :register))
      ,@(when (eq (plist-get oracle :policy) 'ordered-vector-sha256)
          `((count . ,(plist-get oracle :count))
            (element_sha256 . ,(vconcat (plist-get oracle :element-sha256))))))))

(defun selection-first-command-golf--canonical-string (value)
  "Return the deterministic, readable-Lisp encoding of VALUE used for digests."
  (let ((print-circle nil) (print-escape-newlines t)
        (print-escape-control-characters t) (print-gensym t)
        (print-length nil) (print-level nil))
    (prin1-to-string value)))

(defun selection-first-command-golf--bytes-digest (string)
  (secure-hash 'sha256 (encode-coding-string string 'utf-8-unix)))

(defun selection-first-command-golf--kakoune-execution-digest (case)
  "Bind a Kakoune result artifact to CASE's complete executable semantics.
Fixture and expected buffer payloads are represented only by byte digests in
the canonical encoding, so diagnostics never disclose private fixture text."
  (let* ((expected (copy-tree (plist-get case :expected)))
         (expected-buffer (plist-get expected :buffer))
         (kak (plist-get case :kakoune))
         (observables
          (mapcar (lambda (field)
                    (selection-first-command-golf--observable-entry case field))
                  selection-first-command-golf-observable-fields)))
    (setq expected (plist-put expected :buffer nil))
    (secure-hash
     'sha256
     (selection-first-command-golf--canonical-string
      (list 'selection-first-kakoune-execution-v1
            :comparator-revision selection-first-command-golf-kakoune-revision
            :id (plist-get case :id)
            :fixture-sha256 (selection-first-command-golf--bytes-digest
                             (plist-get case :fixture))
            :initial (plist-get case :initial)
            :selection-first-events
            (plist-get (plist-get case :selection-first) :events)
            :kakoune-events (plist-get kak :events)
            :expected-buffer-sha256
            (selection-first-command-golf--bytes-digest expected-buffer)
            :expected-state expected
            :observables observables
            :kakoune-initial-selection (plist-get kak :initial-selection)
            :kakoune-expected-selection-desc
            (plist-get kak :expected-selection-desc)
            :register-oracle (selection-first-command-golf--register-oracle case)
            :undo-policy (selection-first-command-golf--kakoune-undo-policy case))))))

(defun selection-first-command-golf--base64-utf8 (text)
  "Return UTF-8 bytes of TEXT encoded as unbroken base64."
  (base64-encode-string (encode-coding-string text 'utf-8 t) t))

(defun selection-first-command-golf-write-kakoune-manifest (path)
  "Write executable Kakoune records to PATH as data-only JSON.
No Lisp forms or shell fragments are serialized."
  (selection-first-command-golf-validate-corpus)
  (let (records)
    (dolist (case selection-first-command-golf-corpus)
      (when (eq (plist-get case :status) 'specified)
        (let ((kak (plist-get case :kakoune)))
          (push `((id . ,(plist-get case :id))
                  (execution_digest . ,(selection-first-command-golf--kakoune-execution-digest case))
                  (fixture_base64 . ,(selection-first-command-golf--base64-utf8
                                      (plist-get case :fixture)))
                  (initial_selection . ,(plist-get kak :initial-selection))
                  (events . ,(vconcat (plist-get kak :events)))
                  (expected_base64 . ,(selection-first-command-golf--base64-utf8
                                       (plist-get (plist-get case :expected) :buffer)))
                  (expected_selection_desc . ,(plist-get kak :expected-selection-desc))
                  (register_oracle . ,(selection-first-command-golf--register-manifest-oracle case))
                  (undo_policy . ,(symbol-name
                                   (selection-first-command-golf--kakoune-undo-policy case))))
                records))))
    (let ((coding-system-for-write 'utf-8-unix))
      (with-temp-file path
        (insert (json-serialize
                 `((schema . ,selection-first-command-golf-schema)
                   (revision . ,selection-first-command-golf-kakoune-revision)
                   (cases . ,(vconcat (nreverse records))))))))))

(defun selection-first-command-golf--verified-kakoune-ids ()
  (let ((path (getenv "SELECTION_FIRST_KAKOUNE_RESULTS")) ids)
    (unless (and path (file-readable-p path))
      (error "Kakoune result artifact is required for report mode"))
    (with-temp-buffer
      (insert-file-contents path)
      (goto-char (point-min))
      (while (not (eobp))
        (let ((record (json-parse-string
                       (buffer-substring-no-properties (line-beginning-position)
                                                       (line-end-position))
                       :object-type 'alist)))
          (when (equal (alist-get 'type record) "kakoune-case")
            (let* ((id (alist-get 'id record))
                   (case (cl-find id selection-first-command-golf-corpus
                                  :key (lambda (item) (plist-get item :id))
                                  :test #'equal)))
              (unless (and (eq (alist-get 'passed record) t)
                           (equal (alist-get 'revision record)
                                  selection-first-command-golf-kakoune-revision)
                           case
                           (eq (plist-get case :status) 'specified)
                           (equal (alist-get 'execution_digest record)
                                  (selection-first-command-golf--kakoune-execution-digest case)))
                (error "Unverified Kakoune result record"))
              (when (member (alist-get 'id record) ids)
                (error "Duplicate Kakoune result"))
              (push (alist-get 'id record) ids))))
        (forward-line 1)))
    ids))

(defun selection-first-command-golf--minimality-record (record)
  "Return auditable JSON metadata for executable editor RECORD."
  (let ((minimality (plist-get record :minimality)))
    `((status . ,(symbol-name (plist-get minimality :status)))
      (basis . ,(plist-get minimality :basis))
      (comparator_revision . ,(plist-get minimality :comparator-revision))
      (review_revision . ,(or (plist-get minimality :review-revision) :null)))))

(defun selection-first-command-golf--report-record (case)
  "Build the complete machine-readable report record for specified CASE."
  (let* ((sf (plist-get case :selection-first))
         (kak (plist-get case :kakoune))
         (sf-events (plist-get sf :events))
         (k-events (plist-get kak :events))
         (kc (selection-first-command-golf-event-count k-events))
         (sc (selection-first-command-golf-event-count sf-events)))
    `((schema . ,selection-first-command-golf-schema) (type . "case")
      (id . ,(plist-get case :id)) (status . "specified")
      (tier . ,(symbol-name (plist-get case :tier)))
      (selection_first_events . ,(vconcat sf-events))
      (kakoune_events . ,(vconcat k-events))
      (selection_first_count . ,sc) (kakoune_count . ,kc)
      (delta . ,(- sc kc))
      (selection_first_modified . ,(selection-first-command-golf-modified-count sf-events))
      (selection_first_prefixes . ,(selection-first-command-golf-prefix-transitions sf-events))
      (kakoune_modified . ,(selection-first-command-golf-modified-count k-events))
      (kakoune_prefixes . ,(selection-first-command-golf-prefix-transitions k-events))
      (selection_first_provenance . ,(symbol-name (plist-get sf :provenance)))
      (kakoune_provenance . ,(symbol-name (plist-get kak :provenance)))
      (minimality . ((selection_first . ,(selection-first-command-golf--minimality-record sf))
                     (kakoune . ,(selection-first-command-golf--minimality-record kak))))
      (result_digest . ,(selection-first-command-golf--kakoune-execution-digest case)))))

(defun selection-first-command-golf--summary-record (required specified provisional positive)
  "Build a summary that separates efficiency failure from incomplete claims."
  `((schema . ,selection-first-command-golf-schema) (type . "summary")
    (required_inventory . ,required) (specified . ,specified)
    (executable . ,specified) (provisional_requirements . ,provisional)
    (positive_deltas . ,positive)
    (metric_gate . ,(if (> positive 0) "fail" "pass"))
    (parity_claim . ,(if (or (> provisional 0) (> positive 0))
                         "blocked" "eligible"))
    (release_gate . ,(if (or (> positive 0) (> provisional 0)) "blocked" "pass"))))

(defun selection-first-command-golf--print-json-line (record)
  "Write RECORD as one portable UTF-8 JSON line to standard output."
  (let* ((json (json-serialize record))
         (characters (if (multibyte-string-p json)
                         json
                       (decode-coding-string json 'emacs-internal))))
    (princ characters))
  (terpri))

(defun selection-first-command-golf-report ()
  (set-terminal-coding-system 'utf-8-unix)
  (selection-first-command-golf-validate-corpus)
  (let ((verified (selection-first-command-golf--verified-kakoune-ids))
        (positive 0) (specified 0) (provisional 0))
    (dolist (case selection-first-command-golf-corpus)
      (if (memq (plist-get case :status) '(provisional deferred))
          (cl-incf provisional)
        (cl-incf specified)
        (unless (member (plist-get case :id) verified)
          (error "Missing Kakoune execution for corpus case: %s" (plist-get case :id)))
        ;; Report mode is itself the selection-first executor and oracle gate.
        (selection-first-command-golf--assert-selection-result
         case (selection-first-command-golf-run-selection-first case))
        (let ((record (selection-first-command-golf--report-record case)))
          (when (> (alist-get 'delta record) 0) (cl-incf positive))
          (selection-first-command-golf--print-json-line record))))
    (unless (= (length verified) specified)
      (error "Kakoune result artifact contains unknown or extra cases"))
    (selection-first-command-golf--print-json-line
     (selection-first-command-golf--summary-record
      (apply #'+ (mapcar (lambda (entry) (length (cdr entry)))
                         selection-first-command-golf--required-inventory))
      specified provisional positive))))

(provide 'selection-first-command-golf-test)
;;; selection-first-command-golf-test.el ends here
