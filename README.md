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
| `t` / `s` | move each cursor to previous / next logical line |
| `D` / `N`, `T` / `S` | extend character / line selections |
| `b` / `w` | previous / next word boundary |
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
| `i` / `a` | native singleton insert, or transactional plural insertion at every directed cursor / anchor endpoint |
| `q` | collapse to the primary native region |
| `:` / `M-x` | execute one native key sequence / command |
| `?` | display the canonical grammar |

Positive counts use Emacs's existing argument entry before the owned command,
for example `M-1 M-0 n` (tenth next character) or `M-2 f x` (second following
`x`). Object suffixes are `w`, `W`, `"`, `'`, `` ` ``, `(`, `[`, `{`, and `<`;
positive counts choose enclosing delimiter nesting from innermost outward (word
objects accept only one). Other command families do not silently acquire count
semantics. Zero, negative,
and malformed counts are rejected. The argument digits are not new modal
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
Reversing selections with `;` swaps their anchor and cursor, and therefore swaps
the insertion positions targeted by `i` and `a`.
Rotating the primary with `]` or `[` preserves the ordered selection vector and
only changes which member projects to native point/mark. The prior primary is
then rendered as a secondary native extra cursor.

Plan primitives use a scoped change-hook ledger, not whole-buffer comparison.
Ordinary hooks still run; unexpected or nested text/property notifications roll
buffer and session state back atomically. External hook side effects are outside
that rollback boundary.

See [`docs/selection-batch.md`](docs/selection-batch.md) for the detailed model and limitations.

## Development

```bash
make test
make compile
make benchmark
make smoke
make golf                    # Phase 0 report; required gaps stay visible
./scripts/command-golf.sh --strict  # release gate; expected to fail at checkpoint
nix flake check path:.
```

The command-golf task inventory and pinned Kakoune runner are documented in
[`docs/command-golf.md`](docs/command-golf.md). At the Task 12 checkpoint the
corpus contains 84 cases: 26 contracts are specified/executable and 58 remain
provisional. Task 12 promotes typed repeat-insert and repeat-append after exact
pinned Kakoune execution; each is four events in both editors with delta zero.
Repeat-change remains provisional because the exact pinned Kakoune result is
`XbX\n` while selection-first produces `XX\n` for the reviewed fixture.
Report mode executes and checks all 26 contracts. Repeat insert/append explicitly
ignore cross-editor undo because Emacs uses two units where pinned Kakoune uses
one; strict ERT proves both Emacs undo steps. Strict mode is the
intentionally blocked release gate. This is not a parity claim. Neither mode
loads personal Kakoune configuration.

The benchmark gates are regression guards, not cross-machine latency promises.
For an isolated subjective check of native cursors, directed endpoints, and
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
