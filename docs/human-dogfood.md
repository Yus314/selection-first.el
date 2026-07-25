# Human dogfood: native extra cursors and typing episodes

This fixture is for the first subjective evaluation after integrating native
extra cursors with typing episodes.  It deliberately loads neither personal
Emacs configuration nor personal documents.

## Start

From the repository root:

```bash
./scripts/human-dogfood.sh
```

The launcher uses the explicit-state Emacs prototype by default:

```text
/home/kaki/worktrees/emacs-extra-cursors-explicit-state/src/emacs
```

Override it when needed:

```bash
EMACS_ROOT=/path/to/emacs-tree ./scripts/human-dogfood.sh
# or
EMACS_BIN=/path/to/emacs ./scripts/human-dogfood.sh
```

No installation, default-config change, network access, or document write is
performed.  Closing this Emacs discards the fixture buffer.

## Scope and decision gate

Evaluate only questions that automated tests cannot settle:

1. Do primary and secondary cursors look like equal members of one SelectionSet?
2. Do normalized before/after boundaries make `i`, `a`, and `;` predictable?
3. Does one typing episode feel like one undo action?
4. Are TAB, wide glyph, RTL, EOL, EOF, scrolling, and window transitions visually
   trustworthy?

This round also qualifies ordered primary cycling and its native cursor handoff.

## Checklist

The launched Emacs displays the same checklist in a right-side guide window.
The disposable left buffer starts with three mixed-direction selections.

### A. Normalized before/after insertion

1. Confirm three equally solid box cursors: one primary and two secondary.
2. Confirm the reverse `beta` selection has its cursor on the left endpoint.
3. Press `i`, type `X`, then Escape.  `X` should appear before all selections.
4. Run `M-x selection-first-human-dogfood-reset-directed`.
5. Press `a`, type `Y`, then Escape.  `Y` should appear after all selections.
6. Reset, note the insertion locations, then press `;`.  The visual anchor/cursor
   direction should swap, but repeating `i X` or `a Y` should use the same spatial
   insertion locations as before the reversal.
7. Reset, note `Sel N:1/3`, then press `]` and `[`. The primary box should cycle
   forward/backward (wrapping at the ends), the old primary should remain as an
   extra cursor, and the lighter should change to `Sel N:2/3` then `Sel N:1/3`.

### B. One-undo typing

1. Run `M-x selection-first-human-dogfood-reset-typing`.
2. Press `c`, type several characters, then Escape.
3. Press `u` exactly once.  The entire episode should revert.
4. Reset and repeat for `i` and `a`.

### C. Display boundaries and lifecycle

1. Run `M-x selection-first-human-dogfood-reset-edges`.
2. Inspect TAB, Japanese wide glyphs, RTL text, EOL, and EOF.
3. Move with `n`/`d`, resize, and scroll.
4. Use `C-x 2`, select the other window, and return.  Extra cursors should leave
   and return without residue or flicker that harms orientation.

## Report an observation

Record only consequential observations:

```text
Scenario:
Exact keys:
Expected:
Actual:
Category: semantic / visual / lifecycle / performance
Impact on editing confidence:
Screenshot, if visual:
```

A useful pass result is also evidence.  For example:

```text
PASS: normalized i/a and direction-only ; felt predictable; c/i/a each reverted with one u;
TAB/CJK/RTL/EOL/EOF and leave/return showed no distracting mismatch.
```

## Automated readiness check

The launcher itself has a noninteractive GUI readiness check:

```bash
nix shell nixpkgs#xvfb-run --command ./scripts/human-dogfood.sh --check
```

Expected output:

```text
DOGFOOD_READY scenarios=3 selections=3 extras=2 primary=box isolated=1
```

This verifies only fixture startup and native cursor installation.  It does not
replace the human evaluation above.
