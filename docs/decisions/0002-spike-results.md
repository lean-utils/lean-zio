# The spike on macOS: results, choices and limits

2026-11-29, queue item olcxf6. This record answers the eight points of
[0001-first-api.md](0001-first-api.md), "What the spike must show". Every
result below comes from `lake test` on macOS 27.2 (arm64), Zig 0.17.1, zio
0.20.1 at `f8ca47367765b46a0636e3836bc059dcd10630a7`; counts that vary between
runs are given as seen. They are measurements of one machine and version, not
guarantees. Item ffk2s2 (2026-11-29) moved the pin to a fork of that commit that
fixes the first defect below ([forks.md](../forks.md)); point 2 and that defect
say what changed. Item 2s7h2t (2026-11-29) moved it to a fork commit that also
fixes part of the second. Item xikfph (2026-11-29) moved it to a fork commit that
also fixes a third.

The API stays provisional while a defect under "Defects found in zio" is open.

## From lean-zio-http

Copied and adapted from commit
`c968774fde3a220a1ed156066130f4a66b50f12e` of
<https://github.com/lean-utils/lean-zio-http>, which is not changed: the
`extern_lib` recipe with its traced inputs and glibc rule (and the check of
that rule, `lake script run target-check`), the zio pin, a `build.zig` reduced
to one library and its test, and the pattern of a C file for `lean.h`'s inline
functions. One addition: `zig` is run without `DYLD_LIBRARY_PATH`, because
under `lake test` it otherwise loaded the Lean toolchain's libLLVM and died.

## The eight points

| # | What was to be shown | Result |
|---|---|---|
| 1 | Readiness on a PTY master, partial I/O, the slave's close | Shown, with a limit: unread output can be lost at the last close |
| 2 | stdin, the `ttyname` device, `/dev/tty` | stdin and the named device work; `/dev/tty` does not (kqueue refuses it) |
| 3 | A ready descriptor fires when armed | Shown |
| 4 | Cancel, close and reuse of a descriptor number | Shown |
| 5 | A child that exits before it is watched, one `waitpid` | Shown; it rests on a blocking `waitpid` of zio that can block the loop (below) |
| 6 | The wake, from another thread; a signal storm and the window size | Shown |
| 7 | A large paste arrives whole | Shown |
| 8 | Input served while another PTY stays readable | Shown |

### 1. PTY readiness, partial I/O, the slave's close

- Write: 50 times the master was filled until a write took nothing; each fill
  took 1022 bytes, no write readiness came while it was full, readiness came
  after the slave read, and all 51100 bytes arrived in order.
- Read: of 100000 bytes, 500 short reads of 7 bytes that left data were each
  followed by immediate readiness; everything arrived in order.
- Close after the output was read: readiness, then a read of 0 bytes. A new arm
  is ready again at once; without an arm there is no event, so nothing spins
  unless the program re-arms a descriptor at its end.
- Close with unread output (100 bytes), when the closing process holds the last
  slave descriptor:
  - a child writes and exits while the master reads at once: whole in 20 of 20;
  - the master reads only after the child is gone: 0 bytes (3 of 3);
  - the parent closes its own non-blocking slave: 0 bytes.

  What was read was always a prefix of the output, followed by the end.
- While the parent keeps a slave descriptor open, the 100 bytes were still
  there after a child without a controlling terminal had gone.
- A child that leads the session of the PTY did not end while its output was
  unread: in one run of this spike a test that waited for its end, in a
  blocking `waitid` and not through the loop, before reading hung for over four
  minutes, the child in state `E`, until the test was ended. Read while its end is awaited, all 100 bytes arrived. The hang is
  one observation and no test repeats it.

For a consumer: read a PTY master all the time, including while waiting for
the child's exit.

### 2. The terminal

In a child whose stdin and controlling terminal are a PTY slave, stdin and the
device `ttyname` names were quiet until input came and then ready. kqueue
refuses to watch a fresh `/dev/tty` (`EV_ERROR`, `EINVAL`, seen with a C probe,
also for `/dev/null`). At the upstream pin zio reported that as readiness, to
read and to write, with no input, and the read said `EAGAIN`: a consumer that
re-armed it spun. With the fork each arm ends as `failed unexpected`, and zio
logs one warning with the errno to stderr ("unexpected error: .INVAL (22)"). The
test checks the failure. rr2-deck reads stdin, which works.

### 3. Already ready

A writable pipe, a readable pipe and a readable PTY master each fired in the
first non-blocking `wait` after the arm, 100 times.

### 4. Cancel, close, reuse

1000 rounds of arm, cancel, close and reuse, with the descriptor number reused
1999 times: each old arm ended in exactly one `canceled` event, and no event
reached a new token. Then 50 rounds of 100 arms (a third canceled with nothing
written, a third written, a third written and then canceled): one event each.
A completion finishes only inside `wait`, so a cancel before the next `wait`
won in every round, although the contract allows the arm's own event instead.

### 5. A child that exits first

200 `posix_spawn` children that had ended before the watch (checked with
`waitid` and `WNOWAIT`) gave their status in the first `wait`. 200 watched while
ending, 50 at once and a killed one gave theirs. Of 200 watches canceled at
once, 200 ended `canceled` and a second watch gave the status. 200 watches
registered while the child ran and canceled after it had ended all ended
`canceled` and a second watch gave the status.
No child was left to `waitpid`; watching a reaped pid gave `failed processNotFound`. zio's
`waitpid` is the only reaping call on a watched pid.

### 6. Wake and signals

- A wake before a `wait` is reported by it (two wakes are one event). Of 20000
  publish-and-wake steps from another thread, the owner saw 3 to 62 `woken`
  events over the runs, the last count always among them; 2000 ping-pong wakes
  lost none. 2000 pairs of wakes sent back to back left no `wait` blocked; that
  shows a lost second wake only when the owner read the count between the two,
  which no test forces. Whether a given
  wake met a blocked `wait` or came between two was not measured. A thread with
  a loop of its own woke another's. Another thread gets `wrongThread`; after `close`, `closed`.
- `SIGUSR1` (default action: terminate) was reported; arrivals between watches
  are one event at the next watch; two loops on two threads each saw it.
- 20 storms of 500 size changes of a child's controlling terminal: the last size
  the child read after its signal events was the last one set, every time,
  after 1 to 227 events.
- Three times in about seventeen runs of the suite a `SIGWINCH` watch woke and
  had no arrival to take: `failed emptySignal`. The program watches the signal
  again; in the two runs where the test did so, the last size still came. (The
  first time the test did not expect the event and failed.) The size the child
  reads checks the state, not that each arrival was delivered. What it is
  consistent with is below (item tukihn).

#### A signal watch with no arrival

Queue item tukihn, 2026-11-29, macOS 27.2 (build 26B123, kernel
`xnu-13432.41.4`), Zig and zio as above with the fork's pin. The measurements
are consistent with a race in the kernel between a signal being posted and the
loop taking the watched signal's arrivals, read in Apple's source below; no
trace of the kernel observed it. The measurements used code that is not in the
repository.

Measured:

- The storm of point 6, run 60 times (1200 storms), with the loop and zio
  patched to print, at each empty drain, the event zio got for the signal's
  queue and what the drain before it took. 5 empty drains. In each, the event
  was `EVFILT_READ` with flags `0x5` (`EV_ADD`, `EV_ENABLE`; no `EV_ERROR`, no
  `EV_EOF`) and `data` 1, one entry pending in the signal's queue; the drain
  before it was not empty, had flags `0x21` (`EV_ADD`, `EV_CLEAR`) and took 5 or
  6 arrivals.
- A C probe without zio or Lean: one kqueue with `EVFILT_SIGNAL` and `EV_CLEAR`,
  watched through `EVFILT_READ` by another, a child sending 2000000 `SIGWINCH`,
  5 runs. 62 empty drains beside 5937194 that took arrivals. No outer event had
  `EV_ERROR`, `EV_EOF` or `data` other than 1; no empty drain followed another;
  the drain before an empty one took 1 arrival 3 times, 2 40 times and more 19
  times. A signal sent after the storm was reported in each run.
- The same probe, also adding up the counts its drains took, 5 more runs: each
  sum was 2000000, the number sent, with 327 empty drains in all (no arrival
  lost or counted twice in the total). Again no empty drain followed another,
  and every outer event was as above.

The mechanism, read in Apple's source of `xnu-12377.121.6`
(<https://github.com/apple-oss-distributions/xnu> at
`ac9718fb1af618d5ce8678d0dc6e8a58f252216f`, the newest tag found there; the
source of the kernel measured was not found there):

1. `knote_process` (`bsd/kern/kern_event.c`) takes the signal's entry off the
   queue, marks it inactive and suppressed (`knote_suppress`), releases the
   queue's lock and calls `filt_signalprocess` (`bsd/kern/kern_sig.c`).
2. A signal posted then (`proc_knote`, which holds the process's list lock)
   reaches `filt_signal`, which adds to the entry's count if it is the watched
   signal and, for any signal, calls the entry active while the count is not 0.
   `knote_post` then marks it active (`knote_activate`); a suppressed entry is
   not queued (`knote_enqueue`).
3. `filt_signalprocess`, which takes the same list lock, takes the whole count,
   an arrival of step 2 included.
4. `EV_CLEAR` does not mark the entry active again, but the mark of step 2
   stays, and `kqfile_end_processing` queues the entry (`knote_unsuppress`) with
   a count of 0.
5. The queue is now readable, so the loop's next watch completes; the drain
   finds the count 0, returns nothing and leaves the entry, inactive since step
   1 of this drain, off the queue.

By this reading: the signal of step 2 may be another one than the watched; a
watched arrival of step 2 was taken by that drain, which gave a `signal` event;
a later arrival queues the entry again; and watching again does not spin on this
cause. A refused registration of the signal's queue is another event since
ffk2s2 (`failed`, `unexpected` or `systemResources`). By the same source, not
measured, a program that polled the kqueue holding the signal's filter itself
would get no event from step 5; the empty drain reaches the loop because it
watches that queue from its own.

Nothing in the loop changed. What the loop should do with such a wake is open.

### 7. A large paste

4194304 bytes written through a raw PTY into `/usr/bin/head` arrived whole and
in order, in about 4105 writes, all but one partial.

### 8. Input beside a flood

With another master kept readable (ready beside the input in 184 to 200 of 200
waits), the input's readiness was in the first `wait` 200 of 200 times. The
echo of `cat` took at most 3 to 53 waits.

## Defects found in zio

Three defects, all in `src/ev/backends/kqueue.zig` at upstream's
`f8ca47367765b46a0636e3836bc059dcd10630a7`; the second is fixed in part, so it
has two entries. lean-zio works around none
(`AGENTS.md`: a bug in code we do not own is not worked around locally).

- Fixed in the fork ([forks.md](../forks.md)): `checkCompletion`, `.pipe_poll`
  (lines 1171-1175) completed the poll with success on every event, also on a
  changelist failure (`EV_ERROR`), so a refused or failed registration reached
  Lean as `ready`. It now reaches Lean as `failed`: `systemResources` for
  `ENOMEM` (no test forces it), else `unexpected`; the errno is not carried. The
  same holds for a signal watch's registration, which no test forces to fail.
- Fixed in the fork ([forks.md](../forks.md)): `checkCompletion`,
  `.process_wait` (lines 1181-1198) called `waitpid(pid, &status, 0)` on any
  event, `EV_ERROR` included, so a registration refused for a live child blocked
  the loop's thread until that child ended; by the source, `EINTR` there gave
  `unexpected` and left the child unreaped. Now a refusal other than `ESRCH` does
  not wait: it gives the child's status if there is one; for a process that is no
  child the watch ends as `failed processNotFound`; else it ends as `failed`,
  `systemResources` for `ENOMEM` (only the fork's test makes that one, with a
  constructed event) and `unexpected` for another errno. `zig/src/loop_test.zig`
  forces such a refusal (`ENOENT`) and hung on the pin before. `EINTR` is now
  retried; no test forces it.
- Open: a refusal with `ESRCH` still leads to a blocking `waitpid`. For a child
  that already ended this delivers the status (point 5 rests on it), but `ESRCH`
  also comes while a child is still ending: in a C probe (macOS 27.2, outside
  this repository), of 139 registrations refused with `ESRCH`, 138 were followed
  by a `waitpid` with `WNOHANG` that found no status. The blocking call then
  holds the loop's thread until the child has ended. In another probe a child
  that led a PTY's session, with 100 bytes unread while the parent held a slave,
  was in state `?Es`: a watch registered then got `ESRCH`, and the child ended
  only after the master was read. So, by inference (the probe ran no blocking
  call), a blocking `waitpid` on the thread that reads the master would not
  return. A watch registered before the child's exit was accepted, and its event
  came only after that read.
  No test repeats these probes. `Loop.watchExit`'s contract says when to watch.
- Fixed in the fork ([forks.md](../forks.md)): `poll` passed every buffered
  change and an event list of `queue_size` (1024 here) to one `kevent`, which by
  its contract fails as a whole once more changes fail than the list holds. The
  changes stayed buffered, so every later `wait` failed. `zig/src/loop_test.zig`
  watches 1025 pids that no process has and got `unexpected` on the pin before.
  Now each watch ends as `failed processNotFound`.

## Choices the spike made

0001 left open how signals are received; the rest are choices the code needed.
The design was reviewed before the code (consult round
`20261129-002035-ea41`: sol, hydrogen, fable).

- Signals: one private kqueue per watched signal with an `EVFILT_SIGNAL`
  registration (`EV_CLEAR`), polled like a descriptor. An arrival between two
  watches stays in that queue. No handler calls into the loop.
- A watched signal whose default action would end the process gets a handler
  that does nothing, counted over the process's loops. Closing the last watcher
  sets `SIG_IGN` and then the default: `SIG_DFL` alone let an arrival not yet
  delivered kill the test process (`zig build test` pins this with a blocked,
  pending signal). Each new watching loop looks at the disposition again.
- `wait` polls until two polls in a row finish nothing. zio hands its buffered
  kqueue changes to the next `kevent` call, and a call in which a change fails
  returned those errors without the events that were ready (seen in point 3).
  A poll that fails after events were drained hands them out and not the error,
  which is reported only if a later `wait` meets it with nothing drained; no
  test forces that path.
- A waker is made by the loop's thread (`Loop.waker` is checked like every
  entry); any thread uses it.
- One loop per thread (`Error.loopExists`): zio asserts it in Debug builds.
- `Event.failed` carries no errno, against 0001's "keeps the errno": zio gives
  a closed error set there. `Error.system` keeps the errno of the binding's own
  calls.
- macOS only: `zig/src/loop.zig` does not compile elsewhere.

## The tests' dependency on lean-posix

Decided 2026-11-29 by the agent on item olcxf6 and the models. The tests need
PTYs, `posix_spawn` with a controlling terminal, window sizes and `kill`.

- Options: (A) require `lean-posix` at a pinned, tagged commit, used by the
  tests only; (B) no new dependency, and the same functions written again in the
  test's C.
- Votes: sol A; fable A, asking that the owner amend 0001 and that the tests sit
  in a nested package that requires this one and `lean-posix`; hydrogen A,
  noting that consumers fetch a root `require`.
- Chosen: A. `LeanZio` imports nothing of it; `c/test_support.c` binds only what
  `lean-posix` lacks. It is the owner's own library, so it adds no outside
  trust. This section is the record of the dependency. The nested package, which
  keeps consumers from fetching it, was proposed to the owner, who decided for
  it on 2026-11-29 (item ffgt5u): the `require` is in `dev/lakefile.lean`
  ([0001](0001-first-api.md), "The nested package").
- To undo: replace the `require` with test C.

## `/dev/tty` and the zio fix

The owner decided on 2026-11-29 to fix it in a fork of zio and offer the fix
upstream (item ffk2s2, [forks.md](../forks.md)). What was known before that:

Models of the same round: all three chose no local probe at `arm` (A) and a fix
of zio. sol would hold back general readiness of descriptors until `EV_ERROR` is
told apart, and fable would have the fix block the spike's exit, with a test of
the wanted behaviour. The spike records the defect and pins today's behaviour
instead; whether the fix comes before any consumer is the owner's choice, and
the API stays provisional meanwhile.

## Other limits

- An arrival of a watched signal that comes while the last watching loop closes
  is discarded, also a `SIGTERM`; a child that another thread spawns in that
  moment inherits the signal ignored. Code outside the loop that changes the
  disposition while a loop starts or stops watching races with it.
- A loop dropped without `close` keeps its memory, descriptors and signal
  handlers, and its thread cannot create another.
- After a descriptor with a live token is closed, the token's event may never
  come, or come for another file that got the number.
- More than 1024 descriptors and pids ready at once are not tested.
- zio needs memory to make its event list as long as the buffered changes when
  they are more than 1024. Without it a poll fails before its `kevent` call and
  keeps the changes: `wait` returns `unexpected` (or hands out the events it had
  drained), and a later `wait` tries again, with the same result until there is
  memory. The fork's test forces the failure and the recovery; none does here.
- Linux is not supported; the glibc target rule is carried and only checked.
