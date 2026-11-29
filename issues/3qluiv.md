zio: without memory for a longer event list every poll fails

Question: should zio keep failing the poll with `OutOfMemory` until the longer event list can be allocated?
Options: keep the explicit failure and the documented limit | submit the changes in `queue_size` parts with `EV_RECEIPT`, with no allocation

Introduced by item xikfph at the pin lean-utils/zio 089fc624e388. `poll` in
`src/ev/backends/kqueue.zig` grows its event list when more changes are
buffered than `queue_size` (1024 in `lz_create`). If that allocation fails it
returns before `kevent`, keeps the changes, and retries the allocation at the
next poll; `lz_wait` answers `unexpected` unless events were already drained.
With lasting memory exhaustion the loop makes no progress. The fork's test "a
poll without memory for the event list keeps the changes" forces one failed
allocation; lean-zio has no test of it
(docs/decisions/0002-spike-results.md, "Other limits").

The consult round 20261129-021954-97dc (sol, hydrogen, fable) all chose the
growing list over `EV_RECEIPT` parts for the fix; docs/forks.md records it. The
limit itself is the owner's to accept. The second option is a further change of
the fork and of the offered PR https://github.com/lalinsky/zio/pull/955.
