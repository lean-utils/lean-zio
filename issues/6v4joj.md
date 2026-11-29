lean-zio: lake test fails in a checkout started from another path's Lake build

Requires: none

The test script spawns the suite with `cwd := some __dir__` (`lakefile.lean:151`). `__dir__` is fixed when the lakefile is elaborated and stored in `.lake/config/0/lakefile.olean`. Lake reused that file in a checkout at another path (its trace holds the configuration's hash, not the path), so the script spawned in the old directory.

Seen in item tukihn's run at e2cd803, in the worktree `lean-zio-rr2-tukihn`:

    $ rr2 run -- lake test --
    error: no such file or directory (error code: 2)
      file: /Users/romanfrolow/personal_projects/lean-zio-rr2-ffgt5u
    $ grep -ac lean-zio-rr2-ffgt5u .lake/config/0/lakefile.olean
    1

`lean-zio-rr2-ffgt5u` no longer existed. After `lake -R build` (reconfigure) the same grep gave 0 and `lake test --` passed all checks on the same commit. rr2 starts a checkout with a clone of a Lake snapshot taken at another path (`Rr2/Integrate.lean`, `warm`, rr2 at fa8bbf2), so a later run's check, an integration's too, can meet this until the lakefile is fixed or the snapshot is replaced.

Wanted: the script takes the root package's directory when it runs (for one, from the workspace Lake gives a script), and a check that runs `lake test` in a copy of a built checkout at another path fails before the fix and passes with it.
