zio: a refused kqueue registration is reported as readiness

Question: should zio's PipePoll be fixed to report a changelist error as a failure with its errno?
Options: fix it in a zio fork under lean-utils, pin that and offer it upstream, before rr2-deck relies on the loop | only report it upstream and keep today's pin | leave it and keep the documented limit

Seen in olcxf6, docs/decisions/0002-spike-results.md, point 2 and "Defects found in zio". At the pin
f8ca47367765, `src/ev/backends/kqueue.zig` lines 1171-1175 complete a
`.pipe_poll` with success on any event, `EV_ERROR` included. Arming `/dev/tty`
therefore reports ready with no input and the read says EAGAIN: a consumer that
re-arms spins. A failed registration of a signal watch reaches Lean the same
way. In the design round `20261129-002035-ea41` sol would hold back general
descriptor readiness until this is fixed, and fable would have it block the
spike's exit. `Event.failed` also carries no errno, against
`docs/decisions/0001-first-api.md`. `lake test` point 2 pins today's behaviour.
