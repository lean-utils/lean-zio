import Tests.Terminal
import Tests.Events
import Files

/-! `lake test`: the file rule, the Zig loop's tests, the check of the build's
target and the eight points of `docs/decisions/0001-first-api.md`, "What the
spike must show". The suite runs without arguments, or with one that holds a
`/`, which is not read: the `lake test --` line of `.rr2/check` is given the path
of the file executed (`.rr2/check`, or rr2's copy of it). With a child's name
the program is a child of one of those tests. -/

open Tests

/-- A hang fails the run: SIGALRM ends the process that waits this many seconds. -/
private def hangSeconds : UInt32 := 300

private def command (cmd : String) (args : Array String)
    (env : Array (String × Option String) := #[]) : IO Unit := do
  let child ← IO.Process.spawn { cmd, args, env }
  let code ← child.wait
  unless code == 0 do fail s!"{cmd} {args} ended with {code}"

private def suite : IO UInt32 := do
  Posix.alarm hangSeconds -- delay: test deadline: the whole suite, whose waits block for events
  let lake := (← IO.getEnv "LAKE").getD "lake"
  let checks : List (String × IO Unit) := [
    ("files", do
      unless (← LeanFiles.check Files.rule "files") == 0 do fail "the file rule"),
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
  | [gate] => do
    unless gate.contains '/' do fail s!"unknown arguments: {[gate]}"
    suite
  | args => fail s!"unknown arguments: {args}"
