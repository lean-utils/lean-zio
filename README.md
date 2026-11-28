# lean-zio

Lean 4 bindings to an event loop on [zio](https://github.com/lalinsky/zio), a
Zig library, for programs where Lean owns the loop and waits for events.

## Status

No code yet. The first API is described, provisionally, in
[docs/decisions/0001-first-api.md](docs/decisions/0001-first-api.md). The repository holds its
license, its rules for agents and the pinned Lean toolchain
(`lean-toolchain`).

## Rules

`AGENTS.md` is the shared policy of
[agent-kit](https://github.com/rofrol/agent-kit) and `AGENTS.lean.md` its
Lean rules; `AGENTS.project.md` holds this repository's own rules;
`DECISIONS.md` records the owner's standing rulings.

## License

Apache License 2.0, see `LICENSE`.
