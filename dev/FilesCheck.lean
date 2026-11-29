import Files

/-! The file check of the git index, `lake exe files-check [--index FILE]` in
this package; the root package's `pre-commit` runs it. -/


def main (args : List String) : IO UInt32 := LeanFiles.hookMain Files.rule args
