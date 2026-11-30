;; bragi.el --- the tasks of bragi.el

;; Copyright © Josep Bigorra <jjbigorra@gmail.com>

;; SPDX-License-Identifier: MIT

;;; Commentary:
;;
;; bragi.el is an Emacs Lisp package, so its tasks are batch Emacs runs.  The
;; package is ten files, and they load in one order -- the readers, then the
;; file that requires them -- so that order is written here and `compile' hands
;; it to the byte compiler whole.
;;
;;   maak            the gate: byte-compile, test, lint
;;   maak compile    byte-compile the ten
;;   maak test       the ERT suite, or the tests whose names match a pattern
;;   maak lint       checkdoc, package-lint and sift, as an archive runs them
;;   maak sift       sift's two questions: is the tree formatted, and is it clean
;;   maak format-all rewrite every file with sift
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
  #:use-module (ice-9 regex)
  #:use-module (maak maak)
  #:use-module (srfi srfi-13)
  #:export (check clean compile default format-all lint repl sift test version
                  version-check sync-version release))

;; ====== The package ======

;; The order matters: a file requires the ones above it, so the byte compiler
;; meets a definition before the file that calls it, and a warning about an
;; unknown function then means what it says.
(define sources
  '("bragi-core.el"
    "bragi-texinfo.el"
    "bragi-javadoc.el"
    "bragi-rust.el"
    "bragi-jsdoc.el"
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

(define (sift)
  "Ask sift the two questions the package is read by.

`sift ci' checks that every file is formatted the way `sift.yaml' says and
lints the tree as it stands: a finding at warning or error fails the task,
an informational suggestion does not.  The configuration is the project's --
the soft line limit, the bracket style, and the rules that misread Emacs Lisp
-- so a contributor runs the same command as the build does."
  (require-command "sift" #:hint "Install sift, or run this where it is on PATH.")
  (run (list "sift" "ci" ".") #:verbose? #t))

(define (format-all)
  "Rewrite every file of the package with sift.

The rewriting is the one `sift.yaml' describes, and it is a task of its own
because it writes to the tree: `maak sift' is the check, this is the repair.
Run it before a commit, and read what it changed.

The task is `format-all' rather than `format' because `format' is the
procedure the release's messages are written with: a module-level `define' of
that name is what a module that `use-modules' its tasks would get instead."
  (require-command "sift" #:hint "Install sift, or run this where it is on PATH.")
  (run (list "sift" "format" "--write" ".") #:verbose? #t))

(define (lint)
  "Read what checkdoc, package-lint and sift say about every file of the package.

This is the check an archive runs before it takes a package, and it is a gate:
a docstring that does not say what its function does, or a header an archive
would refuse, fails the command.  `scripts/lint.el' does the reading -- it
finds the files beside it rather than being given a list, so a file added to
the package is linted without being added there -- and package-lint needs the
archive contents, which it fetches once and caches.

sift is the second reader, and the one that owns the layout: its task is run
here when it is on PATH, and skipped with a line rather than failing a gate a
machine without it cannot pass.  The GitHub workflow runs it on every push."
  (emacs-batch #:load-paths load-paths #:load-files (list lint-script))
  (if (command-exists? "sift")
    (sift)
    (log-info "sift is not on PATH; its format check and its lint are skipped.\n")))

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
                  #:hint (string-append
                          "Commit or stash them first: a release commits the "
                          "notes and the version, and nothing else.")))))

(define (release-require-synced-main)
  "Refuse to release from a branch other than `main' at origin/main."
  (let ((branch (release-capture "git" "branch" "--show-current")))
    (unless (string=? branch "main")
      (task-error "release: on branch ~s, not main" #:args (list branch)
                  #:hint (string-append
                          "Switch to main: the tag has to land on the "
                          "branch the release is cut from."))))
  (run (list "git" "fetch" "origin" "main") #:verbose? #t)
  (let ((head (release-capture "git" "rev-parse" "HEAD"))
        (remote (release-capture "git" "rev-parse" "origin/main")))
    (unless (string=? head remote)
      (task-error "release: main and origin/main differ"
                  #:hint (string-append
                          "Push or pull first, so the release is not cut "
                          "from a commit nobody else has.")))))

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
    (cond [(null? a) #f]
          [(> (car a) (car b)) #t]
          [(< (car a) (car b)) #f]
          [else (loop (cdr a) (cdr b))])))

(define (release-next-version current bump)
  "Return the version after CURRENT for BUMP.

BUMP is `patch', `minor' or `major', or an explicit X.Y.Z that has to be newer
than CURRENT."
  (cond
    [(string=? bump "patch")
     (let* ((parts (release-version-parts current))
            (major (car parts))
            (minor (cadr parts))
            (patch (caddr parts)))
       (format #f "~a.~a.~a" major minor (1+ patch)))]
    [(string=? bump "minor")
     (let* ((parts (release-version-parts current))
            (major (car parts))
            (minor (cadr parts)))
       (format #f "~a.~a.0" major (1+ minor)))]
    [(string=? bump "major")
     (format #f "~a.0.0" (1+ (car (release-version-parts current))))]
    [else
      (release-version-parts bump)
      (unless (release-version>? bump current)
        (task-error "release: ~a is not newer than ~a" #:args (list bump current)))
      bump]))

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
                  #:hint (string-append
                          "The suite fails on the disagreement too; settle "
                          "it before releasing.")))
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
                #:hint (string-append
                        "The steps it would print are a commit, a tag, two "
                        "pushes and a publish; run them by hand if that is "
                        "what you meant.")))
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

;; ====== Releases ======
;;
;; One ritual, the same in every repository that keeps this block:
;;
;;   maak version        the version this checkout would be released as
;;   maak version-check  do the files that name the version name the same one?
;;   maak sync-version   write the version source's version into its copies
;;   maak release [X.Y.Z] [NOTES]
;;                       the whole ritual: the copies, the notes, the gate, the
;;                       commit, the tag, the push, and the release on the forge
;;
;; The version is written by hand once, in the version source.  Every other
;; place that cannot read it carries a copy, found by a regular expression
;; rather than by a line number, and only the captured span is ever rewritten,
;; so each file keeps its own wording, quoting and alignment.  A pattern that
;; stops matching is reported instead of silently checking nothing.
;;
;; The tasks are `version', `version-check', `sync-version' and `release'; the
;; procedures they are made of are hidden from the listings.

;; ---- What this repository calls things ------------------------------------

(define package-name "bragi.el")

;; The file the version is written by hand in, and the pattern that finds it
;; there -- the first group is the version.  #f when the repository keeps no
;; version of its own; then the newest tag is the version and `maak release
;; X.Y.Z' is how it moves.
(define version-source "bragi.el")
(define version-source-pattern
  ";;+[ \\t]*Version:[ \\t]+([0-9]+\\.[0-9]+\\.[0-9]+)")

;; Every other file that carries the version, and the pattern that finds it
;; there.  The first group of each pattern is the version.
(define version-copies
  '(
    ("bragi.el" . "\\(def[a-z]*[ \\t]+[a-z-]*version[ \\t]+\"([0-9]+\\.[0-9]+\\.[0-9]+)\"")))

;; The file the release notes are kept in, the level its release headings are
;; written at, and the heading its notes sit under.  #f when the repository
;; keeps no notes of its own.
(define changelog-file "NEWS.org")
(define changelog-level "**")

;; The Debian changelog and the distribution recipe whose %changelog is a list
;; of releases.  #f where the repository has neither.
(define debian-changelog-file #f)
(define spec-file #f)

;; What has to pass before the release commit is made, as tasks of this file.
(define release-gate '("test"))

;; #t when the tag workflow publishes the release itself, with the artefacts
;; that repository ships; #f when `maak release' opens it on the forge.
(define release-by-workflow? #f)

;; Files whose *name* carries the version -- a badge that shows it, a formula
;; that is matched by it -- are listed here as the directory they live in and
;; the prefix their name carries, and `sync-version' renames them: rewriting the
;; references without renaming the file would leave a link to nothing.
(define version-paths '())

;; A file that records the version and has to be regenerated rather than
;; written -- a lock file naming the package's own version -- is refreshed by
;; this command once the copies are written.  `()' where there is none.
(define version-refresh '())

;; The library's own helpers, bound under names of this block's making: a
;; repository is free to name a task `run' or `git', and such a task would
;; otherwise be what this ritual called.
(define release-run (@ (maak maak) run))
(define release-capture (@ (maak maak) capture))
(define release-read (@ (maak maak) read-file))
(define release-write (@ (maak maak) write-file))
(define release-move (@ (maak maak) mv))
(define release-git (@ (maak maak) git))
(define release-git-output (@ (maak maak) git-output))
(define release-git-tags (@ (maak maak) git-tags))
(define release-git-tag (@ (maak maak) git-tag))
(define release-git-describe-tag (@ (maak maak) git-describe-tag))
(define release-git-dirty? (@ (maak maak) git-dirty?))

;; ---- Reading and writing the version --------------------------------------

(define (release-text file)
  "Return the whole of FILE, or #f when the checkout does not keep it."
  (and file (file-exists? file) (release-read file)))

(define (release-match pattern text)
  "Return the version PATTERN finds in TEXT, or #f."
  (let ((found (and text (string-match pattern text))))
    (and found (match:substring found 1))))

(define (release-rewrite pattern text version)
  "Return TEXT with the span PATTERN captures replaced by VERSION."
  (regexp-substitute/global
   #f pattern text 'pre
   (lambda (match)
     (regexp-substitute/global #f "[0-9]+\\.[0-9]+\\.[0-9]+"
                               (match:substring match 0)
                               'pre version 'post))
   'post))

(define (release-version)
  "Return the version this checkout would be released as.

The version source answers, and a repository that keeps none is released as
the newest tag says."
  (or (release-match version-source-pattern (release-text version-source))
    (let ((tag (release-git-describe-tag)))
      (if (and tag (not (string=? tag "")))
        (let ((bare (if (string-prefix? "v" tag)
                      (substring tag 1)
                      tag)))
          (if (release-match "([0-9]+\\.[0-9]+\\.[0-9]+)" bare)
            (release-match "([0-9]+\\.[0-9]+\\.[0-9]+)" bare)
            (task-error "release: the newest tag (~a) names no version"
                        #:args (list tag)
                        #:hint "Name the version source, or tag a version.")))
        (task-error "release: this checkout names no version"
                    #:hint "Write one in the version source, or tag one.")))))

(define (release-disagreements version)
  "Return the copies that do not say VERSION, as (FILE . WHAT IT SAYS)."
  (let loop ((sites version-copies) (found '()))
    (if (null? sites)
      (reverse found)
      (let* ((site (car sites))
             (file (car site))
             (text (release-text file))
             (said (release-match (cdr site) text)))
        (cond [(not text)
               (loop (cdr sites)
                     (cons (cons file "is not in the working tree") found))]
              [(not said)
               (loop (cdr sites)
                     (cons (cons file "has no version this task can find")
                           found))]
              [(string=? said version) (loop (cdr sites) found)]
              [else (loop (cdr sites) (cons (cons file said) found))])))))

(define (release-rename-in dir prefix names version)
  "Rename the NAMES under DIR that carry PREFIX and another version."
  (let loop ((names names) (renamed '()))
    (if (null? names)
      renamed
      (let* ((name (car names))
             (wanted (~ "^~a([0-9]+\\.[0-9]+\\.[0-9]+)" (regexp-quote prefix)))
             (found (string-match wanted name)))
        (if (and found (not (string=? (match:substring found 1) version)))
          (let* ((start (match:start found 1))
                 (end (match:end found 1))
                 (target (~ "~a~a~a"
                            (substring name 0 start)
                            version
                            (substring name end))))
            (release-move (~ "~a/~a" dir name) (~ "~a/~a" dir target))
            (loop (cdr names)
                  (cons (cons (~ "~a/~a" dir name) (~ "~a/~a" dir target))
                        renamed)))
          (loop (cdr names) renamed))))))

(define (release-rename! version)
  "Rename every file whose name carries another version, and return the pairs.

A missing directory is not an error: a project that keeps no badge keeps no
directory either, and a checkout is allowed to be a source tarball."
  (let loop ((places version-paths) (renamed '()))
    (if (null? places)
      (reverse renamed)
      (let* ((place (car places))
             (dir (car place))
             (prefix (cdr place))
             (names (if (file-exists? dir)
                      (string-split
                       (string-trim-both (release-capture (~ "ls -1 ~a" dir)))
                       #\newline)
                      '())))
        (loop (cdr places)
              (append (reverse (release-rename-in dir prefix names version))
                      renamed))))))

(define (release-stale-names version)
  "Return the files whose name carries a version other than VERSION."
  (let loop ((places version-paths) (stale '()))
    (if (null? places)
      (reverse stale)
      (let* ((place (car places))
             (dir (car place))
             (prefix (cdr place))
             (names (if (file-exists? dir)
                      (string-split
                       (string-trim-both (release-capture (~ "ls -1 ~a" dir)))
                       #\newline)
                      '())))
        (loop (cdr places)
              (append (reverse
                       (release-stale-in dir prefix names version))
                      stale))))))

(define (release-stale-in dir prefix names version)
  "Return the NAMES under DIR whose PREFIX is followed by another version."
  (let loop ((names names) (stale '()))
    (if (null? names)
      stale
      (let* ((name (car names))
             (wanted (~ "^~a([0-9]+\\.[0-9]+\\.[0-9]+)" (regexp-quote prefix)))
             (found (string-match wanted name)))
        (if (and found
              (not (string=? (match:substring found 1) version)))
          (loop (cdr names) (cons (~ "~a/~a" dir name) stale))
          (loop (cdr names) stale))))))

(define (release-sync! version)
  "Write VERSION into every copy, and return the files that changed."
  (let loop ((sites version-copies) (changed '()))
    (if (null? sites)
      (reverse changed)
      (let* ((site (car sites))
             (file (car site))
             (text (release-text file)))
        (if text
          (let ((rewritten (release-rewrite (cdr site) text version)))
            (if (string=? text rewritten)
              (loop (cdr sites) changed)
              (begin
                (release-write file rewritten)
                (loop (cdr sites) (cons file changed)))))
          (loop (cdr sites) changed))))))

;; ---- The words a release carries ------------------------------------------

(define (release-refresh!)
  "Regenerate the files that record the version rather than carry a copy."
  (unless (null? version-refresh)
    (release-run version-refresh #:verbose? #t)))

(define (release-indent text)
  "Return TEXT as the body of an Org bullet, its later lines indented."
  (let ((lines (string-split (string-trim-both text) #\newline)))
    (string-join
     (cons (car lines) (map (lambda (line) (~ "  ~a" line)) (cdr lines)))
     "\n")))

(define (release-day) (string-trim-both (release-capture "date +%Y-%m-%d")))

(define (release-stamp) (string-trim-both (release-capture "date -R")))

(define (release-maintainer)
  "Return the name and address a changelog entry is signed with."
  (~ "~a <~a>"
     (string-trim-both (release-git-output (list "config" "user.name")))
     (string-trim-both (release-git-output (list "config" "user.email")))))

(define (release-changelog-heading text)
  "Return the match of the first release heading in TEXT, or #f.

A release heading is `** v1.2.3' -- the level this file says its releases are
written at, and a version that may carry the `v' the file gives it.  It is
found by walking the matches rather than by anchoring with `^', which this
regexp engine reads as the start of the whole string rather than of a line."
  (let ((pattern (~ "~a(v?)([0-9]+\\.[0-9]+\\.[0-9]+)"
                    (regexp-quote (string-append changelog-level " ")))))
    (let loop ((offset 0))
      (let ((found (string-match pattern text offset)))
        (cond [(not found) #f]
              [(or (= (match:start found) 0)
                 (char=? (string-ref text (1- (match:start found))) #\newline))
               found]
              [else (loop (+ 1 (match:start found)))])))))

(define (release-changelog! version notes)
  "Write the entry for VERSION into the changelog, where the releases begin.

Returns the file when it changed, and #f when the repository keeps no notes or
the entry was already there."
  (let ((text (release-text changelog-file)))
    (and text
      (let* ((heading (release-changelog-heading text))
             (prefix (if heading (match:substring heading 1) ""))
             (wanted (~ "~a ~a~a" changelog-level prefix version))
             (entry (~ "~a ~a~a (~a)\n\n~a* Changed\n\n- ~a\n\n"
                       changelog-level prefix version (release-day)
                       changelog-level (release-indent notes))))
        (if (string-contains text wanted)
          #f
          (if heading
            (begin
              (release-write changelog-file
                             (~ "~a~a~a"
                                (substring text 0 (match:start heading))
                                entry
                                (substring text (match:start heading))))
              changelog-file)
            (task-error "release: ~a has no release heading this task can find"
                        #:args (list changelog-file)
                        #:hint "Write one as (** v0.0.1 (2026-01-01)).")))))))

(define (release-debian! version notes)
  "Write the Debian changelog entry for VERSION, signed and dated today."
  (let ((text (release-text debian-changelog-file)))
    (and text
      (let* ((package (or (release-match "^(\\S+) \\(" text) package-name))
             (entry (~ "~a (~a-1) unstable; urgency=medium\n\n  * ~a\n\n -- ~a  ~a\n\n"
                       package version (release-indent notes)
                       (release-maintainer) (release-stamp))))
        (release-write debian-changelog-file (~ "~a~a" entry text))
        debian-changelog-file))))

(define (release-spec! version notes)
  "Write the %changelog entry for VERSION into the distribution recipe."
  (let ((text (release-text spec-file))
        ;; The recipe's dates are read in the C locale whatever the machine
        ;; says, so `rpm -q --changelog' reads the same everywhere.
        (stamp (string-trim-both (release-capture "LC_ALL=C date +'%a %b %d %Y'"))))
    (and text (string-contains text "%changelog")
      (let* ((at (+ (string-contains text "%changelog")
                    (string-length "%changelog")))
             (entry (~ "\n* ~a ~a - ~a\n- ~a"
                       stamp (release-maintainer) version
                       (release-indent notes))))
        (release-write spec-file (~ "~a~a~a"
                                    (substring text 0 at)
                                    entry
                                    (substring text at)))
        spec-file))))

(define (release-notes-text version notes)
  "Return the release notes for VERSION, read from a file when NOTES names one."
  (let ((notes (and notes (string-trim-both notes))))
    (cond [(not notes) "A version bump; nothing else changed."]
          [(file-exists? notes) (string-trim-both (read-file notes))]
          [else notes])))

(define (release-body version notes)
  "Return the body the release is published with.

A repository that keeps no notes file has none to point at, so the sentence
says what that checkout does instead of describing one it does not have."
  (~ "## Changed\n\n- ~a\n\n## Notes\n\n~a ~a: ~a\n"
     (release-indent notes) package-name version
     (if changelog-file
       (string-append "the notes are the changelog's, and the tag is on the "
                      "commit that wrote them.")
       (string-append "no tracked file carries the version, so the tag is "
                      "the version and this release is its record."))))

;; ---- The gate, the commit, the tag, the push, the release -----------------

(define (release-gate!)
  "Run every task the release has to pass, in the order they are named."
  (for-each (lambda (task) (release-run (list "maak" task) #:verbose? #t))
            release-gate))

(define (release-commit! version notes)
  "Commit the release VERSION, and return what was committed.

A repository whose version lives in the tag has nothing to write into the tree,
and the release commit is still the record the tag points at, so it is allowed
to be empty."
  (let ((message (~ (string-append
                     "chore: Release v~a\n\nWrite ~a into the files that carry "
                     "the version, and the notes\nthat say what the release "
                     "is.\n\n~a")
                    version version notes)))
    (release-git (list "commit" "--allow-empty" "--all" "-m" message) #:verbose? #t)
    message))

(define (release-tag! version)
  "Tag the release commit, and return the tag."
  (let ((tag (~ "v~a" version)))
    (if (member tag (release-git-tags))
      (task-error "release: ~a is already a tag; bump the version first"
                  #:args (list tag)
                  #:hint "Write the next version into the version source.")
      (begin
        (release-git-tag tag #:message (~ "~a ~a" package-name version))
        tag))))

(define (release-publish! version notes)
  "Push the release, and open it on the forge unless the tag workflow does."
  (let* ((tag (~ "v~a" version))
         (branch (string-trim-both
                  (release-git-output (list "rev-parse" "--abbrev-ref" "HEAD")))))
    (release-git (list "push" "origin" branch) #:verbose? #t)
    (release-git (list "push" "origin" tag) #:verbose? #t)
    (if release-by-workflow?
      (log-info "Tagged ~a; the tag workflow publishes the release." tag)
      (begin
        (release-run (list "gh" "release" "create" tag
                           "--title" (~ "~a ~a" package-name version)
                           "--notes" (release-body version notes))
                     #:verbose? #t)
        (log-info "Released ~a ~a." package-name version)))))

;; ---- The tasks ------------------------------------------------------------

(define (version)
  "Print the version this checkout would be released as."
  (log-info "~a ~a" package-name (release-version)))

(define (version-check)
  "Check that every file that names the version names the same one.

This is the reading half of `sync-version', and what a pipeline runs: a copy
that drifted is a release that would ship two answers to what it is."
  (let* ((version (release-version))
         (wrong (append (release-disagreements version)
                        (map (lambda (file)
                               (cons file "is named for another version"))
                             (release-stale-names version)))))
    (if (null? wrong)
      (log-info "Every file that names the version says ~a~a."
                version
                (if (null? version-copies)
                  ""
                  (~ " (~a file~a)"
                     (length version-copies)
                     (if (= 1 (length version-copies)) "" "s"))))
      (begin
        (for-each (lambda (each)
                    (log-error "~a says ~a" (car each) (cdr each)))
                  wrong)
        (task-error "version-check: ~a file(s) disagree with ~a"
                    #:args (list (length wrong) version)
                    #:hint "Run `maak sync-version' to write the copies.")))))

(define (sync-version)
  "Write the version source's version into every file that carries a copy."
  (let* ((version (release-version))
         (changed (release-sync! version))
         (renamed (begin (release-refresh!) (release-rename! version))))
    (when (null? changed)
      (log-info "Every copy already says ~a." version))
    (for-each (lambda (file) (log-info "Wrote ~a into ~a." version file))
              changed)
    (for-each (lambda (pair)
                (log-info "Renamed ~a to ~a." (car pair) (cdr pair)))
              renamed)))

(define* (release #:optional version notes)
  "Cut a release: the copies, the notes, the gate, the commit, the tag, the push.

With VERSION, the version moves to it first -- written into the version source
-- and without one the version already written is released.  NOTES is what the
release says about itself: a sentence, or the name of a file that holds it.
They go into the changelog, the Debian changelog, the distribution recipe, and
the release on the forge.

The worktree has to be clean before this runs, so that the release commit is
the release and not everything a reader had in progress.  A version whose tag
already exists is refused rather than retagged, and a release whose gate fails
is not committed at all."
  (when (release-git-dirty?)
    (task-error "release: the worktree is not clean"
                #:hint "Commit or stash what is in progress, then run it again."))
  (let* ((version (if version
                    (begin
                      (unless (release-match "^([0-9]+\\.[0-9]+\\.[0-9]+)$" version)
                        (task-error "release: ~a does not look like a version"
                                    #:args (list version)
                                    #:hint "Name one as X.Y.Z."))
                      (when version-source
                        (let ((text (release-text version-source)))
                          (unless text
                            (task-error "release: no ~a in the working tree"
                                        #:args (list version-source)))
                          (release-write version-source
                                         (release-rewrite version-source-pattern
                                                          text version))))
                      version)
                    (release-version)))
         (tag (~ "v~a" version))
         (notes (release-notes-text version notes)))
    (when (member tag (release-git-tags))
      (task-error "release: ~a is already a tag; bump the version first"
                  #:args (list tag)
                  #:hint "Run `maak release X.Y.Z' with the next version."))
    (log-info "Releasing ~a ~a." package-name version)
    (release-sync! version)
    (release-refresh!)
    (release-rename! version)
    (release-changelog! version notes)
    (release-debian! version notes)
    (release-spec! version notes)
    (let ((wrong (release-disagreements version)))
      (unless (null? wrong)
        (for-each (lambda (each) (log-error "~a says ~a" (car each) (cdr each)))
                  wrong)
        (task-error "release: the copies do not agree on ~a" #:args (list version))))
    (release-gate!)
    (release-commit! version notes)
    (release-tag! version)
    (release-publish! version notes)))

;; The procedures above are what the tasks are made of, not tasks of their own:
;; the module's export list names the four tasks a project runs, and maak reads
;; the task list from it.
