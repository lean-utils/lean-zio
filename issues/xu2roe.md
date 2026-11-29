Check whether wait hands out events before the kernel accepted their cleanup when a poll fails

To be checked, not an established defect. `lz_wait` (`zig/src/loop.zig`, seen at 8d9124e) polls until two polls in a row finish nothing, which also removes the registrations of the events handed out while their descriptors are still open. When a poll fails after events were drained, it hands them out and drops the error; their tokens are retired already. A consumer could then close and reuse a descriptor while a deletion for it is still buffered in zio or never reached the kernel (consult round 20261129-030209-4e53, sol). No test forces this path.

Check: force a failing poll after a drain, close and reuse the descriptor, and see whether a stale kernel change reaches the replacement. If it can, record it and propose the fix (a change of the zio fork needs the owner's approval); if it cannot, record why.
