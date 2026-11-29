//! The loop behind `LeanZio`: one zio.ev loop, its slots of armed completions,
//! one kqueue per watched signal and the cross-thread waker. It calls no Lean
//! code. c/glue.c is its only caller (and zig/src/loop_test.zig); the
//! contract of every entry is the doc comment of the Lean declaration that
//! reaches it (LeanZio/Loop.lean). macOS only.
const std = @import("std");
const builtin = @import("builtin");
const zio = @import("zio");
const ev = zio.ev;
const c = std.c;

comptime {
    if (builtin.os.tag != .macos) @compileError("lean-zio runs on macOS only: signals are EVFILT_SIGNAL (docs/decisions/0002-spike-results.md)");
    // The glue's object references nothing here by name, so force the exports.
    _ = &lz_create;
}

const gpa = std.heap.c_allocator;

/// A status, as LeanZio/Loop.lean's `Error.ofStatus` reads it; `system` has
/// the errno added.
pub const Status = struct {
    pub const ok: u32 = 0;
    pub const wrong_thread: u32 = 1;
    pub const closed: u32 = 2;
    pub const already_armed: u32 = 3;
    pub const stale_token: u32 = 4;
    pub const live_tokens: u32 = 5;
    pub const out_of_memory: u32 = 6;
    pub const unexpected: u32 = 7;
    pub const invalid_argument: u32 = 8;
    pub const loop_exists: u32 = 9;
    pub const system: u32 = 0x100;
};

/// An event's kind, as LeanZio/Loop.lean's `Event.ofRaw` reads it.
pub const Kind = struct {
    pub const ready: u64 = 0;
    pub const exited: u64 = 1; // payload: the exit code
    pub const killed: u64 = 2; // payload: the signal's number
    pub const signal: u64 = 3;
    pub const canceled: u64 = 4;
    pub const failed: u64 = 5; // payload: a `Failure`
    pub const woken: u64 = 6; // token 0
};

pub const Failure = struct {
    pub const process_not_found: u64 = 0;
    pub const system_resources: u64 = 1;
    pub const unexpected: u64 = 2;
    pub const empty_signal: u64 = 3;
};

/// `LeanZio.Signal`'s constructors, in their order.
const signals = [_]c.SIG{ .HUP, .INT, .QUIT, .USR1, .USR2, .TERM, .CONT, .CHLD, .WINCH };

/// Whether the signal's default action leaves the process running: such a
/// signal needs no handler for EVFILT_SIGNAL to report it.
fn harmlessByDefault(sig: c.SIG) bool {
    return sig == .CONT or sig == .CHLD or sig == .WINCH;
}

// Signal dispositions are the process's: the loops that watch a signal share
// one count, under `disposition_lock`.
var disposition_lock: c.pthread_mutex_t = .{};
var watchers: [signals.len]u32 = @splat(0);
var installed: [signals.len]bool = @splat(false);

fn caught(_: c.SIG) callconv(.c) void {}

fn action(sig: c.SIG, new: ?*const c.Sigaction, old: ?*c.Sigaction) u32 {
    return switch (c.errno(c.sigaction(sig, new, old))) {
        .SUCCESS => Status.ok,
        else => |e| Status.system + @intFromEnum(e),
    };
}

/// Counts a watcher of `signals[i]` and, when it would end or stop the process
/// (SIG_DFL, not harmless), installs a handler that does nothing, which exec
/// resets. Any other disposition stays. Every watcher looks again: other code
/// may have restored the default since the last.
fn holdSignal(i: usize) u32 {
    _ = c.pthread_mutex_lock(&disposition_lock);
    defer _ = c.pthread_mutex_unlock(&disposition_lock);
    const sig = signals[i];
    if (!harmlessByDefault(sig)) {
        var old: c.Sigaction = undefined;
        var status = action(sig, null, &old);
        if (status != Status.ok) return status;
        if (old.handler.handler == c.SIG.DFL) {
            const new: c.Sigaction = .{
                .handler = .{ .handler = caught },
                .mask = std.mem.zeroes(c.sigset_t),
                .flags = c.SA.RESTART,
            };
            status = action(sig, &new, null);
            if (status != Status.ok) return status;
            installed[i] = true;
        }
    }
    watchers[i] += 1;
    return Status.ok;
}

/// Drops a watcher; the last one restores SIG_DFL where the handler installed
/// above is still the signal's. SIG_IGN first: it discards an arrival that the
/// kernel has not delivered yet, which the handler was there to take and which
/// SIG_DFL would turn into the process's end (kill returns before another
/// thread of the process takes the signal).
fn releaseSignal(i: usize) void {
    _ = c.pthread_mutex_lock(&disposition_lock);
    defer _ = c.pthread_mutex_unlock(&disposition_lock);
    watchers[i] -= 1;
    if (watchers[i] != 0 or !installed[i]) return;
    installed[i] = false;
    var now: c.Sigaction = undefined;
    if (action(signals[i], null, &now) != Status.ok) return;
    if (now.handler.handler != caught) return;
    for ([_]?c.Sigaction.handler_fn{ c.SIG.IGN, c.SIG.DFL }) |handler| {
        const next: c.Sigaction = .{
            .handler = .{ .handler = handler },
            .mask = std.mem.zeroes(c.sigset_t),
            .flags = 0,
        };
        if (action(signals[i], &next, null) != Status.ok) return;
    }
}

const KeyKind = enum { read, write, process, signal };

const Op = union(enum) {
    poll: ev.PipePoll,
    process: ev.ProcessWait,
};

/// The storage of one arm. It is live from the arm until `wait` has drained its
/// completion; only then is it, and its descriptor, free to use again.
const Slot = struct {
    index: u32,
    generation: u32 = 1,
    live: bool = false,
    kind: KeyKind = .read,
    /// The descriptor, the pid or the index in `signals`, by `kind`.
    ident: u32 = 0,
    op: Op = undefined,

    fn token(self: *const Slot) u64 {
        return (@as(u64, self.generation) << 32) | self.index;
    }

    fn completion(self: *Slot) *ev.Completion {
        return switch (self.op) {
            inline else => |*op| &op.c,
        };
    }
};

var next_id: std.atomic.Value(u64) = .init(1);

/// zio allows one loop on a thread (it asserts so in its Debug builds).
threadlocal var thread_has_loop: bool = false;

/// The part a waker shares with the loop. The memory is freed when the last of
/// the loop's and the wakers' references is dropped and the loop was closed; a
/// loop dropped without `close` leaks, since only its own thread may end it.
pub const Handle = struct {
    id: u64,
    owner: std.Thread.Id,
    references: std.atomic.Value(u32) = .init(1),
    /// Guards `closed` and `notify` against `close`.
    lock: c.pthread_mutex_t = .{},
    closed: bool = false,
    loop: ev.Loop = undefined,
    waker: ev.Async = undefined,
    /// The waker completed in the current `wait` and is to be added again.
    waker_done: bool = false,
    slots: std.ArrayList(*Slot) = .empty,
    free: std.ArrayList(u32) = .empty,
    signal_queues: [signals.len]c.fd_t = @splat(-1),
    /// The last `wait`'s events, three words each: token, kind, payload.
    events: std.ArrayList(u64) = .empty,

    /// The checks of every entry but the waker's. `closed` is written only by
    /// the owner thread, so the owner reads it without the lock.
    fn enter(self: *Handle) u32 {
        if (std.Thread.getCurrentId() != self.owner) return Status.wrong_thread;
        if (self.closed) return Status.closed;
        return Status.ok;
    }

    fn armed(self: *Handle, kind: KeyKind, ident: u32) bool {
        for (self.slots.items) |slot| {
            if (slot.live and slot.kind == kind and slot.ident == ident) return true;
        }
        return false;
    }

    /// A free slot. Room for it on the free list and for its event is reserved
    /// here, so that draining it cannot fail.
    fn take(self: *Handle) !*Slot {
        if (self.free.pop()) |i| return self.slots.items[i];
        const n = self.slots.items.len + 1;
        try self.slots.ensureTotalCapacity(gpa, n);
        try self.free.ensureTotalCapacity(gpa, n);
        // Every slot's event and the waker's.
        try self.events.ensureTotalCapacity(gpa, 3 * (n + 1));
        const slot = try gpa.create(Slot);
        slot.* = .{ .index = @intCast(n - 1) };
        self.slots.appendAssumeCapacity(slot);
        return slot;
    }

    fn start(self: *Handle, slot: *Slot, kind: KeyKind, ident: u32, op: Op) void {
        slot.live = true;
        slot.kind = kind;
        slot.ident = ident;
        slot.op = op;
        slot.completion().userdata = slot;
        self.loop.add(slot.completion());
    }

    fn retire(self: *Handle, slot: *Slot) void {
        slot.live = false;
        // A slot whose generations are used up is never taken again.
        if (slot.generation == std.math.maxInt(u32)) return;
        slot.generation += 1;
        self.free.appendAssumeCapacity(slot.index);
    }

    fn push(self: *Handle, token: u64, kind: u64, payload: u64) void {
        self.events.appendSliceAssumeCapacity(&.{ token, kind, payload });
    }

    fn report(self: *Handle, slot: *Slot) void {
        const token = slot.token();
        switch (slot.op) {
            .poll => |*op| {
                if (op.getResult()) {
                    if (slot.kind != .signal) {
                        self.push(token, Kind.ready, 0);
                    } else switch (drainSignal(self.signal_queues[slot.ident])) {
                        .arrived => self.push(token, Kind.signal, 0),
                        .empty => self.push(token, Kind.failed, Failure.empty_signal),
                        .failed => self.push(token, Kind.failed, Failure.unexpected),
                    }
                } else |err| switch (err) {
                    error.Canceled => self.push(token, Kind.canceled, 0),
                    // ENOMEM at the registration, for one; a refusal such as
                    // EINVAL is `unexpected` (zio's kqueue.zig).
                    error.SystemResources => self.push(token, Kind.failed, Failure.system_resources),
                    else => self.push(token, Kind.failed, Failure.unexpected),
                }
            },
            .process => |*op| {
                if (op.getResult()) |status| {
                    if (status.signal) |sig| {
                        self.push(token, Kind.killed, sig);
                    } else {
                        self.push(token, Kind.exited, status.code);
                    }
                } else |err| switch (err) {
                    error.Canceled => self.push(token, Kind.canceled, 0),
                    error.ProcessNotFound => self.push(token, Kind.failed, Failure.process_not_found),
                    error.SystemResources => self.push(token, Kind.failed, Failure.system_resources),
                    error.Unexpected => self.push(token, Kind.failed, Failure.unexpected),
                }
            },
        }
    }

    /// Turns the finished completions into events: how many there were.
    fn drain(self: *Handle) usize {
        var n: usize = 0;
        while (self.loop.nextDispatched()) |completion| {
            n += 1;
            if (completion == &self.waker.c) {
                self.push(0, Kind.woken, 0);
                // `wait` adds the waker again once it is done polling.
                self.waker_done = true;
                continue;
            }
            const slot: *Slot = @ptrCast(@alignCast(completion.userdata.?));
            self.report(slot);
            self.retire(slot);
        }
        return n;
    }

    fn drop(self: *Handle) void {
        if (self.references.fetchSub(1, .acq_rel) != 1) return;
        // No reference is left, so nothing reads `closed` concurrently.
        if (self.closed) gpa.destroy(self);
    }
};

const Drained = enum { arrived, empty, failed };

/// Takes the pending arrival of a signal's kqueue, if it holds one.
fn drainSignal(queue: c.fd_t) Drained {
    var out: [1]c.Kevent = undefined;
    const zero: c.timespec = .{ .sec = 0, .nsec = 0 };
    while (true) {
        const n = c.kevent(queue, undefined, 0, &out, out.len, &zero);
        switch (c.errno(n)) {
            .SUCCESS => return if (n == 1) .arrived else .empty,
            .INTR => continue,
            else => return .failed,
        }
    }
}

/// A kqueue that holds the arrivals of `signals[i]`: readable while one has not
/// been taken, so a signal between two arms fires the second.
fn openSignalQueue(i: usize, out: *c.fd_t) u32 {
    const queue = c.kqueue();
    switch (c.errno(queue)) {
        .SUCCESS => {},
        else => |e| return Status.system + @intFromEnum(e),
    }
    errdefer comptime unreachable;
    if (c.fcntl(queue, c.F.SETFD, @as(c_int, c.FD_CLOEXEC)) == -1) {
        const status = Status.system + @as(u32, @intCast(c._errno().*));
        _ = c.close(queue);
        return status;
    }
    const change: [1]c.Kevent = .{.{
        .ident = @intCast(@intFromEnum(signals[i])),
        .filter = c.EVFILT.SIGNAL,
        .flags = c.EV.ADD | c.EV.CLEAR,
        .fflags = 0,
        .data = 0,
        .udata = 0,
    }};
    var none: [1]c.Kevent = undefined;
    const rc = c.kevent(queue, &change, 1, &none, 0, null);
    switch (c.errno(rc)) {
        .SUCCESS => {},
        else => |e| {
            _ = c.close(queue);
            return Status.system + @intFromEnum(e);
        },
    }
    out.* = queue;
    return Status.ok;
}

pub export fn lz_create(out: *?*Handle) u32 {
    out.* = null;
    if (thread_has_loop) return Status.loop_exists;
    const self = gpa.create(Handle) catch return Status.out_of_memory;
    self.* = .{ .id = next_id.fetchAdd(1, .monotonic), .owner = std.Thread.getCurrentId() };
    self.events.ensureTotalCapacity(gpa, 3) catch {
        gpa.destroy(self);
        return Status.out_of_memory;
    };
    self.loop.init(.{ .allocator = gpa, .do_not_call_callbacks = true, .queue_size = 1024 }) catch |err| {
        self.events.deinit(gpa);
        gpa.destroy(self);
        return if (err == error.OutOfMemory) Status.out_of_memory else Status.unexpected;
    };
    self.waker = .init();
    self.loop.add(&self.waker.c);
    thread_has_loop = true;
    out.* = self;
    return Status.ok;
}

pub export fn lz_id(self: *Handle) u64 {
    return self.id;
}

/// A reference for a waker.
pub export fn lz_share(self: *Handle) u32 {
    const status = self.enter();
    if (status != Status.ok) return status;
    _ = self.references.fetchAdd(1, .monotonic);
    return Status.ok;
}

pub export fn lz_release(self: *Handle) void {
    self.drop();
}

pub export fn lz_arm(self: *Handle, fd: u32, write: u8, token: *u64) u32 {
    const status = self.enter();
    if (status != Status.ok) return status;
    if (fd > std.math.maxInt(i32)) return Status.invalid_argument;
    const kind: KeyKind = if (write != 0) .write else .read;
    if (self.armed(kind, fd)) return Status.already_armed;
    const slot = self.take() catch return Status.out_of_memory;
    token.* = slot.token();
    self.start(slot, kind, fd, .{ .poll = .init(@intCast(fd), if (write != 0) .write else .read) });
    return Status.ok;
}

pub export fn lz_watch_exit(self: *Handle, pid: u32, token: *u64) u32 {
    const status = self.enter();
    if (status != Status.ok) return status;
    // 0 and what is negative as a pid_t name groups of processes to waitpid.
    if (pid == 0 or pid > std.math.maxInt(i32)) return Status.invalid_argument;
    if (self.armed(.process, pid)) return Status.already_armed;
    const slot = self.take() catch return Status.out_of_memory;
    token.* = slot.token();
    self.start(slot, .process, pid, .{ .process = .init(@intCast(pid)) });
    return Status.ok;
}

pub export fn lz_watch_signal(self: *Handle, signal: u8, token: *u64) u32 {
    var status = self.enter();
    if (status != Status.ok) return status;
    if (signal >= signals.len) return Status.invalid_argument;
    if (self.armed(.signal, signal)) return Status.already_armed;
    const slot = self.take() catch return Status.out_of_memory;
    if (self.signal_queues[signal] == -1) {
        // The handler before the registration: no arrival can end the process
        // between the two.
        status = holdSignal(signal);
        if (status == Status.ok) {
            status = openSignalQueue(signal, &self.signal_queues[signal]);
            if (status != Status.ok) releaseSignal(signal);
        }
        if (status != Status.ok) {
            self.free.appendAssumeCapacity(slot.index);
            return status;
        }
    }
    token.* = slot.token();
    self.start(slot, .signal, signal, .{ .poll = .init(self.signal_queues[signal], .read) });
    return Status.ok;
}

pub export fn lz_cancel(self: *Handle, loop_id: u64, token: u64) u32 {
    const status = self.enter();
    if (status != Status.ok) return status;
    if (loop_id != self.id) return Status.stale_token;
    const index: u32 = @truncate(token);
    if (index >= self.slots.items.len) return Status.stale_token;
    const slot = self.slots.items[index];
    if (!slot.live or slot.token() != token) return Status.stale_token;
    // No effect on a completion that already finished: its own result is then
    // the token's one event.
    self.loop.cancel(slot.completion());
    return Status.ok;
}

pub export fn lz_wait(self: *Handle, block: u8, events: *[*]const u64, len: *usize) u32 {
    var status = self.enter();
    if (status != Status.ok) return status;
    self.events.clearRetainingCapacity();
    // One poll does not report all that is ready. zio buffers its kqueue
    // changes and hands them to the next kevent call, and a call in which a
    // change fails (the EV_DELETE of a process watch the kernel removed itself,
    // a refused EV_ADD) returns those errors without the events. So poll until
    // two polls in a row finish nothing: the second had no change left to apply.
    // This also removes the registrations of the events handed out while their
    // descriptors are still open. It ends: a pass that finishes something ends
    // an arm, and the waker is added again only after the last pass.
    var idle: u32 = 0;
    while (idle < 2 or (block != 0 and self.events.items.len == 0)) {
        // A cap of zero would skip the backend when nothing is in flight, and
        // leave a canceled registration in the kernel.
        const cap: zio.Duration = if (block != 0 and self.events.items.len == 0) .max else .fromNanoseconds(1);
        self.loop.poll(cap) catch {
            // What was drained is the only copy of those events, so they are
            // handed out and this error is not; it is reported if a later
            // `wait` meets it with nothing drained.
            if (self.events.items.len == 0) status = Status.unexpected;
            break;
        };
        idle = if (self.drain() == 0) idle + 1 else 0;
    }
    if (self.waker_done) {
        self.waker_done = false;
        // A wake since the waker completed is held in `pending`, which `add`
        // reads: the next `wait` reports it.
        self.loop.add(&self.waker.c);
    }
    events.* = self.events.items.ptr;
    len.* = self.events.items.len;
    return status;
}

pub export fn lz_close(self: *Handle) u32 {
    const status = self.enter();
    if (status != Status.ok) return status;
    for (self.slots.items) |slot| {
        if (slot.live) return Status.live_tokens;
    }
    _ = c.pthread_mutex_lock(&self.lock);
    defer _ = c.pthread_mutex_unlock(&self.lock);
    self.closed = true;
    self.loop.deinit();
    thread_has_loop = false;
    for (&self.signal_queues, 0..) |*queue, i| {
        if (queue.* == -1) continue;
        _ = c.close(queue.*);
        queue.* = -1;
        releaseSignal(i);
    }
    for (self.slots.items) |slot| gpa.destroy(slot);
    self.slots.clearAndFree(gpa);
    self.free.clearAndFree(gpa);
    self.events.clearAndFree(gpa);
    return Status.ok;
}

/// The one entry for any thread.
pub export fn lz_wake(self: *Handle) u32 {
    _ = c.pthread_mutex_lock(&self.lock);
    defer _ = c.pthread_mutex_unlock(&self.lock);
    if (self.closed) return Status.closed;
    self.waker.notify();
    return Status.ok;
}
