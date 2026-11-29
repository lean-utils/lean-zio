# lean-zio's own rules for agents

Rules specific to this repository. The shared policy is in `AGENTS.md` and
the Lean rules are in `AGENTS.lean.md`, both copied verbatim from agent-kit;
nothing here repeats them.

- Everything in files is in English.
- The queue is `issues/ORDER` with one `issues/ID.md` per item, in rr2's
  format: sections `## Next, in order`, `## Proposed`, `## Needs a decision`;
  one `ID TITLE` line per item, ID six characters of a-z and 2-7; the item's
  file starts with its title. It changes only through `rr2 issue
  add|move|edit|finish|decide`, which takes the queue's lock and commits each
  change at once; never by hand or with `ad issue`. An agent rr2 runs on an
  item changes no file under `issues/`.
- A dependency is pinned by commit; a new one needs approval as `AGENTS.md`
  says.
- The Zig side is admitted by exact path, with a reason per file, never as a
  whole directory (`DECISIONS.md`, "File types").

## Status

A spike on macOS. The API is provisional (`docs/decisions/0001-first-api.md`);
the measurements, limits and open defects are in
`docs/decisions/0002-spike-results.md`. The first consumer is rr2-deck. At each
update of the zio pin, recheck that record's findings.

## Architecture map

| Module | Responsibility and interface | May depend on |
|---|---|---|
| `LeanZio/Loop.lean` (root `LeanZio.lean`) | The public API; each declaration's doc comment is its contract | `c/glue.c` through `@[extern]`; no Lean package |
| `c/glue.c` | Lean objects around the C ABI of the loop; no policy | `lean.h`, the `lz_*` exports |
| `zig/src/loop.zig` | The loop: slots and tokens, thread ownership, signals, waker; calls no Lean code | zio (`zio.ev`), libc |
| `build.zig`, `lakefile.lean` | The static library `leanzio` and its traced build | Zig, Lake |
| `dev/` (a nested package), `c/test_support.c` | `dev/Tests/`: `lake test` | `LeanZio`, `lean-posix` (tests only) |
| `dev/Files.lean`, `dev/FilesCheck.lean`, `dev/SetupHooks.lean` | The file-type rule, its check and hook installer | `lean-files` |
| `lakefile.lean`, `PreCommit.lean` | The root package, which requires no package; its test driver and `lake exe pre-commit` run `dev/` | nothing |

Trust assumptions, none of them proved: macOS's kqueue, signals and PTYs behave
as measured; zio's `zio.ev` keeps one completion per arm and reaps with
`waitpid`; the C and Zig code is memory safe; the program is the only reaper of
a watched pid and keeps an armed descriptor open. The signal dispositions of
the process are shared with its other code.

Owned persistent data: none.

The manifest of `dev/` is updated with `lake -d dev update --keep-toolchain`
(without the flag Lake writes a second toolchain pin, `dev/lean-toolchain`).

Verification: `lake build` and `lake test`. rr2's gate (`.rr2/check`) is
`lake test`; rr2 refuses a branch that changes it without the owner's approval.
