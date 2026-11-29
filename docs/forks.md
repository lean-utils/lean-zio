# Fork ledger

Dependencies this repository builds from a fork (`AGENTS.md`, Rule 6). Read it
at session start and at each update of a dependency. lean-zio owns each fork
here: it rebases it and takes upstream's security fixes.

## zio

- Fork: <https://github.com/lean-utils/zio>
- Pinned commit: `f9f4d731681761d63163756d7306d33e088a2c87`, branch
  `fix/kqueue-process-wait`, tag `pin/f9f4d7316817` (`build.zig.zon`). It holds
  the two changes below, the second on top of the first
  (`5ea0f69777cffdeaa23b82a609eaa673db831c63`, tag `pin/5ea0f69777cf`).
- Upstream base: <https://github.com/lalinsky/zio> at
  `f8ca47367765b46a0636e3836bc059dcd10630a7` (the pin before the fork).
- Retire when an upstream release with both changes is adopted. A change adopted
  upstream alone leaves the fork with the other.

### A refused `PipePoll` registration (ffk2s2)

- Upstream pull request: <https://github.com/lalinsky/zio/pull/953>, from the
  fork's branch `upstream/kqueue-pipe-poll-error` (the same change on upstream's
  `main`, not built here).
- The bug: the kqueue backend completed a `.pipe_poll` with success on a failed
  registration (`EV_ERROR`), so arming `/dev/tty` on macOS reported readiness
  with no input and its read said `EAGAIN`. Upstream's `PipePoll.getResult`
  returns an error set, and its `io_uring` backend reports a failed poll
  through it.
- The change: such a poll ends with the error for the registration's errno. A
  write registration refused because the read end is already closed (`EPIPE` on
  FreeBSD and `EBADF` on NetBSD, read in their `pipe_kqfilter`; not run) stays
  ready.
- Regression tests in the fork: `src/ev/tests.zig`, "Pipe: poll on a descriptor
  the kernel refuses fails" and "Pipe: poll on a device kqueue cannot watch
  fails" (both failed before the fix), and "Pipe: poll for writability with the
  read end closed is ready" (`./check.sh --full` there).
- The check here, against the artifact built: `lake test`, "point 2: the
  terminal" (`Tests/Terminal.lean`), which failed on the upstream pin.

### A refused `ProcessWait` registration (2s7h2t)

- Upstream pull request: <https://github.com/lalinsky/zio/pull/954>, from the
  fork's branch `upstream/kqueue-process-wait` (the same change on upstream's
  `main`, not built here).
- The bug: the kqueue backend called a blocking `waitpid` on any event of a
  `.process_wait`, so a registration refused for a running child blocked the
  loop's thread until the child ended; by its source, an interrupted `waitpid`
  failed the wait and left the child unreaped.
- The change: after a refusal other than `ESRCH` only a status that is already
  there is taken, else the wait fails; `EINTR` is retried. After `NOTE_EXIT` or
  `ESRCH` the `waitpid` still blocks. After `ESRCH` that can be while the child
  is still ending, and it does not return if the child's end waits for that
  thread ([0002](decisions/0002-spike-results.md), "Defects found in zio").
- Regression tests in the fork: `src/ev/test/process_wait.zig`, "ProcessWait: a
  refused registration of a live child does not wait for it" (hung before the
  fix); the tests after it cover the other outcomes of a refusal
  (`./check.sh --full` there). The `EINTR` retry has no test.
- The check here, against the artifact built: `lake test`, "zig build test",
  "a refused watch of a live child fails without waiting for it"
  (`zig/src/loop_test.zig`), which hung on the pin before.
