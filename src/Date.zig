//! A civil date of the proleptic Gregorian calendar, -9999-01-01 to 9999-12-31: its fields ranged
//! and its day checked against its month when it is made.
const Date = @This();
const std = @import("std");
const aegis = @import("aegis");
const units = @import("units.zig");
const calendar = @import("calendar.zig");
const arithmetic = @import("arithmetic.zig");
const Span = @import("Span.zig");
const series = @import("series.zig");
const write = @import("text/write.zig");
const reading = @import("text/iso.zig");

year: units.Year,
month: units.Month,
day: units.Day,

pub const RangeError = units.RangeError;
pub const DifferenceError = units.DifferenceError;

/// The date, its day checked against its month (February 29 only in a leap year).
pub fn init(year: i16, month: u8, day: u8) RangeError!Date {
    const y: units.Year = try .init(year);
    const m: units.Month = try .init(month);
    const d: units.Day = try .init(day);
    if (day > calendar.daysInMonth(year, month)) return error.OutOfRange;
    return .{ .year = y, .month = m, .day = d };
}

/// The date `days` after 1970-01-01, within almanac's years.
pub fn fromDays(count: i32) RangeError!Date {
    if (count < calendar.min_days or count > calendar.max_days) return error.OutOfRange;
    const c = calendar.civilFromDays(count);
    // In range by the bounds above, and a date by the kernel.
    return .{
        .year = units.Year.init(@intCast(c.year)) catch aegis.assert.never("a day count within the bounds falls in almanac's years"),
        .month = units.Month.init(@intCast(c.month)) catch aegis.assert.never("the civil kernel's month is 1 to 12"),
        .day = units.Day.init(@intCast(c.day)) catch aegis.assert.never("the civil kernel's day is one of its month"),
    };
}

/// Days since 1970-01-01.
pub fn days(d: Date) i32 {
    return calendar.daysFromCivil(d.year.raw(), d.month.raw(), d.day.raw());
}

pub fn weekday(d: Date) units.Weekday {
    return @fromBackingInt(@intCast(calendar.weekday(d.days())));
}

/// The day of the year, from 1.
pub fn ordinal(d: Date) units.Ordinal {
    return units.Ordinal.init(@intCast(calendar.ordinal(d.year.raw(), d.month.raw(), d.day.raw()))) catch aegis.assert.never("a date's ordinal is 1 to 366");
}

pub const IsoWeek = struct { year: i32, week: units.Week };

/// ISO 8601's week date: the week-year (which may be the year before or after) and its week.
pub fn isoWeek(d: Date) IsoWeek {
    const w = calendar.isoWeek(d.days());
    return .{ .year = w.year, .week = units.Week.init(@intCast(w.week)) catch aegis.assert.never("an ISO week is 1 to 53") };
}

/// The date an ISO 8601 week date names (`2026-W46-5`), its week-year and week as `isoWeek` gives them.
/// Refused where the year has no such week: only some have a week 53.
pub fn fromIsoWeek(year: i32, week: u8, day: units.Weekday) RangeError!Date {
    const count = calendar.daysFromIsoWeek(year, week, @backingInt(day));
    if (count < calendar.min_days or count > calendar.max_days) return error.OutOfRange;
    const date = try fromDays(@intCast(count));
    const found = date.isoWeek();
    if (found.year != year or found.week.widen(u8) != week) return error.OutOfRange;
    return date;
}

/// The days from one weekday forward to another, 0 to 6.
fn daysForward(from: units.Weekday, to: units.Weekday) i32 {
    return @mod(@as(i32, @backingInt(to)) - @backingInt(from), 7);
}

/// The first date after `d` that falls on `day`: a week later where `d` itself does.
pub fn next(d: Date, day: units.Weekday) RangeError!Date {
    const ahead = daysForward(d.weekday(), day);
    return fromDays(d.days() + (if (ahead == 0) 7 else ahead));
}

/// `d` where it falls on `day`, or the first date after it that does.
pub fn nextOrSame(d: Date, day: units.Weekday) RangeError!Date {
    return fromDays(d.days() + daysForward(d.weekday(), day));
}

/// The last date before `d` that fell on `day`: a week earlier where `d` itself does.
pub fn previous(d: Date, day: units.Weekday) RangeError!Date {
    const back = daysForward(day, d.weekday());
    return fromDays(d.days() - (if (back == 0) 7 else back));
}

/// `d` where it falls on `day`, or the last date before it that did.
pub fn previousOrSame(d: Date, day: units.Weekday) RangeError!Date {
    return fromDays(d.days() - daysForward(day, d.weekday()));
}

pub fn isLeapYear(d: Date) bool {
    return calendar.isLeapYear(d.year.raw());
}

pub fn daysInMonth(d: Date) u8 {
    return @intCast(calendar.daysInMonth(d.year.raw(), d.month.raw()));
}

pub fn order(a: Date, b: Date) std.math.Order {
    return std.math.order(a.days(), b.days());
}

pub fn eql(a: Date, b: Date) bool {
    return a.days() == b.days();
}

/// The date as the arithmetic's record.
pub fn iso(d: Date) arithmetic.IsoDate {
    return .{ .year = d.year.raw(), .month = d.month.raw(), .day = d.day.raw() };
}

/// The date of a record inside almanac's range.
pub fn fromIso(i: arithmetic.IsoDate) Date {
    return fromDays(@intCast(i.epochDays())) catch aegis.assert.never("the record is of a date inside almanac's range");
}

/// The date as what gives a span's calendar units their lengths (Temporal's `relativeTo`).
pub fn relativeTo(d: Date) Span.RelativeTo {
    return .{ .date = d.iso() };
}

/// Temporal's `PlainDate.prototype.add`: the span's days and time as whole days (toward zero);
/// then years and months, the day regulated by `overflow` (January 31 plus a month is February's
/// last day, or refused); then weeks and days.
pub fn add(d: Date, span: Span, overflow: units.Overflow) RangeError!Date {
    const internal = try span.toInternalDays();
    const date: arithmetic.DateRec = .{
        .years = internal.date.years,
        .months = internal.date.months,
        .weeks = internal.date.weeks,
        .days = @intCast(internal.time.ratio(arithmetic.one_day) catch return error.OutOfRange),
    };
    return fromIso(try arithmetic.dateAdd(d.iso(), date, overflow));
}

pub fn subtract(d: Date, span: Span, overflow: units.Overflow) RangeError!Date {
    return d.add(span.negate(), overflow);
}

/// The dates `d`, `d` plus the span, `d` plus twice the span and so on, each reckoned from `d`.
pub const Series = series.Series(Date, units.Overflow, RangeError, series.constrained);

/// Repeats the date by `span`, forward or back: `jan31.every(month, .constrain)` is every month's last day
/// or 31st. Under `.reject` a month that has not the day is `OutOfRange` from `next`, which goes on past
/// it. A span of no length, or with hours or smaller, is `InvalidOptions`: a date does not move by them.
pub fn every(d: Date, span: Span, overflow: units.Overflow) DifferenceError!Series {
    const step = try span.toInternal();
    if (step.date.sign() == 0 or arithmetic.signOfNs(step.time) != 0) return error.InvalidOptions;
    return .{ .start = d, .step = step, .policy = overflow };
}

/// What a series asks: the date a span of date units from `d`, null past almanac's range, `OutOfRange` a
/// day its month lacks under `.reject`.
pub fn reach(d: Date, span: arithmetic.Internal, overflow: units.Overflow) RangeError!?Date {
    const constrained = arithmetic.dateAdd(d.iso(), span.date, .constrain) catch return null;
    if (overflow == .constrain) return fromIso(constrained);
    return fromIso(try arithmetic.dateAdd(d.iso(), span.date, .reject));
}

/// Temporal's `PlainDate.prototype.until`: the span from `d` to `other` in date units up to
/// `options.largest` (the day by default), each unit counted while the date reached does not pass
/// `other`, then rounded as the options say. `d.add(d.until(other))` is `other`.
pub fn until(d: Date, other: Date, options: units.Difference) DifferenceError!Span {
    return d.difference(.until, other, options);
}

/// Temporal's `PlainDate.prototype.since`: the difference `until` measures from `d` to `other`,
/// rounded with the mode negated, then negated. It is not `other.until(d)`: in 2023, from March 31
/// back to February 28 is a month, forward from February 28 to March 31 a month and three days.
pub fn since(d: Date, other: Date, options: units.Difference) DifferenceError!Span {
    return d.difference(.since, other, options);
}

fn difference(d: Date, operation: arithmetic.Operation, other: Date, options: units.Difference) DifferenceError!Span {
    const r = try arithmetic.differenceSettings(operation, options, true);
    if (d.eql(other)) return .zero;
    var result: arithmetic.Internal = .{ .date = arithmetic.dateUntil(d.iso(), other.iso(), r.largest) };
    if (r.smallest != .day or r.increment != 1) {
        const dest = (arithmetic.IsoDateTime{ .date = other.iso() }).epochNs();
        const origin: arithmetic.IsoDateTime = .{ .date = d.iso() };
        result = try arithmetic.roundRelative(result, origin.epochNs(), dest, origin, null, r);
    }
    const span = try Span.fromInternal(result, .day);
    return if (operation == .since) span.negate() else span;
}

/// The most bytes `format` writes (`+009999-12-31` is the widest: years outside 0000-9999 take six
/// digits and a sign).
pub const max_text_len = write.date_len;

/// The date read and written as text by a format that honors the declaration (strand's), through
/// `parse` and `format`; text past `max_len` is refused unread. No JSON Schema format: Schema's
/// `date` is RFC 3339's full-date, which covers only the years 0000 to 9999, and a date outside them
/// is ISO 8601's expanded form, so the format would not hold for every value.
pub const text_form = .{ .max_len = max_text_len };

/// ISO 8601's extended date, as RFC 3339 writes it: `2026-10-31`.
pub fn format(d: Date, w: *std.Io.Writer) std.Io.Writer.Error!void {
    return write.date(w, d.year.raw(), d.month.raw(), d.day.raw());
}

/// `fromText` with its defaults: the text-form contract's reading.
pub fn parse(text: []const u8) reading.ParseError!Date {
    return fromText(text, .{});
}

/// A calendar date (`2026-10-31`, `20261031`, or a date-time whose date is taken): Temporal's
/// `PlainDate.from`. `Z` is refused: a date with no zone names no instant.
pub fn fromText(text: []const u8, options: reading.Options) reading.ParseError!Date {
    const dt = try reading.dateTime(text, options);
    if (dt.offset != null and dt.offset.? == .z) return reading.refuse(options, text.len, "no 'Z' on a civil value");
    return fromCivil(dt.date);
}

/// A date the reader checked.
pub fn fromCivil(c: reading.CivilDate) Date {
    return init(c.year, c.month, c.day) catch aegis.assert.never("the reader checked the date");
}
