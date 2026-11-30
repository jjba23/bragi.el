EMACS ?= emacs
LIBS = -L . -L test

# The package is one file per reader, and they are compiled in the order they
# require one another, so that a function a file calls is already known when
# the file is compiled.
SOURCES = bragi-core.el \
	  bragi-texinfo.el \
	  bragi-javadoc.el \
	  bragi-rust.el \
	  bragi-elisp.el \
	  bragi-python-doc.el \
	  bragi-python.el \
	  bragi-comments.el \
	  bragi.el

.PHONY: all compile test lint clean

all: compile test

compile:
	$(EMACS) -Q --batch $(LIBS) -f batch-byte-compile $(SOURCES)

test:
	$(EMACS) -Q --batch $(LIBS) -l test/bragi-test.el -f ert-run-tests-batch-and-exit

# The checks an archive runs before it takes a package: package-lint (the
# headers, the names, the requires) and checkdoc, strict, on every file of the
# package.  The first run needs the network to fetch the archive contents
# package-lint checks a dependency against; `scripts/lint.el' says why.
lint:
	$(EMACS) -Q --batch $(LIBS) -l scripts/lint.el

clean:
	rm -f *.elc test/*.elc
