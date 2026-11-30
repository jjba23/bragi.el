;;; bragi-python.el --- Python docstrings: where and what they say -*- lexical-binding: t -*-

;; Copyright © Josep Bigorra <jjbigorra@gmail.com>

;; Author: Josep Bigorra <jjbigorra@gmail.com>
;; URL: https://github.com/jjba23/bragi.el
;; SPDX-License-Identifier: MIT

;;; Commentary:

;; A Python docstring is a string, and only one of the strings of a file is
;; one: the first statement of a module, a function, a class or a method.  This
;; finds it by reading the buffer through its quotes and `#' comments -- a
;; string is skipped in one go, and a comment to the end of its line -- and
;; then asks the line above it what it opens: nothing, and the string is the
;; module's; the header of a `def' or of a `class', and the string is the body's
;; first statement.
;;
;; The text of the string is read here too: its prefix (`r', `b', `u', `f' and
;; their pairs) and its quotes are the syntax of it, its escapes are the
;; characters Python reads them as, and the indentation it shares with the code
;; around it is taken off.  What the text says is read by
;; `bragi-python-doc.el'.

;;; Code:

(require 'bragi-core)
(require 'bragi-python-doc)

(defconst bragi--python-quote-re
  "\\`[rRuUbBfF]\\{0,2\\}\\(\"\"\"\\|'''\\|\"\\|'\\)"
  "The prefix and the quote a Python string is written with.")

(defconst bragi--python-escapes
  '(("n" . "\n") ("t" . "\t") ("r" . "\r") ("a" . "\a") ("b" . "\b")
    ("f" . "\f") ("v" . "\v") ("\\" . "\\") ("'" . "'") ("\"" . "\"")
    ;; A backslash before a newline continues the line.
    ("\n" . ""))
  "The one-letter escapes Python reads in a string, and what each stands for.")

(defconst bragi--python-surrogates '(55296 . 57343)
  "The first and the last UTF-16 surrogate, `#xD800' and `#xDFFF'.

Written as decimals because the formatter this package is laid out with
puts a space after the `#' of a radix literal.")

(defun bragi--python-character (code fallback)
  "Return the character CODE names, or FALLBACK when it names none.

A surrogate is not a character a string can hold, so it is no character
this names."
  (if (and (> code 0)
           (< code bragi--code-point-limit)
           (not (and (>= code (car bragi--python-surrogates))
                     (<= code (cdr bragi--python-surrogates)))))
    (char-to-string code)
    fallback))

(defun bragi--python-unescape (text)
  "Return TEXT with the escapes Python reads in a string as characters.

`\\n', `\\t' and their neighbours are the characters they name, `\\xE9',
`\\u20ac' and `\\U0001F426' the characters their code points name, and
`\\101' the character its octal code names; a backslash before a newline
continues the line.  An escape this does not know is left as it is
written, which is kinder than the character it guessed."
  (let ((case-fold-search nil)
        (out '())
        (position 0))
    (while (string-match
            (concat "\\\\\\(?:x\\([0-9a-fA-F]\\{2\\}\\)"
                    "\\|u\\([0-9a-fA-F]\\{4\\}\\)"
                    "\\|U\\([0-9a-fA-F]\\{8\\}\\)"
                    "\\|\\([0-7]\\{1,3\\}\\)"
                    "\\|\\(\n\\)"
                    "\\|\\(.\\)\\)")
            text position)
      (push (substring text position (match-beginning 0)) out)
      (let ((whole (match-string 0 text))
            (hex (or (match-string 1 text)
                     (match-string 2 text)
                     (match-string 3 text)))
            (octal (match-string 4 text))
            (newline (match-string 5 text))
            (other (match-string 6 text)))
        (push (cond
                (hex (bragi--python-character (string-to-number hex 16) whole))
                (octal (bragi--python-character (string-to-number octal 8) whole))
                (newline "")
                (t (or (cdr (assoc other bragi--python-escapes)) whole)))
              out))
      (setq position (match-end 0)))
    (push (substring text position) out)
    (apply #'concat (nreverse out))))

(defun bragi--python-raw-p (raw)
  "Return non-nil when RAW, a Python string, is written with an `r' prefix."
  (and (string-match-p "\\`[bBuUfF]\\{0,1\\}[rR]\\|\\`[rR][bBuUfF]\\{0,1\\}" raw)
       t))

(defun bragi--python-text (beg end)
  "Return what the Python string BEG..END documents, without its quotes.

The prefix of the string and its quotes are the syntax of it, not the
documentation; the escapes of a string that is not raw are the characters
Python reads them as, and the indentation the lines of the docstring share
-- that of the form it is written in -- is taken off."
  (let* ((raw (buffer-substring-no-properties beg end))
         (quote (and (string-match bragi--python-quote-re raw)
                     (match-string 1 raw)))
         (body (if quote (substring raw (match-end 0)) raw)))
    (if quote
      (progn
        (setq body (string-remove-suffix quote body))
        (unless (bragi--python-raw-p raw)
          (setq body (bragi--python-unescape body)))
        (bragi--trim (bragi--dedent body)))
      (bragi--dedent body))))

;; ====== Where a docstring is in a Python file ======

(defun bragi--python-string-end (start)
  "Return the position after the Python string whose quote is at START.

A string ends at its own quote, or at the third of the three quotes it is
written with; a backslash escapes the character after it, which is how a
quote inside a string is written.  A string that is never closed ends where
its line ends, or, written with three quotes, where the buffer does, which
is where Python ends it too.

The text between the escapes is skipped in one go: a docstring is mostly
text, and reading it a character at a time is what makes a file of them
slow."
  (save-excursion
    (goto-char start)
    (let* ((quote (char-after))
           (triple (and (eq (char-after (1+ start)) quote)
                        (eq (char-after (+ start 2)) quote)))
           (skip (concat "^" (char-to-string quote) "\\\\"
                         (unless triple "\n")))
           (limit (point-max))
           (end nil))
      (forward-char (if triple 3 1))
      (while (and (not end) (< (point) limit))
        (skip-chars-forward skip limit)
        (cond
          ;; Point is at the limit: there is nothing left to read.
          ((>= (point) limit) nil)
          ((eql (char-after) ?\\) (forward-char (min 2 (- limit (point)))))
          ((not (eq (char-after) quote))
           ;; A single-quoted string ends at the newline it cannot cross.
           (setq end (point)))
          (triple
            (if (and (eq (char-after (+ (point) 1)) quote)
                     (eq (char-after (+ (point) 2)) quote))
              (setq end (+ (point) 3))
              (forward-char 1)))
          (t (setq end (1+ (point))))))
      (or end limit))))

(defun bragi--python-docstring-start (position)
  "Return where the Python string whose quote is at POSITION begins.

The prefix of a string -- `r', `b', `u', `f' and their pairs -- is written
against its quote and is part of it, and so part of what a rendering
replaces."
  (save-excursion
    (goto-char position)
    (skip-chars-backward "rRuUbBfF")
    (point)))

(defun bragi--python-bracket-depth (line)
  "Return how many more brackets LINE opens than it closes."
  (let ((depth 0))
    (dolist (char (string-to-list line) depth)
      (cond
        ((memq char '(?\( ?\[ ?\{)) (cl-incf depth))
        ((memq char '(?\) ?\] ?\})) (cl-decf depth))))))

(defconst bragi--python-header-lines 100
  "How many wrapped lines a `def' or a `class' header may be gathered over.

A header is written over two or three lines; a statement that goes on for
more than this is a literal, not a header, and a string inside one is no
docstring.")

(defun bragi--python-line-text ()
  "Return the text of the line point is on, without its properties."
  (buffer-substring-no-properties (line-beginning-position) (line-end-position)))

(defun bragi--python-line-ends-in-colon-p ()
  "Return non-nil when the line point is on ends in a colon, blanks aside."
  (save-excursion
    (end-of-line)
    (skip-chars-backward " \t")
    (eql (char-before) ?:)))

(defun bragi--python-block-above (position)
  "Return what the code above POSITION opens, or nil when it opens nothing.

The answer is `module' when there is no code above it at all -- the string
is the first statement of the file -- and `header' when the code above is
the header of a `def' or of a `class'.  The nearest line is read without
being copied out of the buffer: a block header ends in a colon, and a
statement that does not opens nothing, so a line that ends otherwise is
never copied, however many strings it holds.  Only a colon is worth
gathering the lines for, until the brackets they hold are balanced, so that
a header wrapped over several lines is read whole.  A blank line and a line
whose first non-blank character is `#' are not code."
  (save-excursion
    (goto-char position)
    (beginning-of-line)
    (let ((lines '())
          (depth 0)
          (gathered 0)
          (nearest t)
          (saw nil)
          (done nil))
      (while (and (not done) (not (bobp)))
        (forward-line -1)
        (unless (or (looking-at-p "[ \t]*$")
                    (looking-at-p "[ \t]*#"))
          (setq saw t
                gathered (1+ gathered))
          (cond
            (nearest
              (setq nearest nil)
              (if (bragi--python-line-ends-in-colon-p)
                (progn
                  (push (bragi--python-line-text) lines)
                  (setq depth (bragi--python-bracket-depth (car lines)))
                  (when (zerop depth) (setq done t)))
                ;; Code, but a statement that opens no block.
                (setq done t)))
            (t
              (push (bragi--python-line-text) lines)
              (setq depth (+ depth (bragi--python-bracket-depth (car lines))))
              (when (zerop depth) (setq done t)))))
        (when (> gathered bragi--python-header-lines)
          (setq done t)))
      (cond
        ((not saw) 'module)
        ((and lines
              (<= gathered bragi--python-header-lines)
              (bragi--python-definition-header-p (string-join lines "\n")))
         'header)
        (t nil)))))

(defun bragi--python-definition-header-p (text)
  "Return non-nil when TEXT is the header of a `def' or of a `class'."
  (and (string-match-p "\\`[ \t]*\\(?:async[ \t]+\\)?\\(?:def\\|class\\)\\b" text)
       t))

(defun bragi--python-docstring-p (start)
  "Return non-nil when the string that begins at START is a docstring.

START is the beginning of the string, its prefix included.  A docstring is
the first statement of a module, a function, a class or a method: a string
that has no code before it in the module, or one written right under the
header of a `def' or of a `class', with nothing but blank and comment lines
between them.  A string that begins its line and is under no such header --
the value of an assignment, a string in a call -- is not one, and neither
is a string in the middle of a line, which is what most of the strings of
a file are."
  (save-excursion
    (goto-char start)
    (let ((line-beginning (line-beginning-position)))
      ;; Nothing is copied out of the buffer until a line has to be read
      ;; whole: a line may hold a thousand strings, or one of them may be
      ;; longer than the screen, and a docstring reader has no business
      ;; copying it for every quote it passes.
      (skip-chars-backward " \t" line-beginning)
      (cond
        ;; The string begins its line: what the code above it opens decides.
        ((= (point) line-beginning)
         (memq (bragi--python-block-above start) '(module header)))
        ;; `def f(): "Doc."' -- the header is on the string's own line.
        ((eql (char-before) ?:)
         (bragi--python-definition-header-p
          (buffer-substring-no-properties line-beginning (point))))))))

(defun bragi--python-scan-start (beg)
  "Return where to begin scanning for the docstrings around BEG.

A region that begins inside a string is read from the quote that string
begins with, which is where the documentation it holds begins; a region
that begins in a comment is read from the comment's mark."
  (save-excursion
    (goto-char beg)
    (let ((state (syntax-ppss beg)))
      (cond
        ((nth 3 state)
         (goto-char (nth 8 state))
         (skip-chars-backward "[\"']")
         (bragi--python-docstring-start (point)))
        ((nth 4 state) (goto-char (nth 8 state)) (point))
        (t (line-beginning-position))))))

(defun bragi--python-ranges (beg end)
  "Return the Python docstrings overlapping BEG..END as (BEG . END) pairs.

The text is read through its quotes: a string is skipped in one go, and a
`#' comment to the end of its line, so that a quote inside either of them
is not read as the beginning of a docstring."
  (save-excursion
    (goto-char (max (point-min) (bragi--python-scan-start beg)))
    (let (ranges)
      (while (< (point) end)
        (let ((char (char-after)))
          (cond
            ((eql char ?#) (forward-line 1))
            ((memq char '(?\" ?\'))
             (let* ((start (bragi--python-docstring-start (point)))
                    (stop (bragi--python-string-end (point))))
               (when (bragi--python-docstring-p start)
                 (push (cons start stop) ranges))
               (goto-char (max (1+ (point)) stop))))
            ;; The text between the strings is skipped in one go: only a
            ;; quote can begin the docstring this is looking for.
            (t (skip-chars-forward "^#\"'" end)))))
      (nreverse ranges))))

(provide 'bragi-python)

;;; bragi-python.el ends here
