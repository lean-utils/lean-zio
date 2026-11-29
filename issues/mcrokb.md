zio: arming a descriptor kqueue refuses prints "please file a bug report" to stderr

Question: how should a refused PipePoll registration stop logging zio's "unexpected error" warning?
Options: the fork returns `error.Unexpected` for EINVAL there without the log | the fork adds a dedicated `PipePoll` error without a log | wait for upstream's review of https://github.com/lalinsky/zio/pull/953 and take its choice

With the fork pinned at 5ea0f69777cf, arming `/dev/tty` fails the token and
`lake test` (point 2) prints, once per arm:

    warning(zio): unexpected error: .INVAL (22) - please file a bug report: https://github.com/lalinsky/zio/issues/new

EINVAL goes through zio's `unexpectedError`. A program that draws on the
terminal and does not redirect stderr (rr2-deck) would get that line in its
screen. Consult round 20261129-013027-e8ac split on the form: sol and hydrogen
for `error.Unexpected` without a log (no change of the public error set), fable
for a dedicated error; all three for changing it. A change of the fork needs a
new verified commit, a new `pin/<sha12>` tag, an update of PR 953 and of
`docs/forks.md` and `docs/decisions/0002-spike-results.md`.
