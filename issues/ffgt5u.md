Keep lean-zio's test and check dependencies away from its consumers

Question: should the tests and the file check move to a nested Lake package, so that a consumer fetches neither lean-posix nor lean-files?
Options: move both to a nested package that requires this one | keep the root requires

A root `require` in `lakefile.lean` is fetched by every consumer. fable asked for
the nested package in the design round `20261129-002035-ea41`, with an
amendment of `docs/decisions/0001-first-api.md`; the record of the dependency is
in docs/decisions/0002-spike-results.md. The file-check half is also the queue item about lean-files in a
sub-package (zeek3e).
