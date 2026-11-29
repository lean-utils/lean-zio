# Fork ledger

Dependencies this repository builds from a fork (`AGENTS.md`, Rule 6). Read it
at session start and at each update of a dependency. lean-zio owns each fork
here: it rebases it and takes upstream's security fixes.

## zio

- Fork: <https://github.com/lean-utils/zio>
- Pinned commit: `5ea0f69777cffdeaa23b82a609eaa673db831c63`, branch `fix/kqueue-pipe-poll-error`,
  tag `pin/5ea0f69777cf` (`build.zig.zon`).
- Upstream base: <https://github.com/lalinsky/zio> at
  `f8ca47367765b46a0636e3836bc059dcd10630a7` (the pin before the fork).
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
- Retire when an upstream release with the fix is adopted.
