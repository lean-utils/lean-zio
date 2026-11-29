import LeanZio
import Posix

/-! What the tests share: the externs of `c/test_support.c`, expectations and
the loop's results with errors thrown. -/

namespace Tests

open LeanZio

@[extern "lzt_set_nonblocking"]
opaque setNonblockingRaw (fd : UInt32) (on : Bool) : IO (Except UInt32 Unit)

@[extern "lzt_read"]
opaque readRaw (fd : UInt32) (n : USize) : IO (Except UInt32 ByteArray)

@[extern "lzt_write"]
opaque writeRaw (fd : UInt32) (bytes : @& ByteArray) (offset : USize) : IO (Except UInt32 USize)

@[extern "lzt_open"]
opaque openRaw (path : @& String) : IO (Except UInt32 UInt32)

@[extern "lzt_ttyname"]
opaque ttynameRaw (fd : UInt32) : IO (Except UInt32 String)

@[extern "lzt_wait_unreaped"]
opaque waitUnreapedRaw (pid : UInt32) : IO (Except UInt32 Unit)

/-- macOS's errnos the tests expect. -/
def eio : UInt32 := 5
def eagain : UInt32 := 35

def fail {α} (message : String) : IO α := throw (IO.userError message)

def expect (what : String) (holds : Bool) : IO Unit :=
  unless holds do fail s!"expected {what}"

def expectEq {α} [BEq α] [Repr α] (what : String) (got want : α) : IO Unit :=
  unless got == want do fail s!"{what}: got {reprStr got}, expected {reprStr want}"

def sys {ε α} [Repr ε] (what : String) (call : IO (Except ε α)) : IO α := do
  match ← call with
  | .ok a => return a
  | .error e => fail s!"{what}: {reprStr e}"

def expectError {α} (what : String) (want : Error) (call : IO (Except Error α)) : IO Unit := do
  match ← call with
  | .ok _ => fail s!"{what}: succeeded, expected {reprStr want}"
  | .error e => expectEq what e want

def nonblocking (fd : UInt32) : IO Unit := sys "O_NONBLOCK" (setNonblockingRaw fd true)

def create : IO Loop := sys "create" Loop.create
def arm (l : Loop) (fd : UInt32) (d : Direction) : IO Token := sys "arm" (l.arm fd d)
def armRead (l : Loop) (fd : UInt32) : IO Token := arm l fd .read
def armWrite (l : Loop) (fd : UInt32) : IO Token := arm l fd .write
def watchExit (l : Loop) (pid : UInt32) : IO Token := sys "watchExit" (l.watchExit pid)
def watchSignal (l : Loop) (s : Signal) : IO Token := sys "watchSignal" (l.watchSignal s)
def cancel (l : Loop) (t : Token) : IO Unit := sys "cancel" (l.cancel t)
def close (l : Loop) : IO Unit := sys "close" l.close
/-- The events there are now. -/
def poll (l : Loop) : IO (Array Event) := sys "wait" (l.wait false)
/-- At least one event. -/
def wait (l : Loop) : IO (Array Event) := do
  let events ← sys "wait" (l.wait true)
  expect "a blocking wait to return an event" !events.isEmpty
  return events

def expectEvents (what : String) (got : Array Event) (want : List Event) : IO Unit :=
  expectEq what got.toList want

def expectQuiet (what : String) (l : Loop) : IO Unit := do
  expectEvents what (← poll l) []

/-- One read of a non-blocking descriptor: the bytes (none at the end), or
`none` when there is nothing yet. -/
def readNow (fd : UInt32) (n : USize := 65536) : IO (Option ByteArray) := do
  match ← readRaw fd n with
  | .ok b => return some b
  | .error e =>
    if e == eagain then return none
    fail s!"read: errno {e}"

/-- One write: how much was taken, 0 when the descriptor takes nothing now. -/
def writeNow (fd : UInt32) (bytes : ByteArray) (offset : Nat) : IO Nat := do
  match ← writeRaw fd bytes offset.toUSize with
  | .ok n => return n.toNat
  | .error e =>
    if e == eagain then return 0
    fail s!"write: errno {e}"

/-- Everything that can be read now, and whether the end was met (a read of
nothing, or `EIO`). -/
partial def drainNow (fd : UInt32) (read : ByteArray := .empty) : IO (ByteArray × Bool) := do
  match ← readRaw fd 65536 with
  | .ok b => if b.isEmpty then return (read, true) else drainNow fd (read ++ b)
  | .error e =>
    if e == eagain then return (read, false)
    if e == eio then return (read, true)
    fail s!"read: errno {e}"

/-- `n` bytes whose period (251) no buffer size divides. -/
def pattern (n : Nat) : ByteArray := Id.run do
  let mut b := ByteArray.emptyWithCapacity n
  for i in [0:n] do b := b.push (i % 251).toUInt8
  return b

def isPrefix (a b : ByteArray) : Bool := a.size ≤ b.size && (b.extract 0 a.size).data == a.data

/-- A pty, raw, the master non-blocking, the slave too when asked. -/
def pty (slaveNonblocking : Bool := false) : IO (UInt32 × UInt32) := do
  let (m, s) ← sys "openPty" Posix.openPty
  nonblocking m
  if slaveNonblocking then nonblocking s
  return (m, s)

def spawn (argv : Array String) (stdin stdout : UInt32 := Posix.inherit) (setsid ctty := false) :
    IO UInt32 :=
  sys s!"spawn {argv}" (Posix.trySpawn argv (stdin := stdin) (stdout := stdout) (setsid := setsid) (ctty := ctty))

/-- This test program, as a child in `mode`. -/
def spawnSelf (mode : List String) (stdin stdout : UInt32 := Posix.inherit) (setsid ctty := false) :
    IO UInt32 := do
  spawn (#[(← IO.appPath).toString] ++ mode.toArray) stdin stdout setsid ctty

/-- Runs `body` on a thread of its own and gives its result. -/
def onThread {α} (body : IO α) : IO α := do
  let task ← IO.asTask (prio := .dedicated) body
  IO.ofExcept task.get

/-- Waits for the child to end and reaps it, on a loop of a thread of its own:
the caller's thread may have one already. -/
def reap (pid : UInt32) : IO ExitStatus := onThread do
  let l ← create
  let t ← watchExit l pid
  let status ← match (← wait l).toList with
    | [.exited t' status] => expectEq "the exit's token" t' t; pure status
    | other => fail s!"reap {pid}: {reprStr other}"
  close l
  return status

def expectExit (pid : UInt32) : IO Unit := do
  expectEq s!"the end of child {pid}" (← reap pid) (.exited 0)

def kill (pid : UInt32) (signal : UInt32) : IO Unit := do
  expectEq s!"kill {pid} {signal}" (← Posix.kill (Int32.ofNat pid.toNat) signal) 0

def say (line : String) : IO Unit := do
  let out ← IO.getStdout
  out.putStrLn line
  out.flush

/-- Reads the non-blocking `fd` through `l` until `done` holds of what was read
or the end is met. -/
partial def readUntil (l : Loop) (fd : UInt32) (done : ByteArray → Bool)
    (read : ByteArray := .empty) : IO ByteArray := do
  if done read then return read
  match ← readRaw fd 65536 with
  | .ok b =>
    if b.isEmpty then return read
    readUntil l fd done (read ++ b)
  | .error e =>
    if e == eio then return read
    expectEq "the errno of a read" e eagain
    let t ← armRead l fd
    expectEvents "readiness to read" (← wait l) [.ready t]
    readUntil l fd done read

end Tests
