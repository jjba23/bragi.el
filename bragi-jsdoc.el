;;; bragi-jsdoc.el --- JSDoc comments, read as documentation -*- lexical-binding: t -*-

;; Copyright © Josep Bigorra <jjbigorra@gmail.com>

;; Author: Josep Bigorra <jjbigorra@gmail.com>
;; URL: https://github.com/jjba23/bragi.el
;; SPDX-License-Identifier: MIT

;;; Commentary:

;; A JSDoc or TSDoc comment -- the `/** ... */' a JavaScript or TypeScript
;; file documents a declaration with -- is Markdown with at-tags around it.
;; This reads it the way an IDE does: the `/**', the ` * ' gutter and the
;; `*/' go, the HTML a comment is written with is read as HTML,
;; `{@link Foo|label}' is the code it marks, and `@param {Type} name',
;; `@returns {Type}' and `@throws {Type}' become the sections an IDE puts
;; around a signature, each parameter with its type.
;;
;; The comment is found here too, in the buffer: a `/**' written inside a
;; string, a regular expression or a template literal begins none, and a
;; `/*' that is not followed by another star is a plain comment, which
;; `bragi-comments.el' reads.

;;; Code:

(require 'bragi-core)

;; ====== JSDoc becomes Markdown ======

(defconst bragi--jsdoc-section-order
  '((param . "Parameters") (returns . "Returns") (throws . "Throws"))
  "The sections an IDE puts first, in the order it puts them.")

(defconst bragi--jsdoc-section-titles
  '((see . "See also")
    (since . "Since")
    (author . "Author")
    (version . "Version")
    (license . "License")
    (default . "Default")
    (description . "Description")
    (type . "Type")
    (typedef . "Type definition")
    (template . "Template")
    (typeparam . "Type parameters")
    (callback . "Callback")
    (classdesc . "Class description")
    (module . "Module")
    (namespace . "Namespace")
    (memberof . "Member of")
    (event . "Event")
    (fires . "Fires")
    (listens . "Listens to")
    (emits . "Emits")
    (augments . "Augments")
    (extends . "Extends")
    (implements . "Implements")
    (interface . "Interface")
    (mixes . "Mixes in")
    (borrows . "Borrows")
    (lends . "Lends")
    (this . "This")
    (satisfies . "Satisfies")
    (category . "Category")
    (group . "Group")
    (summary . "Summary")
    (remarks . "Remarks")
    (experimental . "Experimental")
    (alpha . "Alpha")
    (beta . "Beta")
    (property . "Properties")
    (yields . "Yields"))
  "The section a JSDoc block tag becomes, by tag keyword.

The parameters, the return value and the exceptions are not here: they are
the sections `bragi--jsdoc-section-order' puts first, and the examples are
the fenced blocks of the section this reads them into.")

(defconst bragi--jsdoc-hidden-tags
  '(private public protected internal package static readonly abstract
            virtual override ignore hideconstructor inheritdoc async generator
            global instance inner nocollapse access class constructor function
            func method constant const enum)
  "The JSDoc tags that say what a symbol is, and nothing a reader reads.

A `@private' or a `@static', a `@class' or a `@method', is the signature's
business, not the documentation's: an IDE shows it beside the name, and the
prose does not miss it.")

(defconst bragi--jsdoc-aliases
  '((arg . param)
    (argument . param)
    (return . returns)
    (throw . throws)
    (exception . throws)
    (yield . yields)
    (prop . property))
  "The spellings of a JSDoc tag that name the same section as another.")

(defconst bragi--jsdoc-name-tags
  '(param property typedef template typeparam callback)
  "The JSDoc tags whose first word is the name they document.")

(defconst bragi--jsdoc-known-tags
  (delete-dups
   (append (mapcar #'car bragi--jsdoc-section-order)
           (mapcar #'car bragi--jsdoc-section-titles)
           (mapcar #'car bragi--jsdoc-aliases)
           bragi--jsdoc-name-tags
           bragi--jsdoc-hidden-tags
           '(example)))
  "The tags an `@example' ends at.

An example is code, and a line of it may begin with `@': a decorator such
as `@Component({...})' is not a tag, and neither is a word this does not
know.  The tag that ends an example is one of these.")

(defun bragi--jsdoc-title (keyword)
  "Return the section title of the JSDoc block tag KEYWORD, or nil."
  (unless (memq keyword bragi--jsdoc-hidden-tags)
    (or (alist-get keyword bragi--jsdoc-section-titles)
        (capitalize (symbol-name keyword)))))

(defun bragi--jsdoc-tag (line)
  "Return (KEYWORD . REST) when LINE begins a JSDoc block tag, or nil.

REST is what the tag says, with the whitespace around it taken off, and it
is empty for a tag that says nothing -- `@private', `@internal'."
  (when (string-match
         "\\`[ \t]*@\\([a-zA-Z][a-zA-Z0-9_-]*\\)\\(?:[ \t]+\\(.*\\)\\)?[ \t]*\\'"
         line)
    (cons (intern (downcase (match-string 1 line)))
          (bragi--trim (or (match-string 2 line) "")))))

(defun bragi--jsdoc-braced (text)
  "Return (TYPE . REST) for TEXT, the body of a JSDoc tag.

TYPE is what the tag writes in braces -- `{string}', `{Promise<void>}',
`{{a: number}}' -- or nil when it opens with none, and REST is the body
with the type and the whitespace around it taken off.  The braces are
counted rather than matched up to the first `}', so that a type written as
an object is read whole."
  (if (or (string-empty-p text)
          (not (eql (aref text 0) ?{))
          ;; `{@link Foo}' is an inline tag, not the type of the tag it
          ;; follows, and so is `{@code x}'.
          (and (> (length text) 1) (eql (aref text 1) ?@)))
    (cons nil text)
    (let ((depth 0) (index 0) (size (length text)) (end nil))
      (while (and (not end) (< index size))
        (let ((char (aref text index)))
          (cond ((eql char ?{) (cl-incf depth))
                ((eql char ?})
                 (cl-decf depth)
                 (when (zerop depth) (setq end index)))))
        (cl-incf index))
      (if end
        (cons (bragi--trim (substring text 1 end))
              (bragi--trim (substring text (1+ end))))
        (cons nil text)))))

(defun bragi--jsdoc-name (name)
  "Return NAME, the name a JSDoc tag documents, as a reader reads it.

An optional parameter is written `[name]', and one with a default
`[name=value]'; the brackets are JSDoc's, and the default is part of what
the parameter is."
  (if (and name (string-match "\\`\\[\\([^]=]+\\)\\(?:=\\(.*\\)\\)?\\]\\'" name))
    (let ((bare (match-string 1 name))
          (default (match-string 2 name)))
      (if default (format "%s = %s" bare default) bare))
    name))

(defun bragi--jsdoc-entry (line)
  "Return LINE, a JSDoc tag line, as (KEYWORD TYPE NAME DESCRIPTION).

The five spellings of a tag that mean the same thing are read as one, and
NAME is nil for a tag that documents no single name.  A description may be
written after a hyphen, as JSDoc writes it, and the hyphen is not part of
it."
  (when-let* ((tag (bragi--jsdoc-tag line)))
             (let* ((keyword (or (alist-get (car tag) bragi--jsdoc-aliases) (car tag)))
                    (braced (bragi--jsdoc-braced (cdr tag)))
                    (type (car braced))
                    (body (cdr braced))
                    (name nil))
               (when (memq keyword bragi--jsdoc-name-tags)
                 (when (string-match "\\`\\(<[^>]+>\\|[^ \t]+\\)[ \t]*\\(.*\\)\\'" body)
                   (setq name (match-string 1 body)
                         body (match-string 2 body))))
               (when (string-match "\\`-[ \t]+\\(.*\\)\\'" body)
                 (setq body (match-string 1 body)))
               (list keyword type name (bragi--trim body)))))

(defun bragi--jsdoc-example (code)
  "Return CODE, the body of an `@example', as the fenced block it is.

JSDoc allows a caption in a `<caption>' element at the head of the example,
which is the line above the code rather than a line of it."
  (let* ((code (bragi--trim code))
         (caption nil))
    (when (string-match "\\`[ \t]*<caption>\\([^z-a]*?\\)</caption>[ \t]*\n?" code)
      (setq caption (bragi--one-line (match-string 1 code))
            code (bragi--trim (substring code (match-end 0)))))
    (cond
      ((string-empty-p code) (or caption ""))
      (t (concat (and caption (not (string-empty-p caption))
                      (concat caption "\n\n"))
                 "```js\n" code "\n```")))))

(defun bragi--jsdoc-inline (line)
  "Turn the inline JSDoc tags of LINE into Markdown.

`{@link Foo}', `{@link Foo|label}' and their `linkcode' and `linkplain'
spellings are the code they name -- the label when they have one, the
target when they have not -- `{@tutorial name}' is the tutorial it names,
and `{@inheritDoc}' is the documentation a subclass inherits.  A tag this
does not know is the text it holds rather than the braces it wrote."
  (let ((case-fold-search nil))
    (setq line (bragi--replace
                "{@code[ \t\n]+\\([^}]*\\)}"
                (lambda (match)
                  (save-match-data
                    (let ((code (bragi--one-line (match-string 1 match))))
                      (if (string-empty-p code) "" (format "`%s`" code)))))
                line))
    ;; A label is written after a pipe, or after the target with a space.
    (setq line (bragi--replace
                "{@\\(?:link\\|linkcode\\|linkplain\\)[ \t\n]*\\([^}]*\\)}"
                (lambda (match)
                  (save-match-data
                    (let* ((body (bragi--one-line (match-string 1 match)))
                           (pipe (string-match "|" body)))
                      (cond
                        (pipe (format "`%s`"
                                      (bragi--trim (substring body (1+ pipe)))))
                        ((string-match "\\`\\(\\S-+\\)[ \t]+\\(.+\\)\\'" body)
                         (format "`%s`" (bragi--trim (match-string 2 body))))
                        (t (format "`%s`" body))))))
                line))
    (setq line (bragi--replace
                "{@tutorial[ \t\n]+\\([^}]*\\)}"
                (lambda (match)
                  (save-match-data
                    (format "`%s`" (bragi--one-line (match-string 1 match)))))
                line))
    (setq line (replace-regexp-in-string
                "{@\\(?:inheritDoc\\|inheritdoc\\)[^}]*}"
                "inherited documentation" line t))
    (bragi--replace
     "{@[a-zA-Z][a-zA-Z0-9]*[ \t\n]*\\([^}]*\\)}"
     (lambda (match) (bragi--one-line (match-string 1 match)))
     line)))

(defun bragi--jsdoc-markup (text)
  "Turn the HTML and inline tags of TEXT into Markdown, fence by fence.

The prose is read as a whole between the fences: a link or an inline tag
wrapped over two lines is still one tag, which reading line by line could
not see."
  (let ((in-code nil) (prose '()) (out '()))
    (cl-labels
      ((flush ()
              (when prose
                (push (bragi--jsdoc-inline
                       (bragi--html-tags
                        (string-join (nreverse prose) "\n")))
                      out)
                (setq prose nil))))
      (dolist (line (split-string text "\n"))
        (cond
          ((bragi--fence-p line)
           (flush)
           (setq in-code (not in-code))
           (push line out))
          (in-code (push line out))
          (t (push line prose))))
      (flush))
    (string-join (nreverse out) "\n")))

(defun bragi--jsdoc-item (entry)
  "Return ENTRY, a (KEYWORD TYPE NAME DESCRIPTION), as a section's line.

A parameter is shown with its type, as an IDE shows it in a signature; a
return value or an exception has only its type, and a tag that documents
no name is the description it was given."
  (let* ((type (nth 1 entry))
         (name (bragi--jsdoc-name (nth 2 entry)))
         (description (bragi--jsdoc-markup (bragi--trim (or (nth 3 entry) ""))))
         (after (if (string-empty-p description) "" (concat " — " description))))
    (cond
      ((and name type) (format "- `%s` (*%s*)%s" name type after))
      (name (format "- `%s`%s" name after))
      (type (format "- `%s`%s" type after))
      (t description))))

(defun bragi--jsdoc-sections (text)
  "Turn the block tags of TEXT into the sections an IDE shows.

The prose comes first, then the parameters, the return value, the
exceptions and the examples, then the remaining tags in the order they were
written.  A tag this does not know still gets a section, so that no `@tag'
is left standing in the prose; a description wrapped onto the next line
belongs to the tag above it; and a tag written inside a fenced block of the
prose is code, not a tag."
  (let ((in-code nil) (current nil) (entries '()) (body '())
        (code nil) (examples '()))
    (cl-labels
      ((flush ()
              (when current
                (push current entries)
                (setq current nil)))
       (close-example ()
                      (when code
                        (let ((example (bragi--jsdoc-example
                                        (string-join (nreverse code) "\n"))))
                          (unless (string-empty-p example)
                            (push example examples)))
                        (setq code nil)))
       (begin (entry)
              (flush)
              (setq current entry)))
      (dolist (line (split-string text "\n"))
        (let ((tag (and (not in-code) (bragi--jsdoc-tag line))))
          (cond
            ;; A known tag at the head of a line ends the example it is under.
            ((and code tag (memq (car tag) bragi--jsdoc-known-tags))
             (close-example)
             (if (eq (car tag) 'example)
               (setq code (list (cdr tag)))
               (begin (bragi--jsdoc-entry line))))
            (code (push line code))
            ;; The fence is read before the code inside it: a line that
            ;; closes the block is still a fence.
            ((bragi--fence-p line)
             (flush)
             (setq in-code (not in-code))
             (push line body))
            (in-code (push line body))
            ((and tag (eq (car tag) 'example))
             (flush)
             (setq code (list (cdr tag))))
            (tag (begin (bragi--jsdoc-entry line)))
            ((and current (not (bragi--blank-p line)))
             ;; A description that wrapped onto the next line belongs to the
             ;; tag above it, not to the prose.
             (setcar (nthcdr 3 current)
                     (bragi--trim (concat (nth 3 current) " "
                                          (bragi--trim line)))))
            (t
              (flush)
              (push line body)))))
      (close-example)
      (flush))
    (let* ((entries (nreverse entries))
           (paragraph (bragi--jsdoc-markup
                       (bragi--trim (string-join (nreverse body) "\n"))))
           (examples (nreverse examples))
           (groups
            (append
             (delq nil
                   (mapcar (lambda (pair)
                             (let ((items (cl-remove-if-not
                                           (lambda (entry)
                                             (eq (car entry) (car pair)))
                                           entries)))
                               (and items (cons (cdr pair) items))))
                           bragi--jsdoc-section-order))
             (and examples (list (cons "Examples" examples)))
             ;; Everything else, each keyword under its heading once.
             (delq nil
                   (mapcar (lambda (keyword)
                             (unless (memq keyword
                                           (mapcar #'car bragi--jsdoc-section-order))
                               (when-let* ((title (bragi--jsdoc-title keyword)))
                                          (cons title
                                                (cl-remove-if-not
                                                 (lambda (entry)
                                                   (eq (car entry) keyword))
                                                 entries)))))
                           (delete-dups (mapcar #'car entries)))))))
      (string-join
       (delq nil
             (cons (unless (string-empty-p paragraph) paragraph)
                   (mapcar #'bragi--jsdoc-group groups)))
       "\n\n"))))

(defun bragi--jsdoc-group (group)
  "Return GROUP, a (TITLE . ITEMS), as the section the renderer shows.

An item is a string -- the fence of an example -- or a tag entry.  A tag
that says nothing is no line, and a section with no line is no section: an
`@method' or an `@private' documents nothing, and a heading over an empty
space would say there was something to read."
  (let ((items (delq nil
                     (mapcar (lambda (item)
                               (let ((text (if (stringp item)
                                             item
                                             (bragi--jsdoc-item item))))
                                 (unless (string-empty-p text) text)))
                             (cdr group)))))
    (when items
      (concat (format "### %s\n" (car group))
              (string-join items
                           ;; Two examples are two blocks of code, and a
                           ;; blank line is what says so.
                           (if (equal (car group) "Examples")
                             "\n\n"
                             "\n"))))))

(defun bragi--jsdoc-to-markdown (text)
  "Turn the JSDoc in TEXT into the Markdown the renderer reads."
  (bragi--trim
   (bragi--squeeze-blank-lines
    (bragi--jsdoc-sections (substring-no-properties text)))))

;; ====== The comment a JavaScript or TypeScript file documents with ======

(defun bragi--jsdoc-text (beg end)
  "Return what the JSDoc comment BEG..END documents, without its gutter."
  (let* ((raw (bragi--trim (buffer-substring-no-properties beg end)))
         (without-open (string-remove-prefix "/**" raw))
         (body (if (string-suffix-p "*/" without-open)
                 (string-remove-suffix "*/" without-open)
                 ;; `/**/': the star that opens it is the one that closes it.
                 "")))
    (bragi--trim
     (string-join
      (mapcar (lambda (line)
                (if (string-match "\\`[ \t]*\\*[ \t]?" line)
                  (substring line (match-end 0))
                  line))
              (split-string body "\n"))
      "\n"))))

(defun bragi--javascript-ranges (beg end)
  "Return the JSDoc comments overlapping BEG..END as (BEG . END) pairs.

A `/**' written inside a string, a regular expression or a template literal
begins no comment, and a `/*' that is not followed by a second star is a
plain comment, which `bragi-comments.el' reads.  A block comment does not
nest in JavaScript, so the first `*/' ends it."
  (let ((start (save-excursion
                 (let ((state (syntax-ppss beg)))
                   (if (nth 4 state) (nth 8 state) beg))))
        ranges)
    (save-excursion
      (goto-char start)
      (while (re-search-forward "/\\*\\*" end t)
        (let ((open (match-beginning 0)))
          ;; The two stars are inside the comment only when the comment
          ;; begins where they do: in `"/**"', which is a string, the
          ;; parser says so.
          (when (save-excursion
                  (let ((state (syntax-ppss (+ open 2))))
                    (and (nth 4 state) (= (nth 8 state) open))))
            (let ((close (save-excursion
                           (goto-char open)
                           (search-forward "*/" nil t))))
              (when close
                (push (cons open close) ranges)
                (goto-char close)))))))
    (nreverse ranges)))

(provide 'bragi-jsdoc)

;;; bragi-jsdoc.el ends here
