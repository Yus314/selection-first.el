;;; selection-first-vimgolf-runner.el --- Fixed final-bytes runner -*- lexical-binding: t; -*-

;; This process accepts only file paths from the shell harness.  Event data is
;; JSON, never Lisp, and is delivered through one real command-loop macro.

(require 'json)
(require 'seq)
(require 'selection-first)

(defvar selection-first-vimgolf--work-buffer nil
  "Buffer whose top-level command resolution is currently audited.")

(defun selection-first-vimgolf--required-environment (name)
  "Return required environment variable NAME or signal an error."
  (or (getenv name)
      (error "Missing required runner environment variable: %s" name)))

(defun selection-first-vimgolf--read-events (path)
  "Read a JSON event array from PATH without evaluating code."
  (let ((json-array-type 'list)
        (json-object-type 'alist)
        (coding-system-for-read 'utf-8-unix))
    (with-temp-buffer
      (insert-file-contents path)
      (let ((events (json-parse-buffer :array-type 'list :null-object nil)))
        (unless (and (listp events) events
                     (seq-every-p #'stringp events))
          (error "Runner event input is not a nonempty string array"))
        events))))

(defun selection-first-vimgolf--event-vector (token)
  "Decode validated data-only TOKEN to exactly one Emacs input event."
  (let ((event
         (cond
          ((equal token "COLON") (vector ?:))
          ((equal token "DQUOTE") (vector ?\"))
          ((equal token "BACKSLASH") (vector ?\\))
          ((= (length token) 1) (vector (string-to-char token)))
          (t (kbd token)))))
    (unless (= (length event) 1)
      (error "Runner token does not decode to exactly one event"))
    event))

(defun selection-first-vimgolf--admissible-command-p (command)
  "Return non-nil when COMMAND stays inside the shipped modal grammar."
  (and
   (not (memq command '(selection-first-native-key-once
                        selection-first-native-once)))
   (pcase selection-first--state
     ('normal (selection-first--normal-command-p command))
     ('batch-insert (selection-first--batch-command-p command))
     ('insert
      (memq command '(self-insert-command
                      newline
                      newline-and-indent
                      backward-delete-char-untabify
                      delete-backward-char
                      delete-forward-char
                      selection-first-exit-insert
                      selection-first-abort-insert)))
     (_ nil))))

(defun selection-first-vimgolf--around-command-execute
    (original command &rest arguments)
  "Reject top-level COMMAND outside the shipped modal grammar.
Nested minibuffer commands run in another buffer and remain owned by the
already-admitted prompted selection-first command."
  (when (eq (current-buffer) selection-first-vimgolf--work-buffer)
    (unless (selection-first-vimgolf--admissible-command-p command)
      (error "Selection-first Vimgolf sequence resolved outside modal grammar: %S"
             command)))
  (apply original command arguments))

(defun selection-first-vimgolf-run ()
  "Execute one admitted Vimgolf event array against a disposable work file."
  (let* ((work (selection-first-vimgolf--required-environment
                "SELECTION_FIRST_VIMGOLF_WORK"))
         (events-path (selection-first-vimgolf--required-environment
                       "SELECTION_FIRST_VIMGOLF_EVENTS"))
         (events (selection-first-vimgolf--read-events events-path))
         (macro (apply #'vconcat
                       (mapcar #'selection-first-vimgolf--event-vector events)))
         (coding-system-for-read 'utf-8-unix)
         (coding-system-for-write 'utf-8-unix))
    (with-temp-buffer
      (insert-file-contents work)
      (goto-char (point-min))
      (setq buffer-undo-list nil)
      (selection-first-mode 1)
      (let ((selection-first-vimgolf--work-buffer (current-buffer)))
        (advice-add 'command-execute :around
                    #'selection-first-vimgolf--around-command-execute)
        (unwind-protect
            (save-window-excursion
              (switch-to-buffer (current-buffer))
              ;; `execute-kbd-macro' retains nested command-loop frames for
              ;; long data-only event arrays.  Give the harness headroom;
              ;; direct interactive/backend execution does not need this.
              (let ((max-lisp-eval-depth
                     (max max-lisp-eval-depth 10000)))
                (execute-kbd-macro macro)))
          (advice-remove 'command-execute
                         #'selection-first-vimgolf--around-command-execute)))
      (unless (eq selection-first--state 'normal)
        (error "Selection-first Vimgolf sequence did not return to normal state"))
      (write-region (point-min) (point-max) work nil 'silent))))

(selection-first-vimgolf-run)

;;; selection-first-vimgolf-runner.el ends here
