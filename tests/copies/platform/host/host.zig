//! The host of the copy check (tests/copies), for x64musl and wasm32. It keeps the model of
//! the app in a box and calls one turn at a time, as the frame loop of a roc-boink host does.
//! It counts the Roc allocations of each turn (`roc_alloc` and `roc_realloc` calls, their
//! requested bytes, the largest request) less the allocation of the new box of the model.
//! For each case and each entity count it writes one line:
//!   <case> <entities> <allocs> <bytes> <largest>
//! (the most of one turn, over `turns` turns after `warm` turns of warm-up). No C library.
const std = @import("std");
const builtin = @import("builtin");
const linux = std.os.linux;

const wasm = builtin.cpu.arch == .wasm32;

extern "env" fn js_write(ptr: [*]const u8, len: usize) void;
extern "env" fn js_fail(ptr: [*]const u8, len: usize) void;

/// A panic of the host is a failure of the run; the std handler needs a C library.
pub const panic = std.debug.FullPanic(struct {
    fn f(msg: []const u8, _: ?usize) noreturn {
        fail(msg);
    }
}.f);

extern fn roc_copies_cases(unused: u64) callconv(.c) u64;
extern fn roc_copies_init(case: u64, n: u64) callconv(.c) ?*anyopaque;
extern fn roc_copies_turn(model: ?*anyopaque, case: u64) callconv(.c) ?*anyopaque;
extern fn roc_copies_drop(model: ?*anyopaque) callconv(.c) void;

fn write(fd: i32, b: []const u8) void {
    if (wasm) return js_write(b.ptr, b.len);
    var rest = b;
    while (rest.len > 0) {
        const n: isize = @bitCast(linux.write(fd, rest.ptr, rest.len));
        if (n <= 0) return;
        rest = rest[@intCast(n)..];
    }
}

fn fail(text: []const u8) noreturn {
    if (wasm) {
        js_fail(text.ptr, text.len);
        @trap();
    }
    write(2, text);
    write(2, "\n");
    linux.exit_group(3);
}

// ---- counters ----
// The calls, bytes and largest request since `mark`, and the last few blocks, so that the
// block of the new model box can be taken out of the counts of a turn.

var allocs: usize = 0;
var bytes: usize = 0;
var largest: usize = 0;
var largest_at: usize = 0;
/// The largest request but the one at `largest_at`, so the box can be taken out.
var second: usize = 0;
const Block = struct { at: usize, len: usize };
var recent: [16]Block = @splat(.{ .at = 0, .len = 0 });
var next_recent: usize = 0;

fn mark() void {
    allocs = 0;
    bytes = 0;
    largest = 0;
    largest_at = 0;
    second = 0;
    recent = @splat(.{ .at = 0, .len = 0 });
    next_recent = 0;
}

fn note(block: usize, len: usize) void {
    allocs += 1;
    bytes += len;
    if (len >= largest) {
        second = largest;
        largest = len;
        largest_at = block;
    } else second = @max(second, len);
    recent[next_recent % recent.len] = .{ .at = block, .len = len };
    next_recent += 1;
}

/// The block that holds `box` when this turn made it, else null.
fn madeBox(box: usize) ?Block {
    for (recent) |b| if (b.len > 0 and box >= b.at and box < b.at + b.len) return b;
    return null;
}

// ---- memory ----
// Blocks of 32 << k bytes from free lists; a new block comes from the end of the last pages.
// Each block has a 16-byte header with its class. Roc asks for alignments of at most 16.

const header = 16;
const page = 1 << 22;

var free_lists: [27]?*Free = @splat(null);
var at: usize = 0;
var left: usize = 0;

const Free = struct { next: ?*Free };

fn pages(len: usize) usize {
    if (wasm) {
        const old = @wasmMemoryGrow(0, len / 65536);
        if (old < 0) fail("out of memory");
        return @as(usize, @intCast(old)) * 65536;
    }
    const r = linux.mmap(null, len, .{ .READ = true, .WRITE = true }, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
    if (@as(isize, @bitCast(r)) < 0) fail("out of memory");
    return r;
}

fn alloc(len: usize) [*]u8 {
    if (len > (1 << 30)) fail("out of memory");
    var k: u5 = 0;
    while ((@as(usize, 32) << k) < len + header) k += 1;
    const size = @as(usize, 32) << k;
    var base: usize = undefined;
    if (free_lists[k]) |b| {
        free_lists[k] = b.next;
        base = @intFromPtr(b);
    } else {
        if (left < size) {
            const want = std.mem.alignForward(usize, size, page);
            at = pages(want);
            left = want;
        }
        base = at;
        at += size;
        left -= size;
    }
    @as(*usize, @ptrFromInt(base)).* = k;
    return @ptrFromInt(base + header);
}

fn classOf(p: [*]u8) u5 {
    return @intCast(@as(*usize, @ptrFromInt(@intFromPtr(p) - header)).*);
}

fn dealloc(p: [*]u8) void {
    const k = classOf(p);
    const b: *Free = @ptrFromInt(@intFromPtr(p) - header);
    b.next = free_lists[k];
    free_lists[k] = b;
}

export fn roc_alloc(len: usize, alignment: usize) callconv(.c) *anyopaque {
    _ = alignment;
    const p = alloc(len);
    note(@intFromPtr(p), len);
    return p;
}
export fn roc_dealloc(p: *anyopaque, alignment: usize) callconv(.c) void {
    _ = alignment;
    dealloc(@ptrCast(p));
}
export fn roc_realloc(p: *anyopaque, len: usize, alignment: usize) callconv(.c) *anyopaque {
    _ = alignment;
    const old: [*]u8 = @ptrCast(p);
    const have = (@as(usize, 32) << classOf(old)) - header;
    // A call counts, as on the web host (hostlib/alloc.zig): whether the block moves or not.
    if (len <= have) {
        note(@intFromPtr(old), len);
        return p;
    }
    const new = alloc(len);
    @memcpy(new[0..have], old[0..have]);
    dealloc(old);
    note(@intFromPtr(new), len);
    return new;
}
export fn roc_dbg(b: [*]const u8, l: usize) callconv(.c) void {
    write(2, b[0..l]);
}
export fn roc_expect_failed(b: [*]const u8, l: usize) callconv(.c) void {
    fail(b[0..l]);
}
export fn roc_crashed(b: [*]const u8, l: usize) callconv(.c) void {
    fail(b[0..l]);
}

// ---- entry ----

/// The entity counts of each case: a copy of a store grows with the count, bookkeeping does not.
const sizes = [_]u64{ 1000, 10000 };
const warm = 6;
const turns = 8;

fn run() i32 {
    const cases = roc_copies_cases(0);
    var case: u64 = 0;
    while (case < cases) : (case += 1) {
        for (sizes) |n| {
            var box = roc_copies_init(case, n);
            for (0..warm) |_| box = roc_copies_turn(box, case);
            var most: [3]usize = @splat(0);
            for (0..turns) |_| {
                mark();
                box = roc_copies_turn(box, case);
                var a = allocs;
                var b = bytes;
                var big = largest;
                if (madeBox(@intFromPtr(box))) |made| {
                    a -= 1;
                    b -= made.len;
                    if (made.at == largest_at) big = second;
                }
                most = .{ @max(most[0], a), @max(most[1], b), @max(most[2], big) };
            }
            roc_copies_drop(box);
            var line: [96]u8 = undefined;
            const text = std.fmt.bufPrint(&line, "{d} {d} {d} {d} {d}\n", .{ case, n, most[0], most[1], most[2] }) catch fail("line");
            write(1, text);
        }
    }
    return 0;
}

fn copies_run() callconv(.c) i32 {
    return run();
}

/// The static PIE has no loader, so the start code applies the relocations (std.pie).
fn start(sp: [*]const usize) callconv(.c) noreturn {
    relocate(sp);
    const code = run();
    linux.exit_group(@intCast(code & 0xff));
}

fn relocate(sp: [*]const usize) void {
    @setRuntimeSafety(false);
    var p = sp + 1 + sp[0] + 1;
    while (p[0] != 0) p += 1;
    const auxv: [*]const std.elf.Auxv = @ptrCast(@alignCast(p + 1));
    var at_phdr: usize = 0;
    var at_phnum: usize = 0;
    var i: usize = 0;
    while (auxv[i].a_type != std.elf.AT.NULL) : (i += 1) {
        switch (auxv[i].a_type) {
            std.elf.AT.PHDR => at_phdr = auxv[i].a_un.a_val,
            std.elf.AT.PHNUM => at_phnum = auxv[i].a_un.a_val,
            else => {},
        }
    }
    const phdrs = @as([*]const std.elf.ElfN.Phdr, @ptrFromInt(at_phdr))[0..at_phnum];
    for (phdrs) |*ph| if (ph.type == .INTERP) return;
    std.pie.relocate(phdrs);
}

fn entryX64() callconv(.naked) noreturn {
    asm volatile (
        \\ xorl %%ebp, %%ebp
        \\ movq %%rsp, %%rdi
        \\ andq $-16, %%rsp
        \\ callq %[start:P]
        :
        : [start] "X" (&start),
    );
}

fn entryArm64() callconv(.naked) noreturn {
    asm volatile (
        \\ mov x29, #0
        \\ mov x30, #0
        \\ mov x0, sp
        \\ and sp, x0, #-16
        \\ bl %[start]
        :
        : [start] "X" (&start),
    );
}

comptime {
    switch (builtin.cpu.arch) {
        .wasm32 => @export(&copies_run, .{ .name = "copies_run" }),
        .x86_64 => @export(&entryX64, .{ .name = "_start" }),
        .aarch64 => @export(&entryArm64, .{ .name = "_start" }),
        else => @compileError("no copy check host for this target"),
    }
}
