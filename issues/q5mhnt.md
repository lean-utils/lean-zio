Declare lake test as lean-zio's rr2 check

Question: should lean-zio declare `lake test` in `.rr2/check`?
Options: add it, approved by the owner | leave the repository without it

Without `.rr2/check` rr2 records no PASS for a tree, and integration cannot
reuse a run's result. rr2 refuses a branch that changes the file without the
owner's approval, so olcxf6 did not add it. `lake test` takes about a minute and
needs Zig 0.17.1 on macOS.
