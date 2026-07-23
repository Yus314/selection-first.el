;;; selection-first-command-golf-corpus.el --- Command-golf contract -*- lexical-binding: t; -*-

(require 'cl-lib)

(defconst selection-first-command-golf-schema "selection-first-command-golf-v1")
(defconst selection-first-command-golf-kakoune-revision
  "018d402301696834f4ff8443b3cd3df70c13a137")
(defconst selection-first-command-golf-observable-fields
  '(buffer selections selected-texts direction primary mode registers undo))
(defconst selection-first-command-golf-projections '(directed-cursor-locations))

(defun selection-first-command-golf--lower-bound (basis)
  `(:status lower-bound :basis ,basis
    :comparator-revision ,selection-first-command-golf-kakoune-revision))

;; These are product requirements, not executable or reviewed corpus records.
;; Deliberately do not attach fixtures, events, expected values, counts, or
;; minimality evidence until a task-specific contract has actually been written.
(defconst selection-first-command-golf--required-inventory
  '((A
     previous-character next-character move-horizontal extend-horizontal move-vertical extend-vertical
     previous-word next-word beginning-of-line end-of-line whole-line-excluding-newline
     whole-line-including-newline whole-buffer find-character-forward till-character-forward
     find-character-backward till-character-backward reverse-direction collapse-directed-cursors)
    (B
     next-equal-occurrence previous-equal-occurrence all-equal-occurrences regexp-accessible-buffer
     regexp-inside-selections split-multiline-lines split-by-regexp keep-regexp drop-regexp
     merge-overlapping merge-contiguous keep-primary drop-primary rotate-primary)
    (C
     non-yanking-delete yank-and-delete singleton-change plural-change fixed-insert-before
     interactive-insert-before interactive-insert-after line-begin-insert line-end-insert open-line
     vector-copy broadcast-paste pairwise-paste replace-character replace-fixed-string uppercase
     lowercase swap-case join-lines indent unindent trim-whitespace text-undo text-redo selection-undo
     selection-redo repeat-delete repeat-fixed-replacement repeat-insert repeat-append repeat-change)
    (D
     inner-word whole-word inner-WORD whole-WORD inner-quotes whole-quotes parentheses brackets braces
     angle-brackets number-object argument-object paragraph-object indentation-block nested-object object-repeat)))

(defun selection-first-command-golf--provisional-case (id tier)
  `(:id ,(symbol-name id) :tier ,tier :status provisional
    :contract ,(format "Required %s editing task; fixture, variants, oracle, and shortest sequence remain to be specified and reviewed" id)
    :reason "Not yet a task-specific executable specification; release-blocking inventory item"
    :selection-first (:status provisional :reason "Candidate sequence and oracle are not specified")
    :kakoune (:status provisional :reason "Pinned comparator sequence and oracle are not reviewed")))

(defun selection-first-command-golf--strict-case
    (id fixture initial expected sf-events kak-events kak-initial kak-expected-desc
        &optional observables)
  `(:id ,id :tier A :status specified :fixture ,fixture
    :initial ,(if (plist-member initial :registers) initial
                (plist-put (copy-tree initial) :registers '(:typed-vector nil)))
    :expected ,expected
    :observables ,(or observables
                      '((buffer strict) (selections strict) (selected-texts strict)
                        (direction strict) (primary strict)
                        (mode ignored :reason "Kakoune frontend mode is not reliably extracted")
                        (registers strict) (undo strict)))
    :selection-first (:events ,sf-events :provenance executable
                      :minimality ,(selection-first-command-golf--lower-bound
                                    "At least one normal command event is required; this sequence attains one"))
    :kakoune (:events ,kak-events :provenance executable
              :initial-selection ,kak-initial :expected-selection-desc ,kak-expected-desc
              :minimality ,(selection-first-command-golf--lower-bound
                            "At least one normal command event is required; this sequence attains one"))))

(defconst selection-first-command-golf-corpus
  (let* ((mode-ignored '((buffer strict) (selections strict) (selected-texts strict)
                         (direction ignored :reason "Kakoune one-character selections do not encode direction")
                         (primary strict)
                         (mode ignored :reason "Kakoune frontend mode is not reliably extracted")
                         (registers strict) (undo strict)))
         (common-expected '(:buffer "abc\n" :selections ((2 3)) :selected-texts ("b")
                            :direction (forward) :primary-index 0 :mode normal
                            :registers (:typed-vector nil) :undo-restores-initial t))
         (specified
          (list
           (selection-first-command-golf--strict-case
            "next-character" "abc\n" '(:ranges ((source 1 2)) :primary source :mode normal)
            common-expected '("n") '("l") "1.1,1.1" "1.2,1.2" mode-ignored)
           (selection-first-command-golf--strict-case
            "previous-character" "abc\n" '(:ranges ((source 2 3)) :primary source :mode normal)
            '(:buffer "abc\n" :selections ((1 2)) :selected-texts ("a")
              :direction (backward) :primary-index 0 :mode normal
              :registers (:typed-vector nil) :undo-restores-initial t)
            '("d") '("h") "1.2,1.2" "1.1,1.1" mode-ignored)
           (selection-first-command-golf--strict-case
            "reverse-direction" "abc\n" '(:ranges ((source 1 3)) :primary source :mode normal)
            '(:buffer "abc\n" :selections ((1 3)) :selected-texts ("ab")
              :direction (backward) :primary-index 0 :mode normal
              :registers (:typed-vector nil) :undo-restores-initial t)
            '(";") '("<a-;>") "1.1,1.2" "1.2,1.1")
           (selection-first-command-golf--strict-case
            "non-yanking-delete" "abc\n" '(:ranges ((source 2 3)) :primary source :mode normal)
            '(:buffer "ac\n" :selections ((2 2)) :selected-texts ("")
              :direction (forward) :primary-index 0 :mode normal
              :registers (:typed-vector nil) :undo-restores-initial t)
            '("p") '("<a-d>") "1.2,1.2" "1.2,1.2"
            '((buffer strict)
              (selections ignored :reason "Kakoune retains an inclusive character while selection-first uses an empty caret")
              (selected-texts ignored :reason "Representation differs after deletion")
              (direction ignored :reason "Empty-caret direction is not cross-editor state")
              (primary ignored :reason "Singleton primary is tautological")
              (mode ignored :reason "Kakoune frontend mode is not reliably extracted")
              (registers strict) (undo strict)))))
         (seen (mapcar (lambda (case) (intern (plist-get case :id))) specified)))
    (append specified
            (cl-loop for (tier . ids) in selection-first-command-golf--required-inventory
                     append (cl-loop for id in ids unless (memq id seen)
                                     collect (selection-first-command-golf--provisional-case id tier)))))
  "Four executable specifications plus the visible release-blocking required inventory.")

(provide 'selection-first-command-golf-corpus)
;;; selection-first-command-golf-corpus.el ends here
