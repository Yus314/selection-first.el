# Contributing

This project is pre-release. Keep changes small, reversible, and backed by executable evidence.

Before submitting a change, run:

```bash
make test
make compile
make smoke
make benchmark
nix flake check path:.
```

Behavior fixes should include a regression test. Preserve the public SelectionSet facade: frontend code must not depend directly on private session representation. Native-command integration must retain ordinary Emacs command identity and command-loop behavior.

Do not include buffer contents, filenames, paths, minibuffer input, kill-ring values, or other personal editing data in fixtures or diagnostics. Reproduce failures in synthetic buffers.
