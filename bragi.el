;;; bragi.el --- Render docstrings and comments where they are written -*- lexical-binding: t -*-

;; Copyright © Josep Bigorra <jjbigorra@gmail.com>

;; Author: Josep Bigorra <jjbigorra@gmail.com>
;; URL: https://github.com/jjba23/bragi.el
;; Version: 1.1.0
;; Package-Requires: ((emacs "29.1") (markdown-mode "2.5"))
;; Keywords: docs, convenience, languages
;; SPDX-License-Identifier: MIT

;;; Commentary:

;; A docstring is written in one syntax and read in another.  A Javadoc or
;; KDoc comment is HTML and at-tags around prose; a Scheme docstring is a
;; string literal whose prose is often Texinfo; a Rust doc comment is
;; Markdown with scaffolding rustdoc compiles without showing; a Python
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
;; than the prose around it.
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

;;; Code:

(require 'cl-lib)
(require 'subr-x)

(defgroup bragi nil
  "Docstrings and comments, rendered in place."
  :group 'text
  :prefix "bragi-")

(defconst bragi-version "1.1.0"
  "The version of this package.")

(defcustom bragi-max-size 20000
  "Largest docstring, in characters, that is rendered.
A larger one is left as source: a documentation comment is not a place
where a layout pass should be allowed to take a noticeable amount of time."
  :type 'natnum
  :group 'bragi)

(defcustom bragi-cache-size 512
  "How many rendered docstrings are kept.
The cache is by text, so the entries are whole rendered documents; a
project that changes its comments often would otherwise keep every version
of every comment read this session.  A file may hold more docstrings than
this -- a library module holds a hundred and more -- and the entry that is
forgotten is the oldest one, so that a pass over such a file renders what
does not fit and looks up the rest."
  :type 'natnum
  :group 'bragi)

(defcustom bragi-languages '(jvm scheme rust elisp python)
  "The docstring syntaxes this renders.
`jvm' is Java and Kotlin, `scheme' is Scheme and Guile, `rust' is Rust,
`elisp' is Emacs Lisp, and `python' is Python.  A language left out is left
as source, with its comments still read when `bragi-comments' says so."
  :type '(set (const jvm) (const scheme) (const rust) (const elisp)
              (const python))
  :group 'bragi)

(defcustom bragi-comments t
  "Render ordinary comments as well as docstrings.
A comment that is not documentation -- a `//' run, a `/* ... */' block,
a Scheme `;' run, a Python `#' run -- is shown as the Markdown it is
written in, with the same faces and the same readers: prose in italic,
`code' and fenced examples in the monospace face, lists and headings laid
out.  A comment that follows code on its line is left alone, and so is a
documentation comment, which the docstring readers draw."
  :type 'boolean
  :group 'bragi)

(defcustom bragi-comment-languages '(jvm scheme rust elisp python)
  "The languages whose ordinary comments are rendered.
Only read when `bragi-comments' is non-nil; a language left out
keeps its comments as source."
  :type '(set (const jvm) (const scheme) (const rust) (const elisp)
              (const python))
  :group 'bragi)

(defconst bragi-signature-width 80
  "Width at which a long signature in a rendered docstring is broken.")

;;
;; ====== The faces a rendered docstring reads with ======
;;
;; Each face inherits one the palette already paints -- the prose family,
;; the monospace one, a heading's colour, a link -- so a rendered docstring
;; changes with the theme like the text around it, and nothing here is a
;; colour of its own.

(defface bragi-prose '((t :inherit (variable-pitch italic)))
  "Face of the prose of a rendered docstring.

The prose is italic in every language this reads, and the code, the
signatures and the headings are not: a quotation of the documentation,
set apart from the code it documents.")

(defface bragi-code '((t :inherit fixed-pitch))
  "Face of the code and signatures of a rendered docstring.")

(defface bragi-heading
  '((t :inherit (variable-pitch font-lock-function-name-face) :weight bold))
  "Face of a heading in a rendered docstring.")

(defface bragi-strong '((t :inherit (variable-pitch bold) :slant normal))
  "Face of strong text in a rendered docstring.

Upright, because the prose around it is already italic.")

(defface bragi-emphasis '((t :inherit (variable-pitch italic bold)))
  "Face of emphasised text in a rendered docstring.

Bold, because the prose around it is already italic.")

(defface bragi-link '((t :inherit (variable-pitch link)))
  "Face of a link in a rendered docstring.")

;;
;; ====== HTML entities ======
;;

(defconst bragi--entities
  '(("&nbsp;" . " ") ("&lt;" . "<") ("&gt;" . ">") ("&quot;" . "\"")
    ("&apos;" . "'") ("&hellip;" . "…") ("&ndash;" . "–")
    ("&mdash;" . "—") ("&lsquo;" . "‘") ("&rsquo;" . "’")
    ("&ldquo;" . "“") ("&rdquo;" . "”") ("&times;" . "×")
    ("&middot;" . "·") ("&copy;" . "©") ("&reg;" . "®")
    ("&amp;" . "&"))
  "The HTML entities Javadoc writes that have a plain character.

`&amp;' is last on purpose: unescaping it first would turn `&amp;lt;' into
`&lt;' and then into a `<', which is not what the documentation said.")

(defun bragi--unescape-entities (text)
  "Return TEXT with the HTML entities documentation uses turned into characters."
  (let ((text (bragi--replace
               "&#x\\([0-9a-fA-F]+\\);\\|&#\\([0-9]+\\);"
               (lambda (match)
                 (let ((hex (match-string 1 match)))
                   (let ((code (string-to-number (or hex (match-string 2 match))
                                                 (if hex 16 10))))
                     (if (and (> code 0) (< code #x110000))
                         (char-to-string code)
                       match))))
               text)))
    (dolist (entity bragi--entities)
      (setq text (string-replace (car entity) (cdr entity) text)))
    text))

(defun bragi--blank-p (line)
  "Return non-nil when LINE holds nothing but whitespace.

`string-trim' is not used for this: it looks for the whitespace at the end
of the line with a regexp, which costs a pass over the whole of it, and the
reader asks whether a line is blank for every line of every docstring."
  (string-match-p "\\`[ \t\n\r]*\\'" line))

(defun bragi--one-line (text)
  "Return TEXT with its runs of whitespace, newlines included, as one space."
  (replace-regexp-in-string "[ \t\n]+" " " (string-trim text)))

(defun bragi--trim (text)
  "Return TEXT without the whitespace at its two ends.

`string-trim' looks for the whitespace at the end of the string with a
regexp, which costs a pass over the whole of it even when there is none;
a docstring is trimmed on every pass of the reader, and a docstring may be
long.  The whitespace a line ends with, on the other hand, is one character
or two, so walking back from the end is what the shape of the text makes
cheap."
  (let* ((size (length text))
         (start (if (string-match "[^ \t\n\r]" text) (match-beginning 0) size))
         (end size))
    (while (and (> end start)
                (memq (aref text (1- end)) '(?\s ?\t ?\n ?\r)))
      (cl-decf end))
    (if (and (zerop start) (= end size))
        text
      (substring text start end))))

(defun bragi--replace (regexp rep text)
  "Replace REGEXP by REP in TEXT, inserting what REP returns as it is.

REP is a function of the whole match, and what it returns is inserted as
written.  `replace-regexp-in-string' reads a backslash in a replacement
-- including one that a replacement function returns -- as the start of
an escape, and the documentation read here is full of backslashes.

A match that is empty takes one character with it, so that the loop ends."
  (let ((out '()) (start 0) (limit (length text)))
    (while (and (< start limit) (string-match regexp text start))
      (let ((beg (match-beginning 0))
            (end (match-end 0)))
        (push (substring text start beg) out)
        ;; The callback reads its groups with `match-string', whose positions
        ;; are those of the match in TEXT; matching the matched text again
        ;; puts them where the callback's own string has them.
        (let ((matched (match-string 0 text)))
          (string-match regexp matched)
          (push (funcall rep matched) out))
        (if (= beg end)
            (progn (push (substring text beg (min limit (1+ beg))) out)
                   (setq start (min limit (1+ beg))))
          (setq start end))))
    (push (substring text start) out)
    (apply #'concat (nreverse out))))

;;
;; ====== Texinfo becomes Markdown ======
;;

(defconst bragi--texinfo-commands
  '("code" "var" "samp" "example" "lisp" "smallexample" "smalllisp" "verbatim"
    "deffn" "deffnx" "defun" "defmac" "defspec" "defvar" "defopt" "defvr" "deftp"
    "deftypefn" "deftypefun" "deftypevr" "deftypemethod" "deftypevar"
    "deftypeop" "emph" "dfn" "cite" "strong" "b" "i" "t" "r" "w" "sc"
    "math" "acronym" "file" "command" "option" "env" "kbd" "key" "xref"
    "ref" "pxref" "uref" "url" "indicateurl" "dots" "result" "print"
    "error" "expansion" "point" "table" "itemize" "enumerate" "item"
    "itemx" "heading" "subheading"
    ;; Scribble, the Texinfo-like syntax Racket docstrings are written in.
    "racket" "tt" "italic" "bold" "tech" "secref" "hash-lang" "literal"
    "litchar")
  "The commands that mark a docstring as Texinfo or Scribble.")

(defconst bragi--texinfo-re
  (concat "\\(?:\\`\\|[^[:alnum:]_{@-]\\)@\\(?:"
          (regexp-opt bragi--texinfo-commands) "\\)\\b")
  "Texinfo and Scribble commands that mark a docstring as written in them.

The character before the at-sign must not be a letter, a digit, `{', `@'
or a hyphen: `{@code x}' is Javadoc's inline tag, not Texinfo's
`@code{x}', and `bug-libtool@example.com' is an address, not an
`@example'.")

(defconst bragi--javadoc-re
  (concat "\\(?:{@\\(?:code\\|link\\|linkplain\\|literal\\|value\\|inheritDoc"
          "\\|docRoot\\|snippet\\)"
          "\\|</?\\(?:p\\|br\\|code\\|pre\\|b\\|i\\|em\\|strong\\|ul\\|ol"
          "\\|li\\|a\\|h[1-6]\\)\\b"
          "\\|^[ \t]*@\\(?:param\\|return\\|returns\\|throws\\|exception\\|see"
          "\\|since\\|author\\|version\\|deprecated\\|sample\\|receiver"
          "\\|property\\|constructor\\)\\b\\)")
  "Javadoc and KDoc syntax that is not Markdown.")

(defun bragi--texinfo-p (text)
  "Return non-nil when TEXT is a Texinfo docstring."
  (let ((case-fold-search nil))
    (and (string-match-p bragi--texinfo-re text) t)))

(defun bragi--javadoc-p (text)
  "Return non-nil when TEXT is written as Javadoc or KDoc.

The test is case-sensitive on purpose: `<B>' in a Java signature is a type
parameter, and reading it as the HTML bold tag would eat it."
  (and (not (bragi--texinfo-p text))
       (string-match-p bragi--javadoc-re text)
       t))

(defconst bragi--texinfo-definitions
  '("deffn" "deffnx" "defun" "defmac" "defspec" "defvar" "defopt" "defvr"
    "deftp" "deftypefn" "deftypefun" "deftypevr" "deftypemethod"
    "deftypevar" "deftypeop")
  "The Texinfo commands that begin a definition line.")

(defun bragi--texinfo-definition-arguments (string)
  "Split STRING, the arguments of a Texinfo definition, into its parts.

Return (QUALIFIERS NAME ARGS): QUALIFIERS are the leading brace groups --
the category of a `@deffn', the type of a `@deftypefun' -- NAME is the
first token that is not one, and ARGS is what is left of the line."
  (let ((qualifiers '())
        (rest (string-trim string)))
    (while (string-match "\\`{\\([^}]*\\)}[ \t]*" rest)
      (push (match-string 1 rest) qualifiers)
      (setq rest (substring rest (match-end 0))))
    (when (string-match "\\`\\(\\S-+\\)[ \t]*\\(.*\\)\\'" rest)
      (list (nreverse qualifiers) (match-string 1 rest) (match-string 2 rest)))))

(defconst bragi--texinfo-inline-commands
  '(("code" . "`") ("samp" . "`") ("command" . "`") ("file" . "`")
    ("option" . "`") ("env" . "`") ("kbd" . "`") ("key" . "`")
    ("t" . "`") ("var" . "*") ("emph" . "*") ("dfn" . "*") ("cite" . "*")
    ("i" . "*") ("strong" . "**") ("b" . "**")
    ;; Texinfo commands whose text is all there is to show.
    ("r" . "") ("w" . "") ("sc" . "") ("math" . "")
    ;; Scribble's own names for the same two kinds.
    ("racket" . "`") ("tt" . "`") ("literal" . "`") ("litchar" . "`")
    ("italic" . "*") ("tech" . "*") ("secref" . "`") ("bold" . "**")
    ("hash-lang" . "") ("smaller" . "") ("larger" . ""))
  "The inline commands of Texinfo and Scribble, and what each stands for.")

(defconst bragi--texinfo-argument-commands
  (append (mapcar #'car bragi--texinfo-inline-commands)
          '("acronym" "ref" "xref" "pxref" "uref" "url" "indicateurl"))
  "The Texinfo and Scribble commands that hold their text in one argument.

`@dots{}' and its neighbours stand for a character rather than for the
text in their braces, so they are not here: unwrapping them would leave
nothing to show.")

(defconst bragi--texinfo-symbols
  '(("@dots{}" . "…") ("@result{}" . "⇒") ("@print{}" . "⊣")
    ("@error{}" . "error→") ("@expansion{}" . "↦") ("@point{}" . "∗")
    ("@equiv{}" . "≡") ("@minus{}" . "−") ("@leq{}" . "≤")
    ("@geq{}" . "≥") ("@nbsp{}" . " ") ("@tie{}" . " "))
  "The Texinfo commands that stand for a character rather than for markup.

`@result{}' is in every Guile transcript, inside an `@example' as well as
outside it, so this is applied to a code block as well as to prose.")

(defun bragi--texinfo-symbols-in (text)
  "Return TEXT with the Texinfo commands that stand for a character replaced."
  (dolist (pair bragi--texinfo-symbols text)
    (setq text (string-replace (car pair) (cdr pair) text))))

(defun bragi--texinfo-quotes (text)
  "Return TEXT with Texinfo's ``double'' and `single' quotes read as quotes.

Guix writes the code inside them, so the quotes are read before the
commands: ``it'' is a quotation and `@code{x}' a quotation of code, not
a stray backtick left in the prose."
  (let ((case-fold-search nil))
    (setq text (bragi--replace
                "``\\([^']*\\)''"
                (lambda (match) (format "\u201c%s\u201d" (match-string 1 match)))
                text))
    (bragi--replace
     "`\\([^`']*\\)'"
     (lambda (match) (format "\u201c%s\u201d" (match-string 1 match)))
     text)))

(defun bragi--texinfo-balanced (text)
  "Return TEXT with the inline commands whose argument nests braces read.

`@code{#{...}#}' and `@code{{\"ok\":false,...}}' hold the braces of the
text they mark, which the simple passes cannot count; the argument is
taken to its matching brace and the braces stay in the code.  A command
whose argument holds none is left to those passes, which read nested
commands inside out."
  (let ((case-fold-search nil)
        (position 0)
        (out '()))
    (while (string-match "@\\([a-zA-Z-]+\\){" text position)
      (let* ((name (match-string 1 text))
             (open (match-end 0))
             (pair (assoc-string name bragi--texinfo-inline-commands))
             (depth 0)
             (index open)
             (end nil))
        (if (not pair)
            (progn (push (substring text position open) out)
                   (setq position open))
          (while (and (< index (length text)) (null end))
            (pcase (aref text index)
              (?{ (cl-incf depth))
              (?} (if (zerop depth) (setq end index) (cl-decf depth))))
            (cl-incf index))
          (if (or (null end) (not (string-match-p "[{}]" (substring text open end))))
              (progn (push (substring text position open) out)
                     (setq position open))
            (push (substring text position (match-beginning 0)) out)
            (push (concat (cdr pair) (substring text open end) (cdr pair)) out)
            (setq position (1+ end))))))
    (push (substring text position) out)
    (apply #'concat (nreverse out))))

(defun bragi--texinfo-inline (text)
  "Turn the inline Texinfo and Scribble commands of TEXT into Markdown.

Both the braces Texinfo writes and the brackets Scribble writes are read,
which is why `@code{x}' and `@racket[x]' both become code.  The pass is
repeated, so `@code{@var{x}}' is turned inside out instead of left half
done, and a command whose brace is never closed is closed at the end of
the line rather than left as `@code{' in the prose."
  (let ((case-fold-search nil) (passes 0) (before nil))
    ;; The quotes are read before the commands they hold, and the commands
    ;; whose argument nests braces before the passes that cannot count them.
    (setq text (bragi--texinfo-balanced text))
    (setq text (bragi--texinfo-quotes text))
    (while (and (not (equal text before)) (< passes 4))
      (setq before text
            passes (1+ passes))
      (dolist (pair bragi--texinfo-inline-commands)
        (dolist (argument '("{\\([^{}]*\\)}" "\\[\\([^][{}]*\\)\\]"))
          (setq text (bragi--replace
                      (concat "@" (car pair) argument)
                      (lambda (match)
                        (concat (cdr pair) (match-string 1 match) (cdr pair)))
                      text)))))
    (setq text (bragi--replace
                "@acronym{\\([^,}]*\\)[^}]*}"
                (lambda (match) (match-string 1 match)) text))
    (setq text (bragi--replace
                "@\\(p?x?ref\\){\\([^},]*\\)[^}]*}"
                (lambda (match)
                  (let ((name (string-trim (match-string 2 match))))
                    (pcase (match-string 1 match)
                      ("pxref" (format "see “%s”" name))
                      ("xref" (format "See “%s”" name))
                      (_ (format "“%s”" name)))))
                text))
    (setq text (bragi--replace
                "@uref{\\([^},]*\\)[ \t]*,[ \t]*\\([^}]*\\)}"
                (lambda (match)
                  (format "[%s](%s)" (match-string 2 match) (match-string 1 match)))
                text))
    (setq text (bragi--replace
                "@uref{\\([^}]*\\)}"
                (lambda (match) (format "<%s>" (match-string 1 match)))
                text))
    (setq text (bragi--replace
                "@\\(?:url\\|indicateurl\\){\\([^}]*\\)}"
                (lambda (match) (format "<%s>" (match-string 1 match))) text))
    (setq text (bragi--texinfo-symbols-in text))
    (setq text (bragi--replace "@\\([{}@]\\)"
                                        (lambda (match) (match-string 1 match))
                                        text))
    ;; A command left open at the end of its line is closed there: the
    ;; docstring said where it began, and one forgotten brace is no reason
    ;; to show `@code{' to the reader.
    (bragi--replace
     "@\\([a-zA-Z-]+\\)[{\\[]\\([^][{}]*\\)\\'"
     (lambda (match)
       (let ((pair (assoc-string (match-string 1 match)
                                 bragi--texinfo-inline-commands)))
         (if pair
             (concat (cdr pair) (match-string 2 match) (cdr pair))
           (match-string 0 match))))
     text)))

(defun bragi--texinfo-plain (text)
  "Return TEXT, a line of a code block, with its inline commands unwrapped.

Markdown cannot show emphasis inside a fenced block, so `@var{x}' is the
name it marks and `@code{y}' the code: the command goes and its text
stays, which is what the Texinfo manual itself shows."
  (let ((case-fold-search nil))
    (setq text (bragi--replace
                "@\\([a-zA-Z-]+\\)[{\\[]\\([^][{}]*\\)\\(?:}\\|\\]\\)"
                (lambda (match)
                  (let ((pair (assoc-string (match-string 1 match)
                                            bragi--texinfo-argument-commands)))
                    (if pair (match-string 2 match) (match-string 0 match))))
                text))
    (bragi--texinfo-symbols-in text)))

(defun bragi--texinfo-join-commands (text)
  "Join the lines of TEXT that a wrapped inline command splits.

A docstring wrapped by hand may close `@code{...}' on the next line, and
read line by line the command would be left half converted.  A line that
ends in an inline command with no closing brace takes the line that
follows it."
  (let ((lines (split-string text "\n"))
        (out '()))
    (while lines
      (let ((line (pop lines)))
        (while (and lines
                    (let ((case-fold-search nil))
                      (and (string-match
                            "@\\([a-zA-Z-]+\\)[{\\[]\\([^][{}]*\\)\\'" line)
                           (assoc-string (match-string 1 line)
                                         bragi--texinfo-argument-commands))))
          (setq line (concat line " " (string-trim (pop lines)))))
        (push line out)))
    (string-join (nreverse out) "\n")))

(defun bragi--texinfo-definition (line)
  "Return LINE, a Texinfo `@def...' line, as a Markdown signature."
  (if (string-match (format "\\`[ \t]*@\\(%s\\)\\(?:[ \t]+\\(.*\\)\\)?[ \t]*\\'"
                            (regexp-opt bragi--texinfo-definitions))
                    line)
      (let* ((parts (bragi--texinfo-definition-arguments
                     (or (match-string 2 line) "")))
             (qualifiers (nth 0 parts))
             (name (or (nth 1 parts) ""))
             (args (or (nth 2 parts) "")))
        (bragi--trim
         (concat (and qualifiers
                      (concat "*" (mapconcat #'identity qualifiers " ") "* "))
                 (format "**`%s`**" (bragi--texinfo-inline name))
                 (and (not (string-empty-p args))
                      (concat " " (bragi--texinfo-inline args))))))
    line))

(defun bragi--texinfo-to-markdown (text)
  "Turn the Texinfo in TEXT into Markdown, which `gfm-view-mode' can show.

A definition becomes a signature, `@itemize' and `@table' become lists,
`@example' becomes a fenced block of Scheme, and the inline commands
become the emphasis and code they mark.  An item of a list may carry its
text under a bare `@item', as Guile writes it.  A command this does not
know is left as it is written, which is kinder than deleting what it
guessed wrong."
  (let ((in-code nil) (list-kind nil) (number 0) (item nil) (out '()))
    ;; `@end enumerate' may be wrapped between the command and its name, and
    ;; read line by line it would leave the item it ends open.
    (setq text (bragi--replace
                "[ \t]*@end[ \t]*\n[ \t]*"
                (lambda (_match) "\n@end ")
                text))
    ;; And it may end the last line of the block it closes, as Guix writes
    ;; `@result{} "V" @end example', which read line by line never closes.
    (setq text (bragi--replace
                "[ \t]+\\(@end[ \t]+\\(?:example\\|lisp\\|smallexample\\|smalllisp\\|verbatim\\|itemize\\|enumerate\\|table\\)\\)"
                (lambda (match) (concat "\n" (match-string 1 match)))
                text))
    (cl-labels
        ((flush-item ()
           (when item
             (let ((body (bragi--texinfo-inline
                          (string-trim (string-join (nreverse item) " ")))))
               (push (pcase list-kind
                       ('number (cl-incf number) (format "%d. %s" number body))
                       ('code (format "- `%s`" body))
                       (_ (format "- %s" body)))
                     out))
             (setq item nil))))
      (dolist (line (split-string (bragi--texinfo-join-commands
                                   (substring-no-properties text))
                                  "\n"))
        (cond
         ((string-match "\\`[ \t]*@\\(example\\|lisp\\|smallexample\\|smalllisp\\|verbatim\\)[ \t]*\\'" line)
          (flush-item)
          (setq in-code t)
          (push "```scheme" out))
         ((and in-code
               (string-match "\\`[ \t]*@end \\(?:example\\|lisp\\|smallexample\\|smalllisp\\|verbatim\\)[ \t]*\\'" line))
          (setq in-code nil)
          (push "```" out))
         (in-code (push (bragi--texinfo-plain line) out))
         ((string-match "\\`[ \t]*@\\(itemize\\|enumerate\\|table\\)\\(?:[ \t]+\\(.*\\)\\)?[ \t]*\\'" line)
          (flush-item)
          (let ((argument (match-string 2 line)))
            (setq list-kind (pcase (match-string 1 line)
                              ("enumerate" 'number)
                              ("table" (if (and argument
                                                (string-match-p "@code" argument))
                                           'code 'bullet))
                              (_ 'bullet))
                  ;; `@enumerate 0' begins at zero, and the counter is
                  ;; incremented before the first item is written.
                  number (if (and argument
                                  (string-match "\\`[ \t]*\\([0-9]+\\)" argument))
                             (1- (string-to-number (match-string 1 argument)))
                           0))))
         ((string-match "\\`[ \t]*@end \\(?:itemize\\|enumerate\\|table\\)[ \t]*\\'" line)
          (flush-item)
          (setq list-kind nil))
         ((string-match "\\`[ \t]*@itemx?\\(?:[ \t]+\\(.*\\)\\)?[ \t]*\\'" line)
          (flush-item)
          (setq item (list (or (match-string 1 line) ""))))
         ((and item
               (not (bragi--blank-p line))
               (not (string-match-p "\\`[ \t]*@" line)))
          ;; The text under a bare `@item' belongs to the item above it.
          (push line item))
         ((string-match "\\`[ \t]*@def[a-z]+\\(?:[ \t].*\\)?\\'" line)
          (flush-item)
          (push (bragi--texinfo-definition line) out))
         ((string-match "\\`[ \t]*@\\(sub\\)?heading\\(?:[ \t]+\\(.*\\)\\)?[ \t]*\\'" line)
          (flush-item)
          (push (concat (if (match-string 1 line) "### " "## ")
                        (bragi--texinfo-inline
                         (string-trim (or (match-string 2 line) ""))))
                out))
         ((string-match "\\`[ \t]*@\\(?:c\\|comment\\)\\b.*\\'" line)
          (flush-item))
         ;; A line that is only a block command -- `@quotation', `@group',
         ;; `@end quotation', Scribble's `@;' -- says nothing to show.
         ((string-match "\\`[ \t]*@\\(?:end [a-z]+\\|[a-zA-Z-]+\\)[ \t]*\\'" line) nil)
         (t (flush-item) (push (bragi--texinfo-inline line) out))))
      (flush-item))
    (bragi--squeeze-blank-lines
     (bragi--trim (string-join (nreverse out) "\n")))))

;;
;; ====== Javadoc and KDoc become Markdown ======
;;

(defconst bragi--javadoc-section-titles
  '((see . "See also")
    (since . "Since")
    (author . "Author")
    (version . "Version")
    (deprecated . "Deprecated")
    (sample . "Sample")
    (receiver . "Receiver")
    (property . "Properties")
    (constructor . "Constructor")
    (suppress . "Suppress warnings")
    (serial . "Serial")
    (serialfield . "Serial field")
    (apinote . "API Note")
    (implspec . "Implementation Requirements")
    (implnote . "Implementation Note"))
  "The section a Javadoc or KDoc block tag becomes, by tag keyword.

The parameters, the return value and the exceptions are not here: they
are the sections `bragi--javadoc-section-order' puts first.")

(defconst bragi--javadoc-hidden-tags '(hidden)
  "The block tags that tell the documentation tool to show nothing.")

(defun bragi--javadoc-title (keyword)
  "Return the section title of the Javadoc block tag KEYWORD, or nil."
  (unless (memq keyword bragi--javadoc-hidden-tags)
    (or (alist-get keyword bragi--javadoc-section-titles)
        (capitalize (symbol-name keyword)))))

(defun bragi--javadoc-pre (text)
  "Turn the `<pre>' blocks of TEXT into fenced code blocks, as an IDE shows them.

The tags are read in lower case: Javadoc writes them that way, and a
case-insensitive `<B>' would be a type parameter and not a bold tag."
  (setq text (replace-regexp-in-string
              "<pre[^>]*>[ \t\n]*{@\\(?:code\\|literal\\)[ \t\n]*"
              "\n```\n" text t))
  (setq text (replace-regexp-in-string
              "[ \t\n]*}[ \t\n]*</pre>" "\n```\n" text t))
  (setq text (replace-regexp-in-string "<pre[^>]*>" "\n```\n" text t))
  (replace-regexp-in-string "</pre>" "\n```\n" text t))

(defun bragi--html-tags (line)
  "Return LINE with the HTML Javadoc writes turned into Markdown.

The tags are read in lower case, as Javadoc writes them: matching `<B>'
here would turn a Java type parameter into bold and eat the name, and a
link's target may hold a backslash, which a replacement string would
read as an escape -- hence the lambdas."
  (let ((case-fold-search nil))
    ;; A table is a table: its rows and cells are read into the Markdown
    ;; that reads as one.
    (setq line (bragi--replace
                "<table[^>]*>\\([^z-a]*?\\)</table>"
                #'bragi--html-table line))
    ;; A link keeps its label, and its target when it has one.
    (setq line (replace-regexp-in-string
                "<a[^>]*href[ \t\n]*=[ \t\n]*\"\\([^\"]+\\)\"[^>]*>\\([^<]*\\)</a>"
                (lambda (match)
                  (let ((target (string-trim (match-string 1 match)))
                        (label (string-trim (match-string 2 match))))
                    (format "[%s](%s)" label target)))
                line t))
    (setq line (replace-regexp-in-string
                "<a[^>]*>\\([^<]*\\)</a>"
                (lambda (match) (match-string 1 match)) line t))
    (setq line (replace-regexp-in-string
                "<h\\([1-6]\\)[^>]*>\\(.*?\\)</h\\1>"
                (lambda (match) (match-string 2 match)) line t))
    (dolist (pair '(("<p\\(?:\\s-+[^>]*\\)?>" . "\n\n") ("</p>" . "\n\n")
                    ("<br[^>]*>" . "\n")
                    ("<li[^>]*>" . "- ")
                    ("<[ou]l[^>]*>" . "\n") ("</[ou]l>" . "\n")
                    ("<blockquote[^>]*>" . "\n") ("</blockquote>" . "\n")
                    ("<code[^>]*>" . "`") ("</code>" . "`")
                    ("<tt[^>]*>" . "`") ("</tt>" . "`")
                    ("<kbd[^>]*>" . "`") ("</kbd>" . "`")
                    ("<var[^>]*>" . "`") ("</var>" . "`")
                    ("<b\\(?:\\s-+[^>]*\\)?>" . "**") ("</b>" . "**")
                    ("<strong[^>]*>" . "**") ("</strong>" . "**")
                    ("<i\\(?:\\s-+[^>]*\\)?>" . "*") ("</i>" . "*")
                    ("<em[^>]*>" . "*") ("</em>" . "*")
                    ("<cite[^>]*>" . "*") ("</cite>" . "*")
                    ("<hr[^>]*>" . "\n---\n")
                    ("<img[^>]*>" . "")))
      (setq line (replace-regexp-in-string (car pair) (cdr pair) line t)))
    ;; Anything left whose name is HTML goes; `<T>', a generic written
    ;; literally, is not HTML and stays.
    (replace-regexp-in-string
     (concat "<\\/?\\(?:a\\|abbr\\|acronym\\|address\\|article\\|aside\\|b\\|big"
             "\\|blockquote\\|br\\|caption\\|center\\|cite\\|code\\|col\\|dd"
             "\\|del\\|details\\|dfn\\|div\\|dl\\|dt\\|em\\|figcaption\\|figure"
             "\\|font\\|footer\\|h[1-6]\\|head\\|header\\|hr\\|html\\|i\\|iframe"
             "\\|img\\|ins\\|kbd\\|li\\|main\\|mark\\|nav\\|ol\\|p\\|pre\\|q\\|s"
             "\\|samp\\|section\\|small\\|span\\|strike\\|strong\\|sub\\|summary"
             "\\|sup\\|table\\|tbody\\|td\\|tfoot\\|th\\|thead\\|tr\\|tt\\|u\\|ul"
             "\\|var\\|wbr\\)\\(?:\\s-+[^>]*\\)?>")
     "" line t t)))

(defun bragi--html-table-row (row)
  "Return ROW, the inside of an HTML `<tr>', as the text of its cells."
  (let ((start 0) (cells '()))
    (while (string-match "<t[dh][^>]*>\\([^z-a]*?\\)</t[dh]>" row start)
      (let ((cell (string-trim
                   (replace-regexp-in-string
                    "[ \t\n]+" " "
                    (bragi--html-tags (match-string 1 row)))))
            (end (match-end 0)))
        (push cell cells)
        (setq start end)))
    (nreverse cells)))

(defun bragi--html-table (html)
  "Return HTML, a `<table>' element, as the Markdown table it is."
  (let ((caption (when (string-match "<caption[^>]*>\\([^z-a]*?\\)</caption>" html)
                   (string-trim
                    (replace-regexp-in-string
                     "[ \t\n]+" " "
                     (bragi--html-tags (match-string 1 html))))))
        (start 0)
        (rows '()))
    (while (string-match "<tr[^>]*>\\([^z-a]*?\\)</tr>" html start)
      (let ((row (substring (match-string 1 html)))
            (end (match-end 0)))
        (let ((cells (bragi--html-table-row row)))
          (when cells (push cells rows)))
        (setq start end)))
    (setq rows (nreverse rows))
    (when (and rows (car rows))
      (let* ((width (apply #'max (mapcar #'length rows)))
             (pad (lambda (cells)
                    (append cells (make-list (- width (length cells)) ""))))
             (line (lambda (cells)
                     (concat "| " (string-join (funcall pad cells) " | ") " |"))))
        (concat (and caption (concat caption "\n\n"))
                (funcall line (car rows))
                "\n| " (string-join (make-list width "---") " | ") " |"
                (mapconcat (lambda (cells) (concat "\n" (funcall line cells)))
                           (cdr rows) ""))))))

(defun bragi--javadoc-inline (line)
  "Turn the inline Javadoc and KDoc tags of LINE into Markdown.

A tag may wrap over two lines -- `{@code
Foo}', as a hand-wrapped comment writes it -- and what it holds is one
piece of code or one phrase, so its whitespace is collapsed rather than
shown."
  (let ((case-fold-search nil))
    ;; `{@code x}' is code and `{@literal x}' is what it says.
    (setq line (bragi--replace
                "{@\\(?:code\\|snippet\\)[ \t\n]*\\([^}]*\\)}"
                (lambda (match)
                  ;; `save-match-data': `one-line' runs a regexp, and the
                  ;; match data is still the caller's.
                  (save-match-data
                    (let ((code (bragi--one-line (match-string 1 match))))
                      (if (string-empty-p code) "" (format "`%s`" code)))))
                line))
    (setq line (bragi--replace
                "{@literal[ \t\n]*\\([^}]*\\)}"
                (lambda (match)
                  (save-match-data
                    (bragi--one-line (match-string 1 match))))
                line))
    ;; `{@link Target label}' keeps the label, `{@link Target}' the target.
    (setq line (bragi--replace
                "{@\\(?:link\\|linkplain\\)[ \t\n]*\\([^}]*\\)}"
                (lambda (match)
                  (save-match-data
                    (let ((body (bragi--one-line (match-string 1 match))))
                      (if (string-match "\\`\\(\\S-+\\)[ \t]+\\(.+\\)\\'" body)
                          (format "`%s`" (match-string 2 body))
                        (format "`%s`" body)))))
                line))
    ;; The documentation tool fills this one in from the parent comment.
    (setq line (replace-regexp-in-string
                "{@inheritDoc}" "inherited documentation" line t))
    ;; A tag that is only a note to the documentation tool goes.
    (setq line (replace-regexp-in-string
                "{@\\(?:value\\|docRoot\\|index\\|systemProperty\\)[^}]*}"
                "" line t))
    ;; KDoc: `[Label][Target]' and `[Target]' name code.
    (setq line (bragi--replace
                "\\[\\([^]]+\\)\\]\\[\\([^]]+\\)\\]"
                (lambda (match) (format "`%s`" (match-string 1 match))) line))
    (bragi--replace
     "\\[\\([A-Za-z_][A-Za-z0-9_.$#<>]*\\)\\]\\(.?\\)"
     (lambda (match)
       (let ((after (match-string 2 match)))
         ;; `after' is "" when the bracket ends the line, and `aref' on ""
         ;; is an error, not a character to look at.
         (if (and after (not (string-empty-p after))
                  (memq (aref after 0) '(?\( ?: ?\[)))
             (match-string 0 match)
           (concat (format "`%s`" (match-string 1 match)) (or after "")))))
     line)))

(defun bragi--javadoc-tag (line)
  "Return (KEYWORD . REST) when LINE begins a Javadoc block tag, or nil."
  (when (string-match "\\`[ \t]*@\\([a-zA-Z]+\\)\\(?:[ \t]+\\(.*\\)\\)?[ \t]*\\'" line)
    (cons (intern (downcase (match-string 1 line)))
          (string-trim (or (match-string 2 line) "")))))

(defun bragi--javadoc-markup (text)
  "Turn the HTML and inline tags of TEXT into Markdown, fence by fence.

The prose is read as a whole between the fences: a link or an inline tag
wrapped over two lines is still one tag, which reading line by line
could not see."
  (let ((in-code nil) (prose '()) (out '()))
    (cl-labels
        ((flush ()
           (when prose
             (push (bragi--javadoc-inline
                    (bragi--html-tags
                     (string-join (nreverse prose) "\n")))
                   out)
             (setq prose nil))))
      (dolist (line (split-string text "\n"))
        (cond
         ((string-match-p "\\`[ \\t]*```" line)
          (flush)
          (setq in-code (not in-code))
          (push line out))
         (in-code (push line out))
         (t (push line prose))))
      (flush))
    (string-join (nreverse out) "\n")))

(defconst bragi--javadoc-section-order
  '((param . "Parameters") (return . "Returns") (throws . "Throws"))
  "The sections an IDE puts first, in the order it puts them.")

(defun bragi--javadoc-tag-entry (line)
  "Return LINE as (KEYWORD NAME DESCRIPTION) when it begins a block tag.

NAME is the parameter or the exception the tag is about, and nil for a
tag that has none.  `@exception' is read as `@throws' and `@returns' as
`@return', which is how the two spellings of the same tag meet."
  (when-let* ((tag (bragi--javadoc-tag line)))
    (let ((keyword (car tag))
          (rest (cdr tag))
          (name nil))
      (when (memq keyword '(param property receiver))
        (when (string-match "\\`\\(<[^>]+>\\|[^ \t]+\\)[ \t]*\\(.*\\)\\'" rest)
          (setq name (match-string 1 rest)
                rest (match-string 2 rest))))
      (when (memq keyword '(throws exception))
        (setq keyword 'throws)
        (when (string-match "\\`\\([^ \t]+\\)[ \t]*\\(.*\\)\\'" rest)
          (setq name (match-string 1 rest)
                rest (match-string 2 rest))))
      (when (eq keyword 'returns)
        (setq keyword 'return))
      (list keyword name (string-trim rest)))))

(defun bragi--javadoc-item (entry)
  "Return ENTRY, a (KEYWORD NAME DESCRIPTION), as the line a section shows."
  (let ((name (nth 1 entry))
        (description (string-trim (or (nth 2 entry) ""))))
    (cond
     ((null name) description)
     ((string-empty-p description) (format "- `%s`" name))
     (t (format "- `%s` — %s" name description)))))

(defun bragi--fence-p (line)
  "Return non-nil when LINE is the first line of a fenced block of code.

The three characters are looked at where the indentation ends rather than
matched by a regexp: `[ \t]*' followed by a literal makes the engine retry
the whole run of spaces, which a line indented by a paragraph is long
enough to feel."
  (and line
       (let* ((size (length line))
              (index (if (string-match "[^ \t]" line) (match-beginning 0) size)))
         (and (>= size (+ index 3))
              (let ((char (aref line index)))
                (and (memq char '(?` ?~))
                     (eq (aref line (1+ index)) char)
                     (eq (aref line (+ index 2)) char)))))))

(defun bragi--squeeze-blank-lines (text)
  "Return TEXT without a run of more than one blank line outside a fence.

Javadoc's `<p>' and its parentheses on a line of their own leave a
paragraph break and a blank line where one break was meant; a code block
is left as it was written, because its blank lines are the code."
  (let ((in-code nil) (blank nil) (out '()))
    (dolist (line (split-string text "\n"))
      (cond
       ((bragi--fence-p line)
        (setq in-code (not in-code)
              blank nil)
        (push line out))
       (in-code (push line out))
       ((bragi--blank-p line)
        (unless blank (push "" out))
        (setq blank t))
       (t (setq blank nil)
          (push line out))))
    (bragi--trim (string-join (nreverse out) "\n"))))

(defun bragi--javadoc-sections (text)
  "Turn the block tags of TEXT into the sections an IDE shows.

The prose comes first, then the parameters, the return value and the
exceptions, then the remaining tags in the order they were written.  A
tag this does not know still gets a section, so that no `@tag' is left
standing in the prose, and each section is headed once however many of
its tags the docstring spreads over a blank line."
  (let ((in-code nil) (current nil) (entries '()) (body '()))
    (cl-labels
        ((flush ()
           (when current
             (push current entries)
             (setq current nil))))
      (dolist (line (split-string text "\n"))
        (cond
         ((bragi--fence-p line)
          (flush)
          (setq in-code (not in-code))
          (push line body))
         (in-code (push line body))
         (t
          (let ((entry (bragi--javadoc-tag-entry line)))
            (cond
             (entry
              (flush)
              (setq current entry))
             ((and current (not (bragi--blank-p line)))
              ;; A description that wrapped onto the next line belongs to
              ;; the tag above it, not to the prose.
              (setcar (cddr current)
                      (string-trim (concat (nth 2 current) " " (string-trim line)))))
             (t
              (flush)
              (push line body)))))))
      (flush))
    (let* ((entries (nreverse entries))
           (paragraph (bragi--trim (string-join (nreverse body) "\n")))
           (groups
            (append
             (delq nil
                   (mapcar (lambda (pair)
                             (let ((items (cl-remove-if-not
                                           (lambda (entry) (eq (car entry) (car pair)))
                                           entries)))
                               (and items (cons (cdr pair) items))))
                           bragi--javadoc-section-order))
             ;; Everything else, each keyword under its heading once.
             (delq nil
                   (mapcar (lambda (keyword)
                             (unless (memq keyword
                                           (mapcar #'car bragi--javadoc-section-order))
                               (when-let* ((title (bragi--javadoc-title keyword)))
                                 (cons title
                                       (cl-remove-if-not
                                        (lambda (entry) (eq (car entry) keyword))
                                        entries)))))
                           (delete-dups (mapcar #'car entries)))))))
      (string-join
       (delq nil
             (cons (unless (string-empty-p paragraph) paragraph)
                   (mapcar (lambda (group)
                             (concat (format "### %s\n" (car group))
                                     (string-join
                                      (delq nil (mapcar #'bragi--javadoc-item
                                                        (cdr group)))
                                      "\n")))
                           groups)))
       "\n\n"))))

(defun bragi--javadoc-to-markdown (text)
  "Turn the Javadoc or KDoc in TEXT into the Markdown the renderer reads."
  (let* ((markdown (bragi--squeeze-blank-lines
                    (bragi--javadoc-sections
                     (bragi--javadoc-markup
                      (bragi--javadoc-pre text)))))
         ;; A converted `<pre>' arrives with a blank line on each side of
         ;; its fence; an IDE shows the code right under the signature.
         (after-open (replace-regexp-in-string
                      "\\(```[^\n]*\\)\n\n+" "\\1\n" markdown))
         (before-close (replace-regexp-in-string
                        "\n\n+\\(```\\)" "\n\\1" after-open)))
    (bragi--trim before-close)))

;;
;; ====== Comments that are not documentation ======
;;
;; A comment is read with the reader its language writes: a `//' or `/* */'
;; comment in Java, Kotlin or Rust is Markdown already (and a Javadoc or
;; rustdoc tag in it still means what it means), and a Scheme `;' comment is
;; plain prose, where `@' is a character and not a Texinfo command.  The
;; semicolons a Scheme file puts at the start of a line are a section
;; heading, which is how Guix and Emacs Lisp write one.

(defconst bragi--comment-syntax
  '((jvm :line "//" :open "/*" :close "*/")
    (rust :line "//" :open "/*" :close "*/")
    (scheme :line ";" :open "#|" :close "|#")
    (python :line "#")
    (elisp :line ";"))
  "How each language begins and ends a comment.")

(defun bragi--documentation-comment-p (start marker)
  "Return non-nil when the comment at START is documentation.
MARKER is the delimiter it begins with: `//' begins one when what follows
is another slash (but not a fourth, which is a plain comment) or a bang,
and `/*' when what follows is a star or a bang."
  (let ((next (char-after (+ start (length marker)))))
    (pcase marker
      ("//" (if (eq next ?/)
                (not (eq (char-after (+ start 3)) ?/))
              (eq next ?!)))
      ("/*" (memq next '(?* ?!)))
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
     ((memq language '(scheme elisp))
      (let ((index start))
        (while (and (< index size) (eq (aref line index) ?\;))
          (cl-incf index))
        (let ((marks (- index start)))
          (if (zerop marks)
              (cons 0 line)
            (while (and (< index size) (memq (aref line index) '(?\s ?\t)))
              (cl-incf index))
            (cons marks (substring line index))))))
     ;; A JVM or Rust comment loses its `//' and the one space after it.
     ((and (<= (+ start 2) size)
           (string= (substring line start (+ start 2)) "//"))
      (let ((index (+ start 2)))
        (when (and (< index size) (eq (aref line index) ?\s))
          (cl-incf index))
        (cons 0 (substring line index))))
     ;; A Python comment may write its mark twice or more, and the run of
     ;; `#' is the mark of the comment rather than a heading.
     ((and (< start size) (eq (aref line start) ?#))
      (let ((index start))
        (while (and (< index size) (eq (aref line index) ?#))
          (cl-incf index))
        (while (and (< index size) (memq (aref line index) '(?\s ?\t)))
          (cl-incf index))
        (cons 0 (substring line index))))
     (t (cons 0 line)))))

(defun bragi--heading-line-p (line)
  "Return non-nil when LINE is a Markdown heading."
  (string-match-p "\\`#\\{1,6\\} " line))

(defun bragi--comment-text (beg end)
  "Return the text of the ordinary comment BEG..END, without its marks."
  (let* ((language (bragi--language))
         (syntax (alist-get language bragi--comment-syntax))
         (line (plist-get syntax :line))
         (raw (buffer-substring-no-properties beg end)))
    (if (string-prefix-p line raw)
        (let* ((parts (mapcar (lambda (one) (bragi--comment-line one language))
                              (split-string raw "\n")))
               (levels (mapcar #'car parts))
               ;; A Guix file writes its whole header with `;;;', and a
               ;; section heading with it too.  The heading is the first line
               ;; of a run only when the run goes on with prose: `;;;' alone
               ;; is the title of a block, and `;;;' on every line is a header.
               (levels (and (memq language '(scheme elisp)) levels))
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
A JVM or Rust comment is read the way that language's documentation is,
and a Scheme, Emacs Lisp or Python one as plain prose, where Texinfo's
`@' is an ordinary character."
  (if (memq language '(scheme elisp python)) 'comment language))

(defun bragi--comment-cookie-p (start)
  "Return non-nil when the comment that starts at START is a `;;;###' cookie.
`;;;###autoload' tells the byte-compiler to copy the form that follows, and
`;;;###if' and its neighbours guard one; they are directives, not prose."
  (string-prefix-p ";;;###" (buffer-substring-no-properties
                            start (min (point-max) (+ start 7)))))

(defun bragi--comment-directive-p (start language)
  "Return non-nil when the comment at START, in LANGUAGE, is not prose.

An Emacs Lisp `;;;###autoload' cookie is a directive; in Python, the
`#!/usr/bin/env python' a script begins with says how to run the file and
the `# -*- coding: utf-8 -*-' beside it how to read it, and neither is
documentation."
  (if (eq language 'python)
      (let ((head (buffer-substring-no-properties
                   start (min (point-max) (+ start 4)))))
        (or (string-prefix-p "#!" head)
            (string-prefix-p "# -*" head)))
    (bragi--comment-cookie-p start)))

(defun bragi--comment-ranges (beg end)
  "Return the ordinary comment runs between BEG and END, one range each.

A run is a line comment, or the line comments written one after another
at the start of their lines: replacing them one by one would lose the
paragraph they make together.  A comment that follows code, and a
documentation comment, are not runs here."
  (let* ((language (bragi--language))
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
                         (not (bragi--documentation-comment-p start marker)))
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

;;
;; ====== Emacs Lisp docstrings ======
;;
;; An Emacs Lisp docstring is a string in a definition, and what it says is
;; read by `substitute-command-keys': `\\[next-line]' is the key it is bound
;; to, not those characters.  The symbol quoting Emacs writes -- `foo' with
;; a backquote and an apostrophe, or the curly quotes a newer file uses -- is
;; code in Markdown.

(defconst bragi--elisp-forms
  '(("defun" 4) ("defmacro" 4) ("defsubst" 4)
    ("cl-defun" 4) ("cl-defmacro" 4) ("cl-defmethod" 4)
    ("defvar" 3 4) ("defvar-local" 3 4) ("defconst" 3 4)
    ("defvaralias" 4)
    ("defcustom" 4) ("defface" 4) ("defgroup" 4)
    ("defalias" 4)
    ("define-minor-mode" 3) ("define-derived-mode" 4)
    ("define-globalized-minor-mode" 5)
    ("ert-deftest" 3))
  "The forms that hold a docstring, and at which element it is.
An element is counted from the head of the form, so a `defun''s docstring
is its fourth.  A form listed with two numbers may write its value or
leave it out, as `defvar' does.")

(defun bragi--elisp-element (start index)
  "Read the list at START and return the (BEG . END) of its element INDEX.
INDEX counts the head as one; nil when the list is too short."
  (save-excursion
    (goto-char start)
    (condition-case nil
        (progn
          (down-list 1)
          (forward-sexp (1- index))
          (skip-chars-forward " \t\n")
          (cons (point) (progn (forward-sexp 1) (point))))
      (error nil))))

(defun bragi--elisp-name (form)
  "Return the symbol that heads the list at FORM, or nil."
  (save-excursion
    (goto-char form)
    (when (eq (char-after) ?\()
      (forward-char 1)
      (skip-chars-forward " \t\n")
      (let ((beg (point)))
        (condition-case nil
            (progn (forward-sexp 1)
                   (buffer-substring-no-properties beg (point)))
          (error nil))))))

(defun bragi--elisp-ranges (beg end)
  "Return the (BEG . END) of the Emacs Lisp docstrings in BEG..END.
Only a top-level definition has one, and it is the string that opens the
body of the form: `defun', `defmacro', `defvar', `defcustom', `defface',
`define-minor-mode' and the forms beside them."
  (let ((start (max (point-min)
                    (save-excursion (goto-char beg) (line-beginning-position))))
        (ranges '()))
    (save-excursion
      (goto-char start)
      (while (re-search-forward "^(" end t)
        (let ((form (match-beginning 0))
              (after (match-end 0))
              (name nil))
          ;; `syntax-ppss' runs `syntax-propertize', which moves point.
          (setq name (save-excursion (bragi--elisp-name form)))
          (when (and name
                     (save-excursion (null (nth 8 (syntax-ppss form)))))
            (let ((indices (cdr (assoc-string name bragi--elisp-forms))))
              (when indices
                (let ((range (cl-some
                              (lambda (index)
                                (let ((one (bragi--elisp-element
                                            form index)))
                                  (and one
                                       (eq (char-after (car one)) ?\")
                                       one)))
                              indices)))
                  (when range (push range ranges))))))
          (goto-char (max (point) after)))))
    (nreverse ranges)))

(defun bragi--elisp-text (beg end)
  "Return the Emacs Lisp docstring at BEG..END, as its reader shows it.
`substitute-command-keys' is what turns `\\[foo]' into the key that runs
`foo' and `\\{map}' into the keys the map holds; a docstring that names a
keymap that does not exist here is left as it was read."
  (let* ((raw (buffer-substring-no-properties beg end))
         (text (condition-case nil
                   (read raw)
                 (error (substring raw 1 -1)))))
    (condition-case nil
        (substitute-command-keys text)
      (error text))))

(defun bragi--elisp-to-markdown (text)
  "Return TEXT, an Emacs Lisp docstring, as the Markdown to render.
The symbol quoting of an Emacs docstring is code in Markdown: `foo' with
a backquote and an apostrophe, and the curly quotes a file written by a
newer Emacs uses, both become `foo`."
  (let ((case-fold-search nil))
    (setq text (bragi--replace
                "`\\([^'`\n]+\\)'"
                (lambda (match) (format "`%s`" (match-string 1 match)))
                text))
    (bragi--replace
     "\u2018\\([^\u2019`\n]*[^\u2019`\n]\\)\u2019"
     (lambda (match) (format "`%s`" (match-string 1 match)))
     text)))

;;
;; ====== Python docstrings ======
;;
;; A Python docstring is written in the markup the project that reads it
;; knows: reST, whose field lists Sphinx turns into the documentation of a
;; signature, or the Google and NumPy styles, where a section is a title with
;; the names it holds under it.  Read as source, `:param x:' and `Args:' are
;; scaffolding; read as documentation, they are the parameters, the return
;; value and the exceptions an IDE puts around them, and a doctest is the
;; example it is -- which Markdown would read as a quotation, `>' being a
;; quotation's mark.

(defconst bragi--python-section-titles
  '(("args" . "Parameters")
    ("arguments" . "Parameters")
    ("parameters" . "Parameters")
    ("parameters and attributes" . "Parameters")
    ("keyword args" . "Parameters")
    ("keyword arguments" . "Parameters")
    ("other parameters" . "Parameters")
    ("returns" . "Returns")
    ("return" . "Returns")
    ("yields" . "Yields")
    ("yield" . "Yields")
    ("raises" . "Raises")
    ("raise" . "Raises")
    ("exceptions" . "Raises")
    ("exception" . "Raises")
    ("attributes" . "Attributes")
    ("methods" . "Methods")
    ("receives" . "Receives")
    ("example" . "Example")
    ("examples" . "Examples")
    ("note" . "Note")
    ("notes" . "Notes")
    ("warning" . "Warning")
    ("warnings" . "Warnings")
    ("tip" . "Tip")
    ("todo" . "Todo")
    ("see also" . "See also")
    ("references" . "References"))
  "The section a Google- or NumPy-style title names, by the title.

The names are looked up without case, so `Args:' and `args' are the same
section.")

(defconst bragi--python-item-sections
  '("Parameters" "Returns" "Yields" "Raises" "Attributes" "Methods" "Receives")
  "The sections whose body is a list of names and what each of them says.")

(defconst bragi--python-section-order
  '("Parameters" "Returns" "Yields" "Raises" "Attributes")
  "The sections an IDE puts first, in the order it puts them.")

(defconst bragi--python-fields
  '((param "Parameters" item) (parameter "Parameters" item)
    (arg "Parameters" item) (argument "Parameters" item)
    (key "Parameters" item) (keyword "Parameters" item)
    (kwarg "Parameters" item) (kwparam "Parameters" item)
    (type "Parameters" type) (paramtype "Parameters" type)
    (returns "Returns" value) (return "Returns" value)
    (rtype "Returns" type)
    (yields "Yields" value) (yield "Yields" value) (ytype "Yields" type)
    (raises "Raises" item) (raise "Raises" item) (except "Raises" item)
    (exception "Raises" item)
    (ivar "Attributes" item) (cvar "Attributes" item) (var "Attributes" item)
    (vartype "Attributes" type)
    (example "Example" prose) (examples "Examples" prose)
    (note "Note" prose) (notes "Notes" prose)
    (warning "Warning" prose) (warnings "Warnings" prose)
    (tip "Tip" prose) (important "Important" prose)
    (attention "Attention" prose) (caution "Caution" prose)
    (danger "Danger" prose) (error "Error" prose) (hint "Hint" prose)
    (todo "Todo" prose) (seealso "See also" prose)
    (versionadded "Version added" prose)
    (versionchanged "Version changed" prose)
    (deprecated "Deprecated" prose) (author "Author" prose)
    (copyright "Copyright" prose) (license "License" prose)
    (meta "Meta" hidden))
  "The section a reST field list marker becomes, and how its text is read.

An `item' is a name and what it says -- a parameter, an exception -- a
`type' is the type of the item it belongs to, a `value' is what the
function returns or yields, `prose' is text shown as it is written, and
`hidden' is a note to Sphinx that is not documentation.")

(defconst bragi--python-roles
  '(("func" . code) ("class" . code) ("meth" . code) ("mod" . code)
    ("attr" . code) ("data" . code) ("const" . code) ("exc" . code)
    ("obj" . code) ("any" . code) ("classmethod" . code)
    ("staticmethod" . code) ("property" . code) ("envvar" . code)
    ("option" . code) ("command" . code) ("file" . code) ("samp" . code)
    ("kbd" . code) ("guilabel" . code) ("program" . code) ("token" . code)
    ("mimetype" . code) ("makevar" . code) ("term" . code)
    ("numref" . code) ("literal" . code) ("math" . code)
    ("doc" . label) ("ref" . label) ("download" . label)
    ("emphasis" . emphasis) ("strong" . strong) ("bold" . strong)
    ("subscript" . plain) ("superscript" . plain)
    ("pep" . pep) ("rfc" . rfc))
  "The reST roles a docstring writes, and how each is shown.

A `code' role names code, a `label' role names something the reader is
shown the name of, `emphasis' and `strong' are the two kinds of emphasis,
`plain' is the text with no mark around it, and `pep' and `rfc' point at
the document they name.")

(defconst bragi--python-directives
  '(("code-block" . code) ("code" . code) ("sourcecode" . code)
    ("highlight" . ignore)
    ("note" . admonition) ("warning" . admonition) ("tip" . admonition)
    ("important" . admonition) ("attention" . admonition)
    ("caution" . admonition) ("danger" . admonition) ("error" . admonition)
    ("hint" . admonition) ("seealso" . admonition) ("todo" . admonition)
    ("admonition" . admonition)
    ("versionadded" . version) ("versionchanged" . version)
    ("deprecated" . version))
  "The reST directives a docstring writes, and what each is shown as.

A directive this does not know is shown by its name, with the block under
it read as the prose it holds: what it means is the project's business, and
showing it wrong is worse than showing it.")

(defconst bragi--python-field-re
  "\\`:\\([a-zA-Z][a-zA-Z0-9_-]*\\)\\(?:[ \t]+\\([^:\n]+\\)\\)?:[ \t]*\\(.*\\)\\'"
  "A line of a reST field list, and the three parts of it.

The first group is the marker, the second the name the field is about --
a parameter, an exception -- and the third what the field says.")

(defun bragi--python-indent (line)
  "Return the width of the indentation LINE begins with."
  (if (string-match "\\`[ \t]*" line) (match-end 0) 0))

(defun bragi--python-unindent (lines)
  "Return LINES with the indentation that all of them share taken off."
  (let* ((indents (delq nil
                        (mapcar (lambda (line)
                                  (unless (bragi--blank-p line)
                                    (bragi--python-indent line)))
                                lines)))
         (common (if indents (apply #'min indents) 0)))
    (mapcar (lambda (line)
              (if (>= (length line) common)
                  (substring line common)
                line))
            lines)))

(defun bragi--python-take-block (lines indent)
  "Return (BLOCK . REST) for LINES, the lines indented more than INDENT.

A blank line inside the block belongs to it; the blank ones that end it
do not, and are given back in REST."
  (let ((block '())
        (rest lines))
    (while (and rest
                (let ((line (car rest)))
                  (or (bragi--blank-p line)
                      (> (bragi--python-indent line) indent))))
      (push (car rest) block)
      (setq rest (cdr rest)))
    ;; BLOCK is in reverse, so its blank ends are at its front: they go back
    ;; to REST in one pass, which is what keeps a long block linear.
    (while (and block (bragi--blank-p (car block)))
      (setq rest (cons (car block) rest))
      (setq block (cdr block)))
    (cons (nreverse block) rest)))

(defun bragi--python-take-section (lines indent)
  "Return (BLOCK . REST) for LINES, the body of the section at INDENT.

A NumPy-style section ends where the next one begins: at a title written
at INDENT or above, with a rule under it or a colon after it."
  (let ((block '())
        (rest lines)
        (done nil))
    (while (and rest (not done))
      (let ((line (car rest)))
        (if (and (not (bragi--blank-p line))
                 (or (bragi--python-google-title line)
                     (and (<= (bragi--python-indent line) indent)
                          (bragi--python-numpy-title line)
                          (bragi--python-rule-p (car (cdr rest))))))
            (setq done t)
          (push line block)
          (setq rest (cdr rest)))))
    (while (and block (bragi--blank-p (car block)))
      (setq rest (cons (car block) rest))
      (setq block (cdr block)))
    (cons (nreverse block) rest)))

(defun bragi--python-rule-p (line)
  "Return non-nil when LINE is the rule a NumPy-style title is written over."
  (and line
       (string-match-p "\\`[-=]\\{3,\\}[ \t]*\\'" (string-trim-left line))))

(defun bragi--python-section (name)
  "Return the section NAME names, or nil when no section goes by it.

The names are looked up without case, which is done on the name rather
than on every entry of the table: a docstring has a line for every one of
its sections, and `assoc-string' compares each of them the slow way."
  (let ((text (string-trim name)))
    (or (cdr (assoc (downcase text) bragi--python-section-titles))
        (cdr (assoc text bragi--python-section-titles)))))

(defun bragi--python-google-title (line)
  "Return the section LINE, a Google-style title, names, or nil.

A Google-style title is the name of a section and the colon after it, on a
line of its own.  The indentation is taken off before the name is read: a
pattern that begins with a run of blanks makes the regexp engine retry
every blank of it, and a docstring line may be indented by a paragraph."
  (let ((text (string-trim-left line)))
    (when (string-match "\\`\\([A-Za-z][A-Za-z ]*\\):[ \t]*\\'" text)
      (bragi--python-section (match-string 1 text)))))

(defun bragi--python-numpy-title (line)
  "Return the section LINE, a NumPy-style title, names, or nil.

A NumPy-style title is the name of a section on a line of its own, with a
rule of dashes or of equals signs under it."
  (let ((text (string-trim-left line)))
    (when (string-match "\\`\\([A-Za-z][A-Za-z ]*\\)[ \t]*\\'" text)
      (bragi--python-section (match-string 1 text)))))

(defun bragi--python-field-line (line)
  "Return LINE as the plist of a reST field, or nil when it is not one.

A line that begins with a role -- `:class:`Foo`' -- is prose and not a
field: a field says something after its marker, and a role is written into
the sentence around it.  A marker this package knows is a field whatever
follows it, since `:example: ``x`' is one."
  (when (string-match bragi--python-field-re (string-trim-left line))
    (let* ((keyword (intern (downcase (match-string 1 line))))
           (name (match-string 2 line))
           (description (match-string 3 line)))
      (unless (and (null name)
                   (string-prefix-p "`" description)
                   (null (assoc keyword bragi--python-fields)))
        (list :keyword keyword
              :name (and name (string-trim name))
              :description (string-trim description))))))

(defun bragi--python-field-entries (text)
  "Return the reST fields of TEXT, one plist each, in the order written.

The lines indented under a field are the rest of what it says, which is
how a field list wrapped by hand is written."
  (let ((lines (split-string text "\n"))
        (entries '()))
    (while lines
      (let ((line (car lines)))
        (if (not (bragi--python-field-line line))
            (pop lines)
          (let* ((field (bragi--python-field-line line))
                 (taken (progn
                          (pop lines)
                          (bragi--python-take-block
                           lines (bragi--python-indent line))))
                 (rest (string-join (bragi--python-unindent (car taken)) "\n")))
            (setq lines (cdr taken))
            (push (plist-put field :description
                             (string-trim
                              (concat (plist-get field :description)
                                      (if (string-empty-p (string-trim rest))
                                          ""
                                        (concat "\n" rest)))))
                  entries)))))
    (nreverse entries)))

(defun bragi--python-field-types (entries)
  "Return the types the `type' fields of ENTRIES give, by what they type.

The key is the section the field belongs to and the name of what it types,
or that section and nil for what a function returns or yields: `:type x:
int' and `:rtype: int' are how a reST docstring says `x: int' and `->
int'."
  (let ((types (make-hash-table :test #'equal)))
    (dolist (entry entries)
      (let* ((keyword (plist-get entry :keyword))
             (field (assoc keyword bragi--python-fields)))
        (when (eq (nth 2 field) 'type)
          (puthash (if (memq keyword '(rtype ytype))
                       (list (nth 1 field) nil)
                     (list (nth 1 field) (plist-get entry :name)))
                   (plist-get entry :description)
                   types))))
    types))

(defun bragi--python-field-title (keyword)
  "Return the section title of the reST field list KEYWORD."
  (or (nth 1 (assoc keyword bragi--python-fields))
      (capitalize (symbol-name keyword))))

(defun bragi--python-item (name type description)
  "Return NAME, its TYPE and its DESCRIPTION as the bullet a section shows.

A name that already carries the markup of code -- a type the docstring
writes as `:class:`str`' -- is shown as that markup reads, and is not
wrapped in a second pair of backticks."
  (let* ((description (string-trim (or description "")))
         (type (and type (bragi--python-inline (string-trim type))))
         (type (and type (not (string-empty-p type)) type))
         (name (and name (bragi--python-inline (string-trim name))))
         (label (unless (null name)
                  (if (string-match-p "`" name) name (format "`%s`" name)))))
    (cond
     ((and (null name) (string-empty-p description)) nil)
     ((null name) description)
     ((string-empty-p description)
      (concat "- " label (if type (format " (*%s*)" type) "")))
     (t (concat "- " label
                (if type (format " (*%s*)" type) "")
                " — " description)))))

(defun bragi--python-field-part (entry types)
  "Return (TITLE KIND MARKDOWN) for ENTRY, a reST field, or nil when hidden.

TYPES is what `bragi--python-field-types' answered for the docstring: the
type the fields give for a name, or for what the function returns.  KIND is
`item' when the text is a bullet, `prose' when it is the text of the
section as it is written."
  (let* ((keyword (plist-get entry :keyword))
         (field (assoc keyword bragi--python-fields))
         (kind (nth 2 field))
         (title (bragi--python-field-title keyword))
         (name (plist-get entry :name))
         (description (bragi--python-join
                       (split-string (or (plist-get entry :description) "")
                                     "\n"))))
    (cond
     ((memq kind '(hidden type)) nil)
     ((eq kind 'prose) (list title 'prose description))
     ((eq kind 'value)
      (list title 'item (bragi--python-item (gethash (list title nil) types)
                                           nil description)))
     ((eq kind 'item)
      (list title 'item (bragi--python-item name
                                           (gethash (list title name) types)
                                           description)))
     ;; A field this does not know still gets a section, so that no
     ;; `:tag:' is left standing in the prose.
     (t (list title 'prose description)))))

(defun bragi--python-join (lines)
  "Return LINES, the text written under a name, as one description.

A line that is not blank continues the paragraph above it: a sentence
wrapped by hand is one sentence, and Markdown would break it at the
newline rather than at the space the newline stands for.  A fenced block of
code is left with the lines it is written in."
  (let ((in-code nil)
        (words nil)
        (code '())
        (out '()))
    (dolist (line (bragi--python-inline-lines (bragi--python-unindent lines)))
      (cond
       (in-code
        (push line code)
        (when (bragi--fence-p line)
          (setq in-code nil)
          (push (string-join (nreverse code) "\n") out)
          (setq code nil)))
       ((bragi--fence-p line)
        (when words
          (push (string-join (nreverse words) " ") out)
          (setq words nil))
        (setq in-code t)
        (push line code))
       ((bragi--blank-p line)
        (when words
          (push (string-join (nreverse words) " ") out)
          (setq words nil)))
       (t (push (bragi--trim line) words))))
    (when words (push (string-join (nreverse words) " ") out))
    (when code (push (string-join (nreverse code) "\n") out))
    (bragi--trim (string-join (nreverse out) "\n\n"))))

(defun bragi--python-item-chunks (lines)
  "Return LINES, the names of a section and their text, one chunk each.

A line at the indentation the block shares begins a name; the lines under
it, indented further, are what that name says."
  (let ((chunks '())
        (current '())
        (in-code nil))
    (dolist (line (bragi--python-unindent lines))
      (cond
       ((bragi--fence-p line)
        (setq in-code (not in-code))
        (push line current))
       (in-code (push line current))
       ((bragi--blank-p line)
        (when current (push line current)))
       ((zerop (bragi--python-indent line))
        (when current (push (nreverse current) chunks))
        (setq current (list line)))
       (t (push line current))))
    (when current (push (nreverse current) chunks))
    (nreverse chunks)))

(defun bragi--python-item-chunk (chunk style)
  "Return CHUNK, one name and what it says, as the bullet a section shows.

STYLE is `google' when the name and its type share the line with the text
-- `x (int): the x' -- and `numpy' when the type is written after the name
and the text indented under it."
  (let ((head (car chunk))
        (rest (cdr chunk))
        (name nil)
        (type nil)
        (text ""))
    (cond
     ((eq style 'google)
      (if (not (string-match "\\`\\(.*?\\)[ \t]*:[ \t]*\\(.*\\)\\'"
                            (string-trim-left head)))
          ;; A section that says what it holds in a sentence rather than in
          ;; a `name: text' line is the prose it is written as.
          (bragi--python-join chunk)
        (let ((label (match-string 1 head)))
          (setq text (match-string 2 head))
          (if (string-match "\\`\\(.*?\\)[ \t]*(\\(.*\\))[ \t]*\\'" label)
              (setq name (string-trim (match-string 1 label))
                    type (string-trim (match-string 2 label)))
            (setq name (string-trim label)))
          (bragi--python-item name type
                              (bragi--python-join
                               (if (string-empty-p (string-trim text))
                                   rest
                                 (cons text rest)))))))
     (t
      (let ((line (string-trim head)))
        (if (string-match "\\`\\([^:]+\\)[ \t]*:[ \t]*\\(.*\\)\\'" line)
            (setq name (string-trim (match-string 1 line))
                  type (string-trim (match-string 2 line)))
          (setq name line))
        (bragi--python-item name type (bragi--python-join rest)))))))

(defun bragi--python-section-body (title style lines)
  "Return the body of the TITLE section, written in STYLE, as Markdown.

STYLE is `google', `numpy' or `prose', and LINES is the body as it is
written.  A section whose names are what it holds is read as the bullets an
IDE shows; any other section is the text it is written as."
  (if (and (not (eq style 'prose))
           (member title bragi--python-item-sections))
      (string-join (delq nil (mapcar (lambda (chunk)
                                       (bragi--python-item-chunk chunk style))
                                     (bragi--python-item-chunks lines)))
                   "\n")
    (bragi--trim
     (string-join (bragi--python-inline-lines (bragi--python-unindent lines))
                  "\n"))))

(defun bragi--python-section-part (title style lines)
  "Return (TITLE KIND MARKDOWN) for the section TITLE, written in STYLE.

STYLE is what `bragi--python-section-body' reads LINES with; KIND is `item'
when the body is the list of names the section holds, and `prose' when it
is the text of the section as it is written."
  (list title
        (if (and (not (eq style 'prose))
                 (member title bragi--python-item-sections))
            'item
          'prose)
        (bragi--python-section-body title style lines)))

(defun bragi--python-role-text (target)
  "Return TARGET, the text of a reST role, as the reader is shown it.

Sphinx reads a leading `~' as the request for the last part of a dotted
name, and a name written with ` <where it points}' as the name alone."
  (let ((text (string-trim target)))
    (when (string-match "\\`\\(.+?\\)[ \t]*<\\(.*\\)>\\'" text)
      (setq text (string-trim (match-string 1 text))))
    (when (string-prefix-p "~" text)
      (setq text (string-remove-prefix "~" text))
      (when (string-match "\\([^.]+\\)\\'" text)
        (setq text (match-string 1 text))))
    text))

(defun bragi--python-role (match)
  "Return MATCH, a reST inline role, as the Markdown that shows it."
  (let* ((role (match-string 1 match))
         (target (match-string 2 match))
         (name (downcase (car (last (split-string role ":")))))
         (kind (or (cdr (assoc name bragi--python-roles)) 'code))
         (text (bragi--python-role-text (substring target 1 -1))))
    (pcase kind
      ('label text)
      ('plain text)
      ('emphasis (format "*%s*" text))
      ('strong (format "**%s**" text))
      ('pep (if (string-match "\\`[0-9]+\\'" text)
                (format "[PEP %s](https://peps.python.org/pep-%04d/)"
                        text (string-to-number text))
              (format "PEP %s" text)))
      ('rfc (if (string-match "\\`[0-9]+\\'" text)
                (format "[RFC %s](https://www.rfc-editor.org/rfc/rfc%d.html)"
                        text (string-to-number text))
              (format "RFC %s" text)))
      (_ (format "`%s`" text)))))

(defun bragi--python-inline (line)
  "Return LINE with the reST inline markup of it turned into Markdown.

A role -- `:class:`Foo`' -- is read as the code or the name it marks, an
inline literal -- ```Foo`' -- as the code it holds, and a reference as the
text and the target it is written with.  The `*emphasis*' and
`**strong**' of reST are the Markdown ones already.  A line with no
backquote in it holds none of them, and is returned as it is: most of the
prose of a docstring is that line."
  (if (not (string-search "`" line))
      line
    (let ((case-fold-search nil))
      (setq line (bragi--replace
                  ":\\([a-zA-Z][a-zA-Z0-9_.:+-]*\\):\\(`[^`\n]*`\\)"
                  #'bragi--python-role line))
      (setq line (bragi--replace
                  "``\\([^`\n]+\\)``"
                  (lambda (match) (format "`%s`" (match-string 1 match)))
                  line))
      (bragi--replace
       "`\\([^`\n]+\\)`__?"
       (lambda (match)
         (let ((text (string-trim (match-string 1 match))))
           (if (string-match "\\`\\(.+?\\)[ \t]*<\\(.+\\)>\\'" text)
               (format "[%s](%s)"
                       (string-trim (match-string 1 text))
                       (string-trim (match-string 2 text)))
             (format "`%s`" text))))
       line))))

(defun bragi--python-inline-lines (lines)
  "Return LINES with the inline markup of the prose in them read as Markdown.

A fenced block in LINES is code, and is left as it is written."
  (let ((in-code nil)
        (out '()))
    (dolist (line lines)
      (cond
       ((bragi--fence-p line)
        (setq in-code (not in-code))
        (push line out))
       (in-code (push line out))
       (t (push (bragi--python-inline line) out))))
    (nreverse out)))

(defun bragi--python-code-info (argument)
  "Return the info string of a fence for ARGUMENT, a directive's.

`.. code-block:: python' names the language of the code under it; a
directive with no language, or with one that is not a language -- `default',
`guess' -- leaves the fence without one."
  (let ((language (string-trim (or (car (split-string argument)) ""))))
    (cond
     ((member language '("py" "python3")) "python")
     ((member language '("" "default" "guess" "none")) "")
     (t language))))

(defun bragi--python-quote (column title text lines)
  "Return the lines of a Markdown quotation, written at COLUMN.

TITLE is the name of the admonition, in bold, TEXT what the directive says
beside it, and LINES the block under it, each line of the quotation begun
with `>' and written where the directive it comes from is, so that a
quotation inside a section stays inside it."
  (let ((indent (make-string column ?\s)))
    (cons (concat indent "> **" title "**"
                  (if (string-empty-p (string-trim text))
                      ""
                    (concat " — " text)))
          (mapcar (lambda (line)
                    (concat indent
                            (if (bragi--blank-p line)
                                ">"
                              (concat "> " (bragi--trim line)))))
                  lines))))

(defun bragi--python-version-line (column name version)
  "Return the line a reST version directive is shown as.

COLUMN is where the directive is written, NAME which of the three it is,
and VERSION what it marks: `.. versionadded:: 1.2' becomes a line of its
own, and `.. versionchanged::' and `.. deprecated::' the two beside it."
  (concat (make-string column ?\s)
          (let ((version (string-trim version)))
            (pcase name
              ("versionadded" (format "**Added in version %s.**" version))
              ("versionchanged" (format "**Changed in version %s.**" version))
              (_ (format "**Deprecated since version %s.**" version))))))

(defun bragi--python-literals (text)
  "Return TEXT with its reST literal blocks and directives read as Markdown.

A paragraph that ends in two colons has a block of code under it: the
colons are the one the sentence needs and the indented lines are the code,
which is fenced.  `.. code-block:: python' opens the same block, an
admonition becomes the quotation it is, and a version marker a line of its
own."
  (let ((lines (split-string text "\n"))
        (out '())
        (indent nil)
        (in-code nil))
    (while lines
      (let ((line (pop lines)))
        (cond
         ;; The block of code a `::' or a `.. code-block::' opened ends
         ;; where the indentation goes back.
         ((and indent
               (not (bragi--blank-p line))
               (<= (bragi--python-indent line) indent))
          (if (bragi--fence-p (car out))
              ;; The block the fence opened holds no code at all: the fence
              ;; says less than nothing, and goes with it.
              (pop out)
            (while (and out (bragi--blank-p (car out)))
              (pop out))
            ;; The fence is written where the paragraph it follows is, so
            ;; that a block inside a section stays inside it.
            (push (concat (make-string indent ?\s) "```") out))
          (setq indent nil)
          (push line lines))
         (indent
          ;; A blank line right under the fence is not code either.
          (unless (and (bragi--blank-p line)
                       (bragi--fence-p (car out)))
            (push line out)))
         (in-code
          (push line out)
          (when (bragi--fence-p line)
            (setq in-code nil)))
         ((bragi--fence-p line)
          (setq in-code t)
          (push line out))
         ((string-match "\\`\\.\\. \\([a-zA-Z-]+\\)::[ \t]*\\(.*\\)\\'"
                        (string-trim-left line))
          (let* ((name (downcase (match-string 1 line)))
                 (argument (string-trim (match-string 2 line)))
                 (kind (cdr (assoc-string name bragi--python-directives)))
                 (column (bragi--python-indent line)))
            (pcase kind
              ('code
               (push (concat (make-string column ?\s) "```"
                             (bragi--python-code-info argument))
                     out)
               (setq indent column))
              ('ignore nil)
              ((or 'admonition 'version)
               (let ((taken (bragi--python-take-block lines column)))
                 (setq lines (cdr taken))
                 (if (eq kind 'admonition)
                     (dolist (one (bragi--python-quote
                                   column
                                   (if (string= name "admonition")
                                       (or (car (split-string argument)) "Note")
                                     (capitalize name))
                                   (if (string= name "admonition") "" argument)
                                   (car taken)))
                       (push one out))
                   (push (bragi--python-version-line column name argument) out)
                   (push "" out)
                   (dolist (one (bragi--python-unindent (car taken)))
                     (push one out)))))
              (_
               (let ((taken (bragi--python-take-block lines column)))
                 (setq lines (cdr taken))
                 (push (concat (make-string column ?\s)
                               "**" (capitalize name) ":**"
                               (if (string-empty-p argument)
                                   ""
                                 (concat " " argument)))
                       out)
                 (dolist (one (car taken)) (push one out)))))))
         ;; `::' at the end of a paragraph introduces the code under it.
         ((string-match "\\`\\(.*?\\)::[ \t]*\\'" (string-trim-left line))
          (let ((phrase (string-trim-right (match-string 1 line)))
                (column (bragi--python-indent line)))
            (unless (string-empty-p phrase)
              (push (concat (make-string column ?\s) phrase ":") out))
            (push (concat (make-string column ?\s) "```") out)
            (setq indent column)))
         (t (push line out)))))
    (when indent
      (if (bragi--fence-p (car out))
          (pop out)
        (while (and out (bragi--blank-p (car out)))
          (pop out))
        (push (concat (make-string indent ?\s) "```") out)))
    (string-join (nreverse out) "\n")))

(defun bragi--python-doctests (text)
  "Return TEXT with the doctest examples in it fenced as code.

A line that begins with `>>>' is a session with the interpreter and the
lines under it what it printed, up to the blank line that ends the
session; Markdown reads the `>' as a quotation, so the block is fenced and
read as the code it is."
  (let ((in-code nil)
        (doctest nil)
        (out '()))
    (dolist (line (split-string text "\n"))
      (cond
       (doctest
        (if (bragi--blank-p line)
            (progn (push (concat doctest "```") out)
                   (setq doctest nil)
                   (push line out))
          (push line out)))
       ((bragi--fence-p line)
        (setq in-code (not in-code))
        (push line out))
       ((and (not in-code) (string-match "\\`\\([ \t]*\\)>>>" line))
        (setq doctest (match-string 1 line))
        (push (concat doctest "```pycon") out)
        (push line out))
       (t (push line out))))
    (when doctest (push (concat doctest "```") out))
    (string-join (nreverse out) "\n")))

(defun bragi--python-sections (text)
  "Return TEXT with its reST field lists and its sections read as Markdown.

The prose comes first, then the sections, the parameters first: a reST
field list -- `:param x:', `:returns:', `:raises ValueError:' -- is read
the way Sphinx reads it, a Google-style section is a title with an indented
list of names under it, and a NumPy-style one the same title over a rule.
A section is headed once however many times the docstring writes it."
  (let* ((types (bragi--python-field-types (bragi--python-field-entries text)))
         (lines (split-string text "\n"))
         (parts '())
         (body '())
         (prose '())
         (in-code nil))
    (cl-labels
        ((flush ()
           (let ((chunk (bragi--trim
                         (string-join (bragi--python-inline-lines
                                       (nreverse prose))
                                      "\n"))))
             (setq prose nil)
             (unless (string-empty-p chunk) (push chunk body)))))
      (while lines
        (let ((line (pop lines)))
          (cond
           ((bragi--fence-p line)
            (setq in-code (not in-code))
            (push line prose))
           (in-code (push line prose))
           ;; A NumPy-style section: a title with a rule under it.
           ((and (bragi--python-numpy-title line)
                 (bragi--python-rule-p (car lines)))
            (flush)
            (let ((title (bragi--python-numpy-title line))
                  (column (bragi--python-indent line)))
              (pop lines)
              (let ((taken (bragi--python-take-section lines column)))
                (setq lines (cdr taken))
                (push (bragi--python-section-part title 'numpy (car taken))
                      parts))))
           ;; A Google-style section: a title and the colon after it.
           ((bragi--python-google-title line)
            (flush)
            (let* ((title (bragi--python-google-title line))
                   (column (bragi--python-indent line))
                   (taken (bragi--python-take-block lines column)))
              (setq lines (cdr taken))
              (push (bragi--python-section-part title 'google (car taken))
                    parts)))
           ;; A reST field list: `:param x:' and its neighbours.
           ((bragi--python-field-line line)
            (flush)
            (let* ((entry (bragi--python-field-line line))
                   (column (bragi--python-indent line))
                   (taken (bragi--python-take-block lines column))
                   (rest (string-join
                          (bragi--python-unindent (car taken)) "\n"))
                   (part (bragi--python-field-part
                          (plist-put entry :description
                                     (string-trim
                                      (concat (plist-get entry :description)
                                              (if (string-empty-p
                                                   (string-trim rest))
                                                  ""
                                                (concat "\n" rest)))))
                          types)))
              (setq lines (cdr taken))
              (when part (push part parts))))
           (t (push line prose)))))
      (flush))
    (setq parts (nreverse parts))
    (bragi--python-group-sections parts (nreverse body))))

(defun bragi--python-group-sections (parts body)
  "Return PARTS, the sections of a docstring, as the Markdown they make.

BODY is the prose that came before them.  The parts are gathered by title
once, in the order they were written: a docstring may name a thousand
fields, and looking for each title's parts in the whole list would be a
thousand passes over it."
  (let ((groups (make-hash-table :test #'equal))
        (seen (make-hash-table :test #'equal))
        (order '()))
    (dolist (part parts)
      (unless (gethash (car part) seen)
        (puthash (car part) t seen)
        (push (car part) order))
      (puthash (car part) (cons part (gethash (car part) groups)) groups))
    (let* ((order (append (delq nil (mapcar (lambda (title)
                                              (and (gethash title seen) title))
                                            bragi--python-section-order))
                          (delq nil (mapcar (lambda (title)
                                              (unless (member title
                                                              bragi--python-section-order)
                                                title))
                                            (nreverse order)))))
           (paragraph (bragi--trim (string-join body "\n\n"))))
      (string-join
       (delq nil
             (cons (unless (string-empty-p paragraph) paragraph)
                   (mapcar (lambda (title)
                             (let ((chunks (reverse (gethash title groups))))
                               (unless (null chunks)
                                 (format "### %s\n\n%s"
                                         title
                                         (string-join
                                          (mapcar #'caddr chunks)
                                          (if (cl-every (lambda (part)
                                                          (eq (nth 1 part) 'item))
                                                        chunks)
                                              "\n"
                                            "\n\n"))))))
                           order)))
       "\n\n"))))

(defun bragi--python-to-markdown (text)
  "Turn the reST, Google or NumPy documentation in TEXT into Markdown.

The literal blocks and the directives are read first, so that a doctest
inside one of them is code and not a session to fence; then the doctests,
then the sections, which is the order in which each pass needs the text
the one before it wrote."
  (bragi--squeeze-blank-lines
   (bragi--python-sections
    (bragi--python-doctests
     (bragi--python-literals text)))))

(defun bragi--normalize (text &optional language)
  "Return TEXT as the Markdown a rendered docstring reads.

LANGUAGE, `jvm', `scheme', `rust', `elisp' or `python', is the syntax the
buffer writes docstrings in (see `bragi--language').  With it, a Javadoc
or KDoc comment is read as one however little syntax it uses -- a KDoc of
nothing but Markdown still has its `[references]' read as code -- a
Scheme docstring is read as Texinfo only when it is written as Texinfo,
a Rust one is read as Markdown, with the lines rustdoc compiles without
showing and the links it resolves read the way it reads them, and a Python
one has its field lists and its sections read as the headings and bullets
an IDE shows.
With no LANGUAGE the text itself decides, and anything else passes
through.  The entities a server escaped are turned back into characters
last, after the markup around them has been read, so that `&lt;T&gt;' is
a type and not a tag."
  (let* ((text (substring-no-properties text))
         (texinfo (and (not (memq language '(jvm rust comment elisp python)))
                       (bragi--texinfo-p text)))
         (javadoc (if language (eq language 'jvm)
                    (bragi--javadoc-p text)))
         (markdown (cond (texinfo (bragi--texinfo-to-markdown text))
                         (javadoc (bragi--javadoc-to-markdown text))
                         ((eq language 'rust) (bragi--rust-to-markdown text))
                         ((eq language 'python) (bragi--python-to-markdown text))
                         ((eq language 'elisp) (bragi--elisp-to-markdown text))
                         (t text))))
    (let ((out (bragi--unescape-entities
                (if (and (not (memq language '(rust comment elisp python)))
                         (or texinfo javadoc (string-match-p "^[ \t]*```" text)))
                    (bragi--break-code markdown)
                  markdown))))
      ;; A `;' comment is prose, and its blank lines are the paragraph
      ;; breaks of the file: one blank line is the paragraph, not three.
      (if (eq language 'comment)
          (bragi--squeeze-blank-lines out)
        out))))

(defun bragi--break-signature (line)
  "Break LINE, a long signature, after its top-level parameter commas."
  (if (or (<= (length line) bragi-signature-width)
          (not (string-match-p "(" line)))
      line
    (let ((depth 0) (out '()) (start 0) (i 0) (n (length line)) (opened nil))
      (while (< i n)
        (let ((c (aref line i)))
          (cond
           ((memq c '(?\( ?\[ ?\{))
            (when (and (= depth 0) (not opened) (eq c ?\())
              (setq opened t)
              (push (substring line start (1+ i)) out)
              (setq start (1+ i)))
            (cl-incf depth))
           ((and (eq c ?<) (> depth 0)) (cl-incf depth))
           ((and (eq c ?>) (> depth 1) (not (eq (and (> i 0) (aref line (1- i))) ?-)))
            (cl-decf depth))
           ((memq c '(?\) ?\] ?\}))
            (cl-decf depth)
            (when (and (= depth 0) (eq opened t) (eq c ?\)))
              (push (substring line start i) out)
              (setq start i opened 'done)))
           ((and (eq c ?,) (= depth 1) (eq opened t))
            (push (substring line start (1+ i)) out)
            (setq start (1+ i)))))
        (cl-incf i))
      (push (substring line start) out)
      (let ((parts (nreverse out)))
        (if (< (length parts) 3)
            line
          (concat (car parts) "\n"
                  (mapconcat (lambda (p) (concat "    " (string-trim p)))
                             (butlast (cdr parts)) "\n")
                  "\n" (car (last parts))))))))

(defun bragi--break-code (text)
  "Break the long signature lines of the fenced code blocks in TEXT."
  (let ((in nil))
    (mapconcat
     (lambda (line)
       (cond ((bragi--fence-p line) (setq in (not in)) line)
             (in (bragi--break-signature line))
             (t line)))
     (split-string text "\n") "\n")))

;;
;; ====== Extracting the documentation from the source ======
;;

(defun bragi--language ()
  "Return the docstring syntax of this buffer, or nil.

It is `jvm' for Java and Kotlin, `scheme' for Scheme and Guile, `rust' for
Rust, `elisp' for Emacs Lisp, and `python' for Python."
  (cond ((derived-mode-p 'java-mode 'java-ts-mode 'kotlin-mode 'kotlin-ts-mode)
         'jvm)
        ((derived-mode-p 'scheme-mode 'scheme-ts-mode)
         'scheme)
        ((derived-mode-p 'rust-mode 'rust-ts-mode 'rustic-mode)
         'rust)
        ((derived-mode-p 'python-mode 'python-ts-mode)
         'python)
        ((derived-mode-p 'emacs-lisp-mode 'lisp-interaction-mode
                         'emacs-lisp-ts-mode)
         'elisp)))

(defun bragi--starts-line-p (position)
  "Return non-nil when POSITION is the first non-blank thing on its line."
  (save-excursion
    (goto-char position)
    (skip-chars-backward " \t")
    (= (point) (line-beginning-position))))

(defun bragi--ends-line-p (position)
  "Return non-nil when only whitespace follows POSITION on its line."
  (save-excursion
    (goto-char position)
    (skip-chars-forward " \t")
    (eolp)))

(defun bragi--jvm-text (beg end)
  "Return the documentation of the JVM comment BEG..END, without its gutter."
  (let* ((raw (bragi--trim (buffer-substring-no-properties beg end)))
         (body (if (string= raw "/**/")
                   ""
                 (string-remove-suffix "*/" (string-remove-prefix "/**" raw)))))
    (bragi--trim
     (string-join
      (mapcar (lambda (line)
                (if (string-match "\\`[ \t]*\\*[ \t]?" line)
                    (substring line (match-end 0))
                  line))
              (split-string body "\n"))
      "\n"))))

(defun bragi--dedent (text)
  "Return TEXT with the indentation its lines share taken off.
A multi-line string is written inside a form, so its lines carry the
form's indentation; a line meant to be code keeps what it has beyond the
shortest indentation of the string."
  (let* ((lines (split-string text "\n"))
         (rest (cdr lines))
         (indents (delq nil
                        (mapcar (lambda (line)
                                  (unless (bragi--blank-p line)
                                    (if (string-match "\\`[ \t]*" line)
                                        (match-end 0)
                                      0)))
                                rest)))
         (common (if indents (apply #'min indents) 0)))
    (if (zerop common)
        text
      (string-join
       (cons (car lines)
             (mapcar (lambda (line)
                       (if (>= (length line) common)
                           (substring line common)
                         line))
                     rest))
       "\n"))))

(defun bragi--scheme-text (beg end)
  "Return the documentation of the Scheme string BEG..END, without its quotes."
  (let ((text (replace-regexp-in-string
               ;; A backslash before a newline continues the line.
               "\\\\\n[ \t]*" ""
               (buffer-substring-no-properties (1+ beg) (1- end))))
        (out '())
        (position 0))
    (while (string-match "\\\\\\(?:x\\([0-9a-fA-F]+\\);\\([ \t\n]*\\)\\|\\(.\\)\\)"
                         text position)
      (push (substring text position (match-beginning 0)) out)
      (push (if (match-string 1 text)
                (let ((code (string-to-number (match-string 1 text) 16)))
                  (if (and (> code 0) (< code #x110000))
                      (char-to-string code)
                    (match-string 0 text)))
              (pcase (match-string 3 text)
                ("n" "\n") ("t" "\t") ("r" "\r") ("a" "\a") ("b" "\b")
                ("f" "\f") ("v" "\v") ("0" "\0") ("\"" "\"") ("\\" "\\")
                ;; An escape Scheme does not have is left as written.
                (other (concat "\\" other))))
            out)
      (setq position (match-end 0)))
    (push (substring text position) out)
    (bragi--dedent (apply #'concat (nreverse out)))))

;;
;; ====== Python strings ======
;;
;; A Python docstring is a string literal, written with one quote or with
;; three, and the prefix in front of it -- `r', `b', `u', `f' and their
;; pairs -- says how its backslashes are read rather than what it says.

(defconst bragi--python-quote-re
  "\\`[rRuUbBfF]\\{0,2\\}\\(\"\"\"\\|'''\\|\"\\|'\\)"
  "The prefix and the quote a Python string is written with.")

(defconst bragi--python-escapes
  '(("n" . "\n") ("t" . "\t") ("r" . "\r") ("a" . "\a") ("b" . "\b")
    ("f" . "\f") ("v" . "\v") ("\\" . "\\") ("'" . "'") ("\"" . "\"")
    ;; A backslash before a newline continues the line.
    ("\n" . ""))
  "The one-letter escapes Python reads in a string, and what each stands for.")

(defun bragi--python-character (code fallback)
  "Return the character CODE names, or FALLBACK when it names none."
  (if (and (> code 0) (< code #x110000)
           (not (and (>= code #xD800) (<= code #xDFFF))))
      (char-to-string code)
    fallback))

(defun bragi--python-unescape (text)
  "Return TEXT with the escapes Python reads in a string turned into characters.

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
  "Return the documentation of the Python string BEG..END, without its quotes.

The prefix of the string and its quotes are the syntax of it, not the
documentation; the escapes of a string that is not raw are the characters
Python reads them as, and the indentation the lines of the docstring share
-- that of the form it is written in -- is taken off."
  (let* ((raw (buffer-substring-no-properties beg end))
         (quote (and (string-match bragi--python-quote-re raw)
                     (match-string 1 raw)))
         (body (if quote (substring raw (match-end 0)) raw)))
    (if (not quote)
        (bragi--dedent body)
      (setq body (string-remove-suffix quote body))
      (unless (bragi--python-raw-p raw)
        (setq body (bragi--python-unescape body)))
      (bragi--trim (bragi--dedent body)))))

;;
;; ====== Rust doc comments ======
;;

(defun bragi--rust-hidden-line (line)
  "Return LINE, a line of a Rust example, as rustdoc shows it.

A line that starts with `# ' is compiled but not shown, and a line that
starts with `##' is shown with one hash, which is how an example that
needs a `use' or a `main' is written."
  (cond
   ((string-match "\\`[ \t]*# \\(.*\\)\\'" line) (match-string 1 line))
   ((string-match "\\`[ \t]*##\\(.*\\)\\'" line)
    (concat "#" (match-string 1 line)))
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
                  (eq (aref after 0) ?\())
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
      (let* ((body (string-trim raw))
             (body (if (string-match "\\`/\\(?:\\*\\*\\|\\*!\\)" body)
                       (substring body (match-end 0))
                     body))
             (body (string-remove-suffix "*/" body)))
        (bragi--trim
         (string-join
          (mapcar (lambda (line)
                    (if (string-match "\\`[ \t]*\\*[ \t]?" line)
                        (substring line (match-end 0))
                      line))
                  (split-string body "\n"))
          "\n"))))))

;;
;; ====== Finding the docstrings in a region ======
;;

(defun bragi--jvm-comment-end (open nested)
  "Return the position after the comment that starts at OPEN, or nil.

NESTED says a `/*' inside the comment opens another one, as it does in
Kotlin: a KDoc may hold a commented-out block and still be one comment.
In Java the first `*/' closes it, so this costs one search."
  (save-excursion
    (goto-char open)
    (if (not nested)
        (search-forward "*/" nil t)
      (let ((depth 0) end)
        ;; The opening `/*' is the first match, and the one that makes the
        ;; count 1: a `*/' at depth 0 is the end.
        (while (and (not end) (re-search-forward "/\\*\\|\\*/" nil t))
          (setq depth (if (string= (match-string 0) "/*")
                          (1+ depth)
                        (1- depth)))
          (when (<= depth 0)
            (setq end (point))))
        end))))

(defun bragi--jvm-ranges (beg end)
  "Return the JVM doc comments overlapping BEG..END as (BEG . END) pairs."
  (let ((start (save-excursion
                 (let ((state (syntax-ppss beg)))
                   (if (nth 4 state) (nth 8 state) beg))))
        (nested (and (derived-mode-p 'kotlin-mode 'kotlin-ts-mode) t))
        ranges)
    (save-excursion
      (goto-char start)
      (while (re-search-forward "/\\*\\*" end t)
        (let ((open (match-beginning 0)))
          (when (save-excursion
                  (let ((state (syntax-ppss (+ open 2))))
                    (and (nth 4 state) (= (nth 8 state) open))))
            (let ((close (bragi--jvm-comment-end open nested)))
              (when close
                (push (cons open close) ranges)
                (goto-char close)))))))
    (nreverse ranges)))

(defconst bragi--scheme-definition-heads
  '(define define* define-public define-syntax define-syntax-rule lambda)
  "The Scheme forms whose body begins with a docstring.")

(defun bragi--scheme-head (list-start)
  "Return the symbol after the open paren at LIST-START, or nil."
  (save-excursion
    (goto-char (1+ list-start))
    (forward-comment (point-max))
    (skip-chars-forward " \t\n")
    (when (looking-at "[^][() \t\n;\"']+")
      (intern (match-string-no-properties 0)))))

(defun bragi--scheme-docstring-p (start)
  "Return non-nil when the string at START is a Scheme docstring.

A docstring is the first expression of a body: it follows the argument
list of a `define', a `lambda' or a `define-syntax', with only whitespace
and comments between them.  A string that is a value -- `(define x
\"value\")', the argument of a call -- is not one."
  (let* ((state (save-excursion (syntax-ppss start)))
         (list-start (car (last (nth 9 state))))
         (head (and list-start (bragi--scheme-head list-start))))
    (and (memq head bragi--scheme-definition-heads)
         (condition-case nil
             (save-excursion
               (goto-char (1+ list-start))
               (forward-comment (point-max))
               (skip-chars-forward " \t\n")
               (forward-sexp 1)          ; the head symbol
               (forward-comment (point-max))
               (skip-chars-forward " \t\n")
               ;; The argument list: a list, or for `lambda' also a symbol.
               (cond ((eq (char-after) ?\()
                      (forward-sexp 1))
                     ((eq head 'lambda)
                      (forward-sexp 1))
                     (t (signal 'scan-error nil)))
               (forward-comment (point-max))
               (skip-chars-forward " \t\n")
               (= (point) start))
           (error nil)))))

(defun bragi--scheme-ranges (beg end)
  "Return the Scheme docstrings overlapping BEG..END as (BEG . END) pairs."
  (let ((state (save-excursion (syntax-ppss beg)))
        ranges)
    (when (or (nth 3 state)
              (save-excursion (goto-char beg) (search-forward "\"" end t)))
      (save-excursion
        (goto-char (if (nth 3 state) (nth 8 state) beg))
        (while (< (point) end)
          (let ((state (syntax-ppss)))
            (cond
             ((nth 3 state)
              (let* ((start (nth 8 state))
                     (stop (condition-case nil (scan-sexps start 1) (error nil))))
                (when (and stop (bragi--scheme-docstring-p start))
                  (push (cons start stop) ranges))
                (goto-char (min (or stop end) end))))
             ((nth 4 state)
              (let ((start (nth 8 state)))
                (goto-char start)
                (forward-comment 1)
                ;; A comment the syntax table reports but `forward-comment'
                ;; does not move over would otherwise be visited forever.
                (when (<= (point) start) (forward-char 1))))
             (t
              ;; The text between strings is skipped in one go: only a
              ;; quote can begin the docstring this is looking for, and a
              ;; file is much longer than the docstrings in it.
              (skip-chars-forward "^\"" end)
              (when (< (point) end) (forward-char 1))))))))
    (nreverse ranges)))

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
         ((>= (point) limit))
         ((eq (char-after) ?\\) (forward-char (min 2 (- limit (point)))))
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
    (eq (char-before) ?:)))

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
            (if (not (bragi--python-line-ends-in-colon-p))
                ;; Code, but a statement that opens no block.
                (setq done t)
              (push (bragi--python-line-text) lines)
              (setq depth (bragi--python-bracket-depth (car lines)))
              (when (zerop depth) (setq done t))))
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
       ((eq (char-before) ?:)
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
           ((eq char ?#) (forward-line 1))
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
        (let ((start (match-beginning 1))
              (marker (match-string 1)))
          ;; A fourth slash, on this line or before the three, makes it a
          ;; plain comment: Emacs' regexp engine has no lookahead to say so.
          (when (and (not (eq (char-before start) ?/))
                     (if (string= marker "///")
                         (not (eq (char-after (match-end 1)) ?/))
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
                                       (not (eq (char-after at) ?/))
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

;;
;; ====== Rendering one docstring ======
;;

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
     ((memq 'markdown-italic-face faces) 'bragi-emphasis)
     ((memq 'markdown-blockquote-face faces) 'bragi-emphasis)
     ((memq 'markdown-link-face faces) 'bragi-link)
     ((null face) 'bragi-prose)
     ;; A Markdown face with none of its own -- the bullet of a list, a
     ;; footnote mark -- is prose: left as it is, it would be the one run in
     ;; the fixed-pitch family, and in upright text, in the whole docstring.
     ((cl-every (lambda (candidate)
                  (and (symbolp candidate)
                       (string-prefix-p "markdown-" (symbol-name candidate))))
                faces)
      'bragi-prose)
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
  "Rendered docstrings, by the language and the text they were made from.")

(defvar bragi--cache-order nil
  "The keys of `bragi--cache', oldest first.

A docstring that has not changed is rendered once and looked up after
that, and the cache is what makes scrolling a file of them cheap.  It has
a size, so it must forget; forgetting the oldest entry is not the same as
forgetting all of them, which is what a fontification pass over a file
with more docstrings than the cache holds would otherwise cost.")

(defun bragi--cache-put (key value)
  "Put an entry in the cache, under KEY, with VALUE as its rendering.

KEY is what the rendering was made from, and VALUE is the string it
produced.  The oldest eighth of the entries goes at once rather than one at
a time: the cache is filled by a pass over a whole file, so the choice is
between one cheap pass over it now and a shift of the queue on every
entry."
  (when (> bragi-cache-size 0)
    (when (>= (hash-table-count bragi--cache) bragi-cache-size)
      (let ((drop (max 1 (/ bragi-cache-size 8))))
        (while (and bragi--cache-order (> drop 0))
          (remhash (pop bragi--cache-order) bragi--cache)
          (cl-decf drop)))
      ;; The order is only a record of what was put in; a cache that was
      ;; emptied under it, by a caller or by a test, is emptied whole.
      (when (>= (hash-table-count bragi--cache) bragi-cache-size)
        (clrhash bragi--cache)))
    (puthash key value bragi--cache)
    (setq bragi--cache-order (nconc bragi--cache-order (list key)))))

(defun bragi--display (text &optional language)
  "Return the display string for TEXT, rendering and caching it once.

LANGUAGE is part of the key: the same text read as KDoc and as Scheme is
two renderings, not one."
  (let ((key (cons (or language 'any) text)))
    (or (gethash key bragi--cache)
        (let ((rendered (ignore-errors (bragi--render-string text language))))
          (when rendered
            (bragi--cache-put key rendered))
          rendered))))


;;
;; ====== Drawing and clearing the overlays ======
;;

(defun bragi--clear (beg end)
  "Remove the rendered docstring overlays between BEG and END."
  (dolist (overlay (overlays-in beg end))
    (when (overlay-get overlay 'bragi)
      (delete-overlay overlay))))

(defvar-local bragi--reported nil
  "Whether a failure has been reported in this buffer.

A reader that fails once fails on every fontification pass of the same
text, and a message on each of them would be worse than the failure.")

(defvar bragi--generation 0
  "The number the docstrings of the last fontification pass were drawn with.

A pass draws the docstrings it finds and then removes the ones left over
from an earlier pass; an overlay that is drawn again is the same overlay,
so that a buffer whose text has not changed is not rebuilt every time
jit-lock asks about a region of it.")

(defun bragi--clear-stale (beg end)
  "Remove the docstring overlays between BEG and END that this pass did not draw."
  (dolist (overlay (overlays-in beg end))
    (when (and (overlay-get overlay 'bragi)
               (/= (or (overlay-get overlay 'bragi-generation) -1)
                   bragi--generation))
      (delete-overlay overlay))))

(defun bragi--indent (string indent)
  "Prefix each line of STRING but the first with INDENT spaces."
  (if (zerop indent)
      string
    (string-replace "\n" (concat "\n" (make-string indent ?\s)) string)))

(defun bragi--overlay-at (beg end)
  "Return the docstring overlay that covers exactly BEG..END, or nil."
  (cl-find-if (lambda (overlay)
                (and (overlay-get overlay 'bragi)
                     (= (overlay-start overlay) beg)
                     (= (overlay-end overlay) end)))
              (overlays-in beg end)))

(defun bragi--draw (beg end &optional comment)
  "Draw the docstring BEG..END in place, unless point is inside it.
With COMMENT, BEG..END is an ordinary comment, read with the reader
`bragi--comment-reader' gives its language."
  (unless (or (<= beg (point) end)
              (> (- end beg) bragi-max-size)
              (not (bragi--starts-line-p beg))
              (not (bragi--ends-line-p end)))
    (let* ((language (bragi--language))
           (reader (if comment (bragi--comment-reader language) language))
           ;; A docstring whose text cannot be read is left as source: one
           ;; comment that defeats the reader is no reason to lose the
           ;; rendering of the ones around it, and none at all to lose a
           ;; fontification pass.
           (text (ignore-errors
                   (if comment
                       (let ((text (bragi--comment-text beg end)))
                         ;; An Emacs comment quotes a symbol the way its
                         ;; docstrings do.
                         (if (eq language 'elisp)
                             (bragi--elisp-to-markdown text)
                           text))
                     (pcase language
                       ('jvm (bragi--jvm-text beg end))
                       ('scheme (bragi--scheme-text beg end))
                       ('rust (bragi--rust-text beg end))
                       ('python (bragi--python-text beg end))
                       ('elisp (bragi--elisp-text beg end)))))))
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
A failure is reported once per buffer and the text is left as source."
  (let ((language (bragi--language)))
    (when language
      (with-silent-modifications
        (setq bragi--generation (1+ bragi--generation))
        (condition-case error
            (progn
              (when (memq language bragi-languages)
                (dolist (range (pcase language
                                 ('jvm (bragi--jvm-ranges beg end))
                                 ('scheme (bragi--scheme-ranges beg end))
                                 ('rust (bragi--rust-ranges beg end))
                                 ('python (bragi--python-ranges beg end))
                                 ('elisp (bragi--elisp-ranges beg end))))
                  (bragi--draw (car range) (cdr range))))
              (dolist (range (bragi--comment-ranges beg end))
                (bragi--draw (car range) (cdr range) t)))
          (error
           (unless bragi--reported
             (setq bragi--reported t)
             (message "bragi: %s" (error-message-string error)))))
        ;; A comment edited back to `/*', or a string edited out of the body
        ;; of a definition, is no docstring any more: what this pass did not
        ;; draw is what no longer belongs to the buffer.
        (bragi--clear-stale beg end)))))


;;
;; ====== Following point ======
;;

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

;;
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
scaffolding rustdoc hides.  A Python docstring is read in the style its
project writes it in -- reST, Google or NumPy: its `:param x:' fields and
its `Args:' sections become the headings and bullets an IDE shows, and a
doctest is fenced as the session with the interpreter it is.

An ordinary comment is read with the same reader: the `//', `/* */', `;'
and `#' marks go, its Markdown, lists, `code' and headings are laid out,
and a Scheme line of three semicolons is the section heading it writes.
What is read is `bragi-languages' and, for comments, `bragi-comments'
and `bragi-comment-languages'; the faces are the
`bragi-*' ones, and the size and cache are the two customizations
above.  What point is on shows its source, so editing never sees the
rendering."
  :lighter nil
  (if bragi-mode
      (progn
        (jit-lock-register #'bragi--fontify)
        (add-hook 'post-command-hook #'bragi--follow nil t)
        (font-lock-flush))
    (jit-lock-unregister #'bragi--fontify)
    (remove-hook 'post-command-hook #'bragi--follow t)
    (bragi--clear (point-min) (point-max))
    (setq bragi--open nil)))

(defun bragi--enable ()
  "Turn on `bragi-mode' in this buffer."
  (bragi-mode 1))

(dolist (hook '(java-mode-hook java-ts-mode-hook kotlin-mode-hook
                kotlin-ts-mode-hook scheme-mode-hook scheme-ts-mode-hook
                rust-mode-hook rust-ts-mode-hook python-mode-hook
                python-ts-mode-hook emacs-lisp-mode-hook
                lisp-interaction-mode-hook emacs-lisp-ts-mode-hook))
  (add-hook hook #'bragi--enable))

(provide 'bragi)

;;; bragi.el ends here
