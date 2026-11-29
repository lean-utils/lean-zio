Offer the tests' C helpers to lean-posix

Question: should the functions of `c/test_support.c` be added to lean-posix and removed from lean-zio?
Options: add them to lean-posix and pin the new commit | keep them as test C here

`c/test_support.c` binds what lean-posix at dbf6a7ad73c9 lacks: set a descriptor
non-blocking, one read and one write that give the errno, open a terminal,
`ttyname`, and `waitid` with WNOWAIT. The Lean rules say to write no C the
owner's libraries already cover; fable suggested offering these. The change is in
another repository.
