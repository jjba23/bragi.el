# Customizing bragi

Everything a reader is likely to want to change is a customization, in one of
three groups under `bragi`: what is read (`bragi-reading`), where it is on
(`bragi-modes`), and how it looks (`bragi-faces`).  `M-x customize-group RET
bragi RET` gathers the three, and `M-x customize-group RET bragi-faces RET` is
the one to open when what bothers you is the look.

```mermaid
%%{init: {"theme": "base", "themeVariables": {"darkMode": true, "fontFamily": "monospace", "fontSize": "13px", "background": "#0d1117", "mainBkg": "#0d1117", "primaryColor": "#161b22", "primaryTextColor": "#c9d1d9", "primaryBorderColor": "#30363d", "secondaryColor": "#0d1117", "tertiaryColor": "#0d1117", "lineColor": "#8b949e", "textColor": "#c9d1d9", "edgeLabelBackground": "#0d1117", "clusterBkg": "#0d1117", "clusterBorder": "#30363d"}, "flowchart": {"wrappingWidth": 420, "nodeSpacing": 18, "rankSpacing": 26}}}%%
flowchart TD
    classDef ask fill:#161b22,stroke:#8b949e,stroke-width:1.5px,color:#c9d1d9
    classDef read fill:#0b1622,stroke:#58a6ff,stroke-width:2px,color:#79c0ff
    classDef mode fill:#0f1b12,stroke:#3fb950,stroke-width:2px,color:#7ee787
    classDef look fill:#160b22,stroke:#bc8cff,stroke-width:2px,color:#d2a8ff
    classDef cost fill:#1a1500,stroke:#d29922,stroke-width:2px,color:#e3b341

    subgraph canvas ["[ bragi :: which knob ]"]
        Q{"what do you want<br/>to change?"}
        Q -- "which syntaxes are read" --> A["bragi-languages<br/>bragi-comments<br/>bragi-comment-languages"]
        Q -- "which modes turn it on" --> B["bragi-mode-hooks<br/>or one add-hook"]
        Q -- "how a docstring looks" --> C["bragi-prose-italic<br/>and the six faces<br/>it draws the prose with"]
        Q -- "what a pass costs" --> D["bragi-max-size<br/>bragi-cache-size"]
    end

    class Q ask
    class A read
    class B mode
    class C look
    class D cost
    style canvas fill:#0d1117,stroke:#30363d,stroke-width:2px,color:#c9d1d9
    linkStyle default stroke:#8b949e,stroke-width:1.5px
```

## What is read

| variable                  | default                                              | what it says                                        |
|---------------------------+------------------------------------------------------+-----------------------------------------------------|
| `bragi-languages`         | `(jvm scheme rust javascript elixir common-lisp haskell elisp python)` | which syntaxes have their docstrings read |
| `bragi-comments`          | `t`                                                  | whether ordinary comments are read as well          |
| `bragi-comment-languages` | `(jvm scheme rust javascript elixir common-lisp haskell yaml nix shell dockerfile elisp python)` | in which languages a comment is read |

A language left out of `bragi-languages` is left as source, and its comments
are still read if `bragi-comments` says so and the language is in
`bragi-comment-languages`.  YAML, Nix, a shell script and a Dockerfile are in
the second list alone, because they write comments and no docstring.

```elisp
;; Only Python and Emacs Lisp docstrings
(setq bragi-languages '(python elisp))

;; Comments too, but only in Python and a shell script
(setq bragi-comment-languages '(python shell))

;; Comments not at all: docstrings only
(setq bragi-comments nil)
```

## Where it is on

`bragi-mode-hooks` is the list of mode hooks the mode turns itself on in --
the modes of every language above, classic and tree-sitter alike.  Leave one
out and its buffers are left as source; add one and it is turned on there.

```elisp
;; A mode this package already reads, dropped:
(setq bragi-mode-hooks (remove 'python-mode-hook bragi-mode-hooks))

;; A major mode of your own: the one line every entry in that list is
(add-hook 'my-mode-hook #'bragi-mode)
```

The second line is also the answer for a mode whose *language* bragi knows
but whose hook is not listed.  A language it does not know has no reader, and
turning the mode on in it draws nothing: adding a syntax is a file for it and
a row in `bragi--readers`, as [The readers](readers.md) describes.

Two more ways to say where it is off:

```text
;; this buffer only
M-x bragi-mode
```

```elisp
;; one project, in its .dir-locals.el -- Emacs asks once whether the value
;; is safe, and remembers the answer
((nil . ((bragi-comments . nil))))
```

## How it looks

Six faces, each inheriting one the theme already paints, so a rendered
docstring changes with the theme like the text around it, and two more the
prose is drawn with when it is not italic:

| face                     | inherits                            | it is                    |
|--------------------------+-------------------------------------+--------------------------|
| `bragi-prose`            | `(variable-pitch italic)`           | the prose of every docstring |
| `bragi-prose-upright`    | `bragi-prose`, `:slant normal`      | the same prose when `bragi-prose-italic` is nil |
| `bragi-code`             | `fixed-pitch`                       | code, signatures, inline code |
| `bragi-heading`          | `(variable-pitch font-lock-function-name-face)` and bold | a heading |
| `bragi-strong`           | `(variable-pitch bold)`, upright    | `**strong**` text        |
| `bragi-emphasis`         | `(variable-pitch italic bold)`      | `*emphasised*` text      |
| `bragi-emphasis-upright` | `bragi-emphasis`, `:slant normal`   | the same emphasis when `bragi-prose-italic` is nil |
| `bragi-link`             | `(variable-pitch link)`             | a link                   |

The layout -- bullets, fenced blocks, tables, the blank line between two
paragraphs -- is `gfm-view-mode`'s, and the faces restyle what it lays out.

The prose is italic because a docstring is a quotation of the code, and that
is the one choice a reader most often wants back, so it is a variable of its
own rather than a face to describe again:

```elisp
;; The prose upright, the emphasis marked by weight alone
(setq bragi-prose-italic nil)
```

With it nil the prose is drawn in `bragi-prose-upright` and `*emphasised*`
text in `bragi-emphasis-upright`; a `**strong**` word, a heading and a piece
of code are upright in either case.  Both upright faces are written as their
sloped face and one attribute, so a theme that repaints `bragi-prose` or
`bragi-emphasis` repaints them with it, and a reader who wants the upright
prose to look like something else of their own describes that one face:

```elisp
;; Upright prose, and an emphasis that is underlined rather than sloped
(custom-set-faces
 '(bragi-prose-upright ((t :inherit variable-pitch)))
 '(bragi-emphasis-upright ((t :inherit (variable-pitch bold) :underline t))))
```

Setting the variable draws every buffer `bragi-mode` is on in again, because
a rendering keeps the faces it was made with.  `M-x bragi-refresh` is the same
by hand, and it is what a reader needs after changing something else that is
read at drawing time -- the languages, say -- or after adding to the cache
from a Lisp form of their own.  A face changed with `M-x customize-face RET
bragi-prose RET` needs none of it: a face is resolved when the text is drawn
on the screen, not when the rendering is made.

Nothing here is a colour of its own: a theme that sets `variable-pitch`,
`fixed-pitch` or `link` moves every face with it.

## What a pass costs

| variable          | default | what it says                                                     |
|-------------------+---------+------------------------------------------------------------------+
| `bragi-max-size`  | `20000` | largest docstring, in characters, that is rendered; a larger one is left as source |
| `bragi-cache-size`| `512`   | how many rendered docstrings are kept, the oldest eighth forgotten when it is full |

A file with more docstrings than the cache holds renders what does not fit on
the first pass and looks the rest up from then on, so the default holds a
large module -- a hundred docstrings and more.  A project that reads thousands
of docstrings in one session, or one whose comments change under a formatter,
is what a larger cache is for.

`bragi-max-size` is a limit on the one thing a reader can do that is not
linear in the line: laying out a document.  A docstring of more than twenty
thousand characters is a generated file's header or a copy of an RFC, and
leaving it as source is the right answer more often than drawing it.

## Where the rest is written down

- [How bragi works](how-it-works.md) -- the pass, the cache, the overlays.
- [The readers](readers.md) -- how each syntax is read, and what it does with
  the corners of it.
- `M-x customize-group RET bragi RET` -- the same three groups, as a buffer.
- `M-x bragi-refresh` -- draw every buffer again, after a change of a
  variable that decides what is drawn.
- `M-x describe-variable`, `M-x describe-face` -- the docstring of any one of
  them, which is where the details of one option live.
