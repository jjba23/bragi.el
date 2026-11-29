;;; bragi-test.el --- Tests for bragi.el -*- lexical-binding: t -*-

;; SPDX-License-Identifier: MIT
;; Copyright © Josep Bigorra <jjbigorra@gmail.com>

;;; Commentary:

;; Every reader is a pure function of the text it is given, so most of
;; these call it and compare strings; the rest put bragi in a buffer and
;; read what the overlays show.  A test that needs `markdown-mode' -- the
;; renderer -- is skipped on a machine that does not have it, rather than
;; failing for a reason that is not the package's.
;;
;;   make test

;;; Code:

(setq load-prefer-newer t)
(require 'cl-lib)
(require 'subr-x)
(require 'ert)

(add-to-list 'load-path
             (expand-file-name ".." (file-name-directory (file-truename load-file-name))))

;; `markdown-mode' is what a rendered docstring is laid out with.  Where it
;; is installed through Elpaca it is looked for there, so the rendering
;; tests run here; `package-install' and every other way of having it on
;; `load-path' work as well.
(let ((build (expand-file-name "~/.emacs.d/elpaca/builds/markdown-mode")))
  (when (file-directory-p build)
    (add-to-list 'load-path build)))

(require 'bragi)

;; ====== The renderings ======
;;

(defun bragi-test--markdown-ready-p ()
  "Return non-nil when the Markdown renderer a docstring needs is there."
  (progn (require 'markdown-mode nil t) (fboundp 'gfm-view-mode)))

(defun bragi-test--overlays ()
  "Return how many rendered docstrings this buffer has."
  (length (cl-remove-if-not (lambda (overlay) (overlay-get overlay 'bragi))
                            (overlays-in (point-min) (point-max)))))

(defun bragi-test--occurrences (regexp string)
  "Return how many times REGEXP matches STRING."
  (let ((count 0) (start 0))
    (while (string-match regexp string start)
      (cl-incf count)
      (setq start (match-end 0)))
    count))

(ert-deftest bragi/a-java-doc-comment-is-found-and-a-string-is-not ()
  "A `/**' in a string, and a plain `/*', are not documentation."
  (with-temp-buffer
    (java-mode)
    (insert "String s = \"/** not doc */\";\n/* plain */\n/** Doc. */\nint x;\n")
    (let ((ranges (bragi--jvm-ranges (point-min) (point-max))))
      (should (= (length ranges) 1))
      (should (equal (buffer-substring-no-properties
                      (car (car ranges)) (cdr (car ranges)))
                     "/** Doc. */")))))

(ert-deftest bragi/a-scheme-docstring-is-a-definition-body ()
  (with-temp-buffer
    (scheme-mode)
    (insert "(define (add a b)\n  \"Adds them.\"\n  (+ a b))\n")
    (let ((ranges (bragi--scheme-ranges (point-min) (point-max))))
      (should (= (length ranges) 1))
      (should (equal (buffer-substring-no-properties
                      (car (car ranges)) (cdr (car ranges)))
                     "\"Adds them.\"")))))

(ert-deftest bragi/a-string-that-is-a-value-is-not-a-docstring ()
  "A string is documentation only where a body's first expression is."
  (dolist (text '("(display \"hello\")\n"
                  "(list (foo) \"hello\")\n"
                  "(if (foo) \"yes\" \"no\")\n"
                  "(define x \"value\")\n"
                  "(define (f x) (foo) \"not a docstring\" x)\n"))
    (with-temp-buffer
      (scheme-mode)
      (insert text)
      (should-not (bragi--scheme-ranges (point-min) (point-max))))))

(ert-deftest bragi/a-jvm-comment-loses-its-gutter ()
  (with-temp-buffer
    (java-mode)
    (insert "/**\n * Adds two numbers.\n * @param a the first\n */\n")
    (should (equal (bragi--jvm-text (point-min) (point-max))
                   "Adds two numbers.\n@param a the first"))))

(ert-deftest bragi/a-scheme-docstring-un-escapes-newlines ()
  (with-temp-buffer
    (scheme-mode)
    (insert "(define (f) \"Line one\\nLine two\\tTabbed\")\n")
    (let ((start (save-excursion (goto-char (point-min))
                                 (search-forward "\"")
                                 (1- (point))))
          (end (save-excursion (goto-char (point-max))
                               (search-backward "\"")
                               (1+ (point)))))
      (should (equal (bragi--scheme-text start end)
                     "Line one\nLine two\tTabbed")))))

(ert-deftest bragi/javadoc-tags-become-sections ()
  (let ((markdown (bragi--normalize
                   (concat "Adds two numbers.\n\n"
                           "@param a the first addend\n"
                           "@param b the second addend\n"
                           "@return the sum\n"
                           "@throws ArithmeticException when it overflows"))))
    (should (string-match-p "^### Parameters$" markdown))
    (should (string-match-p "- `a` — the first addend" markdown))
    (should (string-match-p "^### Returns$" markdown))
    (should (string-match-p "- `ArithmeticException` — when it overflows" markdown))
    (should-not (string-match-p "@param" markdown))))

(ert-deftest bragi/javadoc-links-and-code-keep-their-text ()
  "A `{@link}' with a label keeps the label, a `{@code}' keeps its type."
  (should (equal (bragi--normalize "Use {@link Foo#bar the label}.")
                 "Use `the label`."))
  (should (equal (bragi--normalize "The {@code List<B>} type.")
                 "The `List<B>` type.")))

(ert-deftest bragi/texinfo-definitions-become-signatures ()
  (should (equal (bragi--normalize
                  (concat "@deffn {Scheme Procedure} car pair\n"
                          "Returns the car of @var{pair}.\n"
                          "@end deffn"))
                 (concat "*Scheme Procedure* **`car`** pair\n"
                         "Returns the car of *pair*.")))
  (should (equal (bragi--normalize
                  (concat "@example\n(car '(1 2))\n@end example"))
                 "```scheme\n(car '(1 2))\n```")))

(ert-deftest bragi/a-generic-written-literally-is-not-an-html-tag ()
  "A type parameter called `<B>' or `<A>' is not bold, or a link."
  (should (string-match-p "`Set<B>`"
                          (bragi--normalize "Returns a {@code Set<B>}.")))
  (should (string-match-p "`List<A>`"
                          (bragi--normalize "Returns a {@code List<A>}."))))

(ert-deftest bragi/the-mode-follows-the-modes-that-write-docstrings ()
  (dolist (mode '(java-mode scheme-mode))
    (with-temp-buffer
      (funcall mode)
      (should bragi-mode)))
  (with-temp-buffer
    (emacs-lisp-mode)
    (should bragi-mode)))

(ert-deftest bragi/a-java-doc-comment-is-drawn-in-place ()
  (skip-unless (bragi-test--markdown-ready-p))
  (with-temp-buffer
    (java-mode)
    (insert "/**\n * Adds two numbers.\n * @param a the first\n */\nint x;\n")
    (goto-char (point-max))
    (bragi-mode 1)
    (bragi--fontify (point-min) (point-max))
    (should (= 1 (bragi-test--overlays)))
    (let ((display (overlay-get (cl-find-if
                                 (lambda (overlay) (overlay-get overlay 'bragi))
                                 (overlays-in (point-min) (point-max)))
                                'display)))
      (should (string-match-p "Adds two numbers" display))
      (should (string-match-p "Parameters" display))
      (should-not (string-match-p "/\\*\\*" display))
      (should (eq (get-text-property (string-match "Adds" display) 'face display)
                  'bragi-prose))
      (should (eq (get-text-property (string-match "Parameters" display) 'face display)
                  'bragi-heading))
      (should (eq (car-safe (get-text-property (string-match "\\ba\\b" display)
                                               'face display))
                  'bragi-code)))))

(ert-deftest bragi/point-shows-the-source ()
  (skip-unless (bragi-test--markdown-ready-p))
  (with-temp-buffer
    (java-mode)
    (insert "/** Doc. */\nint x;\n")
    (goto-char (point-max))
    (bragi-mode 1)
    (bragi--fontify (point-min) (point-max))
    (should (= 1 (bragi-test--overlays)))
    (goto-char (point-min))
    (bragi--follow)
    (should (= 0 (bragi-test--overlays)))
    (goto-char (point-max))
    (bragi--follow)
    (should (= 1 (bragi-test--overlays)))))

(ert-deftest bragi/a-scheme-docstring-is-drawn-in-place ()
  (skip-unless (bragi-test--markdown-ready-p))
  (with-temp-buffer
    (scheme-mode)
    (insert "(define (add a b)\n  \"Adds @var{a} and @var{b}.\"\n  (+ a b))\n")
    (goto-char (point-max))
    (bragi-mode 1)
    (bragi--fontify (point-min) (point-max))
    (should (= 1 (bragi-test--overlays)))
    (let ((display (overlay-get (cl-find-if
                                 (lambda (overlay) (overlay-get overlay 'bragi))
                                 (overlays-in (point-min) (point-max)))
                                'display)))
      (should (string-match-p "Adds a and b" display))
      (should-not (string-match-p "\"" display))
      (should (eq (get-text-property (string-match "Adds" display) 'face display)
                  'bragi-prose))
      (should (eq (get-text-property (string-match "\\ba\\b" display) 'face display)
                  'bragi-emphasis)))))

(ert-deftest bragi/the-rendering-is-cached ()
  (skip-unless (bragi-test--markdown-ready-p))
  (clrhash bragi--cache)
  (let ((first (bragi--display "Adds @var{x}."))
        (second (bragi--display "Adds @var{x}.")))
    (should first)
    (should (eq first second))
    (should (= 1 (hash-table-count bragi--cache)))))

(ert-deftest bragi/a-section-is-headed-once ()
  "A blank line between two `@param's does not begin the section again."
  (let ((markdown (bragi--normalize
                   (concat "Adds two numbers.\n\n"
                           "@param a the first\n\n"
                           "@param b the second\n\n"
                           "@return the sum\n")
                   'jvm)))
    (should (= 1 (bragi-test--occurrences "^### Parameters$" markdown)))
    (should (= 1 (bragi-test--occurrences "^### Returns$" markdown)))
    (should (string-match-p "- `a` — the first" markdown))
    (should (string-match-p "- `b` — the second" markdown)))
  ;; KDoc writes `@returns' as well as `@return'.
  (should (string-match-p "^### Returns$"
                          (bragi--normalize "@returns the sum\n" 'jvm))))

(ert-deftest bragi/a-tag-nobody-knows-still-gets-a-section ()
  "An unknown block tag is a section, not a `@tag' left in the prose."
  (let ((markdown (bragi--normalize
                   "Adds two numbers.\n\n@todo revisit the null case\n@hidden\n"
                   'jvm)))
    (should (string-match-p "^### Todo$" markdown))
    (should (string-match-p "revisit the null case" markdown))
    (should-not (string-match-p "@[a-z]" markdown))))

(ert-deftest bragi/a-jvm-docstring-is-read-as-one-whatever-it-says ()
  "A KDoc of nothing but Markdown still has its `[references]' read."
  (should (equal (bragi--normalize
                  "See [Foo] and [the label][Foo]." 'jvm)
                 "See `Foo` and `the label`."))
  ;; The same text in a Scheme docstring keeps its brackets: they are
  ;; Texinfo's `@r{[}' written the short way, not a KDoc reference.
  (should (equal (bragi--normalize "See [Foo]." 'scheme)
                 "See [Foo].")))

(ert-deftest bragi/a-rendering-is-cached-per-language ()
  "A docstring read as KDoc and as Scheme is two renderings, not one."
  (skip-unless (bragi-test--markdown-ready-p))
  (clrhash bragi--cache)
  (let ((jvm (bragi--display "See [Foo]." 'jvm))
        (scheme (bragi--display "See [Foo]." 'scheme)))
    (should (and jvm scheme))
    (should-not (eq jvm scheme))
    (should (= 2 (hash-table-count bragi--cache)))))

(ert-deftest bragi/nested-texinfo-commands-are-turned-inside-out ()
  (should (equal (bragi--normalize "Returns @code{@var{x}}." 'scheme)
                 "Returns `*x*`.")))

(ert-deftest bragi/a-texinfo-command-with-no-markdown-is-its-text ()
  (should (equal (bragi--normalize
                  "A @r{plain} @w{word}, @math{2+2} and @t{fixed}." 'scheme)
                 "A plain word, 2+2 and `fixed`.")))

(ert-deftest bragi/scribble-inline-commands-are-read-too ()
  (should (equal (bragi--normalize
                  "Applies @racket[f] to @racket[x] and @emph{returns} it."
                  'scheme)
                 "Applies `f` to `x` and *returns* it.")))

(ert-deftest bragi/a-texinfo-block-command-line-is-not-shown ()
  (let ((markdown (bragi--normalize
                   (concat "@subheading Usage\n"
                           "Run it.\n"
                           "@quotation\n"
                           "Ask first.\n"
                           "@end quotation\n")
                   'scheme)))
    (should (string-match-p "^### Usage$" markdown))
    (should (string-match-p "Run it." markdown))
    (should (string-match-p "Ask first." markdown))
    (should-not (string-match-p "@" markdown))))

(ert-deftest bragi/a-texinfo-example-keeps-its-transcript-symbols ()
  "Guile writes a REPL transcript with `@result{}' inside `@example'."
  (should (equal (bragi--normalize
                  "@example\n(car '(1 2))\n@result{} 1\n@end example\n"
                  'scheme)
                 "```scheme\n(car '(1 2))\n⇒ 1\n```")))

(ert-deftest bragi/a-scheme-docstring-un-escapes-the-escapes-it-can ()
  (with-temp-buffer
    (scheme-mode)
    (insert "(define (f) \"A\\x41;\\a\" 1)\n")
    (let ((ranges (bragi--scheme-ranges (point-min) (point-max))))
      (should (= 1 (length ranges)))
      (should (equal (bragi--scheme-text (car (car ranges)) (cdr (car ranges)))
                     "AA\a")))))

(ert-deftest bragi/kotlin-comments-nest-and-java-comments-do-not ()
  "A KDoc may hold a block comment; a Javadoc ends at the first `*/'."
  ;; `java-mode' gives the buffer the C comment syntax `syntax-ppss' reads,
  ;; and the major mode is then the one whose doc comment is being found.
  (with-temp-buffer
    (java-mode)
    (insert "/** Outer /* inner */ still outer. */\nval x = 1\n")
    (setq major-mode 'kotlin-mode)
    (let ((ranges (bragi--jvm-ranges (point-min) (point-max))))
      (should (= 1 (length ranges)))
      (should (equal (buffer-substring-no-properties
                      (car (car ranges)) (cdr (car ranges)))
                     "/** Outer /* inner */ still outer. */"))))
  (with-temp-buffer
    (java-mode)
    (insert "/** Outer /* inner */ still outer. */\nint x = 1;\n")
    (let ((ranges (bragi--jvm-ranges (point-min) (point-max))))
      (should (= 1 (length ranges)))
      (should (equal (buffer-substring-no-properties
                      (car (car ranges)) (cdr (car ranges)))
                     "/** Outer /* inner */")))))

(ert-deftest bragi/a-comment-that-is-no-longer-one-is-drawn-again ()
  "Editing `/**' to `/*' takes the rendering away with it."
  (skip-unless (bragi-test--markdown-ready-p))
  (with-temp-buffer
    (java-mode)
    (insert "/** Doc. */\nint x;\n")
    (goto-char (point-max))
    (bragi-mode 1)
    (bragi--fontify (point-min) (point-max))
    (should (= 1 (bragi-test--overlays)))
    (goto-char (1+ (point-min)))
    (delete-char 1)
    (bragi--fontify (point-min) (point-max))
    (should (= 0 (bragi-test--overlays)))))

(ert-deftest bragi/a-rust-run-of-doc-comments-is-one-docstring ()
  "The lines of a `///' run are one docstring, and `////' is not one."
  (skip-unless (fboundp 'rust-ts-mode))
  (with-temp-buffer
    (rust-ts-mode)
    (insert (concat "/// Adds two numbers.\n///\n/// More.\n"
                    "fn add() {}\n\n//! Inner docs.\n//// a plain comment\n"))
    (let ((ranges (bragi--rust-ranges (point-min) (point-max))))
      (should (= (length ranges) 2))
      (should (equal (buffer-substring-no-properties
                      (car (nth 0 ranges)) (cdr (nth 0 ranges)))
                     "/// Adds two numbers.\n///\n/// More."))
      (should (equal (bragi--rust-text
                      (car (nth 0 ranges)) (cdr (nth 0 ranges)))
                     "Adds two numbers.\n\nMore."))
      (should (equal (bragi--rust-text
                      (car (nth 1 ranges)) (cdr (nth 1 ranges)))
                     "Inner docs.")))))

(ert-deftest bragi/a-rust-block-doc-comment-loses-its-gutter ()
  (skip-unless (fboundp 'rust-ts-mode))
  (with-temp-buffer
    (rust-ts-mode)
    (insert "/**\n * Adds two numbers.\n *\n * More.\n */\nfn add() {}\n")
    (let ((ranges (bragi--rust-ranges (point-min) (point-max))))
      (should (= (length ranges) 1))
      (should (equal (bragi--rust-text
                      (car (car ranges)) (cdr (car ranges)))
                     "Adds two numbers.\n\nMore.")))))

(ert-deftest bragi/rust-is-read-as-rustdoc-reads-it ()
  "An example loses its attributes and its hidden lines, a link its brackets."
  (should (equal (bragi--normalize
                  (concat "Adds.\n\n# Examples\n\n```rust,no_run\n"
                          "# let x = 1;\n## let y = 2;\nx + y\n```")
                  'rust)
                 (concat "Adds.\n\n# Examples\n\n```rust\n"
                         "let x = 1;\n# let y = 2;\nx + y\n```")))
  (should (equal (bragi--normalize "Use [`Vec`] now." 'rust)
                 "Use `Vec` now."))
  (should (equal (bragi--normalize
                  "A [`Display`][std::fmt::Display] impl." 'rust)
                 "A `Display` impl."))
  (should (equal (bragi--normalize
                  "Use [`accept`](`UnixListener::accept`)." 'rust)
                 "Use `accept`."))
  ;; A Markdown link is already a link, and stays one.
  (should (equal (bragi--normalize
                  "A [`link`](https://example.com/x)." 'rust)
                 "A [`link`](https://example.com/x)."))
  ;; HTML is read as HTML in Rust too, as rustdoc writes warnings in it.
  (should (equal (bragi--normalize
                  "<div class=\"warning\">\n\nCareful.\n\n</div>" 'rust)
                 "Careful.")))

(ert-deftest bragi/a-rust-doc-comment-is-drawn-in-place ()
  (skip-unless (bragi-test--markdown-ready-p))
  (skip-unless (fboundp 'rust-ts-mode))
  (with-temp-buffer
    (rust-ts-mode)
    (insert (concat "/// Adds two numbers.\n///\n/// # Examples\n///\n"
                    "/// ```\n/// let x = add(1, 2);\n/// ```\n"
                    "fn add(a: i32, b: i32) -> i32 { a + b }\n"))
    (goto-char (point-max))
    (bragi-mode 1)
    (bragi--fontify (point-min) (point-max))
    (should (= 1 (bragi-test--overlays)))
    (let ((display (overlay-get (cl-find-if
                                 (lambda (overlay) (overlay-get overlay 'bragi))
                                 (overlays-in (point-min) (point-max)))
                                'display)))
      (should (string-match-p "Adds two numbers" display))
      (should (string-match-p "Examples" display))
      (should-not (string-match-p "///" display))
      (should (eq (get-text-property (string-match "Adds" display) 'face display)
                  'bragi-prose))
      (should (eq (get-text-property (string-match "Examples" display) 'face display)
                  'bragi-heading)))))

(ert-deftest bragi/the-prose-is-italic-in-every-language ()
  "The prose is a quotation of the code: italic, and not fixed-pitch."
  (should (eq (face-attribute 'bragi-prose :slant nil t) 'italic))
  (should-not (equal (face-attribute 'bragi-prose :family nil t)
                     (face-attribute 'bragi-code :family nil t)))
  ;; The heading, the code and the marked word do not lean with it.
  (should-not (eq (face-attribute 'bragi-heading :slant nil t) 'italic))
  (should-not (eq (face-attribute 'bragi-code :slant nil t) 'italic))
  (should (eq (face-attribute 'bragi-emphasis :slant nil t) 'italic)))

(ert-deftest bragi/an-inline-tag-may-wrap-and-hold-a-backslash ()
  "A tag wrapped over two lines, or holding a backslash, is still read."
  (should (equal (bragi--normalize
                  "The default {@code Object toString()\n} is used." 'jvm)
                 "The default `Object toString()` is used."))
  (should (equal (bragi--normalize
                  "Namely: {@code \\b \\n \\t \\f \\r}." 'jvm)
                 "Namely: `\\b \\n \\t \\f \\r`."))
  (should (equal (bragi--normalize "{@inheritDoc}" 'jvm)
                 "inherited documentation")))

(ert-deftest bragi/an-html-table-becomes-a-markdown-table ()
  (let ((markdown (bragi--normalize
                   (concat "Wraps a line.\n\n<table border=\"1\">\n"
                           "<caption>Examples</caption>\n<tr>\n"
                           "<th>input</th>\n<th>result</th>\n</tr>\n<tr>\n"
                           "<td>null</td>\n<td>0</td>\n</tr>\n</table>")
                   'jvm)))
    (should (string-match-p "\\`Wraps a line\\.\n\nExamples\n\n| input | result |"
                            markdown))
    (should (string-match-p "^| --- | --- |$" markdown))
    (should (string-match-p "^| null | 0 |$" markdown))
    (should-not (string-match-p "<t[dh]\\|<table\\|<caption" markdown))))

(ert-deftest bragi/a-texinfo-item-holds-the-lines-under-it ()
  "Guile writes `@item' alone and its text on the lines after it."
  (should (equal (bragi--normalize
                  (concat "@enumerate 0\n@item\nfirst thing\n"
                          "@item\nsecond thing\n@end enumerate")
                  'scheme)
                 "0. first thing\n1. second thing")))

(ert-deftest bragi/a-texinfo-example-unwraps-its-inline-commands ()
  "Markdown cannot show emphasis inside a fence, so the command is its text."
  (should (equal (bragi--normalize
                  "@example\n(guard (@var{exn}) @var{body})\n@end example"
                  'scheme)
                 "```scheme\n(guard (exn) body)\n```")))

(ert-deftest bragi/a-wrapped-texinfo-command-is-read-whole ()
  (should (equal (bragi--normalize
                  "A @ref{sxml transform\npre-post-order,,pre-post-order}."
                  'scheme)
                 "A “sxml transform pre-post-order”."))
  (should (equal (bragi--normalize
                  (concat "@itemize\n@item first\n@end\nitemize")
                  'scheme)
                 "- first"))
  ;; A command whose brace was never closed is closed at the end of its line.
  (should (equal (bragi--normalize "Pass @code{foo." 'scheme)
                 "Pass `foo.`")))

(ert-deftest bragi/the-mode-follows-rust-too ()
  (skip-unless (fboundp 'rust-ts-mode))
  (with-temp-buffer
    (rust-ts-mode)
    (should bragi-mode)))

(ert-deftest bragi/an-elisp-form-keeps-the-docstring-that-opens-it ()
  (with-temp-buffer
    (emacs-lisp-mode)
    (insert (concat "(defun foo (x)\n  \"Do it.\"\n  x)\n\n"
                    "(defvar v 1 \"A value.\")\n\n"
                    "(defvar w \"Only a docstring.\")\n\n"
                    "(defcustom c 2 \"A setting.\" :type 'integer)\n\n"
                    "(define-minor-mode m \"A mode.\")\n\n"
                    "(defun bare () 1)\n"))
    (let ((ranges (bragi--elisp-ranges (point-min) (point-max))))
      (should (= 5 (length ranges)))
      (should (equal (mapcar (lambda (range)
                               (bragi--elisp-text (car range) (cdr range)))
                             ranges)
                     '("Do it." "A value." "Only a docstring." "A setting." "A mode."))))))

(ert-deftest bragi/an-elisp-docstring-is-read-as-a-string ()
  (with-temp-buffer
    (emacs-lisp-mode)
    (insert "(defun foo ()\n  \"One line.\\n\\nTwo \\\"quoted\\\" lines.\"\n  nil)\n")
    (let ((range (car (bragi--elisp-ranges (point-min) (point-max)))))
      (should (equal (bragi--elisp-text (car range) (cdr range))
                     "One line.\n\nTwo \"quoted\" lines.")))))

(ert-deftest bragi/an-elisp-key-is-shown-as-the-key-it-runs ()
  (with-temp-buffer
    (emacs-lisp-mode)
    (insert "(defun foo ()\n  \"Go down with \\\\[next-line].\"\n  nil)\n")
    (let ((range (car (bragi--elisp-ranges (point-min) (point-max)))))
      (should (string-match-p "Go down with C-n\\."
                              (bragi--elisp-text (car range) (cdr range)))))))

(ert-deftest bragi/an-elisp-symbol-in-quotes-is-code ()
  (should (equal (bragi--normalize "\u2018foo\u2019 and `bar'." 'elisp)
                 "`foo` and `bar`."))
  ;; An apostrophe is punctuation, not a quote that was opened.
  (should (equal (bragi--normalize "Don\u2019t do it." 'elisp)
                 "Don\u2019t do it.")))

(ert-deftest bragi/an-elisp-docstring-is-drawn-in-place ()
  (skip-unless (bragi-test--markdown-ready-p))
  (with-temp-buffer
    (emacs-lisp-mode)
    (insert "(defun foo ()\n  \"Adds one.\n\nUse `bar'.\"\n  nil)\n")
    (goto-char (point-max))
    (bragi-mode 1)
    (bragi--fontify (point-min) (point-max))
    (should (= 1 (bragi-test--overlays)))
    (let ((display (overlay-get (cl-find-if
                                 (lambda (overlay) (overlay-get overlay 'bragi))
                                 (overlays-in (point-min) (point-max)))
                                'display)))
      (should (string-match-p "Adds one" display))
      (should (string-match-p "Use bar\\." display))
      (should-not (string-match-p "\"\|`" display))
      (should (eq (get-text-property (string-match "Adds" display) 'face display)
                  'bragi-prose))
      (should (eq (car-safe (get-text-property (string-match "\\bbar\\b" display)
                                               'face display))
                  'bragi-code)))))

(ert-deftest bragi/a-comment-next-to-an-autoload-cookie-is-still-read ()
  (skip-unless (bragi-test--markdown-ready-p))
  (with-temp-buffer
    (emacs-lisp-mode)
    (insert ";;;###autoload\n;; A note about the thing.\n\n(defun foo () 1)\n")
    (goto-char (point-max))
    (bragi-mode 1)
    (bragi--fontify (point-min) (point-max))
    (should (= 1 (bragi-test--overlays)))
    (let ((display (overlay-get (cl-find-if
                                 (lambda (overlay) (overlay-get overlay 'bragi))
                                 (overlays-in (point-min) (point-max)))
                                'display)))
      (should (string-match-p "A note about the thing" display))
      (should-not (string-match-p "autoload" display)))))

(ert-deftest bragi/an-elisp-comment-is-prose-not-texinfo ()
  (skip-unless (bragi-test--markdown-ready-p))
  (with-temp-buffer
    (emacs-lisp-mode)
    (insert ";; Set `foo' to (bar) and see.\n(defun foo () 1)\n")
    (goto-char (point-max))
    (bragi-mode 1)
    (bragi--fontify (point-min) (point-max))
    (should (= 1 (bragi-test--overlays)))
    (let ((display (overlay-get (cl-find-if
                                 (lambda (overlay) (overlay-get overlay 'bragi))
                                 (overlays-in (point-min) (point-max)))
                                'display)))
      (should (string-match-p "Set foo to (bar) and see" display))
      (should (eq (car-safe (get-text-property (string-match "\\bfoo\\b" display)
                                               'face display))
                  'bragi-code)))))

(ert-deftest bragi/the-mode-follows-emacs-lisp-too ()
  (with-temp-buffer
    (emacs-lisp-mode)
    (should bragi-mode)))

(ert-deftest bragi/a-run-of-line-comments-is-one-rendering ()
  (skip-unless (bragi-test--markdown-ready-p))
  (with-temp-buffer
    (java-mode)
    (insert (concat "class A {\n// Adds two numbers.\n//\n"
                    "// - one\n// - two\nint x;\n}\n"))
    (goto-char (point-max))
    (bragi-mode 1)
    (bragi--fontify (point-min) (point-max))
    (should (= 1 (bragi-test--overlays)))
    (let ((display (overlay-get (cl-find-if
                                 (lambda (overlay) (overlay-get overlay 'bragi))
                                 (overlays-in (point-min) (point-max)))
                                'display)))
      (should (string-match-p "Adds two numbers" display))
      (should (string-match-p "one" display))
      (should-not (string-match-p "//" display))
      (should (eq (get-text-property (string-match "Adds" display) 'face display)
                  'bragi-prose)))))

(ert-deftest bragi/a-comment-after-code-is-left-alone ()
  "Replacing it would take the code on its line with it."
  (with-temp-buffer
    (java-mode)
    (insert "int x = 1; // a note\nint y = 2;\n")
    (goto-char (point-max))
    (bragi-mode 1)
    (bragi--fontify (point-min) (point-max))
    (should (= 0 (bragi-test--overlays)))))

(ert-deftest bragi/a-block-comment-is-read-as-markdown ()
  (with-temp-buffer
    (java-mode)
    (insert "/*\n * A block comment.\n *\n * With `code` in it.\n */\n")
    (should (equal (bragi--comment-text (point-min) (1- (point-max)))
                   "A block comment.\n\nWith `code` in it."))))

(ert-deftest bragi/a-documentation-comment-is-not-a-plain-one ()
  (skip-unless (fboundp 'rust-ts-mode))
  (with-temp-buffer
    (rust-ts-mode)
    (insert (concat "// A plain comment.\n\n/// A doc comment.\n"
                    "//! An inner one.\n\nfn f() {}\n"))
    (let ((ranges (bragi--comment-ranges (point-min) (point-max))))
      (should (= 1 (length ranges)))
      (should (equal (bragi--comment-text (car (car ranges))
                                                   (cdr (car ranges)))
                     "A plain comment.")))))

(ert-deftest bragi/a-scheme-comment-is-prose-not-texinfo ()
  "A `;' comment may say `@' without meaning a Texinfo command."
  (let ((text (bragi--normalize "A path such as @code{x}." 'comment)))
    (should (equal text "A path such as @code{x}."))))

(ert-deftest bragi/the-semicolons-of-a-scheme-comment-are-a-heading ()
  (with-temp-buffer
    (scheme-mode)
    (insert ";;; Commentary:\n;;\n;; The prose under it.\n")
    (should (equal (bragi--comment-text (point-min) (1- (point-max)))
                   "### Commentary:\n\nThe prose under it."))))

(ert-deftest bragi/a-header-written-in-semicolons-is-not-all-headings ()
  "Guix writes a whole file header with `;;;', and none of it is a heading."
  (with-temp-buffer
    (scheme-mode)
    (insert (concat ";;; GNU Guix --- Functional package management for GNU\n"
                    ";;; Copyright \u00a9 2021 Xinglu Chen\n;;;\n"
                    ";;; This file is part of GNU Guix.\n"))
    (should (equal (bragi--comment-text (point-min) (1- (point-max)))
                   (concat "GNU Guix --- Functional package management for GNU\n"
                           "Copyright \u00a9 2021 Xinglu Chen\n\n"
                           "This file is part of GNU Guix.")))))

(ert-deftest bragi/comments-can-be-turned-off ()
  (skip-unless (bragi-test--markdown-ready-p))
  (with-temp-buffer
    (java-mode)
    (insert "/** Docs. */\n// A comment.\nint x;\n")
    (goto-char (point-max))
    (let ((bragi-comments nil))
      (bragi-mode 1)
      (bragi--fontify (point-min) (point-max))
      (should (= 1 (bragi-test--overlays))))))

(ert-deftest bragi/a-language-can-be-left-out ()
  (skip-unless (bragi-test--markdown-ready-p))
  (skip-unless (fboundp 'rust-ts-mode))
  (with-temp-buffer
    (rust-ts-mode)
    (insert "/// Docs.\n// A comment.\nfn f() {}\n")
    (goto-char (point-max))
    (let ((bragi-languages '(jvm scheme)))
      (bragi-mode 1)
      (bragi--fontify (point-min) (point-max))
      ;; The comment is still read, the docstring left as source.
      (should (= 1 (bragi-test--overlays))))))

(ert-deftest bragi/the-comment-languages-can-be-chosen ()
  (skip-unless (bragi-test--markdown-ready-p))
  (with-temp-buffer
    (java-mode)
    (insert "/** Docs. */\n// A comment.\nint x;\n")
    (goto-char (point-max))
    (let ((bragi-comment-languages '(scheme)))
      (bragi-mode 1)
      (bragi--fontify (point-min) (point-max))
      (should (= 1 (bragi-test--overlays))))))

(ert-deftest bragi/a-literal-angle-bracket-is-not-an-html-tag ()
  "`<proc.h>' names a header, and `<p>' is still a paragraph."
  (should (equal (bragi--normalize "<proc.h>" 'jvm) "<proc.h>"))
  (should (equal (bragi--normalize "<p>One.</p><p>Two.</p>" 'jvm)
                 "One.\n\nTwo.")))

;;
