;;; selection-batch-operators.el --- Batch operators -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Yus314
;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:
;; Pure planners for fixed batch operations.  Public text commands snapshot once,
;; plan every integer range and replacement, and delegate all buffer mutation to
;; `selection-batch-apply-plan'.  Copy, fixed insertion, replacement, and paste
;; preserve supplied text properties; case conversion uses Emacs string case
;; functions and intentionally adopts their property-stripping result.

;;; Code:

(require 'cl-lib)
(require 'subr-x)
(require 'selection-batch-core)
(require 'selection-batch-plan)
(require 'selection-batch-ui)

(cl-defstruct (selection-batch-text-vector
               (:constructor selection-batch--text-vector-create)
               (:conc-name selection-batch--text-vector-))
  (values nil :read-only t)
  (primary-index nil :read-only t)
  (metadata nil :read-only t))

(cl-defun selection-batch-text-vector-create (&key values primary-index metadata)
  "Create a defensive typed text vector.
VALUES must be a nonempty vector of strings.  Text properties are preserved.
PRIMARY-INDEX must name one value; METADATA must contain no required shape."
  (unless (and (vectorp values) (> (length values) 0)
               (cl-every #'stringp (append values nil)))
    (signal 'wrong-type-argument (list 'selection-batch-text-values values)))
  (unless (and (integerp primary-index)
               (<= 0 primary-index) (< primary-index (length values)))
    (user-error "Text vector primary index is outside its values"))
  (selection-batch--recipe-check-value metadata)
  (dolist (text (append values nil))
    (selection-batch--recipe-check-value text))
  (selection-batch--text-vector-create
   :values (vconcat (mapcar #'selection-batch--plan-copy-string
                            (append values nil)))
   :primary-index primary-index
   :metadata (selection-batch--plan-copy-value metadata)))

(defun selection-batch-text-vector-values (register)
  "Return defensive string copies from typed REGISTER."
  (vconcat (mapcar #'selection-batch--plan-copy-string
                   (append (selection-batch--text-vector-values register) nil))))

(defun selection-batch-text-vector-primary-index (register)
  "Return REGISTER's primary logical index."
  (selection-batch--text-vector-primary-index register))

(defun selection-batch-text-vector-metadata (register)
  "Return a defensive copy of REGISTER's metadata."
  (selection-batch--plan-copy-value
   (selection-batch--text-vector-metadata register)))

(defun selection-batch--operator-selections (snapshot)
  "Return SNAPSHOT selections in logical order."
  (append (selection-batch-snapshot-selections snapshot) nil))

(defun selection-batch--operator-primary-index (snapshot)
  "Return SNAPSHOT's primary logical index."
  (or (cl-position (selection-batch-snapshot-primary-id snapshot)
                   (selection-batch--operator-selections snapshot)
                   :key #'selection-batch-snapshot-selection-id :test #'equal)
      (user-error "Primary selection is absent")))

(defun selection-batch--operator-text (snapshot selection)
  "Extract SELECTION text from SNAPSHOT, retaining text properties."
  (with-current-buffer (selection-batch-snapshot-buffer snapshot)
    (buffer-substring (selection-batch-selection-beginning selection)
                      (selection-batch-selection-end selection))))

(defun selection-batch--operator-recipe (operator arguments cardinality result)
  "Build a position-free recipe for OPERATOR."
  (selection-batch-recipe-create
   :operator operator :arguments arguments :cardinality-policy cardinality
   :result-policy result :adapter-id 'selection-batch-fixed))

(defun selection-batch--operator-result-snapshot (source selections primary-id)
  "Build a declared result snapshot for SOURCE."
  (selection-batch-snapshot-create
   :buffer (selection-batch-snapshot-buffer source)
   :buffer-tick (selection-batch-snapshot-buffer-tick source)
   :generation (1+ (selection-batch-snapshot-generation source))
   :primary-id primary-id :narrowing (selection-batch-snapshot-narrowing source)
   :selections (vconcat selections)))

(defun selection-batch--operator-plan (source edits results primary recipe
                                              &optional register-update
                                              edits-ordered-p)
  "Build a validated immutable operator plan from SOURCE."
  (selection-batch-plan-create
   :buffer (selection-batch-snapshot-buffer source)
   :source-buffer-tick (selection-batch-snapshot-buffer-tick source)
   :source-generation (selection-batch-snapshot-generation source)
   :source-narrowing (selection-batch-snapshot-narrowing source)
   :edits (vconcat edits)
   :edits-ordered-p edits-ordered-p
   :result-policy (selection-batch--operator-result-snapshot
                   source results primary)
   :register-update (if (null register-update)
                        selection-batch-no-update register-update)
   :recipe recipe))

(defun selection-batch--operator-entry-results (entries result-kind)
  "Return explicit result selections for ENTRIES under RESULT-KIND.
Each entry is (SELECTION INDEX BEGIN END REPLACEMENT FORWARD-P).
Positions account for all edits to the left and same-position insertions in
logical order."
  (mapcar
   (lambda (entry)
     (pcase-let ((`(,selection ,index ,beginning ,end ,replacement ,forward) entry))
       (let ((start beginning))
         (dolist (other entries)
           (pcase-let ((`(,_ ,other-index ,other-begin ,other-end ,other-text ,_)
                         other))
             (when (or (< other-begin beginning)
                       (and (= other-begin beginning)
                            (= other-begin other-end) (= beginning end)
                            (< other-index index)))
               (cl-incf start (- (length other-text)
                                 (- other-end other-begin))))))
         (let* ((finish (+ start (length replacement)))
                (anchor (pcase result-kind
                          ('caret start)
                          (_ (if forward start finish))))
                (cursor (pcase result-kind
                          ('caret start)
                          (_ (if forward finish start)))))
           (selection-batch-snapshot-selection-create
            :id (selection-batch-snapshot-selection-id selection)
            :anchor anchor :cursor cursor)))))
   entries))

(defun selection-batch--operator-edit-plan
    (source selections replacements operator arguments result-kind
            &optional cardinality-policy result-directions recipe-arguments)
  "Plan replacements for SELECTIONS in SOURCE without mutating the buffer."
  (unless (= (length selections) (length replacements))
    (user-error "Operator replacement cardinality mismatch"))
  (let ((entries
         (cl-loop for selection in selections
                  for replacement in replacements
                  for direction in (or result-directions selections)
                  for index from 0
                  collect (list selection index
                                (selection-batch-selection-beginning selection)
                                (selection-batch-selection-end selection)
                                (copy-sequence replacement)
                                (selection-batch-selection-forward-p direction))))
        edits)
    (let ((results (selection-batch--operator-entry-results entries result-kind)))
      (setq edits
            (cl-loop for entry in entries
                     for result in results
                     collect
                     (pcase-let ((`(,selection ,index ,beginning ,end ,replacement ,_)
                                   entry))
                       (selection-batch-edit-create
                        :selection-id
                        (selection-batch-snapshot-selection-id selection)
                        :logical-index index :beginning beginning :end end
                        :replacement replacement :result result :tie-break index))))
      (selection-batch--operator-plan
       source edits results
       (selection-batch-snapshot-primary-id source)
       (selection-batch--operator-recipe
        operator (or recipe-arguments arguments)
        (or cardinality-policy 'one-per-selection) result-kind)))))

(defun selection-batch--plan-copy (source)
  "Plan a property-preserving vector copy from SOURCE."
  (let* ((selections (selection-batch--operator-selections source))
         (register
          (selection-batch-text-vector-create
           :values (vconcat (mapcar (lambda (selection)
                                      (selection-batch--operator-text source selection))
                                    selections))
           :primary-index (selection-batch--operator-primary-index source)
           :metadata '(:text-properties preserve :source selection-batch-copy)))
         (recipe (selection-batch--operator-recipe
                  'copy nil 'one-per-selection 'unchanged)))
    (selection-batch--operator-plan
     source nil selections (selection-batch-snapshot-primary-id source)
     recipe register)))

(defun selection-batch-copy ()
  "Copy all current selections to the typed package register.
The buffer is not modified.  Use `selection-batch-register-to-kill-ring' for an
explicit scalar kill-ring bridge."
  (interactive)
  (selection-batch-apply-plan
   (selection-batch--plan-copy (selection-batch-current-snapshot))))

(defun selection-batch--plan-delete (source)
  "Plan deletion from SOURCE under half-open empty-caret semantics.
Overlapping nonempty ranges are coalesced.  Empty carets at a component's
beginning or interior are absorbed; standalone and end-boundary carets remain.
A contained primary caret donates its ID to its component."
  (let* ((normalized (selection-batch-normalize-snapshot source 'merge))
         (normalized-selections
          (selection-batch--operator-selections normalized))
         (primary-id (selection-batch-snapshot-primary-id source))
         (primary (selection-batch--selection-by-id
                   (selection-batch-snapshot-selections source) primary-id))
         (primary-position
          (and (selection-batch-selection-empty-p primary)
               (selection-batch-selection-beginning primary)))
         selections)
    (dolist (selection normalized-selections)
      (let ((containing
             (and (selection-batch-selection-empty-p selection)
                  (cl-find-if
                   (lambda (component)
                     (and (not (selection-batch-selection-empty-p component))
                          (<= (selection-batch-selection-beginning component)
                              (selection-batch-selection-beginning selection))
                          (< (selection-batch-selection-beginning selection)
                             (selection-batch-selection-end component))))
                   normalized-selections))))
        (unless containing
          (push
           (if (and primary-position
                    (not (selection-batch-selection-empty-p selection))
                    (<= (selection-batch-selection-beginning selection)
                        primary-position)
                    (< primary-position
                       (selection-batch-selection-end selection)))
               (selection-batch-snapshot-selection-create
                :id primary-id
                :anchor (selection-batch-snapshot-selection-anchor selection)
                :cursor (selection-batch-snapshot-selection-cursor selection))
             selection)
           selections))))
    (setq selections (nreverse selections))
    (selection-batch--operator-edit-plan
     source selections (make-list (length selections) "")
     'delete nil 'caret 'merge-overlaps)))

(defun selection-batch-delete ()
  "Delete selections atomically and leave carets at their starts."
  (interactive)
  (selection-batch-apply-plan
   (selection-batch--plan-delete (selection-batch-current-snapshot))))

(defun selection-batch--plan-change-to-carets (source)
  "Plan cardinality-preserving deletion of SOURCE to unique carets."
  (let* ((selections (selection-batch--operator-selections source))
         (plan (selection-batch--operator-edit-plan
                source selections (make-list (length selections) "")
                'change nil 'caret))
         (seen (make-hash-table :test #'eql)))
    (dolist (selection
             (append (selection-batch-snapshot-selections
                      (selection-batch-plan-result-policy plan)) nil))
      (let ((position (selection-batch-selection-beginning selection)))
        (when (gethash position seen)
          (user-error "Change would merge carets at %d" position))
        (puthash position t seen)))
    plan))

(defun selection-batch-change-to-carets ()
  "Delete each selection atomically and preserve one unique caret per input."
  (interactive)
  (selection-batch-apply-plan
   (selection-batch--plan-change-to-carets
    (selection-batch-current-snapshot))))

(defun selection-batch--plan-fixed-replace (source string)
  "Plan replacement of every SOURCE selection with STRING."
  (unless (stringp string) (signal 'wrong-type-argument (list 'stringp string)))
  (let ((selections (selection-batch--operator-selections source)))
    (selection-batch--operator-edit-plan
     source selections (make-list (length selections) string)
     'replace (list (copy-sequence string)) 'select)))

(defun selection-batch-replace (string)
  "Replace every selection with fixed STRING, selecting each replacement."
  (interactive (list (selection-batch-read-string "Replace with: ")))
  (selection-batch-apply-plan
   (selection-batch--plan-fixed-replace
    (selection-batch-current-snapshot) string)))

(defun selection-batch--plan-case (source operator function)
  "Plan case OPERATOR by applying string FUNCTION to snapshot text."
  (let* ((selections (selection-batch--operator-selections source))
         (replacements
          (mapcar (lambda (selection)
                    (funcall function (selection-batch--operator-text source selection)))
                  selections)))
    (selection-batch--operator-edit-plan
     source selections replacements operator nil 'select)))

(defun selection-batch-uppercase ()
  "Uppercase each selected string without command replay."
  (interactive)
  (selection-batch-apply-plan
   (selection-batch--plan-case (selection-batch-current-snapshot)
                               'uppercase #'upcase)))

(defun selection-batch-lowercase ()
  "Lowercase each selected string without command replay."
  (interactive)
  (selection-batch-apply-plan
   (selection-batch--plan-case (selection-batch-current-snapshot)
                               'lowercase #'downcase)))

(defun selection-batch-capitalize ()
  "Capitalize each selected string without command replay."
  (interactive)
  (selection-batch-apply-plan
   (selection-batch--plan-case (selection-batch-current-snapshot)
                               'capitalize #'capitalize)))

(defun selection-batch--swap-case-string (string)
  "Return STRING with every cased character's case reversed."
  (mapconcat
   (lambda (character)
     (let* ((unit (string character))
            (lower (downcase unit))
            (upper (upcase unit)))
       (cond ((equal lower upper) unit)
             ((equal unit lower) upper)
             (t lower))))
   string ""))

(defun selection-batch-swap-case ()
  "Swap case in every selection atomically and select each result."
  (interactive)
  (selection-batch-apply-plan
   (selection-batch--plan-case (selection-batch-current-snapshot)
                               'swap-case #'selection-batch--swap-case-string)))

(defun selection-batch--plan-replace-characters (source character)
  "Plan replacing every selected character in SOURCE with CHARACTER."
  (let ((unit (cond ((characterp character) (string character))
                    ((and (stringp character) (= (length character) 1)) character)
                    (t (user-error "Replacement must be exactly one character"))))
        (selections (selection-batch--operator-selections source)))
    (selection-batch--operator-edit-plan
     source selections
     (mapcar (lambda (selection)
               (apply #'concat (make-list
                                (- (selection-batch-selection-end selection)
                                   (selection-batch-selection-beginning selection))
                                unit)))
             selections)
     'replace-characters (list unit) 'select)))

(defun selection-batch-replace-characters (character)
  "Replace each selected character with CHARACTER, preserving cardinality."
  (interactive (list (read-char-exclusive "Replace selected characters with: ")))
  (selection-batch-apply-plan
   (selection-batch--plan-replace-characters
    (selection-batch-current-snapshot) character)))

(defun selection-batch--plan-insert (source string after-p)
  "Plan fixed STRING insertion before or AFTER-P each SOURCE selection."
  (unless (stringp string) (signal 'wrong-type-argument (list 'stringp string)))
  (let* ((original (selection-batch--operator-selections source))
         (points
         (mapcar
          (lambda (selection)
            (let ((position (if after-p
                                (selection-batch-selection-end selection)
                              (selection-batch-selection-beginning selection))))
              (selection-batch-snapshot-selection-create
               :id (selection-batch-snapshot-selection-id selection)
               :anchor position :cursor position)))
          original)))
    (selection-batch--operator-edit-plan
     source points (make-list (length points) string)
     (if after-p 'insert-after 'insert-before)
     (list (copy-sequence string)) 'select nil original)))

(defun selection-batch--plan-caret-insert (source string)
  "Plan literal STRING insertion at each empty caret in SOURCE in O(N).
Result positions are computed by one position-sorted pass.  Duplicate caret
positions are rejected because they cannot have unambiguous ownership."
  (unless (stringp string) (signal 'wrong-type-argument (list 'stringp string)))
  (let* ((selections (selection-batch--operator-selections source))
         (results (make-vector (length selections) nil))
         (delta 0) previous edits)
    (cl-loop for selection in selections for index from 0
      do
      (unless (selection-batch-selection-empty-p selection)
        (user-error "Batch insertion requires empty carets"))
      (let ((position (selection-batch-selection-beginning selection)))
        (when (and previous (<= position previous))
          (user-error "Batch insertion carets share position %d" position))
        (setq previous position)
        (let* ((result-position (+ position delta (length string)))
               (result (selection-batch-snapshot-selection-create
                        :id (selection-batch-snapshot-selection-id selection)
                        :anchor result-position :cursor result-position)))
          (aset results index result)
          (push (selection-batch-edit-create
                 :selection-id (selection-batch-snapshot-selection-id selection)
                 :logical-index index :beginning position :end position
                 :replacement string :result result :tie-break index)
                edits)
          (cl-incf delta (length string)))))
    (selection-batch--operator-plan
     source edits (append results nil)
     (selection-batch-snapshot-primary-id source) nil nil t)))

(defun selection-batch-insert-before (string)
  "Insert fixed STRING before every selection in deterministic logical order."
  (interactive (list (selection-batch-read-string "Insert before: ")))
  (selection-batch-apply-plan
   (selection-batch--plan-insert
    (selection-batch-current-snapshot) string nil)))

(defun selection-batch-insert-after (string)
  "Insert fixed STRING after every selection in deterministic logical order."
  (interactive (list (selection-batch-read-string "Insert after: ")))
  (selection-batch-apply-plan
   (selection-batch--plan-insert
    (selection-batch-current-snapshot) string t)))

(defun selection-batch--require-text-vector (&optional candidate)
  "Return a valid typed CANDIDATE, defaulting to the package register."
  (setq candidate (or candidate selection-batch-register))
  (unless (selection-batch-text-vector-p candidate)
    (user-error "Selection batch register does not contain a text vector"))
  ;; Reconstruct through the checked public constructor.  This catches corrupt
  ;; private values and prevents later cardinality checks from trusting them.
  (selection-batch-text-vector-create
   :values (selection-batch-text-vector-values candidate)
   :primary-index
   (selection-batch-text-vector-primary-index candidate)
   :metadata (selection-batch-text-vector-metadata candidate)))

(defun selection-batch--plan-paste (source register)
  "Plan broadcast or pairwise paste of typed REGISTER over SOURCE."
  (let* ((selections (selection-batch--operator-selections source))
         (values (append (selection-batch-text-vector-values register) nil))
         (source-count (length selections))
         (value-count (length values))
         replacements policy)
    ;; Resolve cardinality before constructing even one edit descriptor.
    (cond
     ((= value-count 1)
      (setq replacements (make-list source-count (car values))
            policy 'broadcast))
     ((= value-count source-count)
      (setq replacements values policy 'pairwise))
     (t (user-error "Cannot paste %d values into %d selections"
                    value-count source-count)))
    (selection-batch--operator-edit-plan
     source selections replacements 'paste nil 'select policy nil
     (list register))))

(defun selection-batch-paste ()
  "Broadcast one register value or pair N values with N selections."
  (interactive)
  (let ((source (selection-batch-current-snapshot))
        (register (selection-batch--require-text-vector)))
    (selection-batch-apply-plan
     (selection-batch--plan-paste source register))))

(defun selection-batch--register-replacements (source register)
  "Resolve REGISTER to broadcast or pairwise replacements for SOURCE."
  (let* ((selections (selection-batch--operator-selections source))
         (values (append (selection-batch-text-vector-values register) nil)))
    (cond ((= (length values) 1) (make-list (length selections) (car values)))
          ((= (length values) (length selections)) values)
          (t (user-error "Cannot paste %d values beside %d selections"
                         (length values) (length selections))))))

(defun selection-batch--plan-paste-adjacent (source register after-p)
  "Plan typed REGISTER insertion before or AFTER-P SOURCE selections."
  (let* ((selections (selection-batch--operator-selections source))
         (points
          (mapcar
           (lambda (selection)
             (let ((position (if after-p
                                 (selection-batch-selection-end selection)
                               (selection-batch-selection-beginning selection))))
               (selection-batch-snapshot-selection-create
                :id (selection-batch-snapshot-selection-id selection)
                :anchor position :cursor position)))
           selections)))
    (selection-batch--operator-edit-plan
     source points (selection-batch--register-replacements source register)
     (if after-p 'paste-after 'paste-before) nil 'select
     'one-per-selection selections (list register))))

(defun selection-batch-paste-before ()
  "Insert the typed vector before selections without replacing them."
  (interactive)
  (let ((source (selection-batch-current-snapshot))
        (register (selection-batch--require-text-vector)))
    (selection-batch-apply-plan
     (selection-batch--plan-paste-adjacent source register nil))))

(defun selection-batch-paste-after ()
  "Insert the typed vector after selections without replacing them."
  (interactive)
  (let ((source (selection-batch-current-snapshot))
        (register (selection-batch--require-text-vector)))
    (selection-batch-apply-plan
     (selection-batch--plan-paste-adjacent source register t))))

(defun selection-batch--line-position (selection end-p)
  "Return containing line beginning or END-P end for SELECTION."
  (save-excursion
    (goto-char (if end-p
                   (max (selection-batch-selection-beginning selection)
                        (1- (selection-batch-selection-end selection)))
                 (selection-batch-selection-beginning selection)))
    (if end-p (line-end-position) (line-beginning-position))))

(defun selection-batch--unique-line-representatives (source key-function)
  "Return one SOURCE representative for every distinct line KEY-FUNCTION key.
Groups retain the position of their first logical source.  A group containing
SOURCE's primary selection is represented by that primary; every other group
is represented by its first logical source."
  (let ((primary-id (selection-batch-snapshot-primary-id source))
        groups)
    (dolist (selection (selection-batch--operator-selections source))
      (let* ((key (funcall key-function selection))
             (group (cl-find key groups :key #'car :test #'equal)))
        (if group
            (when (equal primary-id
                         (selection-batch-snapshot-selection-id selection))
              (setcdr group selection))
          (setq groups (append groups (list (cons key selection)))))))
    (mapcar #'cdr groups)))

(defun selection-batch--plan-line-insert (source string end-p operator)
  "Plan STRING insertion at each SOURCE containing line boundary."
  (unless (stringp string) (signal 'wrong-type-argument (list 'stringp string)))
  (let* ((selections
          (selection-batch--unique-line-representatives
           source (lambda (selection)
                    (selection-batch--line-position selection end-p))))
         (points
          (mapcar (lambda (selection)
                    (let ((position (selection-batch--line-position selection end-p)))
                      (selection-batch-snapshot-selection-create
                       :id (selection-batch-snapshot-selection-id selection)
                       :anchor position :cursor position)))
                  selections)))
    (selection-batch--operator-edit-plan
     source points (make-list (length points) string) operator (list string)
     'select nil selections)))

(defun selection-batch-insert-line-beginning (string)
  "Insert STRING at the beginning of every containing logical line."
  (interactive (list (selection-batch-read-string "Insert at line beginning: ")))
  (selection-batch-apply-plan
   (selection-batch--plan-line-insert
    (selection-batch-current-snapshot) string nil 'insert-line-beginning)))

(defun selection-batch-insert-line-end (string)
  "Insert STRING at the end of every containing logical line."
  (interactive (list (selection-batch-read-string "Insert at line end: ")))
  (selection-batch-apply-plan
   (selection-batch--plan-line-insert
    (selection-batch-current-snapshot) string t 'insert-line-end)))

(defun selection-batch--plan-open-line (source below-p)
  "Plan one empty line above or BELOW-P each SOURCE containing line."
  (let* ((line-key
          (lambda (selection)
            (save-excursion
              (goto-char
               (max (selection-batch-selection-beginning selection)
                    (1- (selection-batch-selection-end selection))))
              (line-beginning-position))))
         (position-for
          (lambda (selection)
            (let ((line-end (selection-batch--line-position selection t)))
              (if below-p
                  (if (< line-end (point-max)) (1+ line-end) line-end)
                (selection-batch--line-position selection nil)))))
         (selections
          (selection-batch--unique-line-representatives source line-key))
         (points
          (mapcar
           (lambda (selection)
             (let ((position (funcall position-for selection)))
               (selection-batch-snapshot-selection-create
                :id (selection-batch-snapshot-selection-id selection)
                :anchor position :cursor position)))
           selections)))
    (selection-batch--operator-edit-plan
     source points (make-list (length points) "\n")
     (if below-p 'open-line-below 'open-line-above) nil 'select nil selections)))

(defun selection-batch-open-line-above ()
  "Insert one empty logical line above every containing line."
  (interactive)
  (selection-batch-apply-plan
   (selection-batch--plan-open-line (selection-batch-current-snapshot) nil)))

(defun selection-batch-open-line-below ()
  "Insert one empty logical line below every containing line."
  (interactive)
  (selection-batch-apply-plan
   (selection-batch--plan-open-line (selection-batch-current-snapshot) t)))

(defun selection-batch--plan-text-transform (source operator function arguments)
  "Plan FUNCTION over every selected string as OPERATOR with ARGUMENTS."
  (let ((selections (selection-batch--operator-selections source)))
    (selection-batch--operator-edit-plan
     source selections
     (mapcar (lambda (selection)
               (funcall function (selection-batch--operator-text source selection)))
             selections)
     operator arguments 'select)))

(defun selection-batch-trim-whitespace ()
  "Trim surrounding whitespace inside every selection."
  (interactive)
  (selection-batch-apply-plan
   (selection-batch--plan-text-transform
    (selection-batch-current-snapshot) 'trim-whitespace #'string-trim nil)))

(defun selection-batch-join-lines ()
  "Join line breaks inside every selection using one separating space."
  (interactive)
  (selection-batch-apply-plan
   (selection-batch--plan-text-transform
    (selection-batch-current-snapshot) 'join-lines
    (lambda (text) (replace-regexp-in-string "[ \t]*\n[ \t]*" " " text)) nil)))

(defun selection-batch--line-span (selection)
  "Return the complete containing line span for SELECTION within narrowing."
  (save-excursion
    (goto-char (selection-batch-selection-beginning selection))
    (let ((beginning (line-beginning-position)))
      (goto-char (max (selection-batch-selection-beginning selection)
                      (1- (selection-batch-selection-end selection))))
      (cons beginning (min (point-max) (1+ (line-end-position)))))))

(defun selection-batch--map-lines (text function)
  "Apply FUNCTION to every logical line in TEXT, retaining newline shape."
  (mapconcat function (split-string text "\n" nil) "\n"))

(defun selection-batch--plan-line-transform (source operator function arguments)
  "Plan whole-containing-line FUNCTION for SOURCE as OPERATOR."
  (let* ((selections
          (selection-batch--unique-line-representatives
           source #'selection-batch--line-span))
         (spans
          (mapcar (lambda (selection)
                    (pcase-let ((`(,beginning . ,end)
                                  (selection-batch--line-span selection)))
                      (selection-batch-snapshot-selection-create
                       :id (selection-batch-snapshot-selection-id selection)
                       :anchor (if (selection-batch-selection-forward-p selection)
                                   beginning end)
                       :cursor (if (selection-batch-selection-forward-p selection)
                                   end beginning))))
                  selections)))
    (selection-batch--operator-edit-plan
     source spans
     (mapcar (lambda (span)
               (funcall function (selection-batch--operator-text source span)))
             spans)
     operator arguments 'select)))

(defun selection-batch-indent-lines (prefix)
  "Indent every containing line by literal PREFIX."
  (interactive (list (selection-batch-read-string "Indent prefix: " "  ")))
  (unless (and (stringp prefix) (> (length prefix) 0))
    (user-error "Indent prefix must be a nonempty string"))
  (selection-batch-apply-plan
   (selection-batch--plan-line-transform
    (selection-batch-current-snapshot) 'indent-lines
    (lambda (text)
      (selection-batch--map-lines text
       (lambda (line) (if (string-empty-p line) line (concat prefix line)))))
    (list prefix))))

(defun selection-batch-unindent-lines (amount)
  "Remove up to AMOUNT leading spaces or tabs from every containing line."
  (interactive "p")
  (unless (and (integerp amount) (> amount 0))
    (user-error "Unindent amount must be positive"))
  (selection-batch-apply-plan
   (selection-batch--plan-line-transform
    (selection-batch-current-snapshot) 'unindent-lines
    (lambda (text)
      (selection-batch--map-lines
       text (lambda (line)
              (if (string-match (format "\\`[ \t]\\{0,%d\\}" amount) line)
                  (substring line (match-end 0)) line))))
    (list amount))))

(defun selection-batch--copy-register-from-source (source metadata-source)
  "Return a typed vector containing SOURCE selection text."
  (selection-batch-text-vector-create
   :values (vconcat
            (mapcar (lambda (selection)
                      (selection-batch--operator-text source selection))
                    (selection-batch--operator-selections source)))
   :primary-index (selection-batch--operator-primary-index source)
   :metadata (list :text-properties 'preserve :source metadata-source)))

(defun selection-batch--plan-yank-delete (source)
  "Plan typed-vector copy plus nonsequential atomic deletion of SOURCE."
  (let* ((delete-plan (selection-batch--plan-delete source))
         (register (selection-batch--copy-register-from-source source 'yank-delete)))
    (selection-batch-plan-create
     :buffer (selection-batch-plan-buffer delete-plan)
     :source-buffer-tick (selection-batch-plan-source-buffer-tick delete-plan)
     :source-generation (selection-batch-plan-source-generation delete-plan)
     :source-narrowing (selection-batch-plan-source-narrowing delete-plan)
     :edits (selection-batch-plan-edits delete-plan)
     :edits-ordered-p t
     :result-policy (selection-batch-plan-result-policy delete-plan)
     :register-update register
     :recipe (selection-batch--operator-recipe
              'yank-delete nil 'merge-overlaps 'caret))))

(defun selection-batch-yank-delete ()
  "Copy selections into the typed vector, then delete them atomically."
  (interactive)
  (selection-batch-apply-plan
   (selection-batch--plan-yank-delete (selection-batch-current-snapshot))))

(defun selection-batch-import-scalar (string)
  "Import STRING explicitly as a one-element typed vector.
No newline splitting or kill-ring inference is performed."
  (interactive (list (selection-batch-read-string "Import scalar: ")))
  (unless (stringp string) (signal 'wrong-type-argument (list 'stringp string)))
  (setq selection-batch-register
        (selection-batch-text-vector-create
         :values (vector string) :primary-index 0
         :metadata '(:text-properties preserve :source explicit-scalar))))

(defun selection-batch-register-to-kill-ring (separator)
  "Join the typed register with explicit SEPARATOR and call `kill-new' once.
This is the only kill-ring bridge; selection boundaries are otherwise retained."
  (interactive (list (selection-batch-read-string "Join register with: " "\n")))
  (unless (stringp separator)
    (signal 'wrong-type-argument (list 'stringp separator)))
  (let* ((register (selection-batch--require-text-vector))
         (scalar (mapconcat #'identity
                            (append (selection-batch-text-vector-values register) nil)
                            separator)))
    (kill-new scalar)
    scalar))

(defun selection-batch--plan-from-recipe (source recipe)
  "Replan semantic RECIPE against current SOURCE selections."
  (pcase (selection-batch-recipe-operator recipe)
    ('copy (selection-batch--plan-copy source))
    ('delete (selection-batch--plan-delete source))
    ('change (selection-batch--plan-change-to-carets source))
    ('replace (selection-batch--plan-fixed-replace
               source (car (selection-batch-recipe-arguments recipe))))
    ('uppercase (selection-batch--plan-case source 'uppercase #'upcase))
    ('lowercase (selection-batch--plan-case source 'lowercase #'downcase))
    ('capitalize (selection-batch--plan-case source 'capitalize #'capitalize))
    ('swap-case (selection-batch--plan-case
                 source 'swap-case #'selection-batch--swap-case-string))
    ('replace-characters
     (selection-batch--plan-replace-characters
      source (car (selection-batch-recipe-arguments recipe))))
    ('insert-before (selection-batch--plan-insert
                     source (car (selection-batch-recipe-arguments recipe)) nil))
    ('insert-after (selection-batch--plan-insert
                    source (car (selection-batch-recipe-arguments recipe)) t))
    ('paste (selection-batch--plan-paste
             source
             (selection-batch--require-text-vector
              (car (selection-batch-recipe-arguments recipe)))))
    ((or 'paste-before 'paste-after)
     (selection-batch--plan-paste-adjacent
      source
      (selection-batch--require-text-vector
       (car (selection-batch-recipe-arguments recipe)))
      (eq (selection-batch-recipe-operator recipe) 'paste-after)))
    ('insert-line-beginning
     (selection-batch--plan-line-insert
      source (car (selection-batch-recipe-arguments recipe)) nil
      'insert-line-beginning))
    ('insert-line-end
     (selection-batch--plan-line-insert
      source (car (selection-batch-recipe-arguments recipe)) t 'insert-line-end))
    ('open-line-above (selection-batch--plan-open-line source nil))
    ('open-line-below (selection-batch--plan-open-line source t))
    ('trim-whitespace
     (selection-batch--plan-text-transform source 'trim-whitespace #'string-trim nil))
    ('join-lines
     (selection-batch--plan-text-transform
      source 'join-lines
      (lambda (text) (replace-regexp-in-string "[ \t]*\n[ \t]*" " " text)) nil))
    ('indent-lines
     (let ((prefix (car (selection-batch-recipe-arguments recipe))))
       (selection-batch--plan-line-transform
        source 'indent-lines
        (lambda (text)
          (selection-batch--map-lines
           text (lambda (line)
                  (if (string-empty-p line) line (concat prefix line)))))
        (list prefix))))
    ('unindent-lines
     (let ((amount (car (selection-batch-recipe-arguments recipe))))
       (selection-batch--plan-line-transform
        source 'unindent-lines
        (lambda (text)
          (selection-batch--map-lines
           text (lambda (line)
                  (if (string-match (format "\\`[ \t]\\{0,%d\\}" amount) line)
                      (substring line (match-end 0)) line))))
        (list amount))))
    ('yank-delete (selection-batch--plan-yank-delete source))
    (_ (user-error "Unsupported selection batch recipe: %S"
                   (selection-batch-recipe-operator recipe)))))

(defun selection-batch-repeat ()
  "Replan the last semantic recipe against the current live selections."
  (interactive)
  (unless (selection-batch-recipe-p selection-batch-last-recipe)
    (user-error "There is no semantic selection batch recipe"))
  (let ((source (selection-batch-current-snapshot))
        (recipe (selection-batch--plan-copy-value selection-batch-last-recipe)))
    (selection-batch-apply-plan
     (selection-batch--plan-from-recipe source recipe))))

(dolist (command '(selection-batch-copy selection-batch-delete
                    selection-batch-change-to-carets
                    selection-batch-replace selection-batch-uppercase
                    selection-batch-lowercase selection-batch-capitalize
                    selection-batch-swap-case selection-batch-replace-characters
                    selection-batch-insert-before selection-batch-insert-after
                    selection-batch-paste selection-batch-paste-before
                    selection-batch-paste-after
                    selection-batch-insert-line-beginning
                    selection-batch-insert-line-end
                    selection-batch-open-line-above selection-batch-open-line-below
                    selection-batch-trim-whitespace selection-batch-join-lines
                    selection-batch-indent-lines selection-batch-unindent-lines
                    selection-batch-yank-delete selection-batch-repeat
                    selection-batch-register-to-kill-ring
                    selection-batch-import-scalar))
  (selection-batch-register-transaction-command command))

(provide 'selection-batch-operators)
;;; selection-batch-operators.el ends here
