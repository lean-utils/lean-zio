zio: a kevent call that fails keeps its changes, so every later wait fails

Question: should the same zio change also drop or split a change buffer that kevent rejects as a whole?
Options: include it in the zio fix and offer it upstream | only report it upstream | leave it as a documented limit

Read in the source, not reproduced (docs/decisions/0002-spike-results.md, "Other limits"). `poll` in
`src/ev/backends/kqueue.zig` (from line 755) passes every buffered change and an
event list of 1024 to one `kevent`, and clears the buffer only after success or
EINTR. By kevent's contract, more failing changes than the event list holds fail
the call; the buffer then stays and each later `Loop.wait` returns `unexpected`.
