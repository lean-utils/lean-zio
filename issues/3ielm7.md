zio: a process watch of a child that is still ending blocks the loop

Question: how should a ProcessWait registration refused with ESRCH, for a child whose status is not there yet, end without blocking the loop's thread?
Options: fix it in the zio fork and offer it upstream, after a test that reproduces the hang; the form (a SIGCHLD watch with WNOHANG, or a waiting thread) follows the probes below and a design round | an own kqueue for process exits in lean-zio | keep the blocking waitpid as a documented limit of watchExit

Left open by item 2s7h2t, which fixed only refusals other than ESRCH
(lean-zio commit a7d1f22530a98bd922ff00de37a02e50427e435b, zio fork commit
f9f4d731681761d63163756d7306d33e088a2c87, upstream
https://github.com/lalinsky/zio/pull/954, which names this limit).

Seen: `src/ev/backends/kqueue.zig`, `.process_wait` in `checkCompletion`,
calls `waitpid(pid, &status, 0)` after ESRCH. C probes on macOS 27.2 (outside
the repository; no test repeats them): of 139 registrations refused with ESRCH,
138 were followed by `waitpid(WNOHANG)` returning 0. A child leading a PTY's
session with 100 unread bytes, the parent holding a slave, was in state `?Es`;
a watch registered then got ESRCH, and the child ended only after the master
was read. By inference, `Loop.wait` on the thread that reads the master then
never returns (a deadlock). `docs/decisions/0002-spike-results.md`, "Defects
found in zio", records it; `LeanZio/Loop.lean`, `watchExit`, tells the caller to
have the watch installed before the child can begin to end.

For the first option, check before design (neither was probed): when SIGCHLD
arrives relative to the status becoming available; what an ignored SIGCHLD does;
that the signal is process-wide and that kqueue keys a knote by ident and
filter, so a watch of SIGCHLD by the user of the same loop must not collide with
it. Consult round 20261129-014318-89d3 (sol, hydrogen, fable) raised the SIGCHLD
watch with a pending list (fable) and a waiting thread (sol).
