;;; bragi-test.el --- Tests for bragi.el -*- lexical-binding: t -*-

;; SPDX-License-Identifier: MIT
;; Copyright © Josep Bigorra <jjbigorra@gmail.com>

;;; Commentary:

;; Every reader is a pure function of the text it is given, so most of
;; these call it and compare strings; the rest put bragi in a buffer and
;; read what the overlays show.  A test that needs something the machine
;; may not have -- `markdown-mode' for the renderer, the Rust grammar for
;; `rust-ts-mode' -- is skipped where it is missing, rather than failing
;; for a reason that is not the package's.
;;
;;   maak test

;;; Code:

(setq load-prefer-newer t)
(require 'cl-lib)
(require 'subr-x)
(require 'ert)

(add-to-list 'load-path
             (expand-file-name ".." (file-name-directory (file-truename load-file-name))))

;; `markdown-mode' is what a rendered docstring is laid out with, and
;; `nix-ts-mode' and `yaml-mode' are the major modes of the comment-only
;; languages that Emacs does not ship.  Where they are installed through
;; Elpaca they are looked for there, so the tests that need them run here;
;; `package-install' and every other way of having them on `load-path' work
;; as well, and a test whose mode or grammar is missing skips itself.
(dolist (name '("markdown-mode" "yaml-mode" "nix-ts-mode"))
  (let ((build (expand-file-name name (expand-file-name "elpaca/builds"
                                                        user-emacs-directory))))
    (when (file-directory-p build)
      (add-to-list 'load-path build))))

(require 'bragi)

;; A major mode that is not Emacs's own is loaded where it is here, so that
;; the tests can ask whether it is.
(dolist (feature '(yaml-mode nix-ts-mode))
  (require feature nil t))

;; ====== The renderings ======
;;

(defun bragi-test--markdown-ready-p ()
  "Return non-nil when the Markdown renderer a docstring needs is there."
  (require 'markdown-mode nil t) (fboundp 'gfm-view-mode))

(defun bragi-test--rust-ready-p ()
  "Return non-nil when a Rust buffer can be opened here.

`rust-ts-mode' being defined is not enough: it parses with the Rust grammar,
and an Emacs that installs grammars on demand asks whether to install a
missing one -- a question is not an answer a batch run can give, and asking it
failed six tests on a runner that had no grammar rather than skipping them."
  (and (fboundp 'rust-ts-mode)
       (progn (require 'treesit nil t)
         (treesit-language-available-p 'rust))))

(defun bragi-test--typescript-ready-p ()
  "Return non-nil when a TypeScript buffer can be opened here.

`typescript-ts-mode' parses with the TypeScript grammar, which is not
installed everywhere; a machine without it skips these tests rather than
answering the question an Emacs asks before it installs one."
  (and (fboundp 'typescript-ts-mode)
       (progn (require 'treesit nil t)
         (treesit-language-available-p 'typescript))))

(defun bragi-test--grammar-ready-p (mode language)
  "Return non-nil when MODE and the tree-sitter grammar LANGUAGE are here.

A major mode that is defined but whose grammar is missing asks whether to
install it, which is a question a batch run cannot answer; the tests that
open such a buffer skip instead."
  (and (fboundp mode)
       (progn (require 'treesit nil t)
         (treesit-language-available-p language))))

(defun bragi-test--elixir-ready-p ()
  "Return non-nil when an Elixir buffer can be opened here.

`elixir-ts-mode' is Emacs's own since 30.1, and it parses with the Elixir
grammar, which is not installed everywhere; a machine without it skips
these tests rather than answering the question an Emacs asks before it
installs one."
  (bragi-test--grammar-ready-p 'elixir-ts-mode 'elixir))

;; `haskell-mode' is not part of Emacs, and the package that provides it is
;; not installed everywhere.  The tests that open a Haskell buffer define a
;; mode of that name, with the syntax the language has, so that they read
;; Haskell rather than a buffer whose `--' is an operator: the reader finds
;; comments through the syntax table, and a table without one would say
;; nothing at all.
(defconst bragi-test--haskell-syntax-table
  (let ((table (make-syntax-table prog-mode-syntax-table)))
    (modify-syntax-entry ?- ". 12b" table)
    (modify-syntax-entry ?\n "> b" table)
    (modify-syntax-entry ?{ ". 14" table)
    (modify-syntax-entry ?} ". 24" table)
    table)
  "The syntax Haskell has: `--' comments, `{- -}' blocks and strings.")

(unless (fboundp 'haskell-mode)
  (define-derived-mode haskell-mode prog-mode "Haskell"
    "A stand-in for the `haskell-mode' package, for the tests."
    (set-syntax-table bragi-test--haskell-syntax-table)))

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

(defconst bragi-test--directory
  (file-name-directory (file-truename load-file-name))
  "The directory this file is in.")

(defun bragi-test--package-file (name)
  "Return the path of NAME, a file of the package."
  (expand-file-name name bragi-test--directory))

(ert-deftest bragi/the-version-is-one-version ()
  "The header, the constant and the changelog name the same version.

A release is the one moment the three can drift apart, and the one moment
nobody reads the file they drift in."
  (with-temp-buffer
    (insert-file-contents (bragi-test--package-file "../bragi.el"))
    (goto-char (point-min))
    (should (re-search-forward "^;; Version: \\([0-9.]+\\)$" nil t))
    (should (equal (match-string 1) bragi-version)))
  (with-temp-buffer
    (insert-file-contents (bragi-test--package-file "../NEWS.org"))
    (goto-char (point-min))
    (should (search-forward (format "** v%s " bragi-version) nil t))))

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
  (skip-unless (bragi-test--rust-ready-p))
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

(ert-deftest bragi/a-rust-doc-marker-in-a-string-or-comment-is-no-docstring ()
  "A `///' written inside a string or a block comment begins no doc comment."
  (skip-unless (bragi-test--rust-ready-p))
  (with-temp-buffer
    (rust-ts-mode)
    (insert (concat "/// Real docs.\n"
                    "fn doc() {}\n\n"
                    "const RAW: &str = r#\"\n/// not a doc comment\n\"#;\n\n"
                    "/*\n/// not a doc comment in a block comment\n*/\n\n"
                    "/**\n/// Not a nested doc comment.\nBlock docs.\n*/\n"))
    (let ((ranges (bragi--rust-ranges (point-min) (point-max))))
      (should (= 2 (length ranges)))
      (should (equal (bragi--rust-text
                      (car (nth 0 ranges)) (cdr (nth 0 ranges)))
                     "Real docs."))
      (should (equal (bragi--rust-text
                      (car (nth 1 ranges)) (cdr (nth 1 ranges)))
                     "/// Not a nested doc comment.\nBlock docs.")))))

(ert-deftest bragi/a-rust-block-doc-comment-loses-its-gutter ()
  (skip-unless (bragi-test--rust-ready-p))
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
                          "# let x = 1;\n#\n## let y = 2;\nx + y\n```")
                  'rust)
                 (concat "Adds.\n\n# Examples\n\n```rust\n"
                         "let x = 1;\n\n# let y = 2;\nx + y\n```")))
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
  (skip-unless (bragi-test--rust-ready-p))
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

(ert-deftest bragi/the-prose-can-be-upright ()
  "`bragi-prose-italic' is the one choice a reader most often wants back."
  (should bragi-prose-italic)
  (should (assq 'bragi-prose-italic (get 'bragi-faces 'custom-group)))
  ;; The upright faces are the sloped ones with the one attribute taken off,
  ;; and with nothing else about them changed: a theme that repaints the
  ;; prose repaints these with it.
  (should-not (eq (face-attribute 'bragi-prose-upright :slant nil t) 'italic))
  (should-not (eq (face-attribute 'bragi-emphasis-upright :slant nil t) 'italic))
  (should (equal (face-attribute 'bragi-prose-upright :family nil t)
                 (face-attribute 'bragi-prose :family nil t)))
  (should (equal (face-attribute 'bragi-emphasis-upright :family nil t)
                 (face-attribute 'bragi-emphasis :family nil t)))
  (should (eq (face-attribute 'bragi-emphasis-upright :weight nil t) 'bold))
  ;; And they are the faces the drawing picks when the option is nil.
  (should (eq (bragi--prose-face) 'bragi-prose))
  (should (eq (bragi--emphasis-face) 'bragi-emphasis))
  (let ((bragi-prose-italic nil))
    (should (eq (bragi--prose-face) 'bragi-prose-upright))
    (should (eq (bragi--emphasis-face) 'bragi-emphasis-upright))))

(ert-deftest bragi/a-docstring-is-drawn-upright-when-the-option-says-so ()
  (skip-unless (bragi-test--markdown-ready-p))
  (with-temp-buffer
    (python-mode)
    (insert (concat "def f():\n"
                    "    \"\"\"Doc one, with *emphasis* and `code`.\"\"\"\n"
                    "    return 1\n"))
    (goto-char (point-max))
    (let ((bragi-prose-italic nil))
      (bragi-mode 1)
      (bragi--fontify (point-min) (point-max))
      (should (= 1 (bragi-test--overlays)))
      (let ((display (overlay-get (car (bragi-test--bragi-overlays)) 'display)))
        (should (eq (get-text-property (string-match "Doc" display) 'face display)
                    'bragi-prose-upright))
        (should (eq (get-text-property (string-match "emphasis" display)
                                       'face display)
                    'bragi-emphasis-upright))
        ;; The code does not lean either way.
        (should (eq (car-safe (get-text-property (string-match "\\bcode\\b" display)
                                                 'face display))
                    'bragi-code))))))

(ert-deftest bragi/turning-the-italic-off-draws-the-buffers-again ()
  "A rendering keeps the faces it was made with, so the cache goes with it."
  (skip-unless (bragi-test--markdown-ready-p))
  (clrhash bragi--cache)
  (setq bragi--cache-order nil)
  (with-temp-buffer
    (python-mode)
    (insert "def f():\n    \"\"\"Doc.\"\"\"\n    return 1\n")
    (goto-char (point-max))
    (bragi-mode 1)
    (bragi--fontify (point-min) (point-max))
    (should (= 1 (bragi-test--overlays)))
    (should (eq (get-text-property
                 0 'face (overlay-get (car (bragi-test--bragi-overlays)) 'display))
                'bragi-prose))
    (unwind-protect
      (progn
        (customize-set-variable 'bragi-prose-italic nil)
        ;; The renderings made before the change are forgotten with it, and
        ;; the buffer is left to be fontified again.
        (should (= 0 (hash-table-count bragi--cache)))
        (should (= 0 (bragi-test--overlays)))
        (bragi--fontify (point-min) (point-max))
        (should (= 1 (bragi-test--overlays)))
        (should (eq (get-text-property
                     0 'face (overlay-get (car (bragi-test--bragi-overlays))
                                          'display))
                    'bragi-prose-upright)))
      (customize-set-variable 'bragi-prose-italic t))))

(ert-deftest bragi/a-binding-of-the-option-does-not-redraw-anything ()
  "A `let' is a question about the option, not a change to what it says."
  (skip-unless (bragi-test--markdown-ready-p))
  (clrhash bragi--cache)
  (setq bragi--cache-order nil)
  (with-temp-buffer
    (python-mode)
    (insert "def f():\n    \"\"\"Doc.\"\"\"\n    return 1\n")
    (goto-char (point-max))
    (bragi-mode 1)
    (bragi--fontify (point-min) (point-max))
    (let ((bragi-prose-italic nil))
      (bragi--fontify (point-min) (point-max))
      (should (= 1 (bragi-test--overlays)))
      ;; The rendering a binding made is a rendering of its own, kept under a
      ;; key of its own: it cannot be handed to a pass that draws sloped.
      (should (= 2 (hash-table-count bragi--cache))))
    (bragi--fontify (point-min) (point-max))
    (should (eq (get-text-property
                 0 'face (overlay-get (car (bragi-test--bragi-overlays)) 'display))
                'bragi-prose))))

(ert-deftest bragi/the-rendering-can-be-asked-for-again ()
  "`bragi-refresh' forgets the renderings and draws the buffers again."
  (skip-unless (bragi-test--markdown-ready-p))
  (should (commandp #'bragi-refresh))
  (clrhash bragi--cache)
  (setq bragi--cache-order nil)
  (with-temp-buffer
    (python-mode)
    (insert "def f():\n    \"\"\"Doc.\"\"\"\n    return 1\n")
    (goto-char (point-max))
    (bragi-mode 1)
    (bragi--fontify (point-min) (point-max))
    (should (= 1 (bragi-test--overlays)))
    (should (= 1 (hash-table-count bragi--cache)))
    (bragi-refresh)
    (should (= 0 (hash-table-count bragi--cache)))
    ;; What was drawn is drawn again by the next pass, from the same text.
    (should (= 0 (bragi-test--overlays)))
    (bragi--fontify (point-min) (point-max))
    (should (= 1 (bragi-test--overlays)))))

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

(ert-deftest bragi/every-texinfo-definition-command-is-a-signature ()
  "A `@defmethod' or a `@deftypefnx' begins a signature, as `@deffn' does."
  (should (equal (bragi--normalize
                  "@defmethod {Generic Function} area ((shape <circle>))\n@end defmethod"
                  'scheme)
                 "*Generic Function* **`area`** ((shape <circle>))"))
  (should (equal (bragi--normalize
                  (concat "@deftypefn {C Function} int foo (int a)\n"
                          "@deftypefnx {C Function} int foo (int a, int b)\n"
                          "@end deftypefn")
                  'scheme)
                 (concat "*C Function* **`int`** foo (int a)\n"
                         "*C Function* **`int`** foo (int a, int b)")))
  ;; A docstring that writes nothing but a `@defivar' is Texinfo too.
  (should (bragi--texinfo-p "@defivar Foo bar\nThe bar of a Foo."))
  (should (equal (bragi--normalize
                  "@defivar Foo bar\nThe bar of a Foo.\n@end defivar"
                  'scheme)
                 "**`Foo`** bar\nThe bar of a Foo.")))

(ert-deftest bragi/a-texinfo-table-marks-the-names-it-holds ()
  "A `@table @code' entry is a name and what it means, not one code run."
  (should (equal (bragi--normalize
                  "@table @code\n@item car\n@itemx cdr\nReturn the pair.\n@end table"
                  'scheme)
                 "- `car`, `cdr` — Return the pair."))
  (should (equal (bragi--normalize
                  "@table @var\n@item width\nHow wide.\n@end table"
                  'scheme)
                 "- *width* — How wide."))
  (should (equal (bragi--normalize
                  "@table @asis\n@item foo\nSays foo.\n@end table"
                  'scheme)
                 "- foo — Says foo."))
  ;; A name already written as code is marked once, not twice.
  (should (equal (bragi--normalize
                  "@table @code\n@item @code{bar}\nSays bar.\n@end table"
                  'scheme)
                 "- `bar` — Says bar.")))

(ert-deftest bragi/more-scheme-forms-carry-a-docstring ()
  "The forms that write a docstring first in a body, and the contract's place."
  (dolist (text '("(define/contract (f x) (-> integer? integer?)\n  \"Doc.\"\n  x)\n"
                  "(define-syntax-rule (swap! x y)\n  \"Doc.\"\n  (let ((t x)) x))\n"
                  "(define-inlinable (foo x)\n  \"Doc.\"\n  x)\n"
                  "(define-macro (foo x)\n  \"Doc.\"\n  x)\n"
                  "(define f (lambda* (x #:key y)\n  \"Doc.\"\n  x))\n"
                  "(define-values (a b)\n  \"Doc.\"\n  (values 1 2))\n"
                  "(define-public* (foo x)\n  \"Doc.\"\n  x)\n"
                  "(define*-public (foo x)\n  \"Doc.\"\n  x)\n"))
    (with-temp-buffer
      (scheme-mode)
      (insert text)
      (should (= 1 (length (bragi--scheme-ranges (point-min) (point-max))))))))

(ert-deftest bragi/the-contract-of-a-define-is-not-a-docstring ()
  "A `define/contract' writes its contract before the body, not a docstring."
  (dolist (text (list "(define/contract x integer? \"a value\" 1)\n"
                      (concat "(define/contract (f x) (-> integer? integer?)\n"
                              "  (foo)\n  \"not a docstring\")\n")))
    (with-temp-buffer
      (scheme-mode)
      (insert text)
      (should-not (bragi--scheme-ranges (point-min) (point-max))))))

(ert-deftest bragi/the-mode-follows-rust-too ()
  (skip-unless (bragi-test--rust-ready-p))
  (with-temp-buffer
    (rust-ts-mode)
    (should bragi-mode)))

(ert-deftest bragi/an-elisp-form-keeps-the-docstring-that-opens-it ()
  (with-temp-buffer
    (emacs-lisp-mode)
    (insert (concat "(defun foo (x)\n  \"Do it.\"\n  x)\n\n"
                    "(defvar v 1 \"A value.\")\n\n"
                    "(defvar w \"Only a value.\")\n\n"
                    "(defcustom c 2 \"A setting.\" :type 'integer)\n\n"
                    "(define-minor-mode m \"A mode.\")\n\n"
                    "(defun bare () 1)\n"))
    (let ((ranges (bragi--elisp-ranges (point-min) (point-max))))
      (should (= 4 (length ranges)))
      (should (equal (mapcar (lambda (range)
                               (bragi--elisp-text (car range) (cdr range)))
                             ranges)
                     '("Do it." "A value." "A setting." "A mode."))))))

(ert-deftest bragi/an-elisp-value-string-is-not-a-docstring ()
  "A string written as a value is the value, not documentation."
  (with-temp-buffer
    (emacs-lisp-mode)
    (insert (concat "(defvar w \"Only a value.\")\n\n"
                    "(defconst c \"Another value.\")\n\n"
                    "(defvar-local l \"A local value.\")\n"))
    (should-not (bragi--elisp-ranges (point-min) (point-max)))))

(ert-deftest bragi/an-elisp-keymap-doc-is-read ()
  "A `defvar-keymap' writes its docstring in the value of `:doc'."
  (with-temp-buffer
    (emacs-lisp-mode)
    (insert (concat "(defvar-keymap foo-map\n"
                    "  :doc \"Keys for foo.\"\n"
                    "  \"a\" #'foo)\n\n"
                    "(defvar-keymap bar-map\n"
                    "  :parent foo-map\n"
                    "  :doc \"Keys for bar.\"\n"
                    "  \"b\" #'bar)\n\n"
                    "(defvar-keymap baz-map\n"
                    "  :doc (concat \"Not \" \"a string.\")\n"
                    "  \"c\" #'baz)\n\n"
                    "(defvar-keymap close-map\n"
                    "  :doc \"Keys closed.\")\n\n"
                    "(defvar-keymap plain-map\n"
                    "  \"d\" #'plain)\n"))
    (let ((ranges (bragi--elisp-ranges (point-min) (point-max))))
      (should (= 3 (length ranges)))
      (should (equal (mapcar (lambda (range)
                               (bragi--elisp-text (car range) (cdr range)))
                             ranges)
                     '("Keys for foo." "Keys for bar." "Keys closed.")))
      (should (equal (buffer-substring-no-properties
                      (car (car ranges)) (cdr (car ranges)))
                     ":doc \"Keys for foo.\""))
      (should (equal (buffer-substring-no-properties
                      (car (nth 2 ranges)) (cdr (nth 2 ranges)))
                     ":doc \"Keys closed.\")")))))

(ert-deftest bragi/an-elisp-keymap-doc-is-drawn-in-place ()
  (skip-unless (bragi-test--markdown-ready-p))
  (with-temp-buffer
    (emacs-lisp-mode)
    (insert (concat "(defvar-keymap foo-map\n  :doc \"Keys for foo.\"\n  \"a\" #'foo)\n\n"
                    "(defvar-keymap bar-map\n  :doc \"Keys for bar.\")\n"))
    (goto-char (point-max))
    (bragi-mode 1)
    (bragi--fontify (point-min) (point-max))
    (should (= 2 (bragi-test--overlays)))
    (let ((displays (mapcar (lambda (overlay) (or (overlay-get overlay 'display) ""))
                            (cl-remove-if-not
                             (lambda (overlay) (overlay-get overlay 'bragi))
                             (overlays-in (point-min) (point-max))))))
      (should (cl-some (lambda (display) (string-match-p "Keys for foo" display))
                       displays))
      (should (cl-some (lambda (display) (string-match-p "Keys for bar" display))
                       displays))
      (should-not (cl-some (lambda (display) (string-match-p ":doc" display))
                           displays)))))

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

(ert-deftest bragi/a-block-comment-loses-the-alignment-of-its-opener ()
  "The lines under `/*' are aligned with the text after it, not with code."
  (with-temp-buffer
    (java-mode)
    (insert "/* A line of prose that the comment\n   continues here. */\n")
    (should (equal (bragi--comment-text (point-min) (1- (point-max)))
                   "A line of prose that the comment\ncontinues here.")))
  ;; An indented opener takes its own alignment off too.
  (with-temp-buffer
    (java-mode)
    (insert "    /* A line of prose that the comment\n       continues here. */\n")
    (should (equal (bragi--comment-text
                    (save-excursion (goto-char (point-min))
                      (skip-chars-forward " \t")
                      (point))
                    (1- (point-max)))
                   "A line of prose that the comment\ncontinues here.")))
  ;; A line of code keeps what it has beyond that alignment.
  (with-temp-buffer
    (java-mode)
    (insert "/* Example:\n\n       frob ();\n*/\n")
    (should (equal (bragi--comment-text (point-min) (1- (point-max)))
                   "Example:\n\n    frob ();"))))

(ert-deftest bragi/a-documentation-comment-is-not-a-plain-one ()
  (skip-unless (bragi-test--rust-ready-p))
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

(ert-deftest bragi/a-bare-rule-of-semicolons-is-not-an-empty-heading ()
  "A bare `;;;' is a divider between sections, and a heading needs words."
  (with-temp-buffer
    (scheme-mode)
    (insert (concat ";;;\n;;; Preparing ECA before it is asked for\n;;;\n"
                    ";; A chat that starts.\n"))
    (let ((text (bragi--comment-text (point-min) (1- (point-max)))))
      (should (string-match-p "^### Preparing ECA before it is asked for$" text))
      (should-not (string-match-p "^###[ \t]*$" text))))
  ;; A rule of semicolons writes no heading at all.
  (with-temp-buffer
    (scheme-mode)
    (insert ";;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;\n")
    (should (equal (bragi--comment-text (point-min) (1- (point-max))) "")))
  ;; A heading is written at the level of its own line.
  (with-temp-buffer
    (scheme-mode)
    (insert ";;\n;;;; The sections under it\n;;\n")
    (should (string-match-p "^#### The sections under it$"
                            (bragi--comment-text (point-min) (1- (point-max)))))))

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
  (skip-unless (bragi-test--rust-ready-p))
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
;; ====== Python ======
;;

(ert-deftest bragi/a-python-docstring-opens-a-block ()
  "The first thing in a module, a function or a class is its docstring."
  (dolist (text '("\"\"\"Module.\"\"\"\nimport os\n"
                  "def f():\n    \"Doc.\"\n"
                  "def f(): \"Doc.\"\n"
                  "class A:\n    'Doc of A.'\n"
                  "async def f():\n    \"Doc.\"\n"
                  "def f(\n    a,\n    b,\n):\n    \"Doc.\"\n"
                  "@decorator\ndef f():\n    \"Doc.\"\n"
                  "def f():\n    # A note first.\n    \"Doc.\"\n"
                  "def f():  # a note after the colon\n    \"Doc.\"\n"
                  "class A:  # a note after the class header\n    \"Doc.\"\n"
                  "def f(x=[1, 2]):  # a note with a ( in it\n    \"Doc.\"\n"))
    (with-temp-buffer
      (python-mode)
      (insert text)
      (should (= 1 (length (bragi--python-ranges (point-min) (point-max))))))))

(ert-deftest bragi/a-python-parenthesized-docstring-opens-a-block ()
  "A parenthesized docstring is read when its opener is on a header line."
  (dolist (text '("def f(): (\n    \"doc\"\n)\n"
                  "def f(\n    x,\n): (\n    \"doc\"\n)\n"
                  "def f():\n    (  # note\n        \"Doc.\"\n    )\n"
                  "def f(): (  # note\n    \"Doc.\"\n)\n"
                  "def f():\n    # note\n    (\n        \"Doc.\"\n    )\n"))
    (with-temp-buffer
      (python-mode)
      (insert text)
      (let ((ranges (bragi--python-ranges (point-min) (point-max))))
        (should (= 1 (length ranges)))
        (should (member (bragi--python-text (car (car ranges)) (cdr (car ranges)))
                        '("doc" "Doc.")))))))

(ert-deftest bragi/a-python-docstring-is-the-strings-written-together ()
  "Python joins adjacent string literals into the one docstring."
  (dolist (text '("def f():\n    \"First \" \"second.\"\n"
                  "def f():\n    (\"First \"\n     \"second.\")\n"
                  "def f(): (\"First \" \"second.\")\n"
                  "def f():\n    (\n        \"First \"\n        \"second.\"\n    )\n"
                  "def f():\n    \"First \" \\\n        \"second.\"\n"
                  "def f():\n    (\"First \"  # a comment\n     \"second.\")\n"))
    (with-temp-buffer
      (python-mode)
      (insert text)
      (let ((ranges (bragi--python-ranges (point-min) (point-max))))
        (should (= 1 (length ranges)))
        (should (equal (bragi--python-text (car (car ranges)) (cdr (car ranges)))
                       "First second."))))))

(ert-deftest bragi/a-python-docstring-reads-each-string-as-written ()
  "A raw string among the pieces keeps its escapes; the others decode."
  (with-temp-buffer
    (python-mode)
    (insert "def f():\n    r\"First \\n raw. \" \"Read \\nnow.\"\n")
    (let ((range (car (bragi--python-ranges (point-min) (point-max)))))
      (should (equal (bragi--python-text (car range) (cdr range))
                     "First \\n raw. Read \nnow.")))))

(ert-deftest bragi/a-python-string-that-is-no-docstring-stays-source ()
  "Bytes, f-strings and strings an operator follows are not docstrings."
  (dolist (text '("def f():\n    b\"Bytes.\"\n"
                  "def f():\n    f\"Format.\"\n"
                  "def f():\n    rb\"Bytes.\"\n"
                  "def f():\n    \"Doc.\" + suffix\n"
                  "def f():\n    (\"Doc.\" + suffix)\n"
                  "def f():\n    x = (\"a\" \"b\")\n"
                  "def f():\n    x = (\"a\"\n         \"b\")\n"
                  "def f():\n    return (\"a\" \"b\")\n"
                  "def f():\n    x = foo(\n        \"not doc\"\n    )\n"
                  "x = (\n    \"not doc\"\n)\n"
                  "x = {\n    'a': \"value\",\n}\n"
                  "def f(): (\n    \"Doc.\" + suffix\n)\n"))
    (with-temp-buffer
      (python-mode)
      (insert text)
      (should-not (bragi--python-ranges (point-min) (point-max))))))

(ert-deftest bragi/a-string-that-is-not-the-first-thing-is-no-python-docstring ()
  (dolist (text '("x = \"value\"\n"
                  "def f():\n    x = 1\n    \"Not a docstring.\"\n"
                  "def f(x):\n    return \"Not a docstring.\"\n"
                  "print('a')\n\"\"\"Not a docstring: the module has code.\"\"\"\n"))
    (with-temp-buffer
      (python-mode)
      (insert text)
      (should-not (bragi--python-ranges (point-min) (point-max)))))
  ;; The first string is the docstring; the one under it is not.
  (with-temp-buffer
    (python-mode)
    (insert "def f():\n    \"Doc.\"\n    \"Not a docstring either.\"\n")
    (should (= 1 (length (bragi--python-ranges (point-min) (point-max)))))))

(ert-deftest bragi/a-python-docstring-loses-its-quotes-and-its-indentation ()
  (with-temp-buffer
    (python-mode)
    (insert (concat "def f():\n    r\"\"\"\n    One line.\n\n"
                    "    Second paragraph.\n    \"\"\"\n"))
    (let ((range (car (bragi--python-ranges (point-min) (point-max)))))
      (should (equal (bragi--python-text (car range) (cdr range))
                     "One line.\n\nSecond paragraph.")))))

(ert-deftest bragi/a-python-docstring-is-read-with-its-escapes ()
  (with-temp-buffer
    (python-mode)
    (insert (concat "def f():\n    \"\"\"Tab\\there \\u20ac \\xE9 \\101, "
                    "\\\\ a backslash.\"\"\"\n"))
    (let ((range (car (bragi--python-ranges (point-min) (point-max)))))
      (should (equal (bragi--python-text (car range) (cdr range))
                     "Tab\there € é A, \\ a backslash."))))
  ;; A raw string keeps the backslashes it is written with.
  (with-temp-buffer
    (python-mode)
    (insert "def f():\n    r\"\"\"Raw \\n stays.\"\"\"\n")
    (let ((range (car (bragi--python-ranges (point-min) (point-max)))))
      (should (equal (bragi--python-text (car range) (cdr range))
                     "Raw \\n stays.")))))

(ert-deftest bragi/rest-fields-become-python-sections ()
  (should (equal (bragi--normalize
                  (concat "Add two numbers.\n\n"
                          ":param a: the first addend\n"
                          ":param b: the second, which is\n"
                          "    written over two lines\n"
                          ":type b: int\n"
                          ":return: the sum\n"
                          ":rtype: int\n"
                          ":raises ValueError: if either is not a number")
                  'python)
                 (concat "Add two numbers.\n\n"
                         "### Parameters\n\n"
                         "- `a` — the first addend\n"
                         "- `b` (*int*) — the second, which is written over two lines\n\n"
                         "### Returns\n\n"
                         "- `int` — the sum\n\n"
                         "### Raises\n\n"
                         "- `ValueError` — if either is not a number"))))

(ert-deftest bragi/google-style-sections-become-python-sections ()
  (should (equal (bragi--normalize
                  (concat "Add two numbers.\n\n"
                          "Args:\n"
                          "    a (int): The first addend.\n"
                          "    b (int): The second addend,\n"
                          "        wrapped.\n\n"
                          "Returns:\n"
                          "    int: The sum.\n\n"
                          "Raises:\n"
                          "    ValueError: If either is not a number.\n")
                  'python)
                 (concat "Add two numbers.\n\n"
                         "### Parameters\n\n"
                         "- `a` (*int*) — The first addend.\n"
                         "- `b` (*int*) — The second addend, wrapped.\n\n"
                         "### Returns\n\n"
                         "- `int` — The sum.\n\n"
                         "### Raises\n\n"
                         "- `ValueError` — If either is not a number."))))

(ert-deftest bragi/numpy-style-sections-become-python-sections ()
  (should (equal (bragi--normalize
                  (concat "Add two numbers.\n\n"
                          "Parameters\n"
                          "----------\n"
                          "a : int\n"
                          "    The first addend.\n"
                          "b : int\n"
                          "    The second addend.\n\n"
                          "Returns\n"
                          "-------\n"
                          "int\n"
                          "    The sum.\n")
                  'python)
                 (concat "Add two numbers.\n\n"
                         "### Parameters\n\n"
                         "- `a` (*int*) — The first addend.\n"
                         "- `b` (*int*) — The second addend.\n\n"
                         "### Returns\n\n"
                         "- `int` — The sum."))))

(ert-deftest bragi/a-python-doctest-is-fenced ()
  "Markdown reads the `>' of a doctest as a quotation; it is code."
  (let ((markdown (bragi--normalize
                   (concat "Add.\n\nExample:\n    >>> add(1, 2)\n    3\n")
                   'python)))
    (should (string-match-p "^### Example$" markdown))
    (should (string-match-p "```pycon" markdown))
    (should (string-match-p ">>> add(1, 2)" markdown))
    ;; The fence is closed before the prose that follows it.
    (should (= 2 (bragi-test--occurrences "```" markdown)))))

(ert-deftest bragi/a-python-section-may-be-written-as-a-sentence ()
  "A Google-style `Returns:' that answers in a sentence is still a section."
  (should (equal (bragi--normalize "Summary.\n\nReturns:\n    The sum.\n" 'python)
                 "Summary.\n\n### Returns\n\nThe sum.")))

(ert-deftest bragi/a-rest-field-may-hold-a-literal ()
  (should (equal (bragi--normalize ":example: ``add(1, 2)``" 'python)
                 "### Example\n\n`add(1, 2)`")))

(ert-deftest bragi/python-rest-literals-become-code-blocks ()
  (let ((markdown (bragi--normalize
                   (concat "Set the value::\n\n"
                           "    x = 1\n\n"
                           "Then:\n\n"
                           ".. code-block:: python\n\n"
                           "    y = 2\n")
                   'python)))
    ;; `text::' is `text:' with the block under it, as reST reads it.
    (should (string-match-p "Set the value:" markdown))
    (should (string-match-p "```\n    x = 1\n```" markdown))
    (should (string-match-p "```python\n    y = 2\n```" markdown))
    (should-not (string-match-p "::" markdown))))

(ert-deftest bragi/python-rest-roles-and-references-are-read ()
  (should (equal (bragi--normalize "Use :class:`~foo.Bar` and :func:`add`." 'python)
                 "Use `Bar` and `add`."))
  (should (equal (bragi--normalize "See `the docs <https://example.org>`_." 'python)
                 "See [the docs](https://example.org)."))
  (should (equal (bragi--normalize "The ``x`` literal." 'python)
                 "The `x` literal."))
  (should (equal (bragi--normalize "See :pep:`8`." 'python)
                 "See [PEP 8](https://peps.python.org/pep-0008/).")))

(ert-deftest bragi/a-python-docstring-is-drawn-in-place ()
  (skip-unless (bragi-test--markdown-ready-p))
  (with-temp-buffer
    (python-mode)
    (insert (concat "def add(a, b):\n"
                    "    \"\"\"Add two numbers.\n\n"
                    "    :param a: the first addend\n"
                    "    :return: the sum\n"
                    "    \"\"\"\n"
                    "    return a + b\n"))
    (goto-char (point-max))
    (bragi-mode 1)
    (bragi--fontify (point-min) (point-max))
    (should (= 1 (bragi-test--overlays)))
    (let ((display (overlay-get (cl-find-if
                                 (lambda (overlay) (overlay-get overlay 'bragi))
                                 (overlays-in (point-min) (point-max)))
                                'display)))
      (should (string-match-p "Add two numbers" display))
      (should (string-match-p "Parameters" display))
      (should-not (string-match-p "\"\"\"" display))
      (should (eq (get-text-property (string-match "Add two numbers" display)
                                     'face display)
                  'bragi-prose))
      (should (eq (get-text-property (string-match "Parameters" display)
                                     'face display)
                  'bragi-heading)))))

(ert-deftest bragi/the-mode-follows-python-too ()
  (with-temp-buffer
    (python-mode)
    (should bragi-mode)))

(ert-deftest bragi/a-python-comment-is-prose ()
  (skip-unless (bragi-test--markdown-ready-p))
  (with-temp-buffer
    (python-mode)
    (insert (concat "#!/usr/bin/env python\n"
                    "# -*- coding: utf-8 -*-\n"
                    "# Set x, and see `foo`.\n"
                    "x = 1  # a trailing comment\n"))
    (goto-char (point-max))
    (bragi-mode 1)
    (bragi--fontify (point-min) (point-max))
    ;; The shebang and the coding cookie are directives, not prose.
    (should (= 1 (bragi-test--overlays)))
    (let ((display (overlay-get (cl-find-if
                                 (lambda (overlay) (overlay-get overlay 'bragi))
                                 (overlays-in (point-min) (point-max)))
                                'display)))
      (should (string-match-p "Set x, and see foo" display))
      (should-not (string-match-p "coding" display)))))

(ert-deftest bragi/a-python-comment-is-not-read-as-rest ()
  "A `#' comment may say `::' or `:param:' without meaning either."
  (should (equal (bragi--normalize "A path such as :func:`x`." 'comment)
                 "A path such as :func:`x`.")))

;;
;; ====== JavaScript and TypeScript ======
;;

(ert-deftest bragi/a-jsdoc-comment-is-found-and-a-string-is-not ()
  "A `/**' written in a string or a template literal begins no comment."
  (with-temp-buffer
    (js-mode)
    (insert (concat "const s = \"/** not doc */\";\n"
                    "const t = `/** neither ${x} */`;\n"
                    "/* plain */\n/** Doc. */\nfunction f() {}\n"))
    (let ((ranges (bragi--javascript-ranges (point-min) (point-max))))
      (should (= (length ranges) 1))
      (should (equal (buffer-substring-no-properties
                      (car (car ranges)) (cdr (car ranges)))
                     "/** Doc. */")))))

(ert-deftest bragi/a-jsdoc-comment-loses-its-gutter ()
  (with-temp-buffer
    (js-mode)
    (insert "/**\n * Adds two numbers.\n * @param {number} a the first\n */\n")
    (should (equal (bragi--jsdoc-text (point-min) (point-max))
                   "Adds two numbers.\n@param {number} a the first"))))

(ert-deftest bragi/jsdoc-tags-become-sections ()
  (let ((markdown (bragi--normalize
                   (concat "Adds two numbers.\n\n"
                           "@param {number} a - the first addend\n"
                           "@param {number} [b=2] the second addend\n"
                           "@returns {number} the sum\n"
                           "@throws {TypeError} when either is not a number\n")
                   'javascript)))
    (should (string-match-p "^### Parameters$" markdown))
    (should (string-match-p (regexp-quote "- `a` (*number*) — the first addend")
                            markdown))
    (should (string-match-p
             (regexp-quote "- `b = 2` (*number*) — the second addend")
             markdown))
    (should (string-match-p "^### Returns$" markdown))
    (should (string-match-p (regexp-quote "- `number` — the sum") markdown))
    (should (string-match-p "^### Throws$" markdown))
    (should-not (string-match-p "@param" markdown))))

(ert-deftest bragi/a-jsdoc-example-is-fenced ()
  (let ((markdown (bragi--normalize
                   (concat "Adds.\n\n"
                           "@example <caption>Adding</caption>\nadd(1, 2)\n")
                   'javascript)))
    (should (string-match-p "^### Examples$" markdown))
    (should (string-match-p "^```js$" markdown))
    (should (string-match-p "Adding" markdown))
    (should (string-match-p "add(1, 2)" markdown))
    ;; The fence is opened and closed, and nothing else is.
    (should (= 2 (bragi-test--occurrences "```" markdown))))
  ;; A tag written inside a fenced block of the prose is code, not a tag.
  (let ((markdown (bragi--normalize
                   "An example:\n\n```ts\n@decorator\nclass X {}\n```\n"
                   'javascript)))
    (should-not (string-match-p "^### " markdown))
    (should (string-match-p "@decorator" markdown))))

(ert-deftest bragi/jsdoc-inline-tags-are-the-code-they-name ()
  (should (equal (bragi--normalize "Use {@link Foo#bar|the bar}." 'javascript)
                 "Use `the bar`."))
  (should (equal (bragi--normalize "Use {@linkcode Baz}." 'javascript)
                 "Use `Baz`."))
  (should (equal (bragi--normalize "See {@tutorial getting-started}." 'javascript)
                 "See `getting-started`."))
  ;; `@see' is a section, and a link in it is still the code it names.
  (should (equal (bragi--normalize "@see {@link add}" 'javascript)
                 "### See also\n`add`"))
  (should (string-match-p "^### Todo$"
                          (bragi--normalize "@todo revisit the null case"
                                            'javascript))))

(ert-deftest bragi/a-jsdoc-modifier-is-not-prose ()
  "A `@private' or a `@static' is the signature's business, not the prose's."
  (let ((markdown (bragi--normalize
                   "Adds.\n\n@private\n@static\n@returns {number} the sum\n"
                   'javascript)))
    (should-not (string-match-p "Private\\|Static" markdown))
    (should (string-match-p "^### Returns$" markdown))))

(ert-deftest bragi/a-jsdoc-comment-is-drawn-in-place ()
  (skip-unless (bragi-test--markdown-ready-p))
  (with-temp-buffer
    (js-mode)
    (insert (concat "/**\n * Adds two numbers.\n"
                    " * @param {number} a the first\n */\n"
                    "function add(a, b) { return a + b; }\n"))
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
      (should (eq (get-text-property (string-match "Parameters" display)
                                     'face display)
                  'bragi-heading))
      (should (eq (car-safe (get-text-property (string-match "\\ba\\b" display)
                                               'face display))
                  'bragi-code)))))

(ert-deftest bragi/the-mode-follows-javascript-too ()
  (with-temp-buffer
    (js-mode)
    (should bragi-mode)))

(ert-deftest bragi/the-mode-follows-typescript-too ()
  (skip-unless (bragi-test--typescript-ready-p))
  (with-temp-buffer
    (typescript-ts-mode)
    (should (eq (bragi--language) 'javascript))
    (should bragi-mode)))

(ert-deftest bragi/a-typescript-doc-comment-is-read ()
  (skip-unless (bragi-test--typescript-ready-p))
  (with-temp-buffer
    (typescript-ts-mode)
    (insert (concat "/**\n * Adds two numbers.\n *\n"
                    " * @param a - the first\n * @returns the sum\n */\n"
                    "function add(a: number, b: number): number"
                    " { return a + b; }\n"))
    (let ((ranges (bragi--javascript-ranges (point-min) (point-max))))
      (should (= 1 (length ranges)))
      (should (equal (bragi--jsdoc-text (car (car ranges)) (cdr (car ranges)))
                     (concat "Adds two numbers.\n\n@param a - the first\n"
                             "@returns the sum"))))))

(ert-deftest bragi/a-javascript-comment-is-prose ()
  "A `//' comment is not JSDoc: only `/**' is, and `@param' in it is prose."
  (skip-unless (bragi-test--markdown-ready-p))
  (with-temp-buffer
    (js-mode)
    (insert (concat "// Set x, and see `foo`.\n"
                    "// @param {string} x - an ordinary word here\n"
                    "const x = 1;  // a trailing comment\n"))
    (goto-char (point-max))
    (bragi-mode 1)
    (bragi--fontify (point-min) (point-max))
    (should (= 1 (bragi-test--overlays)))
    (let ((display (overlay-get (cl-find-if
                                 (lambda (overlay) (overlay-get overlay 'bragi))
                                 (overlays-in (point-min) (point-max)))
                                'display)))
      (should (string-match-p "Set x, and see foo" display))
      (should-not (string-match-p "Parameters" display)))))

;;
;; ====== Elixir ======
;;

(ert-deftest bragi/an-elixir-docstring-is-the-string-its-attribute-is-written-with ()
  "A `@moduledoc' and a `@doc' are found, and their text is what they hold."
  (skip-unless (bragi-test--elixir-ready-p))
  (with-temp-buffer
    (elixir-ts-mode)
    (insert (concat "defmodule Greeter do\n"
                    "  @moduledoc \"\"\"\n  A verse at the door.\n  \"\"\"\n\n"
                    "  @doc \"\"\"\n  Say one verse to `name`.\n\n"
                    "      iex> greet(\"Bragi\")\n      \"Hail, Bragi!\"\n  \"\"\"\n"
                    "  def greet(name), do: name\nend\n"))
    (let ((ranges (bragi--elixir-ranges (point-min) (point-max))))
      (should (= 2 (length ranges)))
      (should (equal (bragi--elixir-text (car (nth 0 ranges)) (cdr (nth 0 ranges)))
                     "A verse at the door."))
      (let ((text (bragi--elixir-text (car (nth 1 ranges)) (cdr (nth 1 ranges)))))
        (should (string-match-p "\\`Say one verse to `name`\\." text))
        ;; The code under the paragraph keeps the indentation it was written
        ;; with: four spaces is a code block to Markdown, which is the whole
        ;; of what an Elixir docstring has to say about code.
        (should (string-match-p "^    iex> greet(\"Bragi\")$" text))
        (should (string-match-p "^    \"Hail, Bragi!\"$" text))))))

(ert-deftest bragi/a-doc-in-a-string-or-a-comment-is-not-a-docstring ()
  "An attribute is documentation where it is code, and only there."
  (skip-unless (bragi-test--elixir-ready-p))
  (with-temp-buffer
    (elixir-ts-mode)
    (insert (concat "# @doc \"\"\"\n# Not a docstring, a comment.\n# \"\"\"\n"
                    "x = \"@doc \\\"\\\"\\\"\"\n"
                    "@doc false\n"
                    "def secret, do: :ok\n"))
    (should-not (bragi--elixir-ranges (point-min) (point-max)))))

(ert-deftest bragi/an-elixir-doc-is-read-in-every-form-it-is-written-in ()
  "A one-line string, a parenthesised attribute and a sigil are docstrings too."
  (skip-unless (bragi-test--elixir-ready-p))
  (dolist (case '(("@doc \"One verse.\"\ndef f, do: :ok\n" "One verse.")
                  ("@doc(\"One verse.\")\ndef f, do: :ok\n" "One verse.")
                  ("@doc ~S\"\"\"\nOne verse.\n\"\"\"\ndef f, do: :ok\n" "One verse.")
                  ("@typedoc \"\"\"\nA type.\n\"\"\"\n@type t :: atom\n" "A type.")))
    (with-temp-buffer
      (elixir-ts-mode)
      (insert (car case))
      (let ((ranges (bragi--elixir-ranges (point-min) (point-max))))
        (should (= 1 (length ranges)))
        (should (equal (bragi--elixir-text (car (car ranges)) (cdr (car ranges)))
                       (cadr case)))))))

(ert-deftest bragi/a-doc-written-in-the-prose-is-not-an-attribute ()
  "The `@doc' a heredoc holds is the text of a string, in a comment or not."
  (skip-unless (bragi-test--elixir-ready-p))
  (with-temp-buffer
    (elixir-ts-mode)
    (insert (concat "@doc \"\"\"\nAn @doc written in the prose is not one.\n\"\"\"\n"
                    "def f, do: :ok\n"))
    (should (= 1 (length (bragi--elixir-ranges (point-min) (point-max)))))))

(ert-deftest bragi/an-elixir-docstring-is-markdown-as-exdoc-reads-it ()
  "An Elixir docstring is Markdown already, and is handed over as it is."
  (let ((markdown (bragi--normalize
                   (concat "Say hi.\n\n## Examples\n\n"
                           "    iex> hi()\n    :ok\n")
                   'elixir)))
    (should (equal markdown
                   (concat "Say hi.\n\n## Examples\n\n"
                           "    iex> hi()\n    :ok\n"))))
  ;; A Texinfo command in an Elixir docstring is the word it is, not markup.
  (should (equal (bragi--normalize "Pass @code{x}." 'elixir) "Pass @code{x}.")))

(ert-deftest bragi/an-elixir-docstring-is-drawn-in-place ()
  (skip-unless (and (bragi-test--elixir-ready-p)
                    (bragi-test--markdown-ready-p)))
  (with-temp-buffer
    (elixir-ts-mode)
    (insert (concat "defmodule Greeter do\n"
                    "  @doc \"\"\"\n  Say one verse.\n\n  ## Parameters\n\n"
                    "    * `name` - who the verse is for\n  \"\"\"\n"
                    "  def greet(name), do: name\nend\n"))
    (goto-char (point-max))
    (bragi-mode 1)
    (bragi--fontify (point-min) (point-max))
    (should (= 1 (bragi-test--overlays)))
    (let ((display (overlay-get (cl-find-if
                                 (lambda (overlay) (overlay-get overlay 'bragi))
                                 (overlays-in (point-min) (point-max)))
                                'display)))
      (should (string-match-p "Say one verse" display))
      (should (string-match-p "Parameters" display))
      (should-not (string-match-p "@doc" display))
      (should (eq (get-text-property (string-match "Parameters" display)
                                     'face display)
                  'bragi-heading))
      (should (eq (get-text-property (string-match "Say" display) 'face display)
                  'bragi-prose)))))

(ert-deftest bragi/the-mode-follows-elixir-too ()
  (skip-unless (bragi-test--elixir-ready-p))
  (with-temp-buffer
    (elixir-ts-mode)
    (should (eq (bragi--language) 'elixir))
    (should bragi-mode)))

(ert-deftest bragi/an-elixir-comment-is-prose ()
  "A `#' comment in an Elixir file is read with the reader of prose."
  (skip-unless (bragi-test--elixir-ready-p))
  (with-temp-buffer
    (elixir-ts-mode)
    (insert "# The skald at the door.\n#\n# One verse per guest.\n\ndef f, do: :ok\n")
    (should (equal (mapcar (lambda (range)
                             (bragi--comment-text (car range) (cdr range) 'elixir))
                           (bragi--comment-ranges (point-min) (point-max) 'elixir))
                   '("The skald at the door.\n\nOne verse per guest.")))))

;; ====== Common Lisp ======

(ert-deftest bragi/a-common-lisp-definition-carries-its-docstring ()
  "Every form of the standard that documents itself is read where it says."
  (with-temp-buffer
    (lisp-mode)
    (insert (concat "(defun greet (name)\n  \"Say one verse to NAME.\"\n  name)\n\n"
                    "(defvar *hall* \"Valhöll\"\n"
                    "  \"The hall the verses are said in.\")\n\n"
                    "(defstruct greeter\n  \"A skald at the door.\"\n  (name \"\"))\n\n"
                    "(define-modify-macro incf-hall (&optional delta) +\n"
                    "  \"Raise the hall by DELTA.\")\n"))
    (should (equal (mapcar (lambda (range)
                             (bragi--common-lisp-text (car range) (cdr range)))
                           (bragi--common-lisp-ranges (point-min) (point-max)))
                   '("Say one verse to NAME."
                     "The hall the verses are said in.)"
                     "A skald at the door."
                     "Raise the hall by DELTA.)")))))

(ert-deftest bragi/a-common-lisp-value-is-not-a-docstring ()
  "A string a form gives a value is a value, and a body is not a docstring."
  (with-temp-buffer
    (lisp-mode)
    (insert (concat "(defvar *x* \"a value\")\n\n"
                    "(defparameter *y* 1)\n\n"
                    "(defun f (x) (list x \"not a docstring\"))\n\n"
                    "(defstruct point x y)\n\n"
                    "(defsetf access-fn update-fn)\n"))
    (should-not (bragi--common-lisp-ranges (point-min) (point-max)))))

(ert-deftest bragi/a-common-lisp-option-is-a-docstring-too ()
  "A class, a condition and a package document themselves with an option."
  (with-temp-buffer
    (lisp-mode)
    (insert (concat "(defclass guest ()\n  ((name :initarg :name))\n"
                    "  (:documentation \"A guest the skald greets.\")\n  )\n\n"
                    "(defpackage :greeter\n"
                    "  (:documentation \"The skald's own package.\")\n  )\n"))
    (should (equal (mapcar (lambda (range)
                             (bragi--common-lisp-text (car range) (cdr range)))
                           (bragi--common-lisp-ranges (point-min) (point-max)))
                   '("A guest the skald greets." "The skald's own package.")))))

(ert-deftest bragi/a-common-lisp-comment-is-prose ()
  "A `;' run is prose, `;;;' is the heading it writes, and `#| |#' a block."
  (with-temp-buffer
    (lisp-mode)
    (insert (concat ";;; The verse\n;;\n;; One verse per guest.\n\n"
                    "#| A block, which is prose too. |#\n\ndefun f ()\n  nil)\n"))
    (should (equal (mapcar (lambda (range)
                             (bragi--comment-text (car range) (cdr range)
                                                  'common-lisp))
                           (bragi--comment-ranges (point-min) (point-max)
                                                  'common-lisp))
                   '("### The verse\n\nOne verse per guest."
                     "A block, which is prose too.")))))

(ert-deftest bragi/the-mode-follows-common-lisp ()
  (with-temp-buffer
    (lisp-mode)
    (should (eq (bragi--language) 'common-lisp))
    (should bragi-mode)))

(ert-deftest bragi/a-common-lisp-docstring-is-drawn-in-place ()
  (skip-unless (bragi-test--markdown-ready-p))
  (with-temp-buffer
    (lisp-mode)
    (insert "(defun greet (name)\n  \"Say one verse.\"\n  name)\n")
    (goto-char (point-max))
    (bragi-mode 1)
    (bragi--fontify (point-min) (point-max))
    (should (= 1 (bragi-test--overlays)))
    (let ((display (overlay-get (cl-find-if
                                 (lambda (overlay) (overlay-get overlay 'bragi))
                                 (overlays-in (point-min) (point-max)))
                                'display)))
      (should (string-match-p "Say one verse" display))
      (should-not (string-match-p "\"" display)))))

;; ====== Haskell ======

(ert-deftest bragi/a-haddock-comment-is-found ()
  "The two line markers and the two block ones are read where Haddock puts them."
  (with-temp-buffer
    (haskell-mode)
    (insert (concat "-- | Say one verse.\n--\n-- More of it.\n\ngreet = 1\n\n"
                    "seed = 2\n-- ^ The seed, documented below it.\n\n"
                    "{-| A block. -}\nhall = 3\n"))
    (should (equal (mapcar (lambda (range)
                             (bragi--haskell-text (car range) (cdr range)))
                           (bragi--haskell-ranges (point-min) (point-max)))
                   '("Say one verse.\n\nMore of it."
                     "The seed, documented below it."
                     "A block.")))))

(ert-deftest bragi/a-haddock-run-stops-at-another-marker ()
  "A `-- |' line begins a docstring of its own rather than continuing one."
  (with-temp-buffer
    (haskell-mode)
    (insert "-- | First.\n--\n-- more.\n-- | Second.\n")
    (should (equal (mapcar (lambda (range)
                             (bragi--haskell-text (car range) (cdr range)))
                           (bragi--haskell-ranges (point-min) (point-max)))
                   '("First.\n\nmore." "Second.")))))

(ert-deftest bragi/haddock-markup-is-read-as-markdown ()
  "`@code@' and `'identifier'' are code, and an example is fenced as Haskell."
  (should (equal (bragi--haskell-to-markdown "The 'greet' key, @C-c g@.")
                 "The `greet` key, `C-c g`."))
  (should (equal (bragi--haskell-to-markdown "A \"string\" literal.")
                 "A `\"string\"` literal."))
  ;; An apostrophe in a word is not the start of a quoted identifier.
  (should (equal (bragi--haskell-to-markdown "The hall's key is 'greet'.")
                 "The hall's key is `greet`."))
  (let ((markdown (bragi--haskell-to-markdown ">>> greet \"Bragi\"\n\"Hail!\"\n")))
    (should (string-match-p "^```haskell$" markdown))
    (should (string-match-p "greet \"Bragi\"" markdown))
    (should (= 2 (bragi-test--occurrences "```" markdown))))
  (let ((markdown (bragi--haskell-to-markdown "> f x = x\n> g = f\n")))
    (should (string-match-p "^```haskell$" markdown))
    (should (string-match-p "g = f" markdown))
    (should (= 2 (bragi-test--occurrences "```" markdown)))))

(ert-deftest bragi/a-haskell-comment-is-prose ()
  "A `--' comment that documents nothing, and a `{- -}' block, are prose."
  (with-temp-buffer
    (haskell-mode)
    (insert (concat "-- A note about the module.\n"
                    "{- A block, which nests {- like this -} and ends. -}\n\n"
                    "f = 1\n"))
    (should (equal (mapcar (lambda (range)
                             (bragi--comment-text (car range) (cdr range) 'haskell))
                           (bragi--comment-ranges (point-min) (point-max) 'haskell))
                   '("A note about the module."
                     "A block, which nests {- like this -} and ends.")))))

(ert-deftest bragi/a-haskell-pragma-is-a-directive-not-a-comment ()
  "The `{-# ... #-}' a compiler reads is left as source."
  (with-temp-buffer
    (haskell-mode)
    (insert (concat "{-# LANGUAGE LambdaCase #-}\n\n"
                    "-- A note about the module.\n\nf = 1\n"))
    (let ((ranges (bragi--comment-ranges (point-min) (point-max) 'haskell)))
      (should (= 1 (length ranges)))
      (should (equal (bragi--comment-text (car (car ranges))
                                          (cdr (car ranges)) 'haskell)
                     "A note about the module."))))
  (with-temp-buffer
    (haskell-mode)
    (insert "{-# LANGUAGE LambdaCase #-}\n\nf = 1\n")
    (goto-char (point-max))
    (bragi-mode 1)
    (bragi--fontify (point-min) (point-max))
    (should (= 0 (bragi-test--overlays)))))

(ert-deftest bragi/the-mode-follows-haskell ()
  (with-temp-buffer
    (haskell-mode)
    (should (eq (bragi--language) 'haskell))
    (should bragi-mode)))

(ert-deftest bragi/a-haddock-comment-is-drawn-in-place ()
  (skip-unless (bragi-test--markdown-ready-p))
  (with-temp-buffer
    (haskell-mode)
    (insert (concat "-- | Say one verse.\n--\n-- The 'greet' one.\n"
                    "greet :: Text\ngreet = \"Hail\"\n"))
    (goto-char (point-max))
    (bragi-mode 1)
    (bragi--fontify (point-min) (point-max))
    (should (= 1 (bragi-test--overlays)))
    (let ((display (overlay-get (cl-find-if
                                 (lambda (overlay) (overlay-get overlay 'bragi))
                                 (overlays-in (point-min) (point-max)))
                                'display)))
      (should (string-match-p "Say one verse" display))
      (should-not (string-match-p "^-\\{2\\}" display))
      (should (eq (get-text-property (string-match "Say" display) 'face display)
                  'bragi-prose)))))

;; ====== The languages that write comments and nothing else ======
;;
;; A YAML, Nix, shell, Dockerfile or configuration file has no docstring to
;; read: its comments are all it says, so they are read as the prose they
;; are, with the reader a Python or Emacs Lisp comment gets.
;; `bragi-languages' does not name them -- there is no docstring to leave as
;; source -- and `bragi-comment-languages' does.

(ert-deftest bragi/a-hash-language-writes-comments-and-no-docstring ()
  "`shell', `yaml' and `conf' are read by their comments, and not as docstrings."
  (should (memq 'shell bragi-comment-languages))
  (should (memq 'yaml bragi-comment-languages))
  (should (memq 'nix bragi-comment-languages))
  (should (memq 'dockerfile bragi-comment-languages))
  (should (memq 'conf bragi-comment-languages))
  (dolist (language '(shell yaml nix dockerfile conf))
    (should-not (memq language bragi-languages)))
  (with-temp-buffer
    (sh-mode)
    (should (eq (bragi--language) 'shell))))

(ert-deftest bragi/a-shell-comment-is-prose ()
  "The `#' run of a shell script is read as the paragraph it is."
  (with-temp-buffer
    (sh-mode)
    (insert (concat "# Stops at the first error.\n#\n"
                    "# Usage: `frob --all`\necho hi\n"))
    (let ((ranges (bragi--comment-ranges (point-min) (point-max))))
      (should (= 1 (length ranges)))
      (should (equal (bragi--comment-text (car (car ranges)) (cdr (car ranges)))
                     "Stops at the first error.\n\nUsage: `frob --all`")))))

(ert-deftest bragi/a-bash-comment-is-read-in-bash-ts-mode ()
  "The tree-sitter Bash mode reads the same comment the classic one does."
  (skip-unless (bragi-test--grammar-ready-p 'bash-ts-mode 'bash))
  (with-temp-buffer
    (insert "# A note.\n#\n# - one\nset -e\n")
    (bash-ts-mode)
    (should (eq (bragi--language) 'shell))
    (let ((ranges (bragi--comment-ranges (point-min) (point-max))))
      (should (= 1 (length ranges)))
      (should (equal (bragi--comment-text (car (car ranges)) (cdr (car ranges)))
                     "A note.\n\n- one")))))

(ert-deftest bragi/a-shebang-is-a-directive-in-a-shell-script ()
  "The `#!/usr/bin/env bash' a script begins with says how to run it."
  (with-temp-buffer
    (sh-mode)
    (insert (concat "#!/usr/bin/env bash\n# -*- mode: sh -*-\n"
                    "# A note.\necho hi\n"))
    (let ((ranges (bragi--comment-ranges (point-min) (point-max))))
      (should (= 1 (length ranges)))
      (should (equal (bragi--comment-text (car (car ranges)) (cdr (car ranges)))
                     "A note.")))))

(ert-deftest bragi/a-heredoc-is-not-a-comment ()
  "A `#' at the start of a heredoc's line is the text of the heredoc."
  (with-temp-buffer
    (sh-mode)
    (insert "cat <<EOF\n# not a comment\nEOF\n# a comment\n")
    (let ((ranges (bragi--comment-ranges (point-min) (point-max))))
      (should (= 1 (length ranges)))
      (should (equal (bragi--comment-text (car (car ranges)) (cdr (car ranges)))
                     "a comment")))))

(ert-deftest bragi/a-nix-comment-is-read-line-and-block ()
  "Nix has both a `#' comment and a `/* */' one."
  (skip-unless (bragi-test--grammar-ready-p 'nix-ts-mode 'nix))
  (with-temp-buffer
    (insert (concat "# Builds it.\n#\n# - cheaply\n{ pkgs }:\n\n"
                    "/* A block comment.\n * With `code` in it.\n */\n1\n"))
    (nix-ts-mode)
    (should (eq (bragi--language) 'nix))
    (let ((ranges (bragi--comment-ranges (point-min) (point-max))))
      (should (= 2 (length ranges)))
      (should (equal (bragi--comment-text (car (car ranges)) (cdr (car ranges)))
                     "Builds it.\n\n- cheaply"))
      (should (equal (bragi--comment-text (car (nth 1 ranges)) (cdr (nth 1 ranges)))
                     "A block comment.\nWith `code` in it.")))))

(ert-deftest bragi/a-yaml-comment-is-read-and-a-block-scalar-is-not ()
  "A `#' a literal block holds is the text of the block, not a comment."
  (skip-unless (bragi-test--grammar-ready-p 'yaml-ts-mode 'yaml))
  (with-temp-buffer
    (insert (concat "# A service.\n#\n# - one\nkey: value\n\n"
                    "note: |\n  # a line of the block scalar\n"))
    (yaml-ts-mode)
    (should (eq (bragi--language) 'yaml))
    (let ((ranges (bragi--comment-ranges (point-min) (point-max))))
      (should (= 1 (length ranges)))
      (should (equal (bragi--comment-text (car (car ranges)) (cdr (car ranges)))
                     "A service.\n\n- one")))))

(ert-deftest bragi/a-dockerfile-comment-is-read ()
  (skip-unless (bragi-test--grammar-ready-p 'dockerfile-ts-mode 'dockerfile))
  (with-temp-buffer
    (insert "# Builds the thing.\n#\n# - Debian\nFROM debian:stable\n")
    (dockerfile-ts-mode)
    (should (eq (bragi--language) 'dockerfile))
    (let ((ranges (bragi--comment-ranges (point-min) (point-max))))
      (should (= 1 (length ranges)))
      (should (equal (bragi--comment-text (car (car ranges)) (cdr (car ranges)))
                     "Builds the thing.\n\n- Debian")))))

(ert-deftest bragi/a-dockerfile-parser-directive-is-not-a-comment ()
  "The `# syntax=' a builder reads before the file is a directive."
  (skip-unless (bragi-test--grammar-ready-p 'dockerfile-ts-mode 'dockerfile))
  (with-temp-buffer
    (insert (concat "# syntax=docker/dockerfile:1.7\n"
                    "# Builds the thing.\nFROM debian:stable\n"))
    (dockerfile-ts-mode)
    (let ((ranges (bragi--comment-ranges (point-min) (point-max))))
      (should (= 1 (length ranges)))
      (should (equal (bragi--comment-text (car (car ranges)) (cdr (car ranges)))
                     "Builds the thing.")))))

(ert-deftest bragi/a-configuration-file-writes-the-mark-its-mode-gives-it ()
  "A conf file writes `#', `;', `!' or `*%', and the mark is its own."
  (dolist (case '((conf-unix-mode "# A setting.\n#\n# - one\nkey=value\n"
                                  "A setting.\n\n- one")
                  (conf-windows-mode "; A setting.\n; - one\nkey=value\n"
                                     "A setting.\n- one")
                  (conf-xdefaults-mode "! A resource.\n! - one\nkey: value\n"
                                       "A resource.\n- one")
                  (conf-ppd-mode "*% A printer.\n*% - one\n*PageSize: A4\n"
                                 "A printer.\n- one")))
    (with-temp-buffer
      (funcall (nth 0 case))
      (insert (nth 1 case))
      (should (eq (bragi--language) 'conf))
      (let ((ranges (bragi--comment-ranges (point-min) (point-max))))
        (should (= 1 (length ranges)))
        (should (equal (bragi--comment-text (car (car ranges)) (cdr (car ranges))
                                            'conf)
                       (nth 2 case)))))))

(ert-deftest bragi/a-rule-of-comment-marks-is-not-an-empty-heading ()
  "A Makefile's `###' is a divider, and not a heading of no words."
  (with-temp-buffer
    (makefile-gmake-mode)
    (insert "###\n## A target.\n##\nall:\n\ttrue\n")
    (let ((ranges (bragi--comment-ranges (point-min) (point-max))))
      (should (= 1 (length ranges)))
      (let ((text (bragi--comment-text (car (car ranges)) (cdr (car ranges))
                                       'conf)))
        (should (string-match-p "A target" text))
        (should-not (string-match-p "^#+[ \t]*$" text))))))

(ert-deftest bragi/a-configuration-comment-may-be-a-block ()
  "CSS writes `/* */', SCSS and SQL write a line and a block, Lua a `--[['."
  (with-temp-buffer
    (css-mode)
    (insert "/* A rule.\n *\n * - one\n */\na { color: red; }\n")
    (should (eq (bragi--language) 'conf))
    (let ((ranges (bragi--comment-ranges (point-min) (point-max))))
      (should (= 1 (length ranges)))
      (should (equal (bragi--comment-text (car (car ranges)) (cdr (car ranges))
                                          'conf)
                     "A rule.\n\n- one"))))
  (require 'css-mode nil t)
  (when (fboundp 'scss-mode)
    (with-temp-buffer
      (scss-mode)
      (insert "// A line.\n/* A block. */\na { color: red; }\n")
      (should (equal (mapcar (lambda (range)
                               (bragi--comment-text (car range) (cdr range) 'conf))
                             (bragi--comment-ranges (point-min) (point-max)))
                     '("A line." "A block.")))))
  (when (bragi-test--grammar-ready-p 'lua-ts-mode 'lua)
    (with-temp-buffer
      (lua-ts-mode)
      (insert "--[[ A block.\n continues. ]]\n")
      (let ((ranges (bragi--comment-ranges (point-min) (point-max))))
        (should (= 1 (length ranges)))
        (should (equal (bragi--comment-text (car (car ranges)) (cdr (car ranges))
                                            'conf)
                       "A block.\ncontinues.")))))
  (with-temp-buffer
    (sql-mode)
    (insert "-- A line.\n/* A block.\n * one\n */\n")
    (should (equal (mapcar (lambda (range)
                             (bragi--comment-text (car range) (cdr range) 'conf))
                           (bragi--comment-ranges (point-min) (point-max)))
                   '("A line." "A block.\none")))))

(ert-deftest bragi/a-yaml-block-scalar-is-not-a-comment-in-yaml-mode ()
  "The `#' a block scalar holds is its text, and `yaml-mode' is asked."
  (require 'yaml-mode nil t)
  (skip-unless (fboundp 'yaml-mode))
  (with-temp-buffer
    (insert (concat "# A service.\nkey: value\n"
                    "note: |\n  # a line of the block scalar\n"))
    (yaml-mode)
    (let ((ranges (bragi--comment-ranges (point-min) (point-max))))
      (should (= 1 (length ranges)))
      (should (equal (bragi--comment-text (car (car ranges)) (cdr (car ranges)))
                     "A service.")))))

(ert-deftest bragi/a-shell-comment-is-drawn-in-place ()
  (skip-unless (bragi-test--markdown-ready-p))
  (with-temp-buffer
    (sh-mode)
    (insert "#!/bin/sh\n# Stops at the first error.\n#\n# Usage: `frob`\nset -e\n")
    (goto-char (point-max))
    (bragi-mode 1)
    (bragi--fontify (point-min) (point-max))
    (should (= 1 (bragi-test--overlays)))
    (let ((display (overlay-get (cl-find-if
                                 (lambda (overlay) (overlay-get overlay 'bragi))
                                 (overlays-in (point-min) (point-max)))
                                'display)))
      (should (string-match-p "Stops at the first error" display))
      (should (string-match-p "Usage: frob" display))
      (should-not (string-match-p "#" display))
      (should (eq (get-text-property (string-match "Stops" display) 'face display)
                  'bragi-prose))
      (should (eq (car-safe (get-text-property (string-match "\\bfrob\\b" display)
                                               'face display))
                  'bragi-code)))))

(ert-deftest bragi/a-yaml-comment-is-drawn-in-place ()
  (skip-unless (bragi-test--markdown-ready-p))
  (skip-unless (bragi-test--grammar-ready-p 'yaml-ts-mode 'yaml))
  (with-temp-buffer
    (insert "# A service.\n#\n# - one\nkey: value\n")
    (yaml-ts-mode)
    (goto-char (point-max))
    (bragi-mode 1)
    (bragi--fontify (point-min) (point-max))
    (should (= 1 (bragi-test--overlays)))
    (let ((display (overlay-get (cl-find-if
                                 (lambda (overlay) (overlay-get overlay 'bragi))
                                 (overlays-in (point-min) (point-max)))
                                'display)))
      (should (string-match-p "A service" display))
      (should (string-match-p "one" display))
      (should-not (string-match-p "#" display))
      (should (eq (get-text-property (string-match "A service" display) 'face display)
                  'bragi-prose)))))

(ert-deftest bragi/the-mode-follows-the-comment-only-languages ()
  (with-temp-buffer
    (sh-mode)
    (should bragi-mode))
  (skip-unless (bragi-test--grammar-ready-p 'yaml-ts-mode 'yaml))
  (with-temp-buffer
    (yaml-ts-mode)
    (should bragi-mode))
  ;; The configuration files write comments and no docstring, and their
  ;; modes are read where they are opened.
  (dolist (mode '(conf-unix-mode conf-windows-mode conf-xdefaults-mode
                                 conf-ppd-mode conf-toml-mode
                                 makefile-gmake-mode css-mode sql-mode))
    (with-temp-buffer
      (funcall mode)
      (should (eq (bragi--language) 'conf))
      (should bragi-mode))))

;;
;; ====== What a reader can change ======

(ert-deftest bragi/the-modes-it-turns-on-are-a-customization ()
  "`bragi-mode-hooks' is a list a reader edits, and the hooks follow it."
  (should (custom-variable-p 'bragi-mode-hooks))
  (should (memq 'python-mode-hook bragi-mode-hooks))
  (let ((saved bragi-mode-hooks))
    (unwind-protect
      (progn
        (customize-set-variable 'bragi-mode-hooks '(c-mode-hook))
        (should (memq #'bragi--enable c-mode-hook))
        (should-not (memq #'bragi--enable python-mode-hook)))
      (customize-set-variable 'bragi-mode-hooks saved))
    ;; The list that was saved is the one that is installed again.
    (should (memq #'bragi--enable python-mode-hook))
    (should-not (memq #'bragi--enable c-mode-hook))))

(ert-deftest bragi/what-a-reader-can-change-is-in-three-groups ()
  "The customizations and the faces are where `M-x customize-group' finds them."
  (dolist (group '(bragi-reading bragi-modes bragi-faces))
    (should (get group 'custom-group)))
  (dolist (variable '(bragi-languages bragi-comment-languages bragi-comments
                                      bragi-max-size bragi-cache-size))
    (should (assq variable (get 'bragi-reading 'custom-group))))
  (should (assq 'bragi-mode-hooks (get 'bragi-modes 'custom-group)))
  (dolist (face '(bragi-prose bragi-code bragi-heading bragi-strong
                              bragi-emphasis bragi-link))
    (should (assq face (get 'bragi-faces 'custom-group)))))

;;
;; ====== The cost of reading a file ======
;;
;; A docstring reader runs on every fontification pass, over text it did not
;; write, so what it costs matters as much as what it says.  These are
;; regression tests for the shapes of text that made it cost too much: a
;; string inside a literal that spans a thousand lines, a line that holds a
;; thousand strings, a docstring that names a thousand fields, and a line
;; indented by a paragraph.
;;
;; The count-based test pins the shape of the work -- a scan that reads the
;; lines above every string of a literal is quadratic, whatever the machine
;; it runs on -- and the timed ones are given a bound far above what the
;; work takes, so that they fail on a change of complexity rather than on a
;; loaded machine.

(defun bragi-test--seconds (thunk)
  "Return how long THUNK took, in seconds."
  (let ((start (float-time)))
    (funcall thunk)
    (- (float-time) start)))

(ert-deftest bragi/a-string-in-a-literal-is-not-a-docstring-and-costs-nothing ()
  "The line above a string decides, and it is read without being copied.

A literal written one string per line is the shape that used to make the
reader walk back to the opening bracket for every string in it."
  (with-temp-buffer
    (python-mode)
    (insert "DATA = [\n")
    (dotimes (i 2000)
      (insert (format "    \"s%d\",\n" i)))
    (insert "]\n")
    (let ((copies 0))
      (cl-letf (((symbol-function 'bragi--python-line-text)
                 (lambda ()
                   (setq copies (1+ copies))
                   (buffer-substring-no-properties
                    (line-beginning-position) (line-end-position))))
                ((symbol-function 'bragi--python-line-ends-in-colon-p)
                 (lambda ()
                   (save-excursion
                     (end-of-line)
                     (skip-chars-backward " \t")
                     (eql (char-before) ?:)))))
        (should-not (bragi--python-ranges (point-min) (point-max)))
        ;; No line is copied at all: a line that does not end in a colon
        ;; opens nothing, so there is nothing to read above the literal.
        (should (< copies 10))))))

(ert-deftest bragi/a-docstring-of-a-thousand-fields-is-read-in-one-pass-per-line ()
  (let ((text (mapconcat #'identity
                         (let ((i 0) (out '()))
                           (dotimes (_ 1000)
                             (push (format ":param p%d: value" (cl-incf i)) out))
                           (nreverse out))
                         "\n")))
    (should (< (bragi-test--seconds (lambda () (bragi--normalize text 'python)))
               3.0))
    ;; Every field still becomes a bullet, in the order it was written.
    (let ((markdown (bragi--normalize text 'python)))
      (should (string-match-p "- `p1` — value" markdown))
      (should (string-match-p "- `p1000` — value" markdown))
      (should (= 1 (bragi-test--occurrences "^### Parameters$" markdown))))))

(ert-deftest bragi/a-docstring-indented-by-a-paragraph-is-read-quickly ()
  "`[ \t]*' followed by a literal retries the run of blanks; it is avoided."
  (let ((text (let ((i 0) (out '()))
                (dotimes (_ 300)
                  (push (concat (make-string (cl-incf i) ?\s) "a line") out))
                (mapconcat #'identity (nreverse out) "\n"))))
    (should (< (bragi-test--seconds (lambda () (bragi--normalize text 'python)))
               1.0))))

(ert-deftest bragi/a-docstring-of-a-thousand-doctests-is-fenced-in-one-pass ()
  (let ((text (concat "Add.\n\nThe session:\n\n"
                      (mapconcat #'identity (make-list 500 ">>> f(1)\n2") "\n"))))
    (should (< (bragi-test--seconds (lambda () (bragi--normalize text 'python)))
               1.0))))

;;
;; ====== What a pass over a buffer leaves behind ======
;;

(defun bragi-test--bragi-overlays ()
  "Return the docstring overlays of this buffer, in buffer order."
  (sort (cl-remove-if-not (lambda (overlay) (overlay-get overlay 'bragi))
                          (overlays-in (point-min) (point-max)))
        (lambda (a b) (< (overlay-start a) (overlay-start b)))))

(ert-deftest bragi/a-docstring-keeps-its-overlay-when-nothing-changed ()
  "A pass that draws what the last one drew is not a rebuild of the buffer."
  (skip-unless (bragi-test--markdown-ready-p))
  (with-temp-buffer
    (python-mode)
    (insert (concat "def f():\n    \"\"\"Doc one.\"\"\"\n    return 1\n\n"
                    "def g():\n    \"\"\"Doc two.\"\"\"\n    return 2\n"))
    (goto-char (point-max))
    (bragi-mode 1)
    (bragi--fontify (point-min) (point-max))
    (let ((before (bragi-test--bragi-overlays)))
      (should (= 2 (length before)))
      (bragi--fontify (point-min) (point-max))
      (let ((after (bragi-test--bragi-overlays)))
        (should (= 2 (length after)))
        (should (eq (nth 0 before) (nth 0 after)))
        (should (eq (nth 1 before) (nth 1 after)))))))

(ert-deftest bragi/an-edited-docstring-is-drawn-again ()
  (skip-unless (bragi-test--markdown-ready-p))
  (with-temp-buffer
    (python-mode)
    (insert "def f():\n    \"\"\"Doc one.\"\"\"\n    return 1\n")
    (goto-char (point-max))
    (bragi-mode 1)
    (bragi--fontify (point-min) (point-max))
    (let ((overlay (car (bragi-test--bragi-overlays))))
      (should (string-match-p "Doc one"
                              (substring-no-properties (overlay-get overlay 'display))))
      (goto-char (point-min))
      (search-forward "Doc one")
      (replace-match "Doc two")
      (goto-char (point-max))
      (bragi--fontify (point-min) (point-max))
      (let ((after (car (bragi-test--bragi-overlays))))
        (should after)
        (should (string-match-p
                 "Doc two"
                 (substring-no-properties (overlay-get after 'display))))))))

(ert-deftest bragi/a-docstring-that-is-no-longer-one-loses-its-rendering ()
  (skip-unless (bragi-test--markdown-ready-p))
  (with-temp-buffer
    (python-mode)
    (insert "def f():\n    \"\"\"Doc.\"\"\"\n    return 1\n")
    (goto-char (point-max))
    (bragi-mode 1)
    (bragi--fontify (point-min) (point-max))
    (should (= 1 (bragi-test--overlays)))
    ;; Code in front of the string: the docstring is a value now.
    (goto-char (point-min))
    (search-forward "\"\"\"Doc.\"\"\"")
    (goto-char (match-beginning 0))
    (insert "x = 1\n")
    (goto-char (point-max))
    (bragi--fontify (point-min) (point-max))
    (should (= 0 (bragi-test--overlays)))))

(ert-deftest bragi/a-reader-that-fails-leaves-the-source-alone ()
  "A failure in one reader must not lose the fontification of the buffer."
  (skip-unless (bragi-test--markdown-ready-p))
  (with-temp-buffer
    (python-mode)
    (insert "def f():\n    \"\"\"Doc.\"\"\"\n    return 1\n")
    (goto-char (point-max))
    (bragi-mode 1)
    (cl-letf (((symbol-function 'bragi--python-text)
               (lambda (_beg _end) (error "The reader broke"))))
      (should (null (bragi--fontify (point-min) (point-max))))
      (should (= 0 (bragi-test--overlays))))
    ;; And the pass after it draws what it can, with the reader back.
    (bragi--fontify (point-min) (point-max))
    (should (= 1 (bragi-test--overlays)))))

(ert-deftest bragi/a-failure-is-reported-once-and-a-new-one-is-reported ()
  "A buffer that failed once is not a buffer whose later failures are silent."
  (skip-unless (bragi-test--markdown-ready-p))
  (with-temp-buffer
    (python-mode)
    (insert "def f():\n    \"\"\"Doc.\"\"\"\n    return 1\n")
    (goto-char (point-max))
    (bragi-mode 1)
    (let ((said '())
          (failure "the first"))
      (cl-letf (((symbol-function 'message)
                 (lambda (format-string &rest args)
                   (push (apply #'format format-string args) said)))
                ((symbol-function 'bragi--python-text)
                 (lambda (_beg _end) (error "%s" failure))))
        (bragi--fontify (point-min) (point-max))
        (bragi--fontify (point-min) (point-max))
        ;; The same failure on the same text is one line, not a line a pass.
        (should (equal (reverse said) '("bragi: the first")))
        ;; A failure that says something else is a failure of its own.
        (setq failure "the second")
        (bragi--fontify (point-min) (point-max))
        (should (equal (reverse said) '("bragi: the first" "bragi: the second"))))
      ;; Turning the mode off forgets what was reported, so a buffer turned
      ;; on again says what it fails at.
      (bragi-mode -1)
      (should-not bragi--reported))))

(ert-deftest bragi/the-cache-forgets-the-oldest-entry-and-keeps-the-rest ()
  (let ((bragi-cache-size 8)
        (bragi--cache (make-hash-table :test #'equal))
        (bragi--cache-order nil))
    (dotimes (i 20)
      (bragi--cache-put (list 'python (format "doc %d" i)) "rendered"))
    (should (<= (hash-table-count bragi--cache) 8))
    (should (gethash (list 'python "doc 19") bragi--cache))
    (should-not (gethash (list 'python "doc 0") bragi--cache))))

(ert-deftest bragi/the-order-of-the-cache-describes-the-cache ()
  "The queue of keys is the table it describes, however it is filled.

A key that is put twice is one entry, and a cache whose table was emptied
under its order becomes a cache again rather than a table that is cleared on
every entry."
  (let ((bragi-cache-size 8)
        (bragi--cache (make-hash-table :test #'equal))
        (bragi--cache-order nil))
    (dotimes (i 40)
      (bragi--cache-put (list 'python (format "doc %d" i)) "rendered"))
    (should (= (hash-table-count bragi--cache) (length bragi--cache-order)))
    (bragi--cache-put (list 'python "doc 39") "rendered")
    (should (= 1 (cl-count (list 'python "doc 39") bragi--cache-order
                           :test #'equal)))
    (should (= (hash-table-count bragi--cache) (length bragi--cache-order)))
    ;; A caller -- or a test -- that empties the table leaves the order
    ;; describing entries that are gone; the cache is a cache again.
    (clrhash bragi--cache)
    (dotimes (i 20)
      (bragi--cache-put (list 'python (format "more %d" i)) "rendered"))
    (should (= (hash-table-count bragi--cache) (length bragi--cache-order)))
    (should (gethash (list 'python "more 19") bragi--cache))
    (should-not (gethash (list 'python "more 0") bragi--cache))))

(ert-deftest bragi/a-key-remembers-the-option-it-was-made-with ()
  "The slant the prose is drawn with is part of what a rendering is of."
  (skip-unless (bragi-test--markdown-ready-p))
  (clrhash bragi--cache)
  (setq bragi--cache-order nil)
  (let ((sloped (bragi--display "Adds one." 'python))
        (upright (let ((bragi-prose-italic nil))
                   (bragi--display "Adds one." 'python))))
    (should (and sloped upright))
    (should-not (eq sloped upright))
    (should (= 2 (hash-table-count bragi--cache)))))

(ert-deftest bragi/a-cache-of-no-size-is-no-cache ()
  (let ((bragi-cache-size 0)
        (bragi--cache (make-hash-table :test #'equal))
        (bragi--cache-order nil))
    (dotimes (i 5)
      (bragi--cache-put (list 'python (format "doc %d" i)) "rendered"))
    (should (= 0 (hash-table-count bragi--cache)))))

;;
;; ====== Against real files ======
;;

(defun bragi-test--corpus (regexp directory limit)
  "Return up to LIMIT files under DIRECTORY whose name matches REGEXP."
  (when (and directory (file-directory-p directory))
    (seq-take (directory-files-recursively directory regexp nil t) limit)))

(defun bragi-test--python-standard-library ()
  "Return the Python standard library on this machine, or nil.

The version in the path is the interpreter's, so it is asked rather than
guessed: a machine whose Python is not 3.13 has its files read all the
same, and one without Python skips the corpus rather than failing for a
reason that is not this package's."
  (let ((python (executable-find "python3")))
    (when python
      (let ((path (string-trim
                   (with-temp-buffer
                     (when (zerop (call-process
                                   python nil t nil "-c"
                                   "import sysconfig; print(sysconfig.get_path('stdlib'))"))
                       (buffer-string))))))
        (and (file-directory-p path) path)))))

(defvar bragi-test--python-library (bragi-test--python-standard-library)
  "The Python standard library of the machine, or nil when it has none.")

(defvar bragi-test--python-corpus
  (or (bragi-test--corpus "\\.py\\'" bragi-test--python-library 15)
      (bragi-test--corpus "\\.py\\'" "/usr/lib/python3.13" 15)
      (bragi-test--corpus "\\.py\\'" "/usr/lib/python3" 15))
  "Some Python files of the machine, or nil when it has none.")

(defvar bragi-test--elisp-corpus
  (or (bragi-test--corpus "\\.el\\(\\.gz\\)?\\'"
                          (expand-file-name "../lisp" data-directory) 15)
      (bragi-test--corpus "\\.el\\'" (expand-file-name "lisp" source-directory) 15))
  "Some Emacs Lisp files of the machine, or nil when it has none.")

(ert-deftest bragi/a-corpus-of-python-files-is-read-without-an-error ()
  "Every docstring of a sample of the machine's Python, read and rendered."
  (skip-unless bragi-test--python-corpus)
  (skip-unless (bragi-test--markdown-ready-p))
  (let ((docstrings 0))
    (dolist (file bragi-test--python-corpus)
      (with-temp-buffer
        (insert-file-contents file)
        (python-mode)
        (dolist (range (seq-take (bragi--python-ranges (point-min) (point-max)) 20))
          (setq docstrings (1+ docstrings))
          (let ((text (bragi--python-text (car range) (cdr range))))
            (should (stringp (bragi--normalize text 'python)))
            (should (stringp (bragi--render-string text 'python)))))))
    (should (> docstrings 0))))

(ert-deftest bragi/a-corpus-of-emacs-lisp-files-is-read-without-an-error ()
  (skip-unless bragi-test--elisp-corpus)
  (let ((docstrings 0)
        (comments 0))
    (dolist (file bragi-test--elisp-corpus)
      (with-temp-buffer
        (insert-file-contents file)
        (emacs-lisp-mode)
        (dolist (range (bragi--elisp-ranges (point-min) (point-max)))
          (setq docstrings (1+ docstrings))
          (should (stringp (bragi--normalize
                            (bragi--elisp-text (car range) (cdr range)) 'elisp))))
        (dolist (range (bragi--comment-ranges (point-min) (point-max)))
          (setq comments (1+ comments))
          (should (stringp (bragi--normalize
                            (bragi--comment-text (car range) (cdr range))
                            'comment))))))
    (should (> docstrings 0))
    (should (> comments 0))))

(provide 'bragi-test)

;;; bragi-test.el ends here
