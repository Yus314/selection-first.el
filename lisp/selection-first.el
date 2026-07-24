;;; selection-first.el --- Meow-independent selection-first frontend -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Yus314

;; Author: Yus314 <shizhaoyoujie@gmail.com>
;; Maintainer: Yus314 <shizhaoyoujie@gmail.com>
;; Version: 0.1.0-pre
;; Package-Requires: ((emacs "31.0"))
;; Keywords: editing, convenience
;; URL: https://github.com/Yus314/selection-first.el
;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:
;; A small modal frontend over selection-batch.  It presents singleton native
;; point/mark state and plural selection-batch sessions through one SelectionSet
;; boundary, without consulting Meow state or replaying commands per selection.

;;; Code:

(require 'cl-lib)
(require 'selection-batch)

(defgroup selection-first nil
  "Selection-first modal editing over selection-batch."
  :group 'editing)

(defvar-local selection-first-mode nil
  "Non-nil when the selection-first frontend is enabled in this buffer.")

(defvar-local selection-first--state nil
  "Current frontend state, including `normal', `insert', and `batch-insert'.")

(defvar-local selection-first--normal-active nil
  "Non-nil while the selection-first normal keymap should be active.")

(defvar-local selection-first--batch-insert-active nil
  "Non-nil while the transactional batch-insert keymap is active.")

(defvar-local selection-first--batch-insert-fingerprint nil
  "Expected exclusive ownership state for the next batch-insert intent.")

(cl-defstruct (selection-first--typing-episode
               (:constructor selection-first--typing-episode-create))
  "Frontend ownership of one user-visible typing undo unit."
  owner kind handle initial-tick changed finalized undo-limits
  intents before-change repeatable)

(defvar-local selection-first--typing-episode nil
  "The live frontend typing episode, or nil.")

(defvar-local selection-first--last-repeat-recipe nil
  "Last successfully committed typed semantic repeat recipe.")

(defvar-local selection-first--last-object-recipe nil
  "Last successful position-free text-object selection recipe.")

(defvar selection-first--intent-recording-inhibit nil
  "Dynamically non-nil while a typed plan records its intent explicitly.")

(defun selection-first--episode-add-intent (intent)
  "Append one normalized position-free INTENT to the live typing episode."
  (when selection-first--typing-episode
    (setf (selection-first--typing-episode-intents
           selection-first--typing-episode)
          (append (selection-first--typing-episode-intents
                   selection-first--typing-episode)
                  (list (selection-batch--plan-copy-value intent))))))

(defun selection-first--typing-before-change (beginning end)
  "Capture native change bounds BEGINNING and END without retaining positions."
  (unless selection-first--intent-recording-inhibit
    (when selection-first--typing-episode
      (setf (selection-first--typing-episode-before-change
             selection-first--typing-episode)
            (list beginning end (point))))))

(defun selection-first--typing-after-change (beginning end old-length)
  "Convert one committed native change into a position-free typed intent."
  (unless selection-first--intent-recording-inhibit
    (when-let* ((episode selection-first--typing-episode)
                (before (selection-first--typing-episode-before-change episode)))
      (pcase-let ((`(,old-beginning ,old-end ,old-point) before))
        (setf (selection-first--typing-episode-before-change episode) nil)
        (cond
         ((and (= old-length 0) (> end beginning))
          (let ((text (buffer-substring beginning end)))
            (selection-first--episode-add-intent
             (if (equal text "\n") '(newline) (list 'string text)))))
         ((and (> old-length 0) (= beginning end))
          (cond
           ((= old-end old-point)
            (selection-first--episode-add-intent
             (list 'backward-delete old-length)))
           ((= old-beginning old-point)
            (selection-first--episode-add-intent
             (list 'forward-delete old-length)))
           (t (setf (selection-first--typing-episode-repeatable episode) nil))))
         (t (setf (selection-first--typing-episode-repeatable episode) nil)))
        (selection-first--note-typing-success)))))

(defun selection-first--install-typing-hooks ()
  "Install buffer-local native intent capture for the live episode."
  (add-hook 'before-change-functions #'selection-first--typing-before-change nil t)
  (add-hook 'after-change-functions #'selection-first--typing-after-change nil t))

(defun selection-first--remove-typing-hooks ()
  "Remove buffer-local native intent capture hooks."
  (remove-hook 'before-change-functions #'selection-first--typing-before-change t)
  (remove-hook 'after-change-functions #'selection-first--typing-after-change t))

(defun selection-first--begin-typing-episode (kind)
  "Begin a KIND typing episode in the current buffer.
The prepared change-group handle remains inactive across command iterations."
  (when selection-first--typing-episode
    (selection-first--discard-typing-episode selection-first--typing-episode))
  (let ((limits
         (mapcar (lambda (symbol)
                   (list symbol (local-variable-p symbol) (symbol-value symbol)))
                 '(undo-limit undo-strong-limit undo-outer-limit))))
    (let ((episode
           (selection-first--typing-episode-create
            :owner (current-buffer) :kind kind
            :handle (prepare-change-group)
            :initial-tick (buffer-chars-modified-tick)
            :intents nil :repeatable t
            :undo-limits limits)))
      (condition-case err
          (progn
            ;; A typing episode is intentionally one potentially large undo
            ;; command.  Suppress command-loop truncation until it is closed;
            ;; this can retain memory proportional to all text typed during
            ;; the episode.
            (setq-local undo-limit most-positive-fixnum)
            (setq-local undo-strong-limit most-positive-fixnum)
            (setq-local undo-outer-limit nil)
            (setq selection-first--typing-episode episode)
            (selection-first--install-typing-hooks))
        ((error quit)
         (selection-first--restore-typing-undo-limits episode)
         (signal (car err) (cdr err)))))))

(defun selection-first--restore-typing-undo-limits (episode)
  "Restore undo limits saved in EPISODE without changing undo records."
  (dolist (entry (selection-first--typing-episode-undo-limits episode))
    (pcase-let ((`(,symbol ,local-p ,value) entry))
      (set (make-local-variable symbol) value)
      (unless local-p (kill-local-variable symbol)))))

(defun selection-first--discard-typing-episode (episode)
  "Finish EPISODE's undo unit but discard its pending repeat publication."
  (when (and episode (eq selection-first--typing-episode episode))
    (unwind-protect
        (when (and (eq (selection-first--typing-episode-owner episode)
                       (current-buffer))
                   (or (selection-first--typing-episode-changed episode)
                       (/= (selection-first--typing-episode-initial-tick episode)
                           (buffer-chars-modified-tick))))
          (undo-amalgamate-change-group
           (selection-first--typing-episode-handle episode)))
      (setf (selection-first--typing-episode-finalized episode) t)
      (selection-first--remove-typing-hooks)
      (selection-first--restore-typing-undo-limits episode)
      (setq selection-first--typing-episode nil))))

(defun selection-first--note-typing-success ()
  "Record one successfully committed text intent in the live episode."
  (when (and selection-first--typing-episode
             (eq (selection-first--typing-episode-owner
                  selection-first--typing-episode)
                 (current-buffer)))
    (setf (selection-first--typing-episode-changed
           selection-first--typing-episode) t)))

(defun selection-first--typing-episode-recipe (episode)
  "Return EPISODE's publishable typed recipe, or nil for no semantic edit."
  (when (and (selection-first--typing-episode-repeatable episode)
             (selection-first--typing-episode-changed episode)
             (or (selection-first--typing-episode-intents episode)
                 (eq (selection-first--typing-episode-kind episode) 'change)))
    (selection-batch-recipe-create
     :operator (selection-first--typing-episode-kind episode)
     :arguments (vconcat (selection-first--typing-episode-intents episode))
     :count 1 :cardinality-policy 'broadcast
     :selection-shape '(:input any :result carets)
     :result-policy 'caret :adapter-id 'selection-first-typing)))

(defun selection-first--commit-central-recipe (recipe)
  "Publish a defensive copy of RECIPE and reject hostile watcher mutation."
  (let* ((expected (selection-batch--plan-copy-value recipe))
         (publication (selection-batch--plan-copy-value expected)))
    (setq selection-first--last-repeat-recipe publication)
    (unless (equal selection-first--last-repeat-recipe expected)
      (error "A variable watcher mutated selection-first repeat state"))))

(defun selection-first--restore-central-recipe (recipe)
  "Restore copied RECIPE without allowing watchers to corrupt compensation."
  (selection-batch--restore-watched-global
   'selection-first--last-repeat-recipe recipe))

(defun selection-first--finalize-typing-episode ()
  "Idempotently finish and, after commit, publish the current typing episode."
  (let ((episode selection-first--typing-episode))
    (when (and episode
               (not (selection-first--typing-episode-finalized episode)))
      (unwind-protect
          (when (and (eq (selection-first--typing-episode-owner episode)
                         (current-buffer))
                     (or (selection-first--typing-episode-changed episode)
                         (/= (selection-first--typing-episode-initial-tick episode)
                             (buffer-chars-modified-tick))))
            (undo-amalgamate-change-group
             (selection-first--typing-episode-handle episode))
            ;; Publication is deliberately after the undo/operation commit.
            (when-let* ((recipe (selection-first--typing-episode-recipe episode)))
              (let ((old (selection-batch--plan-copy-value
                          selection-first--last-repeat-recipe)))
                (condition-case err
                    (selection-first--commit-central-recipe recipe)
                  ((error quit)
                   (selection-first--restore-central-recipe old)
                   (signal (car err) (cdr err)))))))
        (setf (selection-first--typing-episode-finalized episode) t)
        (selection-first--remove-typing-hooks)
        (selection-first--restore-typing-undo-limits episode)
        (when (eq selection-first--typing-episode episode)
          (setq selection-first--typing-episode nil))))))

(defun selection-first--fail-closed-typing-exit (state &optional collapse)
  "Discard pending typing, optionally COLLAPSE the backend, and enter STATE.
Teardown continues after an `error' or `quit' and then re-signals the first
condition."
  (let (first-error)
    (cl-labels ((attempt (function)
                  (condition-case err (funcall function)
                    ((error quit) (unless first-error (setq first-error err))))))
      (attempt (lambda ()
                 (selection-first--discard-typing-episode
                  selection-first--typing-episode)))
      (when collapse
        (attempt (lambda ()
                   (when (selection-first--own-session-p)
                     (selection-batch-collapse)))))
      (attempt (lambda () (selection-first--set-state state))))
    (when first-error (signal (car first-error) (cdr first-error)))))

(defvar-local selection-first--vertical-run nil
  "Continuation record for a vertical command run.
The plist contains `:goals' and the successful result `:fingerprint'.")

(defvar-local selection-first--selection-history nil
  "Frontend selection-only undo snapshots for the current buffer.")

(defvar-local selection-first--selection-redo nil
  "Frontend selection-only redo snapshots for the current buffer.")

(defvar-local selection-first--last-find-recipe nil
  "Last successful position-free character find recipe in this buffer.")

(defun selection-first--clear-selection-history ()
  "Clear frontend selection-only undo and redo state."
  (setq selection-first--selection-history nil
        selection-first--selection-redo nil))

(defun selection-first--valid-history-limit ()
  "Return the validated shared selection history limit."
  (unless (and (integerp selection-batch-history-limit)
               (>= selection-batch-history-limit 0))
    (user-error "`selection-batch-history-limit' must be a non-negative integer"))
  selection-batch-history-limit)

(defun selection-first--bounded-cons (snapshot history limit)
  "Prepend SNAPSHOT to HISTORY, bounded by validated integer LIMIT."
  (cond
   ((= limit 0) nil)
   ((< (length history) limit) (cons snapshot history))
   (t (cl-subseq (cons snapshot history) 0 limit))))

(defconst selection-first--vertical-commands
  '(selection-first-previous-line
    selection-first-next-line
    selection-first-previous-line-extend
    selection-first-next-line-extend)
  "Commands that continue a per-selection vertical goal-column run.")

(defun selection-first--eligible-buffer-p ()
  "Return non-nil when the current buffer supports selection-first editing."
  (and (not (minibufferp))
       (not buffer-read-only)
       (not (derived-mode-p 'special-mode))))

(defun selection-first--set-state (state)
  "Set frontend STATE while enforcing typing-episode ownership.
A live typing episode may coexist only with `insert' or `batch-insert'."
  (unwind-protect
      (when (and selection-first--typing-episode
                 (not (memq state '(insert batch-insert))))
        (selection-first--discard-typing-episode
         selection-first--typing-episode))
    (unless (eq state 'batch-insert)
      (setq selection-first--batch-insert-fingerprint nil))
    (setq selection-first--state state
          selection-first--normal-active
          (and selection-first-mode (eq state 'normal))
          selection-first--batch-insert-active
          (and selection-first-mode (eq state 'batch-insert)))))

(defun selection-first--own-session-p ()
  "Return non-nil when the live session belongs to the current buffer."
  (selection-batch-owned-by-p))

(defun selection-first--collapse-foreign-session ()
  "Collapse a live session owned by another buffer before ownership handoff."
  (when (and (selection-batch-active-p)
             (not (selection-first--own-session-p)))
    (when-let* ((owner (selection-batch-owner-buffer)))
      (with-current-buffer owner
        (selection-first--fail-closed-typing-exit 'normal)))
    (selection-batch-collapse-owner)))

(defun selection-first-current-snapshot ()
  "Return the current singleton or plural selection set as a snapshot."
  (selection-first--collapse-foreign-session)
  (if (selection-first--own-session-p)
      (selection-batch-current-snapshot)
    (selection-batch-provider-snapshot
     (selection-batch-provider-region t))))

(defun selection-first--project-single (selection)
  "Project SELECTION to native point/mark without retaining a session."
  (when (selection-first--own-session-p)
    (selection-batch-collapse))
  (goto-char (selection-batch-snapshot-selection-cursor selection))
  (set-mark (selection-batch-snapshot-selection-anchor selection))
  (setq mark-active t)
  (activate-mark)
  nil)

(defun selection-first--assert-current-snapshot-context
    (snapshot &optional ignore-generation)
  "Reject foreign or stale SNAPSHOT before frontend installation.
When IGNORE-GENERATION is non-nil, validate only immutable buffer context."
  (unless (eq (selection-batch-snapshot-buffer snapshot) (current-buffer))
    (user-error "Cannot install a selection set from another buffer"))
  (unless (= (selection-batch-snapshot-buffer-tick snapshot)
             (buffer-chars-modified-tick))
    (user-error "Selection snapshot buffer tick is stale"))
  (unless (equal (selection-batch-snapshot-narrowing snapshot)
                 (cons (point-min) (point-max)))
    (user-error "Selection snapshot narrowing is stale"))
  (when (and (not ignore-generation)
             (selection-first--own-session-p))
    (unless (= (selection-batch-snapshot-generation snapshot)
               (selection-batch-snapshot-generation
                (selection-batch-current-snapshot)))
      (user-error "Selection snapshot generation is stale"))))

(defun selection-first-install-snapshot (snapshot)
  "Install SNAPSHOT through the singleton/plural storage boundary."
  (unless (eq (current-buffer)
              (selection-batch-snapshot-buffer snapshot))
    (user-error "Cannot install a selection set from another buffer"))
  (selection-first--collapse-foreign-session)
  (selection-first--assert-current-snapshot-context snapshot)
  (let* ((normalized (selection-batch-normalize-snapshot snapshot 'reject))
         (selections (selection-batch-snapshot-selections normalized)))
    (if (= 1 (length selections))
        (progn
          (selection-first--project-single (aref selections 0))
          normalized)
      (selection-batch-install-snapshot normalized t)
      (selection-batch-current-snapshot))))

(defun selection-first-install-ranges (ranges &optional primary-id)
  "Install RANGES as the current set.
Each range is (ID ANCHOR CURSOR).  PRIMARY-ID defaults to the first ID."
  (unless ranges
    (user-error "A selection set cannot be empty"))
  (selection-first-install-snapshot
   (selection-batch-snapshot-create
    :buffer (current-buffer)
    :buffer-tick (buffer-chars-modified-tick)
    :generation (if (selection-first--own-session-p)
                    (selection-batch-snapshot-generation
                     (selection-batch-current-snapshot))
                  0)
    :primary-id (or primary-id (caar ranges))
    :narrowing (cons (point-min) (point-max))
    :selections
    (vconcat
     (mapcar
      (lambda (range)
        (pcase-let ((`(,id ,anchor ,cursor) range))
          (selection-batch-snapshot-selection-create
           :id id :anchor anchor :cursor cursor)))
      ranges)))))

(defun selection-first--copy-snapshot-with-selections (source selections)
  "Copy SOURCE while replacing its immutable SELECTIONS."
  (selection-batch-snapshot-with-selections source (vconcat selections)))

(defun selection-first--reconcile-installed-snapshot (snapshot)
  "Enforce the frontend's native-singleton/plural-session boundary for SNAPSHOT."
  (if (and (selection-first--own-session-p)
           (= 1 (length (selection-batch-snapshot-selections snapshot))))
      (progn
        (selection-batch-collapse)
        snapshot)
    snapshot))

(defun selection-first--snapshot-semantic-equal-p (left right)
  "Return non-nil when LEFT and RIGHT describe the same SelectionSet value."
  (and (eq (selection-batch-snapshot-buffer left)
           (selection-batch-snapshot-buffer right))
       (= (selection-batch-snapshot-buffer-tick left)
          (selection-batch-snapshot-buffer-tick right))
       (equal (selection-batch-snapshot-narrowing left)
              (selection-batch-snapshot-narrowing right))
       (equal (selection-batch-snapshot-primary-id left)
              (selection-batch-snapshot-primary-id right))
       (equal (selection-batch-snapshot-selections left)
              (selection-batch-snapshot-selections right))))

(defun selection-first--record-selection-transition (before after limit)
  "Record a transition from BEFORE to AFTER using validated LIMIT."
  (unless (selection-first--snapshot-semantic-equal-p before after)
    (setq selection-first--selection-history
          (selection-first--bounded-cons
           before selection-first--selection-history limit)
          selection-first--selection-redo nil)))

(defun selection-first--apply-transform-raw (transform arguments)
  "Apply TRANSFORM with ARGUMENTS without changing frontend history."
  (selection-first--collapse-foreign-session)
  (if (selection-first--own-session-p)
      (selection-first--reconcile-installed-snapshot
       (apply #'selection-batch-apply-transform-unrecorded transform arguments))
    (let* ((before (selection-first-current-snapshot))
           (candidate (apply transform before arguments)))
      (selection-first-install-snapshot candidate))))

(defun selection-first--apply-transform (transform &rest arguments)
  "Apply pure TRANSFORM with ARGUMENTS to the current set."
  (let* ((limit (selection-first--valid-history-limit))
         (before (selection-first-current-snapshot))
         (after (selection-first--apply-transform-raw transform arguments)))
    (selection-first--record-selection-transition before after limit)
    after))

(defun selection-first--map-selections (snapshot function)
  "Return SNAPSHOT with FUNCTION applied to every selection."
  (selection-first--copy-snapshot-with-selections
   snapshot
   (mapcar function
           (append (selection-batch-snapshot-selections snapshot) nil))))

(defun selection-first--normalize-count (count)
  "Return COUNT as a supported positive command count.
Nil means one for direct Lisp callers.  Zero, negative, and malformed counts
are deliberately unsupported rather than acquiring universal semantics."
  (setq count (or count 1))
  (unless (and (integerp count) (> count 0))
    (user-error "Selection count must be a positive integer"))
  count)

(defun selection-first--char-motion (snapshot direction extend &optional count)
  "Move every SNAPSHOT selection by COUNT chars in DIRECTION.
When EXTEND is non-nil retain each anchor; otherwise select the adjacent char."
  (setq count (selection-first--normalize-count count))
  (with-current-buffer (selection-batch-snapshot-buffer snapshot)
    (selection-first--map-selections
     snapshot
     (lambda (selection)
       (let* ((id (selection-batch-snapshot-selection-id selection))
              (cursor (selection-batch-snapshot-selection-cursor selection))
              anchor target)
         (if extend
             (setq anchor (selection-batch-snapshot-selection-anchor selection)
                   target (+ cursor (* direction count)))
           (if (> direction 0)
               (setq target (+ (selection-batch-selection-end selection) count)
                     anchor (1- target))
             (setq target (- (selection-batch-selection-beginning selection) count)
                   anchor (1+ target))))
         (unless (<= (point-min) target (point-max))
           (user-error "Selection motion reached buffer boundary"))
         (selection-batch-snapshot-selection-create
          :id id :anchor anchor :cursor target))))))

(defun selection-first-forward-char (&optional count)
  "Select the COUNTth next character for every selection."
  (interactive "p")
  (selection-first--apply-transform #'selection-first--char-motion 1 nil
                                    (selection-first--normalize-count count)))

(defun selection-first-backward-char (&optional count)
  "Select the COUNTth previous character backward for every selection."
  (interactive "p")
  (selection-first--apply-transform #'selection-first--char-motion -1 nil
                                    (selection-first--normalize-count count)))

(defun selection-first-forward-char-extend (&optional count)
  "Extend every selection cursor forward by COUNT characters."
  (interactive "p")
  (selection-first--apply-transform #'selection-first--char-motion 1 t
                                    (selection-first--normalize-count count)))

(defun selection-first-backward-char-extend (&optional count)
  "Extend every selection cursor backward by COUNT characters."
  (interactive "p")
  (selection-first--apply-transform #'selection-first--char-motion -1 t
                                    (selection-first--normalize-count count)))

(defun selection-first--word-target (cursor direction)
  "Return word boundary from CURSOR in DIRECTION."
  (save-excursion
    (goto-char cursor)
    (condition-case nil
        (if (> direction 0) (forward-word 1) (backward-word 1))
      ((beginning-of-buffer end-of-buffer)
       (user-error "Selection motion reached buffer boundary")))
    (point)))

(defun selection-first--word-motion (snapshot direction)
  "Move every SNAPSHOT selection to a word in DIRECTION."
  (with-current-buffer (selection-batch-snapshot-buffer snapshot)
    (selection-first--map-selections
     snapshot
     (lambda (selection)
       (let* ((cursor (selection-batch-snapshot-selection-cursor selection))
              (target (selection-first--word-target cursor direction)))
         (selection-batch-snapshot-selection-create
          :id (selection-batch-snapshot-selection-id selection)
          :anchor cursor :cursor target))))))

(defun selection-first-forward-word ()
  "Select forward to the next word boundary for every selection."
  (interactive)
  (selection-first--apply-transform #'selection-first--word-motion 1))

(defun selection-first-backward-word ()
  "Select backward to the previous word boundary for every selection."
  (interactive)
  (selection-first--apply-transform #'selection-first--word-motion -1))

(defun selection-first--cursor-column (selection)
  "Return the display column of SELECTION's directed cursor character."
  (save-excursion
    (goto-char
     (selection-batch-selection-directed-cursor-position selection))
    (current-column)))

(defun selection-first--fresh-vertical-goals (snapshot)
  "Return freshly measured per-selection display columns for SNAPSHOT."
  (with-current-buffer (selection-batch-snapshot-buffer snapshot)
    (mapcar
     (lambda (selection)
       (cons (selection-batch-snapshot-selection-id selection)
             (selection-first--cursor-column selection)))
     (append (selection-batch-snapshot-selections snapshot) nil))))

(defun selection-first--snapshot-fingerprint (snapshot)
  "Return the state fingerprint that owns a vertical run for SNAPSHOT."
  (list
   (selection-batch-snapshot-buffer snapshot)
   (selection-batch-snapshot-buffer-tick snapshot)
   (selection-batch-snapshot-narrowing snapshot)
   (mapcar
    (lambda (selection)
      (list (selection-batch-snapshot-selection-id selection)
            (selection-batch-snapshot-selection-anchor selection)
            (selection-batch-snapshot-selection-cursor selection)))
    (append (selection-batch-snapshot-selections snapshot) nil))))

(defun selection-first--continuing-vertical-goals-p (snapshot)
  "Return non-nil when the stored vertical run owns SNAPSHOT exactly."
  (and (memq last-command selection-first--vertical-commands)
       selection-first--vertical-run
       (equal (plist-get selection-first--vertical-run :fingerprint)
              (selection-first--snapshot-fingerprint snapshot))))

(defun selection-first--vertical-goals-for (snapshot)
  "Return continuing or freshly measured goal columns for SNAPSHOT."
  (if (selection-first--continuing-vertical-goals-p snapshot)
      (plist-get selection-first--vertical-run :goals)
    (selection-first--fresh-vertical-goals snapshot)))

(defun selection-first--line-target (cursor direction target-column character-p)
  "Move from CURSOR logical lines in DIRECTION toward TARGET-COLUMN.
When CHARACTER-P is non-nil, clamp to a character rather than the boundary past
a short line's final character.  Signal `user-error' at the accessible buffer
boundary; no whitespace is inserted."
  (save-excursion
    (goto-char cursor)
    (unless (zerop (forward-line direction))
      (user-error "Selection motion reached buffer boundary"))
    (let ((beginning (line-beginning-position))
          (end (line-end-position)))
      (move-to-column target-column)
      ;; Kakoune's nonempty selection goal is a character column, not the
      ;; boundary after the last content character.  Empty Emacs carets retain
      ;; their ordinary boundary-column behavior.
      (if (not character-p)
          (point)
        (cond
         ((and (= (point) end) (> end beginning)) (1- end))
         ((and (= beginning end) (< end (point-max))) beginning)
         (t (point)))))))

(defun selection-first--line-motion (snapshot direction extend goals count)
  "Move every SNAPSHOT cursor COUNT logical lines in DIRECTION.
GOALS maps selection IDs to display columns.  When EXTEND is non-nil retain
each anchor; otherwise install an empty caret at each target."
  (with-current-buffer (selection-batch-snapshot-buffer snapshot)
    (let ((moved
           (mapcar
            (lambda (selection)
              (let* ((id (selection-batch-snapshot-selection-id selection))
                     (goal-entry (cl-assoc id goals :test #'equal))
                     (cursor
                      (selection-batch-selection-directed-cursor-position
                       selection)))
                (unless goal-entry
                  (user-error "Vertical goal column is missing for a selection"))
                (let ((target (selection-first--line-target
                               cursor (* direction count) (cdr goal-entry)
                               (not (selection-batch-selection-empty-p
                                     selection)))))
                  (selection-batch-snapshot-selection-create
                   :id id
                   :anchor (if extend
                               (selection-batch-snapshot-selection-anchor selection)
                             target)
                   :cursor
                   (if (and extend
                            (< target (point-max))
                            (>= target
                                (selection-batch-snapshot-selection-anchor
                                 selection)))
                       (1+ target)
                     target)))))
            (append (selection-batch-snapshot-selections snapshot) nil))))
      (unless extend
        (let ((seen (make-hash-table :test #'eql)))
          (dolist (selection moved)
            (let ((target
                   (selection-batch-snapshot-selection-cursor selection)))
              (when (gethash target seen)
                (user-error "Vertical motion would merge selection cursors"))
              (puthash target t seen)))))
      (selection-first--copy-snapshot-with-selections snapshot moved))))

(defun selection-first--run-line-motion (direction extend &optional count)
  "Run COUNT-line vertical motion in DIRECTION, retaining anchors when EXTEND."
  (setq count (selection-first--normalize-count count))
  (let* ((snapshot (selection-first-current-snapshot))
         (goals (selection-first--vertical-goals-for snapshot))
         (result (selection-first--apply-transform
                  #'selection-first--line-motion direction extend goals count))
         (after (selection-first-current-snapshot)))
    (setq selection-first--vertical-run
          (list :goals (copy-tree goals)
                :fingerprint (selection-first--snapshot-fingerprint after)))
    result))

(defun selection-first-previous-line (&optional count)
  "Move every selection cursor COUNT logical lines up."
  (interactive "p")
  (selection-first--run-line-motion -1 nil count))

(defun selection-first-next-line (&optional count)
  "Move every selection cursor COUNT logical lines down."
  (interactive "p")
  (selection-first--run-line-motion 1 nil count))

(defun selection-first-previous-line-extend (&optional count)
  "Extend every selection cursor COUNT logical lines up."
  (interactive "p")
  (selection-first--run-line-motion -1 t count))

(defun selection-first-next-line-extend (&optional count)
  "Extend every selection cursor COUNT logical lines down."
  (interactive "p")
  (selection-first--run-line-motion 1 t count))

(defun selection-first-reverse ()
  "Reverse every selection direction."
  (interactive)
  (selection-first--apply-transform #'selection-batch-transform-reverse))

(defun selection-first-split-lines ()
  "Split every selection into logical-line content selections."
  (interactive)
  (selection-first--apply-transform #'selection-batch-transform-split-lines))

(defun selection-first-merge-overlapping ()
  "Merge overlapping selections, without merging mere adjacency."
  (interactive)
  (selection-first--apply-transform #'selection-batch-transform-merge))

(defun selection-first-line-beginning ()
  "Select from every directed cursor to its logical line beginning."
  (interactive)
  (selection-first--apply-transform
   #'selection-batch-transform-line-boundary 'beginning nil))

(defun selection-first-line-beginning-extend ()
  "Extend every selection cursor to its logical line beginning."
  (interactive)
  (selection-first--apply-transform
   #'selection-batch-transform-line-boundary 'beginning t))

(defun selection-first-line-end ()
  "Select from every directed cursor to its logical line end."
  (interactive)
  (selection-first--apply-transform
   #'selection-batch-transform-line-boundary 'end nil))

(defun selection-first-line-end-extend ()
  "Extend every selection cursor to its logical line end."
  (interactive)
  (selection-first--apply-transform
   #'selection-batch-transform-line-boundary 'end t))

(defun selection-first-whole-line ()
  "Select each whole logical line excluding its newline."
  (interactive)
  (selection-first--apply-transform #'selection-batch-transform-whole-lines nil))

(defun selection-first-whole-line-with-newline ()
  "Select each whole logical line including newline when present."
  (interactive)
  (selection-first--apply-transform #'selection-batch-transform-whole-lines t))

(defun selection-first-whole-buffer ()
  "Select the accessible buffer while preserving primary direction."
  (interactive)
  (selection-first--apply-transform #'selection-batch-transform-whole-buffer))

(defun selection-first-collapse-cursors ()
  "Collapse all selections to unique directed cursors."
  (interactive)
  (selection-first--apply-transform #'selection-batch-transform-collapse-cursors))

(defun selection-first-merge-contiguous ()
  "Merge overlapping or contiguous selections."
  (interactive)
  (selection-first--apply-transform #'selection-batch-transform-merge-contiguous))

(defun selection-first-keep-primary ()
  "Keep only primary selection."
  (interactive)
  (selection-first--apply-transform #'selection-batch-transform-keep-primary))

(defun selection-first-drop-primary ()
  "Drop primary selection and choose its next logical successor with wrap."
  (interactive)
  (selection-first--apply-transform #'selection-batch-transform-drop-primary))

(defun selection-first--rotate-primary (backward)
  "Rotate the plural primary, BACKWARD when non-nil; leave singleton state alone."
  (let ((snapshot (selection-first-current-snapshot)))
    (if (= 1 (length (selection-batch-snapshot-selections snapshot)))
        snapshot
      (selection-first--apply-transform
       #'selection-batch-transform-rotate-primary backward))))

(defun selection-first-primary-next ()
  "Make the next ordered selection primary, wrapping at the end."
  (interactive)
  (selection-first--rotate-primary nil))

(defun selection-first-primary-previous ()
  "Make the previous ordered selection primary, wrapping at the beginning."
  (interactive)
  (selection-first--rotate-primary t))

(defun selection-first-gather-same-all ()
  "Select every occurrence equal to the current primary selection."
  (interactive)
  (let* ((limit (selection-first--valid-history-limit))
         (before (selection-first-current-snapshot))
         (candidate
          (selection-batch-provider-snapshot
           (selection-batch-provider-current-same-text 'all)))
         (after (selection-first-install-snapshot candidate)))
    (selection-first--record-selection-transition before after limit)
    after))

(defun selection-first-gather-regexp (regexp)
  "Gather REGEXP matches throughout accessible text."
  (interactive
   (list (selection-first--read-regexp "Gather regexp in accessible text: ")))
  (let* ((limit (selection-first--valid-history-limit))
         (before (selection-first-current-snapshot))
         (candidate
          (selection-batch-provider-snapshot
           (selection-batch-provider-regexp regexp 'accessible)))
         (after (selection-first-install-snapshot candidate)))
    (selection-first--record-selection-transition before after limit)
    after))

(defun selection-first-gather-same-next ()
  "Add the next unselected occurrence equal to the primary selection."
  (interactive)
  (selection-first--apply-transform
   #'selection-batch-transform-add-same 'next))

(defun selection-first-gather-same-previous ()
  "Add the previous unselected occurrence equal to the primary selection."
  (interactive)
  (selection-first--apply-transform
   #'selection-batch-transform-add-same 'previous))

(defun selection-first--materialize-session ()
  "Ensure the current set is represented by a live selection-batch session."
  (selection-first--collapse-foreign-session)
  (unless (selection-first--own-session-p)
    (selection-batch-install-snapshot (selection-first-current-snapshot) t))
  (selection-batch-current-snapshot))

(defun selection-first--restore-history-snapshot (target)
  "Restore selection-only TARGET against the unchanged current buffer."
  (selection-first--assert-current-snapshot-context target t)
  (selection-first--materialize-session)
  (selection-first--reconcile-installed-snapshot
   (selection-batch-apply-transform-unrecorded
    (lambda (current saved)
      (selection-batch-snapshot-with-selections
       current
       (selection-batch-snapshot-selections saved)
       (selection-batch-snapshot-primary-id saved)))
    target)))

(defun selection-first--publish-batch-recipe ()
  "Publish the backend's committed recipe through the central typed contract."
  (when (selection-batch-recipe-p selection-batch-last-recipe)
    (selection-first--commit-central-recipe selection-batch-last-recipe)))

(defun selection-first--call-batch-command
    (command &optional demote-single history-barrier)
  "Materialize the set and call COMMAND in the frontend transaction boundary.
Optionally DEMOTE-SINGLE.  Clear selection history on a HISTORY-BARRIER."
  (let ((created (not (selection-first--own-session-p)))
        (old-central (selection-batch--plan-copy-value
                      selection-first--last-repeat-recipe))
        (old-history (copy-tree selection-first--selection-history))
        (old-redo (copy-tree selection-first--selection-redo)))
    (selection-first--materialize-session)
    (let ((selection-batch--plan-transaction-participants
           (cons
            (cons
             (lambda ()
               (selection-first--publish-batch-recipe)
               (when history-barrier
                 (selection-first--clear-selection-history)))
             (lambda ()
               (selection-first--restore-central-recipe old-central)
               (setq selection-first--selection-history old-history
                     selection-first--selection-redo old-redo)))
            selection-batch--plan-transaction-participants)))
      (condition-case err
          (prog1 (funcall command)
            (when (and demote-single
                       (selection-first--own-session-p)
                       (= 1 (selection-batch-count)))
              (selection-batch-collapse)))
        ((error quit)
         (when (and created (selection-first--own-session-p))
           (selection-batch-collapse))
         (signal (car err) (cdr err)))))))

(defun selection-first-copy ()
  "Copy the current set into the typed vector register."
  (interactive)
  (selection-first--call-batch-command #'selection-batch-copy t))

(defun selection-first-delete ()
  "Delete the current set atomically."
  (interactive)
  (selection-first--call-batch-command #'selection-batch-delete t t))

(defun selection-first-uppercase ()
  "Uppercase every selected string atomically."
  (interactive)
  (selection-first--call-batch-command #'selection-batch-uppercase t t))

(defun selection-first-lowercase ()
  "Lowercase every selected string atomically."
  (interactive)
  (selection-first--call-batch-command #'selection-batch-lowercase t t))

(defun selection-first-capitalize ()
  "Capitalize every selected string atomically."
  (interactive)
  (selection-first--call-batch-command #'selection-batch-capitalize t t))

(defun selection-first-change ()
  "Delete the current selections and enter singleton or plural insertion."
  (interactive)
  (let ((created (not (selection-first--own-session-p)))
        committed)
    (selection-first--materialize-session)
    (selection-first--begin-typing-episode 'change)
    (condition-case err
        (progn
          (let ((selection-first--intent-recording-inhibit t))
            (selection-batch-change-to-carets))
          ;; Past this edge, backend text and recipe state committed even if a
          ;; subsequent frontend transition fails.
          (setq committed t)
          (selection-first--note-typing-success)
          (selection-first--clear-selection-history)
          (if (= 1 (selection-batch-count))
              (let* ((snapshot (selection-batch-current-snapshot))
                     (selection (aref
                                 (selection-batch-snapshot-selections snapshot)
                                 0))
                     (position
                      (selection-batch-selection-beginning selection)))
                (selection-batch-collapse)
                (goto-char position)
                (deactivate-mark)
                (selection-first--set-state 'insert))
            (selection-first--set-state 'batch-insert)
            (setq selection-first--batch-insert-fingerprint
                  (selection-first--batch-fingerprint))))
      ((error quit)
       (if committed
           (condition-case nil
               (selection-first--fail-closed-typing-exit 'normal t)
             ((error quit) nil))
         ;; The backend compensated before the commit edge.  Restore episode
         ;; bookkeeping without touching undo records.
         (selection-first--discard-typing-episode
          selection-first--typing-episode)
         (when (and created (selection-first--own-session-p))
           (selection-batch-collapse))
         (selection-first--set-state 'normal))
       (signal (car err) (cdr err))))))

(defun selection-first--read-string (prompt)
  "Read a string with PROMPT using the current SelectionSet owner safely."
  (selection-first--collapse-foreign-session)
  (if (selection-first--own-session-p)
      (selection-batch-read-string prompt)
    (read-string prompt)))

(defun selection-first--read-regexp (prompt)
  "Read a regexp with PROMPT without exposing a suspended plural session."
  (selection-first--collapse-foreign-session)
  (if (selection-first--own-session-p)
      (selection-batch-read-regexp prompt)
    (read-regexp prompt)))

(defun selection-first--read-character (prompt)
  "Read exactly one committed character with PROMPT at a safe boundary."
  (selection-first--collapse-foreign-session)
  (let ((reader
         (lambda (text)
           (let ((event (read-char-exclusive text)))
             (when (= event 27) (signal 'quit nil))
             (unless (characterp event)
               (user-error "Find target must be exactly one character"))
             event))))
    (if (selection-first--own-session-p)
        (selection-batch-safe-prompt reader prompt)
      (funcall reader prompt))))

(defun selection-first--execute-find-recipe (recipe)
  "Apply position-free character find RECIPE and record frontend history."
  (let* ((limit (selection-first--valid-history-limit))
         (before (selection-first-current-snapshot))
         (candidate
          (selection-batch-transform-find-character
           before (plist-get recipe :character) (plist-get recipe :direction)
           (plist-get recipe :inclusive) (plist-get recipe :extend)
           (plist-get recipe :count)))
         (after
          (selection-first--apply-transform-raw
           (lambda (current)
             (unless (selection-first--snapshot-semantic-equal-p before current)
               (user-error "Selection set changed while finding a character"))
             candidate)
           nil)))
    (selection-first--record-selection-transition before after limit)
    after))

(defun selection-first--commit-find-recipe (recipe)
  "Publish a defensive copy of RECIPE and reject hostile watcher mutation."
  (let* ((expected (selection-batch--plan-copy-value recipe))
         (publication (selection-batch--plan-copy-value expected)))
    (setq selection-first--last-find-recipe publication)
    (unless (equal selection-first--last-find-recipe expected)
      (error "A variable watcher mutated selection-first find state"))
    ;; Detach committed state from references retained by a non-mutating watcher.
    (selection-batch--restore-watched-global
     'selection-first--last-find-recipe expected)))

(defun selection-first--restore-find-transaction
    (snapshot owned history redo find central object state fingerprint)
  "Compensate every frontend domain touched by failed find publication."
  (if owned
      (selection-batch-install-snapshot snapshot t)
    (when (selection-first--own-session-p) (selection-batch-collapse))
    (selection-first-install-snapshot snapshot))
  (setq selection-first--selection-history history
        selection-first--selection-redo redo
        selection-first--state state
        selection-first--batch-insert-fingerprint fingerprint)
  (selection-batch--restore-watched-global
   'selection-first--last-find-recipe find)
  (selection-batch--restore-watched-global
   'selection-first--last-repeat-recipe central)
  (selection-batch--restore-watched-global
   'selection-first--last-object-recipe object))

(defun selection-first--find-character
    (character count direction inclusive extend prompt)
  "Read or use CHARACTER and apply one counted find recipe described by other args."
  ;; Capture before prompting so context changes during a suspended reader
  ;; cannot silently retarget the operation.
  (let* ((count (selection-first--normalize-count count))
         (before (selection-first-current-snapshot))
         (committed (or character (selection-first--read-character prompt)))
         (recipe (list :character committed :direction direction
                       :inclusive inclusive :extend extend :count count)))
    (selection-first--assert-current-snapshot-context before)
    (when (selection-first--own-session-p)
      (unless (= (selection-batch-snapshot-generation before)
                 (selection-batch-snapshot-generation
                  (selection-batch-current-snapshot)))
        (user-error "Selection set changed while prompting")))
    (let ((owned (selection-first--own-session-p))
          (history (selection-batch--plan-copy-value
                    selection-first--selection-history))
          (redo (selection-batch--plan-copy-value selection-first--selection-redo))
          (old-find (selection-batch--plan-copy-value
                     selection-first--last-find-recipe))
          (central (selection-batch--plan-copy-value
                    selection-first--last-repeat-recipe))
          (object (selection-batch--plan-copy-value
                   selection-first--last-object-recipe))
          (state selection-first--state)
          (fingerprint (selection-batch--plan-copy-value
                        selection-first--batch-insert-fingerprint)))
      (let ((result (selection-first--execute-find-recipe recipe)))
        (condition-case err
            (progn
              (selection-first--commit-find-recipe recipe)
              result)
          ((error quit)
           (selection-first--restore-find-transaction
            before owned history redo old-find central object state fingerprint)
           (signal (car err) (cdr err))))))))

(defmacro selection-first--define-find-command
    (name direction inclusive extend prompt description)
  "Define NAME as one character-find command with the supplied semantics."
  `(defun ,name (&optional character count)
     ,description
     (interactive (list nil (prefix-numeric-value current-prefix-arg)))
     (selection-first--find-character
      character count ',direction ,inclusive ,extend ,prompt)))

(selection-first--define-find-command
 selection-first-find-forward forward t nil "Find forward: "
 "Select forward through the next prompted character.")
(selection-first--define-find-command
 selection-first-find-forward-extend forward t t "Extend find forward: "
 "Extend forward through the next prompted character.")
(selection-first--define-find-command
 selection-first-till-forward forward nil nil "Till forward: "
 "Select forward up to, but excluding, the next prompted character.")
(selection-first--define-find-command
 selection-first-till-forward-extend forward nil t "Extend till forward: "
 "Extend forward up to, but excluding, the next prompted character.")
(selection-first--define-find-command
 selection-first-find-backward backward t nil "Find backward: "
 "Select backward through the previous prompted character.")
(selection-first--define-find-command
 selection-first-find-backward-extend backward t t "Extend find backward: "
 "Extend backward through the previous prompted character.")
(selection-first--define-find-command
 selection-first-till-backward backward nil nil "Till backward: "
 "Select backward up to, but excluding, the previous prompted character.")
(selection-first--define-find-command
 selection-first-till-backward-extend backward nil t "Extend till backward: "
 "Extend backward up to, but excluding, the previous prompted character.")

(defun selection-first-repeat-find ()
  "Repeat the last successful character find/till without prompting."
  (interactive)
  (unless selection-first--last-find-recipe
    (user-error "No successful character find to repeat"))
  (selection-first--execute-find-recipe
   (copy-tree selection-first--last-find-recipe)))

(defun selection-first--regexp-transform (transform regexp prompt)
  "Prompt safely when needed, then apply TRANSFORM with REGEXP atomically.
PROMPT is used only when REGEXP is nil.  The complete immutable candidate is
computed from the pre-prompt SelectionSet and installed once after proving that
set still owns the buffer unchanged."
  (let* ((limit (selection-first--valid-history-limit))
         (before (selection-first-current-snapshot))
         (committed (or regexp (selection-first--read-regexp prompt))))
    (selection-first--assert-current-snapshot-context before)
    (let* ((candidate (funcall transform before committed))
           (after
            (selection-first--apply-transform-raw
             (lambda (current)
               (unless (selection-first--snapshot-semantic-equal-p before current)
                 (user-error "Selection set changed while prompting for regexp"))
               candidate)
             nil)))
      (selection-first--record-selection-transition before after limit)
      after)))

(defun selection-first-select-regexp (&optional regexp)
  "Replace every selection with its REGEXP matches independently."
  (interactive)
  (selection-first--regexp-transform
   #'selection-batch-transform-select-regexp regexp
   "Select regexp matches inside selections: "))

(defun selection-first-split-regexp (&optional regexp)
  "Split every selection around REGEXP matches independently."
  (interactive)
  (selection-first--regexp-transform
   #'selection-batch-transform-split-regexp regexp
   "Split selections by regexp: "))

(defun selection-first-keep-regexp (&optional regexp)
  "Keep selections whose text matches REGEXP."
  (interactive)
  (selection-first--regexp-transform
   #'selection-batch-transform-keep-regexp regexp
   "Keep selections matching: "))

(defun selection-first-drop-regexp (&optional regexp)
  "Drop selections whose text matches REGEXP."
  (interactive)
  (selection-first--regexp-transform
   #'selection-batch-transform-drop-regexp regexp
   "Drop selections matching: "))

(defun selection-first-insert-before-all (string)
  "Insert fixed STRING before every current selection atomically."
  (interactive (list (selection-first--read-string "Insert before all: ")))
  (selection-first--call-batch-command
   (lambda () (selection-batch-insert-before string)) t t))

(defun selection-first-insert-after-all (string)
  "Insert fixed STRING after every current selection atomically."
  (interactive (list (selection-first--read-string "Insert after all: ")))
  (selection-first--call-batch-command
   (lambda () (selection-batch-insert-after string)) t t))

(defun selection-first--typing-span (selection kind intents count)
  "Return (RANGE REPLACEMENT) for SELECTION after typed INTENTS COUNT times."
  (let* ((base-beginning (selection-batch-selection-beginning selection))
         (base-end (selection-batch-selection-end selection))
         (target (pcase kind
                   ('insert
                    (selection-batch-selection-directed-insertion-point
                     selection nil))
                   ('append
                    (selection-batch-selection-directed-insertion-point
                     selection t))
                   ('change base-beginning)
                   (_ (user-error "Unsupported typing recipe kind: %S" kind))))
         (left (if (eq kind 'change) base-beginning target))
         (right (if (eq kind 'change) base-end target))
         (payload "")
         (cursor 0))
    (dotimes (_ count)
      (dolist (intent (append intents nil))
        (pcase intent
          (`(string ,text)
           (unless (stringp text)
             (user-error "Typing string intent has invalid payload"))
           (setq payload (concat (substring payload 0 cursor) text
                                 (substring payload cursor))
                 cursor (+ cursor (length text))))
          (`(newline)
           (setq payload (concat (substring payload 0 cursor) "\n"
                                 (substring payload cursor))
                 cursor (1+ cursor)))
          (`(backward-delete ,amount)
           (unless (and (integerp amount) (> amount 0))
             (user-error "Typing delete count must be positive"))
           (dotimes (_ amount)
             (if (> cursor 0)
                 (setq payload (concat (substring payload 0 (1- cursor))
                                       (substring payload cursor))
                       cursor (1- cursor))
               (cl-decf left))))
          (`(forward-delete ,amount)
           (unless (and (integerp amount) (> amount 0))
             (user-error "Typing delete count must be positive"))
           (dotimes (_ amount)
             (if (< cursor (length payload))
                 (setq payload (concat (substring payload 0 cursor)
                                       (substring payload (1+ cursor))))
               (cl-incf right))))
          (_ (user-error "Unsupported typing intent: %S" intent)))))
    (unless (and (<= (point-min) left) (<= left right) (<= right (point-max)))
      (user-error "Repeated typing intent reached the accessible boundary"))
    (list
     (selection-batch-snapshot-selection-create
      :id (selection-batch-snapshot-selection-id selection)
      :anchor left :cursor right)
     payload cursor)))

(defun selection-first--typing-plan (source recipe)
  "Build one immutable typed plan by replanning RECIPE against SOURCE."
  (unless (and (eq (selection-batch-recipe-adapter-id recipe)
                   'selection-first-typing)
               (eq (selection-batch-recipe-cardinality-policy recipe) 'broadcast)
               (equal (selection-batch-recipe-selection-shape recipe)
                      '(:input any :result carets)))
    (user-error "Typing repeat recipe contract is incompatible"))
  (let* ((kind (selection-batch-recipe-operator recipe))
         (intents (selection-batch-recipe-arguments recipe))
         (count (selection-batch-recipe-count recipe))
         (sources (append (selection-batch-snapshot-selections source) nil))
         (spans (mapcar (lambda (selection)
                          (selection-first--typing-span
                           selection kind intents count))
                        sources))
         (ranges (mapcar #'car spans))
         (replacements (mapcar #'cadr spans))
         (entries
          (cl-loop for range in ranges for replacement in replacements
                   for index from 0
                   collect (list range index
                                 (selection-batch-selection-beginning range)
                                 (selection-batch-selection-end range)
                                 replacement t)))
         (selected-results
          (selection-batch--operator-entry-results entries 'select))
         (results
          (cl-loop for result in selected-results
                   for span in spans
                   collect
                   (let ((position (+ (selection-batch-selection-beginning result)
                                      (nth 2 span))))
                     (selection-batch-snapshot-selection-create
                      :id (selection-batch-snapshot-selection-id result)
                      :anchor position :cursor position))))
         edits)
    (setq edits
          (cl-loop for range in ranges for replacement in replacements
                   for result in results for index from 0
                   collect
                   (selection-batch-edit-create
                    :selection-id (selection-batch-snapshot-selection-id range)
                    :logical-index index
                    :beginning (selection-batch-selection-beginning range)
                    :end (selection-batch-selection-end range)
                    :replacement replacement :result result :tie-break index)))
    (selection-batch--operator-plan
     source edits results (selection-batch-snapshot-primary-id source) recipe)))

(defun selection-first--repeat-fixed-recipe (recipe)
  "Apply fixed backend RECIPE once against the current selection snapshot."
  (selection-first--call-batch-command
   (lambda ()
     (selection-batch-apply-plan
      (selection-batch--plan-from-recipe
       (selection-batch-current-snapshot) recipe)))
   t (selection-first--recipe-text-changing-p recipe)))

(defun selection-first--repeat-typing-recipe (recipe)
  "Apply typed episode RECIPE as one atomic plan against the current snapshot."
  ;; Plan before singleton materialization so precondition failures are exact
  ;; frontend no-ops (including point/mark and selection history).
  (let* ((created (not (selection-first--own-session-p)))
         (source (selection-first-current-snapshot))
         (plan (selection-first--typing-plan source recipe)))
    (selection-first--materialize-session)
    (condition-case err
        (progn
          (let ((selection-first--intent-recording-inhibit t))
            (selection-batch-apply-plan plan))
          (selection-first--clear-selection-history)
          (when (and (selection-first--own-session-p)
                     (= 1 (selection-batch-count)))
            (selection-batch-collapse)))
      ((error quit)
       (when (and created (selection-first--own-session-p))
         (selection-batch-collapse))
       (signal (car err) (cdr err))))))

(defun selection-first--recipe-text-changing-p (&optional recipe)
  "Return non-nil when typed RECIPE can change buffer text."
  (setq recipe (or recipe selection-first--last-repeat-recipe))
  (and (selection-batch-recipe-p recipe)
       (or (eq (selection-batch-recipe-adapter-id recipe)
               'selection-first-typing)
           (memq (selection-batch-recipe-operator recipe)
                 '(delete change replace uppercase lowercase capitalize swap-case
                   replace-characters insert-before insert-after paste
                   paste-before paste-after insert-line-beginning insert-line-end
                   open-line-above open-line-below trim-whitespace join-lines
                   indent-lines unindent-lines yank-delete)))))

(defun selection-first-repeat ()
  "Repeat the last typed semantic recipe once against the current snapshot."
  (interactive)
  (unless (selection-batch-recipe-p selection-first--last-repeat-recipe)
    (user-error "There is no typed semantic repeat recipe"))
  (let ((recipe (selection-batch--plan-copy-value
                 selection-first--last-repeat-recipe)))
    (pcase (selection-batch-recipe-adapter-id recipe)
      ('selection-first-typing (selection-first--repeat-typing-recipe recipe))
      ('selection-batch-fixed (selection-first--repeat-fixed-recipe recipe))
      (_ (user-error "Unsupported typed repeat adapter: %S"
                     (selection-batch-recipe-adapter-id recipe))))))

(defun selection-first-replace (string)
  "Replace every current selection with STRING."
  (interactive (list (selection-first--read-string "Replace with: ")))
  (selection-first--call-batch-command
   (lambda () (selection-batch-replace string)) t t))

(defun selection-first-paste ()
  "Paste the typed vector register over the current set."
  (interactive)
  (selection-first--call-batch-command #'selection-batch-paste t t))

(defmacro selection-first--define-batch-operator (name backend doc)
  "Define frontend NAME calling BACKEND atomically with DOC."
  `(defun ,name ()
     ,doc
     (interactive)
     (selection-first--call-batch-command #',backend t t)))

(selection-first--define-batch-operator
 selection-first-swap-case selection-batch-swap-case
 "Swap case in every selection atomically.")
(selection-first--define-batch-operator
 selection-first-paste-before selection-batch-paste-before
 "Paste the typed vector before selections without replacing them.")
(selection-first--define-batch-operator
 selection-first-paste-after selection-batch-paste-after
 "Paste the typed vector after selections without replacing them.")
(selection-first--define-batch-operator
 selection-first-open-line-above selection-batch-open-line-above
 "Open one empty line above every containing line.")
(selection-first--define-batch-operator
 selection-first-open-line-below selection-batch-open-line-below
 "Open one empty line below every containing line.")
(selection-first--define-batch-operator
 selection-first-trim-whitespace selection-batch-trim-whitespace
 "Trim surrounding whitespace in every selection.")
(selection-first--define-batch-operator
 selection-first-join-lines selection-batch-join-lines
 "Join line breaks inside every selection.")
(selection-first--define-batch-operator
 selection-first-yank-delete selection-batch-yank-delete
 "Copy the typed vector and delete selections atomically.")

(defun selection-first-replace-characters (&optional character)
  "Replace every selected character with one prompted CHARACTER."
  (interactive)
  (let ((committed (or character
                       (selection-first--read-character
                        "Replace selected characters with: "))))
    (selection-first--call-batch-command
     (lambda () (selection-batch-replace-characters committed)) t t)))

(defun selection-first-insert-line-beginning (string)
  "Insert fixed STRING at each containing line beginning."
  (interactive (list (selection-first--read-string "Insert at line beginning: ")))
  (selection-first--call-batch-command
   (lambda () (selection-batch-insert-line-beginning string)) t t))

(defun selection-first-insert-line-end (string)
  "Insert fixed STRING at each containing line end."
  (interactive (list (selection-first--read-string "Insert at line end: ")))
  (selection-first--call-batch-command
   (lambda () (selection-batch-insert-line-end string)) t t))

(defun selection-first-indent-lines (&optional prefix)
  "Indent containing lines by PREFIX, defaulting to two spaces."
  (interactive)
  (selection-first--call-batch-command
   (lambda () (selection-batch-indent-lines (or prefix "  "))) t t))

(defun selection-first-unindent-lines (&optional amount)
  "Unindent containing lines by AMOUNT columns, defaulting to two."
  (interactive)
  (selection-first--call-batch-command
   (lambda () (selection-batch-unindent-lines (or amount 2))) t t))

(defun selection-first-redo ()
  "Redo one whole-buffer text unit after finalizing frontend ownership."
  (interactive)
  (selection-first--finalize-typing-episode)
  (selection-first--collapse-foreign-session)
  ;; Finalization is irreversible ownership transfer: even when Emacs has no
  ;; redo candidate, never leave a dead insert state with no typing episode.
  (selection-first--set-state 'normal)
  (let ((saved (and (selection-first--own-session-p)
                    (selection-batch-current-snapshot)))
        (old-history (copy-tree selection-first--selection-history))
        (old-selection-redo (copy-tree selection-first--selection-redo)))
    (when (selection-first--own-session-p) (selection-batch-collapse))
    (condition-case err
        (let ((mark-active nil))
          ;; `undo-redo' is itself Emacs' supported history boundary.  Wrapping
          ;; it in a change group would add fresh undo state and destroy the
          ;; redo candidate before the primitive can inspect it.
          (undo-redo 1)
          (selection-first--clear-selection-history)
          (selection-first--set-state 'normal))
      ((error quit)
       (when saved
         (selection-batch-install-snapshot
          (selection-batch-snapshot-create
           :buffer (current-buffer) :buffer-tick (buffer-chars-modified-tick)
           :generation (selection-batch-snapshot-generation saved)
           :primary-id (selection-batch-snapshot-primary-id saved)
           :narrowing (cons (point-min) (point-max))
           :selections (selection-batch-snapshot-selections saved)) t))
       (setq selection-first--selection-history old-history
             selection-first--selection-redo old-selection-redo)
       (signal (car err) (cdr err))))))

(defun selection-first-undo ()
  "Undo one whole-buffer text unit and return to a singleton set."
  (interactive)
  (selection-first--finalize-typing-episode)
  (selection-first--collapse-foreign-session)
  (if (selection-first--own-session-p)
      (selection-batch-undo)
    (let ((mark-active nil))
      (undo-only 1)))
  (selection-first--clear-selection-history)
  (selection-first--set-state 'normal))

(defun selection-first-selection-undo ()
  "Undo one selection-only transformation across singleton/plural storage."
  (interactive)
  (unless selection-first--selection-history
    (user-error "No selection history"))
  (let ((limit (selection-first--valid-history-limit))
        (target (car selection-first--selection-history)))
    (selection-first--assert-current-snapshot-context target t)
    (let* ((before (selection-first-current-snapshot))
           (after (selection-first--restore-history-snapshot target)))
      (setq selection-first--selection-history
            (cdr selection-first--selection-history)
            selection-first--selection-redo
            (selection-first--bounded-cons
             before selection-first--selection-redo limit))
      after)))

(defun selection-first-selection-redo ()
  "Redo one selection-only transformation across singleton/plural storage."
  (interactive)
  (unless selection-first--selection-redo
    (user-error "No selection redo"))
  (let ((limit (selection-first--valid-history-limit))
        (target (car selection-first--selection-redo)))
    (selection-first--assert-current-snapshot-context target t)
    (let* ((before (selection-first-current-snapshot))
           (after (selection-first--restore-history-snapshot target)))
      (setq selection-first--selection-redo
            (cdr selection-first--selection-redo)
            selection-first--selection-history
            (selection-first--bounded-cons
             before selection-first--selection-history limit))
      after)))

(defun selection-first--batch-endpoint-transform (snapshot insert-p)
  "Return SNAPSHOT as unique carets before or after directed cursor characters.
When INSERT-P is non-nil use the boundary before each character, otherwise use
the boundary after it.  Empty selections retain their raw caret positions."
  (let ((seen (make-hash-table :test #'eql)))
    (selection-first--map-selections
     snapshot
     (lambda (selection)
       (let ((position
              (selection-batch-selection-directed-insertion-point
               selection (not insert-p))))
         (when (gethash position seen)
           (user-error "Batch insertion carets share position %d" position))
         (puthash position t seen)
         (selection-batch-snapshot-selection-create
          :id (selection-batch-snapshot-selection-id selection)
          :anchor position :cursor position))))))

(defun selection-first--enter-insert (insert-p)
  "Enter insertion before or after each directed cursor character.
INSERT-P non-nil means before; nil means after.  Empty selections keep their
raw caret position."
  (let* ((snapshot (selection-first-current-snapshot))
         (selections (selection-batch-snapshot-selections snapshot)))
    (if (= 1 (length selections))
        (let* ((selection (aref selections 0))
               (owned-session-p (selection-first--own-session-p))
               (old-point (point))
               (old-mark (mark t))
               (old-mark-active mark-active)
               (old-history selection-first--selection-history)
               (old-redo selection-first--selection-redo)
               (old-state selection-first--state)
               (old-fingerprint selection-first--batch-insert-fingerprint)
               episode)
          (condition-case err
              (progn
                ;; Prepare while the directed singleton and its frontend view
                ;; are still intact.  A signalling prepare is therefore a
                ;; semantic no-op, just as it is for plural insertion.
                (selection-first--begin-typing-episode
                 (if insert-p 'insert 'append))
                (setq episode selection-first--typing-episode)
                (when owned-session-p (selection-batch-collapse))
                (goto-char
                 (selection-batch-selection-directed-insertion-point
                  selection (not insert-p)))
                (deactivate-mark)
                (selection-first--clear-selection-history)
                (selection-first--set-state 'insert))
            ((error quit)
             (selection-first--discard-typing-episode episode)
             (if owned-session-p
                 (selection-batch-install-snapshot snapshot t)
               (goto-char old-point)
               (when old-mark (set-mark old-mark))
               (setq mark-active old-mark-active)
               (when old-mark-active (activate-mark)))
             (setq selection-first--selection-history old-history
                   selection-first--selection-redo old-redo
                   selection-first--batch-insert-fingerprint old-fingerprint)
             (selection-first--set-state old-state)
             (signal (car err) (cdr err)))))
      (let (episode)
        (condition-case err
            (progn
              ;; Preparation owns no semantic/frontend transition, so a
              ;; signalling prepare leaves the exact directed set untouched.
              (selection-first--begin-typing-episode
               (if insert-p 'insert 'append))
              (setq episode selection-first--typing-episode)
              (selection-first--apply-transform
               #'selection-first--batch-endpoint-transform insert-p)
              (selection-first--clear-selection-history)
              (selection-first--set-state 'batch-insert)
              (setq selection-first--batch-insert-fingerprint
                    (selection-first--batch-fingerprint)))
          ((error quit)
           (selection-first--discard-typing-episode episode)
           (signal (car err) (cdr err))))))))

(defun selection-first-insert ()
  "Enter native singleton or plural transactional insertion at cursors."
  (interactive)
  (selection-first--enter-insert t))

(defun selection-first-append ()
  "Enter native singleton or plural transactional insertion at anchors."
  (interactive)
  (selection-first--enter-insert nil))

(defun selection-first--batch-fingerprint ()
  "Return the current complete batch-insert ownership fingerprint."
  (let ((snapshot (selection-batch-current-snapshot)))
    (list :buffer (current-buffer)
          :tick (buffer-chars-modified-tick)
          :generation (selection-batch-snapshot-generation snapshot)
          :narrowing (cons (point-min) (point-max))
          :carets
          (mapcar (lambda (selection)
                    (list (selection-batch-snapshot-selection-id selection)
                          (selection-batch-snapshot-selection-anchor selection)
                          (selection-batch-snapshot-selection-cursor selection)))
                  (append (selection-batch-snapshot-selections snapshot) nil)))))

(defun selection-first--require-batch-insert ()
  "Return the current batch-insert snapshot or reject invalid frontend state."
  (unless (and (eq selection-first--state 'batch-insert)
               (selection-first--own-session-p))
    (selection-first--discard-typing-episode selection-first--typing-episode)
    (selection-first--set-state 'normal)
    (user-error "No plural batch-insert session is active"))
  (unless (equal selection-first--batch-insert-fingerprint
                 (selection-first--batch-fingerprint))
    (selection-first--fail-closed-typing-exit 'normal t)
    (user-error "Batch-insert ownership changed outside an intent"))
  (selection-batch-current-snapshot))

(defun selection-first--batch-record-success (snapshot &optional intent)
  "Record ownership after a successful typed INTENT returning SNAPSHOT."
  (setq selection-first--batch-insert-fingerprint
        (selection-first--batch-fingerprint))
  (when intent (selection-first--episode-add-intent intent))
  (selection-first--note-typing-success)
  snapshot)

(defun selection-first-batch-insert-string (string)
  "Insert committed literal STRING at every batch caret as one immutable plan.
This is the adapter boundary for future committed-text frontends; it does not
invoke or replay `self-insert-command'."
  (interactive "sCommitted text: ")
  (let ((source (selection-first--require-batch-insert)))
    (condition-case err
        (prog1 (selection-first--batch-record-success
                (let ((selection-first--intent-recording-inhibit t))
                  (selection-batch-apply-plan
                   (selection-batch--plan-caret-insert source string)))
                (if (equal string "\n") '(newline) (list 'string string)))
          (selection-first--clear-selection-history))
      ((error quit)
       (if (and (eq selection-first--state 'batch-insert)
                (selection-first--own-session-p))
           ;; Atomic rollback advances Emacs' monotonic modification tick even
           ;; though it restored the owned session and all buffer contents.
           (setq selection-first--batch-insert-fingerprint
                 (selection-first--batch-fingerprint))
         (selection-first--discard-typing-episode
          selection-first--typing-episode)
         (selection-first--set-state 'normal))
       (signal (car err) (cdr err))))))

(defun selection-first-batch-self-insert ()
  "Commit the current printable input event literally to all batch carets."
  (interactive)
  (unless (characterp last-command-event)
    (user-error "Batch insertion requires a character event"))
  (when (eq (get-char-code-property last-command-event 'general-category) 'Cc)
    (user-error "Batch insertion requires a printable character"))
  (selection-first-batch-insert-string (string last-command-event)))

(defun selection-first-batch-newline ()
  "Commit one literal newline to all batch carets."
  (interactive)
  (selection-first-batch-insert-string "\n"))

(defun selection-first--batch-delete-plan (source forward-p)
  "Plan one-character deletion at every SOURCE caret in direction FORWARD-P."
  (let ((selections (append (selection-batch-snapshot-selections source) nil))
        points)
    (dolist (selection selections)
      (unless (selection-batch-selection-empty-p selection)
        (user-error "Batch deletion requires empty carets"))
      (let* ((position (selection-batch-selection-beginning selection))
             (beginning (if forward-p position (1- position)))
             (end (if forward-p (1+ position) position)))
        (unless (and (<= (point-min) beginning) (<= end (point-max)))
          (user-error "Batch deletion reached buffer boundary"))
        (push (selection-batch-snapshot-selection-create
               :id (selection-batch-snapshot-selection-id selection)
               :anchor beginning :cursor end)
              points)))
    (let* ((plan (selection-batch--operator-edit-plan
                  source (nreverse points) (make-list (length selections) "")
                  (if forward-p 'batch-delete-forward 'batch-delete-backward)
                  nil 'caret))
           (seen (make-hash-table :test #'eql)))
      (dolist (selection
               (append (selection-batch-snapshot-selections
                        (selection-batch-plan-result-policy plan)) nil))
        (let ((position (selection-batch-selection-beginning selection)))
          (when (gethash position seen)
            (user-error "Batch deletion would merge carets at %d" position))
          (puthash position t seen)))
      plan)))

(defun selection-first-batch-delete-backward ()
  "Delete one character backward at every caret atomically."
  (interactive)
  (condition-case err
      (selection-first--batch-record-success
       (let ((selection-first--intent-recording-inhibit t))
         (selection-batch-apply-plan
          (selection-first--batch-delete-plan
           (selection-first--require-batch-insert) nil)))
       '(backward-delete 1))
    ((error quit)
     (if (and (eq selection-first--state 'batch-insert)
              (selection-first--own-session-p))
         ;; Compensation restores contents but advances the modification tick.
         (setq selection-first--batch-insert-fingerprint
               (selection-first--batch-fingerprint))
       (selection-first--discard-typing-episode
        selection-first--typing-episode)
       (selection-first--set-state 'normal))
     (signal (car err) (cdr err)))))

(defun selection-first-batch-delete-forward ()
  "Delete one character forward at every caret atomically."
  (interactive)
  (condition-case err
      (selection-first--batch-record-success
       (let ((selection-first--intent-recording-inhibit t))
         (selection-batch-apply-plan
          (selection-first--batch-delete-plan
           (selection-first--require-batch-insert) t)))
       '(forward-delete 1))
    ((error quit)
     (if (and (eq selection-first--state 'batch-insert)
              (selection-first--own-session-p))
         ;; Compensation restores contents but advances the modification tick.
         (setq selection-first--batch-insert-fingerprint
               (selection-first--batch-fingerprint))
       (selection-first--discard-typing-episode
        selection-first--typing-episode)
       (selection-first--set-state 'normal))
     (signal (car err) (cdr err)))))

(defun selection-first-exit-batch-insert ()
  "Leave batch insertion while retaining its plural empty-caret session."
  (interactive)
  (when (eq selection-first--state 'batch-insert)
    (condition-case err
        (progn
          (selection-first--finalize-typing-episode)
          (selection-first--set-state 'normal))
      ((error quit)
       (selection-first--fail-closed-typing-exit 'normal t)
       (signal (car err) (cdr err))))))

(defun selection-first-abort-batch-insert ()
  "Abandon batch insertion intent while preserving already committed text."
  (interactive)
  (when (eq selection-first--state 'batch-insert)
    (selection-first--discard-typing-episode selection-first--typing-episode)
    (selection-first--set-state 'normal)))

(defun selection-first-exit-insert ()
  "Leave native insert state and import point as a singleton caret."
  (interactive)
  (when (eq selection-first--state 'insert)
    (deactivate-mark)
    (condition-case err
        (progn
          (selection-first--finalize-typing-episode)
          (selection-first--set-state 'normal))
      ((error quit)
       (selection-first--fail-closed-typing-exit 'normal t)
       (signal (car err) (cdr err))))))

(defun selection-first-abort-insert ()
  "Abandon native insertion intent while preserving already committed text."
  (interactive)
  (when (eq selection-first--state 'insert)
    (deactivate-mark)
    (selection-first--discard-typing-episode selection-first--typing-episode)
    (selection-first--set-state 'normal)))

(defun selection-first-collapse ()
  "Collapse a plural set to its primary native region."
  (interactive)
  (selection-first--collapse-foreign-session)
  (when (selection-first--own-session-p)
    (selection-batch-collapse))
  (selection-first--clear-selection-history)
  (selection-first--set-state 'normal))

(defun selection-first--prepare-native-handoff ()
  "Finalize frontend typing and collapse state before native ownership."
  (selection-first--collapse-foreign-session)
  (selection-first--fail-closed-typing-exit 'normal t)
  (selection-first--clear-selection-history))

(defun selection-first--restore-source-normal-state (source)
  "Restore normal state in live enabled SOURCE only."
  (when (buffer-live-p source)
    (with-current-buffer source
      (when selection-first-mode
        (if (selection-first--eligible-buffer-p)
            (selection-first--set-state 'normal)
          (selection-first-mode -1))))))

(defun selection-first--call-native-command (command)
  "Call interactive COMMAND once while the frontend is in passthrough state."
  (unless (commandp command)
    (signal 'wrong-type-argument (list 'commandp command)))
  (selection-first--prepare-native-handoff)
  (let ((source (current-buffer)))
    (selection-first--set-state 'passthrough)
    (unwind-protect
        (progn
          (setq this-command command
                real-this-command command)
          (call-interactively command))
      (selection-first--restore-source-normal-state source))))

(defun selection-first-native-once (command)
  "Choose interactive COMMAND by name, call it once, then restore normal state."
  (interactive (list (read-command "Native command: ")))
  (selection-first--call-native-command command))

(defun selection-first-native-key-once ()
  "Read and execute one complete native key sequence, then restore normal state."
  (interactive)
  (selection-first--prepare-native-handoff)
  (let ((source (current-buffer)))
    (selection-first--set-state 'passthrough)
    (unwind-protect
        (let* ((keys (read-key-sequence "Native key: "))
               (command (key-binding keys)))
          (unless (commandp command)
            (user-error "Native key %s is not bound to a command"
                        (key-description keys)))
          (setq this-command command
                real-this-command command)
          (call-interactively command))
      (selection-first--restore-source-normal-state source))))

(defun selection-first-undefined-key ()
  "Reject an unspecified key in normal state."
  (interactive)
  (user-error "Undefined selection-first normal key; press ? for help"))

(defalias 'selection-first-undefined-printable #'selection-first-undefined-key)

(defconst selection-first--object-suffixes
  '(("w" word "word") ("W" WORD "WORD")
    ("\"" double-quote "double quotes") ("'" single-quote "single quotes")
    ("`" grave-quote "grave quotes") ("(" parentheses "parentheses")
    ("[" brackets "brackets") ("{" braces "braces") ("<" angles "angles"))
  "Canonical, closed built-in object suffix inventory.")

(defconst selection-first--object-prefixes
  '(("z" t nil "Inner" "replace")
    ("Z" nil nil "Whole" "replace")
    ("M-z" t t "Inner" "extend")
    ("M-Z" nil t "Whole" "extend"))
  "Two-event object prefix family: key, inner flag, extend flag, labels.")

(defun selection-first--object-recipe (kind inner extend count)
  "Return a copied position-free recipe for KIND, INNER, EXTEND, and COUNT."
  (vector 'selection-first-object kind (and inner t) (and extend t) count))

(defun selection-first--valid-object-recipe-p (recipe)
  "Return non-nil only for the closed, position-free object RECIPE shape."
  (and (vectorp recipe) (= (length recipe) 5)
       (eq (aref recipe 0) 'selection-first-object)
       (memq (aref recipe 1) selection-batch--object-kinds)
       (memq (aref recipe 2) '(nil t))
       (memq (aref recipe 3) '(nil t))
       (integerp (aref recipe 4)) (> (aref recipe 4) 0)))

(defun selection-first--commit-object-recipe (recipe)
  "Publish a defensive copy of position-free object RECIPE.
Reject mutation by variable watchers so callers can compensate atomically."
  (unless (selection-first--valid-object-recipe-p recipe)
    (user-error "Invalid text-object repeat recipe"))
  (let ((expected (copy-sequence recipe)))
    (setq selection-first--last-object-recipe (copy-sequence expected))
    (unless (equal selection-first--last-object-recipe expected)
      (error "A variable watcher mutated selection-first object repeat state"))))

(defun selection-first--restore-object-recipe (recipe)
  "Restore copied object RECIPE without watcher re-corruption."
  (selection-batch--restore-watched-global
   'selection-first--last-object-recipe recipe))

(defun selection-first--execute-object-recipe (recipe &optional publish)
  "Select text objects described by position-free RECIPE.
When PUBLISH is non-nil, publish RECIPE only after installation succeeds.  The
selection, selection-only history, and prior recipe are restored together if a
post-install publication hook fails."
  (unless (selection-first--valid-object-recipe-p recipe)
    (user-error "No valid text-object recipe to execute"))
  (let* ((limit (selection-first--valid-history-limit))
         (before (selection-first-current-snapshot))
         (old-recipe (and selection-first--last-object-recipe
                          (copy-sequence selection-first--last-object-recipe)))
         (old-history (copy-tree selection-first--selection-history))
         (old-redo (copy-tree selection-first--selection-redo))
         (candidate
          (selection-batch-object-select
           before (aref recipe 1) (aref recipe 2) (aref recipe 4)
           (aref recipe 3)))
         installed)
    (condition-case err
        (let ((after
               (selection-first--apply-transform-raw
                (lambda (current)
                  (unless (selection-first--snapshot-semantic-equal-p before current)
                    (user-error "Selection set changed while selecting an object"))
                  candidate)
                nil)))
          (setq installed t)
          (when publish (selection-first--commit-object-recipe recipe))
          (selection-first--record-selection-transition before after limit)
          after)
      ((error quit)
       (when installed
         (condition-case nil (selection-first--restore-history-snapshot before)
           ((error quit) nil)))
       (selection-first--restore-object-recipe old-recipe)
       (setq selection-first--selection-history old-history
             selection-first--selection-redo old-redo)
       (signal (car err) (cdr err))))))

(defun selection-first-select-object (kind inner extend &optional count)
  "Select KIND for every selection, using INNER, EXTEND, and positive COUNT."
  (setq count (selection-first--normalize-count count))
  (selection-first--execute-object-recipe
   (selection-first--object-recipe kind inner extend count) t))

(defun selection-first-repeat-object ()
  "Repeat the last successful object selection at current directed cursors."
  (interactive)
  (unless (selection-first--valid-object-recipe-p
           selection-first--last-object-recipe)
    (user-error "No successful text-object selection to repeat"))
  (selection-first--execute-object-recipe
   (copy-sequence selection-first--last-object-recipe)))

(defconst selection-first--object-grammar
  (cl-loop
   for (prefix inner extend label action) in selection-first--object-prefixes
   append
   (cl-loop
    for (suffix kind description) in selection-first--object-suffixes
    for command = (intern (format "selection-first-object-%s-%s-%s"
                                  (downcase label) action kind))
    do (let ((captured-kind kind) (captured-inner inner)
             (captured-extend extend))
         (defalias command
           (lambda (&optional count)
             (interactive "p")
             (selection-first-select-object
              captured-kind captured-inner captured-extend count))
           (format "%s-select %s for every selection."
                   label description)))
    collect (list (concat prefix " " suffix) command "Object"
                  (format "%s %s (%s)" label description action))))
  "Generated closed object grammar entries.")

(defconst selection-first--grammar
  (append
   '(("d" selection-first-backward-char "Move" "Select previous character")
    ("n" selection-first-forward-char "Move" "Select next character")
    ("f" selection-first-find-forward "Find" "Find forward including target")
    ("F" selection-first-find-forward-extend "Find" "Extend find forward including target")
    ("C-f" selection-first-till-forward "Find" "Till forward excluding target")
    ("C-S-f" selection-first-till-forward-extend "Find" "Extend till forward excluding target")
    ("M-f" selection-first-find-backward "Find" "Find backward including target")
    ("M-F" selection-first-find-backward-extend "Find" "Extend find backward including target")
    ("C-M-f" selection-first-till-backward "Find" "Till backward excluding target")
    ("C-M-S-f" selection-first-till-backward-extend "Find" "Extend till backward excluding target")
    ("M-." selection-first-repeat-find "Find" "Repeat last successful find/till")
    ("t" selection-first-previous-line "Move" "Move to previous logical line")
    ("s" selection-first-next-line "Move" "Move to next logical line")
    ("D" selection-first-backward-char-extend "Extend" "Extend cursor backward")
    ("N" selection-first-forward-char-extend "Extend" "Extend cursor forward")
    ("T" selection-first-previous-line-extend "Extend" "Extend to previous logical line")
    ("S" selection-first-next-line-extend "Extend" "Extend to next logical line")
    ("b" selection-first-backward-word "Move" "Select to previous word boundary")
    ("w" selection-first-forward-word "Move" "Select to next word boundary")
    ("h" selection-first-line-beginning "Move" "Select to logical line beginning")
    ("H" selection-first-line-beginning-extend "Extend" "Extend to logical line beginning")
    ("e" selection-first-line-end "Move" "Select to logical line end")
    ("E" selection-first-line-end-extend "Extend" "Extend to logical line end")
    ("v" selection-first-whole-line "Selection" "Select whole logical line")
    ("V" selection-first-whole-line-with-newline "Selection" "Select whole line including newline")
    ("%" selection-first-whole-buffer "Selection" "Select accessible buffer")
    ("M-;" selection-first-collapse-cursors "Selection" "Collapse to directed cursors")
    ("," selection-first-keep-primary "Selection" "Keep only primary selection")
    ("M-," selection-first-drop-primary "Selection" "Drop primary selection")
    ("g" selection-first-gather-regexp "Gather" "Gather regexp matches in accessible text")
    ("l" selection-first-split-lines "Selection" "Split selections into logical lines")
    ("m" selection-first-merge-overlapping "Selection" "Merge overlapping selections")
    ("M-m" selection-first-merge-contiguous "Selection" "Merge overlapping or contiguous selections")
    (";" selection-first-reverse "Selection" "Reverse anchor and cursor")
    ("]" selection-first-primary-next "Selection" "Next primary (wrap)")
    ("[" selection-first-primary-previous "Selection" "Previous primary (wrap)")
    ("c" selection-first-change "Insert" "Delete selections and enter insertion")
    ("SPC n" selection-first-gather-same-next "Gather" "Add next equal occurrence")
    ("SPC p" selection-first-gather-same-previous "Gather" "Add previous equal occurrence")
    ("SPC a" selection-first-gather-same-all "Gather" "Gather all equal selections")
    ("M-s" selection-first-select-regexp "Refine" "Select regexp matches inside each selection")
    ("M-S" selection-first-split-regexp "Refine" "Split each selection around regexp matches")
    ("M-k" selection-first-keep-regexp "Refine" "Keep selections matching regexp")
    ("M-K" selection-first-drop-regexp "Refine" "Drop selections matching regexp")
    ("SPC s" selection-first-select-regexp "Refine" "Select regexp matches inside each selection")
    ("SPC S" selection-first-split-regexp "Refine" "Split each selection around regexp matches")
    ("SPC k" selection-first-keep-regexp "Refine" "Keep selections matching regexp")
    ("SPC d" selection-first-drop-regexp "Refine" "Drop selections matching regexp")
    ("SPC u" selection-first-selection-undo "History" "Undo selection-only transformation")
    ("SPC U" selection-first-selection-redo "History" "Redo selection-only transformation")
    ("SPC q" selection-first-collapse "Gather" "Collapse to primary selection")
    ("i" selection-first-insert "Insert" "Insert at directed cursor endpoints")
    ("a" selection-first-append "Insert" "Insert at anchor endpoints")
    ("I" selection-first-insert-before-all "Insert" "Insert fixed text before selections")
    ("A" selection-first-insert-after-all "Insert" "Insert fixed text after selections")
    ("." selection-first-repeat "Operate" "Repeat last semantic selection recipe")
    ("p" selection-first-delete "Operate" "Delete selections atomically")
    ("x" selection-first-copy "Operate" "Copy selection vector")
    ("y" selection-first-paste "Operate" "Paste selection vector")
    ("Y" selection-first-paste-after "Operate" "Paste vector after selections")
    ("M-y" selection-first-paste-before "Operate" "Paste vector before selections")
    ("r" selection-first-replace "Operate" "Replace selections with fixed text")
    ("R" selection-first-replace-characters "Operate" "Replace every selected character")
    ("~" selection-first-swap-case "Operate" "Swap case in selections")
    ("M-i" selection-first-insert-line-beginning "Operate" "Insert at containing line beginnings")
    ("M-a" selection-first-insert-line-end "Operate" "Insert at containing line ends")
    ("O" selection-first-open-line-above "Operate" "Open line above")
    ("o" selection-first-open-line-below "Operate" "Open line below")
    ("_" selection-first-trim-whitespace "Operate" "Trim selected whitespace")
    ("J" selection-first-join-lines "Operate" "Join selected lines")
    (">" selection-first-indent-lines "Operate" "Indent containing lines")
    ("<" selection-first-unindent-lines "Operate" "Unindent containing lines")
    ("M-p" selection-first-yank-delete "Operate" "Copy vector and delete")
    ("U" selection-first-uppercase "Operate" "Uppercase selections")
    ("M-l" selection-first-lowercase "Operate" "Lowercase selections")
    ("M-c" selection-first-capitalize "Operate" "Capitalize selections")
    ("u" selection-first-undo "History" "Undo one whole-buffer text unit")
    ("M-u" selection-first-redo "History" "Redo one whole-buffer text unit")
    ("q" selection-first-collapse "Exit" "Collapse to primary selection")
    ("<escape>" selection-first-collapse "Exit" "Collapse to primary selection")
    ("C-g" selection-first-collapse "Exit" "Collapse to primary selection")
    (":" selection-first-native-key-once "Native" "Native key sequence once")
    ("M-x" selection-first-native-once "Native" "Native command by name once")
    ("?" selection-first-describe-bindings "Help" "Show selection-first bindings")
    ("M-o" selection-first-repeat-object "Object" "Repeat last successful object selection"))
   selection-first--object-grammar)
  "Canonical normal-state grammar: key, command, category, and description.")

(defvar selection-first--normal-commands nil
  "Commands owned by the selection-first normal grammar.")

(defvar selection-first-normal-map nil
  "Stable DVP-oriented selection-first normal map.")

(defvar selection-first-gather-map nil
  "Selection discovery and refinement prefix map.")

(defvar selection-first--emulation-alist nil
  "Emulation map alist for selection-first normal state.")

(defvar selection-first-batch-insert-map nil
  "Keymap for literal, integration-free plural insertion intents.")

(defvar selection-first--batch-emulation-alist nil
  "Emulation map alist for selection-first batch-insert state.")

(defun selection-first-batch-reject-key ()
  "Reject an unsupported key sequence at the closed batch-insert boundary."
  (interactive)
  (user-error "Unsupported batch-insert key: %s"
              (key-description (this-command-keys-vector))))

(defun selection-first--batch-command-p (command)
  "Return non-nil when COMMAND is supported by batch-insert."
  (memq command '(selection-first-batch-self-insert
                  selection-first-batch-newline
                  selection-first-batch-delete-backward
                  selection-first-batch-delete-forward
                  selection-first-abort-batch-insert
                  selection-first-exit-batch-insert)))

(defun selection-first--numeric-prefix-command-p (command)
  "Return non-nil when COMMAND only accumulates a numeric prefix.
These commands are frontend-owned intermediate routing states.  The eventual
target command still crosses the normal owned/native boundary."
  (memq command '(digit-argument
                  negative-argument
                  universal-argument
                  universal-argument-more)))

(defun selection-first--normal-command-p (command)
  "Return non-nil when COMMAND resolves to frontend-owned normal behavior."
  (or (selection-first--numeric-prefix-command-p command)
      (memq command selection-first--normal-commands)
      (and (symbolp command)
           (condition-case nil
               (let ((resolved (indirect-function command)))
                 (cl-some
                  (lambda (owned)
                    (eq resolved (indirect-function owned)))
                  selection-first--normal-commands))
             (error nil)))))

(defun selection-first--around-command-execute (original command &rest arguments)
  "Call ORIGINAL for COMMAND through the appropriate selection boundary.
ARGUMENTS are the remaining arguments to `command-execute'.  Frontend grammar
commands retain their own atomic boundaries.  Disabled native commands reach
Emacs unchanged.  Other native commands collapse plural state before execution,
or invalidate singleton history afterward if they changed source text."
  (cond
   ((and selection-first-mode (eq selection-first--state 'batch-insert)
         (commandp command)
         (not (selection-first--batch-command-p command)))
    (selection-first-batch-reject-key))
   ((or (not selection-first-mode)
        (not (eq selection-first--state 'normal))
        (not (commandp command))
        (selection-first--normal-command-p command)
        (and (symbolp command) (get command 'disabled)))
    (apply original command arguments))
   ((selection-first--own-session-p)
    (selection-first--prepare-native-handoff)
    (apply original command arguments))
   (t
    (let ((source (current-buffer))
          (tick (buffer-chars-modified-tick)))
      (unwind-protect
          (apply original command arguments)
        (when (buffer-live-p source)
          (with-current-buffer source
            (when (/= tick (buffer-chars-modified-tick))
              (selection-first--clear-selection-history)))))))))

(defun selection-first--make-normal-map ()
  "Build the normal map from `selection-first--grammar'."
  (let ((map (make-sparse-keymap))
        (prefixes (make-hash-table :test #'equal)))
    (dolist (entry selection-first--grammar)
      (let* ((key (car entry))
             (command (cadr entry))
             (parts (split-string key " ")))
        (if (= 1 (length parts))
            (define-key map (kbd key) command)
          (let* ((prefix (car parts))
                 (suffix (mapconcat #'identity (cdr parts) " "))
                 (prefix-map (or (gethash prefix prefixes)
                                 (let ((new-map (make-sparse-keymap)))
                                   (puthash prefix new-map prefixes)
                                   (define-key map (kbd prefix) new-map)
                                   new-map))))
            (define-key prefix-map (kbd suffix) command)))))
    (define-key map [remap self-insert-command]
                #'selection-first-undefined-key)
    map))

(defun selection-first--initialize-grammar-state ()
  "Rebuild every runtime artifact derived from the canonical grammar."
  (setq selection-first--normal-commands
        (delete-dups
         (append (mapcar #'cadr selection-first--grammar)
                 '(selection-first-undefined-key)))
        selection-first-normal-map (selection-first--make-normal-map)
        selection-first-gather-map
        (lookup-key selection-first-normal-map (kbd "SPC"))
        selection-first--emulation-alist
        `((selection-first--normal-active . ,selection-first-normal-map))
        selection-first-batch-insert-map
        (let ((map (make-sparse-keymap)))
          (define-key map [remap self-insert-command]
                      #'selection-first-batch-self-insert)
          (define-key map (kbd "RET") #'selection-first-batch-newline)
          (define-key map (kbd "C-m") #'selection-first-batch-newline)
          (define-key map (kbd "DEL") #'selection-first-batch-delete-backward)
          (define-key map (kbd "<backspace>") #'selection-first-batch-delete-backward)
          (define-key map (kbd "C-d") #'selection-first-batch-delete-forward)
          (define-key map (kbd "<delete>") #'selection-first-batch-delete-forward)
          (define-key map (kbd "<escape>") #'selection-first-exit-batch-insert)
          (define-key map (kbd "C-g") #'selection-first-abort-batch-insert)
          map)
        selection-first--batch-emulation-alist
        `((selection-first--batch-insert-active .
           ,selection-first-batch-insert-map))))

(selection-first--initialize-grammar-state)

(defun selection-first--print-help ()
  "Print the canonical grammar to `standard-output'."
  (princ "Selection-first normal bindings\n\n")
  (dolist (entry selection-first--grammar)
    (pcase-let ((`(,key ,_command ,category ,description) entry))
      (princ (format "%-10s %-11s %s\n" key category description)))))

(defun selection-first-describe-bindings ()
  "Display the canonical selection-first normal grammar."
  (interactive)
  (with-help-window "*Selection First Help*"
    (selection-first--print-help)))

(defun selection-first--primary-ordinal-and-count ()
  "Return the ordered one-based primary ordinal and selection count, or nil."
  (when (selection-first--own-session-p)
    (condition-case nil
        (let* ((snapshot (selection-batch-current-snapshot))
               (selections (selection-batch-snapshot-selections snapshot))
               (primary-id (selection-batch-snapshot-primary-id snapshot))
               (index (cl-position primary-id selections
                                   :key #'selection-batch-snapshot-selection-id
                                   :test #'equal)))
          (when index (cons (1+ index) (length selections))))
      (error nil))))

(defun selection-first--lighter ()
  "Return a mode-line indicator for current frontend state and cardinality."
  (pcase selection-first--state
    ('insert " Sel I")
    ('batch-insert
     (if-let* ((ordinal-and-count (selection-first--primary-ordinal-and-count)))
         (format " Sel BI:%d/%d" (car ordinal-and-count) (cdr ordinal-and-count))
       (format " Sel BI:%d" (selection-batch-count))))
    ('passthrough " Sel Native")
    ('normal
     (if-let* ((ordinal-and-count (selection-first--primary-ordinal-and-count)))
         (format " Sel N:%d/%d" (car ordinal-and-count) (cdr ordinal-and-count))
       " Sel N:1"))
    (_ " Sel")))

(defvar-keymap selection-first-mode-map
  :doc "Keys active outside selection-first normal state."
  "<escape>" #'selection-first-exit-insert
  "C-g" #'selection-first-abort-insert)

(unless (memq 'selection-first--emulation-alist emulation-mode-map-alists)
  (add-to-list 'emulation-mode-map-alists 'selection-first--emulation-alist))
(unless (memq 'selection-first--batch-emulation-alist emulation-mode-map-alists)
  (add-to-list 'emulation-mode-map-alists
               'selection-first--batch-emulation-alist))

(unless (advice-member-p #'selection-first--around-command-execute
                         #'command-execute)
  (advice-add 'command-execute :around
              #'selection-first--around-command-execute))

(defun selection-first--buffer-lifecycle-exit ()
  "Fail closed when the current buffer is killed or changes major mode."
  (selection-first--fail-closed-typing-exit nil t))

(define-minor-mode selection-first-mode
  "Toggle the Meow-independent selection-first frontend."
  :init-value nil
  :lighter (:eval (selection-first--lighter))
  :keymap selection-first-mode-map
  (setq selection-first--vertical-run nil
        selection-first--last-find-recipe nil)
  (selection-first--clear-selection-history)
    (if selection-first-mode
      (progn
        (when (or buffer-read-only (derived-mode-p 'special-mode))
          (setq selection-first-mode nil)
          (user-error "Selection-first mode is unavailable in this buffer"))
        (add-hook 'kill-buffer-hook #'selection-first--buffer-lifecycle-exit nil t)
        (add-hook 'change-major-mode-hook
                  #'selection-first--buffer-lifecycle-exit nil t)
        (selection-first--set-state 'normal))
    (unwind-protect
        (selection-first--fail-closed-typing-exit nil t)
      (remove-hook 'kill-buffer-hook #'selection-first--buffer-lifecycle-exit t)
      (remove-hook 'change-major-mode-hook
                   #'selection-first--buffer-lifecycle-exit t))))

(defun selection-first--turn-on ()
  "Enable `selection-first-mode' in an eligible buffer."
  (when (selection-first--eligible-buffer-p)
    (selection-first-mode 1)))

(define-globalized-minor-mode selection-first-global-mode
  selection-first-mode selection-first--turn-on
  :group 'selection-first)

(defun selection-first-unload-function ()
  "Fail closed every frontend and remove global state before unloading.
All buffer and global teardown is attempted.  The first `error' or `quit' is
re-signalled after cleanup finishes."
  (let ((buffers (buffer-list))
        first-error)
    (cl-labels ((attempt (function)
                  (condition-case err
                      (funcall function)
                    ((error quit)
                     (unless first-error (setq first-error err))))))
      (when selection-first-global-mode
        (attempt (lambda () (selection-first-global-mode -1))))
      ;; The globalized mode can stop at the first signalling buffer.  Sweep
      ;; the original buffer set explicitly, including manually enabled modes.
      (dolist (buffer buffers)
        (when (buffer-live-p buffer)
          (with-current-buffer buffer
            (when (or selection-first-mode
                      selection-first--typing-episode
                      selection-first--state
                      (memq #'selection-first--buffer-lifecycle-exit
                            kill-buffer-hook)
                      (memq #'selection-first--buffer-lifecycle-exit
                            change-major-mode-hook))
              (attempt (lambda () (selection-first-mode -1)))))))
      (attempt
       (lambda ()
         (remove-hook 'after-change-major-mode-hook
                      #'selection-first-global-mode-enable-in-buffer)))
      (attempt
       (lambda ()
         (when (advice-member-p #'selection-first--around-command-execute
                                #'command-execute)
           (advice-remove 'command-execute
                          #'selection-first--around-command-execute))))
      (attempt
       (lambda ()
         (setq emulation-mode-map-alists
               (delq 'selection-first--emulation-alist
                     (delq 'selection-first--batch-emulation-alist
                           emulation-mode-map-alists))))))
    (when first-error (signal (car first-error) (cdr first-error)))
    nil))

(provide 'selection-first)
;;; selection-first.el ends here
