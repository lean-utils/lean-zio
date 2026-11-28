# lean-zio's own rules for agents

Rules specific to this repository. The shared policy is in `AGENTS.md` and
the Lean rules are in `AGENTS.lean.md`, both copied verbatim from agent-kit;
nothing here repeats them.

- Everything in files is in English.
- A dependency is pinned by commit; a new one needs approval as `AGENTS.md`
  says.
- The Zig side is admitted by exact path, with a reason per file, never as a
  whole directory (`DECISIONS.md`, "File types").

## Status

No code yet. The first consumer is rr2-deck. The first API is described,
provisionally, in `docs/decisions/0001-first-api.md`.

## Architecture map

None yet. Each module's responsibility, interface and allowed dependencies,
the trust assumptions, the owned persistent data and the verification
commands are recorded here as they appear.
