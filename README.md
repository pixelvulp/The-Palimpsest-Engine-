# The Palimpsest Engine

An archival system that preserves **versions of forgetting**. Nothing
inscribed here is ever truly lost: every document is a palimpsest — a
surface of living text over a ledger of deeds — where every erasure
leaves a **spectral trace** rendered as ghost typography, and where the
archivist narrates what was erased, and when. What was struck out can
always be pressed back: **recovery is one rite away**.

Written entirely in **archive**, a self-hosted programming language,
and **Ada** ([pixelvulp/Ada](https://github.com/pixelvulp/Ada)) — the
self-hosting language that compiles herself to native x86-64 ELF. The
archive interpreter — tokenizer, reader, evaluator, environments — is
itself written in archive (`archive/inter.arc`); the only layer beneath
is a small bootstrap seed (`tools/seed.ada`, written in Ada) that wakes
the self-hosted interpreter up, the way a palimpsest needs one page of
vellum beneath every layer of ink. A language that preserves versions
of forgetting deserves a seed grown in a language that compiles
itself.

```
                ┌────────────────────────────────────────────┐
   Ada seed     │  tools/seed.ada — the seed: primitives only │
                └─────────────────┬──────────────────────────┘
                                  ▼  wakes up
                ┌────────────────────────────────────────────┐
 archive in     │  archive/inter.arc — reader + evaluator,   │
 archive        │  written in archive itself                 │
                └─────────────────┬──────────────────────────┘
                                  ▼  loads
                ┌────────────────────────────────────────────┐
 archive        │  archive/core.arc — the first library      │
 library        └─────────────────┬──────────────────────────┘
                                  ▼  runs
                ┌────────────────────────────────────────────┐
 the engine     │  palimpsest/main.arc — layers, ghosts,     │
                │  peel, recover, the archivist's narration  │
                └────────────────────────────────────────────┘
```

## Quick start

```sh
./palimpsest.sh                 # start the engine (self-hosted mode)
./palimpsest.sh my_ledger.pal   # or reopen a sealed ledger
```

Then:

```
surface> scribe To forgive is to set a prisoner free
surface> erase prisoner
  the archivist traces the gap where "prisoner" stood —
  struck out at era 1728957293841. the vellum remembers.
surface> surface
  To forgive is to set a (prisoner) free
surface> recover prisoner
  "recovered," the archivist murmurs, pressing "prisoner" back into the weave.
```

## The rites of the archive

| rite | effect |
|---|---|
| `scribe <text>` | inscribe text across the surface; the old surface sinks beneath (deed: *inscribed*) |
| `erase <text>` | strike the first occurrence of text from the surface; it lingers as a ghost (deed: *obliterated*) |
| `recover [text]` | press the latest ghost — or a named one — back into the weave (deed: *restored*) |
| `peel [n]` | peel back n deeds and see the vellum as it stood; `peel 0` returns you to the present |
| `ghosts` | list every spectral fragment held beneath the surface, with the era each was struck |
| `narrate` | the archivist recounts the full ledger, deed by deed |
| `surface` | show the surface as it stands, ghosts included |
| `save <file>` | seal the ledger into a `.pal` file |
| `open <file>` | unseal a ledger from a file |
| `plain` | toggle ghost typography between ANSI dim+strikethrough and plain `(marks)` |
| `colophon` | this tablet of instructions |
| `quit` | close the archive |

**Ghost typography.** On a terminal, erased characters are rendered in
dim, struck-through ink (`\e[2;9m`); in plain mode (non-tty, or after
the `plain` rite) they appear as `(erased)`. Ghosts are real positions
in the vellum, not decorations: `recover` finds them where they fell.

**The ledger is the truth.** The visible surface is only a consequence
of replaying the ledger of deeds — so peeling is lossless: `peel 1`
after an erasure shows the exact prior state, `peel 0` returns, and
`narrate` recounts every inscription, obliteration and restoration
with its era stamp. Writing on a peeled layer is refused: you must
return to the present first.

**Sealed ledgers.** `save` writes a compact deed format:

```
palimpsest|1|3
S|1728957293841|To forgive is to set a prisoner free
E|1728957312007|prisoner|23,24,25,26,27,28,29,30
R|1728957391002|prisoner|23,24,25,26,27,28,29,30
```

## The archive language

`archive` is a small, thematically-shaped Lisp:

- **marginalia** — comments: `;; this is a note`
- **`stratum`** — a named layer of meaning: `(stratum x 5)`
- **`deed`** — a named act: `(deed name (params...) body...)`
- **`fn`** — an unwritten (anonymous) deed: `(fn (x) (* x x))`
- **`if`, `do`, `let`, `while`, `and`, `or`, `quote`** — the usual forms
- **values** — numbers, strings (`"..."` with `\n \t \r \e \" \\` escapes),
  lists, tables (`dict`), `true`/`false`/`nil` (only `false` and `nil` are
  falsy); `deed`/`stratum` bind into the current frame; `push`, `put`,
  `set-nth` reshape in place and return the reshaped value.

Primitive deeds supplied by the seed (the only non-archive code):
arithmetic `+ - * / %`, comparisons `= != < > <= >=`, `not`,
list deeds `list cons head tail len nth push set-nth slice`,
string deeds `cat str-len sub split find upper lower trim num->str str->num`,
table deeds `dict get put has keys`,
console and world `print whisper read-line slurp spit era argv
entry-args root-env apply-fn type is-tty error`.

## Running archive programs

```sh
./arc program.arc              # self-hosted: archive-on-archive
./arc --fast program.arc       # direct on the bootstrap seed
tools/seed --self archive/inter.arc program.arc  # the full chain, explicit
```

The self-hosted mode is the honest one: `tools/seed` only provides
primitives and evaluates `archive/inter.arc`, which then builds its own
global environment, loads `archive/core.arc` into it, and evaluates
your program *with the archive interpreter that is itself running on
the seed*.

## Tests

```sh
./tests/run_tests.sh
```

Checks the language (recursion, closures, `while`, `let`, string and
table deeds, the core library) in both direct and self-hosted modes,
and drives the engine end-to-end: erasure narration, ghost rendering,
peeling, recovery, and the seal/unseal roundtrip.

## Layout

```
tools/seed.ada        bootstrap seed (Ada; compiled by tools/build.sh)
tools/build.sh        builds tools/seed with the Ada compiler
archive/inter.arc     the archive interpreter, in archive
archive/core.arc      the first library, in archive
palimpsest/main.arc   the Palimpsest Engine, in archive
tests/                language checks + engine sessions
arc, palimpsest.sh    runners
```

Requires the **Ada** compiler ([pixelvulp/Ada](https://github.com/pixelvulp/Ada))
to build the seed once — clone it, `make`, and either put its `./ada` on
`PATH`, set `$ADA` to it, or leave the checkout at `../Ada` — `./arc`
builds the seed automatically on first run. Everything above the seed
is archive, and the seed itself is Ada: the whole stack is two
self-hosted languages, nothing else.
