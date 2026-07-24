# Command-golf Task 6 product checkpoint

This harness maintains a finite inventory of required editing tasks. It does **not** claim Kakoune parity, and the inventory must not be confused with an executable corpus.

## Honest coverage states

The current inventory has 81 named required tasks:

- **8 specified and executable contracts**: `next-character`, `previous-character`, `reverse-direction`, `regexp-accessible-buffer`, `split-multiline-lines`, `non-yanking-delete`, `uppercase`, and `lowercase`;
- **73 provisional requirements**: visible, release-blocking task names whose fixtures, variant coverage, exact outcomes, comparator sequences, and shortest-known evidence have not yet been specified and reviewed.

Provisional requirements deliberately contain no event sequence, count, delta, fixture, oracle, minimality approval, or review revision. They are not “documentation-reviewed cases” and do not support a parity claim. Report output publishes only the eight executable counts and separately reports `provisional_requirements: 73`.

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
make golf
./scripts/command-golf.sh
./scripts/command-golf.sh --strict   # expected exit 1 at this checkpoint
```

Report mode does not merely count declarations:

1. Emacs validates the corpus and generates a data-only JSON manifest for every specified Kakoune record. The runner refuses executable overrides, resolves the binary inside the pinned flake package output, and verifies that package's actual Nix derivation directly references the separately exposed fixed-output source derivation before accepting the revision string.
2. The pinned binary consumes that manifest (no hardcoded case table), installs the declared fixture and initial selection, executes the exact event array, and checks bytes, raw selection descriptor, register contract, and undo where a text change occurred.
3. Each result carries an execution digest over a deterministic canonical encoding of the fixture bytes, complete initial state and selections, both full event arrays, expected bytes and state, effective observable policies and check flags, Kakoune descriptors, and comparator revision. Emacs requires an exact digest match before it accepts the artifact, then executes every specified selection-first event array through `execute-kbd-macro` and asserts the declared oracle before emitting a count. Fixture payloads are represented by hashes in the digest input and are never logged.

Changing a specified event, fixture, or expected state therefore fails report mode. Manifest IDs, descriptors, and event syntax are validated as data; neither runner evaluates arbitrary corpus Lisp or shell. The runner enters a Nix development environment containing explicit GNU coreutils (`timeout`, `base64`, `cmp`) and `jq`, so the declared Linux/Darwin paths do not rely on host `timeout`.

Every observable is `strict`, `semantic`, or `ignored` with a reason. Kakoune frontend mode is currently ignored because it is not reliably extracted; output never presents a fabricated measured mode. The registered `directed-cursor-locations` pure oracle has direction-aware raw-state tests for both editor representations, including one-character, wider, BOF/EOL/EOF, backward, and Unicode character-offset examples. No current executable contract uses semantic equivalence. Until reliable raw semantic state (including primary identity) is exported by both runners, schema validation rejects every semantic corpus record rather than accepting an unexercised claim.

JSON Lines use schema `selection-first-command-golf-v1` and omit fixture payloads, selected text, prompts, and register contents. Reports publish modifier and prefix diagnostics for both editors. Modifier classification uses one explicit canonical US-keyboard event-token table, including shifted symbols such as `~`, `<percent>`, and `_`; physical DVP ergonomics remains a separate human gate. The eight executable records have zero positive deltas: two are -1 and six are 0. The release gate remains blocked by 73 provisional requirements.

## Corpus maintenance

- Keep every required task visible; do not defer or remove hard tasks to make a gate green.
- Promote a provisional requirement only after adding task-specific fixture/variants, initial state, complete events (including payload and exits), expected raw/canonical outcomes, executable extraction, and honest minimality evidence.
- Populate `review-revision` only with a real independent review artifact or Git commit.
- A discovered shorter pinned Kakoune sequence must replace the comparator immediately.
- Do not claim parity while any required inventory item is provisional or any executable delta is positive.

## Key allocation checkpoint

Task 6 allocated only the keys listed above. This checkpoint does not assign
additional keys or reinterpret existing bindings.
