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

- 2026-11-28, the user: the API the models proposed is accepted (a loop Lean
  owns, readiness of any descriptor, signals, process exits, a cross-thread
  wake, a wait returning events); what to take from `lean-zio-http` and how
  Zig files are admitted are for the session and the models to decide;
  `lean-zio-http` moves to lean-zio later. Decided in
  [docs/decisions/0001-first-api.md](docs/decisions/0001-first-api.md).

- 2026-11-28, the user, asked whether to start the spike: first the issue
  queues of lean-zio and rr2-deck.

- 2026-11-28, the user, asked whether to push the new commits of rr2-deck and
  lean-zio (without force): push, and do not ask (the answer, translated).
  The agent's reading of its scope, not the user's words: ordinary,
  fast-forward pushes of these two repositories' `main`, after their checks
  and a secret scan.

## File types

- 2026-11-28, the user: lean-zio is on zio, a Zig library, so it holds Zig
  (the choice above). The agent's rule in carrying it out, not the user's
  words: Zig files are admitted by exact path with a reason each, as in
  `lean-zio-http`.
- 2026-11-29, the agent on item olcxf6, carrying out that rule and
  `docs/decisions/0001-first-api.md` (not the user's words): the exceptions of
  `Files.lean` (since item ffgt5u `dev/Files.lean`, with
  `dev/lake-manifest.json` added as Lake's second record) are `.gitignore`,
  `LICENSE`, `lean-toolchain`,
  `lake-manifest.json`, `issues/ORDER`, `build.zig`, `build.zig.zon`,
  `zig/src/loop.zig` and `zig/src/loop_test.zig`, each with its reason there; C
  is under `c/`.
- 2026-11-29, the user, on item q5mhnt: add `.rr2/check`, declaring `lake test`
  as rr2's check (approved; not chosen: leave the repository without it). The
  agent's rule in carrying it out, not the user's words: it is an exception of
  `Files.lean` by exact path, with its whole text and the executable bit.

## Dependencies

- 2026-11-29, the owner on item ffk2s2 (zio reports a refused kqueue
  registration as readiness): fix it in a zio fork under `lean-utils`, pin that
  and offer it upstream, before rr2-deck relies on the loop. Not chosen: only
  report it upstream and keep the pin | leave it and keep the documented limit.
  The fork's record is [docs/forks.md](docs/forks.md).
- 2026-11-29, the owner on item 2s7h2t (zio's `ProcessWait` called a blocking
  `waitpid` on any event of its kqueue backend): fix it in the same zio fork as
  `PipePoll` and offer it upstream. Not chosen: only report it upstream | leave it
  and keep the documented limit. The agent's note, not the owner's words: the fix
  does not cover a refusal with `ESRCH` for a child that is still ending, which
  stays open ([0002](docs/decisions/0002-spike-results.md), "Defects found in
  zio"; [forks.md](docs/forks.md)).

- 2026-11-29, the owner on item xikfph (a `kevent` call with more failing changes
  than zio's event list holds fails, zio keeps the changes, and every later wait
  fails): include it in the zio fix and offer it upstream. Not chosen: only report it upstream | leave it as
  a documented limit. The fork's record is [docs/forks.md](docs/forks.md).

- 2026-11-29, the owner on item ffgt5u: move the tests' and the file check's
  dependencies (`lean-posix`, `lean-files`) to a nested package that requires
  this one, so that consumers do not fetch them. Not chosen: keep the root
  requires. Recorded in
  [docs/decisions/0001-first-api.md](docs/decisions/0001-first-api.md), "The
  nested package".

## License

- Apache License 2.0, the owner's ruling for their Lean libraries and tools
  (2026-11-24, recorded in `lean-zio-http`'s `DECISIONS.md`).
