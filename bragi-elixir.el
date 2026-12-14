;;; bragi-elixir.el --- Elixir docstrings, read as documentation -*- lexical-binding: t -*-

;; Copyright © Josep Bigorra <jjbigorra@gmail.com>

;; Author: Josep Bigorra <jjbigorra@gmail.com>
;; URL: https://github.com/jjba23/bragi.el
;; SPDX-License-Identifier: MIT

;;; Commentary:

;; An Elixir docstring is not a comment: it is the string an attribute is
;; written with -- `@doc' for a function, `@moduledoc' for a module and
;; `@typedoc' for a type -- and the string is a heredoc, because a
;; documentation is longer than a line.  What the string holds is Markdown,
;; and ExDoc is what reads it: `##' headings, bullet lists, code indented by
;; four spaces with the `iex>' prompt of a session in it, and the inline
;; code in backticks.
;;
;; So this reader is smaller than the others: it finds the string the
;; attribute is written with, takes the quotes, the escapes and the
;; indentation off it, and hands the Markdown to the renderer as it is.
;; `@doc false' documents nothing and is left as source, and so is the
;; `@doc' a string or a comment holds.

;;; Code:

(require 'bragi-core)

(defconst bragi--elixir-attributes '("moduledoc" "doc" "typedoc")
  "The Elixir attributes that carry documentation.")

(defconst bragi--elixir-escapes
  '(("n" . "\n") ("t" . "\t") ("r" . "\r") ("\"" . "\"") ("'" . "'")
    ("\\" . "\\"))
  "The escapes an Elixir docstring is written with, and what each stands for.

The escapes Markdown gives a meaning of its own -- `\\*', `\\_', `\\`' --
are not here: in a docstring they are Markdown's, and decoding them would
show the asterisk a reader asked to see.")

(defun bragi--elixir-unescape (text)
  "Return TEXT with the Elixir escapes a docstring is written with decoded.

The pass is one, so `\\\\n' -- a backslash and an `n' -- is read as the
backslash it is and not as the line break the second character begins."
  (let ((case-fold-search nil))
    (bragi--replace
     "\\\\\\([ntr\"'\\\\]\\)"
     (lambda (match)
       (or (cdr (assoc-string (match-string 1 match) bragi--elixir-escapes))
           (match-string 0 match)))
     text)))

(defun bragi--elixir-unquote (string)
  "Return STRING, an Elixir string literal, as the text it holds.

A heredoc loses its three quotes; a one-line string loses its two, and a
string that is never closed loses what it has of them.  The line break
that opens a heredoc stays until the indentation has been taken off: the
first line of the documentation is then a line like the others, and the
indentation the lines share -- which is what Elixir strips from a heredoc
-- is computed over all of them.  The trim that follows is what removes
that line break."
  (let (body)
    (cond
      ((string-prefix-p "\"\"\"" string)
       (setq body (substring string 3))
       (when (string-suffix-p "\"\"\"" body)
         (setq body (substring body 0 -3))))
      ((string-prefix-p "\"" string)
       (setq body (substring string 1))
       (when (string-suffix-p "\"" body)
         (setq body (substring body 0 -1))))
      (t (setq body string)))
    (bragi--trim (bragi--elixir-unescape (bragi--dedent body)))))

(defun bragi--elixir-text (beg end)
  "Return what the Elixir attribute BEG..END documents, without its syntax.

The attribute -- `@doc', `@moduledoc' or `@typedoc' -- its parentheses and
its quotes are the syntax of the documentation, not the documentation:
what is left is the Markdown ExDoc reads, with the indentation of the form
it is written in taken off."
  (let* ((raw (buffer-substring-no-properties beg end))
         (quote-start (if (string-match "\"" raw) (match-beginning 0) 0))
         (string (string-trim (string-remove-suffix
                               ")" (substring raw quote-start)))))
    (bragi--elixir-unquote string)))

(defun bragi--elixir-to-markdown (text)
  "Return TEXT, an Elixir docstring, as the Markdown to render.

Elixir documentation is Markdown already -- ExDoc reads the same dialect
`gfm-view-mode' lays out -- so the text is returned as it is read.  What
this reader adds is where the text is and what of it is syntax; a
convention that ExDoc reads in a way Markdown does not would be read
here."
  text)

(defun bragi--elixir-string-end (start)
  "Return the position after the Elixir string that opens at START.

A heredoc ends at the line its closing three quotes are written on; a
one-line string ends at its own quote, or at the end of its line when it
is never closed."
  (save-excursion
    (goto-char start)
    (if (looking-at "\"\"\"")
      (progn
        (forward-char 3)
        (if (re-search-forward "^[ \t]*\"\"\"" nil t)
          (match-end 0)
          (point-max)))
      (forward-char 1)
      (while (and (not (eolp)) (not (eql (char-after) ?\")))
        (forward-char (if (eql (char-after) ?\\)
                        (min 2 (- (point-max) (point)))
                        1)))
      (if (eql (char-after) ?\") (1+ (point)) (point)))))

(defun bragi--elixir-string-start (position)
  "Return where the string of the attribute at POSITION begins, or nil.

An attribute may write its string with no parentheses, as
`@doc \"...\"', or with them, as `@doc(\"...\")', and the string may be a
sigil -- `~S\"\"\"' -- whose content is the same text with no escapes to
read.  A `@doc false', and an attribute whose value is not a string, name
no documentation at all."
  (save-excursion
    (goto-char position)
    (skip-chars-forward " \t\n")
    (when (eql (char-after) ?\() (forward-char 1))
    (skip-chars-forward " \t\n")
    (when (eql (char-after) ?~)
      (forward-char 1)
      (skip-chars-forward "a-zA-Z")
      (skip-chars-forward " \t\n"))
    (when (eql (char-after) ?\") (point))))

(defun bragi--elixir-close-paren (after start stop)
  "Return where an attribute whose string is parenthesised ends.

AFTER is where the attribute's name ends, START where its string begins,
and STOP where the string ends.  The text between AFTER and START is the
parenthesis, if there is one, and a `(' inside the string is the
string's; the closing one is the attribute's, and is drawn with the
docstring it closes.  An attribute written without parentheses ends at
STOP, and so does one whose closing parenthesis is missing."
  (if (string-match-p "(" (buffer-substring-no-properties after start))
    (save-excursion
      (goto-char stop)
      (skip-chars-forward " \t")
      (if (eql (char-after) ?\)) (1+ (point)) stop))
    stop))

(defun bragi--elixir-ranges (beg end)
  "Return the Elixir docstrings overlapping BEG..END as (BEG . END) pairs.

A range covers the attribute and its string, so that the `@doc' a
docstring is written with is drawn with it rather than left above it.  An
attribute written inside a string or a comment documents nothing, and
neither does `@doc false'."
  (let (ranges)
    (save-excursion
      (goto-char beg)
      (beginning-of-line)
      (while (re-search-forward
              (concat "^[ \t]*@\\(" (regexp-opt bragi--elixir-attributes)
                      "\\)\\b")
              end t)
        (let ((attribute (match-beginning 0))
              (after (match-end 0)))
          ;; `syntax-ppss' runs `syntax-propertize', which moves point and
          ;; the match data with it: the two positions are read first.
          (unless (nth 8 (save-excursion (syntax-ppss attribute)))
            (let* ((start (bragi--elixir-string-start after))
                   (stop (and start (bragi--elixir-string-end start)))
                   (end (and stop (bragi--elixir-close-paren after start stop))))
              (when end
                (push (cons attribute end) ranges)
                (goto-char end)))))))
    (nreverse ranges)))

(provide 'bragi-elixir)

;;; bragi-elixir.el ends here
