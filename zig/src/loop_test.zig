//! `zig build test`: the loop's own rules, without Lean. What the kernel does
//! on PTYs, processes and signals is tested through the Lean API (Tests/).
const std = @import("std");
const loop = @import("loop.zig");
const Status = loop.Status;
const Kind = loop.Kind;
const c = std.c;
const expectEqual = std.testing.expectEqual;

const Fixture = struct {
    handle: *loop.Handle,
    pipe: [2]c.fd_t,

    fn init() !Fixture {
        var handle: ?*loop.Handle = null;
        try expectEqual(Status.ok, loop.lz_create(&handle));
        var pipe: [2]c.fd_t = undefined;
        try expectEqual(@as(c_int, 0), c.pipe(&pipe));
        return .{ .handle = handle.?, .pipe = pipe };
    }

    fn deinit(self: *Fixture) !void {
        try expectEqual(Status.ok, loop.lz_close(self.handle));
        loop.lz_release(self.handle);
        _ = c.close(self.pipe[0]);
        _ = c.close(self.pipe[1]);
    }

    fn arm(self: *Fixture) !u64 {
        var token: u64 = 0;
        try expectEqual(Status.ok, loop.lz_arm(self.handle, @intCast(self.pipe[0]), 0, &token));
        return token;
    }

    fn poll(self: *Fixture) ![]const u64 {
        var ptr: [*]const u64 = undefined;
        var len: usize = 0;
        try expectEqual(Status.ok, loop.lz_wait(self.handle, 0, &ptr, &len));
        return ptr[0..len];
    }
};

test "a canceled arm ends in one event, and only then is the key free" {
    var f = try Fixture.init();
    const first = try f.arm();
    var token: u64 = 0;
    try expectEqual(Status.already_armed, loop.lz_arm(f.handle, @intCast(f.pipe[0]), 0, &token));
    try expectEqual(Status.live_tokens, loop.lz_close(f.handle));
    try expectEqual(Status.ok, loop.lz_cancel(f.handle, loop.lz_id(f.handle), first));
    try expectEqual(Status.ok, loop.lz_cancel(f.handle, loop.lz_id(f.handle), first));
    try expectEqual(Status.already_armed, loop.lz_arm(f.handle, @intCast(f.pipe[0]), 0, &token));
    try std.testing.expectEqualSlices(u64, &.{ first, Kind.canceled, 0 }, try f.poll());
    try expectEqual(Status.stale_token, loop.lz_cancel(f.handle, loop.lz_id(f.handle), first));
    const second = try f.arm();
    try std.testing.expect(second != first);
    try expectEqual(Status.stale_token, loop.lz_cancel(f.handle, loop.lz_id(f.handle) + 1, second));
    try expectEqual(@as(usize, 0), (try f.poll()).len);
    try expectEqual(@as(isize, 1), c.write(f.pipe[1], "x", 1));
    try std.testing.expectEqualSlices(u64, &.{ second, Kind.ready, 0 }, try f.poll());
    try f.deinit();
}

test "a wake is one event, and a closed loop refuses every entry" {
    var f = try Fixture.init();
    try expectEqual(Status.ok, loop.lz_share(f.handle));
    try expectEqual(Status.ok, loop.lz_wake(f.handle));
    try expectEqual(Status.ok, loop.lz_wake(f.handle));
    try std.testing.expectEqualSlices(u64, &.{ 0, Kind.woken, 0 }, try f.poll());
    try expectEqual(@as(usize, 0), (try f.poll()).len);
    const handle = f.handle;
    try f.deinit();
    try expectEqual(Status.closed, loop.lz_wake(handle));
    var token: u64 = 0;
    try expectEqual(Status.closed, loop.lz_arm(handle, 0, 0, &token));
    try expectEqual(Status.closed, loop.lz_close(handle));
    loop.lz_release(handle);
}

fn fromAnotherThread(handle: *loop.Handle, status: *u32) void {
    var token: u64 = 0;
    status.* = loop.lz_arm(handle, 0, 0, &token);
}

fn shareFromAnotherThread(handle: *loop.Handle, status: *u32) void {
    status.* = loop.lz_share(handle);
}

test "another thread is refused" {
    var f = try Fixture.init();
    var status: u32 = Status.ok;
    const thread = try std.Thread.spawn(.{}, fromAnotherThread, .{ f.handle, &status });
    thread.join();
    try expectEqual(Status.wrong_thread, status);
    const sharing = try std.Thread.spawn(.{}, shareFromAnotherThread, .{ f.handle, &status });
    sharing.join();
    try expectEqual(Status.wrong_thread, status);
    try f.deinit();
}

fn disposition() !?c.Sigaction.handler_fn {
    var now: c.Sigaction = undefined;
    try expectEqual(@as(c_int, 0), c.sigaction(.USR2, null, &now));
    return now.handler.handler;
}

test "a watched signal that would end the process is caught until the loop closes" {
    var f = try Fixture.init();
    const usr2 = 4; // `LeanZio.Signal.usr2`
    var token: u64 = 0;
    try expectEqual(Status.ok, loop.lz_watch_signal(f.handle, usr2, &token));
    try expectEqual(Status.ok, loop.lz_cancel(f.handle, loop.lz_id(f.handle), token));
    _ = try f.poll();
    try std.testing.expect(try disposition() != c.SIG.DFL);
    // An arrival not delivered when the loop closes must not end the process:
    // blocked, it stays pending through the close.
    var set = std.posix.sigemptyset();
    std.posix.sigaddset(&set, .USR2);
    std.posix.sigprocmask(c.SIG.BLOCK, &set, null);
    defer std.posix.sigprocmask(c.SIG.UNBLOCK, &set, null);
    try expectEqual(@as(c_int, 0), c.raise(.USR2));
    try f.deinit();
    // A signal still pending would be delivered here, to the default action.
    std.posix.sigprocmask(c.SIG.UNBLOCK, &set, null);
    try std.testing.expect(try disposition() == c.SIG.DFL);
}

fn watchElsewhere(caught: *bool) void {
    var f = Fixture.init() catch return;
    var token: u64 = 0;
    if (loop.lz_watch_signal(f.handle, 4, &token) != Status.ok) return;
    caught.* = (disposition() catch return) != c.SIG.DFL;
    _ = loop.lz_cancel(f.handle, loop.lz_id(f.handle), token);
    _ = f.poll() catch return;
    f.deinit() catch return;
}

test "a later watcher catches a signal whose default was restored meanwhile" {
    var f = try Fixture.init();
    var token: u64 = 0;
    try expectEqual(Status.ok, loop.lz_watch_signal(f.handle, 4, &token));
    var default: c.Sigaction = .{
        .handler = .{ .handler = c.SIG.DFL },
        .mask = std.mem.zeroes(c.sigset_t),
        .flags = 0,
    };
    try expectEqual(@as(c_int, 0), c.sigaction(.USR2, &default, null));
    var caught = false;
    const thread = try std.Thread.spawn(.{}, watchElsewhere, .{&caught});
    thread.join();
    try std.testing.expect(caught);
    try expectEqual(Status.ok, loop.lz_cancel(f.handle, loop.lz_id(f.handle), token));
    _ = try f.poll();
    try f.deinit();
    try std.testing.expect(try disposition() == c.SIG.DFL);
}

test "a thread has one loop at a time" {
    var f = try Fixture.init();
    var second: ?*loop.Handle = null;
    try expectEqual(Status.loop_exists, loop.lz_create(&second));
    try std.testing.expect(second == null);
    try f.deinit();
    var next = try Fixture.init();
    try next.deinit();
}

test "pids that name groups are refused" {
    var f = try Fixture.init();
    var token: u64 = 0;
    try expectEqual(Status.invalid_argument, loop.lz_watch_exit(f.handle, 0, &token));
    try expectEqual(Status.invalid_argument, loop.lz_watch_exit(f.handle, 0xffff_ffff, &token));
    try f.deinit();
}

// The check of the zio fork's process wait (docs/forks.md): on the pin before
// it, the first wait below blocks for ever.
test "a refused watch of a live child fails without waiting for it" {
    var f = try Fixture.init();
    const io = std.testing.io;
    var child = try std.process.spawn(io, .{ .argv = &.{ "/bin/sh", "-c", "read line; exit 5" }, .stdin = .pipe });
    defer if (child.id != null) child.kill(io);
    const pid: u32 = @intCast(child.id.?);

    var token: u64 = 0;
    try expectEqual(Status.ok, loop.lz_watch_exit(f.handle, pid, &token));
    // The kernel refuses the queued registration when it is turned into the
    // deletion of a registration that does not exist.
    const changes = f.handle.loop.backend.change_buffer.items;
    const change = &changes[changes.len - 1];
    try expectEqual(c.EVFILT.PROC, change.filter);
    try expectEqual(@as(usize, pid), change.ident);
    change.flags = c.EV.DELETE;
    // The child's stdin is open, so it cannot have ended.
    try std.testing.expectEqualSlices(u64, &.{ token, Kind.failed, loop.Failure.unexpected }, try f.poll());

    var again: u64 = 0;
    try expectEqual(Status.ok, loop.lz_watch_exit(f.handle, pid, &again));
    child.stdin.?.close(io);
    child.stdin = null;
    var ptr: [*]const u64 = undefined;
    var len: usize = 0;
    try expectEqual(Status.ok, loop.lz_wait(f.handle, 1, &ptr, &len));
    try expectEqual(@as(usize, 3), len);
    try std.testing.expectEqualSlices(u64, &.{ again, Kind.exited }, ptr[0..2]);
    child.id = null; // the watch reaped it
    try expectEqual(@as(u64, 5), ptr[2]);
    try f.deinit();
}

// The check of the zio fork's event list (docs/forks.md): on the pin before it,
// the wait below is `unexpected`, and so is every later one.
test "more refused watches than zio's event list holds all fail" {
    var f = try Fixture.init();
    // One more than the `queue_size` of lz_create. No process has these pids, so
    // the kernel refuses each registration in the same call.
    const first_pid = 0x7fff_0000;
    var tokens: [1025]u64 = undefined;
    for (&tokens, 0..) |*token, i| {
        try expectEqual(Status.ok, loop.lz_watch_exit(f.handle, @intCast(first_pid + i), token));
    }
    const events = try f.poll();
    try expectEqual(3 * tokens.len, events.len);
    var seen: [tokens.len]bool = @splat(false);
    var at: usize = 0;
    while (at < events.len) : (at += 3) {
        const i = std.mem.findScalar(u64, &tokens, events[at]) orelse return error.UnknownToken;
        try std.testing.expect(!seen[i]);
        seen[i] = true;
        try std.testing.expectEqualSlices(u64, &.{ Kind.failed, loop.Failure.process_not_found }, events[at + 1 .. at + 3]);
    }
    // The loop still works.
    const token = try f.arm();
    try expectEqual(@as(isize, 1), c.write(f.pipe[1], "x", 1));
    try std.testing.expectEqualSlices(u64, &.{ token, Kind.ready, 0 }, try f.poll());
    try f.deinit();
}
