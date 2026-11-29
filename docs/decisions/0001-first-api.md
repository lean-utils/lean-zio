# The first API, the build and the file rule

Decided 2026-11-28 by the coordinator and the models (consult round
`20261128-234927-2f14`: sol, hydrogen, fable), under the owner's delegation of
that day of what to take from `lean-zio-http` and how `.zig` files are
admitted. The owner accepted the API's direction: Lean owns the loop;
registration of read and write readiness on any descriptor, signals, process
exits and a cross-thread wake; a wait that returns events. `lean-zio-http`
moves to lean-zio later (the owner, the same day).

The API below is provisional until the spike has passed on macOS. Nothing here
has been run.

## API

- Zig calls no Lean code: the loop is created with `do_not_call_callbacks`,
  and `wait` polls it and drains the finished completions into an array.
- Interest is one-shot. Each arm returns a token (slot and generation) that
  ends in exactly one event: readiness, exit, signal, cancellation or failure.
  Lean's pure step decides every re-arm; at most one live arm per descriptor
  and direction.
- Zig owns the completions. Cancel is asynchronous: storage and the descriptor
  are released only after the token's last event, and a descriptor is closed
  only when it has no live token.
- One thread owns the loop and every entry checks it, in release builds too.
  Only the waker may be used from other threads. Close is explicit; a
  finalizer never deinitializes the loop.
- zio's `ProcessWait` reaps the child (`waitpid`), so lean-zio is the only
  reaper of a registered pid. A child that exited before registration must
  still yield its status.
- `zio.ev` has no signal operation. A signal event reports that the signal
  came, not how often; the size after `SIGWINCH` is read from the terminal.
  How signals are received is left to the spike: a `sigaction` handler that
  calls `Async.notify`, which zio documents as safe there (fable), a self-pipe
  (hydrogen) or `EVFILT_SIGNAL` in Zig (sol).
- Errors are a closed Lean inductive that keeps the errno.
- No timers until a consumer needs one.

## What the spike must show

On macOS, under stress where it is a race:

1. Read and write readiness on a PTY master, partial I/O, and the slave's
   close with buffered input (end of file or `EIO`, with no spin).
2. The terminal: stdin, the device `ttyname` names and a fresh `/dev/tty`;
   two models report that kqueue refuses `/dev/tty`.
3. A descriptor already ready fires when armed.
4. Cancel, close and reuse of a descriptor number: no event reaches the new
   token.
5. A child from `posix_spawn` that exits before it is registered, and no
   second `waitpid`.
6. The wake before and during a wait, from another thread; a signal storm
   followed by the right window size.
7. A large paste into a child arrives whole.
8. Input is served while another PTY stays readable.

## From lean-zio-http

Copy and adapt, change nothing there: the `extern_lib` recipe with its traced
inputs and glibc rule, the zio pin, a `build.zig` reduced to one library and
its test, and the pattern of a C file for `lean.h`'s inline functions. Record
the source commit. Leave the HTTP transport, libpq and the worker threads.

## File rule

Exact-path exceptions with a reason each for every Zig file and
`build.zig.zon`; C in one named directory. No exemption of a whole directory
and no change to lean-files. Reconsider when `lean-zio-http` moves here.

Proposed by fable and not decided then, decided since (below): keep the check
in a sub-package, so that consumers do not fetch lean-files to build.

## The nested package

Amendment, decided by the owner 2026-11-29 (queue item ffgt5u): the tests' and
the file check's dependencies move to a nested package that requires this one.
Not chosen: keep the root requires. A root `require` is fetched by every
consumer; fable asked for the nested package in the design round
`20261129-002035-ea41`.

- The root package requires nothing. `dev/` (package `lean-zio-dev`) requires
  it by path, and `lean-files` and `lean-posix` at pinned commits; it holds the
  tests (`dev/Tests/`), the rule (`dev/Files.lean`), the check and the hook
  installer, with a `lake-manifest.json` of its own. The tests' C stays under
  `c/`, the one directory the file rule admits C in.
- The root keeps its commands: the test driver is a script that runs
  `lake -d dev exe tests`, so `.rr2/check` is unchanged; `lake exe pre-commit`,
  which installed hooks run, is an executable without imports that runs
  `dev/`'s `files-check`, so no hook has to be installed again. The hook is
  installed with `lake -d dev exe setup-hooks`.
- The nested Lake runs git in `dev/`'s dependency checkouts, so `pre-commit`
  gives it none of git's repository variables and passes the index as
  `--index`. With an inherited `GIT_INDEX_FILE`, a first run in a worktree
  failed while checking a dependency out (seen 2026-11-29).
- `dev/lake-manifest.json` is updated with
  `lake -d dev update --keep-toolchain`: without the flag Lake writes a
  `dev/lean-toolchain`, a second toolchain pin.
- Not chosen for the layout: have lean-files' launcher run another command (a
  change of another repository, and each installed hook replaced).
- Cost: the nested Lake workspace keeps its fetched packages, builds and
  configuration in `dev/.lake/`.
