# Command-golf Task 13 product checkpoint

This harness maintains a finite inventory of required editing tasks. It does **not** claim Kakoune parity, and the inventory must not be confused with an executable corpus.

## Honest coverage states

The current corpus has 88 required cases (the prior 86 plus exact following-
and preceding-line duplication contracts):

- **46 specified and executable contracts**: the prior forty-four plus strict following- and preceding-line duplication contracts;
- **42 provisional requirements**: visible, release-blocking task names whose fixtures, variant coverage, exact outcomes, comparator sequences, and shortest-known evidence have not yet been specified and reviewed.

Provisional requirements deliberately contain no event sequence, count, delta, fixture, oracle, minimality approval, or review revision. They are not “documentation-reviewed cases” and do not support a parity claim. Report output publishes only the 46 executable counts and separately reports `provisional_requirements: 42`.

The `duplicate-following-lines` and `duplicate-preceding-lines` contracts use
mixed forward/backward selections and a non-first primary.  `C` and `M-C` each
attain one event, as do pinned Kakoune `C` and `<a-C>`, with strict bytes,
spatial ranges, selected text, directions, primary, register, and selection-undo
agreement.  Both implementations move primary to the original primary's new
copy.  Collision behavior is deliberately outside this common contract:
Kakoune merges overlaps, while selection-first rejects duplicate or overlapping
results atomically to preserve its SelectionSet invariant.

The promoted `rotate-primary` forward contract uses the portable fixture
`AL--BETA--ccc--DELTA!\n` and three non-overlapping, unequal-length selections:
`AL` forward, `BETA` backward, and `ccc` forward. The middle spatial selection
is initially primary. selection-first `]` and pinned Kakoune `)` each decode to
exactly one prefix-free event and move only primary index 1 to index 2. `]` is
an unmodified event; `)` is physically Shift-modified on the canonical US
keyboard while remaining Kakoune's direct semantic command, not a modifier or
prefix chord. The event-count delta is zero. Pinned README bindings describe `)`
as next and `(` as backward; pinned `normal.cc` binds those exact keys to
`rotate_selections<Forward/Backward>`, whose modulo arithmetic supplies wrap.
selection-first's normal grammar binds `]`/`[` directly to the matching next/
previous frontend commands, which delegate the backward flag to the existing
ordered backend transform.

Normalized ranges `(1,3)`, `(5,9)`, `(11,14)`, raw directions
forward/backward/forward, texts `AL`/`BETA`/`ccc`, exact buffer bytes, and the
empty default register remain unchanged. selection-first raw half-open ranges
are `(1,3)`, `(9,5)`, `(11,14)`. Kakoune's descriptor export is main-first, so
the spatial initial state with primary index 1 is imported as
`1.8,1.5 1.1,1.2 1.11,1.13`; after `)` it exports
`1.11,1.13 1.1,1.2 1.8,1.5`, which canonicalizes to the same three spatial
ranges with primary index 2. The strict `text-undo-entry-absent` policy does
not invoke text undo: Emacs's character-modification tick and undo list, and
Kakoune's timestamp and text history ID, are unchanged.

Auxiliary real-editor controls use the same fixture and preserve every strict
observable. From middle primary, selection-first `[` and Kakoune `(` move only
to spatial index 0, whose Kakoune main-first export is
`1.1,1.2 1.8,1.5 1.11,1.13`. Forward from the last wraps to index 0, and
backward from the first wraps to index 2; the corresponding main-first exports
are respectively `1.1,1.2 1.8,1.5 1.11,1.13` and
`1.11,1.13 1.1,1.2 1.8,1.5`. Focused ERT exercises selection-first backward
and both wraps, while disposable pinned-runner manifests exercised all four
Kakoune paths without adding runner or schema machinery.

Task 15 promotes two-event contracts for inner/whole `word` and `WORD`, double
and grave quotes, and parentheses, brackets, braces, and angle brackets.  All
twelve use executable pinned-Kakoune oracles and have zero positive event-count
delta.  Single quotes remain provisional because the pinned object-input route
did not produce a reviewed non-interactive oracle.  `object-repeat` also remains
provisional: Kakoune documents `<a-.>`, but the pinned dummy-UI `execute-keys`
transport times out for both object repeat and the documented `fl<a-.>` find
sequence, so the runner cannot honestly certify it yet.

Task 13 adds immutable planners for swap case, character replacement, adjacent
paste, line-edge insertion, open-line, trim, join, indentation, and typed-vector
yank/delete.  Every plural edit is computed in original coordinates and committed
by one `selection-batch-apply-plan` transaction.  Successful direct operators
publish position-free fixed recipes through the central `.` contract; failed
preflight, primitive, view, watcher, or frontend publication preserves the prior
text, register, selections, history, and recipe.  Text redo is deliberately the
native-history exception: it finalizes frontend ownership and calls Emacs 31's
supported `undo-redo` boundary directly.  Wrapping it in an atomic change group
would itself create fresh undo state and erase the redo candidate.

The promoted Unicode replacement fixture is exact and executable in both pinned
editors: selection-first `R λ` and Kakoune `r λ` each cost two events and produce
the exact buffer `λλλ\n` (three lambda characters followed by one newline).
Their selection representations differ: selection-first leaves the empty caret
`(4,4)`, while pinned Kakoune reports the inclusive selection `1.1,1.3`.
Selection shape and selected text are therefore explicitly ignored by this
fixture's comparator; exact buffer bytes and the other declared observables are
still compared.  One-event line/case operators have not
been promoted merely from plausible key names: their raw pinned descriptors,
register state, and shortest-known records remain provisional.  In particular,
cross-editor undo remains strict for the promoted replacement fixture; where
future Kakoune records group undo differently, that observable must be marked
ignored with an exact fixture-specific reason while ERT continues to enforce one
selection-first action per undo unit.

The promoted `swap-case` fixture is deliberately ASCII: `aBc1! -- xYz?9.\n`
with forward `(1,6)` and backward `(15,10)` half-open selections and the first
selection primary.  selection-first `["~"]` and pinned Kakoune
``["<a-`>"]`` each deliver exactly one modified event, use no prefix transition,
produce `AbC1! -- XyZ?9.\n`, preserve the ordered ranges, directions, primary,
and empty register, and restore the fixture with one undo.  Kakoune documents
alt-backtick as swap case and implements it with `for_each_codepoint<swap_case>`;
the source maps lowercase codepoints upward and all others downward.  Unicode
case behavior is intentionally outside this portable command-golf contract.

The promoted `vector-copy` fixture is `A--BETA--ccc--DELTA!\n`, with ordered
selection-first ranges `(1,2)` forward, `(8,4)` backward, and `(10,13)` forward;
the middle selection is primary. selection-first `x` and pinned Kakoune `y`
are each exactly one unmodified, prefix-free event. Both preserve exact buffer
bytes and directed selections, and produce ordered values `A`, `BETA`, `ccc`.
Kakoune stores selections in canonical buffer order while retaining a main
index. The initial descriptor therefore names BETA first to make it main;
Kakoune's main-first raw export is `1.7,1.4 1.10,1.12 1.1,1.1`, which strictly
identifies primary index 1 after canonicalization rather than weakening primary.

The register oracle is hidden and data-only: the manifest carries register
name, element count, and one SHA-256 per ordered element. Only for this policy,
the runner preserves `/|^@:` around `execute-keys`, deliberately excluding the
default quote register so `y` remains observable. A fixed shell snippet hashes
each atom supplied through Kakoune's shell-quoted register expansion; neither
payloads nor joined plaintext enter JSONL, reports, or diagnostics. Separate
negative runner tests mutate value, order, and count and require all three to
fail. The `text-undo-entry-absent` policy performs no undo action: Emacs checks
unchanged character-modification tick and undo list, while Kakoune checks both
buffer timestamp and history ID before/after.

`pairwise-paste` remains provisional after a disposable real-runner probe rather
than gaining permanent register-seeding machinery prematurely.  The adjacent
fixture `aaa--BBBBCCCCC--ee\n` uses ordered register values `XY`, `LONGER`, and
`λZZ`; target ranges select `aaa` forward, `BBBB` backward as the non-first
primary, and adjacent `CCCCC` forward.  selection-first `["y"]` and pinned
Kakoune `["R"]` both produce `XY--LONGERλZZ--ee\n` and strictly agree immediately
after the operation: normalized ranges `(1,3)`, `(5,11)`, `(11,14)`, raw
directions forward/backward/forward, selected replacement texts, primary index
1, and the unchanged ordered register vector all match.  `y` is one unmodified
event; `R` is one Shift-modified event, with no prefix transition for either.

The reviewed probe contract also requires one text undo to restore the initial
target SelectionSet, and that requirement fails.  selection-first restores the
fixture bytes but collapses the plural set to a singleton caret at boundary 6.
Pinned Kakoune restores the bytes but merges the adjacent `BBBB`/`CCCCC` targets.
A non-adjacent control avoids that merge but still loses the backward direction
and moves main selection from index 1 to index 2, while selection-first still
collapses to one caret.  Registers remain unchanged in every path.  Because the
operation itself matches but undo-selection state does not, selection/direction/
primary/undo were not weakened and a permanent initial-register seed contract
was not added solely to promote this case.

Task 12 publishes position-free typed recipes only after an explicit Escape
completion.  `C-g`, mode disable, buffer kill, and foreign-buffer handoff keep
already committed text and its undo unit but discard the pending publication,
preserving the previous central recipe.  Repeat replans insert, append, or change
intents against the current immutable selection snapshot; backend recipe state,
central recipe state, frontend selection history, text, selections, generation,
and undo are compensated together if a late participant or watcher fails.

Two cross-editor records are promoted after running both real runners:

| Contract | selection-first | Kakoune | Delta | pinned final descriptor |
|---|---:|---:|---:|---|
| `repeat-insert` | `i X <escape> .` (4) | `i X <esc> .` (4) | 0 | `1.3,1.3` |
| `repeat-append` | `a X <escape> .` (4) | `a X <esc> .` (4) | 0 | `1.1,1.3` |

Both records compare final bytes and registers.  Selection shape, selected text,
direction, and primary are explicitly
ignored because Kakoune retains inclusive inserted-character selections while
selection-first exposes empty boundary carets; mode remains unexported.  Undo is
explicitly ignored in these two cross-editor records because one Emacs undo
removes only the repeat, whereas pinned Kakoune groups the initial edit and repeat
so one `u` restores the fixture.  Strict ERT instead proves the documented Emacs
contract: one undo removes the repeat and a second removes the original typing
episode, for insert, append, and change.  `repeat-change` remains provisional:
from `ab\n`, pinned Kakoune `c X <esc> l .` yields `XbX\n` at `1.4,1.4`, while
selection-first's typed change repeat yields `XX\n`.  No parity is claimed for
that mismatch.

The base `interactive-insert-before` and `interactive-insert-after` requirements
also remain provisional after real plural mixed-direction probes with the
multichar Unicode payload `Xλ`.  Both editors insert at the same normalized
before/after boundaries, produce identical bytes, preserve primary and
registers, and restore the fixture with one undo.  Their post-Escape selection
contracts differ: selection-first exposes empty boundary carets, whereas pinned
Kakoune `i` retains the original non-empty selections and `a` retains ranges
spanning the original selections plus inserted text.  Selection, selected text,
and direction were not ignored merely to promote these base operations; a true
empty-caret fixture is unavailable in Kakoune's inclusive selection model.

`replace-fixed-string` likewise remains provisional after a strict real-runner
probe.  The portable fixture `a--WXYZ--z\n` selects `a` forward and `WXYZ`
backward, with the first selection primary; the two-character payload `XY` is
therefore longer than one source and shorter than the other.  selection-first
`["r","X","Y","RET"]` and pinned Kakoune
`["<a-c>","X","Y","<esc>"]` both produce `XY--XY--z\n`, keep the first
selection primary and the non-yanking register empty, and restore the fixture
with one undo.  The post-operation model is not equivalent: selection-first
selects replacement ranges `(1,3)` forward and `(7,5)` backward (normalized
ranges `(1,3)` and `(5,7)`, texts `XY`/`XY`), whereas Kakoune exits change mode
at singleton selections `1.3,1.3 1.7,1.7`, selecting the following `-`
characters.  Adjacent `aWXYZ\n` selections reproduce the same mismatch after
producing `XYXY\n` (`(1,3)`/`(5,3)` versus `1.3,1.3 1.5,1.5`); empty payload
deletion also leaves different cross-editor selection representations.  Plain
Kakoune `c` is not the register-equivalent comparator because it yanks the two
sources into the default register; pinned source maps `<a-c>` to the same
replace insertion mode without yanking.  Selection, selected text, and
direction are not ignored to force promotion, so this requirement remains provisional.

Task 11 deliberately supports counts only for character move/extend and
find/till.  These are the families for which promoted count fixtures demonstrate
value; word, logical-line, primary rotation, occurrence gathering, and all
operators remain uncounted.  In normal state, enter a positive decimal count
with Emacs's existing argument syntax, then the owned command: for example
`M-1 M-0 n` and `M-2 f x`.  `C-u` is also ordinary Emacs prefix plumbing (and
means four), but is not a shorter decimal golf spelling.  Zero, negative, and
malformed direct counts are rejected before candidate/history/recipe mutation.
The digits are not selection-first bindings and no existing binding moved.

The promoted count fixtures execute exactly against pinned Kakoune:

| Contract | selection-first | Kakoune | Delta |
|---|---:|---:|---:|
| `counted-next-character-10` | `M-1 M-0 n` (3) | `1 0 l` (3) | 0 |
| `counted-find-forward-2` | `M-2 f x` (3) | `2 f x` (3) | 0 |

Both decimal digits in selection-first are modified-event diagnostics, while
Kakoune's are unmodified; this ergonomic difference is reported rather than
hidden.  They are argument events, not selection-first prefix transitions.
Pinned execution reproduced `1.11,1.11` and `1.1,1.5`, respectively.  Counted
find stores only character, direction, inclusion/extension policy, and count;
it stores no position.  Each counted command computes and installs one immutable
candidate and records at most one selection-history transition.

Task 10 adds the unbound modified events `M-s`/`M-S` for per-selection regexp
select/split and `M-k`/`M-K` for regexp keep/drop; the existing `SPC` refinement
bindings remain aliases and no earlier binding moved. All four commands retain
the original set through their safe prompt, compute one immutable candidate,
and install once. Select accepts progressing zero-width matches as empty carets;
split rejects a zero-width delimiter, and all four reject empty/invalid regexps,
stale context, output collision, and no-output results before history mutation.

The four promoted Task 10 fixtures ran against the exact pinned binary:

| Contract | selection-first | Kakoune | Delta |
|---|---:|---:|---:|
| `regexp-inside-selections` | `M-s a a RET` (4) | `s a a <ret>` (4) | 0 |
| `split-by-regexp` | `M-S , RET` (3) | `S , <ret>` (3) | 0 |
| `keep-regexp` | `M-k a a RET` (4) | `<a-k> a a <ret>` (4) | 0 |
| `drop-regexp` | `M-K b b RET` (4) | `<a-K> b b <ret>` (4) | 0 |

These are direct command families, so one command event plus literal regexp
payload and confirmation is a lower bound attained by both editors. Pinned
execution reproduced exact bytes and raw selection descriptors. Primary is
explicitly ignored in these fixtures because pinned Kakoune's descriptor import
and generated-piece policy make the last result main, while selection-first's
documented contract inherits the source ID into its first deterministic output.
That difference is reported, not presented as strict primary parity.

Task 9 assigns the dogfood candidates `f`/`F` and `M-f`/`M-F` to inclusive
forward/backward find move/extend, `C-f`/`C-S-f` and `C-M-f`/`C-M-S-f` to exclusive
forward/backward till move/extend, and `M-.` to position-free repeat. No prior
binding moved. The reader commits exactly one character through the suspended
prompt boundary. Search skips the directed cursor character, matching the pinned
Kakoune implementation's pre-search increment/decrement. A plural miss or output
overlap fails before one candidate installation; recipes commit only on success.

The five promoted Task 9 contracts are exactly:

| Contract | selection-first | Kakoune | Delta |
|---|---:|---:|---:|
| `find-character-forward` | `f x` (2) | `f x` (2) | 0 |
| `till-character-forward` | `C-f x` (2) | `t x` (2) | 0 |
| `find-character-backward` | `M-f x` (2) | `<a-f> x` (2) | 0 |
| `till-character-backward` | `C-M-f x` (2) | `<a-t> x` (2) | 0 |
| `repeat-find` | `f x M-.` (3) | `f x <a-.>` (3) | 0 |

These lower bounds count the mandatory command, committed target character, and
repeat event. Pinned execution reproduced exact bytes and raw selection
descriptors. Extend forms, plural failure variants, Unicode, narrowing, EOF/EOL,
and collision handling have runtime ERT coverage but no extra promoted golf case;
no comparator minimality claim is made for those variants.

Task 8 assigns `h`/`e` and `H`/`E` to line-bound selection/extension,
`v`/`V` to whole lines without/with newline, `%` to accessible buffer,
`M-;` to directed-cursor collapse, `m`/`M-m` to overlap-only/contiguous merge,
and `,`/`M-,` to keep/drop primary. These are **dogfood candidates**, not a
completed human DVP ergonomics decision. Existing Task 6 bindings did not move.

Two pre-existing horizontal-motion requirements are now executable without
aliasing the singleton previous/next-character fixtures. `move-horizontal`
broadcasts `n`/Kakoune `l` across two forward selections and reproduces exact
`c` and `h` selections at `1.3,1.3 1.8,1.8`; direction remains ignored only
because Kakoune singleton descriptors cannot encode it. `extend-horizontal`
uses a mixed forward/backward plural fixture: `N`/Kakoune `L` reproduces exact
`abc` and backward `ghi` selections at `1.1,1.3 1.9,1.7`. Both are one-event
command families, preserve bytes, primary, registers, and undo, and have zero
delta. The vertical pair remains provisional: selection-first vertical move
intentionally yields empty boundary carets while Kakoune `j` yields inclusive
characters, and a mixed-direction extending fixture can cross an anchor with
different inclusive/half-open selected text. Those observables were not
ignored or weakened merely to promote the names.

Only five Task 8 requirements were promoted. The pinned executable reproduced
`x`, `%`, `<a-_>`, `,`, and `<a-,>` against exact fixtures and raw descriptors;
each is a one-command family and therefore attains a one-event lower bound.
Line bounds, newline-excluding line selection, and cursor collapse remain
provisional where representation/fixture observables are not yet an exact strict
cross-editor contract. No evidence was inferred merely from documentation.

Task 6 adds the normal-state keys `g` (accessible-buffer regexp gather), `l`
(logical-line split), `m` (merge overlaps but not adjacency), and
`U`/`M-l`/`M-c` (upper/lower/capitalize). The executable additions are exactly:

| Contract | selection-first | Kakoune | Delta |
|---|---:|---:|---:|
| `regexp-accessible-buffer` | `g f o o RET` (5) | `<percent> s f o o <ret>` (6) | -1 |
| `split-multiline-lines` | `l` (1) | `<a-s> _` (2) | -1 |
| `uppercase` | `U` (1) | `~` (1) | 0 |
| `lowercase` | `M-l` (1) | backtick (1) | 0 |

`merge-overlapping` remains provisional because pinned Kakoune normalizes
non-identical overlaps while installing the initial selections, whereas its
duplicate command creates exact duplicates that selection-first invariants
forbid; no equivalent executable initial state has been proved. `capitalize`
remains provisional because the pinned comparator exposes lower, upper, and
swap case but no direct reviewed capitalize command, and no comparator sequence
has been approved. These honest gaps are not parity successes.

## Baseline and accounting

Kakoune is pinned to `018d402301696834f4ff8443b3cd3df70c13a137`. Immutable upstream hashes are:

| File | SHA-256 |
|---|---|
| `doc/pages/keys.asciidoc` | `045d9da44911dcefe7c7fb95e9b0388865d5a2f127b0d86d672c76fa3efca9fa` |
| `doc/pages/modes.asciidoc` | `de3cc318b55ecf8593f704116841c3881cf2429b720f359469e9700f60009f81` |
| `src/normal.cc` | `679a16d55ceb724174cdc9dd29eb926f80abce375f27d9bb9def9419bcfb606b` |

Each corpus token must decode through Emacs `kbd` to **exactly one** delivered input event. Thus a modified chord is one event, while a packed token such as `"n d"` is invalid rather than under-counted. Prompt characters, confirmations, prefixes, and mode exits must be separate tokens. Modified-event and prefix-transition diagnostics use the same validation.

Minimality metadata is attached only to specified executable records. Every executable record uses an explicit lower-bound argument; no fabricated review revision is recorded.

## Execution and observables

```sh
make golf                 # JSONL only
make command-golf         # executable metric gate (positive deltas fail)
make command-golf-table   # human TSV table only
./scripts/command-golf.sh --strict   # expected exit 1 at this checkpoint
```

Report mode does not merely count declarations:

1. Emacs validates the corpus and generates a data-only JSON manifest for every specified Kakoune record. The runner refuses executable overrides, resolves the binary inside the pinned flake package output, and verifies that package's actual Nix derivation directly references the separately exposed fixed-output source derivation before accepting the revision string.
2. The pinned binary consumes that manifest (no hardcoded case table), installs the declared fixture and initial selection, executes the exact event array, and checks bytes, raw selection descriptor, the declared empty or ordered-digest register contract, and the declared undo/history policy.
3. Each result carries an execution digest over a deterministic canonical encoding of the fixture bytes, complete initial state and selections, both full event arrays, expected bytes and state, effective observable policies, register oracle, undo policy, Kakoune descriptors, and comparator revision. Emacs requires an exact digest match before it accepts the artifact, then executes every specified selection-first event array through `execute-kbd-macro` and asserts the declared oracle before emitting a count. Fixture payloads are represented by hashes in the digest input and are never logged.

Changing a specified event, fixture, or expected state therefore fails report mode. Manifest IDs, descriptors, and event syntax are validated as data; neither runner evaluates arbitrary corpus Lisp or shell. The runner enters a Nix development environment containing explicit GNU coreutils (`timeout`, `base64`, `cmp`) and `jq`, so the declared Linux/Darwin paths do not rely on host `timeout`.

Every observable is `strict`, `semantic`, or `ignored` with a reason. Kakoune frontend mode is currently ignored because it is not reliably extracted; output never presents a fabricated measured mode. The registered `directed-cursor-locations` pure oracle has direction-aware raw-state tests for both editor representations, including one-character, wider, BOF/EOL/EOF, backward, and Unicode character-offset examples. No current executable contract uses semantic equivalence. Until reliable raw semantic state (including primary identity) is exported by both runners, schema validation rejects every semantic corpus record rather than accepting an unexercised claim.

JSON Lines use schema `selection-first-command-golf-v1` and omit fixture payloads, selected text, prompts, and register contents. Each executable record publishes both complete event arrays, counts and delta, modifier and prefix diagnostics for both editors, both executable provenance values, and each editor's minimality status, basis, comparator revision, and review revision. An absent independent review is encoded as JSON `null`, never invented. The result digest binds the record to the executable semantic manifest. Modifier classification uses one explicit canonical US-keyboard event-token table, including shifted symbols such as `~`, `<percent>`, and `_`; physical DVP ergonomics remains a separate human gate. The 46 executable records currently have zero positive deltas. The summary is `required_inventory: 88`, `specified: 46`, `provisional_requirements: 42`, and `positive_deltas: 0`. Thus `metric_gate` passes while `parity_claim` and `release_gate` remain blocked by the 42 visible requirements. The dedicated table command renders the same records without contaminating JSONL consumers.

## External Vimgolf inventory

The upstream-style corpus at `GOLF_DIR` (default `~/golf`) is an optional E2E
measurement layer, not part of the 88-requirement command-golf corpus and not a
Nix source input.  Use:

```sh
make vimgolf-inventory
make vimgolf-run
```

`vimgolf-inventory` validates every challenge directory, hashes `in`, `out`,
and `cmd`, counts one event per literal character or `<...>` token, and emits
JSONL without payload text.  It requires the exact mapped `<space>q` suffix and
reports those two save/exit events separately.  The fixture mapping explicitly
sets buffer-local `finaleol` to `present` before writing: every expected corpus
output has a final newline, while one input does not, and Kakoune 2026 otherwise
preserves that absence.  Reviewed selection-first translations live in the
data-only `test/selection-first-vimgolf-manifest.json`.  Each record binds the
challenge ID and complete event-token array to the exact `in`, `out`, and `cmd`
digests and declares the `final-bytes-only` oracle; the runner derives the event
count.  Duplicate or unknown IDs, stale or missing digests, malformed tokens,
native escape hatches, and save/exit events fail closed.  Challenges absent from
the manifest remain visible as `unsupported`; no sequence or score is inferred
from primitive command-golf cases.

The default manifest is also checked against the complete ID ledger in
`test/selection-first-vimgolf-required-ids.txt`, so deleting an admitted case
cannot silently turn it into `unsupported` while leaving `vimgolf-run` green.
Override manifests may intentionally describe a subset for disposable probes;
set `SELECTION_FIRST_VIMGOLF_REQUIRED_IDS` when an override also needs a fixed
required set.

`vimgolf-run` enters the pinned Nix development environment, rejects a Kakoune
revision mismatch, and executes both admitted editors against separate isolated
copies.  Selection-first events are decoded as data and delivered by one
`execute-kbd-macro` call through the real command loop; command resolution is
audited so the sequence cannot leave the shipped modal grammar.  A timeout,
editor error, or byte mismatch is retained in the case record and makes the
command fail only after the complete report.  The runner deliberately labels
both oracles `final-bytes-only`: it qualifies exact output bytes but does not
certify selections, direction, primary identity, registers, history, undo, or
minimality.  Reports contain IDs, statuses, counts, and fixture hashes, not
fixture or register payloads.

The first admitted selection-first case is `4d716c76919202611400002b`, executed
as `M-7 C i C-r # . SPC <escape>` in eight events.  The manifest now admits all
17 external challenges whose pinned Kakoune command uses register replay: thirteen `#`
register cases, one `.` source-selection case, and three quote-register cases.
Twelve alignment challenges are also admitted, covering `=`, `,`, repeated
same-line `&&` selections, and an alignment followed by preserved-selection
insertion, aligned two-column names, and backward-cursor alignment of C
parameter declarations, split Ruby keyword arguments, and aligned bilingual
vocabulary columns after removing numeric prefixes, plus zero-filled numeric
fields derived from generated alignment padding.  The new alignment evidence
also includes three regexp-defined table columns and a selected-word-end case
that combines captured register vectors with subset spacing.
Two further formatting cases cover fixed operator spacing with quoted-TAB
prompt payloads and selection-local splitting of Ruby attribute lists.
Fifteen challenges from the pinned split/join tranche are also admitted.  They
cover line filtering and deletion, counted register-vector duplication, fixed
delimiters, CSV/list reconstruction, repeated header-vector movement, and
structural fold-marker insertion.  Capture-template and typed-vector challenges
are also admitted.  Capture cases use `M-R` to rebuild complete selections from
Emacs regexp captures; reshape cases use `M-t` to transpose, zip, group,
stable-sort, or cyclically permute package-owned vector data.  Neither evaluates
code.  Every admitted case passes exact final bytes under both runners; the remaining 134
challenges are explicitly unsupported.  Several translations are
intentionally longer than the pinned Kakoune solution and establish capability
only, not command-golf minimality or parity.  The synthetic schema,
command-loop, mismatch, error, named-payload-token, and privacy tests are wired
into the canonical `make test` / `make check` paths and the Nix command-golf
check without depending on the external corpus.

The previously unsupported pinned commands containing `&` were also probed as
a tranche.  Nine are now admitted.  Four more are exact-byte reachable only
through long target-specific reconstruction sequences and remain unsupported
because they add little reusable grammar evidence (`4d1aa1d9b8cb34093200039f`,
`4fe354e8f73248000100002d`, `537a553282aa3e000222048a`, and
`4fbf8e303be58b0001000024`).  Of the other four, the Fibonacci grid
`5123331bb2bc340002000003` is now admitted through materializing display-column
projection and a signed-column staircase. `4d22038df74d0b11490000fb` is admitted
by projecting a 20-cell row, reversing source character vectors with data-only
reshape, and swapping mirrored glyphs. The remaining gaps require
capture-template replacement or structural iteration
(`5d745ea09a72d600095eb7b0` and `4e7dedb4f447090001000002`).

`4fcd8dc2ff37f20001000020` is admitted through source-column capture,
reordering, and pairwise paste; its target rows are not retyped.
Counted line creation plus the one-based index register admits
`4d1cc35a35b40650b800043a` and `5c4d042acfafb4000c9f06c2`. The data-only
numeric sequence register admits `54a480bb5db1600002939b54` from the four
source placeholder runs with start 10000 and step 1.
Logical-line stride projection admits `4d1a71c0b8cb34093200010b`: indices are
generated once, then 3-line and 5-line projections derive Fizz and Buzz labels.
Cyclic typed-vector permutation admits `50d0d80eaa503f000200001b` and
`56d70389bbbe462aff01d42a`; both rotate regexp-selected source values and paste
them pairwise without target literals or output reconstruction.
Raw matching-pair selection admits `5526aef5814f89118e00f23c`: `)` selects the
nested parenthesized source span, after which existing regexp, character-motion,
case, and plural insertion primitives derive the final identifiers.

The remaining 8 unsupported split/join challenges were classified without
target-output retyping. Four require further capture-template replacement or structural
iteration; one requires width-aware paragraph reflow; one needs
syntax-aware delimiter repair; and two are intent-dependent semantic rewrites.
Three additional capture-template translations reached exact final bytes but
remain unsupported because their target-specific reconstructions add little
durable grammar evidence: `5d745ea09a72d600095eb7b0` (996 events),
`5ed1805d1e2d61000670078f` (649), and
`4e31627b74ab580001000007` (1184).

## Corpus maintenance

### Update the pinned Kakoune baseline

1. Choose an immutable Kakoune commit and update every revision copy: `selection-first-command-golf-kakoune-revision` in the corpus, `revision` in `scripts/kakoune-command-golf.sh`, and both `rev`/`hash` package definitions in `flake.nix`.
2. Rebuild with `nix build path:.#kakoune-command-golf --no-link` and run `make golf`. Never update expected outcomes merely to silence a mismatch; inspect every changed raw descriptor and observable.
3. Run `make test`, `make command-golf`, and `nix flake check path:.`, then commit the baseline, corpus/oracle changes, and review evidence together.

### Review a shorter sequence

Reproduce the candidate with the pinned runner and the exact existing fixture and observables. If it is shorter and equivalent, replace the full Kakoune event array immediately, update the honest minimality status/basis, and set `review-revision` only after an independent review artifact or commit actually exists. Re-run the JSONL report and inspect the changed result digest; do not retain a longer comparator to make the delta look better.

### Add a case

Add the required ID to `selection-first-command-golf--required-inventory`, then add a specified corpus record only when it has a task-specific fixture and variants, complete selection-first and Kakoune event arrays (payload, confirmation, prefixes, and exits included), exact initial/raw/expected state, executable provenance, observable policies, and honest minimality evidence. Run the focused ERT, `make golf`, and `make command-golf`; the required inventory and specified totals must change together only when the contract is executable.

### Defer or keep a provisional requirement

Keep the inventory entry in place. Use `provisional` when the executable contract is not ready, or `deferred` only with a concrete reason and contract on both editor records; attach no events, counts, oracle, or minimality metadata. Both statuses remain visible in `provisional_requirements`, block `parity_claim`/strict release, and are never deleted or converted merely to make a gate green.

- Keep every required task visible; do not defer or remove hard tasks to make a gate green.
- Populate `review-revision` only with a real independent review artifact or Git commit.
- Do not claim parity while any required inventory item is provisional/deferred or any executable delta is positive.

## Key allocation checkpoint

Tasks 8 and 9 allocated only the dogfood candidates listed above. Grammar-derived ERT
proves exact key uniqueness and that no command sequence prefixes another.
