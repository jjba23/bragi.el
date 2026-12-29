# The readers

Bragi knows ten syntaxes, and each one is a file of its own that answers
three questions: *where* is the documentation in a buffer, *what text* does
the source write of it, and *what Markdown* does that text read as.  The
answers are a row in `bragi--readers`, and the pass in
[How bragi works](how-it-works.md) asks only those three.

```mermaid
%%{init: {"theme": "base", "themeVariables": {"darkMode": true, "fontFamily": "monospace", "fontSize": "13px", "background": "#0d1117", "mainBkg": "#0d1117", "primaryColor": "#161b22", "primaryTextColor": "#c9d1d9", "primaryBorderColor": "#30363d", "secondaryColor": "#0d1117", "tertiaryColor": "#0d1117", "lineColor": "#8b949e", "textColor": "#c9d1d9", "edgeLabelBackground": "#0d1117", "clusterBkg": "#0d1117", "clusterBorder": "#30363d"}, "flowchart": {"wrappingWidth": 420, "nodeSpacing": 18, "rankSpacing": 26}}}%%
flowchart LR
    classDef pass fill:#0f1b12,stroke:#3fb950,stroke-width:2px,color:#7ee787
    classDef read fill:#0b1622,stroke:#58a6ff,stroke-width:2px,color:#79c0ff
    classDef ask fill:#161b22,stroke:#8b949e,stroke-width:1.5px,color:#c9d1d9

    subgraph canvas ["[ bragi :: the reader table ]"]
        L["bragi--language"] --> T{"a row of<br/>bragi--readers?"}
        T -- "jvm, scheme, rust, javascript,<br/>elixir, common-lisp, haskell,<br/>python, elisp" --> R1["ranges<br/>where the docstrings are"]
        T -- "yaml, nix, shell,<br/>dockerfile" --> R2["bragi-comments.el<br/>every comment is prose"]
        T -- no row --> R3["left as source"]
        R1 --> R4["text<br/>what the source writes"]
        R4 --> R5["markdown<br/>how that text is read"]
        R5 --> R6["bragi--normalize<br/>entities, fences, language"]
        R2 --> R6
    end

    class L,R6 pass
    class R1,R4,R5 read
    class T,R2,R3 ask
    style canvas fill:#0d1117,stroke:#30363d,stroke-width:2px,color:#c9d1d9
    linkStyle default stroke:#8b949e,stroke-width:1.5px
```

The three parts are separate on purpose: `bragi-python-doc.el` is about reST
and Google-style sections and knows nothing of buffers, and `bragi-python.el`
is about where a string is and knows nothing of reST.  A reader can be called
on its own, which is what most of the tests do.

## JVM: a Javadoc or KDoc comment

A Java or Kotlin file documents with `/** ... */`.  The range is found by
looking for every `/**` in the region and keeping only the ones `syntax-ppss`
says begin a comment at that position -- which is what keeps a `/**` inside a
string out of it.  In Kotlin a block comment nests, so `bragi--jvm-comment-end`
counts `/*` and `*/` and stops at the one that closes the comment it started;
in Java the first `*/` closes it, and that is one search.

The text is the comment with `/**`, the ` * ` gutter and `*/` taken off.  The
Markdown has, in this order: `<pre>` blocks turned into fenced code; the HTML
read as HTML (`<p>`, `<br>`, `<ul>`, `<li>`, `<code>`, `<table>` and its rows
into a Markdown table), in lower case only, so that a Java type parameter
`<B>` stays a type; the inline tags (`{@code x}`, `{@link Target label}`,
`{@literal}`, `{@inheritDoc}`); and the block tags into the sections an IDE
shows -- `@param`, `@return`, `@throws` first, then every other tag under its
own heading, with a description that wrapped onto the next line joined to the
tag above it.

## Scheme: a docstring and its Texinfo

A Scheme docstring is the first expression of a body: it follows the argument
list of a `define`, a `lambda` or a `define-syntax`, with only whitespace and
comments between them.  `bragi--scheme-docstring-p` asks the syntax tree of
the buffer whether the list a string sits in is one of those heads and whether
the string is the first form after the head and its arguments; `(define x
"value")` and the argument of a call are not docstrings, and are left alone.
A head is a row of `bragi--scheme-definition-heads`, which also says how many
forms the head writes before its body: one for a `define`, a
`define-syntax-rule` or a `lambda*`, and two for a Racket `define/contract`,
whose contract comes between its argument list and its body.  The text is the
string with its quotes off and its escapes read (`\n`, `\t`, `\x41;` and the
rest).

The reading is Texinfo when the text is written as Texinfo, and Scribble is
read with it: every `@def...` command of the manual begins a signature --
`@deffn` and `@defmethod`, `@deftypefn` and the `x` continuation each of them
has -- while `@itemize`, `@enumerate` and `@table` become a list, `@example`
and its neighbours a fenced block of Scheme, `@code`/`@var`/`@r`/`@emph` the
markup they stand for, and `@racket[f]` the code Scribble marks.  The
argument of a `@table` says what its names are -- `@code` and `@samp` mark
them as code, `@var` as variables -- and an `@itemx` is a second name for the
entry its `@item` opened.  A command split over two lines is joined before it
is read, and a command nobody knows is left as it is written, which is kinder
than guessing.

## Rust: a doc comment, as rustdoc reads it

A run of `///` lines documents the item below it and a run of `//!` the module
it is in; either run is one docstring, and `////` is a plain comment that
happens to begin with three slashes.  A block comment opens with `/**` or
`/*!` and loses its gutter like a Javadoc one.  A `///` written inside a
string or a block comment begins no doc comment, which is what the syntax
state at the mark says.

Rustdoc compiles more than it shows, and the reader hides what it hides: a
line of an example that begins with `# ` is scaffolding and is not shown, and
`##` is shown with one hash, so an example that needs a `use` or a `main` can
be written.  A link definition (`[`Foo`]: target`) is left to Markdown, which
knows to hide it, and an intra-doc link (`` [`Vec`] ``) is the code it names,
unless it points at the web, where the address is the link.

## JavaScript and TypeScript: a JSDoc comment

A JSDoc comment is the `/** ... */` a declaration is documented with.  It is
found the way a JVM one is, through the syntax state, so a `/**` written
inside a string, a regular expression or a template literal begins no comment;
a `/*` that is not followed by another star is a plain comment, which
`bragi-comments.el` reads.

What the comment says is read as Markdown with the at-tags of a signature
around it: `@param {Type} name` (and its `@arg`, `@argument` spellings, an
optional `[name=default]`, a `...rest`), `@returns {Type}` and `@throws
{Type}` become the bullets of a section, each parameter with its type;
`@example` becomes a fenced block of `js`, with the `<caption>` JSDoc allows
above it; `{@link Foo|label}` is the code it marks; a modifier such as
`@private` or `@static` is left out, because it is the signature's business;
and a tag nobody wrote a reader for still gets a section, so no `@tag` is
left standing in the prose.  A line of an example that begins with `@` is
code, not a tag.

## Elixir: the string an attribute is written with

An Elixir file does not document with a comment: it documents with an
attribute whose value is a string.  `@moduledoc` documents the module, `@doc`
the function or macro below it and `@typedoc` a type, and the string is a
heredoc, because a documentation is longer than a line.  A range is the
attribute and its string, so that the `@doc` a reader wrote is drawn with the
documentation it carries rather than left above it; a `@doc` written inside a
string or a comment documents nothing, and neither does `@doc false`.

The text is the string without its quotes, with the escapes Elixir reads
decoded (`\n`, `\t`, `\"` and the rest -- Markdown's own escapes are left to
Markdown) and with the indentation the lines share taken off, which is what
Elixir itself does with a heredoc.  What is left is Markdown, and ExDoc reads
the same dialect `gfm-view-mode` lays out: `##` headings, bullet lists, code
indented by four spaces with the `iex>` prompt of a session in it, and inline
code in backticks.  So the reader finds the string and hands its text over as
it is, which is the whole of what an Elixir docstring needs.

## Common Lisp: a string in the place the standard puts it

A Common Lisp definition documents itself with a string, and the place is
fixed by the form rather than by the reader: `defun`, `defmacro`,
`defgeneric`, `defmethod`, `deftype`, `define-compiler-macro`,
`define-setf-expander` and `defsetf` write it fourth, `defvar`,
`defparameter` and `defconstant` fourth as well -- after the value they give
the variable -- `defstruct` third, after the name, and
`define-modify-macro` fifth.  `bragi--common-lisp-docstrings` is that table,
and the reader looks the string up by walking the form to the element the
table names rather than by looking for a string.

A class, a condition, a package and a generic function document themselves
in the `(:documentation "...")` option instead, which is a form of the
definition; that option is read as the docstring, and the parenthesis it
closes itself with is the one that goes, while the parentheses that close
the form around it are code and stay after the prose.

The text is the string without its quotes, with the escapes read -- a
backslash quotes the character after it, and one before a newline continues
the line -- and with the indentation the lines share taken off.  What is
left is prose: the standard gives a Common Lisp docstring no markup, and
nothing here guesses at one.

## Haskell: a Haddock comment

A Haskell file documents itself with a comment, and Haddock is the tool that
reads it: `-- |` documents the declaration below it, `-- ^` the one above
it, and `{-| ... -}` and `{-^ ... -}` are the same two in a block.  A run of
`--` lines is one doc comment, and it stops at the first line that is not a
`--` comment, including one that begins another `-- |` or `-- ^`.

The text loses the marker that made it documentation -- the `|` or the `^`,
and the `--` of every line under it, or the delimiters of the block.  What
is left is Haddock's markup, which is close to Markdown and not it:
`'identifier'`, `"string"` and `@monospaced@` become the code they name, and
a `>>> expression` example -- with its result under it -- or a line of
`> code` is fenced as the Haskell it is.  Haddock's `/emphasis/` and
`__bold__` are left as they are written: a slash is a slash in a URL as
well, and a rendering that guessed wrong would be worse than one that did
not guess.

## Python: a docstring, and the reST in it

A Python docstring is the first statement of a module, a function, a class or
a method, and only one of the statements of a file is that.  The range is
found by reading the buffer through its quotes and its comments -- a string is
skipped in one go, and a `#` comment to the end of its line -- and asking
where the expression is: the first string of a module has no code above it,
and a string under the header of a `def` or a `class` is that body's first
statement; a string after the header's colon on the same line is too.  Python
joins the string literals written against each other into the one value, and a
long one is wrapped in parentheses -- after the header's colon or on lines of
its own -- so the expression is all those literals and the parentheses around
them.  A `b` or `f` string is not documentation, and neither is a string an
operator follows.

```mermaid
%%{init: {"theme": "base", "themeVariables": {"darkMode": true, "fontFamily": "monospace", "fontSize": "13px", "background": "#0d1117", "mainBkg": "#0d1117", "primaryColor": "#161b22", "primaryTextColor": "#c9d1d9", "primaryBorderColor": "#30363d", "secondaryColor": "#0d1117", "tertiaryColor": "#0d1117", "lineColor": "#8b949e", "textColor": "#c9d1d9", "edgeLabelBackground": "#0d1117", "clusterBkg": "#0d1117", "clusterBorder": "#30363d"}, "flowchart": {"wrappingWidth": 420, "nodeSpacing": 18, "rankSpacing": 26}}}%%
flowchart TD
    classDef pass fill:#0f1b12,stroke:#3fb950,stroke-width:2px,color:#7ee787
    classDef read fill:#0b1622,stroke:#58a6ff,stroke-width:2px,color:#58a6ff
    classDef ask fill:#161b22,stroke:#8b949e,stroke-width:1.5px,color:#c9d1d9
    classDef skip fill:#1a0b0b,stroke:#f85149,stroke-width:2px,color:#ffa198

    subgraph canvas ["[ bragi :: a Python string, or not ]"]
        A["a quote in the buffer"] --> B["bragi--python-docstring-range"]
        B --> C{"is every string<br/>a str literal?"}
        C -- "no: b or f" --> Z["a value, or an argument"]
        C -- yes --> D{"what does the<br/>code above open?"}
        D -- "nothing" --> OK["the module's docstring"]
        D -- "a def or class header" --> OK
        D -- "a statement that ends in :<br/>but is no def" --> Z
        D -- "code that ends otherwise" --> Z
        D -- "a blank line or a comment" --> MORE["keep going up,<br/>bracket by bracket"]
        MORE --> D
    end

    class A,B,D,MORE pass
    class OK read
    class C ask
    class Z skip
    style canvas fill:#0d1117,stroke:#30363d,stroke-width:2px,color:#c9d1d9
    linkStyle default stroke:#8b949e,stroke-width:1.5px
```

The code above a string is read from the nearest line that is neither blank
nor a comment: a line that ends in a colon opens a block -- a comment written
after the colon is no part of the header, and a bracket written in that comment
is not counted -- and its header is gathered over as many lines as its brackets
need, up to a hundred, so that a `def` written over four lines is still one
header.  A line that ends otherwise opens nothing, and the string under it is
a value.  A comment after a `def` or a `class` line does not stop it being a
header.

The text is each string of the expression without its prefix and quotes, with
its escapes read unless that string is raw; the pieces are joined in the order
they are written, and the indentation the lines share with the code around
them is taken off.  The reading is reST, the Google style or the NumPy style -- its
`:param x:`, `:type x:`, `:return:`, `:rtype:` and `:raises:` fields, or its
`Args:`, `Returns:` and `Raises:` sections -- and all three become the
headings and bullets an IDE shows.  A role such as `:class:`~foo.Bar`` is the
code it marks, ``double backticks`` are an inline literal, `the docs <url>`_
is a link, and a doctest is fenced as a `pycon` session, because Markdown
would read its `>` as a quotation.

## Emacs Lisp: the string the reader sees

Only a definition has a docstring, and it is the string that opens the body of
the form: `defun`, `defmacro`, `defcustom`, `defface`, `define-minor-mode`
and the forms beside them, at the element each one writes it at
(`bragi--elisp-forms`).  A `defvar`, a `defvar-local` and a `defconst` write
their value third and their docstring fourth, so a string written third is
still the value: `(defvar w "a value")` documents nothing.  A `defvar-keymap`
writes its documentation in the value of its `:doc` keyword, and that range is
the keyword and the string it names.  A string that is a value is not a
docstring, and neither is a string in a call.

The text is the string as the Emacs reader reads it: its escapes decoded,
`\[next-line]` shown as the key that runs the command and `\{map}` as the keys
the map holds, and `‘foo’` or `` `foo' `` read as the code they quote.

## Comments: the prose that is not documentation

A comment that is not documentation is read with the same reader, in the
syntax of the language it is written in: a `//` or `/* */` run in a JVM,
Rust or JavaScript file is read the way that language's documentation is, and
a `;` run or a `#` run is read as the prose it is, where `@` is an ordinary
character.

A run is the line comments written one after another at the start of their
lines -- replacing them one at a time would lose the paragraph they make
together -- and a comment that follows code on its line is left alone.  A
Scheme or Emacs Lisp line of three semicolons is the section heading it
writes; a `;;;###autoload` cookie, a shebang and a coding cookie are
directives and are left out.

YAML, Nix, a shell script and a Dockerfile write comments and no docstring, so
their comments are all that is read there: the `#` run each writes and the
`/* ... */` a Nix file has.  A `#` that a YAML literal block or a shell
here-document holds is the text of a string, and a syntax table cannot tell it
from a comment, so a buffer a tree-sitter parser reads is asked its parse tree
before a mark is believed: the node the mark begins, and the nearest named
node above it, has to say `comment`.
