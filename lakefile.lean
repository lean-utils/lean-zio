import Lake
open Lake DSL System

/-! lean-zio's Lake package: the library `LeanZio` and the external library
`leanzio` (zig/src/loop.zig and c/glue.c), built by `zig build` from this
package's own directory, so a package that requires this one links it without
knowing where it is checked out.

The recipe of `extern_lib leanzio`, `glibcVersion` and `leanzioTarget` are
lean-zio-http's `extern_lib zsrv`, `glibcVersion` and `zsrvTarget`
(https://github.com/lean-utils/lean-zio-http at
c968774fde3a220a1ed156066130f4a66b50f12e), without libpq and the Linux
backend. -/

package «lean-zio» where
  leanOptions := #[⟨`warningAsError, true⟩]

-- The owner's file-type rule (`LeanFiles`); `Files.lean` keeps this
-- repository's allowlist. Pinned by a commit that carries the tag
-- `pin/d285a4629fe5` there.
require «lean-files» from git "https://github.com/lean-utils/lean-files" @ "d285a4629fe5e35a21e0d3f095da219c3255ce5d"

-- The tests' PTYs, `posix_spawn` and signals; the library imports nothing of
-- it. Pinned by a commit that carries the tag `pin/dbf6a7ad73c9` there.
require «lean-posix» from git "https://github.com/lean-utils/lean-posix" @ "dbf6a7ad73c932b76db6b6063760d6b630171d65"

@[default_target] lean_lib LeanZio

/-- The highest glibc version a `libc.so` defines: the greatest `GLIBC_2.N` or
`GLIBC_2.N.M` version name among its NUL-terminated strings, as `"2.N"` or `"2.N.M"`; `none`
when it holds no such name. -/
def glibcVersion (libc : ByteArray) : Option String := Id.run do
  let pre := "GLIBC_2.".toUTF8
  let at_ (i : Nat) : UInt8 := libc[i]?.getD 0
  let isDigit (b : UInt8) := '0'.toUInt8 ≤ b && b ≤ '9'.toUInt8
  -- The decimal number at `j` and the position after it.
  let number (j : Nat) : Nat × Nat := Id.run do
    let mut j := j
    let mut n := 0
    while j < libc.size && isDigit (at_ j) do
      n := n * 10 + (at_ j - '0'.toUInt8).toNat
      j := j + 1
    return (n, j)
  let mut best : Option (Nat × Nat) := none
  let mut i := 0
  while i + pre.size < libc.size do
    if (List.range pre.size).all fun k => at_ (i + k) == pre[k]?.getD 0 then
      let start := i + pre.size
      if isDigit (at_ start) then
        let (minor, j) := number start
        let (patch, end_) := if j + 1 < libc.size && at_ j == '.'.toUInt8 && isDigit (at_ (j + 1)) then
          number (j + 1) else (0, j)
        -- A version name is a whole NUL-terminated string (in .dynstr and
        -- as the suffix of `symbol@@GLIBC_2.N` in .strtab), not text around it.
        if end_ < libc.size && at_ end_ == 0 &&
            best.all fun (m, p) => m < minor || (m == minor && p < patch) then
          best := some (minor, patch)
      i := start
    else
      i := i + 1
  return best.map fun (m, p) => if p == 0 then s!"2.{m}" else s!"2.{m}.{p}"

/-- The `zig build -Dtarget` of `libleanzio.a`, given whether Lake runs on Linux
and the Lean toolchain's sysroot. Elsewhere (macOS) it is the host's (`none`).
On Linux it is the host's architecture with the glibc the toolchain ships
(`lib/glibc/libc.so`), which its programs link against; a toolchain without that
file fails the build. The layout rests on Lean's
`script/prepare-llvm-linux.sh`, not on documentation (lean-zio-http's issues
4n7czb and alblg3). The loop itself runs on macOS only so far
(zig/src/loop.zig refuses to compile elsewhere), so the Linux branch is carried
and checked (`lake script run target-check`), not used. -/
def leanzioTarget (linux : Bool) (sysroot : FilePath) : IO (Option String) := do
  unless linux do return none
  let libc := sysroot / "lib" / "glibc" / "libc.so"
  unless ← libc.pathExists do
    throw <| IO.userError s!"{libc} does not exist: on Linux leanzio is built for the glibc the Lean \
      toolchain ships there (lakefile.lean, leanzioTarget); recheck that against this toolchain"
  match glibcVersion (← IO.FS.readBinFile libc) with
  | some v => return some s!"native-linux-gnu.{v}"
  | none => throw <| IO.userError s!"{libc} defines no GLIBC_2.* version"

/-- `libleanzio.a`, rebuilt when `build.zig`, `build.zig.zon` (which pins zio by
commit and hash), a file of `zig/` or `c/glue.c`, `ZIG_OPTIMIZE`, the Zig
compiler's version, the Lean toolchain's version, the Lean include directory's
path or the contents of its `lean/` headers, or the Zig target
(`leanzioTarget`) change. Other system headers and the Zig compiler's own files
are traced only through those versions. `ZIG_OPTIMIZE` picks the build of the
loop and zio: ReleaseSafe (bounds and overflow checks) unless set. -/
extern_lib leanzio (pkg) := do
  let zigDir := pkg.dir / "zig"
  let zigSrcs ← inputDir zigDir (text := true) fun _ => true
  let rootSrcs ← #["build.zig", "build.zig.zon", "c/glue.c"].mapM fun (f : String) => inputTextFile (pkg.dir / f)
  let leanInclude ← getLeanIncludeDir
  let optimize := (← IO.getEnv "ZIG_OPTIMIZE").getD "ReleaseSafe"
  let zigTarget ← leanzioTarget System.Platform.isLinux (← getLeanSysroot)
  -- Without a DYLD_LIBRARY_PATH an outer `lake` may have set, where Zig would
  -- find the toolchain's libLLVM instead of its own.
  let zigEnv : Array (String × Option String) := #[("DYLD_LIBRARY_PATH", none)]
  let zigVersion := (← captureProc { cmd := "zig", args := #["version"], env := zigEnv }).trimAscii.toString
  let leanHeaders ← ((← (leanInclude / "lean").readDir).map (·.path)).filterM fun p => return !(← p.isDir)
  let leanHeaders := leanHeaders.qsort (·.toString < ·.toString)
  let mut headerHashes := #[]
  for h in leanHeaders do
    headerHashes := headerHashes.push s!"{h} {hash (← IO.FS.readBinFile h)}"
  -- Fields joined by NUL, which no path, environment value or version holds.
  let config := "\x00".intercalate ([leanInclude.toString, optimize,
    zigTarget.getD "native", zigVersion, Lean.versionString] ++ headerHashes.toList)
  let lib := pkg.staticLibDir / nameToStaticLib "leanzio"
  let srcs := zigSrcs.mix (Job.collectArray rootSrcs)
  buildFileAfterDep lib srcs (extraDepTrace := pure (BuildTrace.ofHash (Hash.ofString config))) fun _ => do
    proc { cmd := "zig", cwd := pkg.dir, env := zigEnv,
           args := #["build", s!"-Doptimize={optimize}", s!"-Dlean-include={leanInclude}",
                     "--prefix", (pkg.staticLibDir.parent.getD pkg.dir).toString,
                     "--prefix-lib-dir", pkg.staticLibDir.fileName.getD "lib"] ++
                   (zigTarget.map (#[s!"-Dtarget={·}"])).getD #[] }

/-- `leanzioTarget` on fixture sysroots (`lake test` runs it): on Linux, a
sysroot without `lib/glibc/libc.so` fails, one whose `libc.so` defines no
`GLIBC_2.*` version fails, and one whose `libc.so` defines `GLIBC_2.26` gives
`native-linux-gnu.2.26`; elsewhere each gives the host's target. -/
script «target-check» do
  IO.FS.withTempDir fun dir => do
    let fail (msg : String) : IO UInt32 := do IO.eprintln s!"target-check: {msg}"; return 1
    let sysroot (name : String) (contents : Option String) : IO FilePath := do
      let s := dir / name
      IO.FS.createDirAll (s / "lib" / "glibc")
      if let some c := contents then IO.FS.writeBinFile (s / "lib" / "glibc" / "libc.so") c.toUTF8
      return s
    let bare ← sysroot "bare" none
    let unversioned ← sysroot "unversioned" (some "\x00GLIBC_PRIVATE\x00")
    let shipped ← sysroot "shipped" (some "\x00GLIBC_2.17\x00GLIBC_2.26\x00")
    for s in [bare, unversioned] do
      match ← (leanzioTarget true s).toBaseIO with
      | .ok t => return ← fail s!"on Linux with {s} it gave {t} instead of failing"
      | .error _ => pure ()
    let t ← leanzioTarget true shipped
    unless t == some "native-linux-gnu.2.26" do return ← fail s!"on Linux with glibc 2.26 it gave {t}"
    for s in [bare, unversioned, shipped] do
      let t ← leanzioTarget false s
      unless t.isNone do return ← fail s!"off Linux with {s} it gave {t}"
    IO.println "target-check: ok"
    return 0

/-- The tests' C (`c/test_support.c`): what lean-posix does not bind. -/
target «test-support.o» pkg : System.FilePath := do
  let src ← inputTextFile <| pkg.dir / "c" / "test_support.c"
  buildO (pkg.buildDir / "test" / "test_support.o") src
    #["-I", (← getLeanIncludeDir).toString] #["-O2", "-fPIC", "-Wall", "-Wextra", "-Werror"] "cc" getLeanTrace

lean_lib Tests

@[test_driver]
lean_exe tests where
  root := `Tests.Main
  moreLinkObjs := #[«test-support.o»]
  needs := #[`@«lean-posix»/«lean-posix-ctty»]

lean_lib Files

-- The file-type check of the index (`Files.lean`), installed as the git
-- pre-commit hook by `lake exe setup-hooks`; the gate is `lake test`.
lean_exe «pre-commit» where
  root := `PreCommit

lean_exe «setup-hooks» where
  root := `SetupHooks
