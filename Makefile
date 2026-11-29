EMACS ?= emacs
LIBS = -L . -L test

.PHONY: all compile test lint clean

all: compile test

compile:
	$(EMACS) -Q --batch $(LIBS) -f batch-byte-compile bragi.el

test:
	$(EMACS) -Q --batch $(LIBS) -l test/bragi-test.el -f ert-run-tests-batch-and-exit

# A docstring that does not say what the function does is a docstring that
# lies; `checkdoc' is what reads them, and it is told to be strict.
lint:
	$(EMACS) -Q --batch $(LIBS) --eval "(progn \
	  (require 'checkdoc) \
	  (setq checkdoc-arguments-in-order-flag t) \
	  (checkdoc-file \"bragi.el\"))"

clean:
	rm -f *.elc test/*.elc
