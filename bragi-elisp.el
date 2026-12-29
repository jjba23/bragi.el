;;; bragi-elisp.el --- Emacs Lisp docstrings, read as documentation -*- lexical-binding: t -*-

;; Copyright © Josep Bigorra <jjbigorra@gmail.com>

;; Author: Josep Bigorra <jjbigorra@gmail.com>
;; URL: https://github.com/jjba23/bragi.el
;; SPDX-License-Identifier: MIT

;;; Commentary:

;; An Emacs Lisp docstring is a string in a definition, and what it says is
;; read by `substitute-command-keys': `\\[next-line]' is the key that runs
;; the command, not those characters, and `\\{map}' the keys the map holds.
;; The symbol quoting Emacs writes -- `foo' with a backquote and an apostrophe,
;; or the curly quotes a newer file uses -- is code in Markdown.
;;
;; The string is found here too: it is the one that opens the body of a
;; `defun', a `defvar', a `defcustom' and the forms beside them, and the
;; value of the `:doc' keyword of a `defvar-keymap'; a string that is a
;; value is not one.

;;; Code:

(require 'bragi-core)

(defconst bragi--elisp-forms
  '(("defun" 4) ("defmacro" 4) ("defsubst" 4)
    ("cl-defun" 4) ("cl-defmacro" 4) ("cl-defmethod" 4)
    ("defvar" 4) ("defvar-local" 4) ("defconst" 4)
    ("defvaralias" 4)
    ("defcustom" 4) ("defface" 4) ("defgroup" 4)
    ("defalias" 4)
    ("define-minor-mode" 3) ("define-derived-mode" 4)
    ("define-globalized-minor-mode" 5)
    ("ert-deftest" 3))
  "The forms that hold a docstring, and at which element it is.
An element is counted from the head of the form, so a `defun''s docstring
is its fourth.  A `defvar' writes its value third and its docstring
fourth: a string written third is the value, not documentation.")

(defun bragi--elisp-element (start index)
  "Read the list at START and return the (BEG . END) of its element INDEX.
INDEX counts the head as one; nil when the list is too short."
  (save-excursion
    (goto-char start)
    (condition-case nil
      (progn
        (down-list 1)
        (forward-sexp (1- index))
        (skip-chars-forward " \t\n")
        (cons (point) (progn (forward-sexp 1) (point))))
      (error nil))))

(defun bragi--elisp-name (form)
  "Return the symbol that heads the list at FORM, or nil."
  (save-excursion
    (goto-char form)
    (when (eql (char-after) ?\()
      (forward-char 1)
      (skip-chars-forward " \t\n")
      (let ((beg (point)))
        (condition-case nil
          (progn (forward-sexp 1)
            (buffer-substring-no-properties beg (point)))
          (error nil))))))

(defun bragi--elisp-keymap-doc (form)
  "Return the (BEG . END) of the `:doc' string of `defvar-keymap' FORM.
A keymap definition writes its documentation as the value of the `:doc'
keyword after the map's name and its options, and the range is the
keyword and the string it names, so a rendering replaces both."
  (let ((index 3)
        (found nil)
        (going t))
    (while (and going (not found))
      (let ((element (bragi--elisp-element form index)))
        (cond
          ((not element) (setq going nil))
          ((and (eql (char-after (car element)) ?:)
                (equal (buffer-substring-no-properties (car element) (cdr element))
                       ":doc"))
           (let ((value (bragi--elisp-element form (1+ index))))
             (if (and value (eql (char-after (car value)) ?\"))
               (progn
                 (setq found (cons (car element) (cdr value)))
                 ;; A `)' that closes the form on the line of the string,
                 ;; with nothing else after it, is taken into the range: a
                 ;; rendering replaces the line up to its end, and the
                 ;; parenthesis is not documentation.
                 (save-excursion
                   (goto-char (cdr found))
                   (skip-chars-forward " \t")
                   (let ((close (point)))
                     (while (and (< (point) (point-max))
                                 (eql (char-after) ?\)))
                       (forward-char 1)
                       (skip-chars-forward " \t"))
                     (when (and (> (point) close) (eolp))
                       (setq found (cons (car found) (point)))))))
               (setq going nil))))
          (t (setq index (1+ index))))))
    found))

(defun bragi--elisp-ranges (beg end)
  "Return the (BEG . END) of the Emacs Lisp docstrings in BEG..END.
Only a top-level definition has one, and it is the string that opens the
body of the form: `defun', `defmacro', `defvar', `defcustom', `defface',
`define-minor-mode' and the forms beside them.  A `defvar-keymap'
documents itself in the value of its `:doc' keyword, and that is the
string it writes."
  (let ((start (max (point-min)
                    (save-excursion (goto-char beg) (line-beginning-position))))
        (ranges '()))
    (save-excursion
      (goto-char start)
      (while (re-search-forward "^(" end t)
        (let ((form (match-beginning 0))
              (after (match-end 0))
              (name nil))
          ;; `syntax-ppss' runs `syntax-propertize', which moves point.
          (setq name (save-excursion (bragi--elisp-name form)))
          (when (and name
                     (save-excursion (null (nth 8 (syntax-ppss form)))))
            (let ((indices (cdr (assoc-string name bragi--elisp-forms))))
              (when indices
                (let ((range (cl-some
                              (lambda (index)
                                (let ((one (bragi--elisp-element
                                            form index)))
                                  (and one
                                       (eql (char-after (car one)) ?\")
                                       one)))
                              indices)))
                  (when range (push range ranges)))))
            (when (equal name "defvar-keymap")
              (let ((range (bragi--elisp-keymap-doc form)))
                (when range (push range ranges)))))
          (goto-char (max (point) after)))))
    (nreverse ranges)))

(defun bragi--elisp-text (beg end)
  "Return the Emacs Lisp docstring at BEG..END, as its reader shows it.
`substitute-command-keys' is what turns `\\[foo]' into the key that runs
`foo' and `\\{map}' into the keys the map holds; a docstring that names a
keymap that does not exist here is left as it was read."
  (let* ((raw (buffer-substring-no-properties beg end))
         (text (condition-case nil
                 (let ((value (read raw)))
                   ;; A `defvar-keymap' range begins with its `:doc'
                   ;; keyword, and the string it names is the one to read.
                   (if (eq value :doc)
                     (car (read-from-string raw (length ":doc")))
                     value))
                 (error (substring raw 1 -1)))))
    (condition-case nil
      (substitute-command-keys text)
      (error text))))

(defun bragi--elisp-to-markdown (text)
  "Return TEXT, an Emacs Lisp docstring, as the Markdown to render.
The symbol quoting of an Emacs docstring is code in Markdown: `foo' with
a backquote and an apostrophe, and the curly quotes a file written by a
newer Emacs uses, both become `foo`."
  (let ((case-fold-search nil))
    (setq text (bragi--replace
                "`\\([^'`\n]+\\)'"
                (lambda (match) (format "`%s`" (match-string 1 match)))
                text))
    (bragi--replace
     "\u2018\\([^\u2019`\n]*[^\u2019`\n]\\)\u2019"
     (lambda (match) (format "`%s`" (match-string 1 match)))
     text)))

(provide 'bragi-elisp)

;;; bragi-elisp.el ends here
