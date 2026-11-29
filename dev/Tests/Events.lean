import Tests.Support

/-! Points 3 to 6 of `docs/decisions/0001-first-api.md`, "What the spike must
show", and the rules of the API. -/

namespace Tests

open LeanZio

/-! ## Point 3: what is ready already fires when armed -/

def point3 : IO Unit := do
  let l ← create
  for _ in [0:100] do
    let (r, w) ← Posix.pipe
    let tw ← armWrite l w
    expectEvents "an empty pipe writable at once" (← poll l) [.ready tw]
    expectEq "a byte" (← Posix.writeAll w "x".toUTF8) 0
    let tr ← armRead l r
    expectEvents "a pipe with a byte readable at once" (← poll l) [.ready tr]
    let tr ← armRead l r
    expectEvents "readable again until read" (← poll l) [.ready tr]
    Posix.close w
    Posix.close r
    let (m, s) ← pty
    expectEq "a byte" (← Posix.writeAll s "x".toUTF8) 0
    let tm ← armRead l m
    expectEvents "a master with output readable at once" (← poll l) [.ready tm]
    Posix.close m
    Posix.close s
  close l
  say "  point 3: a writable pipe, a readable pipe and a readable pty master each fired in the first non-blocking wait after the arm, 100 times (an exited child: point 5; a signal and a wake: point 6)"

/-! ## Point 4: cancel, close and reuse of a descriptor number -/

def point4 : IO Unit := do
  let l ← create
  let rounds := 1000
  let mut reused := 0
  let mut canceled := 0
  let mut readyFirst := 0
  let mut last : Option UInt32 := none
  for i in [0:rounds] do
    let (r, w) ← Posix.pipe
    if last == some r then reused := reused + 1
    let old ← armRead l r
    -- Four states of the old arm at its cancel: registered or not yet, with a
    -- byte to read or without.
    if i % 4 ≥ 2 then expectQuiet "quiet on an empty pipe" l
    if i % 2 == 1 then expectEq "a byte" (← Posix.writeAll w "o".toUTF8) 0
    cancel l old
    cancel l old
    expectError "a second arm before the old event" .alreadyArmed (l.arm r .read)
    expectError "close with a live token" .liveTokens l.close
    match (← poll l).toList with
    | [.canceled t] => expectEq "the canceled token" t old; canceled := canceled + 1
    | [.ready t] => expectEq "the ready token" t old; readyFirst := readyFirst + 1
    | other => fail s!"the old arm's one event: {reprStr other}"
    expectError "cancel after the event" .staleToken (l.cancel old)
    Posix.close r
    Posix.close w
    let (r', w') ← Posix.pipe
    if r' == r then last := some r
    let new ← armRead l r'
    expect "a new token" (new != old)
    expectError "the old token" .staleToken (l.cancel old)
    expectQuiet "nothing for the new arm on a new pipe" l
    expectEq "a byte" (← Posix.writeAll w' "n".toUTF8) 0
    expectEvents "the new arm's own event" (← poll l) [.ready new]
    if r' == r then reused := reused + 1
    Posix.close r'
    Posix.close w'
  -- Many arms in flight: one event each, whatever is canceled.
  let mut pipes : Array (UInt32 × UInt32) := #[]
  for _ in [0:100] do
    let (r, w) ← Posix.pipe
    nonblocking r
    pipes := pipes.push (r, w)
  for round in [0:50] do
    let mut tokens : Array Token := #[]
    for (r, _) in pipes do tokens := tokens.push (← armRead l r)
    if round % 2 == 0 then expectQuiet "quiet" l
    let mut i := 0
    for ((_, w), t) in pipes.zip tokens do
      if i % 3 != 0 then expectEq "a byte" (← Posix.writeAll w "x".toUTF8) 0
      if i % 3 != 1 then cancel l t
      i := i + 1
    let mut seen : Array Token := #[]
    while seen.size < tokens.size do
      for e in ← wait l do
        let t ← match e with
          | .ready t => pure t
          | .canceled t => pure t
          | other => fail s!"{reprStr other}"
        expect "a token of this round, once" (tokens.contains t && !seen.contains t)
        seen := seen.push t
    expectQuiet "nothing more" l
    for (r, _) in pipes do let _ ← readNow r
  for (r, w) in pipes do
    Posix.close r
    Posix.close w
  -- A token is its loop's.
  expectError "a second loop on the thread" .loopExists Loop.create
  let (r, w) ← Posix.pipe
  let mine ← armRead l r
  let theirs ← onThread do
    let other ← create
    let theirs ← armRead other r
    expectError "the first loop's token" .staleToken (other.cancel mine)
    cancel other theirs
    expectEvents "theirs" (← wait other) [.canceled theirs]
    close other
    return theirs
  expectError "another loop's token" .staleToken (l.cancel theirs)
  cancel l mine
  expectEvents "mine" (← wait l) [.canceled mine]
  expectError "a descriptor out of range" .invalidArgument (l.arm 0x80000000 .read)
  close l
  Posix.close r
  Posix.close w
  expectError "arm on a closed loop" .closed (l.arm 0 .read)
  expectError "wait on a closed loop" .closed (l.wait false)
  expectError "close twice" .closed l.close
  expect "the descriptor number to be reused" (reused ≥ rounds)
  say s!"  point 4: {rounds} rounds of arm, cancel, close, reuse (descriptor number reused {reused} times): old arms ended {canceled} canceled, {readyFirst} ready, each once; no event reached a new token; 50 rounds of 100 arms, a third canceled with nothing written, a third written, a third written and then canceled: one event each"

/-! ## Point 5: a child that exits before it is watched -/

/-- macOS's errno of a wait for a pid that is no child left to reap. -/
private def echild : UInt32 := 10

private def expectReaped (pid : UInt32) : IO Unit := do
  match ← waitUnreapedRaw pid with
  | .ok () => fail s!"child {pid} was left to reap"
  | .error e => expectEq s!"the errno of a wait for the reaped {pid}" e echild

private def exitOf (l : Loop) (t : Token) : IO ExitStatus := do
  match (← wait l).toList with
  | [.exited t' status] => expectEq "the exit's token" t' t; pure status
  | other => fail s!"{reprStr other}"

def point5 : IO Unit := do
  let l ← create
  let rounds := 200
  for _ in [0:rounds] do
    let pid ← spawn #["/usr/bin/false"]
    sys "wait for the child's end" (waitUnreapedRaw pid)
    let t ← watchExit l pid
    expectEvents "a child gone before its watch, in the first wait" (← poll l) [.exited t (.exited 1)]
    expectReaped pid
  -- The race: watched at once, ending meanwhile.
  for _ in [0:rounds] do
    let pid ← spawn #["/usr/bin/true"]
    let t ← watchExit l pid
    expectEq "the status" (← exitOf l t) (.exited 0)
    expectReaped pid
  -- Many at once.
  let mut children : Array (UInt32 × Token) := #[]
  for i in [0:50] do
    let pid ← spawnSelf ["exit", toString i]
    children := children.push (pid, ← watchExit l pid)
  let mut ended : Array Token := #[]
  while ended.size < children.size do
    for e in ← wait l do
      let .exited t status := e | fail s!"{reprStr e}"
      let some i := children.findIdx? (·.2 == t) | fail "an unknown token"
      expect "one event for a token" !(ended.contains t)
      expectEq "the child's own code" status (.exited i.toUInt8)
      ended := ended.push t
  for (pid, _) in children do expectReaped pid
  -- A signal's end, and a cancel that leaves the child to be watched again. The
  -- child runs until killed: its input stays open here.
  let (hold, release) ← Posix.pipe
  let pid ← spawnSelf ["hold"] (stdin := hold) (stdout := Posix.devNull)
  Posix.close hold
  let t ← watchExit l pid
  expectError "a second watch of a pid" .alreadyArmed (l.watchExit pid)
  expectQuiet "a running child" l
  cancel l t
  expectEvents "the canceled watch" (← wait l) [.canceled t]
  let t ← watchExit l pid
  kill pid 9
  expectEq "a killed child" (← exitOf l t) (.signaled 9)
  expectReaped pid
  Posix.close release
  let mut kept := 0
  for _ in [0:rounds] do
    let pid ← spawn #["/usr/bin/true"]
    sys "wait for the child's end" (waitUnreapedRaw pid)
    let t ← watchExit l pid
    cancel l t
    match (← wait l).toList with
    | [.canceled t'] =>
      expectEq "the canceled token" t' t
      kept := kept + 1
      let t ← watchExit l pid
      expectEq "the status after a cancel" (← exitOf l t) (.exited 0)
    | [.exited _ status] => expectEq "the status" status (.exited 0)
    | other => fail s!"{reprStr other}"
    expectReaped pid
  -- A watch that was registered, canceled after its child ended: the status is
  -- in the event or still there to watch for.
  let mut late := 0
  for _ in [0:rounds] do
    let (hold, release) ← Posix.pipe
    let pid ← spawnSelf ["hold"] (stdin := hold) (stdout := Posix.devNull)
    Posix.close hold
    let t ← watchExit l pid
    expectQuiet "a running child" l
    expectEq "the release" (← Posix.writeAll release "\n".toUTF8) 0
    sys "wait for the child's end" (waitUnreapedRaw pid)
    cancel l t
    match (← wait l).toList with
    | [.canceled t'] =>
      expectEq "the canceled token" t' t
      late := late + 1
      let t ← watchExit l pid
      expectEq "the status after a cancel" (← exitOf l t) (.exited 0)
    | [.exited t' status] =>
      expectEq "the exit's token" t' t
      expectEq "the status" status (.exited 0)
    | other => fail s!"{reprStr other}"
    expectReaped pid
    Posix.close release
  -- No child to reap.
  let (hold, release) ← Posix.pipe
  let pid ← spawnSelf ["exit", "0"] (stdin := hold)
  Posix.close hold
  Posix.close release
  let _ ← Posix.waitpid pid
  let t ← watchExit l pid
  expectEvents "a pid reaped already" (← wait l) [.failed t .processNotFound]
  expectError "pid 0" .invalidArgument (l.watchExit 0)
  expectError "a negative pid" .invalidArgument (l.watchExit 0xffffffff)
  close l
  say s!"  point 5: {rounds} posix_spawn children gone before the watch gave their status in the first wait; {rounds} watched while ending, 50 at once and a killed one gave theirs; of {rounds} watches canceled at once, {kept} ended canceled and a second watch gave the status; of {rounds} registered watches canceled after the child ended, {late} ended canceled, none lost its status; no child was left to waitpid; a reaped pid: failed processNotFound"

/-! ## Point 6: wakes from another thread and signal storms -/

private def wakes : IO Unit := do
  let l ← create
  let waker ← sys "waker" l.waker
  sys "wake" waker.wake
  sys "wake" waker.wake
  expectEvents "two wakes before a wait are one event" (← poll l) [.woken]
  expectQuiet "and no more" l
  sys "wake" waker.wake
  expectEvents "a wake ends a blocking wait" (← wait l) [.woken]
  -- A thread publishes a count and wakes; the loop takes the count on `woken`.
  -- A lost wake would leave the last wait blocked (the suite's deadline).
  let count ← IO.mkRef 0
  let total := 20000
  let publisher ← IO.asTask (prio := .dedicated) do
    for i in [1:total + 1] do
      count.set i
      sys "wake" waker.wake
  let mut seen := 0
  let mut events := 0
  while seen < total do
    expectEvents "a wake" (← wait l) [.woken]
    events := events + 1
    seen ← count.get
  IO.ofExcept publisher.get
  -- The wake that followed the last count may still be there.
  let rest ← poll l
  expect "at most one more wake" (rest.isEmpty || rest == #[.woken])
  -- One at a time: each wake comes during a wait or just before it.
  let (turnRead, turnWrite) ← Posix.pipe
  let rounds := 2000
  let pinger ← IO.asTask (prio := .dedicated) do
    for i in [0:rounds] do
      -- The loop's thread says it took the round before's wake.
      if i > 0 then expect "a turn" !(← Posix.read turnRead 1).isEmpty
      sys "wake" waker.wake
  for _ in [0:rounds] do
    expectEvents "this round's wake" (← wait l) [.woken]
    expectEq "the turn" (← Posix.writeAll turnWrite "t".toUTF8) 0
  IO.ofExcept pinger.get
  -- Two wakes back to back, so that the second can meet the loop between taking
  -- the first and being ready for more; the next pair waits until the loop has
  -- seen the second's count. A lost second wake leaves a `wait` blocked only when
  -- the loop read the count between the two: no test places a wake there.
  let published ← IO.mkRef 0
  let pairs ← IO.asTask (prio := .dedicated) do
    for i in [0:rounds] do
      for k in [1, 2] do
        published.set (2 * i + k)
        sys "wake" waker.wake
      expect "a turn" !(← Posix.read turnRead 1).isEmpty
  let mut taken := 0
  while taken < 2 * rounds do
    expectEvents "a wake of a pair" (← wait l) [.woken]
    let now ← published.get
    if now != taken && now % 2 == 0 then
      expectEq "the turn" (← Posix.writeAll turnWrite "t".toUTF8) 0
    taken := now
  IO.ofExcept pairs.get
  let _ ← poll l
  Posix.close turnRead
  Posix.close turnWrite
  let elsewhere ← IO.asTask (prio := .dedicated) do
    expectError "wait on another thread" .wrongThread (l.wait false)
    expectError "arm on another thread" .wrongThread (l.arm 0 .read)
    expectError "close on another thread" .wrongThread l.close
    expectError "a waker from another thread" .wrongThread l.waker
    -- A loop of this thread's own runs here.
    let own ← create
    let w ← sys "waker" own.waker
    sys "wake" w.wake
    expectEvents "its wake" (← wait own) [.woken]
    -- And wakes the other loop.
    sys "wake" waker.wake
    close own
  IO.ofExcept elsewhere.get
  expectEvents "a wake from a thread with a loop" (← wait l) [.woken]
  close l
  expectError "a waker of a closed loop" .closed l.waker
  expectError "a wake after close" .closed waker.wake
  say s!"  point 6, wake: before a wait (two are one event); {total} publish-and-wake from another thread seen in {events} events, the last count among them; {rounds} wakes one per wait, none lost; another thread gets wrongThread; after close, closed"

private def signals : IO Unit := do
  let l ← create
  let self ← IO.Process.getPID
  let usr1 : UInt32 := 30
  let t ← watchSignal l .usr1
  expectError "a second watch of a signal" .alreadyArmed (l.watchSignal .usr1)
  expectQuiet "no signal yet" l
  kill self usr1
  expectEvents "the signal" (← wait l) [.signal t]
  -- Between an event and the next watch.
  kill self usr1
  kill self usr1
  let t ← watchSignal l .usr1
  expectEvents "signals before the watch: one event" (← poll l) [.signal t]
  let t ← watchSignal l .usr1
  expectQuiet "and no more" l
  cancel l t
  expectEvents "the canceled watch" (← wait l) [.canceled t]
  -- Two loops, on two threads, each see it.
  let (watching, ready) ← Posix.pipe
  let mine ← watchSignal l .usr1
  let second ← IO.asTask (prio := .dedicated) do
    let other ← create
    let theirs ← watchSignal other .usr1
    expectEq "the second loop's watch" (← Posix.writeAll ready "w".toUTF8) 0
    expectEvents "the second loop" (← wait other) [.signal theirs]
    close other
  expect "the second loop's watch" !(← Posix.read watching 1).isEmpty
  kill self usr1
  expectEvents "the first loop" (← wait l) [.signal mine]
  IO.ofExcept second.get
  Posix.close watching
  Posix.close ready
  let t ← watchSignal l .usr1
  kill self usr1
  expectEvents "still seen after the other loop closed" (← wait l) [.signal t]
  close l
  say "  point 6, signals: SIGUSR1 (default action: terminate) reported; arrivals between watches are one event at the next watch; two loops each see it"

/-- The child of the storm: its controlling terminal is the pty. On each
SIGWINCH it watches again, then reads the size; a byte of input ends the storm,
and then it reports the last size it read. -/
def winchChild : IO UInt32 := do
  nonblocking 0
  let l ← create
  let mut winch ← watchSignal l .winch
  let input ← armRead l 0
  say "armed"
  let mut size : UInt32 × UInt32 := (0, 0)
  let mut events := 0
  let mut empty := 0
  let mut over := false
  while !over do
    for e in ← wait l do
      if e == .signal winch then
        winch ← watchSignal l .winch
        size ← sys "winSizeOf" (Posix.winSizeOf 0)
        events := events + 1
      else if e == .failed winch .emptySignal then
        -- No arrival, so no size is read: the last one must still come.
        winch ← watchSignal l .winch
        empty := empty + 1
      else
        expectEvents "the input" #[e] [.ready input]
        over := true
  -- The last size was set, and its signal sent, before the input was written.
  let mut last ← poll l
  while !last.isEmpty do
    for e in last do
      if e == .failed winch .emptySignal then
        empty := empty + 1
      else
        expectEvents "the last signal" #[e] [.signal winch]
        size ← sys "winSizeOf" (Posix.winSizeOf 0)
        events := events + 1
      winch ← watchSignal l .winch
    last ← poll l
  cancel l winch
  expectEvents "the canceled watch" (← wait l) [.canceled winch]
  close l
  say s!"{size.1} {size.2} {events} {empty}"
  return 0

private def storm : IO Unit := do
  let l ← create
  let rounds := 20
  let sizes := 500
  let mut reports : List Nat := []
  let mut empties := 0
  for round in [0:rounds] do
    let (master, slave) ← pty
    let (outRead, outWrite) ← Posix.pipe
    nonblocking outRead
    let pid ← spawnSelf ["winch"] (stdin := slave) (stdout := outWrite) (setsid := true) (ctty := true)
    Posix.close outWrite
    let first ← readUntil l outRead (·.size ≥ 6)
    expectEq "the child armed" (String.fromUTF8? first) (some "armed\n")
    for i in [1:sizes + 1] do
      expectEq "setWinSize" (← Posix.setWinSize master i.toUInt32 (round + 1).toUInt32) 0
    expectEq "the end of the storm" (← Posix.writeAll master "x".toUTF8) 0
    let report ← readUntil l outRead (fun _ => false)
    let some report := String.fromUTF8? report | fail "a report"
    let [rows, cols, events, empty] := report.trimAscii.toString.splitOn " " | fail s!"a report: {report}"
    let some empty := empty.toNat? | fail "a count"
    empties := empties + empty
    expectEq "the last rows" rows (toString sizes)
    expectEq "the last columns" cols (toString (round + 1))
    let some events := events.toNat? | fail "a count"
    reports := events :: reports
    expectExit pid
    Posix.close master
    Posix.close slave
    Posix.close outRead
  close l
  say s!"  point 6, storm: {rounds} storms of {sizes} size changes of a child's controlling terminal: the child's last read was the last size every time, after {reports.min?.getD 0} to {reports.max?.getD 0} signal events; watches that woke with no arrival: {empties}"

def point6 : IO Unit := do
  wakes
  signals
  storm

end Tests
