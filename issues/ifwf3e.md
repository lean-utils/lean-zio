Replace lz_wait's one-nanosecond cap with a flush operation in zio

`lz_wait` (`zig/src/loop.zig`, seen at 8d9124e) polls with a cap of `.fromNanoseconds(1)` because a cap of zero would skip zio's backend when nothing is in flight and leave a canceled registration in the kernel. The duration stands in for a missing operation, "submit the buffered changes", and is a local workaround of zio; every non-blocking wait makes at least two such polls, whose cost is not measured (consult round 20261129-030209-4e53, fable).

The change is a further change of the zio fork (a new verified commit, a `pin/<sha12>` tag, `docs/forks.md`, the offer upstream) and needs the owner's approval (`AGENTS.md`, Rule 6).

Check: no duration is passed to force the backend; a test that fails without the flush shows that a canceled registration leaves the kernel in a non-blocking `wait` with nothing in flight.
