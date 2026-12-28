//! Year-months and month-days: a month's first, last and nth weekdays, arithmetic in years and months,
//! February 29 in a common year, and their text (Temporal's forms and refusals).
const std = @import("std");
const shakedown = @import("shakedown");
const almanac = @import("almanac.zig");
const Date = almanac.Date;
const MonthDay = almanac.MonthDay;
const Span = almanac.Span;
const YearMonth = almanac.YearMonth;
const testing = std.testing;

fn month(y: i16, m: u8) YearMonth {
    return YearMonth.init(y, m) catch unreachable; // unreachable: every test names a month of the calendar
}

fn date(y: i16, m: u8, d: u8) Date {
    return Date.init(y, m, d) catch unreachable; // unreachable: every test names a date of the calendar
}

test "a month's dates: first, last, and its nth weekday from either end" {
    const november = YearMonth.of(date(2026, 11, 12));
    try testing.expect(november.eql(month(2026, 11)));
    try testing.expect(november.first().eql(date(2026, 11, 1)));
    try testing.expect(november.last().eql(date(2026, 11, 30)));
    try testing.expect(month(2024, 2).last().eql(date(2024, 2, 29)));
    try testing.expect(month(1900, 2).last().eql(date(1900, 2, 28)));
    // November 1, 2026 is a Sunday (the 12th is a Thursday), so its Tuesdays are 3, 10, 17 and 24 and its
    // Mondays 2, 9, 16, 23 and 30.
    try testing.expect((try november.nthWeekday(1, .sunday)).eql(date(2026, 11, 1)));
    try testing.expect((try november.nthWeekday(2, .tuesday)).eql(date(2026, 11, 10)));
    try testing.expect((try november.nthWeekday(4, .thursday)).eql(date(2026, 11, 26)));
    try testing.expect((try november.nthWeekday(5, .monday)).eql(date(2026, 11, 30)));
    try testing.expect((try november.nthWeekday(-1, .monday)).eql(date(2026, 11, 30)));
    try testing.expect((try november.nthWeekday(-1, .tuesday)).eql(date(2026, 11, 24)));
    try testing.expect((try november.nthWeekday(-5, .monday)).eql(date(2026, 11, 2)));
    try testing.expectError(error.OutOfRange, november.nthWeekday(5, .tuesday));
    try testing.expectError(error.OutOfRange, november.nthWeekday(-5, .tuesday));
    for ([_]i8{ 0, 6, -6, std.math.maxInt(i8), std.math.minInt(i8) }) |n| try testing.expectError(error.OutOfRange, november.nthWeekday(n, .monday));
    try testing.expectError(error.OutOfRange, november.date(31));
    try testing.expectError(error.OutOfRange, YearMonth.init(2026, 13));
    try testing.expectError(error.OutOfRange, YearMonth.init(10_000, 1));
}

test "a month's arithmetic is in years and months alone" {
    const november = month(2026, 11);
    try testing.expect((try november.add(try Span.fromSigned(.{ .months = 2 }))).eql(month(2027, 1)));
    try testing.expect((try november.add(try Span.fromSigned(.{ .years = 1, .months = 1 }))).eql(month(2027, 12)));
    try testing.expect((try november.subtract(try Span.fromSigned(.{ .months = 11 }))).eql(month(2025, 12)));
    for ([_]Span.Signed{ .{ .days = 31 }, .{ .weeks = 5 }, .{ .hours = 1 }, .{ .months = 1, .days = 1 } }) |fields| {
        try testing.expectError(error.InvalidOptions, november.add(try Span.fromSigned(fields)));
    }
    try testing.expectError(error.OutOfRange, month(9999, 12).add(try Span.fromSigned(.{ .months = 1 })));
    // From November 2026 to February 2028: a year and three months, fifteen in all.
    const later = month(2028, 2);
    try testing.expect((try november.until(later, .{})).eql(try Span.fromSigned(.{ .years = 1, .months = 3 })));
    try testing.expect((try november.until(later, .{ .largest = .month })).eql(try Span.fromSigned(.{ .months = 15 })));
    try testing.expect((try november.since(later, .{ .largest = .month })).eql(try Span.fromSigned(.{ .months = -15 })));
    try testing.expect((try november.until(later, .{ .smallest = .year })).eql(try Span.fromSigned(.{ .years = 1 })));
    try testing.expect((try november.until(month(9999, 12), .{})).eql(try Span.fromSigned(.{ .years = 7973, .months = 1 })));
    try testing.expectError(error.InvalidOptions, november.until(later, .{ .smallest = .day }));
    try testing.expectError(error.InvalidOptions, november.until(later, .{ .largest = .week }));
    try testing.expectError(error.InvalidOptions, november.until(later, .{ .largest = .month, .smallest = .year }));
    try testing.expectEqual(std.math.Order.lt, november.order(later));
}

test "a month and day in a year: February 29 constrained or refused where the year lacks it" {
    const leap = try MonthDay.init(2, 29);
    try testing.expect((try leap.inYear(2024, .reject)).eql(date(2024, 2, 29)));
    try testing.expect((try leap.inYear(2026, .constrain)).eql(date(2026, 2, 28)));
    try testing.expectError(error.OutOfRange, leap.inYear(2026, .reject));
    try testing.expectError(error.OutOfRange, leap.inYear(10_000, .constrain));
    try testing.expectError(error.OutOfRange, MonthDay.init(2, 30));
    try testing.expectError(error.OutOfRange, MonthDay.init(4, 31));
    try testing.expect(MonthDay.of(date(2026, 11, 13)).eql(try MonthDay.init(11, 13)));
    try testing.expectEqual(std.math.Order.lt, leap.order(try MonthDay.init(3, 1)));
    try testing.expectEqual(std.math.Order.gt, leap.order(try MonthDay.init(2, 28)));
}

fn expectWritten(want: []const u8, value: anytype) !void {
    var buffer: [@TypeOf(value).max_text_len]u8 = undefined;
    var w: std.Io.Writer = .fixed(&buffer);
    try value.format(&w);
    try testing.expectEqualStrings(want, w.buffered());
}

test "text: a year and month, and a month and day" {
    for ([_][]const u8{ "2026-11", "202611", "2026-11-13", "2026-11-13T09:00", "2026-11[u-ca=iso8601]", "+002026-11" }) |text| {
        errdefer std.debug.print("{s}\n", .{text});
        try testing.expect((try YearMonth.parse(text)).eql(month(2026, 11)));
    }
    for ([_][]const u8{ "2026-13", "2026-00", "2026-1", "26-11", "2026-11-31", "2026-11-13T09:00Z", "2026-11 ", "-000000-11", "+010000-11", "2026-11[u-ca=gregory]", "" }) |text| {
        errdefer std.debug.print("accepted {s}\n", .{text});
        try testing.expectError(error.Invalid, YearMonth.parse(text));
    }
    for ([_][]const u8{ "11-13", "--11-13", "1113", "--1113", "2026-11-13", "11-13[u-ca=iso8601]" }) |text| {
        errdefer std.debug.print("{s}\n", .{text});
        try testing.expect((try MonthDay.parse(text)).eql(try MonthDay.init(11, 13)));
    }
    _ = try MonthDay.parse("02-29");
    for ([_][]const u8{ "02-30", "-11-13", "11-1", "13-01", "00-01", "11-13Z", "2026-02-29", "" }) |text| {
        errdefer std.debug.print("accepted {s}\n", .{text});
        try testing.expectError(error.Invalid, MonthDay.parse(text));
    }
    var diagnostics: almanac.text.Diagnostics = .{};
    try testing.expectError(error.Invalid, YearMonth.fromText("2026-13", .{ .diagnostics = &diagnostics }));
    try testing.expectEqual(7, diagnostics.offset);
    try testing.expectEqualStrings("a month from 01 to 12", diagnostics.expected);
    try expectWritten("2026-11", month(2026, 11));
    try expectWritten("-009999-01", month(-9999, 1));
    try expectWritten("11-13", try MonthDay.init(11, 13));
}

fn anyMonth(_: void, case: *shakedown.Case) !void {
    const g = shakedown.gen;
    const d = try Date.fromDays(g.intRange(case.source, i32, almanac.calendar.min_days, almanac.calendar.max_days));
    const ym = YearMonth.of(d);
    var buffer: [YearMonth.max_text_len]u8 = undefined;
    var w: std.Io.Writer = .fixed(&buffer);
    try ym.format(&w);
    try testing.expect((try YearMonth.parse(w.buffered())).eql(ym));
    // A date is the nth of its weekday, counted from the first and from the last.
    const from_start: i8 = @intCast(@divFloor(d.day.widen(i32) - 1, 7) + 1);
    try testing.expect((try ym.nthWeekday(from_start, d.weekday())).eql(d));
    const from_end: i8 = @intCast(@divFloor(ym.daysInMonth() - d.day.widen(i32), 7) + 1);
    try testing.expect((try ym.nthWeekday(-from_end, d.weekday())).eql(d));
    // Adding a difference reaches its end.
    const other = YearMonth.of(try Date.fromDays(g.intRange(case.source, i32, almanac.calendar.min_days, almanac.calendar.max_days)));
    const largest: almanac.Unit = if (g.boolean(case.source)) .year else .month;
    try testing.expect((try ym.add(try ym.until(other, .{ .largest = largest }))).eql(other));
}

test "property: a month's text reads back, its weekdays count, and a difference added reaches its end" {
    try shakedown.check(testing.allocator, {}, anyMonth, .{ .cases = 3000, .seed = 0x3343 });
}
