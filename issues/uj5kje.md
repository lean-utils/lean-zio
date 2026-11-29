lean-zio: a kernel race ends a healthy signal watch as failed emptySignal

Question: what should the loop do with a signal watch that wakes with no arrival?
Options: complete nothing: arm the watch again inside the loop under the same token and remove Failure.emptySignal | report it as an event of its own, not a failed one | keep failed emptySignal as now documented | register the signal in the loop's own kqueue through a new operation in the zio fork

Found by item tukihn: docs/decisions/0002-spike-results.md, "A signal watch with no arrival". The wake is consistent with an XNU race and no watched arrival is behind it (read in the source of xnu-12377.121.6; the counts of a probe on xnu-13432 add up to the signals sent). A consumer that treats `failed` as final stops watching the signal.

Every option changes the public API or its contract except the third, and the response to a behavior of the operating system is the owner's (AGENTS.md, Rule 6). The first option was named "have the loop re-arm such a watch itself" and not chosen on 2026-11-29, before the cause was known; it is asked again on that new evidence. The item's agent recommends it with the conditions below; in consult round 20261129-025750-60b0 sol found it reasonable under such conditions, and fable called it sound only with the first and third of them and otherwise preferred the second.

First option, conditions: a cancel that loses to the empty wake must still end the token as `canceled` (a silent re-arm would drop it, and `close` would return `liveTokens` for ever), so the slot needs a cancel-requested state; the previous outer registration is removed before the new one, so that one registration exists; `wait`'s argument that it ends (zig/src/loop.zig, `lz_wait`: a pass that finishes something ends an arm) must be restated; a count of such wakes stays visible, since a repeat from another cause would otherwise spin inside `wait` unseen; the slot is not retired in `drain`.

Fourth option: the signal's own kqueue now holds arrivals between two watches; a registration per arm would lose them, so it must persist and the loop must latch an arrival. That a blocking `kevent` on the filter's own kqueue shows no event in this race is read in the source, not measured. zio.ev has no signal operation, so this is a feature in the fork.
