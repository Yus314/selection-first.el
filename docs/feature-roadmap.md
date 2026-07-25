# Feature expansion admission ledger

Implementation, automated verification, comparator certification, and human
acceptance are independent states. A feature is **implemented** only when its
pure backend and real frontend command-loop tests pass. That label is not a
command-golf parity claim.

Baseline before this tranche: 474 normal ERT tests, 3 minimal smoke tests,
44 executable command-golf cases, and 42 provisional requirements.

| Object | User task | Exact semantics | Implementation | ERT | Comparator | Human | Candidate key | Blocker |
|---|---|---|---|---|---|---|---|---|
| Number | Select the standalone integer at each directed cursor | Portable v1 contract below | Implemented | 480/480 pass | Provisional | Pending | `z n` / `Z n`; extend uses `M-z n` / `M-Z n` | Pinned Kakoune changes a backward number selection to forward; strict mixed-direction parity is not established |
| Paragraph | Select the containing paragraph | Not frozen | Planned | Not started | Provisional | Pending | `p` suffix candidate | Boundary and separator policy not probed |
| Argument | Select the containing argument | Not frozen | Planned | Not started | Provisional | Pending | `u` suffix candidate | Parser and separator ownership not probed |
| Indentation block | Select the containing indentation block | Not frozen | Planned | Not started | Provisional | Pending | `i` suffix candidate | Tabs, blanks, and enclosing-level policy not probed |
| Nested object | Select nested/enclosing object results | Disposition not frozen | Investigation required | Not started | Provisional | Pending | None | May be redundant with existing positive-count enclosing objects |

## Number object v1

- Token: optional ASCII minus followed by one or more ASCII digits.
- Decimal points, exponents, radix prefixes, plus signs, digit separators, and
  non-ASCII digits are deferred.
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
