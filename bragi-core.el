;;; bragi-core.el --- The shared text of bragi's readers -*- lexical-binding: t -*-

;; Copyright © Josep Bigorra <jjbigorra@gmail.com>

;; Author: Josep Bigorra <jjbigorra@gmail.com>
;; URL: https://github.com/jjba23/bragi.el
;; SPDX-License-Identifier: MIT

;;; Commentary:

;; The faces a rendered docstring reads with, the customizations, and the
;; handful of text functions every reader of this package is written with: a
;; regexp replacement that reads a backslash as one, a trim that looks at the
;; ends of a string rather than over the whole of it, the answer to "is this
;; line blank", "is this line a fence", the blank-line squeeze, the long
;; signature break, and the line-based helpers the readers share.
;;
;; `bragi--replace', `bragi--trim' and the rest are here rather than in the
;; file that needs them because every reader needs them, and a docstring reader
;; is mostly text: the same three lines read a Javadoc comment, a Texinfo
;; `@code', and a Python field list.

;;; Code:

(require 'cl-lib)
(require 'subr-x)

(defgroup bragi nil
  "Docstrings and comments, rendered in place."
  :group 'text
  :prefix "bragi-")

(defgroup bragi-reading nil
  "What bragi reads, and what reading it costs.

`bragi-languages' says which syntaxes have their docstrings read,
`bragi-comments' and `bragi-comment-languages' which comments are read
beside them, and `bragi-max-size' and `bragi-cache-size' what a pass over a
buffer is allowed to take."
  :group 'bragi)

(defgroup bragi-modes nil
  "The modes `bragi-mode' turns itself on in.

Add a major mode to `bragi-mode-hooks' and open a file in it; a mode that is
not there is turned on by hand, with `(add-hook \\='the-mode-hook
#\\='bragi-mode)' or `M-x bragi-mode'."
  :group 'bragi)

(defgroup bragi-faces nil
  "How a rendered docstring looks.

Each face inherits one the theme already paints -- the prose family, the
monospace one, a heading's colour, a link -- so a rendered docstring
changes with the theme like the text around it, and nothing here is a colour
of its own.  `bragi-prose-italic' says whether the prose is drawn in italics
and the two upright faces are what it is drawn with when it is not; each of
those is written as its sloped face and one attribute, so a theme moves both
with it.  `M-x customize-group' on `bragi-faces' changes one."
  :group 'bragi)

(defcustom bragi-max-size 20000
  "Largest docstring, in characters, that is rendered.
A larger one is left as source: a documentation comment is not a place
where a layout pass should be allowed to take a noticeable amount of time."
  :type 'natnum
  :group 'bragi-reading)

(defcustom bragi-cache-size 512
  "How many rendered docstrings are kept.
The cache is by text, so the entries are whole rendered documents; a
project that changes its comments often would otherwise keep every version
of every comment read this session.  A file may hold more docstrings than
this -- a library module holds a hundred and more -- and the entry that is
forgotten is the oldest one, so that a pass over such a file renders what
does not fit and looks up the rest."
  :type 'natnum
  :group 'bragi-reading)

(defcustom bragi-languages
  '(jvm scheme rust javascript elixir common-lisp haskell elisp python)
  "The docstring syntaxes this renders.
`jvm' is Java and Kotlin, `scheme' is Scheme and Guile, `rust' is Rust,
`javascript' is JavaScript and TypeScript, `elixir' is Elixir,
`common-lisp' is Common Lisp, `haskell' is Haskell, `elisp' is Emacs Lisp,
and `python' is Python.  A language left out is left as source, with its
comments still read when `bragi-comments' says so.

A language that writes no docstring is not here: YAML, Nix, a shell script,
a Dockerfile and a configuration file write comments and nothing else, and
are read through `bragi-comment-languages'."
  :type '(set (const jvm) (const scheme) (const rust) (const javascript)
              (const elixir) (const common-lisp) (const haskell)
              (const elisp) (const python))
  :group 'bragi-reading)

(defcustom bragi-comments t
  "Render ordinary comments as well as docstrings.
A comment that is not documentation -- a `//' run, a `/* ... */' block,
a Scheme `;' run, a Python `#' or a Nix one -- is shown as the Markdown it
is written in, with the same faces and the same readers: prose in the
sans-serif family (in italic unless `bragi-prose-italic' says otherwise),
`code' and fenced examples in the monospace face, lists and headings laid
out.  A comment that follows code on its line is left alone, and so is a
documentation comment, which the docstring readers draw."
  :type 'boolean
  :group 'bragi-reading)

(defcustom bragi-comment-languages
  '(jvm scheme rust javascript elixir common-lisp haskell yaml nix shell
        dockerfile conf elisp python)
  "The languages whose ordinary comments are rendered.
Only read when `bragi-comments' is non-nil; a language left out
keeps its comments as source.  `yaml', `nix', `shell', `dockerfile' and
`conf' are here alone: a file of theirs holds comments and no docstring, so
a `#' run in one is read as the prose it is, with the same layout a Python
or Emacs Lisp comment gets.  `conf' is the comment a configuration mode
gives its buffer -- `conf-mode' and its children, a Makefile, a CMake file,
CSS, TOML, and the line comments of Lua, Ruby, Perl and SQL -- and the mark
it is written with is the buffer's own `comment-start'."
  :type '(set (const jvm) (const scheme) (const rust) (const javascript)
              (const elixir) (const common-lisp) (const haskell)
              (const yaml) (const nix) (const shell) (const dockerfile)
              (const conf) (const elisp) (const python))
  :group 'bragi-reading)

(defconst bragi-signature-width 80
  "Width at which a long signature in a rendered docstring is broken.")

;; ====== The faces a rendered docstring reads with ======
;;
;; Each face inherits one the palette already paints -- the prose family,
;; the monospace one, a heading's colour, a link -- so a rendered docstring
;; changes with the theme like the text around it, and nothing here is a
;; colour of its own.

(defcustom bragi-prose-italic t
  "Whether the prose of a rendered docstring is italic.

A docstring is a quotation of the code it documents, and the slope is what
says so at a glance, so the prose is drawn in italics by default while the
code, the signatures and the headings stay upright.  It is also the one
choice a reader most often wants back, which is why it is a variable of its
own rather than a face a reader has to describe again.

With it nil the prose is drawn in `bragi-prose-upright' -- `bragi-prose'
without the slope and otherwise the same face -- and `*emphasised*' text in
`bragi-emphasis-upright', which is the bold it is either way.  A `**strong**'
word is bold in both, and a heading is upright in both.

Setting it draws every buffer the mode is on in again, since a rendering
keeps the faces it was made with; `M-x bragi-refresh' is the same by hand.
Only a `set' of the variable redraws: a `let' binding is a question about
what the option does, rather than a change to what it says, and it is
answered by the faces the drawing of that binding picks.

A theme or a reader that repaints `bragi-prose' or `bragi-emphasis' moves
the upright faces with them, because each is written as its sloped face
and one attribute."
  :type 'boolean
  :group 'bragi-faces)

(defface bragi-prose '((t :inherit (variable-pitch italic)))
  "Face of the prose of a rendered docstring.

The prose is italic in every language this reads, and the code, the
signatures and the headings are not: a quotation of the documentation,
set apart from the code it documents.  `bragi-prose-italic' turns the
slope off, and `bragi-prose-upright' is the face that answers for it."
  :group 'bragi-faces)

(defface bragi-prose-upright '((t :inherit bragi-prose :slant normal))
  "Face of the prose of a rendered docstring when it is not italic.

It is `bragi-prose' with the one attribute `bragi-prose-italic' is about
taken off, so a theme that repaints the prose repaints this with it.  It
is what the mode draws the prose in when that option is nil."
  :group 'bragi-faces)

(defface bragi-code '((t :inherit fixed-pitch))
  "Face of the code and signatures of a rendered docstring."
  :group 'bragi-faces)

(defface bragi-heading
  '((t :inherit (variable-pitch font-lock-function-name-face) :weight bold))
  "Face of a heading in a rendered docstring."
  :group 'bragi-faces)

(defface bragi-strong '((t :inherit (variable-pitch bold) :slant normal))
  "Face of strong text in a rendered docstring.

Upright, because the prose around it is already italic."
  :group 'bragi-faces)

(defface bragi-emphasis '((t :inherit (variable-pitch italic bold)))
  "Face of emphasised text in a rendered docstring.

Bold, because the prose around it is already italic.  A blockquote is
drawn with it too, as the emphasis it is."
  :group 'bragi-faces)

(defface bragi-emphasis-upright '((t :inherit bragi-emphasis :slant normal))
  "Face of emphasised text in a rendered docstring when the prose is upright.

Upright, because the prose around it is upright: the weight is what marks
the emphasis then, and the face is `bragi-emphasis' without the slope it
no longer needs."
  :group 'bragi-faces)

(defface bragi-link '((t :inherit (variable-pitch link)))
  "Face of a link in a rendered docstring."
  :group 'bragi-faces)

;; ====== HTML entities ======

(defconst bragi--code-point-limit 1114112
  "One past the highest code point a string can hold.

`#x110000', written in decimal because the formatter this package is laid
out with puts a space after the `#' of a radix literal -- `# x110000' is
not a number -- and a literal it would respell is a literal the source
cannot keep.")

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
  "Return TEXT with the HTML entities it holds turned into characters."
  (let ((text (bragi--replace
               "&#x\\([0-9a-fA-F]+\\);\\|&#\\([0-9]+\\);"
               (lambda (match)
                 (let ((hex (match-string 1 match)))
                   (let ((code (string-to-number (or hex (match-string 2 match))
                                                 (if hex 16 10))))
                     (if (and (> code 0) (< code bragi--code-point-limit))
                       (char-to-string code)
                       match))))
               text)))
    (dolist (entity bragi--entities)
      (setq text (string-replace (car entity) (cdr entity) text)))
    text))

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
             (when (and (= depth 0) (not opened) (eql c ?\())
               (setq opened t)
               (push (substring line start (1+ i)) out)
               (setq start (1+ i)))
             (cl-incf depth))
            ((and (eql c ?<) (> depth 0)) (cl-incf depth))
            ((and (eql c ?>) (> depth 1) (not (eql (and (> i 0) (aref line (1- i))) ?-)))
             (cl-decf depth))
            ((memq c '(?\) ?\] ?\}))
             (cl-decf depth)
             (when (and (= depth 0) (eq opened t) (eql c ?\)))
               (push (substring line start i) out)
               (setq start i opened 'done)))
            ((and (eql c ?,) (= depth 1) (eq opened t))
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

(defun bragi--indent (string indent)
  "Prefix each line of STRING but the first with INDENT spaces."
  (if (zerop indent)
    string
    (string-replace "\n" (concat "\n" (make-string indent ?\s)) string)))

;; ====== Extracting the documentation from the source ======
(defun bragi--language ()
  "Return the docstring syntax of this buffer, or nil.

It is `jvm' for Java and Kotlin, `scheme' for Scheme and Guile, `rust' for
Rust, `javascript' for JavaScript and TypeScript, `yaml' for YAML, `nix'
for Nix, `shell' for shell scripts, `dockerfile' for a Dockerfile, `conf'
for a configuration file and the modes that write its comments -- a
`conf-mode' file, a Makefile, a CMake file, a CSS or SCSS one, a TOML one,
and the line comments of Lua, Ruby, Perl and SQL -- `elixir' for Elixir,
`common-lisp' for Common Lisp, `haskell' for Haskell, `elisp' for Emacs
Lisp, and `python' for Python.  A buffer that writes no docstring -- JSON,
which `js-mode' also turns on -- has none."
  (cond ((derived-mode-p 'js-json-mode 'json-mode 'json-ts-mode)
         nil)
        ((derived-mode-p 'java-mode 'java-ts-mode 'kotlin-mode 'kotlin-ts-mode)
         'jvm)
        ((derived-mode-p 'scheme-mode 'scheme-ts-mode)
         'scheme)
        ((derived-mode-p 'rust-mode 'rust-ts-mode 'rustic-mode)
         'rust)
        ((derived-mode-p 'js-mode 'js-ts-mode 'js2-mode 'rjsx-mode
                         'typescript-mode 'typescript-ts-mode 'tsx-ts-mode)
         'javascript)
        ((derived-mode-p 'yaml-mode 'yaml-ts-mode)
         'yaml)
        ((derived-mode-p 'nix-mode 'nix-ts-mode)
         'nix)
        ((derived-mode-p 'sh-mode 'bash-ts-mode)
         'shell)
        ((derived-mode-p 'dockerfile-mode 'dockerfile-ts-mode)
         'dockerfile)
        ;; A configuration file writes the comment its mode gives it, and
        ;; the formats that are all comments are read here too: what they
        ;; have in common is that their comments are the documentation, and
        ;; what they do not is the mark they write them with.
        ((derived-mode-p 'conf-mode 'makefile-mode 'cmake-mode 'cmake-ts-mode
                         'css-mode 'css-ts-mode 'scss-mode
                         'toml-mode 'toml-ts-mode
                         'lua-mode 'lua-ts-mode
                         'ruby-mode 'ruby-ts-mode
                         'perl-mode 'cperl-mode
                         'sql-mode)
         'conf)
        ((derived-mode-p 'python-mode 'python-ts-mode)
         'python)
        ((derived-mode-p 'elixir-mode 'elixir-ts-mode)
         'elixir)
        ((derived-mode-p 'emacs-lisp-mode 'lisp-interaction-mode
                         'emacs-lisp-ts-mode)
         'elisp)
        ;; `lisp-mode' is Common Lisp, and `emacs-lisp-mode' derives from
        ;; `lisp-data-mode' rather than from it, so the two do not shadow
        ;; each other; the elisp clause is above for a mode of another
        ;; package that derives from it.
        ((derived-mode-p 'lisp-mode)
         'common-lisp)
        ((derived-mode-p 'haskell-mode 'haskell-ts-mode)
         'haskell)))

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

(defun bragi--dedent (text &optional margin)
  "Return TEXT with the indentation its lines share taken off.
A multi-line string is written inside a form, so its lines carry the
form's indentation; a line meant to be code keeps what it has beyond the
shortest indentation of the string.

MARGIN, when given, is the most indentation to take off: a block comment
whose lines are all indented by the alignment of its own opener has an
indentation to lose, and a line of code under it has an indentation to
keep, so the amount taken off is the shorter of the two."
  (let* ((lines (split-string text "\n"))
         (rest (cdr lines))
         (indents (delq nil
                        (mapcar (lambda (line)
                                  (unless (bragi--blank-p line)
                                    (if (string-match "\\`[ \t]*" line)
                                      (match-end 0)
                                      0)))
                                rest)))
         (shared (if indents (apply #'min indents) 0))
         (common (if margin (min shared margin) shared)))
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

(provide 'bragi-core)

;;; bragi-core.el ends here
