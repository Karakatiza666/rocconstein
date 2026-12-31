//! The TLS server against the client of the standard library, and against bytes that are none.

const std = @import("std");
const Io = std.Io;
const tls = @import("tls.zig");
const cert = @import("cert.zig");
const testing = std.testing;

fn identity(buf: *[cert.max_len]u8) !tls.Identity {
    const key = try tls.Ecdsa.KeyPair.generateDeterministic(@splat(5));
    return .{ .cert = try cert.make(buf, key, &.{}, @intCast(@divFloor(Io.Timestamp.now(testing.io, .real).nanoseconds, std.time.ns_per_s))), .key = key };
}

/// Sends back all that comes.
fn echo(io: Io, server: *Io.net.Server, id: tls.Identity) !void {
    const s = try server.accept(io);
    defer s.close(io);
    var in_buf: [tls.Conn.in_len]u8 = undefined;
    var out_buf: [tls.Conn.out_len]u8 = undefined;
    var in = s.reader(io, &in_buf);
    var out = s.writer(io, &out_buf);
    var text: tls.Conn.Text = undefined;
    var read_buf: [100]u8 = undefined;
    var write_buf: [300]u8 = undefined;
    var c: tls.Conn = undefined;
    try c.accept(io, id, &in.interface, &out.interface, &text, &read_buf, &write_buf);
    while (true) {
        _ = c.reader.stream(&c.writer, .unlimited) catch |e| switch (e) {
            error.EndOfStream => break,
            else => return e,
        };
        try c.writer.flush();
    }
    c.finish();
}

test "a client reads back what it sent" {
    const io = testing.io;
    var cert_buf: [cert.max_len]u8 = undefined;
    const id = try identity(&cert_buf);
    var server = try (try Io.net.IpAddress.parse("127.0.0.1", 0)).listen(io, .{});
    defer server.deinit(io);
    var task = try io.concurrent(echo, .{ io, &server, id });
    const s = try server.socket.address.connect(io, .{ .mode = .stream });
    defer s.close(io);
    var bufs: [4][std.crypto.tls.Client.min_buffer_len]u8 = undefined;
    var in = s.reader(io, &bufs[0]);
    var out = s.writer(io, &bufs[1]);
    var entropy: [std.crypto.tls.Client.Options.entropy_len]u8 = undefined;
    io.random(&entropy);
    var client: std.crypto.tls.Client = try .init(&in.interface, &out.interface, .{
        .host = .no_verification,
        .ca = .self_signed,
        .read_buffer = &bufs[2],
        .write_buffer = &bufs[3],
        .entropy = &entropy,
        .realtime_now = .now(io, .real),
    });
    const long = try testing.allocator.alloc(u8, 100_000);
    defer testing.allocator.free(long);
    for (long, 0..) |*b, i| b.* = @truncate(i *% 31);
    const back = try testing.allocator.alloc(u8, long.len);
    defer testing.allocator.free(back);
    for ([_]usize{ 1, 17, 5000, 16384, 100_000 }) |n| {
        try client.writer.writeAll(long[0..n]);
        try client.writer.flush();
        try out.interface.flush();
        try client.reader.readSliceAll(back[0..n]);
        try testing.expectEqualSlices(u8, long[0..n], back[0..n]);
    }
    try client.end();
    try out.interface.flush();
    try task.await(io);
}

test "bytes that are no TLS end the line" {
    var cert_buf: [cert.max_len]u8 = undefined;
    const id = try identity(&cert_buf);
    var prng: std.Random.DefaultPrng = .init(3);
    const rnd = prng.random();
    // A hello of the right shape, whose bytes then change.
    var hello: [200]u8 = @splat(0);
    hello[0..11].* = .{ 22, 3, 1, 0, 0, 1, 0, 0, 0, 3, 3 };
    var w: Io.Writer = .fixed(hello[11 + 32 ..]);
    try w.writeAll(&.{ 0, 0, 2, 0x13, 1, 1, 0, 0, 57, 0, 43, 0, 3, 2, 3, 4, 0, 13, 0, 4, 0, 2, 4, 3, 0, 51, 0, 38, 0, 36, 0, 29, 0, 32 });
    try w.splatByteAll(9, 32);
    const len = 11 + 32 + w.end;
    hello[4] = @intCast(len - 5);
    hello[8] = @intCast(len - 9);
    var finished: usize = 0;
    for (0..2000) |round| {
        var bytes = hello;
        var n = len;
        if (round > 0) {
            for (0..rnd.intRangeAtMost(usize, 1, 6)) |_| bytes[rnd.uintLessThan(usize, len)] = rnd.int(u8);
            if (round % 3 == 0) n = rnd.uintAtMost(usize, len);
        }
        var in_buf: [tls.Conn.in_len]u8 = undefined;
        @memcpy(in_buf[0..n], bytes[0..n]);
        var in: Io.Reader = .fixed(&in_buf);
        in.end = n;
        var out_buf: [tls.Conn.out_len]u8 = undefined;
        var out: Io.Writer.Discarding = .init(&out_buf);
        var text: tls.Conn.Text = undefined;
        var c: tls.Conn = undefined;
        // No client answers, so no handshake ends well. The first one gets as far as the answer.
        const r = c.accept(testing.io, id, &in, &out.writer, &text, &.{}, &.{});
        try testing.expect(std.meta.isError(r));
        if (r) |_| {} else |e| finished += @intFromBool(e == error.EndOfStream and out.fullCount() > 500);
        if (round == 0) try testing.expectEqual(1, finished);
    }
}
