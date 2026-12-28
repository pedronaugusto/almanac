//! An instant in a zone: Temporal's `ZonedDateTime`. It holds the instant, the zone it is read in
//! (borrowed: the caller keeps the zone, or its `Database` handle, alive while the value is used)
//! and the offset in force there. Arithmetic follows Temporal: calendar units (days among them)
//! through the zone's wall clock, time units on the timeline.
const Zoned = @This();
const std = @import("std");
const aegis = @import("aegis");
const units = @import("units.zig");
const arithmetic = @import("arithmetic.zig");
const rounding = @import("round.zig");
const instant = @import("instant.zig");
const resolve = @import("resolve.zig");
const TimeZone = @import("TimeZone.zig");
const Span = @import("Span.zig");
const series = @import("series.zig");
const Date = @import("Date.zig");
const Time = @import("Time.zig");
const DateTime = @import("DateTime.zig");
const write = @import("text/write.zig");
const Offset = units.Offset;
const Unit = units.Unit;
const Timestamp = instant.Timestamp;

pub const RangeError = units.RangeError;
pub const DifferenceError = units.DifferenceError;
pub const ArithmeticError = units.ArithmeticError;
pub const ResolveError = resolve.ResolveError;
pub const OffsetError = resolve.OffsetError;

timestamp: Timestamp,
zone: *const TimeZone,
offset: Offset,

const Epoch = arithmetic.Epoch;

/// The instant in `zone`, refused where its wall clock there falls outside almanac's calendar.
pub fn init(at: anytype, zone: *const TimeZone) RangeError!Zoned {
    return fromNanoseconds(try instant.inside(at), zone);
}

fn fromNanoseconds(at: Epoch, zone: *const TimeZone) RangeError!Zoned {
    const t = try instant.timestamp(try resolve.checked(at));
    const offset = try zone.offsetAt(t);
    _ = try instant.toDateTime(t, offset);
    return .{ .timestamp = t, .zone = zone, .offset = offset };
}

/// The civil date and time in `zone`, resolved by `disambiguation` where the zone skips or repeats it.
pub fn fromDateTime(dt: DateTime, zone: *const TimeZone, disambiguation: units.Disambiguation) ResolveError!Zoned {
    return fromNanoseconds(try resolve.resolve(zone, dt, disambiguation), zone);
}

/// The civil date and time written with an offset, in `zone`, the written offset weighed against
/// the zone's by `conflict` (`resolve.resolveWithOffset`).
pub fn fromDateTimeOffset(dt: DateTime, offset: Offset, zone: *const TimeZone, conflict: units.OffsetConflict, disambiguation: units.Disambiguation) OffsetError!Zoned {
    return fromNanoseconds(try resolve.resolveWithOffset(zone, dt, offset, conflict, disambiguation, false), zone);
}

/// The instant on the wide timeline the arithmetic works on.
fn epoch(z: Zoned) Epoch {
    return .fromSinceEpoch(z.timestamp.sinceEpoch().convert(.nanosecond, i128, .exact));
}

/// The wall clock: the civil date and time in the zone.
pub fn dateTime(z: Zoned) DateTime {
    // Checked when the value was made.
    return instant.toDateTime(z.timestamp, z.offset) catch aegis.assert.never("checked when the value was made");
}

/// The offset, daylight saving and abbreviation in force.
pub fn info(z: Zoned) TimeZone.Info {
    return z.zone.infoAt(z.timestamp) catch aegis.assert.never("the zone answered for this instant when the value was made");
}

pub fn order(a: Zoned, b: Zoned) std.math.Order {
    return a.timestamp.compare(b.timestamp);
}

/// The same instant and an equal zone.
pub fn eql(a: Zoned, b: Zoned) bool {
    return a.timestamp.eql(b.timestamp) and sameZone(a.zone, b.zone);
}

/// Temporal's TimeZoneEquals: the same zone value, the same IANA name, or two nameless zones of the
/// same rules (two `+01:00` zones are one zone).
fn sameZone(a: *const TimeZone, b: *const TimeZone) bool {
    if (a == b) return true;
    if (a.name()) |an| {
        const bn = b.name() orelse return false;
        return std.mem.eql(u8, an, bn);
    }
    if (b.name() != null) return false;
    if (a.types.len != b.types.len) return false;
    for (a.types, b.types) |x, y| if (!std.meta.eql(x, y)) return false;
    return std.meta.eql(a.initial, b.initial) and std.meta.eql(a.footer, b.footer) and
        std.mem.eql(i64, a.transitions, b.transitions) and std.mem.eql(u8, a.kinds, b.kinds);
}

fn wallClockOf(context: *const anyopaque, at: Epoch) RangeError!arithmetic.IsoDateTime {
    const zone: *const TimeZone = @ptrCast(@alignCast(context));
    const local = (at.add(zone.offsetAtNanoseconds(at).nanoseconds()) catch return error.OutOfRange).sinceEpoch();
    const days = local.ratioFloor(arithmetic.one_day) catch aegis.assert.never("a day has some length");
    if (days < std.math.minInt(i64) or days > std.math.maxInt(i64) or !arithmetic.inRange(@intCast(days))) return error.OutOfRange;
    return .{ .date = arithmetic.fromEpochDays(@intCast(days)), .time = local.mod(arithmetic.one_day) catch aegis.assert.never("a day has some length") };
}

fn instantOf(context: *const anyopaque, dt: arithmetic.IsoDateTime) RangeError!Epoch {
    const zone: *const TimeZone = @ptrCast(@alignCast(context));
    return resolve.resolveWallClock(zone, dt.epochNs(), .compatible) catch |err| switch (err) {
        error.OutOfRange => error.OutOfRange,
        error.Skipped, error.Ambiguous => aegis.assert.never("compatible refuses neither a gap nor a fold"),
    };
}

fn hooks(zone: *const TimeZone) arithmetic.Zone {
    return .{ .context = zone, .wall_clock = wallClockOf, .instant_of = instantOf };
}

/// The value as what gives a span's calendar units their lengths (Temporal's `relativeTo`): days
/// as the zone makes them, 23 or 25 hours across a change of offset.
pub fn relativeTo(z: Zoned) Span.RelativeTo {
    return .{ .zoned = .{ .ns = z.epoch(), .zone = hooks(z.zone) } };
}

/// Temporal's `ZonedDateTime.prototype.add`: years, months, weeks and days added to the wall clock
/// (the day regulated by `overflow`) and resolved `.compatible`, then hours and smaller on the
/// timeline.
pub fn add(z: Zoned, span: Span, overflow: units.Overflow) ArithmeticError!Zoned {
    const reached = try arithmetic.zonedAdd(hooks(z.zone), z.epoch(), try span.toInternal(), overflow);
    return fromNanoseconds(reached, z.zone);
}

pub fn subtract(z: Zoned, span: Span, overflow: units.Overflow) ArithmeticError!Zoned {
    return z.add(span.negate(), overflow);
}

/// What a repeated zoned value does where a member has no plain place: a day its month lacks, and a wall
/// clock its zone skips or repeats.
pub const Repeat = struct {
    overflow: units.Overflow,
    disambiguation: units.Disambiguation,

    fn settled(policy: Repeat) Repeat {
        return .{
            .overflow = .constrain,
            .disambiguation = if (policy.disambiguation == .reject) .compatible else policy.disambiguation,
        };
    }
};

/// `z`, `z` plus the span, `z` plus twice the span and so on, each reckoned from `z`.
pub const Series = series.Series(Zoned, Repeat, ResolveError, Repeat.settled);

/// Repeats the value by `span`, forward or back. Days and larger units keep the wall clock, so nine
/// o'clock every day is nine o'clock across a change of the clocks, and `disambiguation` says what
/// becomes of a time the zone skips or repeats; hours and smaller are lengths on the timeline. A member
/// refused (`.reject`) is an error from `next` (`OutOfRange` a day its month lacks, `Skipped`, `Ambiguous`),
/// which goes on past it. A span of no length is `InvalidOptions`.
pub fn every(z: Zoned, span: Span, overflow: units.Overflow, disambiguation: units.Disambiguation) DifferenceError!Series {
    const step = try span.toInternal();
    if (step.sign() == 0) return error.InvalidOptions;
    return .{ .start = z, .step = step, .policy = .{ .overflow = overflow, .disambiguation = disambiguation } };
}

/// What a series asks: the value a span from `z`, null past almanac's range, the policy's refusals as
/// errors.
pub fn reach(z: Zoned, span: arithmetic.Internal, policy: Repeat) ResolveError!?Zoned {
    // The start is the instant it is, in a fold's second hour too.
    var at = z.epoch();
    if (span.date.sign() != 0) {
        const wall = z.dateTime();
        const date = try wall.date.reach(span, policy.overflow) orelse return null;
        at = resolve.resolve(z.zone, .{ .date = date, .time = wall.time }, policy.disambiguation) catch |err| switch (err) {
            error.OutOfRange => return null,
            error.Skipped, error.Ambiguous => |refused| return refused,
        };
    }
    const reached = at.add(span.time) catch return null;
    return fromNanoseconds(reached, z.zone) catch null;
}

/// Temporal's `ZonedDateTime.prototype.until`: up to `options.largest` (the hour by default). In
/// time units it is the instants' difference; in date units, whole days by the wall clock in the
/// zone the two share (refused as `InvalidOptions` where the zones differ), then the time left.
pub fn until(z: Zoned, other: Zoned, options: units.Difference) DifferenceError!Span {
    return z.difference(.until, other, options);
}

/// Temporal's `ZonedDateTime.prototype.since`: `until`'s difference, rounded with the mode
/// negated, then negated.
pub fn since(z: Zoned, other: Zoned, options: units.Difference) DifferenceError!Span {
    return z.difference(.since, other, options);
}

fn difference(z: Zoned, operation: arithmetic.Operation, other: Zoned, options: units.Difference) DifferenceError!Span {
    var o = options;
    if (o.largest == null) o.largest = arithmetic.larger(.hour, o.smallest orelse .nanosecond);
    const r = try arithmetic.differenceSettings(operation, o, false);
    if (!arithmetic.isDate(r.largest)) {
        return if (operation == .until) instant.until(z.timestamp, other.timestamp, o) else instant.since(z.timestamp, other.timestamp, o);
    }
    if (!sameZone(z.zone, other.zone)) return error.InvalidOptions;
    if (z.timestamp.eql(other.timestamp)) return .zero;
    const result = try arithmetic.zonedUntilRounded(hooks(z.zone), z.epoch(), other.epoch(), r);
    const span = try Span.fromInternal(result, .hour);
    return if (operation == .since) span.negate() else span;
}

pub const Round = struct {
    /// The day or a time unit.
    smallest: Unit,
    /// For a time unit, a divisor of the unit above, less than it; for the day, 1.
    increment: u32 = 1,
    mode: units.RoundingMode = .half_expand,
};

/// Temporal's `ZonedDateTime.prototype.round`: to the day by the day's own length in the zone
/// (from its start to where it ends after the value), or a time unit by the wall clock, resolved
/// again keeping the offset where it still applies. Rounded to the day, a value is the start of its
/// own date or the next midnight after it, also where the zone, past midnight, went back to the
/// date before.
pub fn round(z: Zoned, options: Round) DifferenceError!Zoned {
    if (arithmetic.isCalendar(options.smallest)) return error.InvalidOptions;
    if (options.smallest == .day) {
        if (options.increment != 1) return error.InvalidOptions;
    } else try arithmetic.checkIncrement(options.increment, options.smallest);
    if (options.smallest == .nanosecond and options.increment == 1) return z;
    const dt = z.dateTime();
    if (options.smallest == .day) {
        const start = try resolve.startOfDay(z.zone, dt.date);
        const end = try z.endOfDay(dt.date);
        // A zone's file may skip a date and go back to it later: the value then precedes the
        // date's first midnight, and has no day to round in. No real zone's does.
        if (start.compare(z.epoch()) == .gt) return error.OutOfRange;
        const into_day = start.durationTo(z.epoch()) catch return error.OutOfRange;
        const day_length = start.durationTo(end) catch return error.OutOfRange;
        const rounded = try rounding.toIncrementAsIfPositiveNs(into_day, day_length, options.mode);
        return fromNanoseconds(start.add(rounded) catch return error.OutOfRange, z.zone);
    }
    const time = try rounding.toIncrementNs(dt.time.sinceMidnight(), arithmetic.lengthOf(options.smallest, options.increment), options.mode);
    const carry = time.ratioFloor(arithmetic.one_day) catch aegis.assert.never("a day has some length");
    const days = dt.date.days() + @as(i32, @intCast(carry));
    const rounded: DateTime = .{
        .date = Date.fromDays(days) catch return error.OutOfRange,
        .time = Time.wrapped(time),
    };
    const ns = resolve.resolveWithOffset(z.zone, rounded, z.offset, .prefer, .compatible, false) catch |err| switch (err) {
        error.OutOfRange => return error.OutOfRange,
        error.Skipped, error.Ambiguous, error.OffsetConflict => aegis.assert.never("compatible refuses neither a gap nor a fold, and prefer no offset"),
    };
    return fromNanoseconds(ns, z.zone);
}

/// Where the value's day, `date`, ends after the value: the first instant of the next date. Where
/// the zone had reached that date and went back over midnight to the value's own, the value is past
/// the next date's first midnight, and its day ends at the one that comes after it.
fn endOfDay(z: Zoned, date: Date) RangeError!Epoch {
    const next = Date.fromDays(date.days() + 1) catch return error.OutOfRange;
    const first = try resolve.startOfDay(z.zone, next);
    if (first.compare(z.epoch()) == .gt) return first;
    const midnights = z.zone.candidatesAt(resolve.wallClock(.{ .date = next }));
    for (midnights.slice()) |midnight| if (midnight.compare(z.epoch()) == .gt) return resolve.checked(midnight);
    // The zone goes back over midnight and then skips it: no real zone's file says so.
    return error.OutOfRange;
}

/// The first instant of the value's date in its zone (midnight, or where the zone skips midnight,
/// the instant it skips to).
pub fn startOfDay(z: Zoned) RangeError!Zoned {
    return fromNanoseconds(try resolve.startOfDay(z.zone, z.dateTime().date), z.zone);
}

/// The length of the value's day in its zone, in hours (23 or 25 across a change of offset).
pub fn hoursInDay(z: Zoned) RangeError!Span {
    const date = z.dateTime().date;
    const start = try resolve.startOfDay(z.zone, date);
    const end = try resolve.startOfDay(z.zone, Date.fromDays(date.days() + 1) catch return error.OutOfRange);
    return Span.fromInternal(.{ .time = start.durationTo(end) catch return error.OutOfRange }, .hour);
}

/// The most bytes `format` writes: the date and time, an offset, and a bracketed zone name of up to
/// 255 bytes.
pub const max_text_len = DateTime.max_text_len + 6 + 2 + 255;

/// RFC 9557's form, as Temporal writes it: `2026-10-31T09:00:00+00:00[Europe/Lisbon]`, the offset
/// rounded to the minute, then the zone's IANA name, or a fixed zone's offset. A zone with neither
/// (a POSIX string) has no annotation RFC 9557 can write, so none is written.
pub fn format(z: Zoned, w: *std.Io.Writer) std.Io.Writer.Error!void {
    try z.dateTime().format(w);
    const to_minute = rounding.toIncrementNs(z.offset.nanoseconds(), arithmetic.length(.minute), .half_expand) catch aegis.assert.never("an offset rounds to a minute inside an i128");
    const seconds = (to_minute.convert(.second, i32, .exact) catch aegis.assert.never("an offset rounded to the minute is whole seconds of an i32")).raw();
    try write.offset(w, seconds);
    if (z.zone.name()) |n| {
        try w.print("[{s}]", .{n});
    } else if (z.zone.transitions.len == 0 and z.zone.footer == null) {
        try w.writeByte('[');
        try write.offset(w, seconds);
        try w.writeByte(']');
    }
}
