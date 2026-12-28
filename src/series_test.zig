//! Repeating dates: every member reckoned from the start, a month's end kept, what the caller chose at a day
//! a month lacks and at a wall clock a zone skips or repeats, the calendar's edges, and skipping ahead
//! against walking there.
const std = @import("std");
const shakedown = @import("shakedown");
const almanac = @import("almanac.zig");
const zoneinfo = @import("zoneinfo");
const Date = almanac.Date;
const DateTime = almanac.DateTime;
const Span = almanac.Span;
const TimeZone = almanac.TimeZone;
const Zoned = almanac.Zoned;
const testing = std.testing;

fn date(y: i16, m: u8, d: u8) Date {
    return Date.init(y, m, d) catch unreachable; // unreachable: every test names a date of the calendar
}

fn at(y: i16, mo: u8, d: u8, h: u8, mi: u8) DateTime {
    return .{ .date = date(y, mo, d), .time = almanac.Time.init(h, mi, 0, 0) catch unreachable }; // unreachable: every test names a time of day
}

fn span(fields: Span.Signed) Span {
    return Span.fromSigned(fields) catch unreachable; // unreachable: every test names a span within the bounds
}

test "dates by months keep the month's end, reckoned from the start" {
    const month = span(.{ .months = 1 });
    var ends = try date(2026, 1, 31).every(month, .constrain);
    for ([_]Date{ date(2026, 1, 31), date(2026, 2, 28), date(2026, 3, 31), date(2026, 4, 30), date(2026, 5, 31) }) |want| {
        try testing.expect((try ends.next()).?.eql(want));
    }
    // Refused, a month without the day is one error, and the series goes on.
    var days = try date(2026, 1, 31).every(month, .reject);
    try testing.expect((try days.next()).?.eql(date(2026, 1, 31)));
    try testing.expectError(error.OutOfRange, days.next());
    try testing.expect((try days.next()).?.eql(date(2026, 3, 31)));
    try testing.expectError(error.OutOfRange, days.next());
    try testing.expect((try days.next()).?.eql(date(2026, 5, 31)));
    // Backward.
    var back = try date(2026, 3, 31).every(month.negate(), .constrain);
    for ([_]Date{ date(2026, 3, 31), date(2026, 2, 28), date(2026, 1, 31), date(2025, 12, 31) }) |want| {
        try testing.expect((try back.next()).?.eql(want));
    }
    // February 29 by years comes back on the 29th in each leap year.
    var leap = try date(2024, 2, 29).every(span(.{ .years = 1 }), .constrain);
    for ([_]Date{ date(2024, 2, 29), date(2025, 2, 28), date(2026, 2, 28), date(2027, 2, 28), date(2028, 2, 29) }) |want| {
        try testing.expect((try leap.next()).?.eql(want));
    }
}

test "a series ends at the calendar's edge, whatever the policy, and stays ended" {
    for ([_]almanac.Overflow{ .constrain, .reject }) |overflow| {
        var last = try date(9999, 12, 30).every(span(.{ .days = 1 }), overflow);
        try testing.expect((try last.next()).?.eql(date(9999, 12, 30)));
        try testing.expect((try last.next()).?.eql(date(9999, 12, 31)));
        for (0..3) |_| try testing.expectEqual(null, try last.next());
        var first = try date(-9999, 1, 2).every(span(.{ .days = -1 }), overflow);
        try testing.expect((try first.next()).?.eql(date(-9999, 1, 2)));
        try testing.expect((try first.next()).?.eql(date(-9999, 1, 1)));
        try testing.expectEqual(null, try first.next());
        // The longest spans leave at the first step.
        var far = try date(2026, 1, 1).every(span(.{ .years = std.math.maxInt(u32) }), overflow);
        _ = try far.next();
        try testing.expectEqual(null, try far.next());
    }
}

test "a span that does not move is refused, and one of hours for a date" {
    try testing.expectError(error.InvalidOptions, date(2026, 1, 1).every(.zero, .constrain));
    try testing.expectError(error.InvalidOptions, date(2026, 1, 1).every(span(.{ .hours = 48 }), .constrain));
    try testing.expectError(error.InvalidOptions, date(2026, 1, 1).every(span(.{ .days = 1, .hours = 1 }), .constrain));
    try testing.expectError(error.InvalidOptions, at(2026, 1, 1, 0, 0).every(.zero, .constrain));
    const zoned = try Zoned.fromDateTime(at(2026, 1, 1, 0, 0), &TimeZone.utc, .reject);
    try testing.expectError(error.InvalidOptions, zoned.every(.zero, .constrain, .compatible));
}

test "dates and times by hours, and by a month and hours" {
    var hours = try at(2026, 1, 1, 12, 0).every(span(.{ .hours = 36 }), .constrain);
    for ([_]DateTime{ at(2026, 1, 1, 12, 0), at(2026, 1, 3, 0, 0), at(2026, 1, 4, 12, 0), at(2026, 1, 6, 0, 0) }) |want| {
        try testing.expect((try hours.next()).?.eql(want));
    }
    // January 31, 20:00 and twice a month and six hours: twelve hours carry a day, so March 31 and a day.
    var mixed = try at(2026, 1, 31, 20, 0).every(span(.{ .months = 1, .hours = 6 }), .constrain);
    for ([_]DateTime{ at(2026, 1, 31, 20, 0), at(2026, 3, 1, 2, 0), at(2026, 4, 1, 8, 0) }) |want| {
        try testing.expect((try mixed.next()).?.eql(want));
    }
}

fn expectSeries(start: Zoned, every: Span, disambiguation: almanac.Disambiguation, want: []const almanac.ResolveError!Zoned) !void {
    var it = try start.every(every, .constrain, disambiguation);
    for (want) |expected| {
        if (expected) |value| {
            try testing.expect((try it.next()).?.eql(value));
        } else |err| try testing.expectError(err, it.next());
    }
}

test "days in a zone keep the wall clock, and the caller says what a gap and a fold become" {
    var ny = try TimeZone.fromTzif(testing.allocator, zoneinfo.America_New_York, "America/New_York");
    defer ny.free();
    const day = span(.{ .days = 1 });
    // On March 10, 2024 New York goes from 02:00 to 03:00.
    const before = try Zoned.fromDateTime(at(2024, 3, 9, 2, 30), &ny, .reject);
    const after = try Zoned.fromDateTime(at(2024, 3, 11, 2, 30), &ny, .reject);
    try expectSeries(before, day, .compatible, &.{ before, try Zoned.fromDateTime(at(2024, 3, 10, 3, 30), &ny, .reject), after });
    try expectSeries(before, day, .later, &.{ before, try Zoned.fromDateTime(at(2024, 3, 10, 3, 30), &ny, .reject), after });
    try expectSeries(before, day, .earlier, &.{ before, try Zoned.fromDateTime(at(2024, 3, 10, 1, 30), &ny, .reject), after });
    try expectSeries(before, day, .reject, &.{ before, error.Skipped, after });
    // On November 3, 2024 it goes from 02:00 back to 01:00: 01:30 is at 05:30Z and again at 06:30Z.
    const eve = try Zoned.fromDateTime(at(2024, 11, 2, 1, 30), &ny, .reject);
    const first = try Zoned.init(try almanac.instant.fromDateTime(at(2024, 11, 3, 5, 30), .utc), &ny);
    const second = try Zoned.init(try almanac.instant.fromDateTime(at(2024, 11, 3, 6, 30), .utc), &ny);
    const morrow = try Zoned.fromDateTime(at(2024, 11, 4, 1, 30), &ny, .reject);
    try expectSeries(eve, day, .compatible, &.{ eve, first, morrow });
    try expectSeries(eve, day, .earlier, &.{ eve, first, morrow });
    try expectSeries(eve, day, .later, &.{ eve, second, morrow });
    try expectSeries(eve, day, .reject, &.{ eve, error.Ambiguous, morrow });
    // A start in the repeated hour is the instant it is, not the hour's first.
    try expectSeries(second, day, .compatible, &.{ second, morrow });
    // Hours are lengths: they pass through the repeated hour twice.
    const hour = span(.{ .hours = 1 });
    try expectSeries(first, hour, .reject, &.{ first, second, try Zoned.fromDateTime(at(2024, 11, 3, 2, 30), &ny, .reject) });
}

test "a day a zone never had" {
    // Apia went from December 29 to December 31, 2011.
    var samoa = try TimeZone.fromTzif(testing.allocator, zoneinfo.Pacific_Apia, "Pacific/Apia");
    defer samoa.free();
    const start = try Zoned.fromDateTime(at(2011, 12, 29, 10, 0), &samoa, .reject);
    const end = try Zoned.fromDateTime(at(2011, 12, 31, 10, 0), &samoa, .reject);
    try expectSeries(start, span(.{ .days = 1 }), .reject, &.{ start, error.Skipped, end });
    try expectSeries(start, span(.{ .days = 1 }), .compatible, &.{ start, end, end });
}

test "skipping ahead: the first at or past a value, near or far" {
    var days = try date(2026, 1, 31).every(span(.{ .months = 1 }), .constrain);
    days.skipTo(date(2026, 2, 28));
    try testing.expect((try days.next()).?.eql(date(2026, 2, 28)));
    days.skipTo(date(2026, 4, 1));
    try testing.expect((try days.next()).?.eql(date(2026, 4, 30)));
    // Already past it: it goes on where it is.
    days.skipTo(date(2026, 1, 1));
    try testing.expect((try days.next()).?.eql(date(2026, 5, 31)));
    days.skipTo(date(9999, 12, 31));
    try testing.expect((try days.next()).?.eql(date(9999, 12, 31)));
    try testing.expectEqual(null, try days.next());
    // A nanosecond's series, across the whole calendar.
    var ticks = try at(-9999, 1, 1, 0, 0).every(span(.{ .nanoseconds = 1 }), .constrain);
    ticks.skipTo(at(9999, 12, 31, 23, 59));
    try testing.expect((try ticks.next()).?.eql(at(9999, 12, 31, 23, 59)));
    // Past the end, a backward series has nothing.
    var back = try date(2026, 1, 1).every(span(.{ .weeks = -1 }), .constrain);
    back.skipTo(date(2025, 12, 20));
    try testing.expect((try back.next()).?.eql(date(2025, 12, 18)));
}

fn anySeries(_: void, case: *shakedown.Case) !void {
    const g = shakedown.gen;
    const start = try Date.fromDays(g.intRange(case.source, i32, -100_000, 100_000));
    const size: Span.Signed = .{
        .years = g.intRange(case.source, i64, 0, 2),
        .months = g.intRange(case.source, i64, 0, 14),
        .days = g.intRange(case.source, i64, 0, 40),
    };
    var step = span(size);
    if (step.isZero()) return;
    if (g.boolean(case.source)) step = step.negate();
    var walked = try start.every(step, .constrain);
    var skipped = walked;
    const to = try Date.fromDays(start.days() + g.intRange(case.source, i32, -5_000, 5_000));
    const count = g.intRange(case.source, u8, 0, 5);
    for (0..count) |_| {
        _ = try walked.next();
        _ = try skipped.next();
    }
    skipped.skipTo(to);
    const found = (try skipped.next()).?;
    const want = while (try walked.next()) |member| {
        const order = member.order(to);
        if (if (step.signum() < 0) order != .gt else order != .lt) break member;
    } else return error.TestUnexpectedResult;
    try testing.expect(found.eql(want));
}

test "property: skipping ahead reaches the member walking does" {
    try shakedown.check(testing.allocator, {}, anySeries, .{ .cases = 2000, .seed = 0x3346 });
}
