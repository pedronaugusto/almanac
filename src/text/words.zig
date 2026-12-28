//! A span as people write one, in English: `2h 30m`, `1 year, 2 months`, `3 days ago`. Each word names
//! one of a span's units, so nothing is converted: a month is read as a month, never as a length. Plain
//! values in and out, as in `iso.zig`: the span builds itself from them.
//!
//! The grammar: an optional sign; numbers, each with its unit, from large to small and each unit once,
//! with white space, a comma or `and` between them; and `ago` for a sign written last. The last
//! number may have a fraction after `.`, where its unit is an hour or smaller and the fraction whole
//! nanoseconds. What has two meanings is refused: `M` alone (a month, or a minute), a comma as the
//! decimal point (`1,000 hours`), and a sign beside `ago`.
const std = @import("std");
const units = @import("../units.zig");
const iso = @import("iso.zig");
const Cursor = @import("Cursor.zig");
const Unit = units.Unit;
const Writer = std.Io.Writer;

/// How a unit is written: `short` and the two whole words as `write` spells them, `also` what is read
/// beside them.
const Word = struct {
    unit: Unit,
    short: []const u8,
    one: []const u8,
    many: []const u8,
    also: []const []const u8 = &.{},

    fn named(word: Word, text: []const u8) bool {
        for ([_][]const u8{ word.short, word.one, word.many }) |spelling| if (std.ascii.eqlIgnoreCase(spelling, text)) return true;
        for (word.also) |spelling| if (std.ascii.eqlIgnoreCase(spelling, text)) return true;
        return false;
    }
};

/// Largest first, as `Unit` lists them. The micro sign is two characters in Unicode, U+00B5 and U+03BC.
const words = [_]Word{
    .{ .unit = .year, .short = "y", .one = "year", .many = "years", .also = &.{ "yr", "yrs" } },
    .{ .unit = .month, .short = "mo", .one = "month", .many = "months", .also = &.{"mos"} },
    .{ .unit = .week, .short = "w", .one = "week", .many = "weeks", .also = &.{ "wk", "wks" } },
    .{ .unit = .day, .short = "d", .one = "day", .many = "days" },
    .{ .unit = .hour, .short = "h", .one = "hour", .many = "hours", .also = &.{ "hr", "hrs" } },
    .{ .unit = .minute, .short = "m", .one = "minute", .many = "minutes", .also = &.{ "min", "mins" } },
    .{ .unit = .second, .short = "s", .one = "second", .many = "seconds", .also = &.{ "sec", "secs" } },
    .{ .unit = .millisecond, .short = "ms", .one = "millisecond", .many = "milliseconds", .also = &.{ "msec", "msecs", "milli", "millis" } },
    .{ .unit = .microsecond, .short = "us", .one = "microsecond", .many = "microseconds", .also = &.{ "\u{b5}s", "\u{3bc}s", "usec", "usecs", "micro", "micros" } },
    .{ .unit = .nanosecond, .short = "ns", .one = "nanosecond", .many = "nanoseconds", .also = &.{ "nsec", "nsecs", "nano", "nanos" } },
};

comptime {
    for (words, 0..) |word, i| std.debug.assert(@backingInt(word.unit) == i);
}

/// Spaces and tabs; whether there were any.
fn blanks(in: *Cursor) bool {
    const start = in.at;
    while (in.eatAny(" \t")) {}
    return in.at != start;
}

/// The letters from here: ASCII's, and any byte past ASCII, for the micro sign.
fn letters(in: *Cursor) []const u8 {
    const start = in.at;
    while (in.peek()) |byte| {
        if (!std.ascii.isAlphabetic(byte) and byte < 0x80) break;
        in.at += 1;
    }
    return in.bytes()[start..in.at];
}

/// The unit named from here.
fn unitHere(in: *Cursor) iso.ParseError!Unit {
    const start = in.at;
    const text = letters(in);
    if (!std.mem.eql(u8, text, "M")) for (words) |word| if (word.named(text)) return word.unit;
    in.at = start;
    return in.fail(if (std.mem.eql(u8, text, "M")) "'mo' for months or 'm' for minutes" else "a unit of time");
}

/// Puts a count into its unit's field, which bounds only its type: the span checks the rest.
fn put(in: *const Cursor, out: *iso.DurationText, unit: Unit, count: u128) iso.ParseError!void {
    switch (unit) {
        inline else => |known| {
            const field = &@field(out, @tagName(known) ++ "s");
            field.* = std.math.cast(@TypeOf(field.*), count) orelse return in.fail("a smaller number");
        },
    }
}

/// A span in words.
pub fn read(text: []const u8, options: iso.Options) iso.ParseError!iso.DurationText {
    var in: Cursor = .init(text, options.diagnostics);
    const sign = in.sign();
    var out: iso.DurationText = .{ .negative = (sign orelse 1) < 0 };
    // The first unit that may come next, as an index into `words`.
    var next: usize = 0;
    while (true) {
        const count = try in.integer(u128);
        const fraction = try in.fraction(".");
        _ = blanks(&in);
        const start = in.at;
        const unit = try unitHere(&in);
        if (@backingInt(unit) < next) {
            in.at = start;
            return in.fail("a unit smaller than the one before it");
        }
        next = @as(usize, @backingInt(unit)) + 1;
        try put(&in, &out, unit, count);
        if (fraction) |billionths| {
            if (@backingInt(unit) < @backingInt(Unit.hour)) {
                in.at = start;
                return in.fail("no fraction on a unit above the hour");
            }
            iso.carryFraction(&out, billionths, unit) catch {
                in.at = start;
                return in.fail("a whole number of nanoseconds");
            };
        }
        if (in.atEnd()) return out;
        const spaced = blanks(&in);
        const comma = in.eat(',');
        _ = blanks(&in);
        const word_at = in.at;
        const word = letters(&in);
        if (std.ascii.eqlIgnoreCase(word, "ago") and spaced and !comma) {
            if (sign != null) {
                in.at = word_at;
                return in.fail("a sign or 'ago', not both");
            }
            if (!in.atEnd()) return in.fail("the end of the text");
            out.negative = true;
            return out;
        }
        if (word.len != 0 and !(std.ascii.eqlIgnoreCase(word, "and") and blanks(&in))) {
            in.at = word_at;
            return in.fail("a number, 'and' or 'ago'");
        }
        if (fraction != null) return in.fail("nothing after a fractional unit");
    }
}

/// `2h 30m`, or `2 hours, 30 minutes`.
pub const Style = enum { short, long };
/// A negative span's sign: `-2h`, or `2h ago`.
pub const Sign = enum { minus, ago };

/// How a span is written in words.
pub const Options = struct {
    style: Style = .short,
    sign: Sign = .minus,
};

/// The magnitudes of a span's units, largest first.
pub const Counts = [words.len]u128;

/// A span in words, every unit that is not zero in its own word; `0s` for none.
pub fn write(w: *Writer, negative: bool, counts: Counts, options: Options) Writer.Error!void {
    if (negative and options.sign == .minus) try w.writeByte('-');
    var any = false;
    for (words, counts) |word, count| {
        if (count == 0) continue;
        if (any) try w.writeAll(if (options.style == .long) ", " else " ");
        any = true;
        try unitWritten(w, word, count, options.style);
    }
    if (!any) try unitWritten(w, words[@backingInt(Unit.second)], 0, options.style);
    if (negative and options.sign == .ago) try w.writeAll(" ago");
}

fn unitWritten(w: *Writer, word: Word, count: u128, style: Style) Writer.Error!void {
    switch (style) {
        .short => try w.print("{d}{s}", .{ count, word.short }),
        .long => try w.print("{d} {s}", .{ count, if (count == 1) word.one else word.many }),
    }
}

/// The most bytes `write` writes for a span: each unit at its bound (ten digits for a year, month or week, then 12
/// for days, 13, 15, 16, 19, 22 and 25), a space and its plural, `, ` between ten of them, and ` ago`.
pub const max_len = blk: {
    var len: usize = 3 * 10 + 12 + 13 + 15 + 16 + 19 + 22 + 25;
    for (words) |word| len += " ".len + word.many.len;
    break :blk len + 9 * ", ".len + " ago".len;
};
