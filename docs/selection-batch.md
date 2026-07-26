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
| move | `b` / `w` | select to the counted previous / next word boundary |
| extend | `B` / `W` | retain anchors and extend to the counted previous / next word boundary |
| direction | `;` | reverse anchor and cursor |
| primary | `]` / `[` | rotate to next / previous ordered primary, with wrap |
| gather | `SPC n` / `SPC p` | add next / previous unselected equal occurrence |
| gather | `SPC a` | gather every occurrence equal to primary |
| refine | `SPC k` / `SPC d` | keep / drop selections matching a regexp |
| operate | `p` / `r` / `M-R` | atomic delete / fixed replace / full-selection regexp capture-template replace |
| insert | `c` | delete selections and enter interactive insertion |
| insert | `I` / `A` | fixed insertion before / after every selection |
| repeat | `.` | repeat the last semantic recipe on the current selections |
| register | `x` / `y` | vector copy / broadcast-or-pairwise paste |
| history | `SPC u` / `SPC U` | undo / redo selection-only transformations |
| history | `u` | undo one whole-buffer text unit and collapse to singleton |
| insert | `i` / `a` | native singleton insert, or plural batch-insert before / after normalized selections |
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

Every canonical normal-state key is also present in the active transaction map,
so a command can consume the plural SelectionSet produced by the previous
command. Backend-owned `q`, `C-g`, and undo bindings retain their stronger
teardown semantics. Unsupported native commands still cross the same collapse
boundary rather than inheriting plural behavior accidentally.

Logical-line motion keeps a display-column goal for each selection across a
consecutive `t`/`s`/`T`/`S` run. Short lines clamp at end of line without
inserting whitespace; moving on to a longer line restores the stored goal.
Lowercase motion installs empty carets. If two plural cursors would clamp to the
same target, or uppercase extension would create overlapping linear ranges, the
whole command is rejected without changing the selection set.

`C-M-c` and `C-M-S-c` retain each single-line source and project it onto a
counted run of following or preceding lines. Endpoints use owner-buffer display
columns. Short rows receive coalesced ASCII-space padding in the same immutable
plan; tab or wide-glyph interior boundaries, multiline sources, read-only
padding, stale context, and collisions fail atomically. Derived plans carry an
explicit result-to-source provenance vector: every source is retained exactly
once at its marker-mapped post-edit coordinates, every derived ID is unique,
direction is inherited, and every result is covered by the declared
`(derived-per-selection :maximum N)` cardinality policy. Duplicate or
overlapping results are rejected before apply, and projections beyond BOF/EOF
are omitted even when the final logical line has no terminating newline.
`C-M-n` and `C-M-p` prompt once for
`COLUMN_STEP[:LINE_STRIDE]`. Direction is
preserved and primary moves to the farthest copy derived from the old primary.
`O` and `o` likewise accept positive counts and insert all requested newlines in
one plan and one undo unit.

Word motion accepts only positive counts through the normal numeric-prefix
route. Lowercase `b`/`w` replaces each source with a directed range from its old
cursor to the counted Emacs word boundary; uppercase `B`/`W` retains the source
anchor. The immutable snapshot is evaluated in its owner buffer with that
buffer's syntax table and narrowing. Missing boundaries, stale context, and
duplicate or overlapping results reject the entire transform rather than
partially moving or merging selections.

Incremental same-text gather keeps the existing set and adds one unselected
literal occurrence with `SPC n` or `SPC p`. The added occurrence becomes primary,
so point follows the review direction; selections remain ordered by buffer
position and existing IDs/directions are preserved. Search does not wrap.
Empty, mixed-text, stale, differently narrowed, exhausted, or non-occurrence
selection sets are rejected before installation. Matching uses Emacs's
non-overlapping literal `search-forward` semantics. `SPC a` remains the explicit
all-occurrences operation.

Primary rotation follows SelectionSet vector order, not textual position. It
preserves selection IDs, directions, order, text, and cardinality while moving
native point/mark to the chosen primary and rendering the old primary as an
extra cursor. A singleton rotation is a semantic no-op.

Selection-only history is available with `SPC u` / `SPC U` after a plural session
has recorded a subsequent transform. The frontend exclusively owns this history;
its transforms and restorations use the kernel's unrecorded transactional path,
while direct `selection-batch` transforms retain independent backend history.
Singleton-to-plural promotion is recorded in frontend history, so `SPC u` can
return to the original native singleton and `SPC U` can restore the plural set.
Use `SPC q` when the set should instead be abandoned without recording another
transition.
Selection undo/redo never changes buffer text and each restoration advances the
snapshot generation. Any successful operator plan clears both selection history
stacks before returning; failed plans restore them. Calling selection history
history from a non-owner buffer errors without collapsing or mutating the real
owner. Plain `u` remains whole-buffer text undo and tears down plural state
before returning to a singleton.

The mode-line shows `Sel N:1`, `Sel N:<ordinal>/<count>`,
`Sel BI:<ordinal>/<count>`, `Sel I`, or `Sel Native`. The one-based ordinal
follows SelectionSet vector order. `Sel BI:<ordinal>/<count>` identifies closed
transactional plural insertion ownership. Both native
handoff routes collapse plural state, invoke one command exactly once, and then
restore normal state in the source buffer only.

## Transactional plural insertion MVP

For a singleton, `i` and `a` retain ordinary native Emacs insertion at the
normalized beginning or half-open end. For a plural set they retain the session
and replace each selection with a unique empty caret at the corresponding
normalized boundary, then enter `batch-insert`. Reversing with `;` changes visual
direction without changing those spatial insertion boundaries. Same-position
carets are rejected rather than merged or assigned an arbitrary owner.
Fixed-text `I` and `A` retain their textual before/after semantics.

`c` is the interactive change operator, distinct from prompt-once fixed `r`.
It atomically replaces every selected range with a unique empty caret before
entering native singleton insertion or plural `batch-insert`. Empty selections
remain insertion carets. Overlap or coincident result carets are rejected before
mutation. Thus selecting `in` in `input.file`, then typing `c out Escape`, yields
`output.file`; one `u` restores the original text.

`M-R` prompts once for an Emacs regexp and once for an Emacs `replace-match'
template.  The regexp must match the complete text of every current selection;
one partial or missing match rejects the entire batch before mutation.  Template
references such as `\\&` and `\\1` are expanded independently from each
selection's snapshot text.  No Lisp evaluation, register access, or cross-selection
capture is provided.  The planner computes every replacement in the owner buffer
without changing it, then commits one immutable edit plan.  Logical order, IDs,
directions, and primary identity are retained, the replacement ranges remain
selected, and `.` replans the same regexp/template against current selections.
An empty regexp is rejected; an empty template is a valid atomic deletion.

`M-t` transforms the package-owned typed text-vector register without changing
buffer text, selections, selection history, text undo, or the semantic repeat
recipe.  Shape `c:N` treats the input as N equal column-major blocks and
transposes them into rows; `r:N` groups each consecutive N values as one row.
The row template accepts only `$1` through `$N` and `$$` for a literal dollar.
Sort shapes `s:n:a` / `s:n:d` perform stable strict-integer ascending /
descending sort, while `s:l:a` / `s:l:d` perform stable lexical sort.  Sort
shapes preserve cardinality and use no row-template prompt.  Duplicate keys
retain source order and the result primary follows the original primary value.
The vector length must be divisible by N for row transforms.  Invalid shape, cardinality,
placeholder, prompt quit, or watcher failure leaves the prior register and all
editor state unchanged.  The result primary is the row containing the source
primary value, text properties are preserved, and no template form can evaluate
Lisp or access buffers, files, registers, or sibling state.

Printable committed input, Return, backward deletion of one character, and
forward deletion of one character are selection-first intents. Each intent is
planned once in original snapshot coordinates and applied once inside its own
rollback boundary; `self-insert-command` is never replayed. Literal Unicode and
multi-character committed strings are supported through the adapter boundary
`selection-first-batch-insert-string`. The insertion planner computes result
carets with one position-ordered cumulative pass instead of the generic
all-edits-against-all-edits result-position loop. Escape or `C-g` leaves
batch-insert for normal state while preserving the plural carets.
Every other command and prefix is rejected at the high-precedence command-loop
boundary before it can mutate only the primary caret. Keys are neither replayed
nor reduced to their final event.

The frontend also retains an ownership fingerprint across intents: owner buffer,
modification tick, session generation, narrowing, and ordered caret IDs and
positions. Validation covers buffer identity, generation, modification tick, narrowing,
read-only targets, boundaries, collisions, and result ownership before text is
committed. During apply, a buffer-local change-hook ledger brackets ordinary
before/after-change hooks by depth and accepts only each primitive's
deterministic delete and insert notifications. Wrong, missing, extra, nested,
widened-outside, and generic hook-driven property changes are rejected;
observation hooks still see the real primitive sequence. An exact adapter may
wrap one named derived-property refresher, but it must hold a capability
registered before plan application, match that capability's exact function
identity, prove that characters, narrowing, modified state, undo ownership,
buffer ownership, and ledger phase are unchanged, and register a recomputation
for later transaction rollback. Ordinary hooks cannot register or nominate a
new trusted refresher while a plan is active.
The only current exception is Org's unadvised `org-indent-refresh-maybe`, which
maintains its derived `line-prefix` and `wrap-prefix` presentation properties.
The adapter captures that exact function identity, fails closed if an inner
advice chain is already present or later changes, and widens only while
recomputing those derived properties after rollback.
Verification uses notifications and modification ticks, not a whole-buffer copy
or comparison. An error or quit rolls back buffer text, undo-recorded
properties, trusted derived properties, and semantic session state, but not
external side effects—or undo-suppressed mutations—performed by arbitrary user
hooks. A compensation failure destroys the session rather than retaining
invalid live markers.

This first MVP intentionally has no abbrev, electric-pair, auto-fill, CAPF,
snippet, or IME preedit integration. Those features require explicit future
adapters that submit committed literal strings; arbitrary command replay remains
out of scope. A continuous `i`, `a`, or `c` typing episode ends at Escape or
`C-g` and is one user-visible undo unit, including `c`'s initial deletion.
Each plural input intent still uses its own immutable plan and atomic rollback
boundary, so a failed intent does not roll back earlier successful intents or
end a valid episode. The frontend holds an inactive prepared change-group
bookmark and uses Emacs's supported undo amalgamation API only at finalization;
no active atomic group spans command-loop iterations and `buffer-undo-list` is
never spliced. While the episode is live, buffer-local undo size limits are
temporarily lifted and restored on every exit. This prevents Emacs's command-loop
garbage collection from truncating the bookmark, at the explicit cost of memory
proportional to the episode's accumulated undo data.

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

## Number object

The `number` object is a pure snapshot-to-snapshot transform. Portable v1
recognizes only a standalone optional ASCII minus followed by ASCII digits.
Inner and whole bounds are intentionally identical. Decimal, exponent, radix,
plus-sign, apostrophe/comma separator, non-ASCII-digit, and ASCII
identifier-adjacent forms are rejected instead of partially selected. This
lexical boundary is mode-independent rather than inherited from a major mode's
syntax table. Period, comma, and apostrophe are numeric continuation only when
they bridge ASCII digits, so `12.3` and `1,000` reject while `12. Next` and
`12, next` select `12`. The directed cursor may be inside the
token or at its half-open end, and only count 1 is valid.

Bounds are read in the snapshot owner buffer after tick and narrowing
validation. Candidate results retain every source ID, logical vector position,
direction, and primary ID. Duplicate and overlapping outputs are rejected
before installation. Consequently number selection changes no source text,
register, kill ring, or text undo state; frontend selection history and
position-free object repeat use the same transactional machinery as every
other built-in object.

## Paragraph object

Portable v1 treats a paragraph as a maximal run of completely nonempty lines;
a line containing spaces or tabs is content, while only a zero-length line is a
separator. Inner `z p` bounds include every content line and its terminating
newline. Whole `Z p` additionally includes the following run of empty-line
newlines, so the object remains position-free and deterministic at BOF, EOF,
and under narrowing. Only count 1 is accepted.

At a separator run, the first separator newline remains reachable as the prior
paragraph's half-open boundary and the last separator newline selects the next
paragraph. A singleton separator prefers the prior paragraph unless it starts
at BOF, where it selects the following paragraph. An interior separator newline
with neither role is rejected as ambiguous. Results retain source IDs, logical
order, direction, and primary, and collision rejection occurs before
installation. The implementation scans
only the containing paragraph and adjacent separator run and creates no text or
register side effects.

Pinned Kakoune also uses a two-event `p` object suffix, but its object operation
normalizes a backward source to a forward result, and count behavior differs
between inner and whole probes. The strict command-golf requirement therefore
remains provisional rather than weakening direction or count observables.

## Argument object

Portable v1 indexes matched `()`, `[]`, and `{}` containers once per immutable
snapshot transform. Commas and semicolons split only the current container;
structural characters inside syntax-table strings or comments are ignored.
Mismatched or unclosed structure anywhere in the accessible narrowing, and empty
arguments, fail the complete plural operation before installation.

Inner `z u` trims spaces, tabs, newlines, and carriage returns from the selected
argument. Whole `Z u` follows pinned Kakoune separator ownership: a non-last
first argument owns its following separator and following whitespace; a
non-last middle argument owns its following separator; and a non-first last
argument owns its preceding separator. A sole argument owns no separator.
Opening delimiters choose the first argument, closing delimiters choose the
last, and a separator itself chooses the preceding argument. The current
character has precedence; only a cursor outside every container uses the
preceding character as a half-open endpoint fallback.

Positive count selects the containing argument container from innermost
outward. Results preserve source IDs, logical order, direction, and primary;
duplicate or overlapping results reject atomically. The frontend suffix is `u`,
so inner/whole/extend remain two-event commands under the existing four object
prefixes. Pinned singleton probes match inner and whole selected bytes, but
strict certification remains provisional pending adversarial mixed-direction
and syntax-table-equivalence fixtures.

## Indentation-block object

Portable v1 computes visual indentation from spaces and tabs using the snapshot
owner buffer's `tab-width`. Starting from the directed cursor line, it includes
contiguous blank lines and nonblank lines whose indentation is at least the
reference indentation; the first less-indented nonblank line stops each edge.
A blank cursor line inherits the nearest previous nonblank indentation, falling
forward only when no previous nonblank line exists. A whitespace-only accessible
buffer has no indentation object and is rejected.

Inner `z i` trims whitespace-only lines from both outer edges, while whole
`Z i` retains them. Internal blank lines remain selected. A point-max cursor
uses the preceding character as its half-open endpoint. Count values other than
one are rejected because pinned Kakoune ignores indentation-object count rather
than exposing a distinct enclosing level. The line index and nearest
less-indented boundaries are built once in linear time per snapshot invocation;
each selection then uses binary line lookup plus constant-time bounds. Tabs are
interpreted only in the owner buffer, and all
shared plural direction/primary/collision/history/repeat invariants apply.

Pinned probes on `root\n\n  a\n    deep\n  b\n\nnext\n` returned `3.1,5.4`
for inner and `2.1,6.1` for whole; count 2 returned the same descriptors.
selection-first reaches the same singleton bytes in two events, but preserves a
backward source direction where pinned Kakoune normalizes it forward. Strict
command-golf certification therefore remains provisional.

## Nested-object disposition

No nested-object key is allocated. Pinned Kakoune nested selection splits each
source range into every contained object at a requested depth, whereas positive
selection-first object count chooses one enclosing object per source. A pinned
probe on `(a) (b) ((c))` returned three depth-1 nested selections and one
depth-2 selection; surrounding count 2 at `c` instead returned the single
enclosing `(c)` range. The behaviors are therefore not aliases.

The existing pure object transform preserves one source ID per one result. A
faithful nested transform needs an explicit one-to-many policy for child IDs,
logical ordering, primary inheritance, parent collisions, history, and repeat.
Pinned nested indentation is also explicitly unimplemented. The feature is
deferred until that separate typed contract and comparator exist, rather than
shipping a partial command or mislabeling enclosing count as nested selection.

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

## Regexp-search motion contract

Regexp search is a pure snapshot-to-snapshot transform, separate from
gather/select-regexp and character find.  It searches independently from every
directed cursor, does not wrap, rejects empty matches and partial failure, and
passes the complete result through the ordinary duplicate/overlap rejection
path.  Backward count is the actual nth result of repeated
`re-search-backward` calls from each cursor; it neither materializes the buffer
prefix nor rejects an unselected earlier zero-width alternative.  Replace
preserves IDs, logical order, primary identity, and each source
direction.  Extend retains each source anchor and moves only its cursor to the
directional far match edge.  Reads occur only in the snapshot owner after tick
and narrowing validation.  The frontend publishes a position-free
regexp/direction/extend/count recipe only after installation succeeds, and
prompt, direct publication, repeat publication, and view failures compensate
selection history, redo, recipe, text, undo, register, native projection, and
session state.

Initial search begins at each directed cursor.  Repeat has an explicit
position-free progression rule: forward repeat begins at the normalized end of
the current selection and backward repeat begins at its normalized beginning.
The recipe still contains only regexp, direction, extend mode, and count; the
executor supplies repeat mode.  Preserved source direction therefore cannot
make `M-r` recapture the current selected range, and count advances from beyond
that range.

Admission status: **Implemented** in the source and ERT suite; **Comparator:
provisional**; **Human: pending**.  The pinned Kakoune source starts forward
search after the inclusive selection maximum, permits wrapping, and
sorts/merges overlapping results; its extend operation merges ranges.  This v1
instead starts at the half-open directed cursor boundary, forbids wrapping and
all merging, and preserves direction/anchor guarantees, so strict parity is not
claimed.

## Opt-in benchmark

The ordinary runner remains the quick ERT allowlist. Run the performance fixture
explicitly; it does not tangle files or read user configuration:

```bash
make benchmark
```

The benchmark loads the actual package before timing, then uses fresh synthetic
`fundamental-mode` ASCII buffers with 10, 100, and 1000 disjoint selections. For
each count it measures five paths separately: pure selection-first character
transform, snapshot/session installation (including its initial view), explicit
overlay refresh, fixed insertion plan construction plus atomic apply, and the
plural batch-insert committed-text intent. Each median is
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
ms; the 1000-caret batch-intent median is below 500 ms; and the 10-caret,
200,000-character large-buffer fixture stays below 50 ms and five times the
small-buffer 10-caret median. The separate large-buffer fixture exposes
accidental whole-buffer verification without conflating buffer size with caret
count. These are regression gates and diagnostic measurements, not latency
promises across machines.

Baseline methodology recorded on Emacs 31.0.90, x86_64 Linux: three independent
batch processes, each with two warmups and five samples per row. The observed
100-selection medians were 76.3--77.3 ms for insertion plan+apply and 1.69--1.91 ms for
overlay refresh; all three 1000-selection runs completed and passed cleanup.
Raw per-process summaries should be retained in the validation report because
host load and garbage collection affect individual samples.
