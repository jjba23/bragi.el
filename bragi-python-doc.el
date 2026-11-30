;;; bragi-python-doc.el --- The markup of a Python docstring -*- lexical-binding: t -*-

;; Copyright © Josep Bigorra <jjbigorra@gmail.com>

;; Author: Josep Bigorra <jjbigorra@gmail.com>
;; URL: https://github.com/jjba23/bragi.el
;; SPDX-License-Identifier: MIT

;;; Commentary:

;; A Python docstring is written in the markup the project that reads it
;; knows: reST, whose field lists Sphinx turns into the documentation of a
;; signature, or the Google and NumPy styles, where a section is a title with
;; the names it holds under it.  This reads all three into one Markdown -- the
;; prose, a heading for a section, a bullet for a parameter, a fenced block for
;; an example -- and reads the reST around them: `:class:`~foo.Bar`' as the code
;; it marks, ``x'' as the code it holds, `` `the docs <url>`_ '' as a link, a
;; paragraph ending in `::' and a `.. code-block::' as the block of code under
;; them, an admonition as a quotation, and a version marker as a line of its
;; own.
;;
;; A doctest is fenced as the session with the interpreter it is: Markdown
;; would read the `>' of its prompt as a quotation.

;;; Code:

(require 'bragi-core)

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
        (if (bragi--python-field-line line)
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
                  entries))
          (pop lines))))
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
         (inline-type (and type (bragi--python-inline (string-trim type))))
         (type (and inline-type
                    (not (string-empty-p inline-type))
                    inline-type))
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
       (if (string-match "\\`\\(.*?\\)[ \t]*:[ \t]*\\(.*\\)\\'"
                         (string-trim-left head))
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
                                  (cons text rest)))))
         ;; A section that says what it holds in a sentence rather than in
         ;; a `name: text' line is the prose it is written as.
         (bragi--python-join chunk)))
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
  (if (string-search "`" line)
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
       line))
    line))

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

(provide 'bragi-python-doc)

;;; bragi-python-doc.el ends here
