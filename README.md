# lean-zio

Lean 4 bindings to an event loop on [zio](https://github.com/lalinsky/zio), a
Zig library, for programs where Lean owns the loop and waits for events.

## Status

A spike, macOS only: the library `LeanZio` (one loop: readiness of a
descriptor, a child's exit, signals, a wake from another thread). Its API is
provisional: it is described in
[docs/decisions/0001-first-api.md](docs/decisions/0001-first-api.md), and what
the spike measured, with the limits and the defects found in zio, in
[docs/decisions/0002-spike-results.md](docs/decisions/0002-spike-results.md).
zio is built from a fork ([docs/forks.md](docs/forks.md)). `/dev/tty` cannot be
watched on macOS: arming it ends in a `failed` event.

The first consumer is rr2-deck.

## Build

Needs the pinned Lean toolchain (`lean-toolchain`) and Zig 0.17.1.

```sh
lake build   # the library
lake test    # the file check, the Zig tests, the glibc target check and the tests
lake -d dev exe setup-hooks   # the file check as git's pre-commit hook
```

Run them from the repository's root. The package itself requires no Lake
package; the tests and the file check, with their dependencies, are the nested
package `dev/`.

rr2 runs `lake test` on each candidate before it integrates it (`.rr2/check`).

## Rules

`AGENTS.md` is the shared policy of
[agent-kit](https://github.com/rofrol/agent-kit) and `AGENTS.lean.md` its
Lean rules; `AGENTS.project.md` holds this repository's own rules;
`DECISIONS.md` records the owner's standing rulings.

## License

Apache License 2.0, see `LICENSE`.
