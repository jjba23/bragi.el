;;; lint.el --- The checks a package archive runs, in one place -*- lexical-binding: t -*-

;; SPDX-License-Identifier: MIT
;; Copyright © Josep Bigorra <jjbigorra@gmail.com>

;;; Commentary:

;; `maak lint' runs what an archive runs before it takes a package:
;;
;;   * package-lint, which reads the headers, the names, the requires and
;;     the autoloads -- the checks MELPA applies before it builds anything;
;;   * checkdoc, strict, because a docstring that does not say what the
;;     function does is a docstring that lies.
;;
;; package-lint checks that every `Package-Requires' entry is installable,
;; so it needs the archive contents: they are fetched once and cached in
;; `package-user-dir', which is why the first run needs the network and the
;; ones after it do not.  package-lint is installed the same way if this
;; machine does not have it.

;;; Code:

(require 'cl-lib)
(require 'package)

(setq package-archives '(("gnu" . "https://elpa.gnu.org/packages/")
                         ("nongnu" . "https://elpa.nongnu.org/nongnu/")
                         ("melpa" . "https://melpa.org/packages/")))
(package-initialize)

(unless package-archive-contents
  (package-refresh-contents))

(unless (require 'package-lint nil t)
  (package-install 'package-lint)
  (require 'package-lint))

(defconst bragi-lint--directory
  (expand-file-name ".." (file-name-directory (file-truename load-file-name)))
  "The directory the package is in.")

(defun bragi-lint--files ()
  "Return the files of the package the checks read, in name order.

The package is one file per reader, and every one of them is a `bragi*.el'
in the package's directory: the list is read from the directory rather than
written down here, so a file added to the package is linted without being
added anywhere."

  (directory-files bragi-lint--directory t "\\`bragi[^/]*\\.el\\'"))

;; checkdoc reports every problem through `checkdoc-create-error' and keeps
;; no count of them; counting them here is what turns the buffer of warnings
;; it prints into a failing build.
(defvar bragi-lint--checkdoc-issues 0
  "How many checkdoc problems this run found.")

(defun bragi-lint--count (orig text start end &rest args)
  "Create one checkdoc problem with ORIG, TEXT, START, END and ARGS, counted."
  (setq bragi-lint--checkdoc-issues (1+ bragi-lint--checkdoc-issues))
  (apply orig text start end args))

(require 'checkdoc)
(setq checkdoc-arguments-in-order-flag t)
(advice-add 'checkdoc-create-error :around #'bragi-lint--count)
(dolist (file (bragi-lint--files))
  (checkdoc-file file))
(advice-remove 'checkdoc-create-error #'bragi-lint--count)

;; package-lint answers with one (LINE COLUMN TYPE MESSAGE) per problem, and
;; reads the headers of a file.  The package is one file per reader, and
;; `package-lint-main-file' is what tells package-lint that the files beside
;; `bragi.el' belong to it: without it every one of them is read as a package
;; of its own, named after the file, with no `Package-Requires' and with
;; functions that do not begin with its name.
(setq package-lint-main-file (expand-file-name "bragi.el" bragi-lint--directory))
(let ((total 0))
  (dolist (file (bragi-lint--files))
    (let* ((buffer (find-file-noselect file))
           (issues (with-current-buffer buffer (package-lint-buffer))))
      (setq total (+ total (length issues)))
      ;; An issue is (LINE COL TYPE MESSAGE), and TYPE is `error' or `warning'.
      (dolist (issue issues)
        (message "%s:%d:%d: %s: %s" file (car issue) (nth 1 issue)
                 (nth 2 issue) (nth 3 issue)))))
  (message "checkdoc: %s"
           (if (zerop bragi-lint--checkdoc-issues) "clean"
             (format "%d issue(s)" bragi-lint--checkdoc-issues)))
  (message "package-lint: %s"
           (if (zerop total) "clean" (format "%d issue(s)" total)))
  (when (or (> total 0) (> bragi-lint--checkdoc-issues 0))
    (kill-emacs 1)))

(message "lint: clean")

(provide 'bragi-lint)

;;; lint.el ends here
