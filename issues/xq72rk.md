zio: kqueue's mach_port arm reports success for a refused registration

In `src/ev/backends/kqueue.zig` of the fork commit
5ea0f69777cffdeaa23b82a609eaa673db831c63 the `.mach_port` arm of
`checkCompletion` (line 1199) sets success without looking at `EV_ERROR`, the
same shape as the `.pipe_poll` defect of ffk2s2. Seen by reading the source; not
reproduced. lean-zio arms no `MachPort`, so no lean-zio behaviour depends on it.
Whether to report or fix it upstream is not decided; an upstream report is an
outward action that needs approval.
