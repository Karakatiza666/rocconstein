//! The head of an HTTP request, as much as the relay needs: `GET` and `HEAD` without a body. It is
//! strict, because the port can be open for a network: a head that is not of the right form ends the
//! line. (`std.http.Server` of Zig 0.17 stops the program for some of them.)

const std = @import("std");
const Io = std.Io;

pub const max_head = 8 << 10;

pub const Request = struct {
    is_head: bool,
    target: []const u8,
    /// The lines of the headers, each with its end.
    headers: []const u8,
    keep_alive: bool,

    /// The path without the question.
    pub fn path(r: Request) []const u8 {
        return r.target[0 .. std.mem.indexOfAny(u8, r.target, "?#") orelse r.target.len];
    }

    /// The value of a header that must be there once.
    pub fn one(r: Request, name: []const u8) ?[]const u8 {
        var found: ?[]const u8 = null;
        var it: Headers = .{ .rest = r.headers };
        while (it.next()) |h| if (std.ascii.eqlIgnoreCase(h.name, name)) {
            if (found != null) return null;
            found = h.value;
        };
        return found;
    }

    fn has(r: Request, name: []const u8) bool {
        var it: Headers = .{ .rest = r.headers };
        while (it.next()) |h| if (std.ascii.eqlIgnoreCase(h.name, name)) return true;
        return false;
    }

    /// Whether a header with a list, such as `connection`, has the word.
    fn lists(r: Request, name: []const u8, word: []const u8) bool {
        var it: Headers = .{ .rest = r.headers };
        while (it.next()) |h| if (std.ascii.eqlIgnoreCase(h.name, name)) {
            var words = std.mem.splitScalar(u8, h.value, ',');
            while (words.next()) |w| if (std.ascii.eqlIgnoreCase(std.mem.trim(u8, w, " \t"), word)) return true;
        };
        return false;
    }

    /// The key of a request for a WebSocket (RFC 6455, section 4.2.1), or null.
    pub fn webSocketKey(r: Request) ?[]const u8 {
        if (r.is_head or !r.keep_alive or !r.lists("connection", "upgrade") or !r.lists("upgrade", "websocket")) return null;
        const version = r.one("sec-websocket-version") orelse return null;
        const key = r.one("sec-websocket-key") orelse return null;
        return if (std.mem.eql(u8, version, "13") and key.len == 24) key else null;
    }
};

const Headers = struct {
    rest: []const u8,

    /// `parse` has checked the form of each line.
    fn next(it: *Headers) ?struct { name: []const u8, value: []const u8 } {
        const end = std.mem.indexOf(u8, it.rest, "\r\n") orelse return null;
        const line = it.rest[0..end];
        it.rest = it.rest[end + 2 ..];
        const colon = std.mem.indexOfScalar(u8, line, ':') orelse return null;
        return .{ .name = line[0..colon], .value = std.mem.trim(u8, line[colon + 1 ..], " \t") };
    }
};

/// Wait for a head and copy it into `buf`. `error.BadRequest` for one that the relay does not take.
pub fn receive(in: *Io.Reader, buf: *[max_head]u8) (Io.Reader.Error || error{BadRequest})!Request {
    var n: usize = 0;
    while (true) {
        if (n == buf.len) return error.BadRequest;
        buf[n] = try in.takeByte();
        n += 1;
        if (std.mem.endsWith(u8, buf[0..n], "\r\n\r\n")) return parse(buf[0 .. n - 2]) orelse error.BadRequest;
    }
}

fn parse(head: []const u8) ?Request {
    const first = std.mem.indexOf(u8, head, "\r\n") orelse return null;
    var words = std.mem.splitScalar(u8, head[0..first], ' ');
    const method = words.next() orelse return null;
    const target = words.next() orelse return null;
    const version = words.next() orelse return null;
    if (words.next() != null or target.len == 0 or target[0] != '/') return null;
    const is_head = std.mem.eql(u8, method, "HEAD");
    if (!is_head and !std.mem.eql(u8, method, "GET")) return null;
    if (!std.mem.eql(u8, version, "HTTP/1.1")) return null;
    for (target) |c| if (c <= ' ' or c == 0x7F) return null;
    const headers = head[first + 2 ..];
    var rest = headers;
    while (rest.len > 0) {
        const end = std.mem.indexOf(u8, rest, "\r\n") orelse return null;
        const line = rest[0..end];
        rest = rest[end + 2 ..];
        const colon = std.mem.indexOfScalar(u8, line, ':') orelse return null;
        if (colon == 0) return null;
        for (line[0..colon]) |c| if (!std.ascii.isAlphanumeric(c) and std.mem.indexOfScalar(u8, "!#$%&'*+-.^_`|~", c) == null) return null;
        for (line[colon + 1 ..]) |c| if ((c < ' ' and c != '\t') or c == 0x7F) return null;
    }
    var r: Request = .{ .is_head = is_head, .target = target, .headers = headers, .keep_alive = true };
    r.keep_alive = !r.lists("connection", "close");
    // A body would be read as the next request.
    if (r.has("content-length") or r.has("transfer-encoding") or r.has("expect")) return null;
    return r;
}

/// `length`: null for an answer without a body and its length, such as 101. `more`: header lines, each
/// with its end.
pub fn answer(out: *Io.Writer, status: []const u8, length: ?u64, keep_alive: bool, more: []const u8) !void {
    try out.print("HTTP/1.1 {s}\r\n", .{status});
    if (length) |n| try out.print("content-length: {d}\r\n", .{n});
    if (!keep_alive) try out.writeAll("connection: close\r\n");
    try out.writeAll(more);
    try out.writeAll("\r\n");
}

/// The answer that opens a WebSocket.
pub fn upgrade(out: *Io.Writer, key: []const u8) !void {
    var sha: std.crypto.hash.Sha1 = .init(.{});
    sha.update(key);
    sha.update("258EAFA5-E914-47DA-95CA-C5AB0DC85B11");
    var digest: [20]u8 = undefined;
    sha.final(&digest);
    var text: [28]u8 = undefined;
    try out.print("HTTP/1.1 101 Switching Protocols\r\nconnection: upgrade\r\nupgrade: websocket\r\nsec-websocket-accept: {s}\r\n\r\n", .{std.base64.standard.Encoder.encode(&text, &digest)});
}

// ------------------------------------------------------------ tests

const testing = std.testing;

fn read(bytes: []const u8, buf: *[max_head]u8) !Request {
    var in: Io.Reader = .fixed(bytes);
    return receive(&in, buf);
}

test "a request and its headers" {
    var buf: [max_head]u8 = undefined;
    const r = try read("GET /a?b HTTP/1.1\r\nHost:  x:1 \r\nA: 1\r\na: 2\r\n\r\nrest", &buf);
    try testing.expectEqualStrings("/a", r.path());
    try testing.expectEqualStrings("x:1", r.one("host").?);
    try testing.expect(r.one("a") == null and r.one("b") == null and r.keep_alive and !r.is_head and r.webSocketKey() == null);
    try testing.expect(!(try read("HEAD / HTTP/1.1\r\nconnection: x, Close\r\n\r\n", &buf)).keep_alive);
}

test "the answer to the key of RFC 6455" {
    var buf: [max_head]u8 = undefined;
    const lines = "GET / HTTP/1.1\r\nConnection: keep-alive, Upgrade\r\nUpgrade: WebSocket\r\nSec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\n";
    const r = try read(lines ++ "Sec-WebSocket-Version: 13\r\n\r\n", &buf);
    var out_buf: [300]u8 = undefined;
    var out: Io.Writer = .fixed(&out_buf);
    try upgrade(&out, r.webSocketKey().?);
    try testing.expect(std.mem.indexOf(u8, out.buffered(), "\r\nsec-websocket-accept: s3pPLMBiTxaQ9kYGzzhZRbK+xOo=\r\n\r\n") != null);
    try testing.expect((try read(lines ++ "Sec-WebSocket-Version: 8\r\n\r\n", &buf)).webSocketKey() == null);
}

test "heads that are none" {
    var buf: [max_head]u8 = undefined;
    for ([_][]const u8{
        "GET / HTTP/1.1\nhost: x\r\n\r\n",
        "GET / HTTP/1.1\r\nhost: x\nb: c\r\n\r\n",
        "GET / HTTP/1.1\r\nx\r\n\r\n",
        "GET / HTTP/1.1\r\n: x\r\n\r\n",
        "GET / HTTP/1.1\r\na b: x\r\n\r\n",
        "GET / HTTP/1.1\r\n folded: x\r\n\r\n",
        "GET /\x01 HTTP/1.1\r\n\r\n",
        "GET http://x/ HTTP/1.1\r\n\r\n",
        "GET  / HTTP/1.1\r\n\r\n",
        "GET / HTTP/1.0\r\n\r\n",
        "POST / HTTP/1.1\r\n\r\n",
        "GET / HTTP/1.1\r\ncontent-length: 1\r\n\r\n",
        "GET / HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n",
        "\r\n\r\n",
    }) |bad| try testing.expectError(error.BadRequest, read(bad, &buf));
    const long: [max_head]u8 = @splat('a');
    try testing.expectError(error.BadRequest, read(&long, &buf));
    try testing.expectError(error.EndOfStream, read("GET / HTTP/1.1\r\n", &buf));
}

test "any bytes give a request or an error" {
    var prng: std.Random.DefaultPrng = .init(4);
    const rnd = prng.random();
    const parts = [_][]const u8{ "GET", "HEAD", " ", "/", "HTTP/1.1", "\r\n", "\r", "\n", ":", "host", "connection", "upgrade", "a", "\x00", "\xff", "\t", "," };
    var buf: [max_head]u8 = undefined;
    for (0..50_000) |_| {
        var bytes: [300]u8 = undefined;
        var w: Io.Writer = .fixed(&bytes);
        if (rnd.boolean()) try w.writeAll("GET / HTTP/1.1\r\n");
        for (0..rnd.uintLessThan(usize, 16)) |_| try w.writeAll(parts[rnd.uintLessThan(usize, parts.len)]);
        try w.writeAll("\r\n\r\n");
        if (read(w.buffered(), &buf)) |r| {
            _ = r.webSocketKey();
            _ = r.one("host");
            _ = r.path();
        } else |_| {}
    }
}
