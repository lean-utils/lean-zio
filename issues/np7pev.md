A signal's kqueue gets close-on-exec only after it is created

`openSignalQueue` (`zig/src/loop.zig`, seen at 8d9124e) calls `kqueue()` and then sets `FD_CLOEXEC` with `fcntl`. A child that another thread spawns between the two could inherit the descriptor, if macOS passes a kqueue descriptor to a child at all; neither was tested.

Check: establish by the macOS source, documentation or a probe whether a child spawned in that gap can hold the descriptor. If it can, close the gap and pin it with a test; if macOS has no way to close it, or it cannot, record that in `docs/decisions/0002-spike-results.md`.
