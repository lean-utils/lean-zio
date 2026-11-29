Bring the decision records 0001 and 0002 up to the current zio pin

`AGENTS.project.md` says to recheck `docs/decisions/0002-spike-results.md` at each update of the zio pin. Its header attributes every result to zio at f8ca4736 and names three later items that moved the pin to a fork (now 089fc624e388, `docs/forks.md`); whether what the record says rests on zio's code still holds at that pin was not rechecked as a whole. `docs/decisions/0001-first-api.md` still says "Nothing here has been run".

Check: each statement of 0002 that cites zio's code is compared with the pinned source and the record says at which pin it was checked; 0001's sentence is corrected without rewriting the decision.
