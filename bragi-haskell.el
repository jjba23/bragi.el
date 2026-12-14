;;; bragi-haskell.el --- Haddock comments, read as documentation -*- lexical-binding: t -*-

;; Copyright © Josep Bigorra <jjbigorra@gmail.com>

;; Author: Josep Bigorra <jjbigorra@gmail.com>
;; URL: https://github.com/jjba23/bragi.el
;; SPDX-License-Identifier: MIT

;;; Commentary:

;; A Haskell file documents itself with a comment, and Haddock is the tool
;; that reads it: `-- |' documents the declaration below it, `-- ^' the one
;; above it, and `{-| ... -}' and `{-^ ... -}' are the same two in a block.
;; The marker is the syntax of the comment, not the documentation, so the
;; reader takes it off and hands the text on.
;;
;; What the text holds is Haddock's own markup, which is close to Markdown
;; and not it: `'identifier'' and `"string"' are the code they name,
;; `@monospaced@' is inline code, `>>> expression' is the example a doctest
;; runs, and a line of `> code' is a block of code.  This reads them as the
;; Markdown `gfm-view-mode' lays out.

;;; Code:

(require 'bragi-core)

(defun bragi--haskell-block-end (start)
  "Return the position after the `-}' that closes the block at START.

A Haskell block comment nests -- `{- {- -} -}' is one comment -- so the
closing delimiter is the one that brings the count back to where it began,
not the first one on the page."
  (save-excursion
    (goto-char start)
    (let ((depth 0)
          (end nil))
      (while (and (not end) (not (eobp)))
        (cond
          ((looking-at "{-") (cl-incf depth) (forward-char 2))
          ((looking-at "-}")
           (cl-decf depth)
           (forward-char 2)
           (when (zerop depth) (setq end (point))))
          (t (forward-char 1))))
      end)))

(defun bragi--haskell-line-end (start)
  "Return the end of the run of `--' comments that begins at START.

A run goes on while the lines below it are `--' comments as well, and stops
at the first that is not -- including one that begins another `-- |' or
`-- ^', which documents the declaration below it rather than continuing the
run above it."
  (save-excursion
    (goto-char start)
    (let ((end (line-end-position)))
      (while (and (< end (point-max))
                  (save-excursion
                    (goto-char (1+ end))
                    (and (looking-at "[ \t]*--")
                         (not (looking-at "[ \t]*--[ \t][|^]")))))
        (forward-line 1)
        (setq end (line-end-position)))
      end)))

(defun bragi--haskell-ranges (beg end)
  "Return the Haddock comments overlapping BEG..END as (BEG . END) pairs.

The two line markers and the two block ones are found here, and the run of
`--' lines a marker begins is one comment: taking them one at a time would
lose the paragraph they make together."
  (let (ranges)
    (save-excursion
      (goto-char beg)
      (beginning-of-line)
      (while (re-search-forward "^[ \t]*\\(-- [|^]\\|{-\\(?:|\\|\\^\\)\\)" end t)
        (let ((start (match-beginning 1))
              (block (string-prefix-p "{-" (match-string 1))))
          ;; `syntax-ppss' knows the strings a marker may be written in; a
          ;; buffer whose mode has no syntax table of its own still has one
          ;; for `"' and for `\', so it is asked either way.
          (unless (nth 8 (save-excursion (syntax-ppss start)))
            (let ((stop (if block
                          (bragi--haskell-block-end start)
                          (bragi--haskell-line-end start))))
              (when stop
                (push (cons start stop) ranges)
                (goto-char stop)))))))
    (nreverse ranges)))

(defun bragi--haskell-line-text (raw)
  "Return RAW, a run of `--' lines, without the markers that made it one."
  (let ((first t))
    (string-join
     (mapcar (lambda (line)
               (let* ((body (if (string-match "\\`[ \t]*--[ \t]?" line)
                              (substring line (match-end 0))
                              line))
                      (text (if (and first (string-match "\\`[|^][ \t]?" body))
                              (substring body (match-end 0))
                              body)))
                 (setq first nil)
                 text))
             (split-string raw "\n"))
     "\n")))

(defun bragi--haskell-block-text (raw)
  "Return RAW, a `{-| ... -}' block, without the markers around it."
  (let* ((trimmed (string-trim raw))
         (unopened (if (string-match "\\`{-[ \t]*[|^]?" trimmed)
                     (substring trimmed (match-end 0))
                     trimmed))
         (body (if (string-suffix-p "-}" unopened)
                 (substring unopened 0 -2)
                 unopened)))
    (bragi--trim (bragi--dedent body))))

(defun bragi--haskell-text (beg end)
  "Return what the Haddock comment BEG..END says, without its syntax."
  (let ((raw (buffer-substring-no-properties beg end)))
    (if (string-prefix-p "{-" (string-trim-left raw))
      (bragi--haskell-block-text raw)
      (bragi--haskell-line-text raw))))

(defun bragi--haskell-inline (line)
  "Return LINE with Haddock's inline markup read as Markdown.

`@monospaced@' and `'identifier'' are the code they name, and `\"string\"'
is the string literal it names.  Haddock's `/emphasis/' and `__bold__' are
left as they are written: a slash is a slash in a URL as well, and a
rendering that guessed wrong would be worse than one that did not guess."
  (let ((case-fold-search nil))
    (setq line (bragi--replace
                "@\\([^@\n]+\\)@"
                (lambda (match) (format "`%s`" (match-string 1 match)))
                line))
    (setq line (bragi--replace
                "\\(\\`\\|[^[:alnum:]_]\\)'\\([^'\n]+\\)'"
                (lambda (match)
                  (concat (match-string 1 match)
                          "`" (match-string 2 match) "`"))
                line))
    (bragi--replace
     "\"\\([^\"\n]+\\)\""
     (lambda (match) (format "`\"%s\"`" (match-string 1 match)))
     line)))

(defun bragi--haskell-to-markdown (text)
  "Return TEXT, a Haddock comment, as the Markdown to render.

A line of `> code' is a block of code in Haddock and a quotation in
Markdown, and a `>>> expression' is the example a doctest runs, with its
result under it: both are fenced as the Haskell they are.  The rest of the
text is prose, with its inline markup read."
  (let ((out '())
        (code nil)
        (example nil))
    (cl-labels
      ((close-code ()
                   (when code (push "```" out) (setq code nil)))
       (close-example ()
                      (when example (push "```" out) (setq example nil))))
      (dolist (line (split-string (substring-no-properties text) "\n"))
        (cond
          (example
            (if (bragi--blank-p line)
              (progn (close-example) (push "" out))
              (push line out)))
          ((string-match "\\`[ \t]*>>>?[ \t]?\\(.*\\)\\'" line)
           (close-code)
           (push "```haskell" out)
           (setq example t)
           (push (match-string 1 line) out))
          ((string-match "\\`>[ \t]?\\(.*\\)\\'" line)
           (unless code (push "```haskell" out) (setq code t))
           (push (match-string 1 line) out))
          (t (close-code)
            (push (bragi--haskell-inline line) out))))
      (close-code)
      (close-example))
    (bragi--trim (string-join (nreverse out) "\n"))))

(provide 'bragi-haskell)

;;; bragi-haskell.el ends here
