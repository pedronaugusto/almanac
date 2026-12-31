//! Mail's dates (RFC 5322 §3.3), as in `Date: Fri, 21 Nov 1997 09:55:06 -0600`: written in that form, and read in
//! it and in the obsolete ones §4.3 says a reader must still take: comments and folded lines between
//! any two parts, years of two and three digits, and zones by name.
//!
//! A mail date's zone may say that it is not known where the time was local: `-0000`, a military letter or a
//! name the RFC does not list. The time is then UTC and `Stamp.offset` null.
const std = @import("std");
const aegis = @import("aegis");
const units = @import("../units.zig");
const arithmetic = @import("../arithmetic.zig");
const rounding = @import("../round.zig");
const instant = @import("../instant.zig");
const Cursor = @import("Cursor.zig");
const Names = @import("Names.zig");
const writing = @import("../pattern/write.zig");
const reading = @import("../pattern/read.zig");
const Offset = units.Offset;
const Timestamp = instant.Timestamp;

pub const ParseError = Cursor.ParseError;
pub const Diagnostics = Cursor.Diagnostics;

/// What a mail date says: when, and how far the writer's clock was from UTC.
pub const Stamp = struct {
    timestamp: Timestamp,
    /// Null for `-0000`: the time is UTC, and says nothing of the writer's zone.
    offset: ?Offset,
};

/// How a mail date is read.
pub const Options = struct {
    /// A weekday that is not the date's: refused, or passed over.
    weekday: reading.Weekday = .check,
    /// Written where the text is refused, during the call only.
    diagnostics: ?*Diagnostics = null,
};

/// The bytes `write` writes.
pub const text_len = "Fri, 21 Nov 1997 09:55:06 -0600".len;

/// Any real instant as a mail date at `offset`, or `-0000` where that is null. The second is rounded down, and the
/// offset to its minute, the wall clock with it, so the date still names the same second. A year before 1900, or
/// past 9999, is `OutOfRange`: the form has no such year.
pub fn write(w: *std.Io.Writer, at: anytype, offset: ?Offset) (std.Io.Writer.Error || units.RangeError)!void {
    const known = offset orelse Offset.utc;
    const to_minute = try rounding.toIncrementNs(known.nanoseconds(), arithmetic.length(.minute), .half_expand);
    const seconds = to_minute.convert(.second, i32, .exact) catch aegis.assert.never("an offset rounded to the minute is whole seconds of an i32");
    const parts: writing.Parts = try .ofInstant(try instant.timestamp(at), try .init(seconds.raw()));
    if (parts.date.year.compare(.literal(1900)) == .lt) return error.OutOfRange;
    try writing.write(w, "%a, %d %b %Y %H:%M:%S ", &parts, &.english);
    return if (offset == null) w.writeAll("-0000") else writing.write(w, "%z", &parts, &.english);
}

/// The date a header's body holds, white space and comments around it passed over.
pub fn read(text: []const u8, options: Options) ParseError!Stamp {
    var in: Cursor = .init(text, options.diagnostics);
    var fields: reading.Fields = .{};
    try gap(&in);
    if (!in.isDigit(0)) {
        fields.set(.weekday, @as(i64, try reading.name(&in, &Names.english.weekdays_short)) + 1);
        try gap(&in);
        if (!in.eat(',')) return in.fail("',' after the weekday");
        try gap(&in);
    }
    fields.set(.day, try number(&in, 1, 1, 31, "a day from 1 to 31"));
    try gap(&in);
    fields.set(.month, @as(i64, try reading.name(&in, &Names.english.months_short)) + 1);
    try gap(&in);
    fields.set(.year, try year(&in));
    try gap(&in);
    fields.set(.hour, try number(&in, 2, 0, 23, "an hour from 00 to 23"));
    try colon(&in);
    fields.set(.minute, try number(&in, 2, 0, 59, "a minute from 00 to 59"));
    var spaced = try gapHere(&in);
    if (in.eat(':')) {
        try gap(&in);
        // A leap second is read as :59, as everywhere in almanac.
        fields.set(.second, @min(try number(&in, 2, 0, 60, "a second from 00 to 60"), 59));
        spaced = try gapHere(&in);
    }
    const offset = try zone(&in, spaced);
    try gap(&in);
    if (!in.atEnd()) return in.fail("the end of the text");
    if (offset) |known| fields.set(.offset, known.seconds.widen(i64));
    return .{ .timestamp = try reading.valueOf(Timestamp, &in, &fields, options.weekday), .offset = offset };
}

/// One or two digits, `least` of them at the least.
fn number(in: *Cursor, least: usize, low: u32, high: u32, expected: []const u8) ParseError!i64 {
    const start = in.at;
    const count: usize = if (least == 2 or in.isDigit(1)) 2 else 1;
    const value = try in.digits(count, expected);
    if (value >= low and value <= high) return value;
    in.at = start;
    return in.fail(expected);
}

fn colon(in: *Cursor) ParseError!void {
    try gap(in);
    if (!in.eat(':')) return in.fail("':' in the time");
    return gap(in);
}

/// RFC 5322 §4.3: two digits from 00 to 49 are 2000 to 2049; from 50 to 99, and any three digits, count from
/// 1900. With four digits or more the year is as written, from 1900 on (§3.3).
fn year(in: *Cursor) ParseError!i64 {
    const start = in.at;
    const written: i64 = try in.integer(u32);
    const value = switch (in.at - start) {
        1 => 0,
        2 => written + @as(i64, if (written < 50) 2000 else 1900),
        3 => written + 1900,
        else => written,
    };
    if (value >= 1900 and value <= 9999) return value;
    in.at = start;
    return in.fail("a year from 1900 to 9999");
}

/// The zones §4.3 gives a meaning, in hours from UTC.
const known_zones = [_]struct { []const u8, i32 }{
    .{ "UT", 0 },   .{ "GMT", 0 },
    .{ "EST", -5 }, .{ "EDT", -4 },
    .{ "CST", -6 }, .{ "CDT", -5 },
    .{ "MST", -7 }, .{ "MDT", -6 },
    .{ "PST", -8 }, .{ "PDT", -7 },
};

/// The offset, or null where the date says it is not known. The military letters "SHOULD all be considered
/// equivalent to "-0000"", since RFC 822 defined them the wrong way round, `Z` with them, and so any
/// other name whose meaning is not known (§4.3); `J` is no military zone.
fn zone(in: *Cursor, spaced: bool) ParseError!?Offset {
    const start = in.at;
    if (in.sign()) |sign| {
        if (!spaced) {
            in.at = start;
            return in.fail("white space before the zone");
        }
        const hours: i32 = @intCast(try in.digits(2, "a zone of four digits"));
        const minutes: i32 = @intCast(try in.digits(2, "a zone of four digits"));
        const seconds = 3600 * hours + 60 * minutes;
        if (minutes > 59) return noOffset(in, start);
        const offset = Offset.init(sign * seconds) catch return noOffset(in, start);
        return if (sign < 0 and seconds == 0) null else offset;
    }
    while (in.peek()) |byte| {
        if (!std.ascii.isAlphabetic(byte)) break;
        in.at += 1;
    }
    const written = in.bytes()[start..in.at];
    for (known_zones) |known| if (std.ascii.eqlIgnoreCase(known[0], written)) {
        return Offset.init(3600 * known[1]) catch aegis.assert.never("the RFC's zones are within a day of UTC");
    };
    if (written.len == 0 or std.ascii.eqlIgnoreCase(written, "J")) {
        in.at = start;
        return in.fail("a zone: '+0100', 'GMT'");
    }
    return null;
}

fn noOffset(in: *Cursor, start: usize) ParseError {
    in.at = start;
    return in.fail("a zone under 26 hours, its minutes under 60");
}

/// White space, folded lines and comments, or nothing.
fn gap(in: *Cursor) ParseError!void {
    _ = try gapHere(in);
}

/// `gap`, and whether there was any.
fn gapHere(in: *Cursor) ParseError!bool {
    const start = in.at;
    while (in.peek()) |byte| switch (byte) {
        ' ', '\t' => in.at += 1,
        '\r' => {
            // A line folds before white space alone: any other end of line ends the header.
            const next = in.rest();
            if (next.len < 3 or next[1] != '\n' or (next[2] != ' ' and next[2] != '\t')) return in.fail("a line folded before white space");
            in.at += 3;
        },
        '(' => try comment(in),
        else => break,
    };
    return in.at != start;
}

/// A comment, those inside it and quoted characters among it: counted, not nested in calls, so its depth is
/// the text's to choose.
fn comment(in: *Cursor) ParseError!void {
    const start = in.at;
    var depth: usize = 0;
    while (in.peek()) |byte| {
        in.at += 1;
        switch (byte) {
            '(' => depth += 1,
            ')' => {
                depth -= 1;
                if (depth == 0) return;
            },
            '\\' => if (in.atEnd()) break else {
                in.at += 1;
            },
            else => {},
        }
    }
    in.at = start;
    return in.fail("a comment that ends");
}
