//! A day of a month with no year: Temporal's `PlainMonthDay` (a birthday, a feast). February 29 is one,
//! and what it means in a common year is said where a year is given it. It has no arithmetic: without a
//! year, a month has no length.
const MonthDay = @This();
const std = @import("std");
const aegis = @import("aegis");
const units = @import("units.zig");
const calendar = @import("calendar.zig");
const Date = @import("Date.zig");
const reading = @import("text/iso.zig");

month: units.Month,
day: units.Day,

pub const RangeError = units.RangeError;

/// Any leap year: the months at their longest.
const leap_year = 2000;

/// The month and day, the day one the month has in some year.
pub fn init(month: u8, day: u8) RangeError!MonthDay {
    const out: MonthDay = .{ .month = try .init(month), .day = try .init(day) };
    if (day > calendar.daysInMonth(leap_year, month)) return error.OutOfRange;
    return out;
}

/// A date's month and day.
pub fn of(d: Date) MonthDay {
    return .{ .month = d.month, .day = d.day };
}

/// The date in `year`. February 29 in a common year is February 28 under `.constrain` and refused under
/// `.reject`.
pub fn inYear(md: MonthDay, year: i16, overflow: units.Overflow) RangeError!Date {
    const y: units.Year = try .init(year);
    const last: units.Day = units.Day.init(@intCast(calendar.daysInMonth(y.widen(i32), md.month.widen(u32)))) catch aegis.assert.never("a month has 28 to 31 days");
    const missing = md.day.compare(last) == .gt;
    if (missing and overflow == .reject) return error.OutOfRange;
    return Date.init(year, md.month.raw(), if (missing) last.raw() else md.day.raw());
}

pub fn order(a: MonthDay, b: MonthDay) std.math.Order {
    const by_month = a.month.compare(b.month);
    return if (by_month != .eq) by_month else a.day.compare(b.day);
}

pub fn eql(a: MonthDay, b: MonthDay) bool {
    return a.order(b) == .eq;
}

/// The bytes `format` writes.
pub const max_text_len = 5;

/// The month and day read and written as text by a format that honors the declaration, through `parse` and
/// `format`; text past `max_len` is refused unread: `--11-13`, the longest spelling of one alone.
pub const text_form = .{ .max_len = "--11-13".len };

/// `11-13`, as Temporal writes it.
pub fn format(md: MonthDay, w: *std.Io.Writer) std.Io.Writer.Error!void {
    return w.print("{d:0>2}-{d:0>2}", .{ md.month.raw(), md.day.raw() });
}

/// `fromText` with its defaults: the text-form contract's reading.
pub fn parse(text: []const u8) reading.ParseError!MonthDay {
    return fromText(text, .{});
}

/// A month and day (`11-13`, `--11-13`, `1113`, or a date whose month and day are taken): Temporal's
/// `PlainMonthDay.from`.
pub fn fromText(text: []const u8, options: reading.Options) reading.ParseError!MonthDay {
    const read = try reading.monthDay(text, options);
    return init(read.month, read.day) catch aegis.assert.never("the reader checked the month and day");
}
