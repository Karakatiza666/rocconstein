//! A certificate that the relay makes for itself (X.509 v3, ECDSA with P-256, for the names and
//! addresses that players type). No authority signs it, so a browser asks the player once.

const std = @import("std");
const Ecdsa = std.crypto.sign.ecdsa.EcdsaP256Sha256;
const Io = std.Io;

pub const max_len = 1024;

const oid_ec_key = [_]u8{ 0x06, 7, 0x2A, 0x86, 0x48, 0xCE, 0x3D, 2, 1 };
const oid_p256 = [_]u8{ 0x06, 8, 0x2A, 0x86, 0x48, 0xCE, 0x3D, 3, 1, 7 };
const algorithm = [_]u8{ 0x30, 10, 0x06, 8, 0x2A, 0x86, 0x48, 0xCE, 0x3D, 4, 3, 2 };

/// Writes a certificate that is valid from a day before `now_s` (seconds since 1970) for 397 days.
/// The same key, addresses and day give the same bytes, so a browser knows it again.
pub fn make(out: *[max_len]u8, key: Ecdsa.KeyPair, addresses: []const Io.net.IpAddress, now_s: u64) ![]const u8 {
    const from = (now_s / 86400 -| 1) * 86400;
    var body_buf: [max_len]u8 = undefined;
    var body: Io.Writer = .fixed(&body_buf);
    // version 3, a serial number from the key and the day
    try body.writeAll(&.{ 0xA0, 3, 2, 1, 2 });
    var serial: [32]u8 = undefined;
    var hash: std.crypto.hash.sha2.Sha256 = .init(.{});
    hash.update(&key.public_key.toUncompressedSec1());
    hash.update(std.mem.asBytes(&std.mem.nativeToBig(u64, from)));
    hash.final(&serial);
    serial[0] = serial[0] & 0x7F | 0x40;
    try item(&body, 0x02, serial[0..16]);
    try body.writeAll(&algorithm);
    try name(&body);
    var time_buf: [40]u8 = undefined;
    var times: Io.Writer = .fixed(&time_buf);
    try time(&times, from);
    try time(&times, from + 397 * 86400);
    try item(&body, 0x30, times.buffered());
    try name(&body);
    // the public key
    try item(&body, 0x30, &(.{ 0x30, oid_ec_key.len + oid_p256.len } ++ oid_ec_key ++ oid_p256 ++ .{ 0x03, 66, 0 } ++ key.public_key.toUncompressedSec1()));
    try extensions(&body, addresses);

    var whole_buf: [max_len]u8 = undefined;
    var whole: Io.Writer = .fixed(&whole_buf);
    try item(&whole, 0x30, body.buffered());
    // With no noise, so that the bytes stay the same.
    const signature = try key.sign(whole.buffered(), null);
    var der: [1 + Ecdsa.Signature.der_encoded_length_max]u8 = undefined;
    der[0] = 0;
    const len = signature.toDer(der[1..]).len;
    try whole.writeAll(&algorithm);
    try item(&whole, 0x03, der[0 .. 1 + len]);
    var w: Io.Writer = .fixed(out);
    try item(&w, 0x30, whole.buffered());
    return w.buffered();
}

fn item(w: *Io.Writer, tag: u8, bytes: []const u8) !void {
    try w.writeByte(tag);
    if (bytes.len < 128) {
        try w.writeByte(@intCast(bytes.len));
    } else if (bytes.len < 256) {
        try w.writeAll(&.{ 0x81, @intCast(bytes.len) });
    } else {
        try w.writeByte(0x82);
        try w.writeInt(u16, @intCast(bytes.len), .big);
    }
    try w.writeAll(bytes);
}

/// The issuer and the subject: one common name.
fn name(w: *Io.Writer) !void {
    const text = "game relay";
    try w.writeAll(&(.{ 0x30, 11 + text.len, 0x31, 9 + text.len, 0x30, 7 + text.len, 0x06, 3, 0x55, 4, 3, 0x0C, text.len } ++ text.*));
}

fn time(w: *Io.Writer, seconds: u64) !void {
    const day = (std.time.epoch.EpochSeconds{ .secs = seconds }).getEpochDay().calculateYearDay();
    const month = day.calculateMonthDay();
    try w.writeAll(&.{ 0x18, 15 });
    try w.print("{d:0>4}{d:0>2}{d:0>2}000000Z", .{ day.year, @backingInt(month.month), month.day_index + 1 });
}

fn extensions(w: *Io.Writer, addresses: []const Io.net.IpAddress) !void {
    var names_buf: [400]u8 = undefined;
    var names: Io.Writer = .fixed(&names_buf);
    try item(&names, 0x82, "localhost");
    for (addresses) |a| switch (a) {
        .ip4 => |x| try item(&names, 0x87, &x.bytes),
        .ip6 => |x| try item(&names, 0x87, &x.bytes),
    };
    var wrapped_buf: [420]u8 = undefined;
    var wrapped: Io.Writer = .fixed(&wrapped_buf);
    try item(&wrapped, 0x30, names.buffered());
    var one_buf: [440]u8 = undefined;
    var one: Io.Writer = .fixed(&one_buf);
    try one.writeAll(&.{ 0x06, 3, 0x55, 0x1D, 17 });
    try item(&one, 0x04, wrapped.buffered());
    var all_buf: [500]u8 = undefined;
    var all: Io.Writer = .fixed(&all_buf);
    try item(&all, 0x30, one.buffered());
    var list_buf: [510]u8 = undefined;
    var list: Io.Writer = .fixed(&list_buf);
    try item(&list, 0x30, all.buffered());
    try item(w, 0xA3, list.buffered());
}

test "the certificate verifies with its own key and has the addresses" {
    const key = try Ecdsa.KeyPair.generateDeterministic(@splat(5));
    var out: [max_len]u8 = undefined;
    const now = 1_798_600_000;
    const der = try make(&out, key, &.{ try .parse("192.168.1.5", 0), try .parse("fd00::1", 0) }, now);
    const parsed = try (std.crypto.Certificate{ .buffer = der, .index = 0 }).parse();
    try parsed.verify(parsed, now);
    try std.testing.expectEqualStrings("game relay", parsed.commonName());
    try parsed.verifyHostName("localhost");
    try std.testing.expect(std.mem.indexOf(u8, parsed.subjectAltName(), &.{ 0x87, 4, 192, 168, 1, 5 }) != null);
    try std.testing.expectError(error.CertificateExpired, parsed.verify(parsed, now + 397 * 86400));
    var again: [max_len]u8 = undefined;
    try std.testing.expectEqualSlices(u8, der, try make(&again, key, &.{ try .parse("192.168.1.5", 0), try .parse("fd00::1", 0) }, now + 60));
}
