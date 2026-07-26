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
     find-character-backward till-character-backward repeat-find reverse-direction collapse-directed-cursors
     counted-next-character-10 counted-find-forward-2)
    (B
     next-equal-occurrence previous-equal-occurrence all-equal-occurrences regexp-accessible-buffer
     regexp-inside-selections split-multiline-lines split-by-regexp keep-regexp drop-regexp
     merge-overlapping merge-contiguous keep-primary drop-primary rotate-primary
     duplicate-following-lines duplicate-preceding-lines)
    (C
     non-yanking-delete yank-and-delete singleton-change plural-change fixed-insert-before
     interactive-insert-before interactive-insert-after line-begin-insert line-end-insert open-line
     vector-copy broadcast-paste pairwise-paste replace-character replace-fixed-string uppercase
     lowercase capitalize swap-case join-lines indent unindent trim-whitespace text-undo text-redo selection-undo
     selection-redo repeat-delete repeat-fixed-replacement repeat-insert repeat-append repeat-change)
    (D
     inner-word whole-word inner-WORD whole-WORD inner-quotes whole-quotes
     inner-grave-quotes whole-grave-quotes parentheses brackets braces
     angle-brackets number-object argument-object paragraph-object indentation-block nested-object object-repeat)))

(defun selection-first-command-golf--provisional-case (id tier)
  (let ((reason
         (pcase id
           ('capitalize "Pinned Kakoune exposes lower, upper, and swap case but no direct reviewed capitalize command; no comparator sequence is approved")
           ('duplicate-selections "Exact duplicate ranges are forbidden by the selection-first SelectionSet invariant, so this inventory item needs a reviewed semantic projection before it can be executable")
           ('merge-overlapping "Kakoune normalizes non-identical overlapping selections during fixture installation, while its duplicate command creates exact duplicates forbidden by selection-first invariants; no equivalent executable initial state is proved")
           ('interactive-insert-before "Real plural mixed-direction probes produce identical bytes and one-step undo, but selection-first exits typing at empty boundary carets while pinned Kakoune retains the original non-empty selections with backward direction")
           ('interactive-insert-after "Real plural mixed-direction probes produce identical bytes and one-step undo, but selection-first exits typing at empty boundary carets while pinned Kakoune retains ranges spanning the original selections and inserted text")
           ('pairwise-paste "A real three-value mixed-direction probe shows selection-first y and pinned Kakoune R strictly matching final bytes, replacement ranges, texts, directions, non-first primary, and ordered register values, but one text undo does not restore the initial target SelectionSet: selection-first collapses to one caret, while Kakoune loses backward direction and changes main selection, and also merges adjacent targets in the adjacent fixture")
           ('replace-fixed-string "For a--WXYZ--z\\n with forward a and backward WXYZ selected, selection-first r X Y RET and pinned non-yanking Kakoune <a-c> X Y <esc> both produce XY--XY--z\\n with stable primary, empty register, and one-step undo, but selection-first selects the two XY replacements as forward/backward while Kakoune reports singleton following-character selections 1.3,1.3 1.7,1.7; strict selection/text/direction parity therefore fails")
           ('repeat-change "Pinned Kakoune c X <esc> l . produces buffer XbX and selection 1.4,1.4 from ab\\n, while selection-first changes both targets to produce XX\\n; typed-change parity is therefore not established")
           ('object-repeat "Pinned Kakoune documents <a-.> for object/find repeat, but its dummy-UI execute-keys transport times out for both an object selection and the documented fl<a-.> find sequence; no executable oracle is available through the pinned runner")
           (_ "Not yet a task-specific executable specification; release-blocking inventory item"))))
    `(:id ,(symbol-name id) :tier ,tier :status provisional
      :contract ,(format "Required %s editing task; fixture, variants, oracle, and shortest sequence remain to be specified and reviewed" id)
      :reason ,reason
      :selection-first (:status provisional :reason "Candidate sequence and oracle are not specified")
      :kakoune (:status provisional :reason ,reason))))

(defun selection-first-command-golf--task6-case
    (id tier contract fixture initial expected sf-events sf-basis
        kak-events kak-initial kak-expected-desc kak-basis &optional observables)
  `(:id ,id :tier ,tier :status specified :contract ,contract :fixture ,fixture
    :initial ,(if (plist-member initial :registers) initial
                (plist-put (copy-tree initial) :registers '(:typed-vector nil)))
    :expected ,expected
    :observables ,(or observables
                      '((buffer strict) (selections strict) (selected-texts strict)
                        (direction strict) (primary strict)
                        (mode ignored :reason "Kakoune frontend mode is not reliably extracted")
                        (registers strict) (undo strict)))
    :selection-first (:events ,sf-events :provenance executable
                      :minimality ,(selection-first-command-golf--lower-bound sf-basis))
    :kakoune (:events ,kak-events :provenance executable
              :initial-selection ,kak-initial :expected-selection-desc ,kak-expected-desc
              :minimality ,(selection-first-command-golf--lower-bound kak-basis))))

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

(defun selection-first-command-golf--task15-object-case
    (id fixture expected-selection expected-text sf-events kak-events
        kak-expected-desc &optional contract)
  "Build one exact, selection-only Tier D object case."
  (selection-first-command-golf--task6-case
   id 'D (or contract (format "Select the exact %s text object" id)) fixture
   '(:ranges ((source 2 2)) :primary source :mode normal)
   `(:buffer ,fixture :selections (,expected-selection)
     :selected-texts (,expected-text) :direction (forward)
     :primary-index 0 :mode normal :registers (:typed-vector nil)
     :undo-restores-initial t)
   sf-events
   "One object prefix and one object suffix are necessary and attained"
   kak-events "1.2,1.2" kak-expected-desc
   "Pinned Kakoune's direct object mode requires and attains one prefix plus one suffix"))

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
           (selection-first-command-golf--task15-object-case
            "inner-word" "foo\n" '(1 4) "foo" '("z" "w") '("<a-i>" "w") "1.1,1.3")
           (selection-first-command-golf--task15-object-case
            "whole-word" "foo\n" '(1 4) "foo" '("Z" "w") '("<a-a>" "w") "1.1,1.3"
            "Select the whole word; without adjacent horizontal whitespace, both exact implementations select foo")
           (selection-first-command-golf--task15-object-case
            "inner-WORD" "a+b\n" '(1 4) "a+b" '("z" "W") '("<a-i>" "<a-w>") "1.1,1.3")
           (selection-first-command-golf--task15-object-case
            "whole-WORD" "a+b\n" '(1 4) "a+b" '("Z" "W") '("<a-a>" "<a-w>") "1.1,1.3"
            "Select the whole WORD; without adjacent horizontal whitespace, both exact implementations select a+b")
           (selection-first-command-golf--task15-object-case
            "inner-quotes" "\"x\"\n" '(2 3) "x" '("z" "\"") '("<a-i>" "\"") "1.2,1.2")
           (selection-first-command-golf--task15-object-case
            "whole-quotes" "\"x\"\n" '(1 4) "\"x\"" '("Z" "\"") '("<a-a>" "\"") "1.1,1.3")
           (selection-first-command-golf--task15-object-case
            "inner-grave-quotes" "`x`\n" '(2 3) "x" '("z" "`") '("<a-i>" "`") "1.2,1.2")
           (selection-first-command-golf--task15-object-case
            "whole-grave-quotes" "`x`\n" '(1 4) "`x`" '("Z" "`") '("<a-a>" "`") "1.1,1.3")
           (selection-first-command-golf--task15-object-case
            "parentheses" "(x)\n" '(1 4) "(x)" '("Z" "(") '("<a-a>" "(") "1.1,1.3")
           (selection-first-command-golf--task15-object-case
            "brackets" "[x]\n" '(1 4) "[x]" '("Z" "[") '("<a-a>" "[") "1.1,1.3")
           (selection-first-command-golf--task15-object-case
            "braces" "{x}\n" '(1 4) "{x}" '("Z" "{") '("<a-a>" "{") "1.1,1.3")
           (selection-first-command-golf--task15-object-case
            "angle-brackets" "<x>\n" '(1 4) "<x>" '("Z" "<") '("<a-a>" "<") "1.1,1.3")
           (selection-first-command-golf--strict-case
            "next-character" "abc\n" '(:ranges ((source 1 2)) :primary source :mode normal)
            common-expected '("n") '("l") "1.1,1.1" "1.2,1.2" mode-ignored)
           (selection-first-command-golf--strict-case
            "previous-character" "abc\n" '(:ranges ((source 2 3)) :primary source :mode normal)
            '(:buffer "abc\n" :selections ((1 2)) :selected-texts ("a")
              :direction (backward) :primary-index 0 :mode normal
              :registers (:typed-vector nil) :undo-restores-initial t)
            '("d") '("h") "1.2,1.2" "1.1,1.1" mode-ignored)
           (selection-first-command-golf--task6-case
            "move-horizontal" 'A
            "Move every member of a plural forward-directed selection set to its next character"
            "abcdefghij\n"
            '(:ranges ((a 1 3) (b 6 8)) :primary a :mode normal)
            '(:buffer "abcdefghij\n" :selections ((3 4) (8 9))
              :selected-texts ("c" "h") :direction (forward forward)
              :primary-index 0 :mode normal :registers (:typed-vector nil)
              :undo-restores-initial t)
            '("n")
            "At least one plural horizontal-move command event is required; n attains one"
            '("l") "1.1,1.2 1.6,1.7" "1.3,1.3 1.8,1.8"
            "Pinned Kakoune l directly moves every selection to its next character"
            mode-ignored)
           (selection-first-command-golf--task6-case
            "extend-horizontal" 'A
            "Extend every member of a plural mixed-direction selection set one character forward"
            "abcdefghij\n"
            '(:ranges ((a 1 3) (b 10 6)) :primary a :mode normal)
            '(:buffer "abcdefghij\n" :selections ((1 4) (7 10))
              :selected-texts ("abc" "ghi") :direction (forward backward)
              :primary-index 0 :mode normal :registers (:typed-vector nil)
              :undo-restores-initial t)
            '("N")
            "At least one plural horizontal-extend command event is required; N attains one"
            '("L") "1.1,1.2 1.9,1.6" "1.1,1.3 1.9,1.7"
            "Pinned Kakoune L directly extends every directed cursor one character forward")
           (selection-first-command-golf--task6-case
            "counted-next-character-10" 'A
            "Select the tenth character after the directed cursor with one positive count"
            "abcdefghijklmnop\n"
            '(:ranges ((source 1 2)) :primary source :mode normal)
            '(:buffer "abcdefghijklmnop\n" :selections ((11 12))
              :selected-texts ("k") :direction (forward) :primary-index 0
              :mode normal :registers (:typed-vector nil)
              :undo-restores-initial t)
            '("M-1" "M-0" "n")
            "Two decimal digit events and one owned motion event are necessary and attained for count ten"
            '("1" "0" "l") "1.1,1.1" "1.11,1.11"
            "Pinned Kakoune decimal count 10 plus l directly selects the tenth following character"
            mode-ignored)
           (selection-first-command-golf--task6-case
            "counted-find-forward-2" 'A
            "Select through the second x after the directed cursor"
            "a-x-x-x\n" '(:ranges ((source 1 2)) :primary source :mode normal)
            '(:buffer "a-x-x-x\n" :selections ((1 6)) :selected-texts ("a-x-x")
              :direction (forward) :primary-index 0 :mode normal
              :registers (:typed-vector nil) :undo-restores-initial t)
            '("M-2" "f" "x")
            "One count digit, one find command, and one target character are necessary and attained"
            '("2" "f" "x") "1.1,1.1" "1.1,1.5"
            "Pinned Kakoune count 2 composes with f to select through the second prompted target")
           (selection-first-command-golf--task6-case
            "find-character-forward" 'A
            "Skip the directed cursor character and select through the next x"
            "a1x2x3\n" '(:ranges ((source 1 2)) :primary source :mode normal)
            '(:buffer "a1x2x3\n" :selections ((1 4)) :selected-texts ("a1x")
              :direction (forward) :primary-index 0 :mode normal
              :registers (:typed-vector nil) :undo-restores-initial t)
            '("f" "x") "One find command plus one committed target character are necessary"
            '("f" "x") "1.1,1.1" "1.1,1.3"
            "Pinned Kakoune f prompts for one character and includes its next occurrence")
           (selection-first-command-golf--task6-case
            "till-character-forward" 'A
            "Skip the directed cursor character and select up to but excluding the next x"
            "a1x2x3\n" '(:ranges ((source 1 2)) :primary source :mode normal)
            '(:buffer "a1x2x3\n" :selections ((1 3)) :selected-texts ("a1")
              :direction (forward) :primary-index 0 :mode normal
              :registers (:typed-vector nil) :undo-restores-initial t)
            '("C-f" "x") "One till command plus one committed target character are necessary"
            '("t" "x") "1.1,1.1" "1.1,1.2"
            "Pinned Kakoune t prompts for one character and excludes its next occurrence")
           (selection-first-command-golf--task6-case
            "find-character-backward" 'A "From b, select backward through the previous x"
            "x12b\n" '(:ranges ((source 4 5)) :primary source :mode normal)
            '(:buffer "x12b\n" :selections ((1 5)) :selected-texts ("x12b")
              :direction (backward) :primary-index 0 :mode normal
              :registers (:typed-vector nil) :undo-restores-initial t)
            '("M-f" "x") "One backward find command plus one committed target character are necessary"
            '("<a-f>" "x") "1.4,1.4" "1.4,1.1"
            "Pinned Kakoune alt-f includes the previous prompted character")
           (selection-first-command-golf--task6-case
            "till-character-backward" 'A "From b, select backward excluding the previous x"
            "x12b\n" '(:ranges ((source 4 5)) :primary source :mode normal)
            '(:buffer "x12b\n" :selections ((2 5)) :selected-texts ("12b")
              :direction (backward) :primary-index 0 :mode normal
              :registers (:typed-vector nil) :undo-restores-initial t)
            '("C-M-f" "x") "One backward till command plus one committed target character are necessary"
            '("<a-t>" "x") "1.4,1.4" "1.4,1.2"
            "Pinned Kakoune alt-t excludes the previous prompted character")
           (selection-first-command-golf--task6-case
            "repeat-find" 'A "Find the next x, then repeat without another prompt"
            "a1x2x3\n" '(:ranges ((source 1 2)) :primary source :mode normal)
            '(:buffer "a1x2x3\n" :selections ((3 6)) :selected-texts ("x2x")
              :direction (forward) :primary-index 0 :mode normal
              :registers (:typed-vector nil) :undo-restores-initial t)
            '("f" "x" "M-.")
            "Without preloaded history, prompted find costs two events and repeat costs one"
            '("f" "x" "<a-.>") "1.1,1.1" "1.3,1.5"
            "Pinned Kakoune f followed by alt-period is its direct character-find repeat family")
           (selection-first-command-golf--strict-case
            "reverse-direction" "abc\n" '(:ranges ((source 1 3)) :primary source :mode normal)
            '(:buffer "abc\n" :selections ((1 3)) :selected-texts ("ab")
              :direction (backward) :primary-index 0 :mode normal
              :registers (:typed-vector nil) :undo-restores-initial t)
            '(";") '("<a-;>") "1.1,1.2" "1.2,1.1")
           (selection-first-command-golf--task6-case
            "whole-line-including-newline" 'A
            "Expand a selection inside a logical line to include that line and its newline"
            "aa\nbb\n" '(:ranges ((source 2 3)) :primary source :mode normal)
            '(:buffer "aa\nbb\n" :selections ((1 4)) :selected-texts ("aa\n")
              :direction (forward) :primary-index 0 :mode normal
              :registers (:typed-vector nil) :undo-restores-initial t)
            '("V") "One whole-line selection command is necessary and attained"
            '("x") "1.2,1.2" "1.1,1.3"
            "Pinned Kakoune x directly expands selections to full lines including end-of-lines")
           (selection-first-command-golf--task6-case
            "whole-buffer" 'A "Select the complete accessible buffer"
            "abcdef\n" '(:ranges ((source 1 2)) :primary source :mode normal)
            '(:buffer "abcdef\n" :selections ((1 8)) :selected-texts ("abcdef\n")
              :direction (forward) :primary-index 0 :mode normal
              :registers (:typed-vector nil) :undo-restores-initial t)
            '("%") "One whole-buffer selection command is necessary and attained"
            '("%") "1.1,1.1" "1.1,1.7"
            "Pinned Kakoune percent directly selects the whole buffer")
           (selection-first-command-golf--task6-case
            "merge-contiguous" 'B "Merge two adjacent selections into one range"
            "abcdef\n" '(:ranges ((a 1 3) (b 3 5)) :primary b :mode normal)
            '(:buffer "abcdef\n" :selections ((1 5)) :selected-texts ("abcd")
              :direction (forward) :primary-index 0 :mode normal
              :registers (:typed-vector nil) :undo-restores-initial t)
            '("M-m") "One explicit contiguous-merge command is necessary and attained"
            '("<a-_>") "1.1,1.2 1.3,1.4" "1.1,1.4"
            "Pinned Kakoune alt-underscore directly merges contiguous selections")
           (selection-first-command-golf--task6-case
            "duplicate-following-lines" 'B
            "Retain mixed-direction selections, duplicate each on its next valid following line, and move primary to the original primary's duplicate"
            "abcd\nABCD\nwxyz\nWXYZ\n"
            '(:ranges ((a 1 2) (b 10 8)) :primary b :mode normal)
            '(:buffer "abcd\nABCD\nwxyz\nWXYZ\n"
              :selections ((1 2) (6 7) (8 10) (13 15))
              :selected-texts ("a" "A" "CD" "yz")
              :direction (forward forward backward backward)
              :primary-index 3 :mode normal :registers (:typed-vector nil)
              :undo-restores-initial t)
            '("C")
            "One cardinality-changing following-line duplication command is necessary and attained"
            '("C") "2.4,2.3 1.1,1.1"
            "3.4,3.3 1.1,1.1 2.1,2.1 2.4,2.3"
            "Pinned Kakoune C directly duplicates selections on following valid lines")
           (selection-first-command-golf--task6-case
            "duplicate-preceding-lines" 'B
            "Retain mixed-direction selections, duplicate each on its next valid preceding line, and move primary to the original primary's duplicate"
            "abcd\nABCD\nwxyz\nWXYZ\n"
            '(:ranges ((b 15 13) (a 16 17)) :primary b :mode normal)
            '(:buffer "abcd\nABCD\nwxyz\nWXYZ\n"
              :selections ((8 10) (11 12) (13 15) (16 17))
              :selected-texts ("CD" "w" "yz" "W")
              :direction (backward forward backward forward)
              :primary-index 0 :mode normal :registers (:typed-vector nil)
              :undo-restores-initial t)
            '("M-C")
            "One cardinality-changing preceding-line duplication command is necessary and attained"
            '("<a-C>") "3.4,3.3 4.1,4.1"
            "2.4,2.3 3.1,3.1 3.4,3.3 4.1,4.1"
            "Pinned Kakoune alt-C directly duplicates selections on preceding valid lines")
           (selection-first-command-golf--task6-case
            "keep-primary" 'B "Keep only the primary from two selections"
            "abcdef\n" '(:ranges ((a 1 3) (b 4 6)) :primary a :mode normal)
            '(:buffer "abcdef\n" :selections ((1 3)) :selected-texts ("ab")
              :direction (forward) :primary-index 0 :mode normal
              :registers (:typed-vector nil) :undo-restores-initial t)
            '(",") "One primary-filter command is necessary and attained"
            '(",") "1.1,1.2 1.4,1.5" "1.1,1.2"
            "Pinned Kakoune comma directly clears selections except the main one")
           (selection-first-command-golf--task6-case
            "drop-primary" 'B "Drop the primary and retain its next logical successor"
            "abcdef\n" '(:ranges ((a 1 3) (b 4 6)) :primary a :mode normal)
            '(:buffer "abcdef\n" :selections ((4 6)) :selected-texts ("de")
              :direction (forward) :primary-index 0 :mode normal
              :registers (:typed-vector nil) :undo-restores-initial t)
            '("M-,") "One primary-filter command is necessary and attained"
            '("<a-,>") "1.1,1.2 1.4,1.5" "1.4,1.5"
            "Pinned Kakoune alt-comma directly clears the main selection")
           (selection-first-command-golf--task6-case
            "rotate-primary" 'B
            "Make the next spatially ordered selection primary without changing text or any directed selection, wrapping after the last"
            "AL--BETA--ccc--DELTA!\n"
            '(:ranges ((a 1 3) (b 9 5) (c 11 14)) :primary b :mode normal)
            '(:buffer "AL--BETA--ccc--DELTA!\n"
              :selections ((1 3) (5 9) (11 14))
              :selected-texts ("AL" "BETA" "ccc")
              :direction (forward backward forward) :primary-index 2
              :mode normal :registers (:typed-vector nil)
              :text-undo-entry-absent t)
            '("]")
            "At least one primary-rotation command event is required; ] directly attains one"
            '(")") "1.8,1.5 1.1,1.2 1.11,1.13"
            "1.11,1.13 1.1,1.2 1.8,1.5"
            "Pinned Kakoune ) directly rotates the main selection forward and attains one event"
            '((buffer strict) (selections strict) (selected-texts strict)
              (direction strict) (primary strict)
              (mode ignored :reason "Kakoune frontend mode is not reliably extracted")
              (registers strict)
              (undo strict :policy text-undo-entry-absent)))
           (selection-first-command-golf--task6-case
            "regexp-accessible-buffer" 'B
            "Replace an arbitrary current selection with every `foo` regexp match in accessible text"
            "foo xx foo\n" '(:ranges ((source 1 4)) :primary source :mode normal)
            '(:buffer "foo xx foo\n" :selections ((1 4) (8 11))
              :selected-texts ("foo" "foo") :direction (forward forward)
              :primary-index 0 :mode normal :registers (:typed-vector nil)
              :undo-restores-initial t)
            '("g" "f" "o" "o" "RET")
            "One gather command, three regexp payload events, and confirmation are necessary and attained"
            '("<percent>" "s" "f" "o" "o" "<ret>") "1.1,1.3"
            "1.8,1.10 1.1,1.3"
            "An arbitrary initial selection requires whole-buffer selection plus regexp select, three payload events, and confirmation"
            '((buffer strict) (selections strict) (selected-texts strict)
              (direction strict)
              (primary ignored :reason "Pinned Kakoune makes the last match main while the provider makes the first match primary")
              (mode ignored :reason "Kakoune frontend mode is not reliably extracted")
              (registers strict) (undo strict)))
           (selection-first-command-golf--task6-case
            "regexp-inside-selections" 'B
            "Replace each current selection independently with its `aa` regexp matches"
            "aa,bb,aa\n" '(:ranges ((source 1 9)) :primary source :mode normal)
            '(:buffer "aa,bb,aa\n" :selections ((1 3) (7 9))
              :selected-texts ("aa" "aa") :direction (forward forward)
              :primary-index 0 :mode normal :registers (:typed-vector nil)
              :undo-restores-initial t)
            '("M-s" "a" "a" "RET")
            "One regexp-select event, two payload events, and confirmation are necessary and attained"
            '("s" "a" "a" "<ret>") "1.1,1.8" "1.7,1.8 1.1,1.2"
            "Pinned Kakoune s is the direct per-selection regexp-match family"
            '((buffer strict) (selections strict) (selected-texts strict)
              (direction strict)
              (primary ignored :reason "Pinned Kakoune makes the final match main while selection-first explicitly inherits the source ID into the first match")
              (mode ignored :reason "Kakoune frontend mode is not reliably extracted")
              (registers strict) (undo strict)))
           (selection-first-command-golf--task6-case
            "split-by-regexp" 'B
            "Split one current selection around comma regexp matches"
            "aa,bb,aa\n" '(:ranges ((source 1 9)) :primary source :mode normal)
            '(:buffer "aa,bb,aa\n" :selections ((1 3) (4 6) (7 9))
              :selected-texts ("aa" "bb" "aa") :direction (forward forward forward)
              :primary-index 0 :mode normal :registers (:typed-vector nil)
              :undo-restores-initial t)
            '("M-S" "," "RET")
            "One regexp-split event, one payload event, and confirmation are necessary and attained"
            '("S" "," "<ret>") "1.1,1.8" "1.7,1.8 1.1,1.2 1.4,1.5"
            "Pinned Kakoune S is the direct per-selection regexp-split family"
            '((buffer strict) (selections strict) (selected-texts strict)
              (direction strict)
              (primary ignored :reason "Pinned Kakoune makes the final piece main while selection-first explicitly inherits the source ID into the first piece")
              (mode ignored :reason "Kakoune frontend mode is not reliably extracted")
              (registers strict) (undo strict)))
           (selection-first-command-golf--task6-case
            "keep-regexp" 'B "Keep only current selections whose complete text is `aa`"
            "aa,bb,aa\n" '(:ranges ((a 1 3) (b 4 6) (c 7 9)) :primary a :mode normal)
            '(:buffer "aa,bb,aa\n" :selections ((1 3) (7 9))
              :selected-texts ("aa" "aa") :direction (forward forward)
              :primary-index 0 :mode normal :registers (:typed-vector nil)
              :undo-restores-initial t)
            '("M-k" "a" "a" "RET")
            "One keep event, two payload events, and confirmation are necessary and attained"
            '("<a-k>" "a" "a" "<ret>")
            "1.1,1.2 1.4,1.5 1.7,1.8" "1.7,1.8 1.1,1.2"
            "Pinned Kakoune alt-k is the direct regexp keep family"
            '((buffer strict) (selections strict) (selected-texts strict)
              (direction strict)
              (primary ignored :reason "Pinned Kakoune fixture import makes the final selection main while selection-first preserves the declared first primary")
              (mode ignored :reason "Kakoune frontend mode is not reliably extracted")
              (registers strict) (undo strict)))
           (selection-first-command-golf--task6-case
            "drop-regexp" 'B "Drop current selections whose complete text is `bb`"
            "aa,bb,aa\n" '(:ranges ((a 1 3) (b 4 6) (c 7 9)) :primary a :mode normal)
            '(:buffer "aa,bb,aa\n" :selections ((1 3) (7 9))
              :selected-texts ("aa" "aa") :direction (forward forward)
              :primary-index 0 :mode normal :registers (:typed-vector nil)
              :undo-restores-initial t)
            '("M-K" "b" "b" "RET")
            "One drop event, two payload events, and confirmation are necessary and attained"
            '("<a-K>" "b" "b" "<ret>")
            "1.1,1.2 1.4,1.5 1.7,1.8" "1.7,1.8 1.1,1.2"
            "Pinned Kakoune alt-K is the direct regexp drop family"
            '((buffer strict) (selections strict) (selected-texts strict)
              (direction strict)
              (primary ignored :reason "Pinned Kakoune fixture import makes the final selection main while selection-first preserves the declared first primary")
              (mode ignored :reason "Kakoune frontend mode is not reliably extracted")
              (registers strict) (undo strict)))
           (selection-first-command-golf--task6-case
            "split-multiline-lines" 'B
            "Split one multiline selection into non-newline logical-line content selections"
            "aa\nbb\ncc\n" '(:ranges ((source 1 9)) :primary source :mode normal)
            '(:buffer "aa\nbb\ncc\n" :selections ((1 3) (4 6) (7 9))
              :selected-texts ("aa" "bb" "cc") :direction (forward forward forward)
              :primary-index 0 :mode normal :registers (:typed-vector nil)
              :undo-restores-initial t)
            '("l") "One cardinality-changing selection command is necessary and attained"
            '("<a-s>" "_") "1.1,3.2" "3.1,3.2 1.1,1.2 2.1,2.2"
            "The direct line split retains newline characters; one additional whitespace trim is necessary for line-content semantics"
            '((buffer strict) (selections strict) (selected-texts strict)
              (direction strict)
              (primary ignored :reason "Pinned Kakoune makes the final generated line main while the transform retains the first piece as primary")
              (mode ignored :reason "Kakoune frontend mode is not reliably extracted")
              (registers strict) (undo strict)))
           (selection-first-command-golf--task6-case
            "uppercase" 'C "Uppercase two complete mixed-case selections atomically"
            "MiXeD CaSe\n" '(:ranges ((first 1 6) (second 7 11)) :primary first :mode normal)
            '(:buffer "MIXED CASE\n" :selections ((1 6) (7 11)) :selected-texts ("MIXED" "CASE")
              :direction (forward forward) :primary-index 0 :mode normal
              :registers (:typed-vector nil) :undo-restores-initial t)
            '("U") "At least one case operator event is required; U attains one"
            '("~") "1.1,1.5 1.7,1.10" "1.1,1.5 1.7,1.10"
            "At least one case operator event is required; ~ attains one")
           (selection-first-command-golf--task6-case
            "lowercase" 'C "Lowercase two complete mixed-case selections atomically"
            "MiXeD CaSe\n" '(:ranges ((first 1 6) (second 7 11)) :primary first :mode normal)
            '(:buffer "mixed case\n" :selections ((1 6) (7 11)) :selected-texts ("mixed" "case")
              :direction (forward forward) :primary-index 0 :mode normal
              :registers (:typed-vector nil) :undo-restores-initial t)
            '("M-l") "At least one case operator event is required; M-l attains one"
            '("`") "1.1,1.5 1.7,1.10" "1.1,1.5 1.7,1.10"
            "At least one case operator event is required; backtick attains one")
           (selection-first-command-golf--task6-case
            "swap-case" 'C
            "Swap ASCII letter case in two complete mixed-direction selections atomically while leaving digits and punctuation unchanged"
            "aBc1! -- xYz?9.\n"
            '(:ranges ((first 1 6) (second 15 10)) :primary first :mode normal)
            '(:buffer "AbC1! -- XyZ?9.\n" :selections ((1 6) (10 15))
              :selected-texts ("AbC1!" "XyZ?9") :direction (forward backward)
              :primary-index 0 :mode normal :registers (:typed-vector nil)
              :undo-restores-initial t)
            '("~") "At least one case operator event is required; ~ attains one"
            '("<a-`>") "1.1,1.5 1.14,1.10" "1.1,1.5 1.14,1.10"
            "At least one case operator event is required; alt-backtick attains one")
           (let ((case
                  (selection-first-command-golf--task6-case
                   "vector-copy" 'C
                   "Copy three ordered mixed-direction selections into a three-element typed register without changing text or selection state"
                   "A--BETA--ccc--DELTA!\n"
                   '(:ranges ((a 1 2) (b 8 4) (c 10 13)) :primary b :mode normal)
                   `(:buffer "A--BETA--ccc--DELTA!\n"
                     :selections ((1 2) (4 8) (10 13))
                     :selected-texts ("A" "BETA" "ccc")
                     :direction (forward backward forward) :primary-index 1
                     :mode normal
                     :registers
                     (:typed-vector
                      ,(selection-batch-text-vector-create
                        :values ["A" "BETA" "ccc"] :primary-index 1
                        :metadata '(:text-properties preserve :source selection-batch-copy)))
                     :text-undo-entry-absent t)
                   '("x")
                   "At least one copy command event is required; x attains one without a prefix"
                   '("y") "1.7,1.4 1.1,1.1 1.10,1.12"
                   "1.7,1.4 1.10,1.12 1.1,1.1"
                   "Pinned Kakoune y is the direct yank family and attains one event"
                   '((buffer strict) (selections strict) (selected-texts strict)
                     (direction strict) (primary strict)
                     (mode ignored :reason "Kakoune frontend mode is not reliably extracted")
                     (registers strict) (undo strict :policy text-undo-entry-absent)))))
             (plist-put
              (plist-get case :kakoune) :register-oracle
              '(:policy ordered-vector-sha256 :register "\"" :count 3
                :element-sha256
                ("559aead08264d5795d3909718cdd05abd49572e84fe55590eef31a88a08fdffd"
                 "639181fd63cbad6e274ecd205b79f5c3e7c11971cac617ee8bddcac6e79b20e7"
                 "64daa44ad493ff28a96effab6e77f1732a3d97d83241581b37dbd70a7a4900fe")))
             case)
           (selection-first-command-golf--task6-case
            "replace-character" 'C
            "Replace every character in one Unicode-bearing selection with one prompted character"
            "a日b\n" '(:ranges ((source 1 4)) :primary source :mode normal)
            '(:buffer "λλλ\n" :selections ((4 4)) :selected-texts ("")
              :direction (forward) :primary-index 0 :mode normal
              :registers (:typed-vector nil) :undo-restores-initial t)
            '("R" "λ")
            "One replace-character operator and one committed payload character are necessary and attained"
            '("r" "λ") "1.1,1.5" "1.1,1.3"
            "Pinned Kakoune r is the direct replace-each-selected-character family"
            '((buffer strict)
              (selections ignored :reason "Kakoune keeps an inclusive result selection while selection-first demotes its singleton set to an empty native caret")
              (selected-texts ignored :reason "Inclusive-character and empty-caret representations differ after replacement")
              (direction ignored :reason "Pinned Kakoune selection export does not encode forward direction independently")
              (primary strict)
              (mode ignored :reason "Kakoune frontend mode is not reliably extracted")
              (registers strict) (undo strict)))
           (selection-first-command-golf--task6-case
            "repeat-insert" 'C
            "Insert X before the normalized selection, then repeat that typed insertion"
            "ab\n" '(:ranges ((source 2 1)) :primary source :mode normal)
            '(:buffer "XXab\n" :selections ((3 3)) :selected-texts ("")
              :direction (forward) :primary-index 0 :mode normal
              :registers (:typed-vector nil) :undo-restores-initial nil)
            '("i" "X" "<escape>" ".")
            "Insertion entry, payload, explicit mode exit, and repeat require and attain four events"
            '("i" "X" "<esc>" ".") "1.1,1.1" "1.3,1.3"
            "Pinned Kakoune requires the same four event families"
            '((buffer strict)
              (selections ignored :reason "Kakoune retains the inserted character while selection-first exposes an empty boundary caret")
              (selected-texts ignored :reason "Inclusive-character and empty-caret representations differ after typing")
              (direction ignored :reason "An empty caret has no cross-editor character direction")
              (primary ignored :reason "Singleton primary is tautological")
              (mode ignored :reason "Kakoune frontend mode is not reliably extracted")
              (registers strict)
              (undo ignored :reason "One Emacs undo removes only the repeated insertion, while pinned Kakoune groups the initial insertion and repeat into one undo; ERT proves the two-step Emacs contract")))
           (selection-first-command-golf--task6-case
            "repeat-append" 'C
            "Append X after the normalized selection, then repeat that typed append"
            "ab\n" '(:ranges ((source 2 1)) :primary source :mode normal)
            '(:buffer "aXXb\n" :selections ((4 4)) :selected-texts ("")
              :direction (forward) :primary-index 0 :mode normal
              :registers (:typed-vector nil) :undo-restores-initial nil)
            '("a" "X" "<escape>" ".")
            "Append entry, payload, explicit mode exit, and repeat require and attain four events"
            '("a" "X" "<esc>" ".") "1.1,1.1" "1.1,1.3"
            "Pinned Kakoune requires the same four event families"
            '((buffer strict)
              (selections ignored :reason "Kakoune retains the inserted character while selection-first exposes an empty boundary caret")
              (selected-texts ignored :reason "Inclusive-character and empty-caret representations differ after typing")
              (direction ignored :reason "An empty caret has no cross-editor character direction")
              (primary ignored :reason "Singleton primary is tautological")
              (mode ignored :reason "Kakoune frontend mode is not reliably extracted")
              (registers strict)
              (undo ignored :reason "One Emacs undo removes only the repeated append, while pinned Kakoune groups the initial append and repeat into one undo; ERT proves the two-step Emacs contract")))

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
  "Executable specifications plus the visible release-blocking required inventory.")

(provide 'selection-first-command-golf-corpus)
;;; selection-first-command-golf-corpus.el ends here
