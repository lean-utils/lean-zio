import Tests.Terminal
import Tests.Events
import Files

/-! `lake test`: the file rule, the root's `pre-commit`, the Zig loop's tests,
the check of the build's target and the eight points of
`docs/decisions/0001-first-api.md`, "What the spike must show". The root
package's `lake test` runs the suite from the repository's root, with no
argument. With a child's name the program is a child of one of those tests. -/

open Tests

/-- A hang fails the run: SIGALRM ends the process that waits this many seconds. -/
private def hangSeconds : UInt32 := 300

private def command (cmd : String) (args : Array String)
    (env : Array (String × Option String) := #[]) : IO Unit := do
  let child ← IO.Process.spawn { cmd, args, env }
  let code ← child.wait
  unless code == 0 do fail s!"{cmd} {args} ended with {code}"

/-- The root package's `pre-commit`, which git's hook runs: it accepts the
repository's index, rejects one that holds a file the rule refuses, named by
`--index` or by `GIT_INDEX_FILE`, and rejects other arguments and a missing
index. An inherited `GIT_INDEX_FILE` does not reach the git that the nested Lake
runs in a dependency's checkout, which would report it as changed. -/
private def preCommit (lake : String) : IO Unit := do
  let output (args : List String) (index : Option String) : IO IO.Process.Output :=
    IO.Process.output
      { cmd := lake, args := #["exe", "pre-commit"] ++ args.toArray,
        env := #[("GIT_INDEX_FILE", index)] }
  let run (args : List String) : IO UInt32 := return (← output args none).exitCode
  IO.FS.withTempDir fun dir => do
    let bad := (dir / "index").toString
    let own ← IO.Process.output
      { cmd := "git", args := #["rev-parse", "--path-format=absolute", "--git-path", "index"] }
    expectEq "git rev-parse" own.exitCode 0
    IO.FS.writeBinFile bad (← IO.FS.readBinFile own.stdout.trimAscii.toString)
    expectEq "a clean index, --index" (← run ["--index", bad]) 0
    command "git" #["update-index", "--add", "--cacheinfo",
      "100644,e69de29bb2d1d6434b8b29ae775ad8c2e48c5391,bad.sh"] #[("GIT_INDEX_FILE", some bad)]
    expectEq "the repository's index" (← run []) 0
    let refused (what : String) (out : IO.Process.Output) : IO Unit := do
      expectEq what out.exitCode 1
      expect s!"{what} names bad.sh: {out.stderr}" ((out.stderr.splitOn "bad.sh: neither").length == 2)
    refused "a refused file, --index" (← output ["--index", bad] none)
    let inherited ← output [] (some bad)
    refused "a refused file, GIT_INDEX_FILE" inherited
    expect s!"no changed dependency checkout: {inherited.stderr}"
      ((inherited.stderr.splitOn "repository has local changes").length == 1)
    expectEq "a missing index" (← run ["--index", (dir / "none").toString]) 1
    expectEq "a directory as the index" (← run ["--index", dir.toString]) 1
    expectEq "an unknown argument" (← run ["--other"]) 2

private def suite : IO UInt32 := do
  Posix.alarm hangSeconds -- delay: test deadline: the whole suite, whose waits block for events
  let lake := (← IO.getEnv "LAKE").getD "lake"
  let checks : List (String × IO Unit) := [
    ("files", do
      unless (← LeanFiles.check Files.rule "files") == 0 do fail "the file rule"),
    ("pre-commit", preCommit lake),
    -- Lake puts the toolchain's libraries on DYLD_LIBRARY_PATH, where Zig would
    -- find another libLLVM than its own.
    ("zig build test", command "zig" #["build", "test"] #[("DYLD_LIBRARY_PATH", none)]),
    ("target-check", command lake #["script", "run", "target-check"]),
    ("point 1: readiness on a PTY master", point1),
    ("point 2: the terminal", point2),
    ("point 3: already ready", point3),
    ("point 4: cancel, close, reuse", point4),
    ("point 5: a child that exits first", point5),
    ("point 6: wakes and signals", point6),
    ("point 7: a large paste", point7),
    ("point 8: input beside a flood", point8)]
  let mut failed := 0
  for (name, check) in checks do
    IO.println s!"{name}"
    (← IO.getStdout).flush
    -- On a thread of its own: a failed check's loop does not fail the next ones.
    match ← (onThread check).toBaseIO with
    | .ok () => IO.println s!"ok: {name}"
    | .error e =>
      IO.println s!"FAIL {name}: {e}"
      failed := failed + 1
    (← IO.getStdout).flush
  if failed != 0 then IO.println s!"{failed} of {checks.length} checks failed"
  return if failed == 0 then 0 else 1

def main : List String → IO UInt32
  | [] => suite
  | ["hold"] => do
    expectEq "output" (← Posix.writeAll 1 "abc".toUTF8) 0
    let _ ← (← IO.getStdin).getLine
    return 0
  | ["burst", n] => do
    let some n := n.toNat? | fail "a size"
    expectEq "output" (← Posix.writeAll 1 (pattern n)) 0
    return 0
  | ["exit", n] => do
    let some n := n.toNat? | fail "a code"
    return n.toUInt32
  | ["tty"] => do
    Posix.alarm hangSeconds -- delay: test deadline: the child of point 2
    ttyChild
  | ["winch"] => do
    Posix.alarm hangSeconds -- delay: test deadline: the child of point 6's storm
    winchChild
  | args => fail s!"unknown arguments: {args}"
