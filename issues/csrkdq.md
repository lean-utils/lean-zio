lean-zio: a failed event carries no errno, against decision 0001

Question: should lean-zio's `failed` event carry the errno, or should 0001 be amended to say that it names the failure without one?
Options: amend 0001: named `Failure` constructors, no errno until a consumer needs it | carry the errno: zio keeps it in the operation's result (a further fork change offered upstream) and the public `Failure` or `failed` gains it | leave 0001 and the code disagreeing

`docs/decisions/0001-first-api.md:36` says "Errors are a closed Lean inductive
that keeps the errno". `LeanZio/Loop.lean:87` documents `Failure` with "zio keeps
no errno here": zio's `getResult` returns a Zig error name, and
`zig/src/loop.zig` (`report`) maps it to `systemResources`, `processNotFound`,
`emptySignal` or `unexpected`. Since ffk2s2 a descriptor kqueue refuses ends as
`failed .unexpected`, so a consumer cannot tell a refusal from another failure.
Both choices change either a public type or a decision record. If the Lean type
changes anyway, a constructor for "kqueue refuses this descriptor" can be
considered with it (it needs a distinct zio error). Consult round
20261129-013027-e8ac (sol, hydrogen, fable) agreed that this is separable from
ffk2s2. Seen at lean-zio 5cb8909.
