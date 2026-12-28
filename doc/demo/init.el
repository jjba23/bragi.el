;;; init.el --- The frame the README's recording is made on -*- lexical-binding: t -*-

;; SPDX-License-Identifier: MIT
;; Copyright © Josep Bigorra <jjbigorra@gmail.com>

;;; Commentary:

;; `record.sh' starts an Emacs on this file, inside a headless Wayland
;; output, and this file is the whole of what the recording shows: the
;; frame, the palette it is drawn in, the files, and the order it shows
;; them in.  A recording that is a script is a demonstration that can be
;; made again -- a screenshot of a docstring renderer dates the moment the
;; renderer changes.
;;
;; Run it from the checkout, on a machine with a Wayland session:
;;
;;   doc/demo/record.sh

;;; Code:

(defconst demo-directory
  (file-name-directory (or load-file-name buffer-file-name))
  "The directory this file and the files it shows are in.")

(defconst demo-root
  (expand-file-name "../.." demo-directory)
  "The checkout the recording reads the package from.")

(defconst demo-palette
  '((background . "#0d1117")
    (foreground . "#c6ccd6")
    (prose . "#b6c0cc")
    (heading . "#8fb0d4")
    (code . "#a7c4a9")
    (strong . "#d6c49a")
    (emphasis . "#c3a8c6")
    (link . "#7dadcf")
    (comment . "#6b7280")
    (keyword . "#a99bd0")
    (string . "#9dc09d")
    (function . "#d2c08e")
    (variable . "#c2c8d4")
    (type . "#9db6d6")
    (constant . "#cf9f9f")
    (modeline . "#161b22")
    (modeline-ink . "#8b949e"))
  "The muted colours the recording is drawn in.

A demonstration is read for the documentation it shows, so the palette is
quieter than a theme's: one hue for a heading, one for code, one for the
emphasis, and the prose left close to the page.")

(add-to-list 'load-path demo-root)
;; `markdown-mode' is what a rendered docstring is laid out with, and the
;; machine installs it however it installs it: the Elpaca build is looked
;; for when it is there, and a `load-path' that already holds it needs
;; nothing.
(let ((build (expand-file-name "markdown-mode"
                               (expand-file-name "elpaca/builds"
                                                 user-emacs-directory))))
  (when (file-directory-p build)
    (add-to-list 'load-path build)))

(require 'bragi)

(defun demo-face (name colour &rest attributes)
  "Give face NAME the palette's COLOUR, and ATTRIBUTES with it.

A face the theme already paints keeps what it inherits: this sets the one
colour a demonstration needs and leaves the rest of the palette alone."
  (when (facep name)
    (apply #'set-face-attribute name nil :foreground colour attributes)))

(defun demo-paint ()
  "Draw the frame in `demo-palette' and the fonts the recording is read in."
  (set-face-attribute 'default nil
                      :family "JuliaMono" :height 132
                      :background (alist-get 'background demo-palette)
                      :foreground (alist-get 'foreground demo-palette))
  (set-face-attribute 'fixed-pitch nil :family "JuliaMono")
  (set-face-attribute 'variable-pitch nil :family "DejaVu Sans")
  (demo-face 'cursor (alist-get 'heading demo-palette))
  (dolist (face '(mode-line mode-line-inactive mode-line-highlight))
    (set-face-attribute face nil
                        :background (alist-get 'modeline demo-palette)
                        :foreground (alist-get 'modeline-ink demo-palette)
                        :box nil :weight 'normal))
  (demo-face 'mode-line-buffer-identification
             (alist-get 'foreground demo-palette) :weight 'bold)
  (demo-face 'bragi-prose (alist-get 'prose demo-palette))
  (demo-face 'bragi-prose-upright (alist-get 'prose demo-palette))
  (demo-face 'bragi-code (alist-get 'code demo-palette))
  (demo-face 'bragi-heading (alist-get 'heading demo-palette))
  (demo-face 'bragi-strong (alist-get 'strong demo-palette))
  (demo-face 'bragi-emphasis (alist-get 'emphasis demo-palette))
  (demo-face 'bragi-emphasis-upright (alist-get 'emphasis demo-palette))
  (demo-face 'bragi-link (alist-get 'link demo-palette))
  (dolist (pair '((font-lock-comment-face . comment)
                  (font-lock-doc-face . comment)
                  (font-lock-keyword-face . keyword)
                  (font-lock-builtin-face . keyword)
                  (font-lock-string-face . string)
                  (font-lock-function-name-face . function)
                  (font-lock-variable-name-face . variable)
                  (font-lock-type-face . type)
                  (font-lock-constant-face . constant)))
    (demo-face (car pair) (alist-get (cdr pair) demo-palette)
               :slant 'normal :weight 'normal)))

(defun demo-file (name)
  "Return the path of NAME, a file of the demonstration."
  (expand-file-name name demo-directory))

(defun demo-show (name)
  "Show NAME from its top, with point on the first line of code.

A docstring point is in is left as source, so the mode is turned off and
on again once point has moved: the pass that draws the buffer is then made
with point on a line that documents nothing."
  (switch-to-buffer (find-file-noselect (demo-file name)))
  (goto-char (point-min))
  (when (re-search-forward "^\\(?:def \\|class \\|public \\|(defun \\|package \\|defmodule \\)"
                           nil t)
    (goto-char (match-beginning 0)))
  (when bragi-mode
    (bragi-mode -1)
    (bragi-mode 1))
  (set-window-start nil (point-min))
  (message nil))

(defun demo-enter-docstring ()
  "Put point inside the docstring of the file, as a command moves it.

`goto-char' in a timer runs no `post-command-hook', and the hook is what
makes the mode show the source of the docstring point is in: the last
character of the move is a command, so the same thing happens here that
happens to a reader who types it."
  (let ((ranges (and (fboundp 'bragi--python-ranges)
                     (bragi--python-ranges (point-min) (point-max)))))
    (when ranges
      (goto-char (1+ (car (car (last ranges)))))
      (execute-kbd-macro (kbd "C-f")))))

(defun demo-leave-docstring ()
  "Take point out of the docstring, and draw the buffer again."
  (execute-kbd-macro (kbd "M->"))
  (set-window-start nil (point-min)))

(defun demo-mode (on)
  "Turn `bragi-mode' ON in the buffer, or off, and draw the buffer."
  (if on
    (bragi-mode 1)
    (bragi-mode -1))
  (set-window-start nil (point-min))
  (message nil))

(defconst demo-script
  '((0.0 demo-show "greeter.py")
    (1.5 demo-enter-docstring)
    (3.4 demo-leave-docstring)
    (4.6 demo-mode nil)
    (5.5 demo-mode t)
    (6.3 demo-show "Greeter.java")
    (8.1 demo-show "greeter.ex")
    (9.9 demo-show "bragi-demo.el"))
  "What the recording does, and when, in seconds from the start.

The steps are commands where a reader would run one, so the mode follows
point the way it does for the reader, and the last file is left on the
screen for a second and a half before the recording ends.")

(defun demo-schedule (step)
  "Run STEP, a (SECONDS FUNCTION ARGUMENTS...) row of `demo-script', later."
  (run-with-timer (car step) nil
                  (lambda ()
                    (apply (cadr step) (cddr step))
                    (message nil))))

(defun demo-record ()
  "Play `demo-script' in this frame, and leave it on the last file."
  (dolist (step demo-script)
    (demo-schedule step)))

(defun demo-lead ()
  "Return the seconds `record.sh' waits before it starts recording.

The frame has to be painted when the capture opens: a recording whose first
frame is the empty output of a compositor looks broken where it is embedded,
so the shell that records it waits the same number of seconds this does."
  (string-to-number (or (getenv "BRAGI_DEMO_LEAD") "2.5")))

;;; The frame.

(setq inhibit-startup-screen t
      initial-scratch-message nil
      ring-bell-function 'ignore
      use-dialog-box nil
      make-backup-files nil
      auto-save-default nil
      create-lockfiles nil
      frame-title-format "bragi.el  ·  %b")

(setq-default mode-line-format
              '("%e" mode-line-front-space
                " " mode-line-buffer-identification
                "   " mode-line-modes
                mode-line-end-spaces))

(tool-bar-mode -1)
(menu-bar-mode -1)
(scroll-bar-mode -1)
(blink-cursor-mode -1)

(load-theme 'modus-vivendi t)
(demo-paint)
;; The frame shows the first file from its first paint, and the script is
;; what moves it on: the capture then opens on a painted frame rather than on
;; the empty output the compositor draws before a client is there.
(demo-show "greeter.py")
(run-with-timer (demo-lead) nil #'demo-record)

(provide 'demo-init)

;;; init.el ends here
