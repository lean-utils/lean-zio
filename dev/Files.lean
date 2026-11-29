import LeanFiles.Index

/-! This repository's allowlist for the owner's file-type rule (`LeanFiles`):
`.lean` and `.md`, C under `c/`, and each other file by its exact path with its
reason (`DECISIONS.md`, "File types"). -/

namespace Files

def rule : LeanFiles.Rule where
  cDir := some "c/"
  exceptions := [
    { path := ".gitignore", reason := "git's ignore list" },
    { path := "LICENSE", reason := "the license" },
    { path := "lean-toolchain", reason := "the pinned toolchain, read by elan" },
    { path := "lake-manifest.json", reason := "Lake's record of the pinned dependencies" },
    { path := "dev/lake-manifest.json",
      reason := "Lake's record of the dependencies of the tests and the file check" },
    { path := "issues/ORDER", reason := "the queue's order, written by rr2" },
    { path := "build.zig", reason := "Zig reads its build from this name: the one library and its test" },
    { path := "build.zig.zon", reason := "Zig reads the zio pin from this name" },
    { path := "zig/src/loop.zig", reason := "the loop on zio, a Zig library" },
    { path := "zig/src/loop_test.zig", reason := "the loop's test, run by zig build test" },
    { path := ".rr2/check", reason := "the gate rr2 runs at integration: one line naming `lake test`",
      text := some "#!/usr/bin/env -S lake test --\n" }
  ]
  executables := [".rr2/check"]

end Files
