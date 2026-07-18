# selection-batch

`selection-batch` is an ordered, single-buffer SelectionSet kernel.  A singleton
uses native point/mark state; two or more selections materialize a session with
markers and derived overlays.  `selection-first` is the Meow-independent modal
frontend over that boundary.  Text mutation still goes through immutable plans;
commands are never replayed once per selection.

## Installation and ownership

Add this repository's `lisp/` directory to `load-path`, require
`selection-first`, and enable either `selection-first-mode` or
`selection-first-global-mode`. The standalone package does not enable itself.

```elisp
(add-to-list 'load-path "/path/to/selection-first.el/lisp")
(require 'selection-first)
(selection-first-global-mode 1)
```

`selection-first` owns its normal grammar independently of Meow. The legacy
`selection-batch-meow.el` adapter remains optional and disabled by default; do
not enable both frontends in the same buffer.

The implemented DVP-oriented normal grammar is intentionally small:

| Phase | Key | Meaning |
|---|---:|---|
| move | `d` / `n` | select previous / next character |
| move | `t` / `s` | move each cursor to the previous / next logical line |
| extend | `D` / `N` | extend cursor backward / forward |
| extend | `T` / `S` | extend cursor to the previous / next logical line |
| move | `b` / `w` | select to previous / next word boundary |
| direction | `;` | reverse anchor and cursor |
| gather | `SPC n` / `SPC p` | add next / previous unselected equal occurrence |
| gather | `SPC a` | gather every occurrence equal to primary |
| refine | `SPC k` / `SPC d` | keep / drop selections matching a regexp |
| operate | `p` / `r` | atomic delete / fixed replace |
| insert | `I` / `A` | fixed insertion before / after every selection |
| repeat | `.` | repeat the last semantic recipe on the current selections |
| register | `x` / `y` | vector copy / broadcast-or-pairwise paste |
| history | `SPC u` / `SPC U` | undo / redo selection-only transformations |
| history | `u` | undo one whole-buffer text unit and collapse to singleton |
| insert | `i` / `a` | native insert before / append after singleton |
| exit | `q` | collapse to primary native region |
| native | `:` | read and execute one native key sequence |
| native | `M-x` | choose and execute one native command by name |
| help | `?` | display the canonical grammar |

Printable keys outside the explicit grammar are rejected by the normal-state map.
Ordinary Emacs commands reached through other bindings remain available. A
single `command-execute` boundary preserves disabled-command handling, keyboard
macros, prefixes, aliases, prompts and error/quit behavior; plural sessions
collapse before a valid native command runs, while singleton history is
invalidated only after a native text change.

Logical-line motion keeps a display-column goal for each selection across a
consecutive `t`/`s`/`T`/`S` run. Short lines clamp at end of line without
inserting whitespace; moving on to a longer line restores the stored goal.
Lowercase motion installs empty carets. If two plural cursors would clamp to the
same target, or uppercase extension would create overlapping linear ranges, the
whole command is rejected without changing the selection set.

Incremental same-text gather keeps the existing set and adds one unselected
literal occurrence with `SPC n` or `SPC p`. The added occurrence becomes primary,
so point follows the review direction; selections remain ordered by buffer
position and existing IDs/directions are preserved. Search does not wrap.
Empty, mixed-text, stale, differently narrowed, exhausted, or non-occurrence
selection sets are rejected before installation. Matching uses Emacs's
non-overlapping literal `search-forward` semantics. `SPC a` remains the explicit
all-occurrences operation.

Selection-only history is available with `SPC u` / `SPC U` after a plural session
has recorded a subsequent transform. The initial singleton-to-plural promotion
has no backend history entry; use `SPC q` to abandon that first gathered set.
Selection undo/redo never changes buffer text and each restoration advances the
snapshot generation. Any successful operator plan clears both selection history
stacks before returning; failed plans restore them. Calling selection history
history from a non-owner buffer errors without collapsing or mutating the real
owner. Plain `u` remains whole-buffer text undo and tears down plural state
before returning to a singleton.

The mode-line shows `Sel N:<count>`, `Sel I`, or `Sel Native`. Both native
handoff routes collapse plural state, invoke one command exactly once, and then
restore normal state in the source buffer only.

## Legacy guarded Meow adapter

`selection-batch-meow.el` remains available for comparison and rollback. Its
bindings are opt-in through `selection-batch-enable-meow-bindings`, which defaults
to nil. No selection-first command reads Meow state or calls a Meow command
implementation.

### Explicit kill-ring bridge

The typed vector register never enters the scalar kill ring implicitly.  Call
`selection-batch-register-to-kill-ring` explicitly and supply the exact
separator used to join vector elements (the interactive default is a newline).
Selection boundaries cannot be reconstructed from that scalar.  This bridge has
no direct key in either the `g` grammar or the active transaction map; invoke it
by command name or add an intentional user binding.

## Handoff contract

`selection-batch-export-ranges` returns logical-order integer plists containing
`:buffer`, `:id`, `:anchor`, `:cursor`, `:beginning`, `:end`, `:forward`, and
`:primary`. It exports no markers or overlays.

`selection-batch-collapse-and-call` destroys secondary markers, overlays, hooks,
and the transient map, preserves the primary point/mark region, and only then
calls one interactive command once. A backend error therefore leaves ordinary
point/mark ownership rather than a half-live batch session.

Intended routes:

- fixed transform → a typed batch operator
- same-occurrence live editing → explicit iedit handoff after collapse
- a few arbitrary carets → explicit, constrained multiple-cursors handoff
- complex sequence → collapse, then kmacro/Beacon
- semantic rename → collapse, then call Eglot once
- project edit → Consult/Embark review buffer, never a multi-buffer session

## Deliberate limitations

There is no arbitrary command replay, automatic multiple-cursors automation,
per-selection LSP request fanout, or project/multi-buffer selection set. Special
modes, minibuffers, and read-only buffers reject activation. Transactions are
single editable text buffers and fixed operators use immutable plans.

## Manual dogfood checklist

Before enabling the global mode for daily work, manually exercise plain text at
10/100 targets,
Japanese fixed replace, Org and Python/Nix tree-sitter buffers, Eglot connected
and disconnected, prompt `C-g`, undo/redo/vundo, buffer switch/kill, narrowing,
multiple windows, and rejection in Dired/Magit/Org agenda. Record only intent,
selection-count class, result, latency class, fallback, and missing adapter; do
not retain buffer contents.

## Tests

Run the source gates with:

```bash
make test
make compile
make smoke
make benchmark
nix flake check path:.
```

ERT, warning-as-error byte compilation, a minimal load smoke, package building,
and the opt-in benchmark are independent gates. They use synthetic buffers and
do not read the user's Emacs configuration.

## Opt-in benchmark

The ordinary runner remains the quick ERT allowlist. Run the performance fixture
explicitly; it does not tangle files or read user configuration:

```bash
make benchmark
```

The benchmark loads the actual package before timing, then uses fresh synthetic
`fundamental-mode` ASCII buffers with 10, 100, and 1000 disjoint selections. For
each count it measures four paths separately: pure selection-first character
transform, snapshot/session installation (including its initial view), explicit
overlay refresh, and fixed insertion plan construction plus atomic apply. Each median is
from five timed iterations after two untimed warmups. Process startup, package
loading, fixture construction, and teardown are outside samples.

Every iteration checks exact final text (plus SHA-256 for insertion), selection
count, generation where applicable, and overlay cardinality. Cleanup checks the
captured marker and overlay objects are detached, no tagged buffer overlay or
lifecycle hook remains, and the global session is nil. Thus the 1000-selection
rows are also deterministic completion/leak tests, not just timings.

Output contains human-readable `BENCH` lines and one machine-readable
`SELECTION_BATCH_BENCHMARK_JSON` line with raw elapsed samples, median, GC counts,
and GC seconds. The command exits nonzero unless the provisional engineering
gates hold: the 1000-selection pure transform median is below 20 ms; at 100
selections, insertion plan+apply is below 200 ms and overlay refresh below 100
ms. These are regression gates, not latency promises across machines.

Baseline methodology recorded on Emacs 31.0.90, x86_64 Linux: three independent
batch processes, each with two warmups and five samples per row. The observed
100-selection medians were 76.3--77.3 ms for insertion plan+apply and 1.69--1.91 ms for
overlay refresh; all three 1000-selection runs completed and passed cleanup.
Raw per-process summaries should be retained in the validation report because
host load and garbage collection affect individual samples.
