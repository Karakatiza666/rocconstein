//! The relay: a small program that connects the players of a match (packages/net). One player or a
//! server starts it. It has rooms (rooms.zig) over WebSocket at `/relay`, and it can serve the files of
//! the game too, so that the others only open an address in a browser.
//!
//! One port takes all: `ws://` and `http://` as they are, and `wss://` and `https://` with a certificate
//! that the relay makes itself (tls.zig, cert.zig). Over the network a page without TLS has no WebGPU,
//! so a page that comes over `http` from another machine goes on to `https`.
//!
//! It keeps nothing on disk but the key of `--key`, and it prints no address of a player.

const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;
const Allocator = std.mem.Allocator;
const rooms = @import("rooms.zig");
const tls = @import("tls.zig");
const cert = @import("cert.zig");
const http = @import("http.zig");

const usage =
    \\usage: relay [options]
    \\
    \\  --lan            also for other machines of the network. Without it, for this machine only
    \\  --port N         the port (8787)
    \\  --site DIR       serve the files of this folder, the build of a game for the web
    \\  --address IP     an address of this machine that players type, for the certificate
    \\  --key FILE       keep the key here, so that browsers ask only once. It is made when it is missing
    \\  --origin URL     a page of another address may use the relay, such as https://play.example.org
    \\  --rooms N        the most rooms (64)
    \\
;

/// What one connection may do.
const request_ms = 10_000;
const idle_ms = 60_000;
/// The most messages and bytes that a seat says: at first, and in each second.
const burst_messages = 120;
const burst_bytes = 64 << 10;
const messages_per_s = 40;
const bytes_per_s = 16 << 10;

const Options = struct {
    lan: bool = false,
    port: u16 = 8787,
    site: ?[]const u8 = null,
    addresses: std.ArrayList(Io.net.IpAddress) = .empty,
    key: ?[]const u8 = null,
    origins: std.ArrayList([]const u8) = .empty,
    rooms: u16 = 64,
};

pub fn main(init: std.process.Init) !u8 {
    const a = init.arena.allocator();
    const io = init.io;
    var out_buf: [2048]u8 = undefined;
    var out = Io.File.stdout().writerStreaming(io, &out_buf);
    const w = &out.interface;
    var o: Options = .{};
    const args = try init.minimal.args.toSlice(a);
    readOptions(a, args[1..], &o) catch |e| {
        try w.print("{s}{s}", .{ if (e == error.Help) "" else "relay: this option or its value is not known\n", usage });
        try w.flush();
        return if (e == error.Help) 0 else 2;
    };
    if (o.lan) if (ownAddress(io)) |ip| {
        const known = for (o.addresses.items) |given| {
            if (withPort(given, 0).eql(&withPort(ip, 0))) break true;
        } else false;
        if (!known) try o.addresses.append(a, ip);
    };

    const relay = try Relay.start(init.gpa, io, &o);
    defer relay.stop();
    const port = relay.listener.socket.address.getPort();
    if (o.site) |_| {
        try w.print("play here:        http://localhost:{d}/\n", .{port});
        if (o.lan) for (o.addresses.items) |ip| {
            try w.print("the others open:  https://{f}/\n", .{withPort(ip, port)});
            try w.writeAll("                  their browser asks once, because the relay made its certificate itself.\n                  \"Advanced\", then \"Proceed\" or \"Accept the risk\"\n");
        };
    }
    try w.print("apps on this machine:  ws://localhost:{d}/relay\n", .{port});
    if (o.lan) for (o.addresses.items) |ip| try w.print("apps in the network:   ws://{f}/relay\n", .{withPort(ip, port)});
    try w.flush();
    try relay.group.await(io);
    return 0;
}

fn withPort(ip: Io.net.IpAddress, port: u16) Io.net.IpAddress {
    var x = ip;
    x.setPort(port);
    return x;
}

fn readOptions(a: Allocator, args: []const [:0]const u8, o: *Options) !void {
    var i: usize = 0;
    while (i < args.len) : (i += 1) {
        const arg = args[i];
        if (eql(arg, "--help") or eql(arg, "-h")) return error.Help;
        if (eql(arg, "--lan")) {
            o.lan = true;
            continue;
        }
        i += 1;
        if (i == args.len) return error.BadOption;
        const value = args[i];
        if (eql(arg, "--port")) {
            o.port = std.fmt.parseInt(u16, value, 10) catch return error.BadOption;
        } else if (eql(arg, "--rooms")) {
            o.rooms = std.fmt.parseInt(u16, value, 10) catch return error.BadOption;
            if (o.rooms == 0 or o.rooms > 1000) return error.BadOption;
        } else if (eql(arg, "--site")) {
            o.site = value;
        } else if (eql(arg, "--key")) {
            o.key = value;
        } else if (eql(arg, "--origin")) {
            try o.origins.append(a, std.mem.trimEnd(u8, value, "/"));
        } else if (eql(arg, "--address")) {
            if (o.addresses.items.len == 8) return error.BadOption;
            try o.addresses.append(a, Io.net.IpAddress.parse(value, 0) catch return error.BadOption);
        } else return error.BadOption;
    }
}

/// Without this, the system holds a small message back until the other end has acknowledged the one
/// before, which can take 40 ms and more. On Windows the library has no call for it.
fn sendAtOnce(stream: Io.net.Stream) void {
    if (builtin.os.tag == .windows) return;
    std.posix.setsockopt(stream.socket.handle, std.posix.IPPROTO.TCP, std.posix.TCP.NODELAY, std.mem.asBytes(&@as(c_int, 1))) catch {};
}

/// The address of this machine on the way to the internet. A datagram socket with a far end sends
/// nothing: the system only chooses the way.
fn ownAddress(io: Io) ?Io.net.IpAddress {
    if (builtin.os.tag == .windows) return null;
    const far = Io.net.IpAddress.parse("192.0.2.1", 9) catch unreachable;
    const s = far.connect(io, .{ .mode = .dgram, .protocol = .udp }) catch return null;
    defer s.close(io);
    var addr: std.posix.sockaddr.in = undefined;
    var len: std.posix.socklen_t = @sizeOf(std.posix.sockaddr.in);
    if (std.posix.errno(std.posix.system.getsockname(s.socket.handle, @ptrCast(&addr), &len)) != .SUCCESS or addr.family != std.posix.AF.INET) return null;
    return .{ .ip4 = .{ .bytes = @bitCast(addr.addr), .port = 0 } };
}

fn eql(a: []const u8, b: []const u8) bool {
    return std.mem.eql(u8, a, b);
}

pub const Relay = struct {
    gpa: Allocator,
    io: Io,
    o: *const Options,
    listener: Io.net.Server,
    key: tls.Ecdsa.KeyPair,
    group: Io.Group = .init,
    /// Guards `table` and `peers`.
    mutex: Io.Mutex = .init,
    table: rooms.Rooms,
    peers: []Peer,
    random: std.Random.IoSource,

    /// A connection of any kind, for the deadline, and the wake of its writer.
    const Peer = struct {
        stream: ?Io.net.Stream = null,
        /// When the connection ends, or 0 while the rooms watch it.
        deadline: u64 = 0,
        conn: ?rooms.Conn = null,
        wake: Io.Condition = .init,
    };

    pub fn start(gpa: Allocator, io: Io, o: *const Options) !*Relay {
        const r = try gpa.create(Relay);
        errdefer gpa.destroy(r);
        const address: Io.net.IpAddress = if (o.lan) .{ .ip4 = .unspecified(o.port) } else .{ .ip4 = .loopback(o.port) };
        const peers = try gpa.alloc(Peer, 256);
        errdefer gpa.free(peers);
        @memset(peers, .{});
        r.* = .{
            .gpa = gpa,
            .io = io,
            .o = o,
            .key = try readKey(io, o.key),
            .listener = try listen(io, address),
            .table = undefined,
            .peers = peers,
            .random = .{ .io = io },
        };
        errdefer r.listener.deinit(io);
        r.table = try .init(gpa, .{ .rooms = o.rooms }, r.random.interface());
        errdefer r.table.deinit();
        try r.group.concurrent(io, accept, .{r});
        try r.group.concurrent(io, watch, .{r});
        return r;
    }

    pub fn stop(r: *Relay) void {
        r.group.cancel(r.io);
        r.listener.deinit(r.io);
        r.table.deinit();
        r.gpa.free(r.peers);
        r.gpa.destroy(r);
    }

    fn now(r: *const Relay) u64 {
        // Above 0, which means no deadline.
        return @intCast(@divFloor(Io.Timestamp.now(r.io, .awake).nanoseconds, std.time.ns_per_ms) + 1);
    }

    fn accept(r: *Relay) Io.Cancelable!void {
        const io = r.io;
        while (true) {
            const stream = r.listener.accept(io) catch |e| switch (e) {
                error.Canceled => return error.Canceled,
                else => {
                    try io.sleep(.fromMilliseconds(10), .awake);
                    continue;
                },
            };
            sendAtOnce(stream);
            const peer = blk: {
                r.mutex.lockUncancelable(io);
                defer r.mutex.unlock(io);
                for (r.peers) |*p| if (p.stream == null) {
                    p.* = .{ .stream = stream, .deadline = r.now() + request_ms };
                    break :blk p;
                };
                break :blk null;
            } orelse {
                stream.close(io);
                continue;
            };
            r.group.concurrent(io, serve, .{ r, peer, stream }) catch r.end(peer, stream);
        }
    }

    fn end(r: *Relay, peer: *Peer, stream: Io.net.Stream) void {
        r.mutex.lockUncancelable(r.io);
        defer r.mutex.unlock(r.io);
        // Under the lock, so that `watch` never ends a socket that is another one by now.
        stream.close(r.io);
        peer.stream = null;
    }

    /// Each half second: the rooms, and the connections that take too long.
    fn watch(r: *Relay) Io.Cancelable!void {
        while (true) {
            try r.io.sleep(.fromMilliseconds(500), .awake);
            r.mutex.lockUncancelable(r.io);
            defer r.mutex.unlock(r.io);
            const t = r.now();
            r.table.tick(t);
            for (r.peers) |*p| {
                if (p.stream) |s| if (p.deadline != 0 and t > p.deadline) s.shutdown(r.io, .both) catch {};
                if (p.conn != null) p.wake.signal(r.io);
            }
        }
    }

    fn deadline(r: *Relay, peer: *Peer, ms: u64) void {
        r.mutex.lockUncancelable(r.io);
        defer r.mutex.unlock(r.io);
        peer.deadline = if (ms == 0) 0 else r.now() + ms;
    }

    fn serve(r: *Relay, peer: *Peer, stream: Io.net.Stream) Io.Cancelable!void {
        const io = r.io;
        defer r.end(peer, stream);
        const buffers = r.gpa.create(Buffers) catch return;
        defer r.gpa.destroy(buffers);
        var in = stream.reader(io, &buffers.in);
        var out = stream.writer(io, &buffers.out);
        const first = in.interface.peekByte() catch return;
        // The first byte of a TLS line is that of a handshake, and no request starts with it.
        if (first != 22) {
            var x: Exchange = .{ .r = r, .peer = peer, .stream = stream, .in = &in.interface, .out = &out.interface, .secure = null };
            return x.requests();
        }
        var cert_buf: [cert.max_len]u8 = undefined;
        const seconds: u64 = @intCast(@divFloor(Io.Timestamp.now(io, .real).nanoseconds, std.time.ns_per_s));
        const der = cert.make(&cert_buf, r.key, r.o.addresses.items, seconds) catch return;
        var secure: tls.Conn = undefined;
        secure.accept(io, .{ .cert = der, .key = r.key }, &in.interface, &out.interface, &buffers.text, &buffers.plain_in, &buffers.plain_out) catch return;
        var x: Exchange = .{ .r = r, .peer = peer, .stream = stream, .in = &secure.reader, .out = &secure.writer, .secure = &secure };
        try x.requests();
        secure.finish();
    }
};

const Buffers = struct {
    in: [tls.Conn.in_len]u8,
    out: [tls.Conn.out_len]u8,
    text: tls.Conn.Text,
    plain_in: [rooms.max_message + 64]u8,
    plain_out: [tls.Conn.in_len - 512]u8,
};

fn listen(io: Io, address: Io.net.IpAddress) !Io.net.Server {
    // As boink's dev server: on Windows `reuse_address` lets two programs share a port. Elsewhere a
    // restart needs it, and the question before finds a second relay.
    if (builtin.os.tag == .windows) return address.listen(io, .{});
    const port = address.getPort();
    const here: Io.net.IpAddress = .{ .ip4 = .loopback(port) };
    if (port != 0) if (here.connect(io, .{ .mode = .stream })) |other| {
        other.close(io);
        return error.AddressInUse;
    } else |_| {};
    return address.listen(io, .{ .reuse_address = true });
}

/// The key of the file, or a new one, which goes into the file for the next start.
fn readKey(io: Io, path: ?[]const u8) !tls.Ecdsa.KeyPair {
    const file = path orelse return .generate(io);
    var bytes: [32]u8 = undefined;
    if (Io.Dir.cwd().readFile(io, file, &bytes)) |got| {
        if (got.len != 32) return error.BadKeyFile;
        return .fromSecretKey(try .fromBytes(bytes));
    } else |e| if (e != error.FileNotFound) return e;
    const pair: tls.Ecdsa.KeyPair = .generate(io);
    const f = try Io.Dir.cwd().createFile(io, file, .{ .exclusive = true, .permissions = if (builtin.os.tag == .windows) .default_file else .fromMode(0o600) });
    defer f.close(io);
    try f.writeStreamingAll(io, &pair.secret_key.toBytes());
    return pair;
}

/// The requests of one connection, plain or over TLS.
const Exchange = struct {
    r: *Relay,
    peer: *Relay.Peer,
    stream: Io.net.Stream,
    in: *Io.Reader,
    out: *Io.Writer,
    secure: ?*tls.Conn,

    fn requests(x: *Exchange) Io.Cancelable!void {
        var head: [http.max_head]u8 = undefined;
        while (true) {
            const req = http.receive(x.in, &head) catch |e| {
                if (e == error.BadRequest) _ = x.plain("400 Bad Request", "bad request") catch {};
                return;
            };
            // A file can take long on a slow line.
            x.r.deadline(x.peer, 10 * idle_ms);
            const more = x.answer(req) catch return;
            if (!more) return;
            x.r.deadline(x.peer, idle_ms);
        }
    }

    /// False when the connection is over.
    fn answer(x: *Exchange, req: http.Request) !bool {
        const host = req.one("host") orelse return x.plain("400 Bad Request", "one host");
        const path = req.path();
        // Without --lan only this machine reaches the port, but a page can send its browser here with a
        // name of its own that leads to this machine.
        if (!x.r.o.lan and !isLocal(host)) return x.plain("403 Forbidden", "this relay is for this machine");
        if (eql(path, "/relay")) return x.seat(req, host);
        const site = x.r.o.site orelse return x.plain("404 Not Found", "a relay for games, at /relay");
        if (x.secure == null and !isLocal(host)) {
            for (host) |c| if (!std.ascii.isAlphanumeric(c) and std.mem.indexOfScalar(u8, "-.:[]", c) == null) return x.plain("400 Bad Request", "host");
            var buf: [http.max_head + 100]u8 = undefined;
            try http.answer(x.out, "307 Temporary Redirect", 0, req.keep_alive, try std.fmt.bufPrint(&buf, "location: https://{s}{s}\r\ncache-control: no-store\r\n", .{ host, path }));
            try x.out.flush();
            return req.keep_alive;
        }
        return x.file(req, site, path);
    }

    fn plain(x: *Exchange, status: []const u8, text: []const u8) !bool {
        try http.answer(x.out, status, text.len, false, "content-type: text/plain\r\n");
        try x.out.writeAll(text);
        try x.out.flush();
        return false;
    }

    fn file(x: *Exchange, req: http.Request, site: []const u8, url: []const u8) !bool {
        const io = x.r.io;
        const missing = "404 Not Found";
        var name_buf: [1024]u8 = undefined;
        const name = filePath(&name_buf, url) orelse return x.plain(missing, "not found");
        var dir = Io.Dir.cwd().openDir(io, site, .{}) catch return x.plain(missing, "no site");
        defer dir.close(io);
        // A path without an ending is a place in the page.
        const real = if (std.fs.path.extension(name).len == 0) "index.html" else name;
        const f = openFile(dir, io, real) orelse return x.plain(missing, "not found");
        defer f.close(io);
        const size = (try f.stat(io)).size;
        var buf: [200]u8 = undefined;
        try http.answer(x.out, "200 OK", size, req.keep_alive, try std.fmt.bufPrint(&buf, "content-type: {s}\r\ncache-control: no-cache\r\nx-content-type-options: nosniff\r\n", .{mimeType(real)}));
        if (!req.is_head) {
            var chunk: [16 << 10]u8 = undefined;
            var at: u64 = 0;
            while (at < size) {
                const n = try f.readPositionalAll(io, chunk[0..@min(chunk.len, size - at)], at);
                if (n == 0) return error.FileChanged;
                try x.out.writeAll(chunk[0..n]);
                at += n;
            }
        }
        try x.out.flush();
        return req.keep_alive;
    }

    // ------------------------------------------------ a seat

    fn seat(x: *Exchange, req: http.Request, host: []const u8) !bool {
        const key = req.webSocketKey() orelse return x.plain("426 Upgrade Required", "WebSocket only");
        if (req.one("origin")) |origin| {
            if (!x.isFriend(origin, host)) return x.plain("403 Forbidden", "origin");
        } else if (std.ascii.findIgnoreCase(req.headers, "origin:") != null) return x.plain("403 Forbidden", "origin");
        const r = x.r;
        const io = r.io;
        const conn = blk: {
            r.mutex.lockUncancelable(io);
            defer r.mutex.unlock(io);
            const c = r.table.connect(r.now());
            if (c != null) {
                x.peer.conn = c;
                x.peer.deadline = 0;
            }
            break :blk c;
        } orelse return x.plain("503 Service Unavailable", "full");
        {
            defer {
                r.mutex.lockUncancelable(io);
                r.table.closed(conn, r.now());
                x.peer.conn = null;
                // From here on the time is short, whatever the other end does.
                x.peer.deadline = r.now() + 2000;
                r.mutex.unlock(io);
            }
            try http.upgrade(x.out, key);
            try x.out.flush();
            var writing = try io.concurrent(tell, .{ x, conn });
            defer _ = writing.cancel(io) catch {};
            x.listenTo(conn) catch {};
            r.mutex.lockUncancelable(io);
            const is_closing = r.table.isClosing(conn);
            r.mutex.unlock(io);
            // The last words, such as why the relay refuses.
            if (is_closing) _ = writing.await(io) catch {};
        }
        return false;
    }

    /// Read the messages of the seat until its line ends.
    fn listenTo(x: *Exchange, conn: rooms.Conn) !void {
        const r = x.r;
        const io = r.io;
        var purse: Purse = .{ .at = r.now() };
        var whole: [rooms.max_message + 1]u8 = undefined;
        var speaks_for: u8 = 1;
        while (true) {
            const message = try readMessage(x.in, &whole);
            if (message.len > 0 or whole.len == 0) {
                // A seat that says too much waits. Its bytes stay in the network, so it notices.
                const wait_ms = purse.pay(r.now(), message.len, speaks_for);
                if (wait_ms > 0) try io.sleep(.fromMilliseconds(@intCast(wait_ms)), .awake);
            }
            r.mutex.lockUncancelable(io);
            defer r.mutex.unlock(io);
            r.table.message(conn, message, r.now());
            speaks_for = r.table.speaksFor(conn);
            for (r.peers) |*p| if (p.conn != null) p.wake.signal(io);
            if (r.table.isClosing(conn)) return;
        }
    }

    /// Write what the rooms have for the seat, until the line has to end.
    fn tell(x: *Exchange, conn: rooms.Conn) !void {
        const r = x.r;
        const io = r.io;
        var list: std.ArrayList(u8) = .empty;
        defer list.deinit(r.gpa);
        while (true) {
            const is_closing = blk: {
                try r.mutex.lock(io);
                defer r.mutex.unlock(io);
                while (true) {
                    r.table.take(conn, &list);
                    if (list.items.len > 0 or r.table.isClosing(conn)) break;
                    try x.peer.wake.wait(io, &r.mutex);
                }
                break :blk r.table.isClosing(conn);
            };
            var at: usize = 0;
            while (at < list.items.len) {
                const len = std.mem.readInt(u32, list.items[at..][0..4], .little);
                try writeFrame(x.out, 2, list.items[at + 4 ..][0..len]);
                at += 4 + len;
            }
            list.clearRetainingCapacity();
            if (is_closing) try writeFrame(x.out, 8, &.{ 0x03, 0xE8 });
            try x.out.flush();
            if (is_closing) {
                // The reader waits for a message that does not come.
                x.stream.shutdown(io, .recv) catch {};
                return;
            }
        }
    }

    /// Whether a page of this origin may open a line: one of this relay, of this machine while the relay
    /// is for this machine, or one of `--origin`. A program that is no page sends no origin.
    fn isFriend(x: *Exchange, origin: []const u8, host: []const u8) bool {
        for (x.r.o.origins.items) |o| if (std.ascii.eqlIgnoreCase(o, origin)) return true;
        const at = std.mem.indexOf(u8, origin, "://") orelse return false;
        const name = origin[at + 3 ..];
        return std.ascii.eqlIgnoreCase(name, host) or (isLocal(host) and isLocal(name));
    }
};

/// What a seat may say: it fills up with time.
const Purse = struct {
    at: u64,
    messages: f64 = burst_messages,
    bytes: f64 = burst_bytes,

    /// How long the seat has to wait, in ms. The owner of a room has the bytes of a seat for each of the
    /// `speaks_for` seats that it sends to. Its words for all of them are one message.
    fn pay(p: *Purse, now: u64, len: usize, speaks_for: u8) u64 {
        const more: f64 = @floatFromInt(speaks_for);
        const s = @as(f64, @floatFromInt(now -| p.at)) / 1000;
        p.at = @max(now, p.at);
        p.messages = @min(burst_messages, p.messages + s * messages_per_s) - 1;
        p.bytes = @min(burst_bytes, p.bytes + s * bytes_per_s * more) - @as(f64, @floatFromInt(len));
        return @trunc(1000 * @max(0, -p.messages / messages_per_s, -p.bytes / (bytes_per_s * more)));
    }
};

/// The next message of a client (RFC 6455), from one or more frames. A ping or a pong gives an empty
/// message, which counts as a sign of life. The client's own pings get no answer: browsers send none.
fn readMessage(in: *Io.Reader, whole: *[rooms.max_message + 1]u8) ![]const u8 {
    var len: usize = 0;
    var has_begun = false;
    while (true) {
        const head = (try in.takeArray(2)).*;
        const op = head[0] & 0x0F;
        if (head[0] & 0x70 != 0 or head[1] & 0x80 == 0) return error.BadFrame;
        const size: u64 = switch (head[1] & 0x7F) {
            126 => try in.takeInt(u16, .big),
            127 => try in.takeInt(u64, .big),
            else => |n| n,
        };
        const mask = (try in.takeArray(4)).*;
        if (op >= 8) {
            if (size > 125 or head[0] & 0x80 == 0) return error.BadFrame;
            try in.discardAll(@intCast(size));
            if (op == 8) return error.EndOfStream;
            if (op > 10) return error.BadFrame;
            if (has_begun) continue;
            return alive;
        }
        // Text is no message here. Its bytes would be none of the contract.
        if (op != @as(u8, if (has_begun) 0 else 2)) return error.BadFrame;
        has_begun = true;
        if (size > whole.len - len) return error.TooLong;
        const part = whole[len..][0..@intCast(size)];
        try in.readSliceAll(part);
        for (part, 0..) |*b, i| b.* ^= mask[i % 4];
        len += part.len;
        if (head[0] & 0x80 != 0) return whole[0..len];
    }
}

/// "Still here" of the contract.
const alive: []const u8 = &.{3};

fn writeFrame(out: *Io.Writer, op: u8, bytes: []const u8) !void {
    try out.writeByte(0x80 | op);
    if (bytes.len < 126) {
        try out.writeByte(@intCast(bytes.len));
    } else if (bytes.len < 1 << 16) {
        try out.writeByte(126);
        try out.writeInt(u16, @intCast(bytes.len), .big);
    } else {
        try out.writeByte(127);
        try out.writeInt(u64, bytes.len, .big);
    }
    try out.writeAll(bytes);
}

fn openFile(dir: Io.Dir, io: Io, name: []const u8) ?Io.File {
    const f = dir.openFile(io, name, .{}) catch return null;
    const is_file = if (f.stat(io)) |s| s.kind == .file else |_| false;
    if (is_file) return f;
    f.close(io);
    return null;
}

/// The file of a URL path below the site, or null for one that no site has: nothing hidden, nothing
/// above, no name that Windows reads in another way.
fn filePath(buf: []u8, url: []const u8) ?[]const u8 {
    if (url.len == 0 or url[0] != '/') return null;
    if (eql(url, "/")) return "index.html";
    var w: Io.Writer = .fixed(buf);
    var i: usize = 1;
    while (i < url.len) : (i += 1) {
        var c = url[i];
        if (c == '%') {
            if (i + 2 >= url.len) return null;
            c = std.fmt.parseInt(u8, url[i + 1 ..][0..2], 16) catch return null;
            i += 2;
        }
        w.writeByte(c) catch return null;
    }
    const path = w.buffered();
    if (std.mem.indexOfAny(u8, path, "\\:\x00") != null) return null;
    var parts = std.mem.splitScalar(u8, path, '/');
    while (parts.next()) |p| {
        if (p.len == 0 or p[0] == '.' or p[p.len - 1] == '.' or p[p.len - 1] == ' ') return null;
        const stem = p[0 .. std.mem.indexOfScalar(u8, p, '.') orelse p.len];
        for ([_][]const u8{ "CON", "PRN", "AUX", "NUL" }) |d| if (std.ascii.eqlIgnoreCase(stem, d)) return null;
        if (stem.len == 4 and (std.ascii.startsWithIgnoreCase(stem, "COM") or std.ascii.startsWithIgnoreCase(stem, "LPT"))) return null;
    }
    return path;
}

/// Whether a host, with or without a port, is a name of this machine.
fn isLocal(host: []const u8) bool {
    const from: usize = if (host.len > 0 and host[0] == '[') (std.mem.indexOfScalar(u8, host, ']') orelse return false) + 1 else std.mem.indexOfScalar(u8, host, ':') orelse host.len;
    if (from < host.len) {
        if (host[from] != ':') return false;
        _ = std.fmt.parseInt(u16, host[from + 1 ..], 10) catch return false;
    }
    for ([_][]const u8{ "localhost", "127.0.0.1", "[::1]" }) |name| if (std.ascii.eqlIgnoreCase(host[0..from], name)) return true;
    return false;
}

const mime_types = [_][2][]const u8{
    .{ ".html", "text/html; charset=utf-8" },
    .{ ".js", "text/javascript" },
    .{ ".mjs", "text/javascript" },
    .{ ".css", "text/css" },
    .{ ".wasm", "application/wasm" },
    .{ ".json", "application/json" },
    .{ ".svg", "image/svg+xml" },
    .{ ".png", "image/png" },
    .{ ".jpg", "image/jpeg" },
    .{ ".webp", "image/webp" },
    .{ ".ico", "image/x-icon" },
    .{ ".woff2", "font/woff2" },
    .{ ".ogg", "audio/ogg" },
    .{ ".opus", "audio/ogg" },
    .{ ".mp3", "audio/mpeg" },
    .{ ".wav", "audio/wav" },
};

fn mimeType(name: []const u8) []const u8 {
    for (mime_types) |m| if (std.ascii.eqlIgnoreCase(std.fs.path.extension(name), m[0])) return m[1];
    return "application/octet-stream";
}

// ------------------------------------------------------------ tests

const testing = std.testing;

test {
    _ = rooms;
    _ = tls;
    _ = cert;
    _ = http;
}

test "only files of the site" {
    var buf: [100]u8 = undefined;
    for ([_][]const u8{ "/../x", "/a/../x", "/.env", "/a//b", "/%2e%2e/x", "/a%5cb", "/c:/x", "/nul", "/COM1.txt", "/a.", "/%00", "/%4", "x", "", "/a/" }) |bad| try testing.expect(filePath(&buf, bad) == null);
    try testing.expectEqualStrings("index.html", filePath(&buf, "/").?);
    try testing.expectEqualStrings("a b/app.wasm", filePath(&buf, "/a%20b/app.wasm").?);
}

test "names of this machine" {
    for ([_][]const u8{ "localhost", "LOCALHOST:8787", "127.0.0.1:1", "[::1]:80", "[::1]" }) |h| try testing.expect(isLocal(h));
    for ([_][]const u8{ "", "localhost.example.org", "localhost:x", "127.0.0.1.example.org", "[::1", "[::1]x", "192.168.1.5:8787" }) |h| try testing.expect(!isLocal(h));
}

test "a seat that says too much waits" {
    var p: Purse = .{ .at = 1000 };
    for (0..burst_messages) |_| try testing.expectEqual(0, p.pay(1000, 10, 1));
    try testing.expectEqual(25, p.pay(1000, 10, 1));
    try testing.expectEqual(0, p.pay(2000, 10, 1));
    var q: Purse = .{ .at = 0 };
    for (0..4) |_| try testing.expectEqual(0, q.pay(0, 16 << 10, 1));
    try testing.expectEqual(1000, q.pay(0, 16 << 10, 1));
    // The owner of a room of 4 has four times the bytes in each second.
    var o: Purse = .{ .at = 0, .bytes = 0 };
    try testing.expectEqual(0, o.pay(1000, 64 << 10, 4));
    try testing.expectEqual(250, o.pay(1000, 16 << 10, 4));
    // The speed of a match: 10 messages a second of 200 bytes never wait.
    var m: Purse = .{ .at = 0 };
    for (0..1000) |i| try testing.expectEqual(0, m.pay(i * 100, 200, 1));
}

test "messages in one frame and in parts, and frames that end the line" {
    var whole: [rooms.max_message + 1]u8 = undefined;
    const read = struct {
        fn f(bytes: []const u8, w: *[rooms.max_message + 1]u8) ![]const u8 {
            var in: Io.Reader = .fixed(bytes);
            return readMessage(&in, w);
        }
    }.f;
    try testing.expectEqualStrings("hi", try read(&.{ 0x82, 0x82, 1, 2, 3, 4, 'h' ^ 1, 'i' ^ 2 }, &whole));
    try testing.expectEqualStrings("hi", try read(&.{ 0x02, 0x81, 0, 0, 0, 0, 'h', 0x89, 0x80, 0, 0, 0, 0, 0x80, 0x81, 0, 0, 0, 0, 'i' }, &whole));
    try testing.expectEqualStrings(alive, try read(&.{ 0x8A, 0x80, 0, 0, 0, 0 }, &whole));
    try testing.expectError(error.EndOfStream, read(&.{ 0x88, 0x80, 0, 0, 0, 0 }, &whole));
    for ([_][]const u8{
        &.{ 0x82, 0x02, 'h', 'i' }, // no mask
        &.{ 0x81, 0x80, 0, 0, 0, 0 }, // text
        &.{ 0xC2, 0x80, 0, 0, 0, 0 }, // an extension
        &.{ 0x80, 0x80, 0, 0, 0, 0 }, // the rest of nothing
        &.{ 0x02, 0x80, 0, 0, 0, 0, 0x82, 0x80, 0, 0, 0, 0 }, // a new message inside of one
        &.{ 0x09, 0x80, 0, 0, 0, 0 }, // a ping in parts
        &.{ 0x8B, 0x80, 0, 0, 0, 0 }, // no operation
    }) |bad| try testing.expectError(error.BadFrame, read(bad, &whole));
    try testing.expectError(error.TooLong, read(&.{ 0x82, 0xFE, 0x3E, 0x83, 0, 0, 0, 0 }, &whole));
    try testing.expectError(error.TooLong, read(&.{ 0x82, 0xFF, 0x80, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 }, &whole));
    var prng: std.Random.DefaultPrng = .init(9);
    for (0..20000) |_| {
        var bytes: [40]u8 = undefined;
        prng.random().bytes(&bytes);
        bytes[0] = 0x82;
        _ = read(&bytes, &whole) catch {};
    }
}
