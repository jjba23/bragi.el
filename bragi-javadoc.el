;;; bragi-javadoc.el --- Javadoc and KDoc, read as documentation -*- lexical-binding: t -*-

;; Copyright © Josep Bigorra <jjbigorra@gmail.com>

;; Author: Josep Bigorra <jjbigorra@gmail.com>
;; URL: https://github.com/jjba23/bragi.el
;; SPDX-License-Identifier: MIT

;;; Commentary:

;; A Javadoc or KDoc comment is HTML and at-tags around prose.  This reads
;; it as the documentation it is: the `/**', the ` * ' gutter and the `*/' go,
;; the HTML is read as HTML -- a `<p>' as a paragraph, a `<table>' as a table, a
;; `<pre>' as a block of code -- `{@code x}' and `{@link Target label}' are the
;; code and the label they mark, and the `@param'/`@return'/`@throws' blocks
;; become the sections an IDE puts around a signature.
;;
;; The comment a Java or Kotlin file documents a class with is found here too,
;; and the text of it is taken from the buffer with the gutter of the comment
;; removed.

;;; Code:

(require 'bragi-core)

(defconst bragi--javadoc-re
  (concat "\\(?:{@\\(?:code\\|link\\|linkplain\\|literal\\|value\\|inheritDoc"
          "\\|docRoot\\|snippet\\)"
          "\\|</?\\(?:p\\|br\\|code\\|pre\\|b\\|i\\|em\\|strong\\|ul\\|ol"
          "\\|li\\|a\\|h[1-6]\\)\\b"
          "\\|^[ \t]*@\\(?:param\\|return\\|returns\\|throws\\|exception\\|see"
          "\\|since\\|author\\|version\\|deprecated\\|sample\\|receiver"
          "\\|property\\|constructor\\)\\b\\)")
  "Javadoc and KDoc syntax that is not Markdown.")

(defun bragi--javadoc-p (text)
  "Return non-nil when TEXT is written as Javadoc or KDoc.

The test is case-sensitive on purpose: `<B>' in a Java signature is a type
parameter, and reading it as the HTML bold tag would eat it.  Whether the
text is Texinfo is not asked here: a docstring is one or the other, and the
caller that has to choose between them asks both."
  (and (string-match-p bragi--javadoc-re text)
       t))

;; ====== Javadoc and KDoc become Markdown ======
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
  "Turn the `<pre>' blocks of TEXT into the fenced code an IDE shows.

The tags are read in lower case: Javadoc writes them that way, and a
case-insensitive `<B>' would be a type parameter and not a bold tag."
  (setq text (replace-regexp-in-string
              "<pre[^>]*>[ \t\n]*{@\\(?:code\\|literal\\)[ \t\n]*"
              "\n```\n" text t))
  (setq text (replace-regexp-in-string
              "[ \t\n]*}[ \t\n]*</pre>" "\n```\n" text t))
  (setq text (replace-regexp-in-string "<pre[^>]*>" "\n```\n" text t))
  (replace-regexp-in-string "</pre>" "\n```\n" text t))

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

;; ====== The comment a Java or Kotlin file documents with ======

(defun bragi--jvm-comment-end (open nested)
  "Return the position after the comment that starts at OPEN, or nil.

NESTED says a `/*' inside the comment opens another one, as it does in
Kotlin: a KDoc may hold a commented-out block and still be one comment.
In Java the first `*/' closes it, so this costs one search."
  (save-excursion
    (goto-char open)
    (if nested
      (let ((depth 0) end)
        ;; The opening `/*' is the first match, and the one that makes the
        ;; count 1: a `*/' at depth 0 is the end.
        (while (and (not end) (re-search-forward "/\\*\\|\\*/" nil t))
          (setq depth (if (string= (match-string 0) "/*")
                        (1+ depth)
                        (1- depth)))
          (when (<= depth 0)
            (setq end (point))))
        end)
      (search-forward "*/" nil t))))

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

(provide 'bragi-javadoc)

;;; bragi-javadoc.el ends here
