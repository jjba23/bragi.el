;;; lint.el --- The checks a package archive runs, in one place -*- lexical-binding: t -*-

;; SPDX-License-Identifier: MIT
;; Copyright © Josep Bigorra <jjbigorra@gmail.com>

;;; Commentary:

;; `make lint' runs what an archive runs before it takes a package:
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

(defconst bragi-lint--file "bragi.el"
  "The file the checks read.")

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
(checkdoc-file bragi-lint--file)
(advice-remove 'checkdoc-create-error #'bragi-lint--count)

;; package-lint answers with one (LINE COLUMN TYPE MESSAGE) per problem.
(let* ((buffer (find-file-noselect bragi-lint--file))
       (issues (with-current-buffer buffer (package-lint-buffer))))
  ;; An issue is (LINE COL TYPE MESSAGE), and TYPE is `error' or `warning'.
  (dolist (issue issues)
    (message "%s:%d:%d: %s: %s" bragi-lint--file (car issue) (nth 1 issue)
             (nth 2 issue) (nth 3 issue)))
  (message "checkdoc: %s"
           (if (zerop bragi-lint--checkdoc-issues) "clean"
             (format "%d issue(s)" bragi-lint--checkdoc-issues)))
  (message "package-lint: %s"
           (if issues (format "%d issue(s)" (length issues)) "clean"))
  (when (or issues (> bragi-lint--checkdoc-issues 0))
    (kill-emacs 1)))

(message "lint: clean")

;;; lint.el ends here
