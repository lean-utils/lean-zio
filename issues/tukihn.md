A signal watch sometimes wakes with no signal to take

Question: should the cause of `failed emptySignal` be established before a consumer relies on signal watches?
Options: investigate it (record the previous drain's count and the event's flags at each occurrence) and then fix or document it | keep the contract that the program watches again | have the loop re-arm such a watch itself

Seen three times in about seventeen runs of `lake test`, all under the SIGWINCH
storm of point 6 (docs/decisions/0002-spike-results.md, point 6). The cause is not established. Today
`Event.failed _ .emptySignal` reaches Lean; a consumer that treats `failed` as
final stops watching the signal. A loop-side re-arm would spin if the cause were
a refused registration that zio reports as ready; a consumer that watches again
without a bound spins the same way (review rounds `20261129-010012-b796`).
