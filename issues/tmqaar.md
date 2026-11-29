Closing the last watcher of a signal can lose it and leak SIG_IGN to a child

Question: should closing the last watching loop keep restoring the default disposition of a signal?
Options: keep restoring it, with the two windows documented | leave the do-nothing handler installed until the process ends | restore it only when the program asks for it explicitly

`zig/src/loop.zig`, `releaseSignal`, sets SIG_IGN and then SIG_DFL, because
SIG_DFL alone let an undelivered arrival kill the test process. In that moment an
arrival, also SIGTERM, is discarded, and a child another thread spawns inherits
the signal ignored across exec. Keeping the handler removes both windows but
leaves SIGTERM without effect after the loop is closed. Other code changing the
disposition meanwhile races too (docs/decisions/0002-spike-results.md, "Other limits").
