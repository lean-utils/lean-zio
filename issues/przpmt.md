Tag a lean-zio commit for its consumer and test a build from an outside package

Requires: none

rr2-deck may pin lean-zio only at a commit that carries a `pin/<sha12>` tag (`AGENTS.md`, Rule 6). `git tag` listed no tag and nothing checks that a package which requires lean-zio builds and links (Zig 0.17.1, `extern_lib leanzio`). Seen at 8d9124e.

Check: a package outside this repository's directory requires lean-zio at the commit by its git URL, builds an executable that creates a loop and closes it, and runs it; the way to repeat it is part of the check or recorded. The run makes no tag: after integration the coordinator tags the commit on main with an annotated `pin/<sha12>` tag, and pushing it needs the owner's go, since lean-zio is not in rr2's registry.
