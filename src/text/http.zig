//! HTTP's dates (RFC 9110 §5.6.7): one form written, `Sun, 06 Nov 1994 08:49:37 GMT`, and three read,
//! since a recipient must accept the two obsolete ones too: RFC 850's with its two-digit year
//! (`Sunday, 06-Nov-94 08:49:37 GMT`) and C's `asctime` (`Sun Nov  6 08:49:37 1994`). All are UTC.
const std = @import("std");
const aegis = @import("aegis");
const units = @import("../units.zig");
const instant = @import("../instant.zig");
const DateTime = @import("../DateTime.zig");
const Span = @import("../Span.zig");
const Cursor = @import("Cursor.zig");
const writing = @import("../pattern/write.zig");
const reading = @import("../pattern/read.zig");
const Timestamp = instant.Timestamp;

pub const ParseError = Cursor.ParseError;
pub const Diagnostics = Cursor.Diagnostics;

/// How an HTTP date is read.
pub const Options = struct {
    /// A weekday that is not the date's: refused, or passed over.
    weekday: reading.Weekday = .check,
    /// Written where the text is refused, during the call only.
    diagnostics: ?*Diagnostics = null,
};

const imf_fixdate = "%a, %d %b %Y %H:%M:%S GMT";
const rfc850_date = "%A, %d-%b-%y %H:%M:%S GMT";
const asctime_date = "%a %b %e %H:%M:%S %Y";

/// The bytes `write` writes.
pub const text_len = "Sun, 06 Nov 1994 08:49:37 GMT".len;

/// Any real instant as an HTTP date, its second rounded down. The form has four digits for the year, so an
/// instant outside the years 0 to 9999 is `OutOfRange`.
pub fn write(w: *std.Io.Writer, at: anytype) (std.Io.Writer.Error || units.RangeError)!void {
    const parts: writing.Parts = try .ofInstant(try instant.timestamp(at), .utc);
    if (parts.date.year.compare(.literal(0)) == .lt) return error.OutOfRange;
    return writing.write(w, imf_fixdate, &parts, &.english);
}

/// The instant an HTTP date names, in any of the three forms. Names and `GMT` are read in any case, as RFC
/// 9111 §4.2 asks of a cache. `now` settles the obsolete form's two-digit year: a date that would be more than
/// 50 years ahead of it is the most recent year past with those digits (RFC 9110 §5.6.7).
pub fn read(text: []const u8, now: Timestamp, options: Options) ParseError!Timestamp {
    var in: Cursor = .init(text, options.diagnostics);
    // The byte after a short weekday tells the forms apart.
    const after: u8 = if (text.len > 3) text[3] else return in.fail("an HTTP date");
    const pattern = switch (after) {
        ',' => imf_fixdate,
        ' ' => asctime_date,
        else => rfc850_date,
    };
    var fields = try reading.read(&in, pattern, .{ .any_case = true });
    if (fields.get(.year_of_century)) |digits| fields.set(.year, try yearNear(&in, &fields, digits, now));
    return reading.valueOf(Timestamp, &in, &fields, options.weekday);
}

/// The last year with these two digits in which the date is not more than 50 years after `now`.
fn yearNear(in: *const Cursor, fields: *const reading.Fields, digits: i64, now: Timestamp) ParseError!i64 {
    const present = instant.toDateTime(now, .utc) catch return in.fail("a date near a present in almanac's range");
    const last = present.date.year.widen(i64) + 50;
    const year = last - @mod(last - digits, 100);
    if (year > 9999) return year - 100;
    if (year != last) return year;
    // In the fiftieth year itself, the day and the time decide.
    const limit = present.add(fifty_years, .constrain) catch aegis.assert.never("the fiftieth year is in almanac's range");
    var ahead = fields.*;
    ahead.set(.year, year);
    // February 29 where that year has none can only be the past year's.
    const date = ahead.date(&.init("", null)) catch return year - 100;
    const named: DateTime = .{ .date = date, .time = ahead.time() };
    return if (named.order(limit) == .gt) year - 100 else year;
}

const fifty_years: Span = Span.fromSigned(.{ .years = 50 }) catch aegis.assert.never("fifty years are within a span's bounds");
