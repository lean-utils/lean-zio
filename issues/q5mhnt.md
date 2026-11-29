Declare lake test as lean-zio's rr2 check

Decided by owner 2026-11-29: add it, approved by the owner. Not chosen: leave the repository without it.

Decided by the user 2026-11-29: integrate run 44485-1795911082268037, branch `rr2/q5mhnt` at 176703c237d8, which adds `.rr2/check` running `lake test`.

Without `.rr2/check` rr2 records no PASS for a tree, and integration cannot
reuse a run's result. rr2 refuses a branch that changes the file without the
owner's approval, so olcxf6 did not add it. `lake test` takes about a minute and
needs Zig 0.17.1 on macOS.
