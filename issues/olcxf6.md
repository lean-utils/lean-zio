lean-zio spike on macOS: build the first API and answer its eight points

Question: Start the lean-zio spike on macOS now?
Options: start now | not now

Build what `docs/decisions/0001-first-api.md` describes: `lakefile.lean`, a `build.zig` reduced to one library and its test, thin C, copied and adapted from `lean-zio-http` as that record says (record the source commit), the file rule with its exact-path exceptions and its pre-commit hook. `lean-zio-http` is not changed.

Check: `lake build` and `lake test` pass, and each of the record's eight points under "What the spike must show" has a recorded result.

Not started: the owner chose on 2026-11-28 to set up the issue queues first.
