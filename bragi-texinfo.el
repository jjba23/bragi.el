;;; bragi-texinfo.el --- Texinfo and Scribble docstrings -*- lexical-binding: t -*-

;; Copyright © Josep Bigorra <jjbigorra@gmail.com>

;; Author: Josep Bigorra <jjbigorra@gmail.com>
;; URL: https://github.com/jjba23/bragi.el
;; SPDX-License-Identifier: MIT

;;; Commentary:

;; A Scheme docstring is a string literal whose prose is often Texinfo --
;; Guile, Guix and Emacs write their manuals that way -- and a Racket one is
;; Scribble, the same idea with brackets.  This reads them: `@deffn' and
;; `@defun' become signatures, `@itemize' and `@table' lists, `@example' a
;; block of code, and `@code', `@var', `@emph' and their neighbours the markup
;; they stand for, with the quotes and the commands read inside out so that a
;; command inside a command is turned the right way.
;;
;; The string a Scheme file documents a definition with is found here too: it
;; is the one that opens the body of a `define', a `lambda' or a
;; `define-syntax', and no other string of the file is read.

;;; Code:

(require 'bragi-core)

;; ====== Texinfo becomes Markdown ======

(defconst bragi--texinfo-definitions
  '("deffn" "deffnx" "defun" "defunx" "defmac" "defmacx" "defspec" "defspecx"
    "defvar" "defvarx" "defopt" "defoptx" "defvr" "defvrx" "deftp" "deftpx"
    "deftypefn" "deftypefnx" "deftypefun" "deftypefunx" "deftypevr"
    "deftypevrx" "deftypevar" "deftypevarx" "deftypemethod"
    "deftypemethodx" "deftypeop" "deftypeopx" "defcv" "defcvx" "defivar"
    "defivarx" "defop" "defopx" "defmethod" "defmethodx")
  "The Texinfo commands that begin a definition line.

Every definition command of the Texinfo manual is here, with the `x'
continuation each of them has: `@deffnx' is the second signature of the
entry an `@deffn' opened, and `@deftypefnx' the second of a typed one.
The line that follows any of them is a signature -- the category in
braces, the name, the arguments -- which is the thing a docstring is
read for.")

(defconst bragi--texinfo-commands
  (append
   '("code" "var" "samp" "example" "lisp" "smallexample" "smalllisp"
     "verbatim" "emph" "dfn" "cite" "strong" "b" "i" "t" "r" "w" "sc"
     "math" "acronym" "file" "command" "option" "env" "kbd" "key" "xref"
     "ref" "pxref" "uref" "url" "indicateurl" "dots" "result" "print"
     "error" "expansion" "point" "table" "itemize" "enumerate" "item"
     "itemx" "heading" "subheading"
     ;; Scribble, the Texinfo-like syntax Racket docstrings are written in.
     "racket" "tt" "italic" "bold" "tech" "secref" "hash-lang" "literal"
     "litchar")
   bragi--texinfo-definitions)
  "The commands that mark a docstring as Texinfo or Scribble.")

(defconst bragi--texinfo-re
  (concat "\\(?:\\`\\|[^[:alnum:]_{@-]\\)@\\(?:"
          (regexp-opt bragi--texinfo-commands) "\\)\\b")
  "Texinfo and Scribble commands that mark a docstring as written in them.

The character before the at-sign must not be a letter, a digit, `{', `@'
or a hyphen: `{@code x}' is Javadoc's inline tag, not Texinfo's
`@code{x}', and `bug-libtool@example.com' is an address, not an
`@example'.")

(defun bragi--texinfo-p (text)
  "Return non-nil when TEXT is a Texinfo docstring."
  (let ((case-fold-search nil))
    (and (string-match-p bragi--texinfo-re text) t)))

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
        (if pair
          (progn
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
              (setq position (1+ end))))
          (push (substring text position open) out)
          (setq position open))))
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

(defconst bragi--texinfo-code-blocks
  "example\\|lisp\\|smallexample\\|smalllisp\\|verbatim"
  "The Texinfo commands that open a block of code, as an alternation.

`@example' is the one Guile's documentation writes; the others are the
spellings the Emacs manuals use for the same thing.")

(defconst bragi--texinfo-list-blocks
  "itemize\\|enumerate\\|table"
  "The Texinfo commands that open a list, as an alternation.")

(defun bragi--texinfo-marked (names mark)
  "Return NAMES, the names of a `@table' entry, each written in MARK.

NAMES is a list: an `@item' names one, and each `@itemx' under it names
another.  A name already written in MARK -- an `@code{foo}' in a
`@table @code', which the inline commands have turned into code -- is
marked once, not twice."
  (mapconcat
   (lambda (one)
     (if (or (string-empty-p one)
             (string-match-p (if (string= mark "*") "\\*[^*]+\\*" "`") one))
       one
       (concat mark one mark)))
   names ", "))

(defun bragi--texinfo-to-markdown (text)
  "Turn the Texinfo in TEXT into Markdown, which `gfm-view-mode' can show.

A definition becomes a signature, `@itemize' and `@table' become lists,
`@example' becomes a fenced block of Scheme, and the inline commands
become the emphasis and code they mark.  An item of a list may carry its
text under a bare `@item', as Guile writes it.  A command this does not
know is left as it is written, which is kinder than deleting what it
guessed wrong."
  (let ((in-code nil)
        (list-kind nil)
        (code-open (concat "\\`[ \t]*@\\(" bragi--texinfo-code-blocks
                           "\\)[ \t]*\\'"))
        (code-close (concat "\\`[ \t]*@end \\(?:" bragi--texinfo-code-blocks
                            "\\)[ \t]*\\'"))
        (list-open (concat "\\`[ \t]*@\\(" bragi--texinfo-list-blocks
                           "\\)\\(?:[ \t]+\\(.*\\)\\)?[ \t]*\\'"))
        (number 0)
        (names nil)
        (item nil)
        (out '()))
    ;; `@end enumerate' may be wrapped between the command and its name, and
    ;; read line by line it would leave the item it ends open.
    (setq text (bragi--replace
                "[ \t]*@end[ \t]*\n[ \t]*"
                ;; The replacement is a prefix, not the first line of a
                ;; docstring: the rule reads a lone string in a lambda's body
                ;; as one, and this one is a `@end ' to write.
                ;; sift:disable-next-line docstring-first-line
                (lambda (_match) "\n@end ")
                text))
    ;; And it may end the last line of the block it closes, as Guix writes
    ;; `@result{} "V" @end example', which read line by line never closes.
    (setq text (bragi--replace
                (concat "[ \t]+\\(@end[ \t]+\\(?:" bragi--texinfo-code-blocks
                        "\\|" bragi--texinfo-list-blocks "\\)\\)")
                (lambda (match) (concat "\n" (match-string 1 match)))
                text))
    (cl-labels
      ((flush-item ()
                   (when (or names item)
                     (let* ((entries (mapcar (lambda (one)
                                               (bragi--texinfo-inline (string-trim one)))
                                             names))
                            (entry (string-join entries ", "))
                            (body (bragi--texinfo-inline
                                   (string-trim (string-join (nreverse item) " "))))
                            ;; A `@table' entry is a name and what it means;
                            ;; an `@itemize' one is the item's text, which
                            ;; wraps and goes on.
                            (definition (memq list-kind '(code variable definition)))
                            (one (cond ((string-empty-p body) entry)
                                       ((string-empty-p entry) body)
                                       (definition (concat entry " — " body))
                                       (t (concat entry " " body))))
                            (rest (if (string-empty-p body) "" (concat " — " body))))
                       (push (pcase list-kind
                                    ('number (cl-incf number) (format "%d. %s" number one))
                                    ;; The name of a `@code' or `@samp'
                                    ;; table is code, and one already
                                    ;; written as code is not written
                                    ;; twice.
                                    ('code (format "- %s"
                                                   (if (string-empty-p entry)
                                                     one
                                                     (concat (bragi--texinfo-marked
                                                              entries "`")
                                                             rest))))
                                    ;; A `@var' table's names are the
                                    ;; variables the entries document.
                                    ('variable (format "- %s"
                                                       (if (string-empty-p entry)
                                                         one
                                                         (concat (bragi--texinfo-marked
                                                                  entries "*")
                                                                 rest))))
                                    (_ (format "- %s" one)))
                             out))
                     (setq names nil
                           item nil))))
      (dolist (line (split-string (bragi--texinfo-join-commands
                                   (substring-no-properties text))
                                  "\n"))
        (cond
          ((string-match code-open line)
           (flush-item)
           (setq in-code t)
           (push "```scheme" out))
          ((and in-code (string-match code-close line))
           (setq in-code nil)
           (push "```" out))
          (in-code (push (bragi--texinfo-plain line) out))
          ((string-match list-open line)
           (flush-item)
           (let ((argument (match-string 2 line)))
             (setq list-kind (pcase (match-string 1 line)
                                    ("enumerate" 'number)
                                    ;; The argument of a `@table' is the
                                    ;; command its item names are written
                                    ;; with: `@code' and `@samp' are code,
                                    ;; `@var' a variable, anything else a
                                    ;; name to show as it is.
                                    ("table" (cond ((null argument) 'definition)
                                                   ((string-match-p
                                                     "@code\\|@samp" argument)
                                                    'code)
                                                   ((string-match-p "@var" argument)
                                                    'variable)
                                                   (t 'definition)))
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
           (let ((text (string-trim (or (match-string 1 line) "")))
                 (another (string-match-p "@itemx" line)))
             ;; `@itemx' is a second name for the entry the `@item' above
             ;; it opened, not an entry of its own.
             (if (and another (or names item))
               (setq names (append names (list text)))
               (flush-item)
               (setq names (list text)))))
          ((and (or names item)
                (not (bragi--blank-p line))
                (not (string-match-p "\\`[ \t]*@" line)))
           ;; The text under a bare `@item' belongs to the entry above it.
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

;; ====== The string a Scheme definition documents itself with ======

(defun bragi--scheme-text (beg end)
  "Return what the Scheme string BEG..END documents, without its quotes."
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
                (if (and (> code 0) (< code bragi--code-point-limit))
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

;; ====== Finding the docstring of a definition ======

(defun bragi--scheme-to-markdown (text)
  "Return TEXT, a Scheme docstring, as the Markdown to render.

A Scheme docstring is Texinfo when it is written as Texinfo, and prose when
it is not: a docstring is not asked to be something its author did not
write, and `@' in a docstring that is not Texinfo is an ordinary
character."
  (if (bragi--texinfo-p text)
    (bragi--texinfo-to-markdown text)
    text))

(defconst bragi--scheme-definition-heads
  '((define . 1) (define* . 1) (define-public . 1) (define-public* . 1)
    (define*-public . 1) (define-inlinable . 1) (define-syntax . 1)
    (define-syntax-rule . 1) (define-macro . 1) (defmacro . 1)
    (define-values . 1) (define/contract . 2)
    (lambda . 1) (lambda* . 1))
  "The Scheme forms whose body begins with a docstring, and what precedes it.

A row is (HEAD . FORMS), and FORMS is how many expressions follow the head
before the body does: the argument list of a `define', and the contract a
Racket `define/contract' writes between its argument list and its body, so
that a docstring is read where each of them puts one and not where a
string is a value.")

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
list of a `define', a `lambda', a `define-syntax', the contract of a
Racket `define/contract', and the heads beside them, with only whitespace
and comments between them.  A string that is a value -- `(define x
\"value\")', the argument of a call -- is not one."
  (let* ((state (save-excursion (syntax-ppss start)))
         (list-start (car (last (nth 9 state))))
         (head (and list-start (bragi--scheme-head list-start)))
         (forms (cdr (assq head bragi--scheme-definition-heads))))
    (and forms
         (condition-case nil
           (save-excursion
             (goto-char (1+ list-start))
             (forward-comment (point-max))
             (skip-chars-forward " \t\n")
             (forward-sexp 1) ; the head symbol
             (forward-comment (point-max))
             (skip-chars-forward " \t\n")
             ;; The argument list: a list, or for a `lambda' also a symbol.
             (cond ((eql (char-after) ?\()
                    (forward-sexp 1))
                   ((memq head '(lambda lambda*))
                    (forward-sexp 1))
                   (t (signal 'scan-error nil)))
             ;; What the head writes between the argument list and the body.
             (dotimes (_ (1- forms))
               (forward-comment (point-max))
               (skip-chars-forward " \t\n")
               (forward-sexp 1))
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

(provide 'bragi-texinfo)

;;; bragi-texinfo.el ends here
