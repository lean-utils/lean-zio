zio: a poll interrupted by a signal drops its buffered kqueue changes unchecked on macOS

Question: should it be established that macOS applies the whole changelist before `kevent` returns `EINTR`?
Options: read the XNU source (or force the case in a test) and record the result, fixing the fork if changes can be lost | leave it as an unverified assumption

Seen while doing item xikfph, at the pin lean-utils/zio 089fc624e388, and not
changed by it. `poll` in `src/ev/backends/kqueue.zig` (lines 787-792) maps
`.INTR` to zero events and then calls `change_buffer.clearRetainingCapacity()`.
That is right only if the changes were applied before the interruption. The
FreeBSD kevent(2) page says all changes in the changelist have been applied
when the call fails with `EINTR`; the macOS page, as read in that run, says only
that a signal was delivered before the timeout expired and before any events
were returned. If macOS could return before applying them, a registration or
deletion would be lost and its completion would never end. Not reproduced.
