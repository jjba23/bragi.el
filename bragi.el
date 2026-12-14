;;; bragi.el --- Render docstrings where they are written -*- lexical-binding: t -*-

;; Copyright © Josep Bigorra <jjbigorra@gmail.com>

;; Author: Josep Bigorra <jjbigorra@gmail.com>
;; URL: https://github.com/jjba23/bragi.el
;; Version: 1.10.1
;; Package-Requires: ((emacs "29.1") (markdown-mode "2.5"))
;; Keywords: docs, convenience, languages
;; SPDX-License-Identifier: MIT

;;; Commentary:

;; A docstring is written in one syntax and read in another.  A Javadoc or
;; KDoc comment is HTML and at-tags around prose; a Scheme docstring is a
;; string literal whose prose is often Texinfo; a Rust doc comment is
;; Markdown with scaffolding rustdoc compiles without showing; a JSDoc
;; comment is Markdown with the at-tags of a signature around it; an Elixir
;; docstring is the Markdown an `@doc' attribute is written with; a Python
;; docstring is reST or the Google or NumPy style, with the fields of a
;; signature spread over it; an Emacs Lisp docstring is a string the reader
;; has to be asked about.  Read as source, all of them are harder than the
;; documentation they carry.
;;
;; Bragi renders them in the buffer they are written in: an overlay with a
;; `display' string replaces the comment or the string while point is
;; elsewhere, and the source comes back the moment point enters it, so
;; editing never sees the rendering and saving never writes it.  What is
;; shown is the documentation as a reader wants it -- prose in the
;; sans-serif family and in italic, signatures and code in the monospace
;; one, headings and links in a colour of their own -- and the syntax
;; around it is read rather than shown:
;;
;;   * a Javadoc/KDoc comment loses its `/**', ` * ' gutter and `*/', its
;;     HTML and `{@code x}'/`{@link Target label}' tags are read as prose
;;     and code, and its `@param'/`@return'/`@throws' blocks become the
;;     sections an IDE puts around them;
;;   * a Scheme docstring loses its quotes, and its Texinfo `@deffn',
;;     `@itemize', `@example', `@code' and `@var' become signatures, lists,
;;     code blocks and inline markup;
;;   * a Rust doc comment loses its `///' or `//!', the `# ' scaffolding of
;;     the examples rustdoc compiles without showing, and the link
;;     definitions rustdoc keeps to itself, leaving the Markdown it is
;;     written in;
;;   * a JSDoc or TSDoc comment loses its `/**', its ` * ' gutter and its
;;     `*/', its HTML and `{@link Target|label}' tags are read as prose and
;;     code, and its `@param {Type} name'/`@returns {Type}'/`@throws {Type}'
;;     blocks become the sections an IDE puts around them, each parameter
;;     with its type and an `@example' fenced as the code it is;
;;   * an Elixir docstring loses the `@doc', `@moduledoc' or `@typedoc'
;;     attribute it is written with and the quotes of the heredoc it is,
;;     leaving the Markdown ExDoc reads: `##' headings, bullet lists and
;;     the code indented under them;
;;   * a Python docstring loses its quotes and its indentation, its reST
;;     field lists and its Google- or NumPy-style sections become the
;;     headings and bullets an IDE shows, its `:class:`Foo`' roles and
;;     ``double backtick'' literals are read as the code they mark, and its
;;     doctests are fenced as the sessions they are;
;;   * an Emacs Lisp docstring is read as the string the reader sees, with
;;     `\[command]' shown as the key that runs it and `foo' quoted the
;;     Emacs way taken as code.
;;
;; The prose is italic in every language.  A docstring is a quotation of the
;; code it documents, and the slope is what says so at a glance; the code,
;; the signatures and the headings stay upright, and emphasis is heavier
;; than the prose around it.  It is also the one choice a reader most often
;; wants back, so `bragi-prose-italic' gives it back: with it nil the prose
;; is drawn in `bragi-prose-upright' -- the same face without the slope --
;; and emphasis in `bragi-emphasis-upright', which is the weight it is
;; either way.
;;
;; The package is one file per thing it knows how to read, and this is the
;; one that draws:
;;
;;   * `bragi-core.el' is what every reader is written with -- the faces,
;;     the customizations, and the text functions: a regexp replacement that
;;     reads a backslash as one, a trim that looks at the ends of a string
;;     rather than over the whole of it, the blank-line squeeze, the long
;;     signature break, the HTML a docstring is written with, and the line
;;     helpers the readers share;
;;   * `bragi-javadoc.el', `bragi-texinfo.el', `bragi-rust.el',
;;     `bragi-jsdoc.el', `bragi-elixir.el', `bragi-elisp.el',
;;     `bragi-python.el' and `bragi-python-doc.el' read one syntax each:
;;     where its docstrings are in a buffer, what text the source writes of
;;     them, and how that text is read into Markdown;
;;   * `bragi-comments.el' reads the comments that are not documentation, in
;;     the syntax of the language they are written in -- `//', `/* */', `;',
;;     `#' -- and reads a YAML, Nix, shell, Dockerfile or configuration
;;     comment as the prose it is;
;;   * this file is the pipeline: the language of a buffer, the Markdown a
;;     docstring is read into, the renderer, the cache, the overlays, the
;;     mode, and the hooks that turn it on.
;;
;; The rendering is a pure function of the docstring's text, cached by that
;; text, so a comment that has not changed is laid out once however often
;; jit-lock asks about it.  Only the docstrings in the region being
;; fontified are looked at, a docstring larger than `bragi-max-size' is
;; left as source, and a rendering that fails leaves the source alone
;; rather than half a document.
;;
;; Reading is linear in the text, in every language: a pass over a buffer
;; looks at the lines the syntax puts a docstring on and skips the rest in
;; one go, and a line is read for what it is before it is ever copied.  A
;; pass that finds the same docstrings as the one before it keeps their
;; overlays instead of making them again, which is what makes a buffer whose
;; text has not changed cost a lookup per docstring.  The cache holds a
;; fixed number of renderings and forgets the oldest when it is full, so a
;; module with more docstrings than that does not re-render itself every
;; time.  Nothing a reader does can end a fontification pass: a docstring
;; that cannot be read is left as source, and an error is reported once
;; rather than on every pass over the same text.
;;
;; `markdown-mode' does the layout: the text is read into Markdown and
;; shown by `gfm-view-mode', so the renderer is asked for once and the
;; answer is what the faces of this package restyle.  Without it nothing is
;; drawn and the source is left alone.
;;
;; Everything a reader might want to change is a customization, in one of
;; three groups: `bragi-reading' (which syntaxes are read, which comments,
;; and what a pass may cost), `bragi-modes' (`bragi-mode-hooks', the major
;; modes the mode turns itself on in) and `bragi-faces' (the six faces a
;; rendered docstring is drawn with, and the two upright ones
;; `bragi-prose-italic' draws the prose and its emphasis with).  `M-x
;; bragi-refresh' draws every buffer again after a change a reader made to
;; what is drawn.  `doc/customizing.md' is the guide to them,
;; `doc/how-it-works.md' the map of what happens to a docstring between the
;; buffer and the overlay, and `doc/readers.md' the reader of each syntax.

;;; Code:

(require 'bragi-core)
(require 'bragi-javadoc)
(require 'bragi-texinfo)
(require 'bragi-rust)
(require 'bragi-jsdoc)
(require 'bragi-elixir)
(require 'bragi-common-lisp)
(require 'bragi-haskell)
(require 'bragi-elisp)
(require 'bragi-python-doc)
(require 'bragi-python)
(require 'bragi-comments)

(defconst bragi-version "1.10.1"
  "The version of this package.")

(defconst bragi--readers
  '((jvm bragi--jvm-ranges bragi--jvm-text bragi--javadoc-to-markdown)
    (scheme bragi--scheme-ranges bragi--scheme-text bragi--scheme-to-markdown)
    (rust bragi--rust-ranges bragi--rust-text bragi--rust-to-markdown)
    (javascript bragi--javascript-ranges bragi--jsdoc-text
                bragi--jsdoc-to-markdown)
    (elixir bragi--elixir-ranges bragi--elixir-text bragi--elixir-to-markdown)
    (common-lisp bragi--common-lisp-ranges bragi--common-lisp-text
                 bragi--common-lisp-to-markdown)
    (haskell bragi--haskell-ranges bragi--haskell-text
             bragi--haskell-to-markdown)
    (python bragi--python-ranges bragi--python-text bragi--python-to-markdown)
    (elisp bragi--elisp-ranges bragi--elisp-text bragi--elisp-to-markdown))
  "How the docstrings of each language are found, read and laid out.

A row is (LANGUAGE RANGES TEXT MARKDOWN): RANGES finds the docstrings of a
region and answers with a list of (BEG . END), TEXT returns the
documentation of one of them, and MARKDOWN turns that text into the Markdown
the renderer lays out.  A language is written here once and read by every
pass of the mode; a language in `bragi-languages' that has no row is left as
source, which is what a reader that is not loaded amounts to.")

(defun bragi--reader (language &optional part)
  "Return the reader of LANGUAGE, or its PART.

PART is `ranges', `text' or `markdown'."
  (let ((row (alist-get language bragi--readers)))
    (when row
      ;; The row is what `alist-get' answered: the key is not in it.
      (if part (nth (pcase part ('ranges 0) ('text 1) ('markdown 2)) row)
        row))))

(defun bragi--normalize (text &optional language)
  "Return TEXT as the Markdown a rendered docstring reads.

LANGUAGE, `jvm', `scheme', `rust', `javascript', `elixir', `common-lisp',
`haskell', `elisp' or `python', is the syntax the buffer writes docstrings
in (see `bragi--language').  With it, a Javadoc or KDoc comment is read as
one however little syntax it uses -- a KDoc of nothing but Markdown still
has its `[references]' read as code -- a Scheme docstring is read as Texinfo
only when it is written as Texinfo, a Rust one is read as Markdown, with
the lines rustdoc compiles without showing and the links it resolves read
the way it reads them, a JavaScript or TypeScript one has its
`@param {Type} name' tags read as the sections an IDE shows, an Elixir one
is Markdown as ExDoc reads it, a Common Lisp one is the prose the standard
says it is, a Haskell one is the Haddock markup read as Markdown, and a
Python one has its field lists and its sections read as the headings and
bullets an IDE shows.
With no LANGUAGE the text itself decides, and anything else passes
through.  The entities a server escaped are turned back into characters
last, after the markup around them has been read, so that `&lt;T&gt;' is
a type and not a tag."
  (let* ((text (substring-no-properties text))
         ;; The languages this package reads with a reader of their own name
         ;; their own markup, and are not asked whether the text is Texinfo
         ;; or Javadoc: a Javadoc comment has had its HTML read already, and
         ;; `@param' in a Python or Emacs Lisp docstring is an ordinary word.
         (own-markup (memq language
                           '(jvm rust javascript elixir common-lisp haskell
                                 comment elisp python)))
         (texinfo (and (not own-markup) (bragi--texinfo-p text)))
         ;; A docstring is written in one syntax or the other, so the text
         ;; has to be asked whether it is Texinfo before it is asked whether
         ;; it is Javadoc: `<B>' is a type parameter, not a bold tag.
         (javadoc (if language (eq language 'jvm)
                    (and (not texinfo) (bragi--javadoc-p text))))
         (markdown (cond (texinfo (bragi--texinfo-to-markdown text))
                         (javadoc (bragi--javadoc-to-markdown text))
                         (language (let ((reader (bragi--reader language 'markdown)))
                                     (if reader (funcall reader text) text)))
                         (t text))))
    (let ((out (bragi--unescape-entities
                ;; A Javadoc comment is not Texinfo and not read as KDoc, but
                ;; its `<pre>' blocks are code, and a signature written in one
                ;; of them is broken the way a Scheme `@example' is: the list
                ;; of languages whose code is already laid out is shorter than
                ;; the one above by `jvm', on purpose.
                (if (and (not (memq language
                                    '(rust javascript elixir common-lisp
                                           haskell comment elisp python)))
                         (or texinfo javadoc (string-match-p "^[ \t]*```" text)))
                  (bragi--break-code markdown)
                  markdown))))
      ;; A `;' comment is prose, and its blank lines are the paragraph
      ;; breaks of the file: one blank line is the paragraph, not three.
      (if (eq language 'comment)
        (bragi--squeeze-blank-lines out)
        out))))

;; ====== Rendering one docstring ======
(defun bragi--prose-face ()
  "Return the face the prose of a rendered docstring is drawn in.

It is `bragi-prose' -- the italic one -- unless `bragi-prose-italic' has
been turned off, in which case it is `bragi-prose-upright', the same face
without the slope."
  (if bragi-prose-italic 'bragi-prose 'bragi-prose-upright))

(defun bragi--emphasis-face ()
  "Return the face emphasised text of a rendered docstring is drawn in.

An emphasis is marked by a slope of its own when the prose around it has
one, and by its weight when the prose is upright: reading it in italics
inside upright prose would be the same emphasis, and reading it in italics
when the reader asked for none would be the choice they turned off."
  (if bragi-prose-italic 'bragi-emphasis 'bragi-emphasis-upright))

(defconst bragi--code-faces
  '(markdown-code-face markdown-inline-code-face markdown-pre-face
                       markdown-table-face markdown-language-keyword-face
                       markdown-language-info-face)
  "The Markdown faces whose text is code.")

(defconst bragi--heading-faces
  '(markdown-header-face markdown-header-face-1 markdown-header-face-2
                         markdown-header-face-3 markdown-header-face-4 markdown-header-face-5
                         markdown-header-face-6 markdown-ts-heading-1 markdown-ts-heading-2
                         markdown-ts-heading-3 markdown-ts-heading-4 markdown-ts-heading-5
                         markdown-ts-heading-6 markdown-ts-setext-heading)
  "The Markdown faces whose text is a heading.")

(defun bragi--face-for (face)
  "Return the face a Markdown run with FACE should be displayed in."
  (let ((faces (if (listp face) face (list face))))
    (cond
      ((cl-some (lambda (candidate) (memq candidate bragi--heading-faces))
                faces)
       'bragi-heading)
      ((cl-some (lambda (candidate) (memq candidate bragi--code-faces))
                faces)
       (cons 'bragi-code
             (cl-remove-if (lambda (candidate)
                             (memq candidate bragi--code-faces))
                           faces)))
      ((memq 'markdown-bold-face faces) 'bragi-strong)
      ((memq 'markdown-italic-face faces) (bragi--emphasis-face))
      ((memq 'markdown-blockquote-face faces) (bragi--emphasis-face))
      ((memq 'markdown-link-face faces) 'bragi-link)
      ((null face) (bragi--prose-face))
      ;; A Markdown face with none of its own -- the bullet of a list, a
      ;; footnote mark -- is prose: left as it is, it would be the one run in
      ;; the fixed-pitch family, and in upright text, in the whole docstring.
      ((cl-every (lambda (candidate)
                   (and (symbolp candidate)
                        (string-prefix-p "markdown-" (symbol-name candidate))))
                 faces)
       (bragi--prose-face))
      (t face))))

(defun bragi--restyle ()
  "Give the Markdown runs of the current buffer the docstring faces."
  (let ((inhibit-read-only t)
        (position (point-min))
        (limit (point-max)))
    (while (< position limit)
      (let ((next (next-single-property-change position 'face nil limit)))
        (put-text-property position next 'face
                           (bragi--face-for
                            (get-text-property position 'face)))
        (setq position next)))))

(defun bragi--only-faces (string)
  "Return STRING with its text and faces, and none of the bookkeeping.

A `display' string found on a run replaces the run, which is how a
Markdown list gets the bullet the Markdown mode draws."
  (let ((pieces '()) (position 0) (size (length string)))
    (while (< position size)
      (let* ((next (or (next-property-change position string size) size))
             (text (substring string position next))
             (display (get-text-property position 'display string))
             (face (get-text-property position 'face string))
             (piece (if (and display (stringp display))
                      display
                      (substring-no-properties text))))
        (when face
          (put-text-property 0 (length piece) 'face face piece))
        (push piece pieces)
        (setq position next)))
    (apply #'concat (nreverse pieces))))

(defun bragi--render-string (text language)
  "Return TEXT, written in LANGUAGE, rendered as a propertized string.

Return nil when there is no renderer or nothing to show."
  (require 'markdown-mode nil t)
  (when (fboundp 'gfm-view-mode)
    (with-temp-buffer
      (insert (bragi--normalize text language))
      (delay-mode-hooks (gfm-view-mode))
      (font-lock-ensure)
      (bragi--restyle)
      (let ((visible (filter-buffer-substring (point-min) (point-max))))
        (unless (string-empty-p visible)
          (bragi--only-faces visible))))))

(defvar bragi--cache (make-hash-table :test #'equal)
  "Rendered docstrings, by everything their rendering was made from.

The key is what `bragi--cache-key' answers: the language, the slant the
prose is drawn with, and the text.  A docstring that has not changed is
rendered once and looked up after that, and the cache is what makes
scrolling a file of them cheap.")

(defvar bragi--cache-order nil
  "The keys of `bragi--cache', newest first.

A docstring that has not changed is rendered once and looked up after
that, and the cache is what makes scrolling a file of them cheap.  It has
a size, so it must forget; forgetting the oldest entry is not the same as
forgetting all of them, which is what a fontification pass over a file
with more docstrings than the cache holds would otherwise cost.

The newest key is at the front, because that is the end a list is added to
in constant time; the ones that go are at the back, and they go an eighth
at a time, which is one walk of the list for the whole of them.")

(defun bragi--cache-key (text language)
  "Return the key TEXT, read as LANGUAGE, is cached under.

It is everything the rendering is a function of: the syntax the text was
read in, the slant the prose is drawn with, and the text itself.  Two
docstrings of the same text read as KDoc and as Scheme are two renderings,
and so is one docstring drawn with `bragi-prose-italic' on and off --
which is why the option is part of the key rather than a reason to empty
the cache."
  (list (or language 'any) bragi-prose-italic text))

(defun bragi--cache-forget (count)
  "Forget the COUNT oldest renderings in `bragi--cache'.

`bragi--cache-order' is newest first, so the entries that go are at its
end: they are looked up there and removed from the table, and the list is
cut where they began, so that the next forget does not walk what is
already gone.  A key the table no longer holds -- a cache a caller emptied
under its order -- takes its place in the walk and nothing else; the
caller that emptied the table is what `bragi--cache-put' answers with the
order going too."
  (let* ((size (length bragi--cache-order))
         (keep (max 0 (- size (min (max count 0) size))))
         (tail (nthcdr keep bragi--cache-order))
         (end (and (> keep 0) (nthcdr (1- keep) bragi--cache-order))))
    (while tail
      (remhash (car tail) bragi--cache)
      (setq tail (cdr tail)))
    (if (null end)
      (setq bragi--cache-order nil)
      (setcdr end nil))))

(defun bragi--cache-put (key value)
  "Put an entry in the cache, under KEY, with VALUE as its rendering.

KEY is what the rendering was made from -- see `bragi--cache-key' -- and
VALUE is the string it produced.  The oldest eighth of the entries goes at
once rather than one at a time: the cache is filled by a pass over a whole
file, so the choice is between one cheap pass over it now and a shift of
the queue on every entry.  A cache that is still full after that -- one
whose order no longer describes it -- is emptied whole, order and all, so
that what is left is a cache again rather than a table that is cleared on
every entry."
  (when (> bragi-cache-size 0)
    (when (>= (hash-table-count bragi--cache) bragi-cache-size)
      (bragi--cache-forget (max 1 (/ bragi-cache-size 8)))
      (when (>= (hash-table-count bragi--cache) bragi-cache-size)
        (clrhash bragi--cache)
        (setq bragi--cache-order nil)))
    (unless (gethash key bragi--cache)
      (push key bragi--cache-order))
    (puthash key value bragi--cache)))

(defun bragi--display (text &optional language)
  "Return the display string for TEXT, rendering and caching it once.

LANGUAGE is part of the key, and so is `bragi-prose-italic': the same text
read as KDoc and as Scheme is two renderings, not one, and so is the same
docstring drawn with the prose sloped and upright.

A rendering that fails is a docstring left as source, and it is reported --
once, by `bragi--report' -- rather than silently not drawn: a layout that
cannot be made is a bug in the renderer, and a bug nobody is told about is a
comment that quietly stops being documentation."
  (let ((key (bragi--cache-key text language)))
    (or (gethash key bragi--cache)
        (let ((rendered (condition-case error
                          (bragi--render-string text language)
                          (error (bragi--report error) nil))))
          (when rendered
            (bragi--cache-put key rendered))
          rendered))))

;; ====== Drawing and clearing the overlays ======
(defun bragi--clear (beg end)
  "Remove the rendered docstring overlays between BEG and END."
  (dolist (overlay (overlays-in beg end))
    (when (overlay-get overlay 'bragi)
      (delete-overlay overlay))))

(defvar-local bragi--reported nil
              "The failures that have been reported in this buffer, by their message.

A reader that fails once fails on every fontification pass over the same
text, and a message on each of them would be worse than the failure.  A
failure is reported the first time it is seen and not again; a failure that
says something else is a failure of its own, and is reported when it
happens, which is what a buffer whose first comment was bad and whose
hundredth is a different bug needs.")

(defconst bragi--reported-limit 32
  "How many distinct failures are remembered in one buffer.

A buffer that fails a hundred different ways is a bug in a reader rather
than a reason for a table in the buffer to grow without end, so the table
is emptied when it is full and the next failure starts it again.")

(defun bragi--report (error)
  "Report ERROR in the echo area, once per buffer and per message.

The text of the message is what is remembered, so that the same failure on
every pass over the same docstring is one line, and a different failure
later is a line of its own."
  (let ((text (error-message-string error)))
    (unless (hash-table-p bragi--reported)
      (setq bragi--reported (make-hash-table :test #'equal)))
    (unless (gethash text bragi--reported)
      (when (>= (hash-table-count bragi--reported) bragi--reported-limit)
        (clrhash bragi--reported))
      (puthash text t bragi--reported)
      (message "bragi: %s" text))))

(defvar-local bragi--generation 0
              "The number the docstrings of the last fontification pass were drawn with.

A pass draws the docstrings it finds and then removes the ones left over
from an earlier pass; an overlay that is drawn again is the same overlay,
so that a buffer whose text has not changed is not rebuilt every time
jit-lock asks about a region of it.  The number is the buffer's own: a pass
over one buffer says nothing about the overlays of another.")

(defun bragi--clear-stale (beg end)
  "Remove the overlays between BEG and END that this pass did not draw."
  (dolist (overlay (overlays-in beg end))
    (when (and (overlay-get overlay 'bragi)
               (/= (or (overlay-get overlay 'bragi-generation) -1)
                   bragi--generation))
      (delete-overlay overlay))))

(defun bragi--overlay-at (beg end)
  "Return the docstring overlay that covers exactly BEG..END, or nil."
  (cl-find-if (lambda (overlay)
                (and (overlay-get overlay 'bragi)
                     (= (overlay-start overlay) beg)
                     (= (overlay-end overlay) end)))
              (overlays-in beg end)))

(defun bragi--draw (beg end &optional comment language)
  "Draw the docstring BEG..END in place, unless point is inside it.
With COMMENT, BEG..END is an ordinary comment, read with the reader
`bragi--comment-reader' gives its language.  LANGUAGE is the syntax of the
buffer, when the caller has already asked what it is: a pass asks once for
the whole of a region rather than once for every docstring in it, and the
answer is the same for all of them."
  (unless (or (<= beg (point) end)
              (> (- end beg) bragi-max-size)
              (not (bragi--starts-line-p beg))
              (not (bragi--ends-line-p end)))
    (let* ((language (or language (bragi--language)))
           (reader (if comment (bragi--comment-reader language) language))
           ;; A docstring whose text cannot be read is left as source: one
           ;; comment that defeats the reader is no reason to lose the
           ;; rendering of the ones around it, and none at all to lose a
           ;; fontification pass.  The failure is reported -- once, by
           ;; `bragi--report' -- rather than swallowed: a reader that cannot
           ;; read is a bug, and a bug nobody is told about is a rendering
           ;; that quietly never happens.
           (text (condition-case error
                   (if comment
                     (let ((text (bragi--comment-text beg end language)))
                       ;; An Emacs comment quotes a symbol the way its
                       ;; docstrings do.
                       (if (eq language 'elisp)
                         (bragi--elisp-to-markdown text)
                         text))
                     (let ((reader (bragi--reader language 'text)))
                       (when reader (funcall reader beg end))))
                   (error (bragi--report error) nil))))
      (when (and text (not (string-empty-p (bragi--trim text))))
        (let ((display (bragi--display text reader)))
          (when (and display (not (string-empty-p display)))
            (let* ((indent (save-excursion (goto-char beg) (current-column)))
                   (rendered (bragi--indent display indent))
                   (overlay (bragi--overlay-at beg end)))
              (unless overlay
                (setq overlay (make-overlay beg end nil t nil))
                (overlay-put overlay 'bragi t)
                (overlay-put overlay 'evaporate t))
              ;; A docstring that says what it said last time keeps the
              ;; overlay it had: only what point is not on is shown, and
              ;; showing it again would be the same string in a new overlay.
              (unless (equal (overlay-get overlay 'display) rendered)
                (overlay-put overlay 'display rendered))
              (overlay-put overlay 'bragi-generation bragi--generation))))))))

(defun bragi--fontify (beg end)
  "Draw the docstrings that overlap BEG..END, and remove those that are gone.

This is what `jit-lock' calls, so it must not signal: an error thrown from
it would leave the buffer half fontified and report itself on every pass.
A failure is reported once per message and the text is left as source.

The language of the buffer is asked once, here, and handed to every
docstring and comment the region holds: a buffer has one syntax, and asking
which one it is for every docstring of it is work a pass does not need to do
twice."
  (let ((language (bragi--language)))
    (when language
      (with-silent-modifications
        (setq bragi--generation (1+ bragi--generation))
        (condition-case error
          (progn
            (when (memq language bragi-languages)
              (let ((reader (bragi--reader language 'ranges)))
                (when reader
                  (dolist (range (funcall reader beg end))
                    (bragi--draw (car range) (cdr range) nil language)))))
            (dolist (range (bragi--comment-ranges beg end language))
              (bragi--draw (car range) (cdr range) t language)))
          (error (bragi--report error)))
        ;; A comment edited back to `/*', or a string edited out of the body
        ;; of a definition, is no docstring any more: what this pass did not
        ;; draw is what no longer belongs to the buffer.
        (bragi--clear-stale beg end)))))

;; ====== Following point ======
(defvar-local bragi--open nil
              "The (BEG . END) markers of the docstring whose source is showing, or nil.")

(defun bragi--overlay-at-point ()
  "Return the rendered docstring overlay at point, or nil."
  (cl-find-if (lambda (overlay) (overlay-get overlay 'bragi))
              (overlays-at (point))))

(defun bragi--range-at-point ()
  "Return the (BEG . END) of the docstring point is in, or nil."
  (or (and bragi--open
           (<= (car bragi--open) (point))
           (<= (point) (cdr bragi--open))
           bragi--open)
      (when-let* ((overlay (bragi--overlay-at-point)))
                 (cons (overlay-start overlay) (overlay-end overlay)))))

(defun bragi--follow ()
  "Show the source of the docstring point is in, and draw the one it left."
  (let ((range (bragi--range-at-point)))
    (unless (and range bragi--open
                 (= (car range) (car bragi--open))
                 (= (cdr range) (cdr bragi--open)))
      (when bragi--open
        (bragi--draw (car bragi--open)
                     (cdr bragi--open)))
      (when range
        (bragi--clear (car range) (cdr range)))
      (setq bragi--open
            (and range (cons (copy-marker (car range))
                             (copy-marker (cdr range) t)))))))

;; ====== Drawing the whole thing again ======
(defun bragi-refresh ()
  "Draw every docstring again, in every buffer `bragi-mode' is on in.

A rendering is kept by everything it was made from -- the syntax, the text,
and the slant the prose is drawn with -- so a reader who changes one of the
variables that decides what is drawn is asking for renderings that were made
before the change to be forgotten, and for the buffers that hold them to be
fontified again.  `bragi-prose-italic' does this by itself when it is set;
this is the same command for a reader who wants it done by hand, or for one
who has been adding to the cache from a Lisp form of their own.

A face a reader changed with `M-x customize-face' needs none of it: the face
of a run is resolved when the text is drawn on the screen, not when the
rendering is made."
  (interactive)
  (clrhash bragi--cache)
  (setq bragi--cache-order nil)
  (dolist (buffer (buffer-list))
    (with-current-buffer buffer
      (when (bound-and-true-p bragi-mode)
        (save-restriction
          (widen)
          (bragi--clear (point-min) (point-max)))
        (setq bragi--open nil)
        (font-lock-flush)))))

(defun bragi--italic-set (_symbol new-value operation &rest _)
  "Draw the prose of a rendered docstring again when NEW-VALUE changes it.

This is the watcher on `bragi-prose-italic', and the first argument is the
variable it was put on, which is not read here.  OPERATION is what is being
done to the variable: only `set' redraws, because a `let' is a binding
rather than a change to what the option says, and a reader who binds it is
asking what the option does, which the drawing of that binding answers.  The
watch function is called before the value is installed, so the drawing is
done under the value it is about to be."
  (when (eq operation 'set)
    (let ((bragi-prose-italic new-value))
      (bragi-refresh))))

(add-variable-watcher 'bragi-prose-italic #'bragi--italic-set)

;; ====== The mode ======
;;

;;;###autoload
(define-minor-mode bragi-mode
  "Render the docstrings of this buffer where they are written.

A Javadoc or KDoc comment is shown as the documentation it is: prose in
the sans-serif family and in italic, code and signatures in the monospace
one, headings and links in the palette's colours, with the comment's own
delimiters and gutter out of the way.  A Scheme docstring is read the same
way, with its Texinfo commands turned into the markup they stand for, and
a Rust one keeps the Markdown it is written in, without the `///' and the
scaffolding rustdoc hides.  A JSDoc comment in JavaScript or TypeScript is
read the way an IDE reads it -- its `@param {Type} name', `@returns {Type}'
and `@throws {Type}' blocks become the sections around a signature, each
parameter with its type, and an `@example' is fenced as the code it is --
an Elixir docstring is the Markdown its `@doc' and `@moduledoc' are
written with, which is what ExDoc reads -- and a Python docstring is read
in the style its project writes it in -- reST, Google or NumPy: its
`:param x:' fields and its `Args:' sections become the headings and
bullets an IDE shows, and a doctest is fenced as the session with the
interpreter it is.

An ordinary comment is read with the same reader: the `//', `/* */', `;'
and `#' marks go, its Markdown, lists, `code' and headings are laid out,
and a Scheme line of three semicolons is the section heading it writes.  A
YAML, Nix, shell, Dockerfile or configuration file writes comments and no
docstring, so its comments are all it has and all it shows -- a `#' run, a
Nix `/* ... */', the `;' of a Windows ini or the `!' of an X resource file
-- and the shebang a script begins with is left as the directive it is.
What is read is `bragi-languages' and, for comments, `bragi-comments'
and `bragi-comment-languages'; the faces are the `bragi-*' ones, and the
size and cache are the two customizations above.  What point is on shows its
source, so editing never sees the rendering.  The prose is italic unless
`bragi-prose-italic' says otherwise, and `M-x bragi-refresh' draws every
buffer again after a change a reader made to what is drawn.

The modes it turns itself on in are `bragi-mode-hooks': add a major mode's
hook to that list to have it read there, or turn it on in one buffer with
`M-x bragi-mode'.  `M-x customize-group' on `bragi' gathers the three
groups -- `bragi-reading', `bragi-modes' and `bragi-faces' -- in one place."

  :lighter nil
  (if bragi-mode
    (progn
      (jit-lock-register #'bragi--fontify)
      (add-hook 'post-command-hook #'bragi--follow nil t)
      (font-lock-flush))
    (jit-lock-unregister #'bragi--fontify)
    (remove-hook 'post-command-hook #'bragi--follow t)
    (bragi--clear (point-min) (point-max))
    ;; The markers of the docstring whose source was showing are detached:
    ;; a buffer turned off and on again starts with nothing open.
    (when bragi--open
      (set-marker (car bragi--open) nil)
      (set-marker (cdr bragi--open) nil))
    (setq bragi--open nil
          bragi--reported nil)))

(defun bragi--enable ()
  "Turn on `bragi-mode' in this buffer."
  (bragi-mode 1))

(defcustom bragi-mode-hooks
  '(java-mode-hook java-ts-mode-hook kotlin-mode-hook kotlin-ts-mode-hook
                   scheme-mode-hook scheme-ts-mode-hook rust-mode-hook rust-ts-mode-hook
                   js-mode-hook js-ts-mode-hook js2-mode-hook rjsx-mode-hook
                   typescript-mode-hook typescript-ts-mode-hook tsx-ts-mode-hook
                   yaml-mode-hook yaml-ts-mode-hook nix-mode-hook nix-ts-mode-hook
                   sh-mode-hook bash-ts-mode-hook dockerfile-mode-hook
                   dockerfile-ts-mode-hook conf-mode-hook makefile-mode-hook
                   cmake-mode-hook cmake-ts-mode-hook toml-mode-hook
                   toml-ts-mode-hook css-mode-hook css-ts-mode-hook
                   scss-mode-hook lua-mode-hook lua-ts-mode-hook
                   ruby-mode-hook ruby-ts-mode-hook perl-mode-hook
                   cperl-mode-hook sql-mode-hook python-mode-hook
                   python-ts-mode-hook elixir-mode-hook elixir-ts-mode-hook
                   lisp-mode-hook haskell-mode-hook haskell-ts-mode-hook
                   emacs-lisp-mode-hook lisp-interaction-mode-hook
                   emacs-lisp-ts-mode-hook)
  "The mode hooks `bragi-mode' turns itself on in.

A hook is here when its major mode writes a syntax `bragi--language' knows:
one of `bragi-languages', or one of the comment-only languages of
`bragi-comment-languages'.  Leave one out and its buffers are left as
source.

A major mode that is not here -- one of your own, or one this package has
never seen -- is turned on by hand, with the one line every entry above is:
`(add-hook \\='my-mode-hook #\\='bragi-mode)', written where you keep your
configuration, which is all any entry in this list does.

The change is for the buffers opened after it; a buffer that is already
open keeps the mode it was given, and `M-x bragi-mode' turns it off there.

It is the one list a reader changes to say where bragi is on, and it can be
set the way any variable is -- `M-x customize-variable', a `setq' in your
configuration, or `custom-set-variables' from a custom file -- because what
the change does to the hooks is a variable watcher rather than a
Customize-only setter."
  :type '(repeat symbol)
  :group 'bragi-modes)

(defun bragi--mode-hooks-set (symbol new-value operation &rest _)
  "Move the enabling from SYMBOL's old hooks to those of NEW-VALUE.

This is the watcher on `bragi-mode-hooks'.  OPERATION is what is being done
to the variable: only `set' moves the hooks, because a `let' is a binding
rather than a change to what the list says, and a reader who binds it is
asking what a change would do rather than making one.  The watch function is
called before the value is installed, so the hooks to take the mode out of
are still the ones SYMBOL answers with."
  (when (eq operation 'set)
    (dolist (hook (symbol-value symbol))
      (remove-hook hook #'bragi--enable))
    (dolist (hook new-value)
      (add-hook hook #'bragi--enable))))

(add-variable-watcher 'bragi-mode-hooks #'bragi--mode-hooks-set)

(dolist (hook bragi-mode-hooks)
  (add-hook hook #'bragi--enable))

(provide 'bragi)

;;; bragi.el ends here
