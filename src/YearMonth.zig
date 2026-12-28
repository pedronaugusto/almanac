//! A month of a year with no day: Temporal's `PlainYearMonth` (a card's expiry, a month's bill). What is
//! asked about a month as a whole is asked here: its first and last date, its nth weekday, a date in it.
const YearMonth = @This();
const std = @import("std");
const aegis = @import("aegis");
const units = @import("units.zig");
const calendar = @import("calendar.zig");
const arithmetic = @import("arithmetic.zig");
const Date = @import("Date.zig");
const Span = @import("Span.zig");
const write = @import("text/write.zig");
const reading = @import("text/iso.zig");

year: units.Year,
month: units.Month,

pub const RangeError = units.RangeError;
pub const DifferenceError = units.DifferenceError;

pub fn init(year: i16, month: u8) RangeError!YearMonth {
    return .{ .year = try .init(year), .month = try .init(month) };
}

/// The month a date falls in.
pub fn of(d: Date) YearMonth {
    return .{ .year = d.year, .month = d.month };
}

/// The month's date of that day, refused where the month has none.
pub fn date(ym: YearMonth, day: u8) RangeError!Date {
    return Date.init(ym.year.raw(), ym.month.raw(), day);
}

/// The month's first date.
pub fn first(ym: YearMonth) Date {
    return ym.date(1) catch aegis.assert.never("every month has a first day");
}

/// The month's last date.
pub fn last(ym: YearMonth) Date {
    return ym.date(ym.daysInMonth()) catch aegis.assert.never("a month has as many days as it has");
}

pub fn daysInMonth(ym: YearMonth) u8 {
    return @intCast(calendar.daysInMonth(ym.year.raw(), ym.month.raw()));
}

/// The month's `n`th date that falls on `day`: `nthWeekday(2, .tuesday)` its second Tuesday,
/// `nthWeekday(-1, .monday)` its last Monday. Refused where the month has no such date (a fifth it lacks,
/// or 0): never a date of the month beside it.
pub fn nthWeekday(ym: YearMonth, n: i8, day: units.Weekday) RangeError!Date {
    if (n == 0) return error.OutOfRange;
    // The first such date, or the last, and whole weeks from it.
    const nearest = if (n > 0) ym.first().nextOrSame(day) else ym.last().previousOrSame(day);
    const anchor = nearest catch aegis.assert.never("a month has each weekday within a week of either end");
    const weeks = @as(i32, n) - @as(i32, if (n > 0) 1 else -1);
    const wanted = anchor.day.widen(i32) + 7 * weeks;
    if (wanted < 1 or wanted > ym.daysInMonth()) return error.OutOfRange;
    return ym.date(@intCast(wanted));
}

/// Months since January of year 0.
fn index(ym: YearMonth) i32 {
    return 12 * ym.year.widen(i32) + ym.month.widen(i32) - 1;
}

pub fn order(a: YearMonth, b: YearMonth) std.math.Order {
    return std.math.order(a.index(), b.index());
}

pub fn eql(a: YearMonth, b: YearMonth) bool {
    return a.index() == b.index();
}

/// Temporal's `PlainYearMonth.prototype.add`: a span of years and months. One with weeks, days or time is
/// refused as `InvalidOptions`: a month with no day has no place to count them from.
pub fn add(ym: YearMonth, span: Span) DifferenceError!YearMonth {
    const by = try span.toInternal();
    if (by.date.weeks != 0 or by.date.days != 0 or arithmetic.signOfNs(by.time) != 0) return error.InvalidOptions;
    return of(Date.fromIso(try arithmetic.dateAdd(ym.first().iso(), by.date, .constrain)));
}

pub fn subtract(ym: YearMonth, span: Span) DifferenceError!YearMonth {
    return ym.add(span.negate());
}

/// Temporal's `PlainYearMonth.prototype.until`: the years and months from `ym` to `other` (months alone
/// where `options.largest` is the month), rounded as the options say. A unit below the month is refused.
pub fn until(ym: YearMonth, other: YearMonth, options: units.Difference) DifferenceError!Span {
    return ym.first().until(other.first(), try inMonths(options));
}

/// Temporal's `PlainYearMonth.prototype.since`: `until`'s difference from `ym` to `other`, rounded with
/// the mode negated, then negated.
pub fn since(ym: YearMonth, other: YearMonth, options: units.Difference) DifferenceError!Span {
    return ym.first().since(other.first(), try inMonths(options));
}

/// A year-month's options as those of a difference between first days.
fn inMonths(options: units.Difference) error{InvalidOptions}!units.Difference {
    const smallest = options.smallest orelse .month;
    const largest = options.largest orelse .year;
    for ([_]units.Unit{ smallest, largest }) |unit| if (unit != .year and unit != .month) return error.InvalidOptions;
    var out = options;
    out.largest = largest;
    out.smallest = smallest;
    // First days are whole months apart, so to one month there is nothing to round.
    if (smallest == .month and options.increment == 1) out.smallest = null;
    return out;
}

/// The most bytes `format` writes (`+009999-12`).
pub const max_text_len = write.year_month_len;

/// The year and month read and written as text by a format that honors the declaration, through `parse` and
/// `format`; text past `max_len` is refused unread.
pub const text_form = .{ .max_len = max_text_len };

/// ISO 8601's year and month: `2026-11`.
pub fn format(ym: YearMonth, w: *std.Io.Writer) std.Io.Writer.Error!void {
    return write.yearMonth(w, ym.year.raw(), ym.month.raw());
}

/// `fromText` with its defaults: the text-form contract's reading.
pub fn parse(text: []const u8) reading.ParseError!YearMonth {
    return fromText(text, .{});
}

/// A year and month (`2026-11`, `202611`, or a date whose year and month are taken): Temporal's
/// `PlainYearMonth.from`.
pub fn fromText(text: []const u8, options: reading.Options) reading.ParseError!YearMonth {
    const read = try reading.yearMonth(text, options);
    return init(read.year, read.month) catch aegis.assert.never("the reader checked the year and month");
}
