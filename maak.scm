;; bragi.el --- the tasks of bragi.el

;; Copyright © Josep Bigorra <jjbigorra@gmail.com>

;; SPDX-License-Identifier: MIT

;;; Commentary:
;;
;; bragi.el is an Emacs Lisp package, so its tasks are batch Emacs runs.  The
;; package is nine files, and they load in one order -- the readers, then the
;; file that requires them -- so that order is written here and `compile' hands
;; it to the byte compiler whole.
;;
;;   maak            the gate: byte-compile, test, lint
;;   maak compile    byte-compile the nine
;;   maak test       the ERT suite, or the tests whose names match a pattern
;;   maak lint       checkdoc and package-lint, as an archive runs them
;;   maak check      the gate from a clean tree
;;   maak clean      remove what the byte compiler wrote
;;   maak repl       an Emacs with bragi loaded, for hacking on it
;;   maak release    bump, gate, commit, tag, push and publish
;;
;; `maak --list' prints the menu, and `maak explain release' the calls the
;; release writes.

;;; Code:

(define-module (maak)
  #:declarative? #t
  #:use-module (maak maak)
  #:use-module (ice-9 regex)
  #:use-module (srfi srfi-13)
  #:export (default compile test lint check clean repl release))

;; ====== The package ======

;; The order matters: a file requires the ones above it, so the byte compiler
;; meets a definition before the file that calls it, and a warning about an
;; unknown function then means what it says.
(define sources
  '("bragi-core.el"
    "bragi-texinfo.el"
    "bragi-javadoc.el"
    "bragi-rust.el"
    "bragi-elisp.el"
    "bragi-python-doc.el"
    "bragi-python.el"
    "bragi-comments.el"
    "bragi.el"))

;; The file the package's name, version and requirements are written in.
(define main-file
  "bragi.el")

(define test-file
  "test/bragi-test.el")

;; The gate an archive runs: checkdoc and package-lint, over every file of the
;; package, failing on either.
(define lint-script
  "scripts/lint.el")

(define news-file
  "NEWS.org")

;; Where a batch run finds the package and the suite: the files require one
;; another from here, and the suite requires them.
(define load-paths
  '("." "test"))

;; ====== The tasks ======

(define (default)
  "Run the whole gate: byte-compile the package, test it, and lint it."
  (check))

(define (compile)
  "Byte-compile the package, in the order its files load.

The compiled files are left beside the sources, where Emacs loads them instead
of the source; `clean' removes them."
  (elisp-byte-compile sources #:load-paths load-paths #:warnings-as-errors? #t))

(define* (test #:optional pattern)
  "Run the ERT suite of the package.

With PATTERN, run only the tests whose names match it, the way ERT reads a
string selector: `maak test -- python' runs the tests of the Python reader, and
`maak test -- the-version' the one that compares the version with the files
that name it.

Args:
  pattern: an ERT string selector; every test when it is not given."
  (elisp-ert test-file
             #:load-paths load-paths
             #:selector (if pattern (elisp-quote pattern) "t")))

(task-metadata! test #:example "maak test -- python")

(define (lint)
  "Read what checkdoc and package-lint say about every file of the package.

This is the check an archive runs before it takes a package, and it is a gate:
a docstring that does not say what its function does, or a header an archive
would refuse, fails the command.  `scripts/lint.el' does the reading -- it
finds the files beside it rather than being given a list, so a file added to
the package is linted without being added there -- and package-lint needs the
archive contents, which it fetches once and caches."
  (emacs-batch #:load-paths load-paths #:load-files (list lint-script)))

(define (check)
  "The whole gate, from a clean tree: clean, compile, test, lint.

This is what a contributor runs before pushing, and what `maak' with no task
runs.  It starts from a clean tree because a byte-compiled file left over from
an earlier build hides a compile error the source would have shown."
  (clean)
  (compile)
  (test)
  (lint))

(define (clean)
  "Remove the byte-compiled files, and nothing else."
  (for-each (lambda (file)
              (when (file-exists? file)
                (unless (dry-run?)
                  (delete-file file))
                (log-info "~a ~a\n" (if (dry-run?) "would remove" "removed") file)))
            (append (map (lambda (file) (string-append file "c")) sources)
                    (list (string-append test-file "c")))))

(define (repl)
  "Open an Emacs with bragi loaded, for hacking on it."
  (run (append (string-tokenize (string-trim-both (emacs-command)))
               (map (lambda (path) (string-append "-L" path)) load-paths)
               (list "-l" main-file
                     "--eval" "(progn (require 'bragi) (message \"bragi %s\" bragi-version))"))
       #:verbose? #t))

;; ====== Releasing ======
;;
;; A release is the one task that writes to the repository, tags it, pushes it
;; and publishes, so it refuses to start anywhere but a clean, synced `main'.
;; The version is written twice in `bragi.el' -- the header an archive reads and
;; the constant the suite reads -- and once more in the heading of the release
;; notes; the gate compares the three, so a release that would ship three
;; answers does not get past it.  The notes themselves are written by hand,
;; because they say what changed and why, which is the one thing a task cannot
;; say for you.

(define (release-capture . words)
  "Return what the program WORDS name writes, without its trailing newline.

The words are quoted one by one, so a tag or a message with a space in it
reaches the program as one argument."
  (string-trim-both (capture (string-join (map shell-quote words) " "))))

(define (release-exit-zero? . words)
  "Return whether the program WORDS name exits with a zero status."
  (zero? (apply system* words)))

(define (release-require-clean-tree)
  "Refuse to release with local changes other than the release notes.

The notes are written by hand in NEWS.org and this task commits them with the
version, so that one file is allowed to be modified; anything else in the tree
would ride along in the release commit, which is what the rule is for."
  (let ((others (filter (lambda (line)
                          (not (string-suffix? (string-append " " news-file) line)))
                        (delete ""
                                (string-split
                                 (release-capture "git" "status" "--porcelain")
                                 #\newline)))))
    (unless (null? others)
      (task-error "release: the worktree has changes that are not ~a: ~a"
                  #:args (list news-file (string-join (delete "" others) ", "))
                  #:hint "Commit or stash them first: a release commits the notes and the version, and nothing else."))))

(define (release-require-synced-main)
  "Refuse to release from a branch other than `main' at origin/main."
  (let ((branch (release-capture "git" "branch" "--show-current")))
    (unless (string=? branch "main")
      (task-error "release: on branch ~s, not main" #:args (list branch)
                  #:hint "Switch to main: the tag has to land on the branch the release is cut from.")))
  (run (list "git" "fetch" "origin" "main") #:verbose? #t)
  (let ((head (release-capture "git" "rev-parse" "HEAD"))
        (remote (release-capture "git" "rev-parse" "origin/main")))
    (unless (string=? head remote)
      (task-error "release: main and origin/main differ"
                  #:hint "Push or pull first, so the release is not cut from a commit nobody else has."))))

(define (release-tag-exists? tag)
  "Return whether TAG is a tag of the checkout or of its origin."
  (or (release-exit-zero? "git" "rev-parse" "--verify" "--quiet"
                          (format #f "refs/tags/~a" tag))
      (not (string-null?
            (release-capture "git" "ls-remote" "--tags" "origin"
                             (format #f "refs/tags/~a" tag))))))

(define (release-require-tag-absent tag)
  "Refuse to reuse TAG, here or on origin."
  (when (release-tag-exists? tag)
    (task-error "release: tag ~a already exists" #:args (list tag)
                #:hint "Bump the version: a release tag is never moved.")))

(define (release-require-gh)
  "Refuse to publish when `gh' is not authenticated."
  (unless (release-exit-zero? "gh" "auth" "status")
    (task-error "release: gh is not authenticated"
                #:hint "Run `gh auth login' before cutting a release.")))

(define (release-version-parts version)
  "Return VERSION's three numbers, or raise when it is not X.Y.Z."
  (let ((match (string-match "^([0-9]+)\\.([0-9]+)\\.([0-9]+)$" version)))
    (unless match
      (task-error "release: ~s is not an X.Y.Z version" #:args (list version)
                  #:hint "Write patch, minor, major, or a version such as 1.3.0."))
    (map (lambda (number) (string->number (match:substring match number))) '(1 2 3))))

(define (release-version>? a b)
  "Return true when version A is newer than version B."
  (let loop ((a (release-version-parts a))
             (b (release-version-parts b)))
    (cond ((null? a) #f)
          ((> (car a) (car b)) #t)
          ((< (car a) (car b)) #f)
          (else (loop (cdr a) (cdr b))))))

(define (release-next-version current bump)
  "Return the version after CURRENT for BUMP.

BUMP is `patch', `minor' or `major', or an explicit X.Y.Z that has to be newer
than CURRENT."
  (cond
   ((string=? bump "patch")
    (let* ((parts (release-version-parts current))
           (major (car parts))
           (minor (cadr parts))
           (patch (caddr parts)))
      (format #f "~a.~a.~a" major minor (1+ patch))))
   ((string=? bump "minor")
    (let* ((parts (release-version-parts current))
           (major (car parts))
           (minor (cadr parts)))
      (format #f "~a.~a.0" major (1+ minor))))
   ((string=? bump "major")
    (format #f "~a.0.0" (1+ (car (release-version-parts current)))))
   (else
    (release-version-parts bump)
    (unless (release-version>? bump current)
      (task-error "release: ~a is not newer than ~a" #:args (list bump current)))
    bump)))

(define (release-constant-version text)
  "Return the version TEXT declares in its `bragi-version' constant, or #f."
  (let ((match (string-match
                "defconst bragi-version \"([0-9]+\\.[0-9]+\\.[0-9]+)\"" text)))
    (and match (match:substring match 1))))

(define (release-current-version)
  "Return the version `bragi.el' declares, after checking both declarations."
  (let* ((source (or (read-file main-file) ""))
         (header (elisp-package-version main-file))
         (constant (release-constant-version source)))
    (unless (and header constant)
      (task-error "release: ~a has no Version header or bragi-version" #:args (list main-file)))
    (unless (string=? header constant)
      (task-error "release: the Version header says ~a and bragi-version says ~a"
                  #:args (list header constant)
                  #:hint "The suite fails on the disagreement too; settle it before releasing."))
    header))

(define (release-replace text old new what)
  "Return TEXT with OLD replaced by NEW, or raise naming WHAT."
  (unless (string-contains text old)
    (task-error "release: cannot find ~a in ~a" #:args (list what main-file)))
  (regexp-substitute/global #f (regexp-quote old) text 'pre new 'post))

(define (release-source-text source current version)
  "Return SOURCE with CURRENT replaced by VERSION in both declarations."
  (release-replace
   (release-replace source
                    (format #f ";; Version: ~a" current)
                    (format #f ";; Version: ~a" version)
                    "the Version header")
   (format #f "(defconst bragi-version \"~a\"" current)
   (format #f "(defconst bragi-version \"~a\"" version)
   "bragi-version"))

(define (release-notes-section version)
  "Return the section of the release notes for VERSION, or raise.

The section is the one under the `** vVERSION (date)' heading, up to the next
release's heading."
  (let* ((news (or (read-file news-file) ""))
         (marker (format #f "** v~a (" version))
         (at (string-contains news marker)))
    (unless at
      (task-error "release: ~a has no `~a' heading" #:args (list news-file marker)
                  #:hint "Write the release notes first: they are what the release publishes."))
    (let* ((next (string-contains news "\n** " at))
           (end (or next (string-length news))))
      (string-trim-both (substring news at end)))))

(define (release-inline text)
  "Return TEXT with Org's ~code~ and =code= spans as Markdown code."
  (let loop ((position 0) (pieces '()))
    (let ((match (string-match "[~=]([^~=\n]+)[~=]" text position)))
      (if match
          (loop (match:end match)
                (cons (string-append (substring text position (match:start match))
                                     "`" (match:substring match 1) "`")
                      pieces))
          (string-concatenate-reverse
           (cons (substring text position) pieces))))))

(define (release-link text)
  "Return TEXT with Org's [[url][label]] links as Markdown links."
  (let loop ((position 0) (pieces '()))
    (let ((match (string-match "\\[\\[([^]]+)\\]\\[([^]]+)\\]\\]" text position)))
      (if match
          (loop (match:end match)
                (cons (string-append (substring text position (match:start match))
                                     (format #f "[~a](~a)"
                                             (match:substring match 2)
                                             (match:substring match 1)))
                      pieces))
          (string-concatenate-reverse
           (cons (substring text position) pieces))))))

(define (release-heading line)
  "Return LINE with its Org heading stars as the Markdown heading above it.

The `** vX.Y.Z (date)' heading is the release's own name, which GitHub prints
above the body, so the body starts under it: the `*** Added' of the notes is a
`## Added' of the body, and a `****' under it a `###'."
  (let ((match (string-match "^(\\*+) " line)))
    (if (and match (>= (string-length (match:substring match 1)) 3))
        (string-append
         (make-string (1- (string-length (match:substring match 1))) #\#)
         " " (substring line (match:end match)))
        line)))

(define (release-notes section)
  "Return SECTION, the release notes of one version, as a Markdown body.

A heading loses the level the dropped `** vX.Y.Z' took, and an Org code span or
link becomes the Markdown one."
  (let ((lines (map (lambda (line)
                      (release-link (release-inline (release-heading line))))
                    (cdr (string-split section #\newline)))))
    (string-trim-both (string-join lines "\n"))))

(define (release-run-gate source)
  "Run the gate, putting SOURCE back when it fails.

The version has been written by the time this runs, so a red gate would
otherwise leave the file saying a version nothing else agrees with."
  (catch #t
    (lambda ()
      (clean)
      (compile)
      (test)
      (lint))
    (lambda (key . arguments)
      (unless (dry-run?)
        (write-file main-file source))
      (log-error "The gate is red; ~a is back at the version it had.\n" main-file)
      (apply throw key arguments))))

(define* (release bump #:optional title)
  "Cut a release: bump the version, gate, commit, tag, push and publish.

The release notes are written by hand first, under a `** vVERSION (date)'
heading in NEWS.org, because they say what changed and why; this task refuses
to run without them.  It then rewrites the two declarations of the version in
bragi.el, runs the whole gate -- which includes the test that compares those
two with the heading in the notes -- commits both files as
`chore(release): VERSION', tags `vVERSION' with an annotated tag, pushes the
branch and the tag, and publishes the GitHub release with the notes as its body.

It refuses to start with changes other than the notes, on a branch other than a
`main' that agrees with origin, on a version whose tag already exists, or
without `gh' authenticated.

Args:
  bump: `patch', `minor' or `major', or an explicit X.Y.Z newer than the
    current version.
  title: the release's title on GitHub; the tag when it is not given."
  (when (dry-run?)
    (task-error "release: refusing to run under --dry-run"
                #:hint "The steps it would print are a commit, a tag, two pushes and a publish; run them by hand if that is what you meant."))
  (require-command "git" #:hint "A release commits, tags and pushes.")
  (require-command "gh" #:hint "A release publishes a GitHub release.")
  (release-require-clean-tree)
  (release-require-synced-main)
  (release-require-gh)
  (let* ((current (release-current-version))
         (version (release-next-version current bump))
         (tag (format #f "v~a" version))
         (source (read-file main-file))
         (body (release-notes (release-notes-section version)))
         (message (format #f "chore(release): ~a" version)))
    (release-require-tag-absent tag)
    (when (string-null? body)
      (task-error "release: the notes for ~a are empty" #:args (list version)
                  #:hint "A release with nothing to say about it is not a release."))
    (log-info "bragi: ~a -> ~a\n" current version)
    (write-file main-file (release-source-text source current version))
    (release-run-gate source)
    (run (list "git" "add" main-file news-file) #:verbose? #t)
    (run (list "git" "commit" "-m" message "-m" body) #:verbose? #t)
    (run (list "git" "tag" "--annotate" tag
               "--message" (format #f "bragi.el ~a" version))
         #:verbose? #t)
    (run (list "git" "push" "origin" "HEAD") #:verbose? #t)
    (run (list "git" "push" "origin" tag) #:verbose? #t)
    (run (list "gh" "release" "create" tag
               "--title" (or title tag)
               "--notes" body)
         #:verbose? #t)
    (log-info "bragi: released ~a\n" version)))

(task-metadata! release #:example "maak release -- minor")

;; Local Variables:
;; mode: scheme
;; End:
