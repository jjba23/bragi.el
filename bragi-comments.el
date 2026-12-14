;;; bragi-comments.el --- Ordinary comments, read as documentation -*- lexical-binding: t -*-

;; Copyright © Josep Bigorra <jjbigorra@gmail.com>

;; Author: Josep Bigorra <jjbigorra@gmail.com>
;; URL: https://github.com/jjba23/bragi.el
;; SPDX-License-Identifier: MIT

;;; Commentary:

;; A comment that is not documentation is still prose, and it is written in
;; the same syntaxes the docstrings are: a `//' or `/* */' comment in Java,
;; Kotlin, Rust, JavaScript or TypeScript is Markdown already (and a Javadoc
;; or rustdoc tag in it still means what it means), and a Scheme `;', a
;; Python or Elixir `#', or the `#' a YAML, Nix, shell or Dockerfile file is
;; written with, is prose, where `@' is an ordinary character.
;;
;; This reads them: the marks of a run of line comments go and the paragraphs
;; they make are laid out, a Scheme or Emacs Lisp line of three semicolons is
;; the section heading it writes, and a `;;;###autoload' cookie, a shebang or a
;; coding cookie is a directive rather than prose.  A comment written after code
;; on its line is left alone.
;;
;; A YAML, Nix, shell or Dockerfile buffer writes comments and no docstring,
;; so its comments are all this package has to read there.  A buffer a
;; tree-sitter parser reads is asked its parse tree before a `#' is believed:
;; the mark a YAML block scalar or a shell here-document holds is the text of
;; a string, and rendering it as a comment would draw the prose of a value.

;;; Code:

(require 'bragi-core)

;; ====== The marks of a comment, by language ======

(defconst bragi--comment-syntax
  '((jvm :line "//" :open "/*" :close "*/" :documented t)
    (rust :line "//" :open "/*" :close "*/" :documented t)
    (javascript :line "//" :open "/*" :close "*/" :documented t)
    (haskell :line "--" :open "{-" :close "-}" :documented t)
    (nix :line "#" :open "/*" :close "*/")
    (scheme :line ";" :open "#|" :close "|#")
    (common-lisp :line ";" :open "#|" :close "|#")
    (python :line "#")
    (elixir :line "#")
    (shell :line "#")
    (yaml :line "#")
    (dockerfile :line "#")
    (elisp :line ";"))
  "How each language begins and ends a comment.

The `:line' key is the mark of a line comment, and `:open' and `:close' the
delimiters of a block one, for the languages that have them.  The
`:documented' key says a language writes documentation comments with
something more -- a third `/', a `|' or a `^' after the marker, a `*' after
the block opener -- which the docstring readers draw and this file leaves
alone: a Nix `/* ... */' is a comment like any other, because no reader of
this package reads a Nix docstring.")

(defun bragi--haddock-run-p (start)
  "Return non-nil when START is a `--' line inside a Haddock run.

Haddock marks the first line of a doc comment and leaves the lines under it
bare: `-- | The first line.' is the documentation, and `--' and `-- the
rest of it' are the same comment.  The reader that draws a doc comment
takes the whole run, so the comment reader must not take the lines under it
for prose of their own."
  (save-excursion
    (goto-char start)
    (let ((found nil)
          (walking t))
      (while (and walking (zerop (forward-line -1)))
        (if (looking-at "[ \t]*--")
          (setq found (looking-at "[ \t]*--[ \t]*[|^]"))
          (setq walking nil)))
      found)))

(defun bragi--documentation-comment-p (start marker)
  "Return non-nil when the comment at START is documentation.

MARKER is the delimiter it begins with: `//' begins one when what follows
is another slash (but not a fourth, which is a plain comment) or a bang,
`/*' when what follows is a star or a bang, and Haskell's `--' or `{-' when
what follows is the `|' or `^' Haddock documents with -- or, for a `--'
line, when the run it belongs to began with one."
  (let ((next (char-after (+ start (length marker)))))
    (pcase marker
           ("//" (if (eql next ?/)
                   (not (eql (char-after (+ start 3)) ?/))
                   (eql next ?!)))
           ("/*" (memq next '(?* ?!)))
           ((or "--" "{-")
            (or (memq next '(?| ?^))
                (and (eql next ?\s)
                     (memq (char-after (+ start (length marker) 1)) '(?| ?^)))
                (and (string= marker "--") (bragi--haddock-run-p start))))
           (_ nil))))

(defun bragi--comment-line (line language)
  "Return (MARKS . BODY) for LINE, a line of a comment of LANGUAGE.

MARKS is how many comment marks begin the line -- the semicolons of a
Scheme or Emacs Lisp comment, the `#' run of a Python one -- and BODY is
what the line says without them.  The line is read once for both answers:
a run of `;;' lines goes on for as long as the comment does, and it is
read on every fontification pass."
  (let* ((start (if (string-match "[^ \t]" line) (match-beginning 0) (length line)))
         (size (length line)))
    (cond
      ((memq language '(scheme elisp common-lisp))
       (let ((index start))
         (while (and (< index size) (eql (aref line index) ?\;))
           (cl-incf index))
         (let ((marks (- index start)))
           (if (zerop marks)
             (cons 0 line)
             (while (and (< index size) (memq (aref line index) '(?\s ?\t)))
               (cl-incf index))
             (cons marks (substring line index))))))
      ;; A JVM or Rust comment loses its `//' and the one space after it, and
      ;; a Haskell one its `--'.
      ((and (memq language '(jvm rust javascript haskell))
            (<= (+ start 2) size)
            (string= (substring line start (+ start 2))
                     (if (eq language 'haskell) "--" "//")))
       (let ((index (+ start 2)))
         (when (and (< index size) (eql (aref line index) ?\s))
           (cl-incf index))
         (cons 0 (substring line index))))
      ;; A Python comment may write its mark twice or more, and the run of
      ;; `#' is the mark of the comment rather than a heading.
      ((and (< start size) (eql (aref line start) ?#))
       (let ((index start))
         (while (and (< index size) (eql (aref line index) ?#))
           (cl-incf index))
         (while (and (< index size) (memq (aref line index) '(?\s ?\t)))
           (cl-incf index))
         (cons 0 (substring line index))))
      (t (cons 0 line)))))

(defun bragi--heading-line-p (line)
  "Return non-nil when LINE is a Markdown heading."
  (string-match-p "\\`#\\{1,6\\} " line))

(defun bragi--comment-text (beg end &optional language)
  "Return the text of the ordinary comment BEG..END, without its marks.

LANGUAGE is the syntax the comment is written in, when the caller has
already asked what it is -- a fontification pass asks once for the whole of
a region -- and is worked out from the buffer when it is not given."
  (let* ((language (or language (bragi--language)))
         (syntax (alist-get language bragi--comment-syntax))
         (line (plist-get syntax :line))
         (raw (buffer-substring-no-properties beg end)))
    (if (string-prefix-p line raw)
      (let* ((parts (mapcar (lambda (one) (bragi--comment-line one language))
                            (split-string raw "\n")))
             (marks (mapcar #'car parts))
             ;; A Guix file writes its whole header with `;;;', and a
             ;; section heading with it too.  The heading is the first line
             ;; of a run only when the run goes on with prose: `;;;' alone
             ;; is the title of a block, and `;;;' on every line is a header.
             (levels (and (memq language '(scheme elisp common-lisp)) marks))
             (headings (and levels
                            (>= (car levels) 3)
                            (or (= 1 (length levels))
                                (cl-some (lambda (n) (< n 3)) (cdr levels)))))
             (out '())
             (index 0))
        (dolist (part parts)
          (let* ((text (cdr part))
                 (heading (and headings (= index 0))))
            (when heading
              (setq text (concat (make-string (max 3 (min 4 (car levels))) ?#)
                                 " " text))
              ;; A heading needs a blank line before it when prose precedes.
              (when out (push "" out)))
            (push text out))
          (cl-incf index))
        (string-join (nreverse out) "\n"))
      (let* ((open (plist-get syntax :open))
             (close (plist-get syntax :close))
             (body (string-remove-suffix close (string-remove-prefix open raw))))
        (bragi--trim
         (string-join
          (mapcar (lambda (one)
                    (if (and (not (memq language '(scheme elisp)))
                             (string-match "\\`[ \t]*\\*[ \t]?" one))
                      (substring one (match-end 0))
                      one))
                  (split-string body "\n"))
          "\n"))))))

(defun bragi--comment-reader (language)
  "Return the reader for an ordinary comment in LANGUAGE.
A JVM, Rust or JavaScript comment is read the way that language's
documentation is, and a Scheme, Common Lisp, Emacs Lisp, Python, Elixir,
Haskell, YAML, Nix, Shell or Dockerfile one as plain prose, where Texinfo's
`@' and JSDoc's `@param' are ordinary characters."
  (if (memq language
            '(scheme common-lisp elisp python elixir javascript haskell
                     yaml nix shell dockerfile))
    'comment
    language))

(defun bragi--comment-cookie-p (start)
  "Return non-nil when the comment that starts at START is a `;;;###' cookie.
`;;;###autoload' tells the byte-compiler to copy the form that follows, and
`;;;###if' and its neighbours guard one; they are directives, not prose."
  (string-prefix-p ";;;###" (buffer-substring-no-properties
                             start (min (point-max) (+ start 7)))))

(defun bragi--comment-directive-p (start language)
  "Return non-nil when the comment at START, in LANGUAGE, is not prose.

An Emacs Lisp `;;;###autoload' cookie is a directive; in Python and in a
shell script, the `#!/usr/bin/env python' the file begins with says how to
run it and the `# -*- coding: utf-8 -*-' beside it how to read it, and
neither is documentation."
  (if (memq language '(python shell))
    (let ((head (buffer-substring-no-properties
                 start (min (point-max) (+ start 4)))))
      (or (string-prefix-p "#!" head)
          (string-prefix-p "# -*" head)))
    (bragi--comment-cookie-p start)))

(defun bragi--comment-mark-p (start)
  "Return non-nil when START is the first character of a comment.

A buffer that a tree-sitter parser reads is asked which node the mark
begins: the `#' a YAML block scalar or a shell here-document holds is the
text of a string, whatever the syntax table makes of the line, and only a
node whose type says `comment' is a comment.  The node the parser answers
with may be the anonymous token the mark is written with -- the `//' of a
Rust comment is two of them -- so the question is asked of the nearest
named node above it.  A buffer no parser reads is left to the
syntax-table questions its caller has already asked."
  (if (and (fboundp 'treesit-node-at) (treesit-parser-list))
    (let ((node (treesit-node-at start)))
      (while (and node (not (treesit-node-check node 'named)))
        (setq node (treesit-node-parent node)))
      (and node (string-match-p "comment" (treesit-node-type node))))
    t))

(defun bragi--comment-ranges (beg end &optional language)
  "Return the ordinary comment runs between BEG and END, one range each.

A run is a line comment, or the line comments written one after another
at the start of their lines: replacing them one by one would lose the
paragraph they make together.  A comment that follows code, and a
documentation comment, are not runs here.

LANGUAGE is the syntax of the buffer, when the caller has already asked what
it is; a fontification pass asks once for the whole of a region."
  (let* ((language (or language (bragi--language)))
         (syntax (alist-get language bragi--comment-syntax)))
    (when (and syntax bragi-comments
               (memq language bragi-comment-languages))
      (save-excursion
        (goto-char (max (point-min)
                        (save-excursion (goto-char beg) (line-beginning-position))))
        (let* ((line (plist-get syntax :line))
               (pattern (concat "^[ \t]*\\(" (regexp-quote line)
                                (if (plist-get syntax :open)
                                  (concat "\\|" (regexp-quote (plist-get syntax :open)))
                                  "")
                                "\\)"))
               (ranges '())
               (run-start nil)
               (run-end nil))
          (while (re-search-forward pattern end t)
            (let* ((start (match-beginning 1))
                   (marker (match-string 1))
                   (finish (save-excursion
                             (goto-char start)
                             (when (forward-comment 1)
                               (skip-chars-backward " \t\n")
                               (point)))))
              (when (and finish (bragi--comment-directive-p start language))
                ;; A directive ends the run it sits in, and is not drawn.
                (when run-start (push (cons run-start run-end) ranges))
                (setq run-start nil)
                (goto-char finish))
              (when (and finish
                         (not (bragi--comment-directive-p start language))
                         ;; A comment mark inside a string, or inside a
                         ;; block comment already being read, is neither.
                         ;; `syntax-ppss' runs `syntax-propertize', which
                         ;; moves point: the checks must not leave it moved,
                         ;; or the loop reads the same comment forever, and
                         ;; the two questions are asked of one state.
                         (save-excursion
                           (let ((state (syntax-ppss start)))
                             (and (not (nth 3 state))
                                  (let ((inside (nth 8 state)))
                                    (or (null inside) (= inside start))))))
                         (bragi--starts-line-p start)
                         (bragi--ends-line-p finish)
                         (bragi--comment-mark-p start)
                         (not (and (plist-get syntax :documented)
                                   (bragi--documentation-comment-p
                                    start marker))))
                (cond
                  ((equal marker line)
                   (if (and run-start
                            (= (save-excursion (goto-char run-end)
                                 (forward-line 1)
                                 (skip-chars-forward " \t")
                                 (point))
                               start))
                     (setq run-end finish)
                     (when run-start (push (cons run-start run-end) ranges))
                     (setq run-start start
                           run-end finish)))
                  (t
                    (when run-start (push (cons run-start run-end) ranges))
                    (setq run-start nil)
                    (push (cons start finish) ranges)))
                (goto-char finish))))
          (when run-start (push (cons run-start run-end) ranges))
          (nreverse ranges))))))

(provide 'bragi-comments)

;;; bragi-comments.el ends here
