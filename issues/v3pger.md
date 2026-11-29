lean-zio: dev/.lake too keeps the run's check from recording a PASS

Question: should rr2's clean-tree test admit an ignored `.lake/` directory below the repository's root, so that lean-zio's `dev/.lake` does not keep an agent's check from recording a PASS?
Options: change rr2 to admit ignored `.lake/` directories at any depth | leave it: only integration records a PASS

Item ffgt5u moved lean-zio's tests and file check into the nested package `dev/`,
whose Lake workspace writes `dev/.lake/`. rr2's `cleanHead` (`Rr2/Passes.lean`,
rr2 at f3b2e7a) runs `git status --porcelain --untracked-files=all --ignored --
':(top)' ':(top,exclude).lake'`, which leaves out only the root's `.lake`. The
first option of item 46ab5k (move Zig's directories under `.lake/`) is therefore
no longer enough by itself; its second option (change rr2 to admit the ignored
directories) could cover both.

Seen in a fresh clone of the item's first commit after `.rr2/check` passed:
`git status --porcelain --untracked-files=all --ignored -- ':(top)'
':(top,exclude).lake' | cut -d/ -f1-2 | sort | uniq -c` listed `76 !!
dev/.lake` beside `.zig-cache/` and `zig-pkg/`. On the final commit,
`rr2 run -- lake test --` passed all checks and said the PASS will not be
recorded because the worktree is not clean.

A probe with Lake 5.0.0 (nightly-2026-11-19) showed `dev/.lake/config` written
even with `packagesDir` and `buildDir` of the nested package set under the root's
`.lake/`, so those settings alone do not avoid it. The change is in another
repository.
