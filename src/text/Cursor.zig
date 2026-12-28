//! A place in a text being read, and the small readings every parser here is made of: a byte, a run of
//! digits, a sign, a fraction. Each checks the bytes as it takes them; a refusal says where it stopped and
//! what it expected there.
const Cursor = @This();
const std = @import("std");
const aegis = @import("aegis");
const Untrusted = aegis.input.Untrusted([]const u8);

/// `Invalid`: the text is not what was asked for; `Diagnostics` says where and what was expected.
pub const ParseError = error{Invalid};

/// Where a reading stopped and what it expected there, written when a text is refused.
pub const Diagnostics = struct {
    /// The byte the reading stopped at.
    offset: usize = 0,
    /// Static text: it borrows nothing.
    expected: []const u8 = "",
};

/// Whatever the caller was given.
text: Untrusted,
at: usize = 0,
diagnostics: ?*Diagnostics = null,

pub fn init(text: []const u8, diagnostics: ?*Diagnostics) Cursor {
    return .{ .text = .init(text), .diagnostics = diagnostics };
}

/// Records where the reading stands and refuses.
pub fn fail(c: *const Cursor, expected: []const u8) ParseError {
    if (c.diagnostics) |d| d.* = .{ .offset = c.at, .expected = expected };
    return error.Invalid;
}

/// The whole text.
pub fn bytes(c: *const Cursor) []const u8 {
    return c.text.readForParse();
}

/// What is left of it.
pub fn rest(c: *const Cursor) []const u8 {
    return c.bytes()[c.at..];
}

pub fn peek(c: *const Cursor) ?u8 {
    return if (c.at < c.bytes().len) c.bytes()[c.at] else null;
}

pub fn atEnd(c: *const Cursor) bool {
    return c.at == c.bytes().len;
}

pub fn eat(c: *Cursor, byte: u8) bool {
    if (c.peek() != byte) return false;
    c.at += 1;
    return true;
}

pub fn eatAny(c: *Cursor, any: []const u8) bool {
    const byte = c.peek() orelse return false;
    if (std.mem.findScalar(u8, any, byte) == null) return false;
    c.at += 1;
    return true;
}

pub fn isDigit(c: *const Cursor, ahead: usize) bool {
    return ahead < c.rest().len and std.ascii.isDigit(c.rest()[ahead]);
}

/// Exactly `n` digits, nine at the most.
pub fn digits(c: *Cursor, n: usize, expected: []const u8) ParseError!u32 {
    var v: u32 = 0;
    for (0..n) |_| {
        const byte = c.peek() orelse return c.fail(expected);
        if (!std.ascii.isDigit(byte)) return c.fail(expected);
        v = v * 10 + (byte - '0');
        c.at += 1;
    }
    return v;
}

/// One or more digits, as an unsigned `T`.
pub fn integer(c: *Cursor, comptime T: type) ParseError!T {
    var v: T = 0;
    var count: usize = 0;
    while (c.peek()) |byte| {
        if (!std.ascii.isDigit(byte)) break;
        v = std.math.mul(T, v, 10) catch return c.fail("a smaller number");
        v = std.math.add(T, v, byte - '0') catch return c.fail("a smaller number");
        count += 1;
        c.at += 1;
    }
    if (count == 0) return c.fail("a digit");
    return v;
}

/// A sign: `+` or `-` (Temporal no longer reads U+2212 MINUS SIGN as one).
pub fn sign(c: *Cursor) ?i2 {
    if (c.eat('+')) return 1;
    if (c.eat('-')) return -1;
    return null;
}

/// A decimal fraction after one of `points`: one to nine digits, as billionths.
pub fn fraction(c: *Cursor, points: []const u8) ParseError!?u32 {
    if (!c.eatAny(points)) return null;
    var billionths: u32 = 0;
    var count: usize = 0;
    while (c.peek()) |byte| {
        if (!std.ascii.isDigit(byte)) break;
        if (count == 9) return c.fail("at most nine fractional digits");
        billionths = billionths * 10 + (byte - '0');
        count += 1;
        c.at += 1;
    }
    if (count == 0) return c.fail("a fractional digit");
    while (count < 9) : (count += 1) billionths *= 10;
    return billionths;
}
