;;; bragi-rust.el --- Rust doc comments, read as documentation -*- lexical-binding: t -*-

;; Copyright © Josep Bigorra <jjbigorra@gmail.com>

;; Author: Josep Bigorra <jjbigorra@gmail.com>
;; URL: https://github.com/jjba23/bragi.el
;; SPDX-License-Identifier: MIT

;;; Commentary:

;; A Rust doc comment is Markdown with scaffolding rustdoc compiles
;; without showing.  This reads it the way rustdoc does: the `///' or `//!' of
;; every line goes, a line of a Rust example that begins with `# ' is the
;; scaffolding and is not shown, ``[`Vec`]'' is the link to the type it names,
;; and a link definition is left to Markdown, which knows to hide it.
;;
;; The run of `///' comments that documents an item is found here too, and so
;; is the `/** ... */' form, which is one comment and not three.

;;; Code:

(require 'bragi-core)

(defun bragi--rust-hidden-line (line)
  "Return LINE, a line of a Rust example, as rustdoc shows it.

A line that starts with `# ' -- or is a `#' with nothing after it, which is
the blank line an example hides -- is compiled but not shown, and a line
that starts with `##' is shown with one hash, which is how an example that
needs a `use' or a `main' is written."
  (cond
    ((string-match "\\`[ \t]*# \\(.*\\)\\'" line) (match-string 1 line))
    ((string-match "\\`[ \t]*##\\(.*\\)\\'" line)
     (concat "#" (match-string 1 line)))
    ((string-match "\\`[ \t]*#[ \t]*\\'" line) "")
    (t line)))

(defun bragi--rust-links (line)
  "Return LINE with rustdoc's intra-doc links as the code they name.

``[`Vec`]'' is a link to the type `Vec'; its brackets are rustdoc's, not
the reader's.  A Markdown link to the web is already a link, and is left
alone."
  (let ((case-fold-search nil))
    ;; A target written in a second bracket, or in parentheses, is where the
    ;; link goes, not what it says; the label is what the reader wants --
    ;; unless the link goes to the web, where the address is the link.
    (setq line (bragi--replace
                "\\[`\\([^`]+\\)`\\]\\[[^]]*\\]"
                (lambda (match) (format "`%s`" (match-string 1 match)))
                line))
    (setq line (bragi--replace
                "\\[`\\([^`]+\\)`\\]\\(([^)]*)\\)"
                (lambda (match)
                  (if (string-match-p "\\`(https?://" (match-string 2 match))
                    (match-string 0 match)
                    (format "`%s`" (match-string 1 match))))
                line))
    (bragi--replace
     "\\[`\\([^`]+\\)`\\]\\(.?\\)"
     (lambda (match)
       (let ((after (match-string 2 match)))
         ;; `after' is "" when the link ends the line, and `aref' on "" is
         ;; an error, not a character to look at.
         (if (and after (not (string-empty-p after))
                  (eql (aref after 0) ?\())
           (match-string 0 match)
           (concat (format "`%s`" (match-string 1 match)) (or after "")))))
     line)))

(defun bragi--rust-to-markdown (text)
  "Turn the Rust doc comment TEXT into Markdown, as rustdoc shows it.

The info string of an example carries its attributes -- `rust,no_run',
`text,ignore' -- which are not the code, and a line of a Rust example
that starts with `#' is the scaffolding rustdoc compiles without
showing.  A line that is only a link definition, ``[`Foo`]: target'',
is rustdoc's bookkeeping and is not shown either."
  (let ((in-code nil) (rust nil) (out '()))
    (dolist (line (split-string (substring-no-properties text) "\n"))
      (cond
        ((string-match "\\`[ \\t]*\\(```+\\)\\(.*\\)\\'" line)
         (setq in-code (not in-code))
         ;; The pieces of the match are read before `string-trim' moves the
         ;; match data, which would make the next `match-string' nil.
         (let ((fence (match-string 1 line))
               (info (string-trim (match-string 2 line))))
           (when in-code
             (setq rust (or (string-empty-p info)
                            (string= "rust" (car (split-string info ","))))))
           (push (if in-code
                   (concat fence (if (string-empty-p info)
                                   ""
                                   (car (split-string info ","))))
                   line)
                 out)))
        (in-code (push (if rust (bragi--rust-hidden-line line) line) out))
        ;; A link definition is left as Markdown writes it: the reference in
        ;; the prose may still point at it, and Markdown knows to hide it.
        ((string-match "\\`[ \\t]*\\[.*\\]:[ \\t]*\\S-" line)
         (push line out))
        (t (push (bragi--rust-links
                  (bragi--html-tags line))
                 out))))
    (bragi--trim (string-join (nreverse out) "\n"))))

(defun bragi--rust-text (beg end)
  "Return the documentation of the Rust doc comment BEG..END.

A line comment loses its `///' or `//!', a block one its `/**' or
`/*!', its ` * ' gutter and its `*/'."
  (let ((raw (buffer-substring-no-properties beg end)))
    (if (string-match "\\`[ \t]*//" raw)
      (bragi--trim
       (string-join
        (mapcar (lambda (line)
                  (if (string-match "\\`[ \t]*//[/!]" line)
                    (string-remove-prefix " "
                                          (substring line (match-end 0)))
                    line))
                (split-string raw "\n"))
        "\n"))
      (let* ((trimmed (string-trim raw))
             (without-open (if (string-match "\\`/\\(?:\\*\\*\\|\\*!\\)" trimmed)
                             (substring trimmed (match-end 0))
                             trimmed))
             (body (string-remove-suffix "*/" without-open)))
        (bragi--trim
         (string-join
          (mapcar (lambda (line)
                    (if (string-match "\\`[ \t]*\\*[ \t]?" line)
                      (substring line (match-end 0))
                      line))
                  (split-string body "\n"))
          "\n"))))))

(defun bragi--rust-ranges (beg end)
  "Return the Rust doc comments overlapping BEG..END as (BEG . END) pairs.

A run of `///' comments documents the item that follows it, a run of
`//!' the module they are written in, and either run is one docstring:
`////' is a plain comment that happens to begin with three slashes, and
is not one.  `/** ... */' and `/*! ... */' are found the way a block
comment is."
  (let (ranges)
    (save-excursion
      (goto-char beg)
      (beginning-of-line)
      (while (re-search-forward "^[ \t]*\\(///\\|//!\\)" end t)
        (let* ((start (match-beginning 1))
               (after (match-end 1))
               (marker (match-string-no-properties 1))
               ;; `syntax-ppss' reads the syntax at START: the same mark
               ;; written inside a string or a block comment is no doc
               ;; comment, and the state says where it is.
               (state (save-excursion (syntax-ppss start)))
               (inside (nth 8 state)))
          ;; A fourth slash, on this line or before the three, makes it a
          ;; plain comment: Emacs' regexp engine has no lookahead to say so.
          (when (and (not (nth 3 state))
                     (or (null inside) (= inside start))
                     (not (eql (char-before start) ?/))
                     (if (string= marker "///")
                       (not (eql (char-after after) ?/))
                       t))
            (let ((stop (line-end-position)))
              ;; The lines that follow it, while they are the same kind of
              ;; doc comment and touch it, are the same docstring.
              (while (and (< stop (point-max))
                          (save-excursion
                            (goto-char (1+ stop))
                            (looking-at "[ \t]*")
                            (let ((at (+ (match-end 0) (length marker))))
                              (and (<= at (line-end-position))
                                   (string= (buffer-substring-no-properties
                                             (match-end 0) at)
                                            marker)
                                   (if (string= marker "///")
                                     (not (eql (char-after at) ?/))
                                     t)))))
                (forward-line 1)
                (setq stop (line-end-position)))
              (push (cons start stop) ranges)
              (goto-char stop))))))
    (save-excursion
      (goto-char beg)
      (beginning-of-line)
      (while (re-search-forward "/\\*\\(?:\\*\\|!\\)" end t)
        (let ((open (match-beginning 0)))
          (when (and (bragi--starts-line-p open)
                     (save-excursion
                       (let ((state (syntax-ppss (+ open 2))))
                         (and (nth 4 state) (= (nth 8 state) open)))))
            (let ((close (save-excursion
                           (goto-char open)
                           (search-forward "*/" nil t))))
              (when close
                (push (cons open close) ranges)
                (goto-char close)))))))
    (sort ranges (lambda (a b) (< (car a) (car b))))))

(provide 'bragi-rust)

;;; bragi-rust.el ends here
