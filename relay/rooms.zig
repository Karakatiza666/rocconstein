//! The rooms of the relay and what a seat can do in them, with no IO: `packages/net/Relay.roc` has
//! the bytes. Each message of a room gets the next number and goes to all seats of the room, also to
//! the one that sent it. The relay never reads what a seat says to the others.
//!
//! The caller gives each connection an index, brings its messages to `message`, and takes the bytes for
//! it with `take`. It calls `tick` about once a second. `Rooms` is not thread-safe.
//!
//! A room of contract 2 has an owner, its first seat. Players join it at any time, and it ends when the
//! owner leaves. The owner and each other seat send each other words that nobody else gets. A word has
//! no number. When one from the same seat waits for the same line already, the new one replaces it.

const std = @import("std");
const Allocator = std.mem.Allocator;

pub const contract = 1;
pub const hosted_contract = 2;
/// The most seats of a room of contract 1, and of one with an owner.
pub const max_seats = 8;
pub const max_hosted = 16;
/// The longest payload that a seat can say, and the longest message with its first byte.
pub const max_payload = 16000;
pub const max_message = max_payload + 1;
pub const max_name = 32;
const relay_seat = 255;

pub const Limits = struct {
    connections: u16 = 256,
    rooms: u16 = 64,
    /// The bytes and the messages that a room keeps for a seat that comes back.
    log_bytes: usize = 1 << 20,
    log_messages: usize = 1 << 14,
    /// The bytes that wait for one slow connection. More end its line.
    waiting_bytes: usize = 3 << 20,
};

/// A connection must say hello within `hello_ms`. One that says nothing for `silent_ms` is lost, and a
/// lost seat waits `grace_ms` for a new line.
pub const hello_ms = 10_000;
pub const still_ms = 4_000;
pub const silent_ms = 15_000;
pub const grace_ms = 30_000;

pub const Why = enum(u8) { bad_hello = 1, name_taken = 2, no_room = 3, full = 4, shut = 5, too_old = 6, busy = 7, other_contract = 8, too_long = 9 };

const Event = enum(u8) { joined = 0, lost = 1, back = 2, left = 3, shut = 4 };

pub const Conn = u16;

const Line = struct {
    state: enum { free, new, seated, closing } = .free,
    room: u16 = 0,
    seat: u8 = 0,
    since: u64 = 0,
    heard: u64 = 0,
    told: u64 = 0,
    /// A message for it was dropped, so the line has to end.
    has_gap: bool = false,
    out: std.ArrayList(u8) = .empty,
    /// Where in `out` the word of each seat waits.
    words: [max_hosted]?usize = @splat(null),
};

const Seat = struct {
    state: enum { free, here, lost, gone } = .free,
    conn: Conn = 0,
    lost_at: u64 = 0,
    /// The number of the message that says that it joined.
    since: u32 = 0,
    key: [16]u8 = @splat(0),
};

const Room = struct {
    is_open: bool = false,
    name_buf: [max_name]u8 = undefined,
    name_len: u8 = 0,
    count: u8 = 0,
    is_shut: bool = false,
    is_hosted: bool = false,
    seats: [max_hosted]Seat = @splat(.{}),
    /// The last messages, each with its length before it, and the number of the first of them.
    log: std.ArrayList(u8) = .empty,
    log_from: usize = 0,
    first: u32 = 0,
    next: u32 = 0,

    fn name(r: *const Room) []const u8 {
        return r.name_buf[0..r.name_len];
    }

    fn isTaken(s: Seat) bool {
        return s.state == .here or s.state == .lost;
    }

    fn lowest(r: *const Room) ?u8 {
        for (r.seats, 0..) |s, i| if (isTaken(s)) return @intCast(i);
        return null;
    }
};

pub const Rooms = struct {
    gpa: Allocator,
    limits: Limits,
    random: std.Random,
    lines: []Line,
    rooms: []Room,

    /// `random` must be fit for keys.
    pub fn init(gpa: Allocator, limits: Limits, random: std.Random) !Rooms {
        const lines = try gpa.alloc(Line, limits.connections);
        errdefer gpa.free(lines);
        @memset(lines, .{});
        const rooms = try gpa.alloc(Room, limits.rooms);
        @memset(rooms, .{});
        return .{ .gpa = gpa, .limits = limits, .random = random, .lines = lines, .rooms = rooms };
    }

    pub fn deinit(s: *Rooms) void {
        for (s.lines) |*l| l.out.deinit(s.gpa);
        for (s.rooms) |*r| r.log.deinit(s.gpa);
        s.gpa.free(s.lines);
        s.gpa.free(s.rooms);
    }

    /// A new connection, or null when all are in use.
    pub fn connect(s: *Rooms, now: u64) ?Conn {
        for (s.lines, 0..) |*l, i| if (l.state == .free) {
            l.* = .{ .state = .new, .since = now, .heard = now, .told = now, .out = l.out };
            l.out.clearRetainingCapacity();
            return @intCast(i);
        };
        return null;
    }

    /// The connection ended. Its index is free after this.
    pub fn closed(s: *Rooms, conn: Conn, now: u64) void {
        const l = &s.lines[conn];
        if (l.state == .seated) s.lose(l, now);
        l.state = .free;
        l.out.clearAndFree(s.gpa);
        l.words = @splat(null);
    }

    /// Whether the connection has to end once the bytes that wait are sent.
    pub fn isClosing(s: *const Rooms, conn: Conn) bool {
        return s.lines[conn].state == .closing;
    }

    /// Swap the messages that wait for a connection with the empty list of the caller: each a U32
    /// length and the bytes.
    pub fn take(s: *Rooms, conn: Conn, into: *std.ArrayList(u8)) void {
        std.debug.assert(into.items.len == 0);
        std.mem.swap(std.ArrayList(u8), &s.lines[conn].out, into);
        s.lines[conn].words = @splat(null);
    }

    /// For how many seats this connection speaks: the owner sends a state to each of the others.
    pub fn speaksFor(s: *const Rooms, conn: Conn) u8 {
        const l = &s.lines[conn];
        if (l.state != .seated) return 1;
        const r = &s.rooms[l.room];
        return if (r.is_hosted and l.seat == 0) r.count else 1;
    }

    pub fn message(s: *Rooms, conn: Conn, bytes: []const u8, now: u64) void {
        const l = &s.lines[conn];
        l.heard = now;
        switch (l.state) {
            .free, .closing => {},
            .new => s.hello(conn, bytes, now),
            .seated => {
                const r = &s.rooms[l.room];
                if (bytes.len == 0) return s.refuse(l, .bad_hello);
                if (bytes.len > max_message) return s.refuse(l, .too_long);
                switch (bytes[0]) {
                    0 => s.say(r, l.seat, bytes[1..]),
                    1 => if (!r.is_hosted and !r.is_shut and r.lowest() == l.seat) {
                        r.is_shut = true;
                        s.event(r, .shut, 0);
                    },
                    2 => {
                        const seat = l.seat;
                        l.state = .closing;
                        s.leave(r, seat);
                    },
                    3 => {},
                    4 => if (!r.is_hosted or !s.words(r, l.seat, bytes[1..])) s.refuse(l, .bad_hello),
                    else => s.refuse(l, .bad_hello),
                }
            },
        }
    }

    pub fn tick(s: *Rooms, now: u64) void {
        for (s.lines) |*l| switch (l.state) {
            .free, .closing => {},
            .new => if (now -| l.since > hello_ms) s.refuse(l, .bad_hello),
            .seated => if (l.has_gap or now -| l.heard > silent_ms) {
                s.lose(l, now);
                l.state = .closing;
            } else if (now -| l.told >= still_ms) {
                l.told = now;
                s.put(l, &.{&.{2}});
            },
        };
        for (s.rooms) |*r| if (r.is_open) for (&r.seats, 0..) |*seat, i| {
            if (seat.state == .lost and now -| seat.lost_at > grace_ms) s.leave(r, @intCast(i));
        };
    }

    pub fn openRooms(s: *const Rooms) usize {
        var n: usize = 0;
        for (s.rooms) |r| n += @intFromBool(r.is_open);
        return n;
    }

    // ------------------------------------------------ hello

    fn hello(s: *Rooms, conn: Conn, b: []const u8, now: u64) void {
        const l = &s.lines[conn];
        // "RL", contract, how, seats, U32 next, key 16, name
        if (b.len < 3 or b[0] != 'R' or b[1] != 'L') return s.refuse(l, .bad_hello);
        const is_hosted = b[2] == hosted_contract;
        if (b[2] != contract and !is_hosted) return s.refuse(l, .other_contract);
        if (b.len < 26 or b[25] == 0 or b[25] > max_name or b.len != 26 + @as(usize, b[25])) return s.refuse(l, .bad_hello);
        const name = b[26..];
        const found: ?*Room = for (s.rooms) |*r| {
            if (r.is_open and std.mem.eql(u8, r.name(), name)) break r;
        } else null;
        if (b[3] != 1) if (found) |r| if (r.is_hosted != is_hosted) return s.refuse(l, .other_contract);
        switch (b[3]) {
            1 => {
                if (b[4] == 0 or b[4] > @as(u8, if (is_hosted) max_hosted else max_seats)) return s.refuse(l, .bad_hello);
                if (found != null) return s.refuse(l, .name_taken);
                const r = for (s.rooms) |*r| {
                    if (!r.is_open) break r;
                } else return s.refuse(l, .busy);
                r.* = .{ .is_open = true, .is_hosted = is_hosted, .count = b[4], .name_len = @intCast(name.len), .log = r.log };
                @memcpy(r.name_buf[0..name.len], name);
                r.log.clearRetainingCapacity();
                s.sit(conn, r, 0);
            },
            2 => {
                const r = found orelse return s.refuse(l, .no_room);
                if (r.is_shut) return s.refuse(l, .shut);
                for (r.seats[0..r.count], 0..) |seat, i| if (seat.state == .free) return s.sit(conn, r, @intCast(i));
                s.refuse(l, .full);
            },
            3 => {
                const r = found orelse return s.refuse(l, .no_room);
                const next = std.mem.readInt(u32, b[5..9], .little);
                const i: u8 = for (r.seats[0..r.count], 0..) |seat, i| {
                    if (Room.isTaken(seat) and std.crypto.timing_safe.eql([16]u8, seat.key, b[9..25].*)) break @intCast(i);
                } else return s.refuse(l, .too_old);
                if (next < r.first or next > r.next) return s.refuse(l, .too_old);
                const seat = &r.seats[i];
                // The old line can still look alive to the relay: the new one replaces it.
                if (seat.state == .here) {
                    s.lines[seat.conn].state = .closing;
                    seat.state = .lost;
                    seat.lost_at = now;
                    s.event(r, .lost, i);
                }
                seat.state = .here;
                seat.conn = conn;
                l.state = .seated;
                l.room = s.indexOf(r);
                l.seat = i;
                s.welcome(l, r);
                s.replay(l, r, next);
                s.event(r, .back, i);
            },
            else => s.refuse(l, .bad_hello),
        }
    }

    fn indexOf(s: *const Rooms, r: *const Room) u16 {
        return @intCast((@intFromPtr(r) - @intFromPtr(s.rooms.ptr)) / @sizeOf(Room));
    }

    fn sit(s: *Rooms, conn: Conn, r: *Room, i: u8) void {
        const l = &s.lines[conn];
        const seat = &r.seats[i];
        seat.* = .{ .state = .here, .conn = conn, .since = r.next };
        s.random.bytes(&seat.key);
        l.state = .seated;
        l.room = s.indexOf(r);
        l.seat = i;
        s.welcome(l, r);
        s.event(r, .joined, i);
    }

    fn welcome(s: *Rooms, l: *Line, r: *const Room) void {
        var taken: u16 = 0;
        for (r.seats, 0..) |seat, i| if (Room.isTaken(seat)) {
            taken |= @as(u16, 1) << @intCast(i);
        };
        const low: u8 = @truncate(taken);
        var next: [4]u8 = undefined;
        std.mem.writeInt(u32, &next, r.next, .little);
        const head: [5]u8 = if (r.is_hosted) .{ 5, l.seat, r.count, low, @truncate(taken >> 8) } else .{ 0, l.seat, r.count, low, @intFromBool(r.is_shut) };
        s.put(l, &.{ &head, &r.seats[l.seat].key, &next });
    }

    // ------------------------------------------------ words to one seat

    /// A U32 number of the next message that the seat waits for, then for each word the seat, the
    /// length (LEB128) and the bytes. False when the bytes are not that.
    fn words(s: *Rooms, r: *Room, from: u8, b: []const u8) bool {
        if (b.len < 4) return false;
        const next = std.mem.readInt(u32, b[0..4], .little);
        var at: usize = 4;
        while (at < b.len) {
            const to = b[at];
            at += 1;
            var len: usize = 0;
            var shift: u5 = 0;
            while (true) : (shift += 7) {
                if (at == b.len or shift > 14) return false;
                len |= @as(usize, b[at] & 0x7F) << shift;
                at += 1;
                if (b[at - 1] < 0x80) break;
            }
            if (len > b.len - at or to >= r.count) return false;
            const payload = b[at..][0..len];
            at += len;
            const seat = r.seats[to];
            // Only between the owner and another seat. A word for a player who left does not go to the
            // next one in that seat: who sent it did not hear of the new player yet.
            if (seat.state == .here and (from == 0) != (to == 0) and next > seat.since) s.word(&s.lines[seat.conn], from, payload);
        }
        return true;
    }

    fn word(s: *Rooms, l: *Line, from: u8, payload: []const u8) void {
        if (l.words[from]) |at| {
            const size = 4 + std.mem.readInt(u32, l.out.items[at..][0..4], .little);
            l.out.replaceRangeAssumeCapacity(at, size, &.{});
            for (&l.words) |*w| if (w.*) |other| if (other > at) {
                w.* = other - size;
            };
        }
        l.words[from] = l.out.items.len;
        s.put(l, &.{ &.{ 4, from }, payload });
        if (l.has_gap) l.words[from] = null;
    }

    // ------------------------------------------------ the messages of a room

    fn say(s: *Rooms, r: *Room, from: u8, payload: []const u8) void {
        var head: [6]u8 = .{ 1, 0, 0, 0, 0, from };
        std.mem.writeInt(u32, head[1..5], r.next, .little);
        s.keep(r, &head, payload);
        r.next += 1;
        for (r.seats) |seat| if (seat.state == .here) s.put(&s.lines[seat.conn], &.{ &head, payload });
    }

    fn event(s: *Rooms, r: *Room, what: Event, seat: u8) void {
        s.say(r, relay_seat, &.{ @backingInt(what), seat });
    }

    /// Put a message into the log and drop the oldest ones beyond the limits.
    fn keep(s: *Rooms, r: *Room, head: []const u8, payload: []const u8) void {
        var len: [4]u8 = undefined;
        std.mem.writeInt(u32, &len, @intCast(head.len + payload.len), .little);
        const size = 4 + head.len + payload.len;
        r.log.ensureUnusedCapacity(s.gpa, size) catch {
            // With no log nobody can come back, and the match goes on.
            r.log.clearRetainingCapacity();
            r.log_from = 0;
            r.first = r.next + 1;
            return;
        };
        for ([_][]const u8{ &len, head, payload }) |part| r.log.appendSliceAssumeCapacity(part);
        while (r.log.items.len - r.log_from > s.limits.log_bytes or r.next + 1 - r.first > s.limits.log_messages) {
            r.log_from += 4 + std.mem.readInt(u32, r.log.items[r.log_from..][0..4], .little);
            r.first += 1;
        }
        // Move the rest to the front once half of the list is old.
        if (r.log_from > s.limits.log_bytes) {
            r.log.replaceRangeAssumeCapacity(0, r.log_from, &.{});
            r.log_from = 0;
        }
    }

    fn replay(s: *Rooms, l: *Line, r: *const Room, next: u32) void {
        var at = r.log_from;
        var number = r.first;
        while (number < r.next) : (number += 1) {
            const len = std.mem.readInt(u32, r.log.items[at..][0..4], .little);
            if (number >= next) s.put(l, &.{r.log.items[at + 4 ..][0..len]});
            at += 4 + len;
        }
    }

    // ------------------------------------------------ the end of a line

    fn lose(s: *Rooms, l: *Line, now: u64) void {
        const r = &s.rooms[l.room];
        const seat = &r.seats[l.seat];
        if (seat.state != .here) return;
        seat.state = .lost;
        seat.lost_at = now;
        s.event(r, .lost, l.seat);
    }

    fn leave(s: *Rooms, r: *Room, i: u8) void {
        // The seats of a match that began stay as they are, so nobody can take one.
        r.seats[i].state = if (r.is_shut) .gone else .free;
        s.event(r, .left, i);
        const has_ended = r.lowest() == null or (r.is_hosted and i == 0);
        if (has_ended) {
            for (&r.seats) |*seat| {
                // The bytes that wait, with the news of the owner, still go out.
                if (seat.state == .here) s.lines[seat.conn].state = .closing;
                seat.state = .free;
            }
            r.is_open = false;
            r.log.clearAndFree(s.gpa);
        }
    }

    fn refuse(s: *Rooms, l: *Line, why: Why) void {
        const was_seated = l.state == .seated;
        l.state = .closing;
        s.put(l, &.{&.{ 3, @backingInt(why) }});
        // A seat that breaks the rules is out, and does not come back.
        if (was_seated) s.leave(&s.rooms[l.room], l.seat);
    }

    fn put(s: *Rooms, l: *Line, parts: []const []const u8) void {
        var len: usize = 0;
        for (parts) |p| len += p.len;
        if (l.has_gap) return;
        const too_slow = l.out.items.len + 4 + len > s.limits.waiting_bytes;
        if (!too_slow) if (l.out.ensureUnusedCapacity(s.gpa, 4 + len)) |_| {
            var head: [4]u8 = undefined;
            std.mem.writeInt(u32, &head, @intCast(len), .little);
            l.out.appendSliceAssumeCapacity(&head);
            for (parts) |p| l.out.appendSliceAssumeCapacity(p);
            return;
        } else |_| {};
        // Without this message the rest is of no use. The seat is lost at the next `tick`, because
        // the caller can be in the middle of the seats of the room.
        l.has_gap = true;
    }
};

// ------------------------------------------------------------ tests

const testing = std.testing;

const Table = struct {
    prng: std.Random.DefaultPrng = .init(1),
    rooms: Rooms = undefined,

    fn init(t: *Table, limits: Limits) !void {
        t.* = .{};
        t.rooms = try .init(testing.allocator, limits, t.prng.random());
    }

    fn deinit(t: *Table) void {
        t.rooms.deinit();
    }

    fn greet(t: *Table, how: u8, seats: u8, next: u32, key: [16]u8, name: []const u8, now: u64) Conn {
        const c = t.rooms.connect(now).?;
        var b: [64]u8 = undefined;
        t.rooms.message(c, helloBytes(&b, how, seats, next, key, name), now);
        return c;
    }

    /// `greet` with contract 2.
    fn greetHosted(t: *Table, how: u8, seats: u8, next: u32, key: [16]u8, name: []const u8) Conn {
        const c = t.rooms.connect(0).?;
        var b: [64]u8 = undefined;
        const hello = helloBytes(&b, how, seats, next, key, name);
        b[2] = hosted_contract;
        t.rooms.message(c, hello, 0);
        return c;
    }

    /// What waits for a connection, as text: one item for each message.
    fn heard(t: *Table, c: Conn, buf: []u8) []const u8 {
        var list: std.ArrayList(u8) = .empty;
        defer list.deinit(testing.allocator);
        t.rooms.take(c, &list);
        var w: std.Io.Writer = .fixed(buf);
        var at: usize = 0;
        while (at < list.items.len) {
            const len = std.mem.readInt(u32, list.items[at..][0..4], .little);
            const m = list.items[at + 4 ..][0..len];
            at += 4 + len;
            switch (m[0]) {
                0 => w.print("W{d}/{d}t{d}n{d} ", .{ m[1], m[2], m[3], m[21] }) catch unreachable,
                4 => w.print("w{d}={s} ", .{ m[1], m[2..] }) catch unreachable,
                5 => w.print("H{d}/{d}t{d}n{d} ", .{ m[1], m[2], std.mem.readInt(u16, m[3..5], .little), m[21] }) catch unreachable,
                1 => if (m[5] == 255) w.print("{d}:{s}{d} ", .{ m[1], @tagName(@as(Event, @fromBackingInt(@intCast(m[6])))), m[7] }) catch unreachable else w.print("{d}:s{d}={s} ", .{ m[1], m[5], m[6..] }) catch unreachable,
                2 => w.writeAll("still ") catch unreachable,
                3 => w.print("no-{s} ", .{@tagName(@as(Why, @fromBackingInt(@intCast(m[1]))))}) catch unreachable,
                else => unreachable,
            }
        }
        return w.buffered();
    }

    fn keyOf(t: *Table, room: usize, seat: usize) [16]u8 {
        return t.rooms.rooms[room].seats[seat].key;
    }
};

fn helloBytes(b: *[64]u8, how: u8, seats: u8, next: u32, key: [16]u8, name: []const u8) []const u8 {
    b[0..5].* = .{ 'R', 'L', contract, how, seats };
    std.mem.writeInt(u32, b[5..9], next, .little);
    b[9..25].* = key;
    b[25] = @intCast(name.len);
    @memcpy(b[26..][0..name.len], name);
    return b[0 .. 26 + name.len];
}

const no_key: [16]u8 = @splat(0);

test "the bytes of packages/net/Relay.roc" {
    var b: [64]u8 = undefined;
    try testing.expectEqualSlices(u8, &(.{ 0x52, 0x4C, 1, 1, 4, 0, 0, 0, 0 } ++ no_key ++ .{ 3, 't', 'e', 'a' }), helloBytes(&b, 1, 4, 0, no_key, "tea"));
    try testing.expectEqualSlices(u8, &(.{ 0x52, 0x4C, 1, 3, 0, 2, 1, 0, 0 } ++ @as([16]u8, @splat(7)) ++ .{ 3, 't', 'e', 'a' }), helloBytes(&b, 3, 0, 258, @splat(7), "tea"));
}

test "all seats hear each message with one number" {
    var t: Table = undefined;
    try t.init(.{});
    defer t.deinit();
    var b: [500]u8 = undefined;
    const a = t.greet(1, 2, 0, no_key, "tea", 0);
    try testing.expectEqualStrings("W0/2t1n0 0:joined0 ", t.heard(a, &b));
    const c = t.greet(2, 0, 0, no_key, "tea", 0);
    try testing.expectEqualStrings("1:joined1 ", t.heard(a, &b));
    try testing.expectEqualStrings("W1/2t3n1 1:joined1 ", t.heard(c, &b));
    t.rooms.message(c, "\x00hi", 1);
    t.rooms.message(a, "\x00yes", 1);
    try testing.expectEqualStrings("2:s1=hi 3:s0=yes ", t.heard(a, &b));
    try testing.expectEqualStrings("2:s1=hi 3:s0=yes ", t.heard(c, &b));
}

test "who gets in" {
    var t: Table = undefined;
    try t.init(.{ .rooms = 1 });
    defer t.deinit();
    var b: [500]u8 = undefined;
    const a = t.greet(1, 2, 0, no_key, "tea", 0);
    try testing.expectEqualStrings("no-name_taken ", t.heard(t.greet(1, 2, 0, no_key, "tea", 0), &b));
    try testing.expectEqualStrings("no-busy ", t.heard(t.greet(1, 2, 0, no_key, "sea", 0), &b));
    try testing.expectEqualStrings("no-no_room ", t.heard(t.greet(2, 2, 0, no_key, "sea", 0), &b));
    try testing.expectEqualStrings("no-bad_hello ", t.heard(t.greet(1, 9, 0, no_key, "sea", 0), &b));
    try testing.expectEqualStrings("no-bad_hello ", t.heard(t.greet(4, 2, 0, no_key, "sea", 0), &b));
    // Only the first seat can shut the room.
    const c = t.greet(2, 0, 0, no_key, "tea", 0);
    try testing.expectEqualStrings("no-full ", t.heard(t.greet(2, 0, 0, no_key, "tea", 0), &b));
    _ = t.heard(a, &b);
    t.rooms.message(c, "\x01", 0);
    try testing.expectEqualStrings("", t.heard(a, &b));
    t.rooms.message(a, "\x01", 0);
    t.rooms.message(a, "\x01", 0);
    try testing.expectEqualStrings("2:shut0 ", t.heard(a, &b));
    t.rooms.message(c, "\x02", 0);
    try testing.expectEqualStrings("no-shut ", t.heard(t.greet(2, 0, 0, no_key, "tea", 0), &b));
    try testing.expect(t.rooms.isClosing(c) and !t.rooms.isClosing(a));
    const old = t.rooms.connect(0).?;
    t.rooms.message(old, "RL\x03", 0);
    try testing.expectEqualStrings("no-other_contract ", t.heard(old, &b));
}

test "a word goes to one seat, and the last one replaces those that wait" {
    var t: Table = undefined;
    try t.init(.{});
    defer t.deinit();
    var b: [500]u8 = undefined;
    const a = t.greetHosted(1, 3, 0, no_key, "tea");
    const c = t.greetHosted(2, 0, 0, no_key, "tea");
    const d = t.greetHosted(2, 0, 0, no_key, "tea");
    try testing.expectEqualStrings("H0/3t1n0 0:joined0 1:joined1 2:joined2 ", t.heard(a, &b));
    _ = t.heard(c, &b);
    try testing.expectEqualStrings("H2/3t7n2 2:joined2 ", t.heard(d, &b));
    t.rooms.message(a, "\x04\x03\x00\x00\x00\x01\x03one\x02\x03two", 0);
    try testing.expectEqualStrings("w0=one ", t.heard(c, &b));
    // The word before a message of the room goes, and that of another seat stays.
    t.rooms.message(d, "\x00all", 0);
    t.rooms.message(a, "\x04\x03\x00\x00\x00\x02\x05three", 0);
    try testing.expectEqualStrings("3:s2=all w0=three ", t.heard(d, &b));
    t.rooms.message(c, "\x04\x03\x00\x00\x00\x00\x01x", 0);
    t.rooms.message(d, "\x04\x03\x00\x00\x00\x00\x01y", 0);
    t.rooms.message(c, "\x04\x03\x00\x00\x00\x00\x02zz", 0);
    try testing.expectEqualStrings("3:s2=all w2=y w1=zz ", t.heard(a, &b));
    // Players who do not own the room have no words for each other.
    _ = t.heard(d, &b);
    t.rooms.message(c, "\x04\x03\x00\x00\x00\x02\x01x", 0);
    try testing.expectEqualStrings("", t.heard(d, &b));
    try testing.expect(t.rooms.speaksFor(a) == 3 and t.rooms.speaksFor(c) == 1);
}

test "a word for a player who left does not reach the next one in the seat" {
    var t: Table = undefined;
    try t.init(.{});
    defer t.deinit();
    var b: [500]u8 = undefined;
    const a = t.greetHosted(1, 2, 0, no_key, "tea");
    const c = t.greetHosted(2, 0, 0, no_key, "tea");
    t.rooms.message(c, "\x02", 0);
    const d = t.greetHosted(2, 0, 0, no_key, "tea");
    try testing.expectEqualStrings("H1/2t3n3 3:joined1 ", t.heard(d, &b));
    // The owner heard up to message 2, so it speaks to the first player.
    t.rooms.message(a, "\x04\x03\x00\x00\x00\x01\x01x", 0);
    try testing.expectEqualStrings("", t.heard(d, &b));
    t.rooms.message(a, "\x04\x04\x00\x00\x00\x01\x01x", 0);
    try testing.expectEqualStrings("w0=x ", t.heard(d, &b));
}

test "a room with an owner stays open until the owner leaves" {
    var t: Table = undefined;
    try t.init(.{});
    defer t.deinit();
    var b: [500]u8 = undefined;
    const a = t.greetHosted(1, 16, 0, no_key, "tea");
    t.rooms.message(a, "\x01", 0);
    var last: Conn = 0;
    for (0..15) |_| last = t.greetHosted(2, 0, 0, no_key, "tea");
    try testing.expectEqualStrings("H15/16t65535n15 15:joined15 ", t.heard(last, &b));
    try testing.expectEqualStrings("no-full ", t.heard(t.greetHosted(2, 0, 0, no_key, "tea"), &b));
    // Programs of the other contract hear why they do not get in, and the seats stay as they are.
    try testing.expectEqualStrings("no-other_contract ", t.heard(t.greet(2, 0, 0, no_key, "tea", 0), &b));
    _ = t.greet(1, 2, 0, no_key, "old", 0);
    try testing.expectEqualStrings("no-other_contract ", t.heard(t.greetHosted(2, 0, 0, no_key, "old"), &b));
    try testing.expectEqualStrings("no-bad_hello ", t.heard(t.greetHosted(1, 17, 0, no_key, "sea"), &b));
    const key = t.keyOf(0, 15);
    t.rooms.closed(last, 0);
    t.rooms.message(a, "\x02", 0);
    var out: [3000]u8 = undefined;
    try testing.expect(std.mem.endsWith(u8, t.heard(1, &out), "16:lost15 17:left0 "));
    try testing.expect(t.rooms.isClosing(1) and t.rooms.openRooms() == 1);
    try testing.expectEqualStrings("no-no_room ", t.heard(t.greetHosted(3, 0, 16, key, "tea"), &b));
}

test "words that are cut or name no seat end the line" {
    for ([_][]const u8{ "\x04", "\x04\x00\x00\x00", "\x04\x03\x00\x00\x00\x00", "\x04\x03\x00\x00\x00\x00\x02x", "\x04\x03\x00\x00\x00\x02\x00", "\x04\x03\x00\x00\x00\x00\x80\x80\x80\x80" }) |bad| {
        var t: Table = undefined;
        try t.init(.{});
        defer t.deinit();
        var b: [500]u8 = undefined;
        _ = t.greetHosted(1, 2, 0, no_key, "tea");
        const c = t.greetHosted(2, 0, 0, no_key, "tea");
        _ = t.heard(c, &b);
        t.rooms.message(c, bad, 0);
        try testing.expect(std.mem.endsWith(u8, t.heard(c, &b), "no-bad_hello "));
    }
}

test "a seat that comes back hears what it missed, once" {
    var t: Table = undefined;
    try t.init(.{});
    defer t.deinit();
    var b: [500]u8 = undefined;
    const a = t.greet(1, 2, 0, no_key, "tea", 0);
    const c = t.greet(2, 0, 0, no_key, "tea", 0);
    t.rooms.message(a, "\x01", 0);
    _ = t.heard(c, &b);
    t.rooms.closed(c, 1000);
    t.rooms.message(a, "\x00one", 1000);
    const wrong = t.greet(3, 0, 3, @splat(9), "tea", 1000);
    try testing.expectEqualStrings("no-too_old ", t.heard(wrong, &b));
    const ahead = t.greet(3, 0, 99, t.keyOf(0, 1), "tea", 1000);
    try testing.expectEqualStrings("no-too_old ", t.heard(ahead, &b));
    const again = t.greet(3, 0, 3, t.keyOf(0, 1), "tea", 2000);
    try testing.expectEqualStrings("W1/2t3n5 3:lost1 4:s0=one 5:back1 ", t.heard(again, &b));
    // A new line while the old one still looks alive.
    const third = t.greet(3, 0, 6, t.keyOf(0, 1), "tea", 2000);
    try testing.expectEqualStrings("W1/2t3n7 6:lost1 7:back1 ", t.heard(third, &b));
    try testing.expect(t.rooms.isClosing(again));
    t.rooms.closed(again, 2000);
    _ = t.heard(a, &b);
    t.rooms.message(third, "\x00x", 2000);
    try testing.expectEqualStrings("8:s1=x ", t.heard(a, &b));
}

test "a silent line is lost after 15 s, and its seat has left 30 s later" {
    var t: Table = undefined;
    try t.init(.{});
    defer t.deinit();
    var b: [500]u8 = undefined;
    const a = t.greet(1, 2, 0, no_key, "tea", 0);
    const c = t.greet(2, 0, 0, no_key, "tea", 0);
    _ = t.heard(a, &b);
    var now: u64 = 0;
    while (now <= 50_000) : (now += 1000) {
        t.rooms.message(a, "\x03", now);
        t.rooms.tick(now);
        const got = t.heard(a, &b);
        if (now == 16_000) try testing.expect(std.mem.indexOf(u8, got, "2:lost1") != null);
        if (now == 47_000) try testing.expect(std.mem.indexOf(u8, got, "3:left1") != null);
        if (now != 16_000 and now != 47_000) try testing.expect(got.len == 0 or std.mem.eql(u8, got, "still "));
        if (now == 16_000) try testing.expect(t.rooms.isClosing(c));
    }
    // The room ends with its last seat.
    t.rooms.message(a, "\x02", now);
    try testing.expectEqual(0, t.rooms.openRooms());
    // And one that never says hello.
    const quiet = t.rooms.connect(now).?;
    t.rooms.tick(now + hello_ms);
    try testing.expect(!t.rooms.isClosing(quiet));
    t.rooms.tick(now + hello_ms + 1);
    try testing.expectEqualStrings("no-bad_hello ", t.heard(quiet, &b));
}

test "the log and the queue have limits" {
    const long = [_]u8{0} ++ @as([300]u8, @splat('x'));
    var t: Table = undefined;
    try t.init(.{ .log_bytes = 1000, .log_messages = 5, .waiting_bytes = 2000 });
    defer t.deinit();
    var b: [4000]u8 = undefined;
    const a = t.greet(1, 2, 0, no_key, "tea", 0);
    const c = t.greet(2, 0, 0, no_key, "tea", 0);
    const key = t.keyOf(0, 1);
    t.rooms.closed(c, 0);
    for (0..100) |_| {
        t.rooms.message(a, &long, 0);
        _ = t.heard(a, &b);
    }
    const r = &t.rooms.rooms[0];
    try testing.expect(r.next - r.first == 3 and r.log.items.len < 2500);
    try testing.expectEqualStrings("no-too_old ", t.heard(t.greet(3, 0, r.first - 1, key, "tea", 0), &b));
    const back = t.greet(3, 0, r.first, key, "tea", 0);
    try testing.expect(std.mem.startsWith(u8, t.heard(back, &b), "W1/2t3n103 100:s0=xxx"));
    // A seat that never reads is lost, and the others go on.
    for (0..8) |_| {
        t.rooms.message(a, &long, 0);
        _ = t.heard(a, &b);
    }
    t.rooms.message(back, "\x03", 1);
    t.rooms.tick(1);
    try testing.expect(t.rooms.isClosing(back) and !t.rooms.isClosing(a));
}

test "a message that is too long, or none of the contract, ends the seat" {
    var t: Table = undefined;
    try t.init(.{});
    defer t.deinit();
    var b: [500]u8 = undefined;
    const a = t.greet(1, 3, 0, no_key, "tea", 0);
    const c = t.greet(2, 0, 0, no_key, "tea", 0);
    const d = t.greet(2, 0, 0, no_key, "tea", 0);
    _ = t.heard(a, &b);
    _ = t.heard(c, &b);
    _ = t.heard(d, &b);
    t.rooms.message(c, &(@as([max_message + 1]u8, @splat(0))), 0);
    try testing.expectEqualStrings("no-too_long ", t.heard(c, &b));
    t.rooms.message(d, "\x09", 0);
    try testing.expectEqualStrings("3:left1 no-bad_hello ", t.heard(d, &b));
    try testing.expectEqualStrings("3:left1 4:left2 ", t.heard(a, &b));
}

test "any bytes at any time keep the rules" {
    var prng: std.Random.DefaultPrng = .init(77);
    const rnd = prng.random();
    for (0..300) |_| {
        var t: Table = undefined;
        try t.init(.{ .connections = 12, .rooms = 3, .log_bytes = 600, .log_messages = 20, .waiting_bytes = 900 });
        defer t.deinit();
        var now: u64 = 0;
        for (0..400) |_| {
            now += rnd.uintLessThan(u64, 3000);
            const c = rnd.uintLessThan(Conn, 12);
            var b: [64]u8 = undefined;
            switch (rnd.uintLessThan(u8, 10)) {
                0, 1 => if (t.rooms.connect(now)) |n| {
                    const key = t.keyOf(rnd.uintLessThan(usize, 3), rnd.uintLessThan(usize, 8));
                    const hello = helloBytes(&b, rnd.intRangeAtMost(u8, 0, 4), rnd.intRangeAtMost(u8, 0, 9), rnd.uintLessThan(u32, 30), key, ([_][]const u8{ "a", "b", "c", "d" })[rnd.uintLessThan(usize, 4)]);
                    b[2] = rnd.intRangeAtMost(u8, 1, 2);
                    t.rooms.message(n, hello, now);
                },
                2 => t.rooms.closed(c, now),
                3 => t.rooms.tick(now),
                4 => {
                    var list: std.ArrayList(u8) = .empty;
                    defer list.deinit(testing.allocator);
                    t.rooms.take(c, &list);
                    try testing.expect(list.items.len <= 900);
                },
                5 => {
                    rnd.bytes(&b);
                    t.rooms.message(c, b[0..rnd.uintAtMost(usize, 64)], now);
                },
                6, 7 => {
                    const len = rnd.uintLessThan(u8, 40);
                    b[0..7].* = .{ 4, 200, 0, 0, 0, rnd.uintLessThan(u8, 3), len };
                    t.rooms.message(c, b[0 .. 7 + @as(usize, len)], now);
                },
                else => {
                    b[0] = rnd.uintLessThan(u8, 5);
                    t.rooms.message(c, b[0..rnd.uintAtMost(usize, 40)], now);
                },
            }
            // Each place in `words` has a word of that seat.
            for (t.rooms.lines) |l| for (l.words, 0..) |w, from| if (w) |at| {
                try testing.expect(l.out.items[at + 4] == 4 and l.out.items[at + 5] == from);
            };
            // Each seat that is here has one line, and each seated line has its seat.
            for (t.rooms.rooms, 0..) |r, ri| for (r.seats, 0..) |seat, si| if (r.is_open and seat.state == .here) {
                const l = t.rooms.lines[seat.conn];
                try testing.expect(l.state == .seated and l.room == ri and l.seat == si);
            };
            for (t.rooms.lines, 0..) |l, li| if (l.state == .seated) {
                const r = t.rooms.rooms[l.room];
                try testing.expect(r.is_open and r.seats[l.seat].state == .here and r.seats[l.seat].conn == li);
                try testing.expect(r.next - r.first <= 20 and r.log.items.len - r.log_from <= 600);
            };
        }
    }
}
