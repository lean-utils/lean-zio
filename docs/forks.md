# Fork ledger

Dependencies this repository builds from a fork (`AGENTS.md`, Rule 6). Read it
at session start and at each update of a dependency. lean-zio owns each fork
here: it rebases it and takes upstream's security fixes.

## zio

- Fork: <https://github.com/lean-utils/zio>
- Pinned commit: `089fc624e388a603290070bcc5257f6679664fd9`, branch
  `fix/kqueue-change-errors`, tag `pin/089fc624e388` (`build.zig.zon`). It holds
  the three changes below, each on top of the one before
  (`5ea0f69777cffdeaa23b82a609eaa673db831c63`, tag `pin/5ea0f69777cf`, then
  `f9f4d731681761d63163756d7306d33e088a2c87`, tag `pin/f9f4d7316817`).
- Upstream base: <https://github.com/lalinsky/zio> at
  `f8ca47367765b46a0636e3836bc059dcd10630a7` (the pin before the fork).
- Retire when an upstream release with all three changes is adopted. Until then
  the fork keeps those upstream has not taken.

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
  terminal" (`dev/Tests/Terminal.lean`), which failed on the upstream pin.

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

### A `kevent` call with more failing changes than the event list (xikfph)

- Upstream pull request: <https://github.com/lalinsky/zio/pull/955>, from the
  fork's branch `upstream/kqueue-change-errors` (the same kqueue change on
  upstream's `main`, not built here; its tests refuse process waits, because
  upstream's `main` without pull request 953 reports a refused poll as ready).
- The bug: the kqueue backend passed every buffered change and an event list of
  `queue_size` entries to one `kevent`, which fails as a whole once more changes
  fail than the list holds. The changes stayed buffered, so every later poll
  failed the same way.
- The change: the event list grows to the number of buffered changes before the
  call, and at least `queue_size` slots are passed. Without the memory to grow
  it, the poll returns `OutOfMemory` before the call and keeps the changes.
  Chosen on 2026-11-29 by the agent and the models (consult round
  `20261129-021954-97dc`: sol, hydrogen, fable, all for it). Not chosen: submit
  the changes in `queue_size`-long parts with `EV_RECEIPT`, which needs no
  memory but adds a second submission path; split them without it, or only when
  memory is short, which can hand a queued deletion's old event to a newer wait.
- Regression tests in the fork: `src/ev/tests.zig`, "Pipe: more refused polls
  than the event list holds all fail" and "Pipe: a poll without memory for the
  event list keeps the changes" (both failed before the fix; `./check.sh --full`
  there; the FreeBSD and NetBSD builds compile and were not run).
- The check here, against the artifact built: `lake test`, "zig build test",
  "more refused watches than zio's event list holds all fail"
  (`zig/src/loop_test.zig`), which failed on the pin before.
