# selection-first.el

A selection-first modal editor for Emacs 31, backed by an ordered, single-buffer SelectionSet engine.

The editing model is **select first, operate second**. A singleton uses ordinary point/mark state; two or more selections become an explicit `selection-batch` session. Text changes are planned once and applied atomically—commands are never replayed once per selection.

## Status

Pre-release. The implementation is dogfooded and has executable correctness, packaging, lifecycle, and performance gates, but its public API and key grammar may still change.

Licensed under GPL-3.0-or-later.

## Requirements

- Emacs 31.0 or newer
- No mandatory third-party packages
- Meow is optional and isolated in `selection-batch-meow.el`

## Quick start

Add `lisp/` to `load-path`, then:

```elisp
(require 'selection-first)
(selection-first-global-mode 1)
```

For a single buffer:

```elisp
(selection-first-mode 1)
```

A minimal `use-package` example is in [`examples/minimal-init.el`](examples/minimal-init.el).

## Core grammar

| Key | Operation |
|---|---|
| `d` / `n` | select previous / next character |
| `f` / `F`, `M-f` / `M-F` | find including target forward/backward, move/extend |
| `C-f` / `C-S-f`, `C-M-f` / `C-M-S-f` | till excluding target forward/backward, move/extend |
| `M-.` | repeat the last successful find/till without prompting |
| `/` / `M-/` | regexp search forward/backward, replacing each selection |
| `C-/` / `C-M-/` | regexp search forward/backward while retaining anchors |
| `M-r` | repeat the exact last successful regexp search |
| `t` / `s` | move each cursor to previous / next logical line |
| `D` / `N`, `T` / `S` | extend character / line selections |
| `b` / `w`, `B` / `W` | previous / next word boundary, move/extend |
| `h` / `e`, `H` / `E` | select / extend to logical line beginning / end |
| `v` / `V` | whole logical line excluding / including its newline |
| `z` / `Z` + object suffix | replace with the inner / whole text object |
| `M-z` / `M-Z` + object suffix | extend through the inner / whole text object |
| `M-o` | repeat the last successful position-free object selection |
| `%` | accessible buffer |
| `;` | reverse anchor and cursor |
| `M-;` | collapse every selection to its unique directed cursor |
| `,` / `M-,` | keep only / drop the primary selection |
| `]` / `[` | rotate primary to next / previous ordered selection, with wrap |
| `SPC n` / `SPC p` / `SPC a` | gather next / previous / all equal occurrences |
| `g` | gather regexp matches throughout accessible text |
| `l` | split selections into logical-line content selections |
| `m` / `M-m` | merge overlaps only / merge overlaps or adjacency |
| `M-s` / `M-S` | select regexp matches within / split by regexp within every selection |
| `M-k` / `M-K` | keep / drop selections matching a regexp |
| `SPC k` / `SPC d` | keep / drop selections matching a regexp |
| `p` / `M-p` | atomic non-yanking delete / typed-vector yank-and-delete |
| `r` / `R` | fixed replacement / prompted per-character replacement |
| `U` / `M-l` / `M-c` / `~` | uppercase / lowercase / capitalize / swap case atomically |
| `x` / `y` | vector copy / replacing broadcast-or-pairwise paste |
| `M-y` / `Y` | paste vector before / after selections without replacement |
| `M-i` / `M-a` | fixed insertion at containing line beginnings / ends |
| `O` / `o` | open empty lines above / below containing lines |
| `_` / `J` | trim surrounding selected whitespace / join selected lines |
| `<` / `>` | unindent / indent containing lines by two columns |
| `c` | delete selections and enter interactive insertion |
| `I` / `A` | fixed insertion before / after every selection |
| `.` | repeat the last committed typed/fixed semantic recipe against the current selection set |
| `SPC u` / `SPC U` | selection-only undo / redo |
| `u` | one whole-buffer undo unit, then collapse |
| `i` / `a` | native singleton insert, or transactional plural insertion before / after every normalized selection |
| `q` | collapse to the primary native region |
| `:` / `M-x` | execute one native key sequence / command |
| `?` | display the canonical grammar |

Positive numeric prefixes apply to the word family: `b` and `w` start a new
directed range at each old cursor and select to the counted previous or next
Emacs word boundary; `B` and `W` retain each anchor and extend its cursor to that
boundary. Motions use the owner buffer's syntax table and accessible narrowing,
and reject the complete set if any source cannot reach its requested boundary
or if results collide.

Positive counts use Emacs's existing argument entry before the owned command,
for example `M-1 M-0 n` (tenth next character) or `M-2 f x` (second following
`x`). Object suffixes are `w`, `W`, `n`, `p`, `u`, `i`, `"`, `'`, `` ` ``, `(`, `[`, `{`, and `<`;
positive counts choose enclosing delimiter nesting from innermost outward (word,
number, paragraph, and indentation-block objects accept only one). Number inner/whole both select a
standalone optional-minus ASCII integer; unsupported numeric forms fail rather
than selecting a partial token. Paragraph inner selects a maximal run of
nonempty lines including its content-line newlines; whole additionally includes
the following run of empty-line separators. Argument inner `z u` trims portable
whitespace inside the containing `()`, `[]`, or `{}` argument; whole `Z u`
includes exactly one adjacent comma/semicolon according to first/middle/last
ownership. Positive counts select enclosing argument containers from innermost
outward. Indentation-block inner `z i` selects contiguous lines at least as
indented as the cursor line and trims boundary blank lines; whole `Z i` retains
those blanks. Other command families do not silently acquire count semantics. Zero,
negative, and malformed counts are rejected. The argument digits are not new modal
bindings, and no existing binding was reassigned.

## Design constraints

- One editable text buffer per selection set
- Immutable edit plans and atomic application
- Explicit ownership and generation checks
- No arbitrary command replay
- No implicit multi-buffer or LSP fanout
- Derived overlays are views, never selection state
- Native command handoff preserves Emacs command identity, disabled-command handling, prefixes, keyboard macros, recursive prompts, and error/quit behavior

Plural `i`/`a` enters `batch-insert` with one empty caret per selection. `c`
deletes each current selection to a caret, then enters native insertion for a
singleton or the same plural `batch-insert` state. For example, selecting `in`
in `input.file`, pressing `c`, and typing `out` produces `output.file`.
Printable
committed characters, multi-character strings supplied through
`selection-first-batch-insert-string`, Return, backward delete, and forward
delete each become one immutable, rollback-safe plan. Escape completes the
episode and publishes its position-free typed repeat recipe. `C-g` returns to
normal state without collapsing the plural session but deliberately keeps the
previous repeat recipe; already committed text remains undoable. The MVP deliberately does
not emulate abbrev, electric-pair, auto-fill, CAPF, snippets, or IME preedit.
All other native commands and prefixes are explicitly rejected while batch
insertion owns the command loop. Each continuous `i`, `a`, or `c` episode through
Escape or `C-g` is one user-visible undo unit. Mode disable, buffer kill, and
foreign handoff use the same abort publication rule as `C-g`. Internally, every committed
plural intent remains its own validated, independently rollback-safe plan.
Undo size limits are lifted buffer-locally only for the live episode and restored
at exit, trading bounded episode-duration memory growth for exact one-step undo.
`i` inserts before each normalized selection and `a` inserts after it (the
half-open end is already the boundary after the selection). Reversing selections
with `;` swaps their anchor and cursor without changing either insertion position;
mixed-direction sets therefore retain the same spatial before/after semantics.
Rotating the primary with `]` or `[` preserves the ordered selection vector and
only changes which member projects to native point/mark. The prior primary is
then rendered as a secondary native extra cursor.

Plan primitives use a scoped change-hook ledger, not whole-buffer comparison.
Ordinary hooks still run; unexpected or nested text/property notifications roll
buffer and session state back atomically. External hook side effects are outside
that rollback boundary.

See [`docs/selection-batch.md`](docs/selection-batch.md) for the detailed model and limitations.
Feature implementation, comparator, and human-admission status are tracked
separately in [`docs/feature-roadmap.md`](docs/feature-roadmap.md). The number
object tranche is implemented; command-golf certification remains provisional
because pinned Kakoune does not preserve backward direction for this object.

## Development

```bash
make test
make compile
make benchmark
make smoke
make golf                    # JSONL report; required gaps stay visible
make command-golf            # CI metric gate; fails only on positive executable deltas
make command-golf-table      # human table on stdout (never mixed with JSONL)
./scripts/command-golf.sh --strict  # release gate; expected exit 1 at checkpoint
nix flake check path:.
```

The command-golf task inventory and pinned Kakoune runner are documented in
[`docs/command-golf.md`](docs/command-golf.md). At the current checkpoint the
corpus contains 86 requirements: 44 are specified/executable and 42 remain
provisional. All executable cases run in both editors against the pinned
Kakoune baseline and currently have zero positive event-count deltas. The JSONL
summary reports the efficiency metric separately from the incomplete parity
claim: the metric gate passes, while provisional requirements keep the release
claim blocked. Strict mode therefore intentionally exits 1. This is not a
parity claim. Neither mode loads personal Kakoune configuration, and all
manifests and reports are written under a temporary directory.

The benchmark gates are regression guards, not cross-machine latency promises.
The pure-transform threshold uses process CPU time so concurrent Nix checks do
not consume its budget; editor-facing operations retain wall-clock timing.  Each
JSON result records its `clock` explicitly.
For an isolated subjective check of native cursors, normalized insertion boundaries, and
one-undo typing, see [`docs/human-dogfood.md`](docs/human-dogfood.md).

## Repository layout

```text
lisp/      package sources
test/      ERT, smoke, and benchmark fixtures
scripts/   local quality-gate entry points
docs/      design and historical rollout notes
examples/  minimal configurations
```

## Provenance

This repository was extracted from the qualified `selection-first-dogfood` branch of the author's dotfiles. See [`PROVENANCE.md`](PROVENANCE.md).
