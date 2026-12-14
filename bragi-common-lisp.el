;;; bragi-common-lisp.el --- Common Lisp docstrings and comments -*- lexical-binding: t -*-

;; Copyright © Josep Bigorra <jjbigorra@gmail.com>

;; Author: Josep Bigorra <jjbigorra@gmail.com>
;; URL: https://github.com/jjba23/bragi.el
;; SPDX-License-Identifier: MIT

;;; Commentary:

;; A Common Lisp definition documents itself with a string in a place the
;; standard fixes, and the place is not the same for every form: a `defun'
;; writes its docstring fourth, after the name and the argument list, a
;; `defvar' fourth as well but after the value the variable is given, and a
;; `defstruct' third, after the name.  A class, a condition and a package
;; write theirs in the `(:documentation "...")' option of the form, which is
;; the one the reader looks for separately.
;;
;; What a docstring says is plain text rather than a markup, so it is read
;; as the prose it is -- with its escapes read and the indentation it shares
;; taken off -- and the comments beside it are read with the readers every
;; other language's comments are: a `;' run is prose, a `;;;' line is the
;; section heading it writes, and a `#| ... |#' block is prose too.

;;; Code:

(require 'bragi-core)

(defconst bragi--common-lisp-docstrings
  '(("defun" . 4) ("defmacro" . 4) ("defgeneric" . 4) ("defmethod" . 4)
    ("deftype" . 4) ("define-compiler-macro" . 4) ("define-setf-expander" . 4)
    ("defsetf" . 4) ("define-modify-macro" . 5)
    ("defvar" . 4) ("defparameter" . 4) ("defconstant" . 4)
    ("defstruct" . 3))
  "The Common Lisp forms that document themselves, and where the string is.

The number counts the head as one, so a `defun' writes its docstring fourth
-- after the name and the argument list a body begins with -- and a
`defvar' fourth as well, after the value the variable is given.  A
`defstruct' writes it third, after the name, and a `define-modify-macro'
fifth, after the function it expands into.")

(defconst bragi--common-lisp-options
  '("defclass" "define-condition" "defpackage" "defgeneric")
  "The Common Lisp forms that document themselves with an option.

A class, a condition, a package and a generic function may write their
documentation in the `(:documentation \"...\")' option of the form, which is
a form of the definition rather than a string in a fixed place.")

(defun bragi--common-lisp-head (form)
  "Return the symbol that heads the list at FORM, or nil."
  (save-excursion
    (goto-char form)
    (when (eql (char-after) ?\()
      (forward-char 1)
      (forward-comment (point-max))
      (skip-chars-forward " \t\n")
      (when (looking-at "[^][() \t\n;\"']+")
        (match-string-no-properties 0)))))

(defun bragi--common-lisp-element (start index)
  "Read the list at START and return the (BEG . END) of its element INDEX.

INDEX counts the head as one; nil when the list is too short, or when the
element and what follows it is not where a docstring could be."
  (save-excursion
    (goto-char start)
    (condition-case nil
      (progn
        (down-list 1)
        (forward-sexp (1- index))
        (skip-chars-forward " \t\n")
        (cons (point) (progn (forward-sexp 1) (point))))
      (error nil))))

(defun bragi--common-lisp-unescape (text)
  "Return TEXT with the escapes a Common Lisp string reads decoded.

A backslash quotes the character after it, and a backslash before a newline
continues the line: it is the syntax of the string rather than a character
the documentation says."
  (let ((case-fold-search nil))
    (setq text (bragi--replace "\\\\\n[ \t]*" (lambda (_match) "") text))
    (bragi--replace "\\\\\\(.\\)"
                    (lambda (match) (match-string 1 match))
                    text)))

(defun bragi--common-lisp-unquote (string)
  "Return STRING, a Common Lisp string literal, as the text it holds."
  (bragi--common-lisp-unescape
   (if (and (> (length string) 1)
            (string-prefix-p "\"" string)
            (string-suffix-p "\"" string))
     (substring string 1 -1)
     string)))

(defun bragi--common-lisp-quoted (start)
  "Return the string literal at START, as it is written in the buffer."
  (save-excursion
    (goto-char start)
    (let ((from (point)))
      (forward-sexp 1)
      (buffer-substring-no-properties from (point)))))

(defun bragi--common-lisp-text (beg end)
  "Return what the Common Lisp docstring BEG..END says, without its syntax.

The string keeps nothing of the quotes it is written with.  What follows it
on its line is the code that closes the form it documents -- `(defvar *x* 1
\"Doc.\")' ends in the parenthesis of the `defvar' -- and it is given back
after the prose, because a rendering that swallowed it would leave the form
in the display unclosed.  The parenthesis a `(:documentation ...)' option
closes itself with is the option's syntax, and it is the one that goes."
  (let* ((raw (buffer-substring-no-properties beg end))
         (start (if (string-match "\"" raw) (match-beginning 0) 0))
         (quoted (bragi--common-lisp-quoted (+ beg start)))
         (literal (bragi--common-lisp-unquote quoted))
         (option (string-prefix-p "(:documentation" (string-trim-left raw)))
         (rest (substring raw (+ start (length quoted))))
         (tail (if option (string-remove-prefix ")" rest) rest)))
    (bragi--trim
     (bragi--dedent (concat literal tail)))))

(defun bragi--common-lisp-to-markdown (text)
  "Return TEXT, a Common Lisp docstring, as the Markdown to render.

A Common Lisp docstring is prose: the standard gives it no markup, and the
conventions a library adds to it -- an indented example, a line of dashes
under a heading -- are Markdown's already.  So the text is handed over as
it is read, and nothing here guesses at a markup the documentation did not
name."
  text)

;; ====== Finding the documentation of a definition ======

(defun bragi--common-lisp-option-range (form end)
  "Return the `(:documentation ...)' option of FORM, or nil when it has none.

The option is a form of the definition, and the range is the whole of it:
the docstring replaces the option rather than sitting beside its head.  An
option that END cuts in half is not a whole docstring, and is left as
source."
  (save-excursion
    (goto-char form)
    (let ((stop (or (ignore-errors (scan-sexps form 1)) end))
          found)
      (while (and (not found)
                  (re-search-forward "^[ \t]*\\((:documentation[ \t\n]\\)" stop t))
        (let* ((open (match-beginning 1))
               (state (save-excursion (syntax-ppss open)))
               (close (ignore-errors (scan-sexps open 1))))
          (when (and close
                     (null (nth 8 state))
                     (> (car state) 0)
                     (bragi--starts-line-p open)
                     (save-excursion
                       (goto-char open)
                       (down-list 1)
                       (forward-sexp 1)
                       (skip-chars-forward " \t\n")
                       (eql (char-after) ?\")))
            (setq found (cons open close)))))
      found)))

(defun bragi--common-lisp-close-parens (range)
  "Return RANGE, its end moved over the `)'s that end its line.

A docstring written on the line its form closes -- `(defvar *x* 1
\"Doc.\")' -- ends with the parenthesis of the form it documents, which is
code rather than documentation: the range takes it so that the line is a
whole one, and `bragi--common-lisp-text' gives it back after the prose."
  (save-excursion
    (goto-char (cdr range))
    (let ((end (cdr range)))
      (skip-chars-forward " \t")
      (while (eql (char-after) ?\))
        (forward-char 1)
        (setq end (point))
        (skip-chars-forward " \t"))
      (if (bragi--ends-line-p end)
        (cons (car range) end)
        range))))

(defun bragi--common-lisp-docstring-range (form end)
  "Return, for the form at FORM, the (BEG . END) of its docstring, or nil.

END is where the region being read stops: a range that is cut by it is not
a whole docstring, and a docstring read in half is worse than one left as
source."
  (let* ((head (bragi--common-lisp-head form))
         (index (and head (cdr (assoc-string head bragi--common-lisp-docstrings)))))
    (cond
      (index
        (let ((range (bragi--common-lisp-element form index)))
          (when (and range
                     (<= (cdr range) end)
                     (eql (char-after (car range)) ?\"))
            (bragi--common-lisp-close-parens range))))
      ((and head (member head bragi--common-lisp-options))
       (let* ((range (bragi--common-lisp-option-range form end))
              (extended (and range (bragi--common-lisp-close-parens range))))
         (when (and extended (<= (cdr extended) end)) extended))))))

(defun bragi--common-lisp-ranges (beg end)
  "Return the Common Lisp docstrings in BEG..END as (BEG . END) pairs.

A docstring is found by reading the definition it belongs to rather than its
string: a string that is a value -- `(defvar *x* \"a value\")', the argument
of a call -- is not one, and a definition the region ends in the middle of
is left alone."
  (let (ranges)
    (save-excursion
      (goto-char beg)
      (beginning-of-line)
      (while (re-search-forward "^[ \t]*(" end t)
        (let ((form (match-beginning 0)))
          ;; `syntax-ppss' runs `syntax-propertize', which moves point and
          ;; the match data with it: the position is read before it runs.
          (when (null (nth 8 (save-excursion (syntax-ppss form))))
            (when-let* ((range (bragi--common-lisp-docstring-range form end)))
                       (push range ranges))))))
    (nreverse ranges)))

(provide 'bragi-common-lisp)

;;; bragi-common-lisp.el ends here
