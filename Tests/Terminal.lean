import Tests.Support

/-! Points 1, 2, 7 and 8 of `docs/decisions/0001-first-api.md`, "What the spike
must show": PTYs. -/

namespace Tests

open LeanZio

/-! ## Point 1: readiness, partial I/O and the slave's close -/

private def point1Write : IO Unit := do
  let (master, slave) ← pty (slaveNonblocking := true)
  let l ← create
  let chunk := pattern (1 <<< 16)
  let mut sent : ByteArray := .empty
  let mut received : ByteArray := .empty
  let mut accepted : List Nat := []
  for _ in [0:50] do
    let t ← armWrite l master
    expectEvents "an empty master to be writable" (← poll l) [.ready t]
    -- Writes until the terminal takes nothing; what each fill took is counted.
    let mut filled := 0
    repeat
      let n ← writeNow master chunk filled
      if n == 0 then break
      sent := sent ++ chunk.extract filled (filled + n)
      filled := filled + n
    expect "a partial write of the chunk" (0 < filled && filled < chunk.size)
    accepted := filled :: accepted
    let t ← armWrite l master
    expectQuiet "no write readiness on a full master" l
    let (bytes, ended) ← drainNow slave
    expect "the slave still open" !ended
    received := received ++ bytes
    expectEvents "write readiness once the slave read" (← wait l) [.ready t]
    -- What the master could not hand over yet.
    let (rest, _) ← drainNow slave
    received := received ++ rest
  expect "every byte written to the master, in order" (received.data == sent.data)
  close l
  Posix.close master
  Posix.close slave
  say s!"  point 1, write: 50 fills, each took {accepted.min?.getD 0} to {accepted.max?.getD 0} bytes; all {sent.size} bytes arrived in order"

private def point1Read : IO Unit := do
  let (master, slave) ← pty (slaveNonblocking := true)
  let l ← create
  let mut armed ← armRead l master
  expectQuiet "no read readiness on a silent master" l
  let output := pattern 100000
  let mut written := 0
  let mut read : ByteArray := .empty
  let mut shortReads := 0
  while read.size < output.size do
    -- Nothing is left unread here, so the slave takes more.
    if written < output.size then written := written + (← writeNow slave output written)
    expectEvents "read readiness" (← wait l) [.ready armed]
    let some bytes ← readNow master 7 | fail "ready and nothing to read"
    expect "bytes" !bytes.isEmpty
    read := read ++ bytes
    armed ← armRead l master
    if read.size < written then
      -- A short read left bytes, and the next arm fires for them.
      expectEvents "readiness for what a short read left" (← poll l) [.ready armed]
      shortReads := shortReads + 1
      while read.size < written do
        match ← readNow master with
        | some more =>
          expect "the slave still open" !more.isEmpty
          read := read ++ more
        | none =>
          armed ← armRead l master
          expectEvents "readiness for the rest" (← wait l) [.ready armed]
      armed ← armRead l master
  expect "the slave's output, in order" (read.data == output.data)
  expectQuiet "quiet once drained" l
  cancel l armed
  expectEvents "the last arm's end" (← wait l) [.canceled armed]
  close l
  Posix.close master
  Posix.close slave
  say s!"  point 1, read: {output.size} bytes, {shortReads} reads of 7 bytes that left more (the next arm fired at once each time); all in order, quiet once drained"

/-- A child holds the slave until told to end: the end comes after its output. -/
private def point1End : IO Unit := do
  let (master, slave) ← pty
  let (ackRead, ackWrite) ← Posix.pipe
  let pid ← spawnSelf ["hold"] (stdin := ackRead) (stdout := slave)
  Posix.close ackRead
  Posix.close slave
  let l ← create
  let read ← readUntil l master (·.size ≥ 3)
  expect "the child's output" (read.data == "abc".toUTF8.data)
  let t ← armRead l master
  expectQuiet "quiet while the child holds the slave" l
  expectEq "the acknowledgement" (← Posix.writeAll ackWrite "\n".toUTF8) 0
  expectEvents "readiness at the slave's close" (← wait l) [.ready t]
  let (rest, ended) ← drainNow master
  expect "the end, with nothing more" (ended && rest.isEmpty)
  for _ in [0:100] do expectQuiet "no event without an arm after the end" l
  -- The end stays readable: a program that arms again is told again.
  let t ← armRead l master
  expectEvents "the end to stay ready" (← poll l) [.ready t]
  let how ← match ← readRaw master 16 with
    | .ok b => expect "a read of nothing" b.isEmpty; pure "a read of 0 bytes"
    | .error e => expectEq "the errno at the end" e eio; pure "EIO"
  let tw ← armWrite l master
  let writable ← poll l
  if writable.isEmpty then
    cancel l tw
    expectEvents "the write arm's end" (← wait l) [.canceled tw]
  else expectEvents "the write arm's event" writable [.ready tw]
  close l
  expectExit pid
  Posix.close master
  Posix.close ackWrite
  say s!"  point 1, close after the output was read: {how}; ready again if armed again, no event without an arm; a write arm at the end: {if writable.isEmpty then "quiet" else "ready"}"

/-- Reads `master` until the child `pid` has ended, then what is left: the bytes
and the child's status. -/
private def readToExit (l : Loop) (master pid : UInt32) : IO (ByteArray × ExitStatus) := do
  let ending ← watchExit l pid
  let mut reading ← armRead l master
  let mut read := ByteArray.empty
  let mut status : Option ExitStatus := none
  while status.isNone do
    for event in ← wait l do
      match event with
      | .exited t s => expectEq "the exit's token" t ending; status := some s
      | .ready t =>
        expectEq "the read's token" t reading
        read := read ++ (← drainNow master).1
        reading ← armRead l master
      | other => fail s!"read to the exit: {reprStr other}"
  read := read ++ (← drainNow master).1
  cancel l reading
  expectEvents "the read arm's end" (← wait l) [.canceled reading]
  match status with
  | some s => return (read, s)
  | none => fail "no status"

/-- The slave closes with output nobody has read: what arrives is a prefix of
it, then the end. -/
private def point1Buffered : IO Unit := do
  let output := pattern 100
  let l ← create
  let rounds := 20
  let mut whole := 0
  -- A child writes and exits at once; the master reads as soon as it can.
  for _ in [0:rounds] do
    let (master, slave) ← pty
    let pid ← spawnSelf ["burst", "100"] (stdout := slave)
    Posix.close slave
    let read ← readUntil l master (fun _ => false)
    expect "a prefix of the child's output" (isPrefix read output)
    if read.size == output.size then whole := whole + 1
    expectExit pid
    Posix.close master
  -- The master reads only after the child is gone.
  let mut late : List Nat := []
  for _ in [0:3] do
    let (master, slave) ← pty
    let pid ← spawnSelf ["burst", "100"] (stdout := slave)
    Posix.close slave
    sys "wait for the child's end" (waitUnreapedRaw pid)
    let t ← armRead l master
    expectEvents "readiness after the child is gone" (← poll l) [.ready t]
    let (read, ended) ← drainNow master
    expect "the end" ended
    expect "a prefix of the child's output" (isPrefix read output)
    late := read.size :: late
    expectExit pid
    Posix.close master
  -- This process keeps the slave open: the child's end is not the last close.
  let (master, slave) ← pty
  let pid ← spawnSelf ["burst", "100"] (stdin := slave) (stdout := slave)
  sys "wait for the child's end" (waitUnreapedRaw pid)
  let (held, ended) ← drainNow master
  expect "no end while the slave is held" !ended
  expect "the whole output" (held.data == output.data)
  expectExit pid
  Posix.close slave
  Posix.close master
  -- The same with the pty as the child's controlling terminal. Such a child does
  -- not end while its output is unread, so the master is read while its end is
  -- awaited: a parent that waits for the end first hangs.
  let (master, slave) ← pty
  let pid ← spawnSelf ["burst", "100"] (stdin := slave) (stdout := slave) (setsid := true) (ctty := true)
  let (leader, status) ← readToExit l master pid
  expectEq "the end of the session leader" status (.exited 0)
  expect "the whole output" (leader.data == output.data)
  Posix.close slave
  Posix.close master
  -- The last close is this process's, of a non-blocking slave.
  let (master, slave) ← pty (slaveNonblocking := true)
  expectEq "the slave's output" (← writeNow slave output 0) output.size
  Posix.close slave
  let t ← armRead l master
  expectEvents "readiness after the close" (← poll l) [.ready t]
  let (read, ended) ← drainNow master
  expect "the end" ended
  expect "a prefix" (isPrefix read output)
  for _ in [0:100] do expectQuiet "no event without an arm" l
  close l
  Posix.close master
  say s!"  point 1, close with unread output (100 bytes): read at once, whole in {whole} of {rounds}; read after the child was gone, got {late} bytes; non-blocking last close by the parent, got {read.size} bytes; always a prefix, then the end; slave held by the parent: read after the child was gone, {held.size} bytes; the same child as the pty's session leader, read while its end was awaited, {leader.size} bytes"

def point1 : IO Unit := do
  point1Write
  point1Read
  point1End
  point1Buffered

/-! ## Point 2: stdin, the device `ttyname` names and `/dev/tty` -/

/-- The child of `point2`: its stdin and controlling terminal are the pty's
slave. -/
def ttyChild : IO UInt32 := do
  let name ← sys "ttyname" (ttynameRaw 0)
  let named ← sys "open ttyname" (openRaw name)
  let tty ← sys "open /dev/tty" (openRaw "/dev/tty")
  nonblocking 0
  let l ← create
  let onStdin ← armRead l 0
  let onNamed ← armRead l named
  expectQuiet "stdin and the named device quiet before input" l
  let onTty ← armRead l tty
  -- The defect pinned: kqueue refuses the registration and zio calls that ready.
  expectEvents "/dev/tty reported ready with no input" (← poll l) [.ready onTty]
  match ← readRaw tty 16 with
  | .error e => expectEq "the read of /dev/tty with no input" e eagain
  | .ok b => fail s!"/dev/tty gave {b.size} bytes with no input"
  let onTtyWrite ← armWrite l tty
  expectEvents "/dev/tty reported writable" (← poll l) [.ready onTtyWrite]
  say "armed"
  let mut left := [onStdin, onNamed]
  while !left.isEmpty do
    for e in ← wait l do
      match e with
      | .ready t =>
        expect "an armed token" (left.contains t)
        left := left.erase t
      | other => fail s!"{reprStr other}"
  let some bytes ← readNow 0 | fail "stdin ready with nothing to read"
  say s!"stdin read {bytes.size}"
  close l
  say s!"done {name.startsWith "/dev/ttys"}"
  return 0

def point2 : IO Unit := do
  let (master, slave) ← pty
  let (outRead, outWrite) ← Posix.pipe
  nonblocking outRead
  let pid ← spawnSelf ["tty"] (stdin := slave) (stdout := outWrite) (setsid := true) (ctty := true)
  Posix.close outWrite
  let l ← create
  let first ← readUntil l outRead (·.size ≥ 6)
  expectEq "the child armed" (String.fromUTF8? first) (some "armed\n")
  expectEq "input" (← Posix.writeAll master "x".toUTF8) 0
  let rest ← readUntil l outRead (fun _ => false)
  expectEq "the child's report" (String.fromUTF8? rest) (some "stdin read 1\ndone true\n")
  close l
  expectExit pid
  Posix.close master
  Posix.close slave
  Posix.close outRead
  say "  point 2: stdin (the pty's slave) and the ttyname device: quiet until input, then ready; /dev/tty: reported ready (read and write) with no input, its read says EAGAIN (kqueue refuses it, zio calls that ready: a defect, do not arm /dev/tty)"

/-! ## Point 7: a large paste into a child -/

def point7 : IO Unit := do
  let paste := pattern (4 <<< 20)
  let (master, slave) ← pty
  let (outRead, outWrite) ← Posix.pipe
  nonblocking outRead
  let pid ← spawn #["/usr/bin/head", "-c", toString paste.size] (stdin := slave) (stdout := outWrite)
  Posix.close outWrite
  let l ← create
  let child ← watchExit l pid
  let mut reader : Option Token := some (← armRead l outRead)
  let mut writer : Option Token := some (← armWrite l master)
  let mut exited := false
  let mut sent := 0
  let mut got : ByteArray := ByteArray.emptyWithCapacity paste.size
  let mut writes := 0
  let mut partialWrites := 0
  while reader.isSome || writer.isSome || !exited do
    for e in ← wait l do
      match e with
      | .ready t =>
        if some t == writer then
          writer := none
          let n ← writeNow master paste sent
          writes := writes + 1
          if n < paste.size - sent then partialWrites := partialWrites + 1
          sent := sent + n
          if sent < paste.size then writer := some (← armWrite l master)
        else
          expect "the reader's token" (some t == reader)
          reader := none
          match ← readNow outRead with
          | some b =>
            got := got ++ b
            unless b.isEmpty do reader := some (← armRead l outRead)
          | none => reader := some (← armRead l outRead)
      | .exited t status =>
        expectEq "the child's token" t child
        expectEq "head's end" status (.exited 0)
        exited := true
      | other => fail s!"{reprStr other}"
  expectEq "bytes pasted" sent paste.size
  expectEq "bytes out of the child" got.size paste.size
  expect "the paste whole and in order" (got.data == paste.data)
  close l
  Posix.close master
  Posix.close slave
  Posix.close outRead
  say s!"  point 7: {paste.size} bytes into /usr/bin/head through a raw pty arrived whole and in order, in {writes} writes, {partialWrites} of them partial"

/-! ## Point 8: input served while another PTY stays readable -/

def point8 : IO Unit := do
  let (busy, busySlave) ← pty
  let (quiet, quietSlave) ← pty (slaveNonblocking := true)
  let flood ← spawn #["/usr/bin/yes"] (stdout := busySlave)
  Posix.close busySlave
  let l ← create
  let mut busyToken ← armRead l busy
  expectEvents "the flood" (← wait l) [.ready busyToken]
  let rounds := 200
  let mut busyBytes := 0
  let mut busyBeside := 0
  let mut quietToken ← armRead l quiet
  busyToken ← armRead l busy
  -- The busy master is read a little at a time, so it stays readable. Input
  -- that is there when `wait` is called comes with that wait.
  for _ in [0:rounds] do
    expectEq "input" (← writeNow quietSlave "k".toUTF8 0) 1
    let events ← poll l
    expect "the quiet pty in the first wait after its input" (events.contains (.ready quietToken))
    let some b ← readNow quiet | fail "ready with nothing to read"
    expectEq "the input" b.size 1
    quietToken ← armRead l quiet
    if events.contains (.ready busyToken) then
      busyBeside := busyBeside + 1
      let some b ← readNow busy 512 | fail "ready with nothing to read"
      busyBytes := busyBytes + b.size
      busyToken ← armRead l busy
  expect "the flood ready beside the input" (busyBeside > rounds / 2)
  cancel l quietToken
  let mut canceled := false
  while !canceled do
    for e in ← wait l do
      if e == .canceled quietToken || e == .ready quietToken then canceled := true
      else
        expectEvents "the flood" #[e] [.ready busyToken]
        let _ ← readNow busy 512
        busyToken ← armRead l busy
  Posix.close quiet
  Posix.close quietSlave
  -- Through a program: keys typed to `cat` come back while the flood runs.
  let (echo, echoSlave) ← pty
  let cat ← spawn #["/bin/cat"] (stdin := echoSlave) (stdout := echoSlave)
  Posix.close echoSlave
  let mut echoToken ← armRead l echo
  let mut worst := 0
  for _ in [0:rounds] do
    expectEq "a key" (← writeNow echo "k".toUTF8 0) 1
    let mut waits := 0
    let mut answered := false
    while !answered do
      waits := waits + 1
      for e in ← wait l do
        if e == .ready echoToken then
          let some b ← readNow echo | fail "ready with nothing to read"
          expectEq "the echo" b.size 1
          answered := true
          echoToken ← armRead l echo
        else
          expectEvents "the flood" #[e] [.ready busyToken]
          let _ ← readNow busy 512
          busyToken ← armRead l busy
    worst := max worst waits
  cancel l busyToken
  cancel l echoToken
  let mut left := 2
  while left > 0 do
    for e in ← wait l do
      match e with
      | .canceled _ | .ready _ => left := left - 1
      | other => fail s!"{reprStr other}"
  close l
  kill flood 9
  kill cat 9
  expectEq "the flood's end" (← reap flood) (.signaled 9)
  expectEq "cat's end" (← reap cat) (.signaled 9)
  Posix.close busy
  Posix.close echo
  say s!"  point 8: with another master kept readable (ready beside the input in {busyBeside} of {rounds} waits, {busyBytes} bytes read from it), input was in the first wait {rounds} of {rounds} times; cat's echo took at most {worst} waits"

end Tests
