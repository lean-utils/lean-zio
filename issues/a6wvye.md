lean-zio: the kernel race behind an empty signal wake is not reported to Apple

Question: should the empty wake of a kqueue that watches a signal's kqueue be reported to Apple?
Options: report it with the C probe, filed by the owner | do not report it

Item tukihn: docs/decisions/0002-spike-results.md, "A signal watch with no arrival", holds the measurements, the probe's description and the mechanism read in XNU's source at ac9718fb. No statement of Apple's that this behaviour is intended or a bug was looked for. The probe's source is not in the repository; the record's description is enough to write it again. Filing is an outward action.
