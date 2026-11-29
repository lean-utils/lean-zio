Install the file-check hook in lean-zio's main checkout

Decided by owner 2026-11-29: run it. Not chosen: leave the gate to `lake test` alone.

olcxf6 built the hook (`PreCommit.lean`, `SetupHooks.lean`) and did not install
it: the hooks directory is shared with the main checkout, whose tree had no
`lakefile.lean` before the integration, so every commit there would have failed.
The hook was therefore not tried in a real commit; `lake test` runs the same rule.
