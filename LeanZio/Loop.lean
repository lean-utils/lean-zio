/-!
# An event loop Lean owns

A `Loop` is one zio.ev loop on macOS's kqueue. The program arms interest in a
descriptor's readiness, a child's exit or a signal, then `wait`s for events.
Interest is one-shot: each arm returns a `Token` that ends in exactly one
`Event` (ready, exit, signal, canceled or failed), and the program decides every
re-arm. Nothing calls back into Lean.

One thread owns a loop: the one that created it. Every function here but
`Waker.wake` returns `Error.wrongThread` on another. A Lean `Task` is not a
thread, so a loop belongs to the main thread or to one `.dedicated` task, which
runs it from `create` to `close`. A loop dropped without `close` is never ended:
its memory and descriptors stay until the process ends.

The first API is provisional (`docs/decisions/0001-first-api.md`); what the
spike measured, and its limits, are in `docs/decisions/0002-spike-results.md`.
-/

namespace LeanZio

private opaque HandlePointed : NonemptyType
/-- The loop's native object (`zig/src/loop.zig`, `Handle`). -/
private def Handle : Type := HandlePointed.type
private instance : Nonempty Handle := HandlePointed.property

/-- Why a call did nothing. -/
inductive Error where
  /-- The caller is not the thread that created the loop. -/
  | wrongThread
  /-- The loop was closed. -/
  | closed
  /-- The descriptor and direction, the pid or the signal already has a token
  whose event `wait` has not returned. -/
  | alreadyArmed
  /-- The token is another loop's, or its event was already returned. -/
  | staleToken
  /-- `close` while a token's event has not been returned. -/
  | liveTokens
  | outOfMemory
  /-- A descriptor or pid out of range (a pid of 0 or negative names a group). -/
  | invalidArgument
  /-- A system call of the binding failed with this errno. -/
  | system (errno : UInt32)
  /-- zio failed without saying why. -/
  | unexpected
  /-- `create` on a thread that has a loop not closed yet. -/
  | loopExists
  deriving DecidableEq, Repr

/-- The statuses of `zig/src/loop.zig`'s `Status`, but 0. -/
private def Error.ofStatus (s : UInt32) : Error :=
  if s == 1 then .wrongThread
  else if s == 2 then .closed
  else if s == 3 then .alreadyArmed
  else if s == 4 then .staleToken
  else if s == 5 then .liveTokens
  else if s == 6 then .outOfMemory
  else if s == 8 then .invalidArgument
  else if s == 9 then .loopExists
  else if s ≥ 0x100 then .system (s - 0x100)
  else .unexpected

inductive Direction where
  | read
  | write
  deriving DecidableEq, Repr

/-- The signals that can be watched. -/
inductive Signal where
  | hup | int | quit | usr1 | usr2 | term | cont | chld | winch
  deriving DecidableEq, Repr

/-- The name of one arm: its loop, and its slot and generation there. -/
structure Token where
  private mk ::
  private loop : UInt64
  private raw : UInt64
  deriving DecidableEq, Repr

/-- How a child ended; `lean-zio` has reaped it. -/
inductive ExitStatus where
  | exited (code : UInt8)
  | signaled (signal : UInt8)
  deriving DecidableEq, Repr

/-- Why an armed token ended without what it waited for. zio keeps no errno
here. -/
inductive Failure where
  /-- The pid is no child of this process that is left to reap. -/
  | processNotFound
  | systemResources
  | unexpected
  /-- A signal watch woke and there was no arrival to take. Seen under a storm
  of `SIGWINCH`. It is consistent with a race in macOS's kernel: a signal posted
  to the process while the loop takes the watched signal's arrivals can leave the
  watch's queue marked ready with nothing in it
  (`docs/decisions/0002-spike-results.md`, "A signal watch with no arrival"). By
  that reading no arrival of the watched signal is behind such a wake: each was
  counted by an earlier `signal` event or wakes a later watch. The token ends,
  but the signal's watching has not failed: a program that wants the signal
  watches it again. Measured on one kernel and read in the source of an earlier
  one; Apple guarantees none of it. -/
  | emptySignal
  deriving DecidableEq, Repr

inductive Event where
  /-- The descriptor is ready in the armed direction, or at its end, or in an
  error: the next read or write says which. A descriptor kqueue refuses to
  watch (`/dev/tty`, `/dev/null`) is not reported ready: its token ends as
  `failed`. -/
  | ready (token : Token)
  /-- The child ended and was reaped. -/
  | exited (token : Token) (status : ExitStatus)
  /-- The signal came at least once since the loop first watched it or since its
  last event; not how often. -/
  | signal (token : Token)
  /-- `cancel` ended the token. -/
  | canceled (token : Token)
  | failed (token : Token) (failure : Failure)
  /-- `Waker.wake` was called at least once since the last `woken`, or since
  `create`. -/
  | woken
  deriving DecidableEq, Repr

/-- One event from its three words (`zig/src/loop.zig`, `Kind`); a kind this
does not know is the token's failure. -/
private def Event.ofRaw (loop raw kind payload : UInt64) : Event :=
  let t : Token := ⟨loop, raw⟩
  if kind == 0 then .ready t
  else if kind == 1 then .exited t (.exited payload.toUInt8)
  else if kind == 2 then .exited t (.signaled payload.toUInt8)
  else if kind == 3 then .signal t
  else if kind == 4 then .canceled t
  else if kind == 6 then .woken
  else .failed t <|
    if kind != 5 then .unexpected
    else if payload == 0 then .processNotFound
    else if payload == 1 then .systemResources
    else if payload == 3 then .emptySignal
    else .unexpected

structure Loop where
  private mk ::
  private handle : Handle

/-- Wakes its loop from any thread. -/
structure Waker where
  private mk ::
  private handle : Handle

@[extern "lean_zio_create"]
private opaque createRaw : IO (Except UInt32 Handle)

@[extern "lean_zio_id"]
private opaque idRaw (h : @& Handle) : UInt64

@[extern "lean_zio_share"]
private opaque shareRaw (h : @& Handle) : IO (Except UInt32 Handle)

@[extern "lean_zio_arm"]
private opaque armRaw (h : @& Handle) (fd : UInt32) (write : Bool) : IO (Except UInt32 UInt64)

@[extern "lean_zio_watch_exit"]
private opaque watchExitRaw (h : @& Handle) (pid : UInt32) : IO (Except UInt32 UInt64)

@[extern "lean_zio_watch_signal"]
private opaque watchSignalRaw (h : @& Handle) (signal : UInt8) : IO (Except UInt32 UInt64)

@[extern "lean_zio_cancel"]
private opaque cancelRaw (h : @& Handle) (loop token : UInt64) : IO (Except UInt32 Unit)

@[extern "lean_zio_wait"]
private opaque waitRaw (h : @& Handle) (block : Bool) : IO (Except UInt32 (Array UInt64))

@[extern "lean_zio_close"]
private opaque closeRaw (h : @& Handle) : IO (Except UInt32 Unit)

@[extern "lean_zio_wake"]
private opaque wakeRaw (h : @& Handle) : IO (Except UInt32 Unit)

namespace Loop

/-- A loop owned by the calling thread, which has no other loop until it closes
this one (`Error.loopExists`): zio allows one per thread. -/
def create : IO (Except Error Loop) := do
  return match ← createRaw with
    | .ok h => .ok ⟨h⟩
    | .error s => .error (.ofStatus s)

private def token (l : Loop) (r : Except UInt32 UInt64) : Except Error Token :=
  match r with
  | .ok raw => .ok ⟨idRaw l.handle, raw⟩
  | .error s => .error (.ofStatus s)

/-- Waits for `fd` to be ready to read or write; ready at once if it is already.
At most one live token per descriptor and direction. Keep `fd` open until the
token's event has been returned: after an earlier close the event may never come,
or come for another file that got the number. See
`Event.ready` for the descriptors kqueue refuses. -/
def arm (l : Loop) (fd : UInt32) (direction : Direction) : IO (Except Error Token) :=
  l.token <$> armRaw l.handle fd (direction == .write)

/-- Waits for the child `pid` to end, also one that ended before this call, and
reaps it. From this call until `wait` has returned the token's event, nothing
else may wait for that pid. A canceled token leaves the child unreaped: watch it
again. So does a `failed` one other than `processNotFound`: the system refused to
watch a child that has not ended, and `wait` does not wait for it. A pid of a
living process that is no child is accepted, and ends as `processNotFound` when
that process ends, or at once if the system refuses to watch it.

A child that leads the session of a pty may not end while its output is unread:
read the master while waiting for its exit. `watchExit` only queues the watch;
the next `wait`, blocking or not, installs it in the system. Have it installed
before such a child can begin to end. A `wait` that tries to install the watch of
a child that is ending, and has not ended, can block until it ends, also with
`block := false`; if its end waits for this thread to read the master, that
`wait` never returns. -/
def watchExit (l : Loop) (pid : UInt32) : IO (Except Error Token) :=
  l.token <$> watchExitRaw l.handle pid

/-- Waits for a signal sent to the process. The loop notes arrivals from its
first watch of that signal until `close`, so one that comes between an event and
the next watch fires that watch. For `hup`, `int`, `quit`, `usr1`, `usr2` and
`term` left at their default action, the process gets a handler that does
nothing (which exec resets) until every loop that watched it is closed; closing
the last ignores the signal for a moment, which discards an arrival not delivered
yet, and then restores the default. A child that another thread spawns in that
moment inherits the signal ignored. Another disposition stays, and then what it
does happens too; code that changes a watched signal's disposition while a loop
starts or stops watching it races with the loop. A signal raised
for one thread (`raise`, `pthread_kill`) is not promised to be seen. -/
def watchSignal (l : Loop) (signal : Signal) : IO (Except Error Token) :=
  l.token <$> watchSignalRaw l.handle signal.ctorIdx.toUInt8

/-- Asks for the token to end. Its one event still comes from `wait`:
`canceled`, or what had happened already. Until then the descriptor stays armed
and open. -/
def cancel (l : Loop) (t : Token) : IO (Except Error Unit) := do
  return (← cancelRaw l.handle t.loop t.raw).mapError .ofStatus

private def decode (loop : UInt64) (words : Array UInt64) : Array Event :=
  (Array.range (words.size / 3)).map fun i =>
    Event.ofRaw loop (words[3 * i]?.getD 0) (words[3 * i + 1]?.getD 0) (words[3 * i + 2]?.getD 0)

/-- The events that happened, in no promised order: all that is ready when it is
called and what becomes ready while it collects them (not tested with more than
1024 descriptors and pids at once). With `block`, it
returns when there is at least one (a signal handler does not end the wait);
without, at once, perhaps with none. -/
def wait (l : Loop) (block : Bool := true) : IO (Except Error (Array Event)) := do
  return match ← waitRaw l.handle block with
    | .ok words => .ok (decode (idRaw l.handle) words)
    | .error s => .error (.ofStatus s)

/-- Ends the loop. Every token's event must have been returned first
(`Error.liveTokens`); wakers then get `Error.closed`. -/
def close (l : Loop) : IO (Except Error Unit) := do
  return (← closeRaw l.handle).mapError .ofStatus

/-- A waker of this loop. The loop's thread makes it; any thread may use it. -/
def waker (l : Loop) : IO (Except Error Waker) := do
  return match ← shareRaw l.handle with
    | .ok h => .ok ⟨h⟩
    | .error s => .error (.ofStatus s)

end Loop

/-- Makes the loop's current or next `wait` return `Event.woken`. Several wakes
may share one event, and a wake made while a `wait` is returning may bring one
more; none is lost. So publish the work first, then wake, and on `woken` take
all the work there is. -/
def Waker.wake (w : Waker) : IO (Except Error Unit) := do
  return (← wakeRaw w.handle).mapError .ofStatus

end LeanZio
