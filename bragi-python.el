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
;; Python joins the string literals written against each other into one
;; value, inside the parentheses a reader writes around a long one, and the
;; first statement of a body is its docstring in whatever pieces it is
;; written.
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

(defconst bragi--python-literal-re
  (concat "[rRuUbBfF]\\{0,2\\}" (substring bragi--python-quote-re 2))
  "The prefix and the quote a Python string literal at point is written with.")

(defun bragi--python-str-prefix-p (prefix)
  "Return non-nil when PREFIX, a Python string prefix, writes a str literal.

A docstring is text: the `b' of a bytes literal and the `f' of an
f-string are not documentation, and Python does not read either as one."
  (not (string-match-p "[bBfF]" prefix)))

(defun bragi--python-literal-body (beg end)
  "Return the text of the Python string literal BEG..END, decoded.

BEG is the start of its prefix or of its quote.  The prefix and the
quotes are the syntax of it; the escapes of a string that is not raw are
the characters Python reads them as."
  (let* ((raw (buffer-substring-no-properties beg end))
         (quote (and (string-match bragi--python-quote-re raw)
                     (match-string 1 raw)))
         (body (if quote (substring raw (match-end 0)) raw)))
    (if quote
      (progn
        (setq body (string-remove-suffix quote body))
        (unless (bragi--python-raw-p raw)
          (setq body (bragi--python-unescape body)))
        body)
      body)))

(defun bragi--python-text (beg end)
  "Return what the Python docstring expression BEG..END documents.

The expression is one string literal or the string literals written
against it -- Python joins them into the one value -- inside the
parentheses a reader writes around a long one.  The prefix of each string
and its quotes are the syntax of it, and the escapes of each string that
is not raw are the characters Python reads them as; the pieces are joined
in the order they are written, and the indentation the lines share -- that
of the form the docstring is written in -- is taken off."
  (let ((parts '())
        (stop end))
    (save-excursion
      (goto-char beg)
      (while (< (point) stop)
        (let ((char (char-after)))
          (cond
            ((memq char '(?\" ?'))
             (let ((literal-end (bragi--python-string-end (point))))
               (push (bragi--python-literal-body
                      (point) (min stop literal-end))
                     parts)
               (goto-char (min stop (max (1+ (point)) literal-end)))))
            ((eql char ?#)
             (forward-line 1)
             (goto-char (min stop (point))))
            ((memq char '(?r ?R ?u ?U ?b ?B ?f ?F))
             (if (looking-at bragi--python-literal-re)
               (let* ((start (point))
                      (quote (match-beginning 1))
                      (literal-end (bragi--python-string-end quote)))
                 (push (bragi--python-literal-body
                        start (min stop literal-end))
                       parts)
                 (goto-char (min stop (max (1+ quote) literal-end))))
               (forward-char 1)))
            (t (forward-char 1))))))
    (bragi--trim (bragi--dedent (apply #'concat (nreverse parts))))))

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

(defun bragi--python-code-end (line-end)
  "Return where the code of the line ending at LINE-END ends.

A comment that follows code on the line is not code, and the end is before
it; blanks before the comment or the line's end are left out as well."
  (save-excursion
    (goto-char line-end)
    (let ((state (syntax-ppss)))
      (when (nth 4 state)
        (goto-char (nth 8 state))))
    (skip-chars-backward " \t")
    (point)))

(defun bragi--python-line-text ()
  "Return the text of the line point is on, without its properties.

A comment that follows code on the line is not code, and is left out, so
that a bracket inside it is not counted and the colon before it is what
the code ends with."
  (let* ((start (line-beginning-position))
         (stop (bragi--python-code-end (line-end-position))))
    (buffer-substring-no-properties start (max start stop))))

(defun bragi--python-line-ends-in-colon-p ()
  "Return non-nil when the line point is on ends in a colon, blanks aside.
A comment that follows the colon is not part of the header, and is ignored."
  (save-excursion
    (goto-char (bragi--python-code-end (line-end-position)))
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

(defun bragi--python-header-before-colon-p (line-beginning position)
  "Return non-nil when LINE-BEGINNING..POSITION is a definition header.
POSITION is just after the colon that ends the header on its line.  The
header may be written over several lines; its lines are gathered back by
the brackets they hold, as `bragi--python-block-above' gathers the header
above a docstring."
  (let* ((first (buffer-substring-no-properties line-beginning position))
         (depth (bragi--python-bracket-depth first)))
    (cond
      ;; An opener still unclosed before the colon is a key of a dictionary
      ;; or a slice, not the end of a header; only a closing bracket can be
      ;; one the lines above opened.
      ((cl-plusp depth) nil)
      ((zerop depth)
       (bragi--python-definition-header-p first))
      (t
        (let ((lines (list first))
              (gathered 1))
          (save-excursion
            (goto-char line-beginning)
            (while (and (not (zerop depth))
                        (< gathered bragi--python-header-lines)
                        (not (bobp)))
              (forward-line -1)
              (unless (or (looking-at-p "[ \t]*$")
                          (looking-at-p "[ \t]*#"))
                (let ((text (bragi--python-line-text)))
                  (push text lines)
                  (setq depth (+ depth (bragi--python-bracket-depth text))
                        gathered (1+ gathered))))))
          (and (zerop depth)
               (<= gathered bragi--python-header-lines)
               (bragi--python-definition-header-p
                (string-join lines "\n"))))))))

(defun bragi--python-docstring-position-p (position)
  "Return non-nil when POSITION is where a docstring expression may start.

POSITION is the first character of the expression: the quote of a string
or the parenthesis a reader writes before it.  A docstring begins its
line, with nothing but code above it that opens a module, a function or a
class, or follows the colon of a `def' or a `class' header on the same
line."
  (save-excursion
    (goto-char position)
    (let ((line-beginning (line-beginning-position)))
      ;; Nothing is copied out of the buffer until a line has to be read
      ;; whole: a line may hold a thousand strings, or one of them may be
      ;; longer than the screen, and a docstring reader has no business
      ;; copying it for every quote it passes.
      (skip-chars-backward " \t" line-beginning)
      (cond
        ;; The expression begins its line: what the code above it opens
        ;; decides.
        ((= (point) line-beginning)
         (memq (bragi--python-block-above position) '(module header)))
        ;; `def f(): "Doc."' -- the header is on the expression's own line.
        ((eql (char-before) ?:)
         (bragi--python-header-before-colon-p line-beginning (point)))))))

(defun bragi--python-opens-before (position)
  "Return (OPENS . START) for the parentheses that wrap POSITION.

OPENS is how many opening parentheses stand between START and POSITION:
the ones written before the expression on its line, the ones that end a
line above it, and a run of `(' alone on a line of its own.  START is the
first character of the expression -- the outermost `(' or, when there is
none, POSITION.  A blank or comment line is skipped, and a comment after
the code of a line is no part of it."
  (save-excursion
    (goto-char position)
    (let ((opens 0)
          (start position)
          (scan t))
      (while scan
        (skip-chars-backward " \t")
        (cond
          ((and (> (point) (point-min)) (eql (char-before) ?\())
           (forward-char -1)
           (setq opens (1+ opens)
                 start (point)))
          ((= (point) (line-beginning-position))
           (if (<= (point) (point-min))
             (setq scan nil)
             ;; Look at the code of the line above, skipping blank and
             ;; comment lines, for the `(' the expression opens with.
             (goto-char (1- (point)))
             (goto-char (bragi--python-code-end (point)))
             (skip-chars-backward " \t")
             (cond
               ((= (point) (line-beginning-position))
                ;; A blank or comment line: keep going up.
                nil)
               ((eql (char-before) ?\()
                (while (and (> (point) (line-beginning-position))
                            (eql (char-before) ?\())
                  (forward-char -1)
                  (setq opens (1+ opens)
                        start (point))))
               (t (setq scan nil)))))
          (t (setq scan nil))))
      (cons opens start))))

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

(defun bragi--python-skip-gap (limit inside)
  "Move point over the space between two parts of a Python expression.

LIMIT is where the expression ends.  INSIDE is non-nil while point is
inside the parentheses of the expression, where a newline and a `#'
comment are space as well as a blank is.  A backslash before a newline
continues the line outside them."
  (let ((going t))
    (while (and going (< (point) limit))
      (skip-chars-forward " \t" limit)
      (cond
        ((and inside (< (point) limit) (eql (char-after) ?#))
         (forward-line 1)
         (goto-char (min limit (point))))
        ((and inside (< (point) limit) (memq (char-after) '(?\n ?\r)))
         (forward-char 1))
        ((and (< (1+ (point)) limit)
              (eql (char-after) ?\\)
              (eql (char-after (1+ (point))) ?\n))
         (forward-char 2))
        (t (setq going nil))))))

(defun bragi--python-docstring-range (quote-start)
  "Return the (BEG . END) of the docstring expression QUOTE-START begins.

QUOTE-START is the quote a Python string opens with.  The expression is
that string and the string literals written against it -- Python joins
them into the one value -- wrapped in the parentheses a reader writes
around a long one.  Return nil when the expression is not a docstring: a
string that is a value, one under code that opens no block, a `b' or `f'
string, or a string an operator follows."
  (save-excursion
    (let* ((literal-start (bragi--python-docstring-start quote-start))
           (wrapped (bragi--python-opens-before literal-start))
           (depth (car wrapped))
           (expr-start (cdr wrapped)))
      (when (and (bragi--python-str-prefix-p
                  (buffer-substring-no-properties literal-start quote-start))
                 (bragi--python-docstring-position-p expr-start))
        (goto-char quote-start)
        (let ((expect-literal t)
              (ok t)
              (stop nil)
              (done nil))
          (while (and ok (not done))
            (if expect-literal
              (if (looking-at bragi--python-literal-re)
                (let* ((start (point))
                       (quote (match-beginning 1))
                       (prefix (buffer-substring-no-properties start quote)))
                  (if (bragi--python-str-prefix-p prefix)
                    (let ((end (bragi--python-string-end quote)))
                      (setq stop end)
                      (goto-char end)
                      (bragi--python-skip-gap (point-max) (> depth 0))
                      (setq expect-literal nil))
                    (setq ok nil)))
                (setq ok nil))
              (cond
                ((looking-at bragi--python-literal-re)
                 (setq expect-literal t))
                ((and (> depth 0) (looking-at-p ")"))
                 (cl-decf depth)
                 (forward-char 1)
                 (setq stop (point))
                 (bragi--python-skip-gap (point-max) (> depth 0)))
                ((> depth 0)
                 (setq ok nil))
                (t
                  (setq done t)))))
          (when (and ok (= depth 0) stop
                     (or (eobp)
                         (memq (char-after) '(?\n ?\r ?\; ?#))))
            (cons expr-start stop)))))))

(defun bragi--python-ranges (beg end)
  "Return the Python docstrings overlapping BEG..END as (BEG . END) pairs.

The text is read through its quotes: a string is skipped in one go, and a
`#' comment to the end of its line, so that a quote inside either of them
is not read as the beginning of a docstring.  A docstring may be several
string literals written against each other, inside the parentheses a
reader writes around a long one, and `bragi--python-docstring-range' reads
them as one."
  (save-excursion
    (goto-char (max (point-min) (bragi--python-scan-start beg)))
    (let (ranges)
      (while (< (point) end)
        (let ((char (char-after)))
          (cond
            ((eql char ?#) (forward-line 1))
            ((memq char '(?\" ?\'))
             (let* ((quote-start (point))
                    (stop (bragi--python-string-end quote-start))
                    (range (bragi--python-docstring-range quote-start)))
               (if range
                 (progn
                   (push range ranges)
                   (goto-char (max (1+ quote-start) (cdr range))))
                 (goto-char (max (1+ quote-start) stop)))))
            ;; The text between the strings is skipped in one go: only a
            ;; quote can begin the docstring this is looking for.
            (t (skip-chars-forward "^#\"'" end)))))
      (nreverse ranges))))

(provide 'bragi-python)

;;; bragi-python.el ends here
