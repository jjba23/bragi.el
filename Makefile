EMACS ?= emacs
LIBS = -L . -L test

.PHONY: all compile test lint clean

all: compile test

compile:
	$(EMACS) -Q --batch $(LIBS) -f batch-byte-compile bragi.el

test:
	$(EMACS) -Q --batch $(LIBS) -l test/bragi-test.el -f ert-run-tests-batch-and-exit

# The checks an archive runs before it takes a package: package-lint (the
# headers, the names, the requires) and checkdoc, strict.  The first run
# needs the network to fetch the archive contents package-lint checks a
# dependency against; `scripts/lint.el' says why.
lint:
	$(EMACS) -Q --batch $(LIBS) -l scripts/lint.el

clean:
	rm -f *.elc test/*.elc
