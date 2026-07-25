;;; selection-batch-objects.el --- Conservative pure text objects -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Yus314
;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:
;; Syntax-table-based, single-buffer text objects.  This module only turns an
;; immutable snapshot into another immutable snapshot; it never installs a
;; session or creates live positions.

;;; Code:

(require 'cl-lib)
(require 'selection-batch-core)

(defconst selection-batch--object-kinds
  '(word WORD number paragraph argument indent-block
    double-quote single-quote grave-quote
    parentheses brackets braces angles)
  "Canonical kinds accepted by `selection-batch-object-select'.")

(defun selection-batch--object-canonical-kind (kind)
  "Return canonical text-object KIND, or reject it."
  (let ((canonical
         (pcase kind
           ((or 'word 'WORD 'number 'paragraph 'argument 'indent-block
                'double-quote 'single-quote 'grave-quote
                'parentheses 'brackets 'braces 'angles) kind)
           ((or 'double-quoted-string 'double-quoted 'double) 'double-quote)
           ((or 'single-quoted-string 'single-quoted 'single) 'single-quote)
           ((or 'grave-quoted-string 'grave-quoted 'grave 'backtick) 'grave-quote)
           ((or 'paren 'parens) 'parentheses)
           ((or 'bracket 'square-brackets) 'brackets)
           ((or 'brace 'curly-braces) 'braces)
           ((or 'angle 'angle-brackets) 'angles))))
    (unless canonical (user-error "Unknown text object kind: %S" kind))
    canonical))

(defvar selection-batch--object-argument-index-cache nil
  "Invocation-local immutable argument-container index.")

(defvar selection-batch--object-indent-index-cache nil
  "Invocation-local immutable indentation-line index.")

(defun selection-batch--object-escaped-p (position)
  "Return non-nil when character at POSITION has odd backslash parity."
  (let ((cursor (1- position)) (slashes 0))
    (while (and (>= cursor (point-min)) (eq (char-after cursor) ?\\))
      (setq slashes (1+ slashes) cursor (1- cursor)))
    (= 1 (% slashes 2))))

(defun selection-batch--object-probe (cursor predicate)
  "Choose a character position at CURSOR satisfying PREDICATE.
Prefer the character under CURSOR, then the character immediately before it.
This makes a half-open selection ending at an object behave like point in it."
  (cond
   ((and (< cursor (point-max)) (funcall predicate cursor)) cursor)
   ((and (> cursor (point-min)) (funcall predicate (1- cursor))) (1- cursor))
   (t nil)))

(defun selection-batch--object-word-bounds (cursor big-p)
  "Return word bounds around CURSOR; use whitespace-delimited words if BIG-P."
  (let* ((inside
          (if big-p
              (lambda (position)
                (not (eq (char-syntax (char-after position)) ?\ )))
            (lambda (position)
              (memq (char-syntax (char-after position)) '(?w ?_)))))
         (probe (selection-batch--object-probe cursor inside)))
    (unless probe
      (user-error "Point is not on a %s object" (if big-p "WORD" "word")))
    (save-excursion
      (goto-char probe)
      (if big-p
          (let ((beginning
                 (progn
                   (goto-char probe)
                   (while (and (> (point) (point-min))
                               (funcall inside (1- (point))))
                     (backward-char))
                   (point))))
            (goto-char probe)
            (while (and (< (point) (point-max)) (funcall inside (point)))
              (forward-char))
            (cons beginning (point)))
        (goto-char probe)
        (skip-syntax-backward "w_" (point-min))
        (let ((beginning (point)))
          (goto-char probe)
          (skip-syntax-forward "w_" (point-max))
          (cons beginning (point)))))))

(defun selection-batch--object-number-ascii-digit-p (character)
  "Return non-nil when CHARACTER is an ASCII decimal digit."
  (and character (<= ?0 character) (<= character ?9)))

(defun selection-batch--object-number-continuation-p (character)
  "Return non-nil when CHARACTER makes an adjacent v1 integer non-standalone."
  (and character
       (or (selection-batch--object-number-ascii-digit-p character)
           (and (<= ?A character) (<= character ?Z))
           (and (<= ?a character) (<= character ?z))
           (memq character '(?_ ?+ ?-)))))

(defun selection-batch--object-number-boundary-p (position)
  "Return non-nil when POSITION does not continue a v1 integer token."
  (or (< position (point-min)) (>= position (point-max))
      (let ((character (char-after position)))
        (if (memq character '(?. 39 44))
            (not (and (> position (point-min))
                      (< (1+ position) (point-max))
                      (selection-batch--object-number-ascii-digit-p
                       (char-before position))
                      (selection-batch--object-number-ascii-digit-p
                       (char-after (1+ position)))))
          (not (selection-batch--object-number-continuation-p character))))))

(defun selection-batch--object-number-bounds (cursor count)
  "Return standalone signed-integer bounds around CURSOR for v1 COUNT."
  (unless (= count 1)
    (user-error "Number objects do not have nesting counts"))
  (let* ((digit-p (lambda (position)
                    (let ((character (char-after position)))
                      (and character (<= ?0 character) (<= character ?9)))))
         (inside-p (lambda (position)
                     (or (funcall digit-p position)
                         (and (eq (char-after position) ?-)
                              (funcall digit-p (1+ position))))))
         (probe (selection-batch--object-probe cursor inside-p)))
    (unless probe (user-error "Point is not on a number object"))
    (let ((beginning probe) end)
      (while (and (> beginning (point-min))
                  (funcall digit-p (1- beginning)))
        (setq beginning (1- beginning)))
      (when (and (> beginning (point-min))
                 (eq (char-before beginning) ?-))
        (setq beginning (1- beginning)))
      (setq end (if (eq (char-after beginning) ?-)
                    (1+ beginning)
                  beginning))
      (while (and (< end (point-max)) (funcall digit-p end))
        (setq end (1+ end)))
      (unless (and (> end beginning)
                   (not (and (= end (1+ beginning))
                             (eq (char-after beginning) ?-)))
                   (selection-batch--object-number-boundary-p (1- beginning))
                   (selection-batch--object-number-boundary-p end))
        (user-error "Point is not on a number object"))
      (cons beginning end))))

(defun selection-batch--object-paragraph-member-p (position)
  "Return non-nil when POSITION is content in a portable v1 paragraph.
The newline terminating a nonempty line belongs to that paragraph.  Newlines
whose preceding character is also a newline are paragraph separators."
  (let ((character (and (< position (point-max)) (char-after position))))
    (and character
         (or (not (eq character ?\n))
             (and (> position (point-min))
                  (not (eq (char-before position) ?\n)))))))

(defun selection-batch--object-paragraph-probe (cursor)
  "Return the paragraph member selected by CURSOR, or nil.
At a separator run, its first newline remains the preceding paragraph's
half-open boundary and its last newline selects the following paragraph.
A singleton run prefers the preceding half-open boundary unless it begins at
BOF, where there is no preceding paragraph. Interior separator newlines are
deliberately ambiguous and unsupported."
  (or (selection-batch--object-probe
       cursor #'selection-batch--object-paragraph-member-p)
      (and (< cursor (point-max))
           (eq (char-after cursor) ?\n)
           (or (= cursor (point-min))
               (eq (char-before cursor) ?\n))
           (< (1+ cursor) (point-max))
           (not (eq (char-after (1+ cursor)) ?\n))
           (1+ cursor))))

(defun selection-batch--object-paragraph-bounds (cursor count inner-p)
  "Return portable paragraph bounds around CURSOR for COUNT and INNER-P.
Paragraphs are maximal runs of nonempty lines; only completely empty lines are
separators.  Inner bounds include each content line's terminating newline.
Whole bounds additionally include the following run of empty-line newlines."
  (unless (= count 1)
    (user-error "Paragraph objects do not have nesting counts"))
  (let ((probe (selection-batch--object-paragraph-probe cursor)))
    (unless probe (user-error "Point is not on a paragraph object"))
    (save-excursion
      (goto-char probe)
      (let ((beginning (line-beginning-position)) inner-end searching)
        (setq searching t)
        (while (and searching (> beginning (point-min)))
          (goto-char (1- beginning))
          (if (= (line-beginning-position) (line-end-position))
              (setq searching nil)
            (setq beginning (line-beginning-position))))
        (goto-char probe)
        (beginning-of-line)
        (while (and (< (point) (point-max))
                    (/= (line-beginning-position) (line-end-position)))
          (setq inner-end (line-end-position))
          (when (< inner-end (point-max))
            (setq inner-end (1+ inner-end)))
          (goto-char inner-end))
        (unless inner-end (user-error "Point is not on a paragraph object"))
        (if inner-p
            (cons beginning inner-end)
          (let ((whole-end inner-end))
            (while (and (< whole-end (point-max))
                        (eq (char-after whole-end) ?\n))
              (setq whole-end (1+ whole-end)))
            (cons beginning whole-end)))))))

(defun selection-batch--object-argument-blank-p (character)
  "Return non-nil for portable argument-separating CHARACTER whitespace."
  (memq character '(?\s ?\t ?\n ?\r)))

(defun selection-batch--object-argument-index ()
  "Scan the accessible snapshot text into matched argument containers.
Commas, semicolons, and (), [], {} inside syntax-table strings or comments are
ignored.  Mismatched or unclosed structural delimiters reject the operation."
  (let ((closing '((?\( . ?\)) (?\[ . ?\]) (?\{ . ?\})))
        stack containers)
    (save-excursion
      (goto-char (point-min))
      (while (re-search-forward "[][(){};,]" nil t)
        (let* ((position (1- (point)))
               (character (char-after position))
               (state (save-excursion (syntax-ppss position)))
               (after-state
                (and (<= (1+ position) (point-max))
                     (save-excursion (syntax-ppss (1+ position))))))
          (unless (or (nth 3 state) (nth 4 state)
                      ;; The punctuation itself may open a syntax-table
                      ;; comment even though STATE describes text before it.
                      (and after-state (nth 4 after-state)))
            (cond
             ((assq character closing)
              (push (list :opening position :open character
                          :close (cdr (assq character closing))
                          :separators nil)
                    stack))
             ((memq character '(?\) ?\] ?\}))
              (unless (and stack
                           (eq character (plist-get (car stack) :close)))
                (user-error "Malformed argument container"))
              (let ((frame (pop stack)))
                (setq frame (plist-put frame :closing position))
                (let* ((separators
                        (nreverse (plist-get frame :separators)))
                       (beginning (1+ (plist-get frame :opening))))
                  ;; Validate every slot once, not merely whichever slot a
                  ;; later cursor happens to choose.
                  (dolist (end (append separators (list position)))
                    (let ((trimmed
                           (selection-batch--object-argument-trim
                            beginning end)))
                      (when (= (car trimmed) (cdr trimmed))
                        (user-error "Empty argument in container")))
                    (setq beginning (1+ end)))
                  (setq frame (plist-put frame :separators separators)))
                (push frame containers)))
             ((memq character '(?, ?\;))
              (when stack
                (setcar stack
                        (plist-put
                         (car stack) :separators
                         (cons position
                               (plist-get (car stack) :separators)))))))))))
    (when stack (user-error "Malformed or unclosed argument container"))
    (nreverse containers)))

(defun selection-batch--object-argument-trim (beginning end)
  "Trim portable whitespace from half-open BEGINNING and END."
  (while (and (< beginning end)
              (selection-batch--object-argument-blank-p
               (char-after beginning)))
    (setq beginning (1+ beginning)))
  (while (and (< beginning end)
              (selection-batch--object-argument-blank-p
               (char-before end)))
    (setq end (1- end)))
  (cons beginning end))

(defun selection-batch--object-argument-container (cursor count)
  "Return (CONTAINER . PROBE) for COUNTth innermost match at CURSOR.
The current character has precedence; only when it is outside every container
does the preceding character provide the usual half-open endpoint fallback."
  (let* ((probe cursor)
         (matching
          (lambda (position)
            (cl-remove-if-not
             (lambda (container)
               (and (<= (plist-get container :opening) position)
                    (<= position (plist-get container :closing))))
             selection-batch--object-argument-index-cache)))
         (containers (funcall matching probe)))
    (when (and (null containers) (> probe (point-min)))
      (setq probe (1- probe)
            containers (funcall matching probe)))
    (let ((ordered
           (sort containers
                 (lambda (left right)
                   (< (- (plist-get left :closing)
                         (plist-get left :opening))
                      (- (plist-get right :closing)
                         (plist-get right :opening)))))))
      (let ((container (nth (1- count) ordered)))
        (unless container
          (user-error "No enclosing argument container at count %d" count))
        (cons container probe)))))

(defun selection-batch--object-argument-bounds (cursor count inner-p)
  "Return argument bounds at CURSOR for enclosing-container COUNT.
Inner bounds trim portable whitespace.  Whole bounds follow pinned Kakoune
separator ownership: a non-last first argument owns its following separator
and blanks, a non-last middle argument owns its following separator, and a
non-first last argument owns its preceding separator."
  (let* ((match (selection-batch--object-argument-container cursor count))
         (container (car match))
         (cursor (cdr match))
         (opening (plist-get container :opening))
         (closing (plist-get container :closing))
         (separators (plist-get container :separators))
         (edges (append (list (1+ opening)) separators (list closing)))
         (count-arguments (1- (length edges)))
         argument-index)
    (cond
     ((= cursor opening) (setq argument-index 0))
     ((= cursor closing) (setq argument-index (1- count-arguments)))
     ((cl-position cursor separators)
      (setq argument-index (cl-position cursor separators)))
     (t
      (cl-loop for index from 0 below count-arguments
               for beginning = (if (= index 0)
                                   (car edges)
                                 (1+ (nth index edges)))
               for end = (nth (1+ index) edges)
               when (and (<= beginning cursor) (<= cursor end))
               do (setq argument-index index) and return nil)))
    (unless (and argument-index (>= argument-index 0))
      (user-error "Point is not on an argument object"))
    (let* ((raw-beginning
            (if (= argument-index 0)
                (1+ opening)
              (1+ (nth (1- argument-index) separators))))
           (raw-end
            (or (nth argument-index separators) closing))
           (trimmed
            (selection-batch--object-argument-trim raw-beginning raw-end)))
      (when (= (car trimmed) (cdr trimmed))
        (user-error "Empty arguments are not supported"))
      (if inner-p
          trimmed
        (cond
         ((and (= argument-index 0) (< argument-index (1- count-arguments)))
          (let ((end (1+ raw-end)))
            (while (and (< end closing)
                        (selection-batch--object-argument-blank-p
                         (char-after end)))
              (setq end (1+ end)))
            (cons raw-beginning end)))
         ((< argument-index (1- count-arguments))
          (cons raw-beginning (1+ raw-end)))
         ((> argument-index 0)
          (cons (nth (1- argument-index) separators) raw-end))
         (t (cons raw-beginning raw-end)))))))

(defun selection-batch--object-indent-column (beginning end)
  "Return visual indentation between BEGINNING and END using owner `tab-width'."
  (let ((position beginning) (column 0) (width (max 1 tab-width)) done)
    (while (and (< position end) (not done))
      (pcase (char-after position)
        (?\s (setq column (1+ column)))
        (?\t (setq column (* (1+ (/ column width)) width)))
        (_ (setq done t)))
      (unless done (setq position (1+ position))))
    column))

(defun selection-batch--object-indent-blank-p (beginning end)
  "Return non-nil when BEGINNING through END contains only space or tab."
  (let ((position beginning))
    (while (and (< position end)
                (memq (char-after position) '(?\s ?\t)))
      (setq position (1+ position)))
    (= position end)))

(defun selection-batch--object-indent-index-put (lines index property value)
  "Set PROPERTY to VALUE in indexed LINES entry INDEX."
  (aset lines index (plist-put (aref lines index) property value)))

(defun selection-batch--object-indent-index ()
  "Return a vector describing every accessible logical line once."
  (save-excursion
    (goto-char (point-min))
    (let (entries)
      (while (< (point) (point-max))
        (let* ((beginning (point))
               (line-end (line-end-position))
               (end (if (< line-end (point-max)) (1+ line-end) line-end))
               (blank (selection-batch--object-indent-blank-p
                       beginning line-end)))
          (push (list :beginning beginning :end end :blank blank
                      :indent (and (not blank)
                                   (selection-batch--object-indent-column
                                    beginning line-end)))
                entries)
          (goto-char end)))
      (let* ((lines (vconcat (nreverse entries)))
             (length (length lines))
             last-indent next-indent last-nonblank next-nonblank stack)
        ;; Blank lines inherit the nearest previous nonblank indentation, or the
        ;; nearest following one only when there is no previous nonblank line.
        (dotimes (index length)
          (let ((line (aref lines index)))
            (if (plist-get line :blank)
                (when last-indent
                  (selection-batch--object-indent-index-put
                   lines index :effective-indent last-indent))
              (setq last-indent (plist-get line :indent))
              (selection-batch--object-indent-index-put
               lines index :effective-indent last-indent))))
        (dotimes (offset length)
          (let* ((index (- length offset 1))
                 (line (aref lines index)))
            (if (plist-get line :blank)
                (when (null (plist-get line :effective-indent))
                  (selection-batch--object-indent-index-put
                   lines index :effective-indent next-indent))
              (setq next-indent (plist-get line :indent)))))
        ;; Global nearest-nonblank tables make inner trimming constant-time.
        (dotimes (index length)
          (unless (plist-get (aref lines index) :blank)
            (setq last-nonblank index))
          (selection-batch--object-indent-index-put
           lines index :previous-nonblank last-nonblank))
        (dotimes (offset length)
          (let ((index (- length offset 1)))
            (unless (plist-get (aref lines index) :blank)
              (setq next-nonblank index))
            (selection-batch--object-indent-index-put
             lines index :next-nonblank next-nonblank)))
        ;; Monotonic stacks find the nearest strictly less-indented nonblank
        ;; line on each side. Equal indentation remains inside the block.
        (dotimes (index length)
          (let* ((line (aref lines index))
                 (indent (plist-get line :effective-indent))
                 (candidates stack))
            (when indent
              (while (and candidates
                          (>= (plist-get (aref lines (car candidates)) :indent)
                              indent))
                (pop candidates))
              (selection-batch--object-indent-index-put
               lines index :previous-less (car candidates))
              (unless (plist-get line :blank)
                (setq stack candidates)
                (push index stack)))))
        (setq stack nil)
        (dotimes (offset length)
          (let* ((index (- length offset 1))
                 (line (aref lines index))
                 (indent (plist-get line :effective-indent))
                 (candidates stack))
            (when indent
              (while (and candidates
                          (>= (plist-get (aref lines (car candidates)) :indent)
                              indent))
                (pop candidates))
              (selection-batch--object-indent-index-put
               lines index :next-less (car candidates))
              (unless (plist-get line :blank)
                (setq stack candidates)
                (push index stack)))))
        lines))))

(defun selection-batch--object-indent-line-at (cursor)
  "Return indexed line ordinal at CURSOR with a point-max fallback."
  (let* ((lines selection-batch--object-indent-index-cache)
         (probe (if (and (= cursor (point-max)) (> cursor (point-min)))
                    (1- cursor)
                  cursor))
         (low 0) (high (1- (length lines))) found)
    (while (<= low high)
      (let* ((middle (/ (+ low high) 2))
             (line (aref lines middle))
             (beginning (plist-get line :beginning))
             (end (plist-get line :end)))
        (cond ((< probe beginning) (setq high (1- middle)))
              ((>= probe end) (setq low (1+ middle)))
              (t (setq found middle low (1+ high))))))
    (or found (user-error "Point is not on an indentation block"))))

(defun selection-batch--object-indent-reference (line-index)
  "Return inherited indentation for indexed LINE-INDEX."
  (or (plist-get (aref selection-batch--object-indent-index-cache line-index)
                 :effective-indent)
      (user-error "Whitespace-only buffers have no indentation block")))

(defun selection-batch--object-indent-bounds (cursor count inner-p)
  "Return indentation-block bounds at CURSOR for COUNT and INNER-P."
  (unless (= count 1)
    (user-error "Indentation blocks do not have nesting counts"))
  (let* ((lines selection-batch--object-indent-index-cache)
         (line-index (selection-batch--object-indent-line-at cursor))
         (_indent (selection-batch--object-indent-reference line-index))
         (line (aref lines line-index))
         (previous-less (plist-get line :previous-less))
         (next-less (plist-get line :next-less))
         (beginning (if previous-less (1+ previous-less) 0))
         (end (if next-less (1- next-less) (1- (length lines)))))
    (when inner-p
      (setq beginning (plist-get (aref lines beginning) :next-nonblank)
            end (plist-get (aref lines end) :previous-nonblank)))
    (cons (plist-get (aref lines beginning) :beginning)
          (plist-get (aref lines end) :end))))

(defun selection-batch--object-quote-pairs (quote cursor)
  "Return complete QUOTE pairs relevant to CURSOR.
Quotes escaped by an odd run of backslashes do not delimit.  Syntax-table
strings/comments are ignored for quote kinds other than the active syntax
string delimiter.  Signal when CURSOR lies in an unclosed relevant quote."
  (let (opening pairs)
    (save-excursion
      (goto-char (point-min))
      (while (search-forward (char-to-string quote) nil t)
        (let* ((position (1- (point)))
               (state (save-excursion (syntax-ppss position)))
               (active-string-delimiter
                (and (nth 3 state)
                     (eq (char-after (nth 8 state)) quote))))
          (when (and (not (selection-batch--object-escaped-p position))
                     (not (nth 4 state))
                     (or (not (nth 3 state)) active-string-delimiter))
            (if opening
                (progn (push (cons opening position) pairs) (setq opening nil))
              (setq opening position))))))
    (when (and opening (>= cursor opening))
      (user-error "Unclosed quoted text object"))
    (nreverse pairs)))

(defun selection-batch--object-angle-pairs (cursor)
  "Return explicit conservative nested angle pairs relevant to CURSOR."
  (let (stack pairs)
    (save-excursion
      (goto-char (point-min))
      (while (re-search-forward "[<>]" nil t)
        (let* ((position (1- (point)))
               (character (char-after position))
               (state (save-excursion (syntax-ppss position))))
          (unless (or (nth 3 state) (nth 4 state)
                      (selection-batch--object-escaped-p position))
            (if (eq character ?<)
                (push position stack)
              (when stack
                (push (cons (pop stack) position) pairs)))))))
    (when (cl-some (lambda (opening) (<= opening cursor)) stack)
      (user-error "Unclosed angle text object"))
    (nreverse pairs)))

(defun selection-batch--object-delimiter-pairs (opening closing cursor)
  "Return syntax-table OPENING/CLOSING pairs relevant to CURSOR."
  (let (pairs malformed)
    (save-excursion
      (goto-char (point-min))
      (while (search-forward (char-to-string opening) nil t)
        (let* ((position (1- (point))) (state (save-excursion (syntax-ppss position))))
          (unless (or (nth 3 state) (nth 4 state)
                      (selection-batch--object-escaped-p position))
            (condition-case nil
                (let ((end (scan-sexps position 1)))
                  (if (and end (> end position)
                           (eq (char-before end) closing))
                      (push (cons position (1- end)) pairs)
                    (when (<= position cursor) (setq malformed t))))
              (scan-error
               (when (<= position cursor) (setq malformed t))))))))
    (when malformed (user-error "Malformed or unclosed delimited text object"))
    (nreverse pairs)))

(defun selection-batch--object-containing-pair (pairs cursor count)
  "Return COUNTth inward-to-outward PAIRS containing CURSOR."
  (let* ((containing
          (cl-remove-if-not
           (lambda (pair) (and (<= (car pair) cursor) (<= cursor (cdr pair))))
           pairs))
         (ordered
          (sort containing
                (lambda (left right)
                  (< (- (cdr left) (car left)) (- (cdr right) (car right)))))))
    (or (nth (1- count) ordered)
        (user-error "No enclosing text object at nesting count %d" count))))

(defun selection-batch--object-bounds (kind cursor count inner-p)
  "Find KIND bounds at CURSOR and COUNT nesting, applying INNER-P."
  (if (memq kind '(word WORD number paragraph argument indent-block))
      (pcase kind
        ('number (selection-batch--object-number-bounds cursor count))
        ('paragraph
         (selection-batch--object-paragraph-bounds cursor count inner-p))
        ('argument
         (selection-batch--object-argument-bounds cursor count inner-p))
        ('indent-block
         (selection-batch--object-indent-bounds cursor count inner-p))
        (_
         (unless (= count 1)
           (user-error "%s objects do not have nesting counts" kind))
         (selection-batch--object-word-bounds cursor (eq kind 'WORD))))
    (let* ((spec (pcase kind
                   ('double-quote '(?\" ?\" quote))
                   ('single-quote '(?' ?' quote))
                   ('grave-quote '(?` ?` quote))
                   ('parentheses '(?\( ?\) delimiter))
                   ('brackets '(?\[ ?\] delimiter))
                   ('braces '(?\{ ?\} delimiter))
                   ('angles '(?< ?> angle))))
           (opening (nth 0 spec)) (closing (nth 1 spec))
           (pairs (pcase (nth 2 spec)
                    ('quote (selection-batch--object-quote-pairs opening cursor))
                    ('angle (selection-batch--object-angle-pairs cursor))
                    ('delimiter
                     (selection-batch--object-delimiter-pairs
                      opening closing cursor))))
           (pair (selection-batch--object-containing-pair pairs cursor count))
           (beginning (car pair)) (end (1+ (cdr pair))))
      (if inner-p (cons (1+ beginning) (1- end)) (cons beginning end)))))

(defun selection-batch--object-result-selection (source bounds extend)
  "Build SOURCE's immutable result from BOUNDS according to EXTEND."
  (let* ((forward (selection-batch-selection-forward-p source))
         (beginning (car bounds)) (end (cdr bounds))
         (anchor (if extend
                     (selection-batch-snapshot-selection-anchor source)
                   (if forward beginning end)))
         (cursor (if forward end beginning)))
    (selection-batch-snapshot-selection-create
     :id (selection-batch-snapshot-selection-id source)
     :anchor anchor :cursor cursor)))

(defun selection-batch--object-reject-collisions (snapshot candidate)
  "Reject overlapping or duplicate selections in CANDIDATE; return a snapshot.
Validation is O(n log n) and never reorders the returned logical SelectionSet."
  (let ((seen (make-hash-table :test #'equal)) nonempty)
    (dolist (selection
             (append (selection-batch-snapshot-selections candidate) nil))
      (let ((directed (cons (selection-batch-snapshot-selection-anchor selection)
                            (selection-batch-snapshot-selection-cursor selection))))
        (when (gethash directed seen)
          (user-error "Text-object results collide"))
        (puthash directed t seen))
      (unless (selection-batch-selection-empty-p selection)
        (push selection nonempty)))
    (setq nonempty
          (sort nonempty
                (lambda (left right)
                  (let ((left-beginning
                         (selection-batch-selection-beginning left))
                        (right-beginning
                         (selection-batch-selection-beginning right)))
                    (or (< left-beginning right-beginning)
                        (and (= left-beginning right-beginning)
                             (< (selection-batch-selection-end left)
                                (selection-batch-selection-end right))))))))
    (let (active-end)
      (dolist (selection nonempty)
        (let ((beginning (selection-batch-selection-beginning selection))
              (end (selection-batch-selection-end selection)))
          (when (and active-end (< beginning active-end))
            (user-error "Overlapping selections are not allowed"))
          (setq active-end (if active-end (max active-end end) end)))))
    (selection-batch-snapshot-with-selections
     snapshot (selection-batch-snapshot-selections candidate))))

(defun selection-batch-object-select
    (snapshot kind inner-p &optional count extend)
  "Purely select text object KIND for every selection in SNAPSHOT.
INNER-P excludes delimiters, argument separators, or trailing paragraph
separators. COUNT defaults to
one and chooses the COUNTth containing delimiter pair from innermost outward;
word, number, paragraph, and indentation-block objects only accept one.
Without EXTEND, each object replaces its source while retaining source ID and
direction.  With EXTEND, the source anchor is retained and its cursor moves to
the direction-appropriate object edge.  Plural results are computed
independently and rejected if they overlap or collide.

Canonical KIND values are `word', `WORD', `number', `paragraph', `argument',
`indent-block', `double-quote', `single-quote', `grave-quote', `parentheses',
`brackets', `braces', and `angles'.  Delimiter
matching is conservative and syntax-table based, except angle brackets use an
explicit balanced-pair scan.  The function reads but never modifies the source
buffer and never installs selection state."
  (selection-batch--assert-readable-snapshot-context snapshot)
  (setq kind (selection-batch--object-canonical-kind kind)
        count (or count 1))
  (unless (memq inner-p '(nil t))
    (signal 'wrong-type-argument (list 'booleanp inner-p)))
  (unless (and (integerp count) (> count 0))
    (user-error "Text object count must be a positive integer"))
  (unless (memq extend '(nil t))
    (signal 'wrong-type-argument (list 'booleanp extend)))
  (with-current-buffer (selection-batch-snapshot-buffer snapshot)
    (let ((selection-batch--object-argument-index-cache
           (and (eq kind 'argument)
                (selection-batch--object-argument-index)))
          (selection-batch--object-indent-index-cache
           (and (eq kind 'indent-block)
                (selection-batch--object-indent-index)))
          output)
      (dolist (source (append (selection-batch-snapshot-selections snapshot) nil))
        (let ((bounds (selection-batch--object-bounds
                       kind
                       (selection-batch-selection-directed-cursor-position source)
                       count inner-p)))
          (push (selection-batch--object-result-selection source bounds extend)
                output)))
      (let ((candidate
             (selection-batch-snapshot-with-selections
              snapshot (vconcat (nreverse output)))))
        (selection-batch--object-reject-collisions snapshot candidate)))))

(provide 'selection-batch-objects)
;;; selection-batch-objects.el ends here
