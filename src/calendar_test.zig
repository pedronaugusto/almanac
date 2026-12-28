//! The calendar's kernels and the civil types: Neri and Schneider's conversions against Hinnant's
//! `days_from_civil` over every day of almanac's range, ISO weeks at their edges, and the
//! checks a date and time make when they are made.
const std = @import("std");
const shakedown = @import("shakedown");
const calendar = @import("calendar.zig");
const Date = @import("Date.zig");
const Time = @import("Time.zig");
const DateTime = @import("DateTime.zig");
const units = @import("units.zig");
const testing = std.testing;

/// Howard Hinnant's `days_from_civil` ("chrono-Compatible Low-Level Date Algorithms"): a second,
/// independent derivation the fast kernels are checked against.
fn reference(year: i32, month: u32, day: u32) i32 {
    const y = year - @intFromBool(month <= 2);
    const era = @divFloor(y, 400);
    const yoe = y - era * 400;
    const m: i32 = @intCast(month);
    const doy = @divFloor(153 * (if (m > 2) m - 3 else m + 9) + 2, 5) + @as(i32, @intCast(day)) - 1;
    const doe = yoe * 365 + @divFloor(yoe, 4) - @divFloor(yoe, 100) + doy;
    return era * 146_097 + doe - 719_468;
}

test "every day of the range: the date of a day count, and back, as an independent derivation says" {
    var days = calendar.min_days;
    var expect: calendar.Civil = .{ .year = -9999, .month = 1, .day = 1 };
    while (days <= calendar.max_days) : (days += 1) {
        const c = calendar.civilFromDays(days);
        try testing.expectEqual(expect, c);
        try testing.expectEqual(days, calendar.daysFromCivil(c.year, c.month, c.day));
        try testing.expectEqual(days, reference(c.year, c.month, c.day));
        // The next day, by counting.
        expect.day += 1;
        if (expect.day > calendar.daysInMonth(expect.year, expect.month)) {
            expect.day = 1;
            expect.month += 1;
            if (expect.month > 12) {
                expect.month = 1;
                expect.year += 1;
            }
        }
    }
}

test "leap years, month lengths and weekdays" {
    try testing.expect(calendar.isLeapYear(2000) and calendar.isLeapYear(2024) and calendar.isLeapYear(0) and calendar.isLeapYear(-4));
    try testing.expect(!calendar.isLeapYear(1900) and !calendar.isLeapYear(2023) and !calendar.isLeapYear(-1) and !calendar.isLeapYear(-100));
    const lengths = [_]u32{ 31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31 };
    for (lengths, 1..) |n, m| try testing.expectEqual(n, calendar.daysInMonth(2023, @intCast(m)));
    try testing.expectEqual(29, calendar.daysInMonth(2024, 2));
    try testing.expectEqual(units.Weekday.thursday, (try Date.init(1970, 1, 1)).weekday());
    try testing.expectEqual(units.Weekday.thursday, (try Date.init(2026, 11, 12)).weekday());
    try testing.expectEqual(units.Weekday.saturday, (try Date.init(2000, 1, 1)).weekday());
    try testing.expectEqual(units.Weekday.monday, (try Date.init(-9999, 1, 1)).weekday());
}

test "ISO weeks at the year's edges, and days of the year" {
    const cases = [_]struct { [3]i32, i32, u32 }{
        .{ .{ 2026, 1, 1 }, 2026, 1 },
        .{ .{ 2020, 12, 31 }, 2020, 53 },
        .{ .{ 2021, 1, 3 }, 2020, 53 },
        .{ .{ 2021, 1, 4 }, 2021, 1 },
        .{ .{ 2024, 12, 30 }, 2025, 1 },
        .{ .{ 2008, 12, 29 }, 2009, 1 },
        .{ .{ 2010, 1, 3 }, 2009, 53 },
    };
    for (cases) |case| {
        const d = try Date.init(@intCast(case[0][0]), @intCast(case[0][1]), @intCast(case[0][2]));
        const w = d.isoWeek();
        try testing.expectEqual(case[1], w.year);
        try testing.expectEqual(case[2], w.week.raw());
    }
    try testing.expectEqual(1, (try Date.init(2026, 1, 1)).ordinal().raw());
    try testing.expectEqual(366, (try Date.init(2024, 12, 31)).ordinal().raw());
    try testing.expectEqual(316, (try Date.init(2026, 11, 12)).ordinal().raw());
}

test "a date from its ISO week, and the weeks a year has not" {
    // The weeks of the test above, turned round.
    const cases = [_]struct { i32, u8, units.Weekday, [3]i16 }{
        .{ 2026, 1, .thursday, .{ 2026, 1, 1 } },
        .{ 2020, 53, .thursday, .{ 2020, 12, 31 } },
        .{ 2020, 53, .sunday, .{ 2021, 1, 3 } },
        .{ 2009, 1, .monday, .{ 2008, 12, 29 } },
        .{ 2009, 53, .sunday, .{ 2010, 1, 3 } },
    };
    for (cases) |case| {
        const want = try Date.init(case[3][0], @intCast(case[3][1]), @intCast(case[3][2]));
        try testing.expect((try Date.fromIsoWeek(case[0], case[1], case[2])).eql(want));
    }
    // 2026 begins on a Thursday, so it has a week 53; 2025 has none.
    _ = try Date.fromIsoWeek(2026, 53, .monday);
    try testing.expectError(error.OutOfRange, Date.fromIsoWeek(2025, 53, .monday));
    try testing.expectError(error.OutOfRange, Date.fromIsoWeek(2026, 0, .monday));
    try testing.expectError(error.OutOfRange, Date.fromIsoWeek(2026, 54, .monday));
    try testing.expectError(error.OutOfRange, Date.fromIsoWeek(std.math.maxInt(i32), 1, .monday));
    try testing.expectError(error.OutOfRange, Date.fromIsoWeek(std.math.minInt(i32), 255, .sunday));
}

test "the nearest date of a weekday, before and after" {
    // 2026-11-12 is a Thursday, so the 13th is the Friday after it and the 6th the one before.
    const thursday = try Date.init(2026, 11, 12);
    try testing.expect((try thursday.next(.friday)).eql(try Date.init(2026, 11, 13)));
    try testing.expect((try thursday.nextOrSame(.friday)).eql(try Date.init(2026, 11, 13)));
    try testing.expect((try thursday.previous(.friday)).eql(try Date.init(2026, 11, 6)));
    try testing.expect((try thursday.previousOrSame(.friday)).eql(try Date.init(2026, 11, 6)));
    try testing.expect((try thursday.next(.thursday)).eql(try Date.init(2026, 11, 19)));
    try testing.expect((try thursday.nextOrSame(.thursday)).eql(thursday));
    try testing.expect((try thursday.previous(.thursday)).eql(try Date.init(2026, 11, 5)));
    try testing.expect((try thursday.previousOrSame(.thursday)).eql(thursday));
    // The calendar's last day is a Friday (day 2932896 since a Thursday, and 2932896 is 1 modulo 7).
    const last = try Date.init(9999, 12, 31);
    try testing.expectEqual(units.Weekday.friday, last.weekday());
    try testing.expectError(error.OutOfRange, last.next(.friday));
    try testing.expectError(error.OutOfRange, (try Date.init(-9999, 1, 1)).previous(.sunday));
}

test "a date checks its day against its month, and the range" {
    try testing.expectError(error.OutOfRange, Date.init(2023, 2, 29));
    _ = try Date.init(2024, 2, 29);
    try testing.expectError(error.OutOfRange, Date.init(2026, 4, 31));
    try testing.expectError(error.OutOfRange, Date.init(2026, 13, 1));
    try testing.expectError(error.OutOfRange, Date.init(2026, 1, 0));
    try testing.expectError(error.OutOfRange, Date.init(10000, 1, 1));
    try testing.expectError(error.OutOfRange, Date.fromDays(calendar.max_days + 1));
    try testing.expectError(error.OutOfRange, Date.fromDays(calendar.min_days - 1));
    try testing.expect((try Date.fromDays(calendar.max_days)).eql(try Date.init(9999, 12, 31)));
    try testing.expectEqual(std.math.Order.lt, (try Date.init(-1, 12, 31)).order(try Date.init(0, 1, 1)));
}

test "a time of day, to nanoseconds since midnight and back" {
    const t = try Time.init(23, 59, 59, 999_999_999);
    try testing.expectEqual(Time.nanoseconds_per_day - 1, t.nanosecondOfDay());
    try testing.expectEqual(t, try Time.fromNanosecondOfDay(t.nanosecondOfDay()));
    try testing.expectError(error.OutOfRange, Time.fromNanosecondOfDay(Time.nanoseconds_per_day));
    try testing.expectError(error.OutOfRange, Time.init(24, 0, 0, 0));
    try testing.expectError(error.OutOfRange, Time.init(0, 0, 60, 0));
    const a: DateTime = .{ .date = try Date.init(2026, 11, 12), .time = try Time.init(9, 0, 0, 0) };
    const b: DateTime = .{ .date = try Date.init(2026, 11, 12), .time = try Time.init(9, 0, 0, 1) };
    try testing.expectEqual(std.math.Order.lt, a.order(b));
}

fn anyDay(_: void, case: *shakedown.Case) !void {
    const days = shakedown.gen.intRange(case.source, i32, calendar.min_days, calendar.max_days);
    const d = try Date.fromDays(days);
    try testing.expectEqual(days, d.days());
    try testing.expectEqual(days, reference(d.year.raw(), d.month.raw(), d.day.raw()));
    const w = d.isoWeek();
    // The ISO week's Monday is at most three days from the date's year's edges.
    try testing.expect(w.year >= @as(i32, d.year.raw()) - 1 and w.year <= @as(i32, d.year.raw()) + 1);
    try testing.expectEqual(@as(u32, @backingInt(d.weekday())), calendar.weekday(days));
    try testing.expect((try Date.fromIsoWeek(w.year, w.week.raw(), d.weekday())).eql(d));
    // A weekday found lies within a week, on the side asked for.
    const day: units.Weekday = @fromBackingInt(@intCast(shakedown.gen.intRange(case.source, u8, 1, 7)));
    if (d.next(day)) |after| {
        try testing.expectEqual(day, after.weekday());
        try testing.expect(after.days() > days and after.days() <= days + 7);
    } else |err| try testing.expect(err == error.OutOfRange and days + 7 > calendar.max_days);
    if (d.previous(day)) |before| {
        try testing.expectEqual(day, before.weekday());
        try testing.expect(before.days() < days and before.days() >= days - 7);
    } else |err| try testing.expect(err == error.OutOfRange and days - 7 < calendar.min_days);
}

test "fuzz: any day count's date counts back to it, as the independent derivation does" {
    try shakedown.check(testing.allocator, {}, anyDay, .{ .cases = 5000, .seed = 0xa1a });
}

test "weeks of the year from a Monday or a Sunday, counted day by day, and turned round" {
    for ([_]u32{ 1, 7 }) |first| {
        var year: i32 = 1999;
        while (year <= 2030) : (year += 1) {
            const january_1 = calendar.daysFromCivil(year, 1, 1);
            var week: u32 = 0;
            for (0..calendar.daysInYear(year)) |i| {
                const day = january_1 + @as(i32, @intCast(i));
                const weekday = calendar.weekday(day);
                if (weekday == first) week += 1;
                errdefer std.debug.print("{d} day {d}\n", .{ year, i + 1 });
                try std.testing.expectEqual(week, calendar.weekOfYear(@intCast(i + 1), weekday, first));
                try std.testing.expectEqual(day, calendar.daysFromWeekOfYear(year, week, weekday, first));
            }
        }
    }
}
