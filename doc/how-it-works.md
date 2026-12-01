# How bragi works

A docstring is read once per text and drawn as an overlay, so what an editor
shows is the documentation and what a save writes is still the source.  These
pages are the map of that: the pass that finds a docstring, the reader that
turns its syntax into Markdown, the cache that keeps the layout, and the two
things that decide what a reader sees at any moment -- where point is, and
what the last pass drew.

The diagrams are drawn on their own canvas, in colours of their own, so they
read the same whatever theme the viewer uses: green for what every pass does,
blue for a reader, amber for the cache, violet for what is drawn, and red for
what is left as source.

| page                                        | what it answers                                            |
|---------------------------------------------+------------------------------------------------------------|
| this one                                    | the pass, the cache, the overlays, and what a pass costs   |
| [The readers](readers.md)                   | how each syntax -- Javadoc, Texinfo, Rust, JSDoc, Python, Emacs Lisp, comments -- is read |
| [Customizing](customizing.md)               | what a reader can change, and where to change it           |

## One pass over a buffer

`jit-lock` calls `bragi--fontify` with the region it is fontifying, and that
pass is the whole of the work: find the ranges the buffer's syntax puts a
docstring or a comment on, draw each of them, and remove the overlays the
pass did not draw -- a comment edited back to a plain one, or a string edited
out of the body of a definition, is no docstring any more.

```mermaid
%%{init: {"theme": "base", "themeVariables": {"darkMode": true, "fontFamily": "monospace", "fontSize": "13px", "background": "#0d1117", "mainBkg": "#0d1117", "primaryColor": "#161b22", "primaryTextColor": "#c9d1d9", "primaryBorderColor": "#30363d", "secondaryColor": "#0d1117", "tertiaryColor": "#0d1117", "lineColor": "#8b949e", "textColor": "#c9d1d9", "edgeLabelBackground": "#0d1117", "clusterBkg": "#0d1117", "clusterBorder": "#30363d"}, "flowchart": {"wrappingWidth": 380, "nodeSpacing": 18, "rankSpacing": 26}}}%%
flowchart TD
    classDef pass fill:#0f1b12,stroke:#3fb950,stroke-width:2px,color:#7ee787
    classDef read fill:#0b1622,stroke:#58a6ff,stroke-width:2px,color:#79c0ff
    classDef cache fill:#1a1500,stroke:#d29922,stroke-width:2px,color:#e3b341
    classDef draw fill:#160b22,stroke:#bc8cff,stroke-width:2px,color:#d2a8ff
    classDef skip fill:#1a0b0b,stroke:#f85149,stroke-width:2px,color:#ffa198

    subgraph canvas ["[ bragi :: one fontification pass ]"]
        A["jit-lock asks about beg..end"] --> B["bragi--fontify<br/>with-silent-modifications"]
        B --> C{"bragi--language<br/>this buffer"}
        C -- "a syntax it reads" --> D["reader ranges<br/>bragi--readers row"]
        C -- "a @-comment language" --> E["comment runs<br/>bragi--comment-ranges"]
        D --> F["bragi--draw, one range at a time"]
        E --> F
        F --> G{"point inside,<br/>too large, or not<br/>whole lines?"}
        G -- yes --> H["left as source"]
        G -- no --> I["reader text<br/>then bragi--normalize"]
        I --> J["bragi--display<br/>the cache"]
        J --> K["a display string<br/>in an overlay"]
        B --> L["bragi--clear-stale<br/>what this pass did not draw"]
    end

    class A,B,L pass
    class C,D,E read
    class J cache
    class K draw
    class G,H skip
    style canvas fill:#0d1117,stroke:#30363d,stroke-width:2px,color:#c9d1d9
    linkStyle default stroke:#8b949e,stroke-width:1.5px
```

The pass cannot end a fontification: a docstring whose text cannot be read is
left as source and the ones around it are drawn, and an error thrown out of
the pass is reported -- once per message, so that the same failure on every
pass over the same docstring is one line and a failure that says something
else is a line of its own.  `bragi--report` is what says it, and
`bragi--reported` is the buffer-local table of what has been said.

The language of the buffer is asked once, at the top of the pass, and handed
to every docstring and comment the region holds: a buffer has one syntax, so
asking `bragi--language` -- a walk of the major modes this package knows --
once per docstring would be the same answer arrived at a thousand times.
`bragi--draw`, `bragi--comment-ranges` and `bragi--comment-text` take it as
an optional argument, and work it out themselves for a caller that has not
asked.

## One docstring, from source to overlay

A docstring is a range of the buffer, and what is drawn for it is a string
that was made from the text of that range: the reader answers what text the
syntax writes, `bragi--normalize` turns it into Markdown, and the Markdown is
laid out once by `markdown-mode` and then asked for by its text.

```mermaid
%%{init: {"theme": "base", "themeVariables": {"darkMode": true, "fontFamily": "monospace", "fontSize": "13px", "background": "#0d1117", "mainBkg": "#0d1117", "primaryColor": "#161b22", "primaryTextColor": "#c9d1d9", "primaryBorderColor": "#30363d", "secondaryColor": "#0d1117", "tertiaryColor": "#0d1117", "lineColor": "#8b949e", "textColor": "#c9d1d9", "edgeLabelBackground": "#0d1117", "clusterBkg": "#0d1117", "clusterBorder": "#30363d", "actorBkg": "#161b22", "actorBorder": "#58a6ff", "actorTextColor": "#79c0ff", "actorLineColor": "#30363d", "signalColor": "#3fb950", "signalTextColor": "#c9d1d9", "labelBoxBkgColor": "#161b22", "labelBoxBorderColor": "#30363d", "labelTextColor": "#c9d1d9", "loopTextColor": "#7ee787", "noteBkgColor": "#1a1500", "noteBorderColor": "#d29922", "noteTextColor": "#e3b341", "activationBkgColor": "#0f1b12", "activationBorderColor": "#3fb950"}}}%%
sequenceDiagram
    participant E as jit-lock
    participant B as bragi--draw
    participant R as reader
    participant N as bragi--normalize
    participant C as cache
    participant M as markdown-mode
    participant O as overlay

    E->>B: a range of the buffer
    B->>R: text of beg..end
    R-->>B: the docstring, without its syntax
    B->>N: text, language
    N-->>B: Markdown
    B->>C: lookup (language slant . text)
    alt the text was read before
        C-->>B: the display string it kept
    else the text is new
        B->>M: gfm-view-mode, font-lock, bragi--restyle
        M-->>B: a propertized string
        B->>C: put (language slant . text)
    end
    B->>O: display, bragi-generation
    Note over O: point inside it shows the source
```

## The cache: one layout per text

The rendering is a pure function of the text, the language it was read in,
and the slant the prose is drawn with, so the cache is keyed by exactly that:
`(language bragi-prose-italic . text)`.  Ten Python functions documented the
same way render once, and a file whose comments did not change costs a lookup
per docstring on every pass.  The slant is part of the key rather than a
reason to empty the cache, so a `let` binding of `bragi-prose-italic` -- which
draws with the value it binds and moves nothing -- leaves a rendering of its
own behind rather than a rendering that would be handed to a pass that draws
sloped.

```mermaid
%%{init: {"theme": "base", "themeVariables": {"darkMode": true, "fontFamily": "monospace", "fontSize": "13px", "background": "#0d1117", "mainBkg": "#0d1117", "primaryColor": "#161b22", "primaryTextColor": "#c9d1d9", "primaryBorderColor": "#30363d", "secondaryColor": "#0d1117", "tertiaryColor": "#0d1117", "lineColor": "#8b949e", "textColor": "#c9d1d9", "edgeLabelBackground": "#0d1117", "clusterBkg": "#0d1117", "clusterBorder": "#30363d"}, "flowchart": {"wrappingWidth": 380, "nodeSpacing": 18, "rankSpacing": 26}}}%%
flowchart LR
    classDef pass fill:#0f1b12,stroke:#3fb950,stroke-width:2px,color:#7ee787
    classDef read fill:#0b1622,stroke:#58a6ff,stroke-width:2px,color:#79c0ff
    classDef cache fill:#1a1500,stroke:#d29922,stroke-width:2px,color:#e3b341
    classDef draw fill:#160b22,stroke:#bc8cff,stroke-width:2px,color:#d2a8ff
    classDef skip fill:#1a0b0b,stroke:#f85149,stroke-width:2px,color:#ffa198

    subgraph canvas ["[ bragi :: the cache ]"]
        K["(language slant . text)"] --> H{"in the cache?"}
        H -- yes --> R["the string it kept"]
        H -- no --> P["bragi--render-string"]
        P --> F{"the cache is full?"}
        F -- yes --> V["forget the oldest eighth"]
        F -- no --> S["put"]
        V --> S
        S --> R
        R --> D["an overlay, and the generation<br/>the pass drew it with"]
    end

    class K,H,R,D pass
    class P read
    class F,V,S cache
    style canvas fill:#0d1117,stroke:#30363d,stroke-width:2px,color:#c9d1d9
    linkStyle default stroke:#8b949e,stroke-width:1.5px
```

The cache has a size -- `bragi-cache-size`, 512 by default -- so it must
forget, and forgetting the oldest eighth at once is what keeps a pass over a
file with more docstrings than the cache holds from shifting a queue entry by
entry.  The newest key is pushed to the front of the order, which is constant
time -- what a put has to be -- and the ones that go are the ones at the back.
A docstring larger than `bragi-max-size` (20000 characters) is never read at
all: a documentation comment is not a place where a layout pass should be
allowed to take a noticeable amount of time.

## Drawing again, and drawing nothing

A pass is asked about a region, and every overlay it finds there that it did
not draw itself is removed once the pass is done -- `bragi-generation` is the
number a pass is given, and an overlay carries the number of the pass that
drew it.  An overlay whose docstring says what it said last time keeps the
overlay it had: showing the same string again would be the same string in a
new overlay.

```mermaid
%%{init: {"theme": "base", "themeVariables": {"darkMode": true, "fontFamily": "monospace", "fontSize": "13px", "background": "#0d1117", "mainBkg": "#0d1117", "primaryColor": "#161b22", "primaryTextColor": "#c9d1d9", "primaryBorderColor": "#30363d", "secondaryColor": "#0d1117", "tertiaryColor": "#0d1117", "lineColor": "#8b949e", "textColor": "#c9d1d9", "edgeLabelBackground": "#0d1117", "clusterBkg": "#0d1117", "clusterBorder": "#30363d", "noteBkgColor": "#1a1500", "noteBorderColor": "#d29922", "noteTextColor": "#e3b341"}}}%%
stateDiagram-v2
    direction LR
    [*] --> Drawn: a pass draws the docstring
    Drawn --> Source: point enters it
    Source --> Drawn: point leaves it
    Drawn --> Gone: the text is no longer a docstring
    Gone --> [*]
    note right of Source
        the overlay is removed and the
        source shows until point leaves
    end note
    note right of Drawn
        an overlay with a display string,
        and the pass number it was drawn by
    end note
```

Point is followed by `post-command-hook`, not by the pass: `bragi--follow`
asks `bragi--range-at-point` what docstring point is in, removes that
overlay, and draws the one it left.  `bragi--open` holds the two markers of
the range it is showing, so the answer is the same across the commands inside
a docstring.

A rendering is kept with the faces it was made with, so a change to what is
drawn -- the slant of the prose, `bragi-prose-italic` -- is a change to every
rendering already in the cache.  `bragi-refresh` is that answer: it empties
the cache, removes the overlays it can find in every buffer the mode is on
in, and asks font-lock for the buffers again.  Nothing less would do, since a
pass over an unchanged buffer is a lookup that would otherwise hand back the
rendering made before the change.  A face a reader changed is the exception:
the face of a run is resolved when the text is drawn on the screen, so
`M-x customize-face` needs no refresh at all.

## What a pass costs

Every reader is linear in the text it reads: a pass over a buffer looks at
the lines the syntax puts a docstring on and skips the rest in one go, and a
line is read for what it is before it is ever copied.  A docstring is read
once and looked up after that, so what a pass costs is what its text takes to
read the first time and a hash lookup per docstring afterwards.

Over the machine's own sources -- six thousand Python files and thirty-eight
thousand docstrings, four hundred Emacs Lisp files with sixteen thousand
docstrings and twenty-seven thousand comments besides -- reading and laying
out every one of them costs about three and a half milliseconds a Python file
and twenty a Lisp one.

The two knobs that move a cost are `bragi-max-size`, which says what a
docstring may take before it is left as source, and `bragi-cache-size`, which
says how many layouts are remembered.  [Customizing](customizing.md) has the
rest.
