# Feature expansion admission ledger

Implementation, automated verification, comparator certification, and human
acceptance are independent states. A feature is **implemented** only when its
pure backend and real frontend command-loop tests pass. That label is not a
command-golf parity claim.

Baseline before this tranche: 474 normal ERT tests, 3 minimal smoke tests,
44 executable command-golf cases, and 42 provisional requirements.

| Object | User task | Exact semantics | Implementation | ERT | Comparator | Human | Candidate key | Blocker |
|---|---|---|---|---|---|---|---|---|
| Number | Select the standalone integer at each directed cursor | Portable v1 contract below | Implemented | 493/493 pass | Provisional | Pending | `z n` / `Z n`; extend uses `M-z n` / `M-Z n` | Pinned Kakoune changes a backward number selection to forward; strict mixed-direction parity is not established |
| Paragraph | Select the containing paragraph | Portable v1 contract below | Implemented | 493/493 pass | Provisional | Pending | `z p` / `Z p`; extend uses `M-z p` / `M-Z p` | Pinned Kakoune normalizes backward direction and exposes inconsistent count-2 inner/whole expansion |
| Argument | Select the containing argument | Portable v1 contract below | Implemented | 493/493 pass | Provisional | Pending | `z u` / `Z u`; extend uses `M-z u` / `M-Z u` | Mixed-direction and syntax-table equivalence are not certified against pinned Kakoune |
| Indentation block | Select the containing indentation block | Portable v1 contract below | Implemented | 493/493 pass | Provisional | Pending | `z i` / `Z i`; extend uses `M-z i` / `M-Z i` | Pinned Kakoune ignores count and normalizes backward direction |
| Regexp-search motion | Search independently from every directed cursor; replace or extend | No wrap; positive count; atomic missing/empty/collision rejection; source direction/anchor and primary preservation | Implemented | Focused backend/frontend ERT pass | Provisional | Pending | `/`, `M-/`, `C-/`, `C-M-/`; repeat `M-r` | Pinned Kakoune wraps and merges, and its forward start/extend rules differ; strict parity is not claimed |
| Counted word motion | Move or extend every directed cursor to an Emacs word boundary | Positive count; owner syntax/narrowing; atomic boundary/staleness/collision rejection; source order/ID/primary preservation | Implemented | Focused frontend ERT pass | Not evaluated | Pending | `b`, `w`, `B`, `W` | No comparator or human qualification has been performed |

### Counted word motion admission

**Implemented:** `b`/`w` replace from each old cursor and `B`/`W` retain each
source anchor. All four commands accept the existing positive numeric-prefix
route, evaluate the immutable snapshot in its owner buffer, and reject missing
counted boundaries, stale tick or narrowing, and colliding results atomically.

**Comparator:** not evaluated. This tranche makes no Kakoune parity claim.

**Human:** pending. No dogfood or independent qualification is claimed.

### Regexp-search motion admission

**Implemented:** the five proposed one-event keys have distinct `kbd` vectors
and did not alias an existing grammar entry.  The backend validates snapshot
tick and narrowing before owner-buffer reads, preserves source identity and
direction contracts, and rejects the entire result on a missing, zero-width,
duplicate, or overlapping match.  Successful publication alone updates the
position-free repeat recipe.  Backward positive count uses repeated native
`re-search-backward` semantics from each cursor without allocating a list of
prefix matches; only the requested match is subject to zero-width rejection.
Direct search and repeat share complete publication compensation.
Initial invocation starts at the directed cursor.  Repeat starts beyond the
current normalized range—end for forward and beginning for backward—so
preserving a source direction opposite to search direction cannot reselect the
same range.  This boundary policy is executor state and adds no positions to the
recipe.

**Comparator:** provisional.  Inspection of pinned Kakoune
`018d402301696834f4ff8443b3cd3df70c13a137` (`normal.cc` and `selectors.cc`)
shows forward search beginning after the inclusive selection maximum,
wrap-enabled matching, `sort_and_merge_overlapping` for replace, and range
merging for extend.  Selection-first deliberately keeps its half-open directed
cursor, no-wrap, no-merge, source-direction, and source-anchor guarantees.

**Human:** pending.  No dogfood or independent qualification is claimed.
| Nested object | Split each source selection into contained object results | Pinned semantics investigated below | Deferred; no command admitted | No new ERT | Rejected as a count alias | Pending | None | One-to-many IDs/primary/repeat policy is unresolved; pinned nested indentation is unimplemented |

## Number object v1

- Token: optional ASCII minus followed by one or more ASCII digits.
- Decimal points, exponents, radix prefixes, plus signs, digit separators, and
  non-ASCII digits are deferred.
- Period, comma, and apostrophe count as numeric continuation only when they
  bridge ASCII digits. Thus `12.3` and `1,000` reject from every fragment, while
  ordinary prose punctuation in `12. Next` and `12, next` remains a boundary.
- A token adjacent to an ASCII letter or underscore is rejected independently
  of the active syntax table, so `x12`, `12x`, and `_12` are not number objects.
  Apostrophe/comma-separated forms such as `1'000` and `1,000` are also rejected
  from every numeric fragment and half-open endpoint. Numeric-looking unsupported
  forms such as `+12`, `12.3`, `1e3`, `0x12`, and `--12` fail atomically rather
  than selecting a partial integer.
- The directed cursor may be on any token character or at its half-open end.
- Inner and whole are deliberately identical in v1; both grammar prefixes remain
  available because the closed object family is uniform.
- Count 1 is supported. Other positive counts are rejected because numbers do
  not nest.
- The transform preserves IDs, logical order, direction, and primary identity;
  it reads only the snapshot owner after tick/narrowing validation and rejects
  duplicate or overlapping outputs before installation.

Suffix `n` is allocated because pinned Kakoune documents and implements `n` for
its number object, the existing closed prefix maps had no `n` suffix, and the
generated grammar proves complete-key uniqueness. Both editors therefore need
two input events for the comparable singleton task. Certification remains
provisional: pinned revision
`018d402301696834f4ff8443b3cd3df70c13a137` selected `-120` as raw
`1.3,1.6` for both `<a-i> n` and `<a-a> n`, but an adversarial backward
`1.5,1.3` selection also became forward `1.3,1.6`. selection-first intentionally
preserves backward direction, so no strict mixed-direction comparator record was
promoted.

## Paragraph object v1

- A paragraph is a maximal run of lines that are not completely empty. A line
  containing spaces or tabs remains paragraph content.
- Inner bounds include all content-line newlines but no following empty-line
  separators. Whole bounds additionally include the following separator run.
- The first newline in a separator run remains the previous paragraph's
  half-open boundary; the last separator newline selects the next paragraph.
  A singleton prefers the previous paragraph unless it begins at BOF, where it
  selects the following paragraph. Interior separator positions are rejected
  as ambiguous.
- BOF, EOF, narrowing, mixed directions, non-first primary, collisions,
  selection history, and position-free repeat use the shared object invariants.
- Only count 1 is supported; paragraphs are not treated as nested objects.

Suffix `p` is allocated because it is free in the closed object grammar and both
selection-first and pinned Kakoune reach paragraph selection in two events.
Disposable pinned probes on `aa\nbb\n\n\nccc\n\ndd\n` confirmed matching inner
and whole byte ranges from ordinary content positions. Certification remains
provisional because pinned Kakoune rewrites a backward source as forward, while
selection-first preserves direction; additionally, pinned count 2 left the
inner range unchanged but extended the whole range. No strict observable was
ignored to force promotion.

## Argument object v1

- Matched `()`, `[]`, and `{}` are argument containers. Commas and semicolons
  split only their current container; nested-container separators do not split
  an outer argument.
- Syntax-table strings and comments hide structural characters. Mismatched or
  unclosed accessible structure rejects the complete operation conservatively.
- Inner trims spaces, tabs, newlines, and carriage returns. Empty arguments are
  rejected rather than represented as ambiguous empty selections.
- Whole ownership follows pinned Kakoune: first owns the following separator
  plus following blanks, middle owns the following separator, and last owns the
  preceding separator. A sole argument owns no separator.
- Opening and closing delimiters choose first and last; a separator chooses the
  preceding argument. Current-character semantics precede the standard
  half-open previous-character fallback.
- Positive count chooses enclosing containers from innermost outward. The index
  is built once per invocation, then every result is validated together while
  preserving IDs, logical order, direction, and primary.

Suffix `u` matches pinned Kakoune and was free in the closed grammar. Disposable
probes on `f( aa,  bb, cc )` returned raw Kakoune descriptors `1.4,1.5`,
`1.9,1.10`, and `1.13,1.14` for inner, and `1.3,1.8`, `1.7,1.11`, and
`1.11,1.15` for whole. These match the portable v1 singleton bytes in two
events. The inventory remains provisional: direction preservation and
syntax-table comment/string behavior have not yet passed a strict shared
observable fixture on both runners.

## Indentation-block object v1

- Visual indentation expands spaces by one column and tabs to the next owner
  buffer `tab-width` boundary.
- The block extends across blank lines and lines at least as indented as the
  cursor line, stopping at the first less-indented nonblank line on each side.
- A blank cursor line inherits the nearest previous nonblank indentation; only
  when none exists does it inherit the next nonblank line. All-whitespace
  accessible buffers reject atomically.
- Inner trims whitespace-only boundary lines; whole retains them. Internal blank
  lines remain part of both forms.
- Point-max receives the shared previous-character fallback. Count is restricted
  to one because pinned Kakoune accepts but ignores larger counts.
- The owner-buffer line index and nearest-less-indented boundaries are built in
  one linear-time preprocessing pass per invocation; each selection uses binary
  line lookup and constant-time bounds. Result IDs, order, directions, primary,
  collision rejection, history, and repeat use the shared object contracts.

Suffix `i` matches pinned Kakoune and is unambiguous beneath the closed object
prefixes despite normal-state `i` remaining insertion. Pinned probes on
`root\n\n  a\n    deep\n  b\n\nnext\n` returned `3.1,5.4` for inner and
`2.1,6.1` for whole; count 2 returned the same ranges. The byte ranges and
two-event sequences match selection-first, but pinned Kakoune rewrites a
backward source forward, so strict certification remains provisional.

## Nested-object disposition

Disposition: **distinct from enclosing count; defer rather than add an alias or
an incomplete command**.

Pinned Kakoune's nested operation is a one-to-many transform over the contents
of every current selection. It is not another spelling of surrounding-object
count. On `(a) (b) ((c))`, an inner nested-parentheses probe over the complete
range produced three selections (`1.10,1.12`, `1.2,1.2`, and `1.6,1.6`), while
count 2 produced only the depth-2 `1.11,1.11`. By contrast, count 2 on the
surrounding inner-parentheses command at `c` produced one enclosing
`1.10,1.12` selection. Pinned `select_nested_arguments` similarly splits each
source range at top-level separators, while `select_nested_indents` throws
`nested indents are not implemented`.

The current selection-first object contract deliberately maps each source ID to
exactly one result and preserves that ID, logical position, direction, and
primary identity. A faithful nested operation must instead define deterministic
child IDs, source-to-many ordering, primary inheritance, overlap/collision
policy across different parents, repeat at new ranges, and selection-history
round trips. Adding a key before those policies exist would silently weaken the
closed object guarantees; treating positive enclosing count as equivalent would
be observably false. No key or alias is therefore allocated in this tranche.
Future admission requires a separate typed one-to-many transform contract and a
strict shared comparator fixture; it is not blocked from later implementation.

## Input-method committed-text spike

Disposition: **blocked; keep the closed adapter unchanged**.

A disposable Emacs 31 probe confirmed that `input-method-function` participates
in `read-key-sequence-vector`, whereas `read-event` bypasses that translation.
The supported event-list path can deliver committed characters individually,
which the existing `self-insert-command` remap already handles inside one typing
episode. It does not expose the original multi-character commit boundary, so it
cannot prove one immutable edit plan per IME commit.

A synthetic input method returning one string event produced a key vector such
as `["日🙂"]`, but neither the batch map nor an attempted `[t]` default binding
resolved that string event to a command. Adopting the attempted catch-all would
therefore leave the real command loop unsupported while also widening the closed
key boundary. The experiment and its failing test were removed rather than
shipping an unproven adapter.

`selection-first-batch-insert-string` remains the explicit atomic boundary for
an integration that already owns committed text. Automatic IME/preedit support
should be reopened only when an input method exposes a reliable committed-text
callback (including cancel/failure semantics) that can call this boundary once
without replaying arbitrary commands. Preedit mirroring remains out of scope.
