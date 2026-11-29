import Lake
open Lake DSL System

/-! lean-zio's tests and file check, in a package of their own so that a
consumer of lean-zio fetches none of their dependencies. It requires the package
above it, and so also checks that a requiring package links `leanzio`. Run it
through the root: `lake test`, `lake exe pre-commit`. -/

package «lean-zio-dev» where
  leanOptions := #[⟨`warningAsError, true⟩]

require «lean-zio» from ".."

-- The owner's file-type rule (`LeanFiles`); `Files.lean` keeps this
-- repository's allowlist. Pinned by a commit that carries the tag
-- `pin/d285a4629fe5` there.
require «lean-files» from git "https://github.com/lean-utils/lean-files" @ "d285a4629fe5e35a21e0d3f095da219c3255ce5d"

-- The tests' PTYs, `posix_spawn` and signals. Pinned by a commit that carries
-- the tag `pin/dbf6a7ad73c9` there.
require «lean-posix» from git "https://github.com/lean-utils/lean-posix" @ "dbf6a7ad73c932b76db6b6063760d6b630171d65"

/-- The tests' C (`../c/test_support.c`): what lean-posix does not bind. -/
target «test-support.o» pkg : System.FilePath := do
  let src ← inputTextFile <| pkg.dir / ".." / "c" / "test_support.c"
  buildO (pkg.buildDir / "test" / "test_support.o") src
    #["-I", (← getLeanIncludeDir).toString] #["-O2", "-fPIC", "-Wall", "-Wextra", "-Werror"] "cc" getLeanTrace

lean_lib Tests

lean_exe tests where
  root := `Tests.Main
  moreLinkObjs := #[«test-support.o»]
  needs := #[`@«lean-posix»/«lean-posix-ctty»]

lean_lib Files

lean_exe «files-check» where
  root := `FilesCheck

-- `lake -d dev exe setup-hooks`, from the repository's root, installs the
-- file check as git's pre-commit hook.
lean_exe «setup-hooks» where
  root := `SetupHooks
