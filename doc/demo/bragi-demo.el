;;; bragi-demo.el --- The skald at the door  -*- lexical-binding: t -*-

;; SPDX-License-Identifier: MIT
;; Copyright © Josep Bigorra <jjbigorra@gmail.com>

;;; Commentary:

;; The file the README's recording opens: a greeting whose docstring is the
;; documentation bragi draws, so that there is something to draw.

;;; Code:

;;; The verse

(defvar bragi-demo-hall "Valhöll"
  "The hall the verses are said in.")

(defun bragi-greet (name &optional hall)
  "Say one verse to NAME, in HALL.

NAME is who the verse is for, and HALL is where it is said -- the hall of
the gods when it is nil, and `bragi-demo-hall' when it is not named.  A
name with no verse of its own is answered with the hall's.

The command is bound to \\[bragi-greet] in a buffer that reads its
docstrings, and `bragi-greet' is what the key runs."
  (format "Hail, %s! Welcome to %s." name (or hall bragi-demo-hall)))

(provide 'bragi-demo)
;;; bragi-demo.el ends here
