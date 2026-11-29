zio: establish whether a poll interrupted by a signal can lose buffered kqueue changes on macOS

Requires: none

An investigation; it asks the owner nothing. Seen while doing item xikfph, at the pin lean-utils/zio 089fc624e388, and not changed by it. `poll` in `src/ev/backends/kqueue.zig` (lines 787-792) maps `.INTR` to zero events and then calls `change_buffer.clearRetainingCapacity()`. That is right only if the changes were applied before the interruption. The FreeBSD kevent(2) page says all changes in the changelist have been applied when the call fails with `EINTR`; the macOS page, as read in that run, says only that a signal was delivered before the timeout expired and before any events were returned. If macOS could return before applying them, a registration or deletion would be lost and its completion would never end. Not reproduced.

lean-zio can reach this path: for a watched `hup`, `int`, `quit`, `usr1`, `usr2` or `term` left at its default, `holdSignal` (`zig/src/loop.zig`) installs a handler with `SA_RESTART`. Whether `SA_RESTART` restarts an interrupted `kevent` on macOS is not verified (consult round 20261129-030209-4e53 raised it from memory).

Check: read XNU's source for where `kevent` can return `EINTR` relative to applying the changelist, and for the effect of `SA_RESTART`, or force the case in a test; record the result, with the source revision or the test, in `docs/decisions/0002-spike-results.md`. If changes can be lost, propose the fix as an item of its own: a further change of the zio fork needs the owner's approval.
