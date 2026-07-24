# Pinned Kakoune command-golf runner

`../../scripts/kakoune-command-golf.sh MANIFEST RESULTS` executes Kakoune at exactly `018d402301696834f4ff8443b3cd3df70c13a137`. The top-level `scripts/command-golf.sh` generates the manifest from the validated corpus; this runner contains no duplicate case IDs, fixtures, events, or oracles.

Each case starts with `-n` and the dummy UI in a fresh temporary directory. The runner installs the manifest selection with built-in `select`, executes the exact event array, and checks final bytes, raw codepoint selection descriptors, the declared empty-register postcondition, and undo for text-changing cases. Manifest IDs, selection descriptors, and event characters are allowlisted before interpolation; corpus data is never evaluated as shell or Kakoune source.

Provenance is asserted from the executed binary's `kak -version`; the Nix package uses fixed-output source hash `sha256-ha9B0BrckJa4SmR2niEcE869H2LF5XSfvxEiSE3UFqg=`. The runner resolves GNU `timeout` from the Nix development environment, which explicitly includes coreutils and `jq` on every flake system.

The Task 16 inventory has 39 specified executable contracts and 47 provisional requirements. Provisional names are not doc-reviewed or executable cases, never enter this manifest, and receive no counts. Frontend mode is not exported or claimed. Personal kakrc files and persistent server state are never loaded.

Use `./scripts/command-golf.sh` rather than invoking this internal two-file interface manually. Result JSON lines contain IDs and verification metadata only; they do not print fixtures, selected text, register payloads, prompt text, or user data.
