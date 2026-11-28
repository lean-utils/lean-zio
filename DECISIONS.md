# Decisions

The owner's standing rulings, by topic (`AGENTS.md`, Rule 5).

## The repository

- 2026-11-28, the user: lean-zio is split out of `lean-zio-http`, so that
  rr2-deck (the interface for rr2) can be built so that typing into Claude CLI
  is not blocked while much is being computed in some tab.
- 2026-11-28, the user, asked what rr2-deck's event loop rests on after the
  models' advice (options: extend lean-posix; lean-zio over lean-posix;
  lean-zio on zio): lean-zio on zio, the Zig library, mostly new code.
- 2026-11-28, the user: this repository, `lean-utils/lean-zio`, is public.

## File types

- 2026-11-28, the user: lean-zio is on zio, a Zig library, so it holds Zig
  (the choice above). The agent's rule in carrying it out, not the user's
  words: Zig files are admitted by exact path with a reason each, as in
  `lean-zio-http`.

## License

- Apache License 2.0, the owner's ruling for their Lean libraries and tools
  (2026-11-24, recorded in `lean-zio-http`'s `DECISIONS.md`).
