Keep lean-zio's test and check dependencies away from its consumers

Decided by owner 2026-11-29: move both to a nested package that requires this one. Not chosen: keep the root requires.

A root `require` in `lakefile.lean` is fetched by every consumer. fable asked for
the nested package in the design round `20261129-002035-ea41`, with an
amendment of `docs/decisions/0001-first-api.md`; the record of the dependency is
in docs/decisions/0002-spike-results.md. The file-check half is also the queue item about lean-files in a
sub-package (zeek3e).
