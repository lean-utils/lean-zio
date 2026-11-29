/-! `lake exe pre-commit [--index FILE]`, run from the work tree's root by
git's pre-commit hook (`LeanFiles.Hooks`): it runs the file check of the nested
package `dev/`, which requires lean-files, so that this package does not. It
imports no library.

The nested Lake runs git in `dev/`'s dependency checkouts, which it may have to
fetch first, so it gets none of git's repository variables (githooks(5)): an
inherited `GIT_INDEX_FILE` would make that git use the index being checked. The
index reaches the check as `--index` instead. -/

/-- Runs the check on `index`, or on the repository's own index without one. -/
def check (index : Option String) : IO UInt32 := do
  if let some i := index then
    let path : System.FilePath := i
    unless (← path.pathExists) && !(← path.isDir) do
      IO.eprintln s!"pre-commit: no index file {i.quote}"
      return 1
  let git ← IO.Process.output { cmd := "git", args := #["rev-parse", "--local-env-vars"] }
  unless git.exitCode == 0 do
    IO.eprintln s!"pre-commit: git rev-parse --local-env-vars failed: {git.stderr}"
    return 1
  let vars := git.stdout.splitOn "\n" |>.filter (!·.isEmpty)
  let lake := (← IO.getEnv "LAKE").getD "lake"
  let child ← IO.Process.spawn
    { cmd := lake
      args := #["-d", "dev", "exe", "files-check"] ++ (index.map (#["--index", ·])).getD #[]
      env := vars.toArray.map fun v => (v, none) }
  child.wait

def main : List String → IO UInt32
  | [] => do check (← IO.getEnv "GIT_INDEX_FILE")
  | ["--index", index] => check (some index)
  | _ => do
    IO.eprintln "usage: pre-commit [--index FILE]"
    return 2
