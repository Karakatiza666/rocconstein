//! The server side of TLS 1.3 (RFC 8446), as small as browsers need it: X25519, ECDSA with P-256,
//! AES-128-GCM or ChaCha20-Poly1305, one certificate, no resumption, no early data, no client
//! certificates.
//!
//! The relay makes the certificate itself. So nobody on the way can read a line, but a player cannot
//! know that the other end is the relay of the friend. The reason for TLS is another one: a browser
//! gives WebGPU only to a page over `https`.
//!
//! `Conn.reader` and `Conn.writer` are the plain bytes. One task may read while another one writes.

const std = @import("std");
const crypto = std.crypto;
const tls = crypto.tls;
const Io = std.Io;
const Sha256 = crypto.hash.sha2.Sha256;
const Hmac = crypto.auth.hmac.sha2.HmacSha256;
const Hkdf = crypto.kdf.hkdf.Hkdf(Hmac);
const X25519 = crypto.dh.X25519;
const Aes = crypto.aead.aes_gcm.Aes128Gcm;
const ChaCha = crypto.aead.chacha_poly.ChaCha20Poly1305;
pub const Ecdsa = crypto.sign.ecdsa.EcdsaP256Sha256;

pub const Identity = struct {
    /// The certificate in DER.
    cert: []const u8,
    key: Ecdsa.KeyPair,
};

/// The longest text in one record, and the bytes that a record adds to it: head, type, tag.
const max_text = 1 << 14;
const max_cipher = max_text + 256;
const max_hello = 1 << 14;

const Suite = enum { aes, chacha };

/// The keys of one direction.
const Keys = struct {
    suite: Suite,
    secret: [32]u8,
    key: [32]u8,
    iv: [12]u8,
    count: u64 = 0,

    fn of(suite: Suite, secret: [32]u8) Keys {
        var key: [32]u8 = @splat(0);
        switch (suite) {
            .aes => key[0..16].* = tls.hkdfExpandLabel(Hkdf, secret, "key", "", 16),
            .chacha => key = tls.hkdfExpandLabel(Hkdf, secret, "key", "", 32),
        }
        return .{ .suite = suite, .secret = secret, .key = key, .iv = tls.hkdfExpandLabel(Hkdf, secret, "iv", "", 12) };
    }

    fn next(k: *Keys) void {
        k.* = .of(k.suite, tls.hkdfExpandLabel(Hkdf, k.secret, "traffic upd", "", 32));
    }

    fn nonce(k: *Keys) [12]u8 {
        var n = k.iv;
        var count: [8]u8 = undefined;
        std.mem.writeInt(u64, &count, k.count, .big);
        for (n[4..], count) |*a, b| a.* ^= b;
        k.count += 1;
        return n;
    }

    fn seal(k: *Keys, out: []u8, tag: *[16]u8, text: []const u8, head: []const u8) void {
        const n = k.nonce();
        switch (k.suite) {
            .aes => Aes.encrypt(out, tag, text, head, n, k.key[0..16].*),
            .chacha => ChaCha.encrypt(out, tag, text, head, n, k.key),
        }
    }

    fn open(k: *Keys, out: []u8, cipher: []const u8, tag: [16]u8, head: []const u8) error{AuthenticationFailed}!void {
        const n = k.nonce();
        switch (k.suite) {
            .aes => try Aes.decrypt(out, cipher, tag, head, n, k.key[0..16].*),
            .chacha => try ChaCha.decrypt(out, cipher, tag, head, n, k.key),
        }
    }
};

pub const Error = error{ TlsFailed, ReadFailed, WriteFailed, EndOfStream };

pub const Conn = struct {
    in: *Io.Reader,
    out: *Io.Writer,
    io: Io,
    /// Guards `out` and `send`: the reading task answers a key update.
    write_lock: Io.Mutex = .init,
    send: Keys = undefined,
    receive: Keys = undefined,
    reader: Io.Reader,
    writer: Io.Writer,
    /// The text of the last record, and the part of it that `reader` did not take yet.
    text: *[max_cipher]u8,
    left: []const u8 = &.{},
    is_over: bool = false,

    /// `in` needs a buffer of at least `in_len` bytes and `out` one of `out_len`.
    pub const in_len = max_cipher + 5;
    pub const out_len = max_text + 64;
    pub const Text = [max_cipher]u8;

    /// Wait for the client, and agree on the keys. `c` must stay where it is.
    pub fn accept(c: *Conn, io: Io, id: Identity, in: *Io.Reader, out: *Io.Writer, text: *Text, read_buf: []u8, write_buf: []u8) Error!void {
        std.debug.assert(in.buffer.len >= in_len and out.buffer.len >= out_len and write_buf.len <= max_text);
        c.* = .{
            .in = in,
            .out = out,
            .io = io,
            .text = text,
            .reader = .{ .vtable = &.{ .stream = stream }, .buffer = read_buf, .seek = 0, .end = 0 },
            .writer = .{ .vtable = &.{ .drain = drain }, .buffer = write_buf },
        };
        c.handshake(id) catch |e| {
            if (e == error.TlsFailed) {
                // A fatal alert "handshake failure", without keys.
                out.writeAll(&.{ 21, 3, 3, 0, 2, 2, 40 }) catch {};
                out.flush() catch {};
            }
            return e;
        };
    }

    fn handshake(c: *Conn, id: Identity) Error!void {
        var hello_buf: [max_hello]u8 = undefined;
        const message = try c.readHello(&hello_buf);
        const hello = try parseHello(message[4..]);
        var transcript: Sha256 = .init(.{});
        transcript.update(message);

        const pair = X25519.KeyPair.generate(c.io);
        const shared = X25519.scalarmult(pair.secret_key, hello.share) catch return error.TlsFailed;
        var random: [32]u8 = undefined;
        c.io.random(&random);

        var buf: [512]u8 = undefined;
        var w: Io.Writer = .fixed(&buf);
        const suite: u16 = switch (hello.suite) {
            .aes => 0x1301,
            .chacha => 0x1303,
        };
        // ServerHello: version, random, session id, suite, no compression, supported_versions, key_share.
        w.writeInt(u16, 0x0303, .big) catch unreachable;
        w.writeAll(&random) catch unreachable;
        w.writeByte(@intCast(hello.session.len)) catch unreachable;
        w.writeAll(hello.session) catch unreachable;
        w.writeInt(u16, suite, .big) catch unreachable;
        w.writeAll(&.{ 0, 0, 46, 0, 43, 0, 2, 3, 4, 0, 51, 0, 36, 0, 29, 0, 32 }) catch unreachable;
        w.writeAll(&pair.public_key) catch unreachable;
        var plain: [600]u8 = undefined;
        const server_hello = frame(&plain, 2, w.buffered());
        transcript.update(server_hello);
        c.out.writeAll(&.{ 22, 3, 3, 0, @intCast(server_hello.len) }) catch return error.WriteFailed;
        c.out.writeAll(server_hello) catch return error.WriteFailed;
        // Some routers want to see the message of an older TLS here.
        if (hello.session.len > 0) c.out.writeAll(&.{ 20, 3, 3, 0, 1, 1 }) catch return error.WriteFailed;

        // The key schedule of section 7.1.
        const zeros: [32]u8 = @splat(0);
        const none = tls.emptyHash(Sha256);
        const early = Hkdf.extract(&zeros, &zeros);
        const handshake_secret = Hkdf.extract(&tls.hkdfExpandLabel(Hkdf, early, "derived", &none, 32), &shared);
        const at_hello = transcript.peek();
        const client_hs = tls.hkdfExpandLabel(Hkdf, handshake_secret, "c hs traffic", &at_hello, 32);
        const server_hs = tls.hkdfExpandLabel(Hkdf, handshake_secret, "s hs traffic", &at_hello, 32);
        const master = Hkdf.extract(&tls.hkdfExpandLabel(Hkdf, handshake_secret, "derived", &none, 32), &zeros);
        c.send = .of(hello.suite, server_hs);
        c.receive = .of(hello.suite, client_hs);

        // EncryptedExtensions, Certificate, CertificateVerify, Finished in one record each.
        var big: [4096]u8 = undefined;
        if (id.cert.len > 2048) return error.TlsFailed;
        const alpn = [_]u8{ 0, 17, 0, 16, 0, 11, 0, 9, 8, 'h', 't', 't', 'p', '/', '1', '.', '1' };
        const extensions = frame(&big, 8, if (hello.wants_http) &(.{ 0, 15 } ++ alpn[2..].*) else &.{ 0, 0 });
        try c.tell(&transcript, extensions);
        var body: [3000]u8 = undefined;
        w = .fixed(&body);
        w.writeByte(0) catch unreachable;
        w.writeInt(u24, @intCast(id.cert.len + 5), .big) catch unreachable;
        w.writeInt(u24, @intCast(id.cert.len), .big) catch unreachable;
        w.writeAll(id.cert) catch unreachable;
        w.writeInt(u16, 0, .big) catch unreachable;
        try c.tell(&transcript, frame(&big, 11, w.buffered()));
        const to_sign = @as([64]u8, @splat(' ')) ++ "TLS 1.3, server CertificateVerify" ++ "\x00" ++ transcript.peek();
        var noise: [Ecdsa.noise_length]u8 = undefined;
        c.io.random(&noise);
        const signature = id.key.sign(to_sign, noise) catch return error.TlsFailed;
        var der_buf: [Ecdsa.Signature.der_encoded_length_max]u8 = undefined;
        const der = signature.toDer(&der_buf);
        w = .fixed(&body);
        w.writeAll(&.{ 4, 3 }) catch unreachable;
        w.writeInt(u16, @intCast(der.len), .big) catch unreachable;
        w.writeAll(der) catch unreachable;
        try c.tell(&transcript, frame(&big, 15, w.buffered()));
        try c.tell(&transcript, frame(&big, 20, &finished(server_hs, transcript.peek())));
        c.out.flush() catch return error.WriteFailed;

        const at_finished = transcript.peek();
        const client_app = tls.hkdfExpandLabel(Hkdf, master, "c ap traffic", &at_finished, 32);
        const server_app = tls.hkdfExpandLabel(Hkdf, master, "s ap traffic", &at_finished, 32);

        // The client is there when its Finished is right.
        var answer: [max_cipher]u8 = undefined;
        const got = try c.record(&answer);
        const want = frame(&big, 20, &finished(client_hs, at_finished));
        if (got.kind != 22 or got.text.len != want.len or !crypto.timing_safe.eql([36]u8, got.text[0..36].*, want[0..36].*)) return error.TlsFailed;
        c.send = .of(hello.suite, server_app);
        c.receive = .of(hello.suite, client_app);
    }

    fn finished(secret: [32]u8, hash: [32]u8) [32]u8 {
        return tls.hmac(Hmac, &hash, tls.hkdfExpandLabel(Hkdf, secret, "finished", "", 32));
    }

    fn frame(buf: []u8, kind: u8, body: []const u8) []const u8 {
        buf[0] = kind;
        std.mem.writeInt(u24, buf[1..4], @intCast(body.len), .big);
        @memcpy(buf[4..][0..body.len], body);
        return buf[0 .. 4 + body.len];
    }

    fn tell(c: *Conn, transcript: *Sha256, message: []const u8) Error!void {
        transcript.update(message);
        try c.put(22, message);
    }

    /// The ClientHello, which can come in more than one record.
    fn readHello(c: *Conn, buf: *[max_hello]u8) Error![]const u8 {
        var len: usize = 0;
        while (true) {
            const head = c.in.peek(5) catch |e| return e;
            const n = std.mem.readInt(u16, head[3..5], .big);
            if (head[0] != 22 or head[1] != 3 or n == 0 or n > max_text or len + n > buf.len) return error.TlsFailed;
            const whole = c.in.take(5 + @as(usize, n)) catch |e| return e;
            @memcpy(buf[len..][0..n], whole[5..]);
            len += n;
            if (len < 4) continue;
            if (buf[0] != 1) return error.TlsFailed;
            const want = 4 + @as(usize, std.mem.readInt(u24, buf[1..4], .big));
            if (want > buf.len or len > want) return error.TlsFailed;
            if (len == want) return buf[0..want];
        }
    }

    const Got = struct { kind: u8, text: []u8 };

    /// The next record that has content, decrypted into `out`.
    fn record(c: *Conn, out: []u8) Error!Got {
        while (true) {
            const head = c.in.peek(5) catch |e| return e;
            const n = std.mem.readInt(u16, head[3..5], .big);
            if (n > max_cipher) return error.TlsFailed;
            const whole = c.in.take(5 + @as(usize, n)) catch |e| return e;
            // The message for old routers.
            if (whole[0] == 20 and n == 1) continue;
            if (whole[0] != 23 or n < 17) return error.TlsFailed;
            const cipher = whole[5 .. whole.len - 16];
            c.receive.open(out[0..cipher.len], cipher, whole[whole.len - 16 ..][0..16].*, whole[0..5]) catch return error.TlsFailed;
            // The type is behind the text, and zeros behind the type hide the length.
            var end = cipher.len;
            while (end > 0 and out[end - 1] == 0) end -= 1;
            if (end == 0 or end - 1 > max_text) return error.TlsFailed;
            return .{ .kind = out[end - 1], .text = out[0 .. end - 1] };
        }
    }

    /// Send one record. The caller holds `write_lock`, or is the handshake.
    fn put(c: *Conn, kind: u8, text: []const u8) Error!void {
        std.debug.assert(text.len <= max_text);
        var inner: [max_text + 1]u8 = undefined;
        @memcpy(inner[0..text.len], text);
        inner[text.len] = kind;
        var head: [5]u8 = .{ 23, 3, 3, 0, 0 };
        std.mem.writeInt(u16, head[3..5], @intCast(text.len + 17), .big);
        const room = c.out.writableSlice(text.len + 22) catch return error.WriteFailed;
        room[0..5].* = head;
        c.send.seal(room[5..][0 .. text.len + 1], room[text.len + 6 ..][0..16], inner[0 .. text.len + 1], &head);
    }

    /// Tell the client that nothing more comes.
    pub fn finish(c: *Conn) void {
        c.write_lock.lockUncancelable(c.io);
        defer c.write_lock.unlock(c.io);
        c.put(21, &.{ 1, 0 }) catch return;
        c.out.flush() catch {};
    }

    /// Read the next text into `left`.
    fn fill(c: *Conn) Io.Reader.Error!void {
        if (c.is_over) return error.EndOfStream;
        while (true) {
            const got = c.record(c.text) catch |e| {
                c.is_over = true;
                return if (e == error.EndOfStream) error.EndOfStream else error.ReadFailed;
            };
            switch (got.kind) {
                23 => if (got.text.len > 0) {
                    c.left = got.text;
                    return;
                },
                21 => {
                    c.is_over = true;
                    return if (got.text.len == 2 and got.text[1] == 0) error.EndOfStream else error.ReadFailed;
                },
                22 => {
                    // A key update is all that a client can send now.
                    if (got.text.len != 5 or !std.mem.eql(u8, got.text[0..4], &.{ 24, 0, 0, 1 }) or got.text[4] > 1) return error.ReadFailed;
                    c.receive.next();
                    if (got.text[4] == 1) {
                        c.write_lock.lockUncancelable(c.io);
                        defer c.write_lock.unlock(c.io);
                        c.put(22, &.{ 24, 0, 0, 1, 0 }) catch return error.ReadFailed;
                        c.send.next();
                        c.out.flush() catch return error.ReadFailed;
                    }
                },
                else => return error.ReadFailed,
            }
        }
    }

    fn stream(r: *Io.Reader, w: *Io.Writer, limit: Io.Limit) Io.Reader.StreamError!usize {
        const c: *Conn = @alignCast(@fieldParentPtr("reader", r));
        if (c.left.len == 0) try c.fill();
        const n = try w.write(limit.sliceConst(c.left));
        c.left = c.left[n..];
        return n;
    }

    fn drain(w: *Io.Writer, data: []const []const u8, splat: usize) Io.Writer.Error!usize {
        const c: *Conn = @alignCast(@fieldParentPtr("writer", w));
        c.write_lock.lockUncancelable(c.io);
        defer c.write_lock.unlock(c.io);
        if (w.end > 0) {
            c.put(23, w.buffered()) catch return error.WriteFailed;
            w.end = 0;
        }
        var n: usize = 0;
        for (data, 0..) |bytes, i| for (0..if (i + 1 == data.len) splat else 1) |_| {
            var rest = bytes;
            while (rest.len > 0) {
                const part = rest[0..@min(rest.len, max_text)];
                c.put(23, part) catch return error.WriteFailed;
                rest = rest[part.len..];
            }
            n += bytes.len;
        };
        c.out.flush() catch return error.WriteFailed;
        return n;
    }
};

const Hello = struct { session: []const u8, suite: Suite, share: [32]u8, wants_http: bool };

/// Reads numbers and parts of bytes. A read past the end gives an error.
const Parser = struct {
    bytes: []const u8,

    fn take(p: *Parser, n: usize) error{TlsFailed}![]const u8 {
        if (n > p.bytes.len) return error.TlsFailed;
        defer p.bytes = p.bytes[n..];
        return p.bytes[0..n];
    }

    fn int(p: *Parser, comptime T: type) error{TlsFailed}!T {
        return std.mem.readInt(T, (try p.take(@divExact(@bitSizeOf(T), 8)))[0..@divExact(@bitSizeOf(T), 8)], .big);
    }

    /// A part with its length before it.
    fn part(p: *Parser, comptime T: type) error{TlsFailed}!Parser {
        return .{ .bytes = try p.take(try p.int(T)) };
    }
};

fn parseHello(body: []const u8) error{TlsFailed}!Hello {
    var p: Parser = .{ .bytes = body };
    _ = try p.take(2 + 32);
    const session = (try p.part(u8)).bytes;
    if (session.len > 32) return error.TlsFailed;
    var suites = try p.part(u16);
    var suite: ?Suite = null;
    while (suites.bytes.len > 0) switch (try suites.int(u16)) {
        0x1301 => suite = suite orelse .aes,
        0x1303 => suite = suite orelse .chacha,
        else => {},
    };
    _ = try p.part(u8);
    var extensions = try p.part(u16);
    var share: ?[32]u8 = null;
    var is_13 = false;
    var can_sign = false;
    var wants_http = false;
    while (extensions.bytes.len > 0) {
        const kind = try extensions.int(u16);
        var e = try extensions.part(u16);
        switch (kind) {
            43 => {
                var versions = try e.part(u8);
                while (versions.bytes.len > 0) is_13 = (try versions.int(u16)) == 0x0304 or is_13;
            },
            13 => {
                var schemes = try e.part(u16);
                while (schemes.bytes.len > 0) can_sign = (try schemes.int(u16)) == 0x0403 or can_sign;
            },
            51 => {
                var shares = try e.part(u16);
                while (shares.bytes.len > 0) {
                    const group = try shares.int(u16);
                    const key = try shares.part(u16);
                    if (group == 29) {
                        if (key.bytes.len != 32) return error.TlsFailed;
                        share = key.bytes[0..32].*;
                    }
                }
            },
            16 => {
                var names = try e.part(u16);
                while (names.bytes.len > 0) wants_http = std.mem.eql(u8, (try names.part(u8)).bytes, "http/1.1") or wants_http;
            },
            else => {},
        }
    }
    if (!is_13 or !can_sign) return error.TlsFailed;
    return .{ .session = session, .suite = suite orelse return error.TlsFailed, .share = share orelse return error.TlsFailed, .wants_http = wants_http };
}

// ------------------------------------------------------------ tests

test {
    _ = @import("tls_test.zig");
}
