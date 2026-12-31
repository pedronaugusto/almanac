//! Patterns: every directive written and read, one check at compile time and at run time, what a type has
//! not and what a reading lacks refused, fields that contradict each other, a zone's gap, fold and offset,
//! another language's names, and any text at all as a pattern and as input. The expected texts are worked
//! out beside each case.
const std = @import("std");
const shakedown = @import("shakedown");
const almanac = @import("almanac.zig");
const zoneinfo = @import("zoneinfo");
const Date = almanac.Date;
const DateTime = almanac.DateTime;
const Pattern = almanac.Pattern;
const Time = almanac.Time;
const Timestamp = almanac.Timestamp;
const Zoned = almanac.Zoned;
const testing = std.testing;

fn date(y: i16, m: u8, d: u8) Date {
    return Date.init(y, m, d) catch unreachable; // unreachable: every test names a date of the calendar
}

fn time(h: u8, m: u8, s: u8, ns: u32) Time {
    return Time.init(h, m, s, ns) catch unreachable; // unreachable: every test names a time of day
}

fn expectWritten(want: []const u8, written: almanac.pattern.Written) !void {
    var buffer: [256]u8 = undefined;
    var w: std.Io.Writer = .fixed(&buffer);
    try w.print("{f}", .{written});
    try testing.expectEqualStrings(want, w.buffered());
}

test "every directive of a date and time, written" {
    // November 5, 2026 is a Thursday (the 1st is a Sunday): day 304 + 5 of the year. Its ISO week is
    // (309 - 4 + 10) / 7 = 45; the year's first Monday is January 5 and its first Sunday January 4, so 43
    // whole weeks and some days lie between either and it: week 44 of both.
    const value: DateTime = .{ .date = date(2026, 11, 5), .time = time(15, 7, 3, 250_000_000) };
    const cases = [_]struct { []const u8, []const u8 }{
        .{ "%Y|%C|%y|%G|%g", "2026|20|26|2026|26" },
        .{ "%m|%B|%b|%h|%OB|%Ob", "11|November|Nov|Nov|November|Nov" },
        .{ "%d|%e|%j", "05| 5|309" },
        .{ "%A|%a|%u|%w", "Thursday|Thu|4|4" },
        .{ "%V|%U|%W", "45|44|44" },
        .{ "%H|%k|%I|%l|%M|%S", "15|15|03| 3|07|03" },
        .{ "%p|%P", "PM|pm" },
        .{ "%f|%3f|%9f|%.f|%.1f", "25|250|250000000|.25|.2" },
        .{ "%F|%T|%R|%D", "2026-11-05|15:07:03|15:07|11/05/26" },
        .{ "%-d|%_d|%0e|%-I|%_H|%-j", "5| 5|05|3|15|309" },
        .{ "100%%%n%tend", "100%\n\tend" },
        .{ "el %-d de noviembre", "el 5 de noviembre" },
        .{ "", "" },
    };
    for (cases) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        try expectWritten(case[1], (try Pattern(DateTime, .write).init(case[0], null)).of(value, .{}));
    }
}

test "years before 1000 and before 0, midnight and noon, and a whole second's fraction" {
    const Dates = Pattern(Date, .write);
    try expectWritten("0033-04-03", Dates.literal("%F").of(date(33, 4, 3), .{}));
    try expectWritten("33|  33|0033", Dates.literal("%-Y|%_Y|%Y").of(date(33, 4, 3), .{}));
    try expectWritten("-0044", Dates.literal("%Y").of(date(-44, 3, 15), .{}));
    const Times = Pattern(Time, .write);
    try expectWritten("12 AM", Times.literal("%I %p").of(.midnight, .{}));
    try expectWritten("12 PM", Times.literal("%I %p").of(time(12, 0, 0, 0), .{}));
    try expectWritten("00:00:00|0|000|.000", Times.literal("%T%.f|%f|%3f|%.3f").of(.midnight, .{}));
}

test "instants and zoned values written: offsets, zones, abbreviations, seconds since 1970" {
    const at = Timestamp.fromRaw(784_111_777 * std.time.ns_per_s);
    // RFC 9110's own example is 784111777 seconds after 1970.
    try expectWritten("1994-11-06T08:49:37+00:00 +0000 UTC 784111777", try Pattern(Timestamp, .write).literal("%FT%T%:z %z %Z %s").of(at, .{}));
    var ny = try almanac.TimeZone.fromTzif(testing.allocator, zoneinfo.America_New_York, "America/New_York");
    defer ny.free();
    const zoned = try Zoned.init(at, &ny);
    try expectWritten("03:49 -0500 -05:00 -05:00:00 -05 EST America/New_York", Pattern(Zoned, .write).literal("%R %z %:z %::z %:::z %Z %Q").of(zoned, .{}));
    const india = almanac.TimeZone.fixed(try .init(19_800));
    try expectWritten("+0530 +05:30 +05:30 +05:30", Pattern(Zoned, .write).literal("%z %:z %:::z %Q").of(try Zoned.init(at, &india), .{}));
    const odd = almanac.TimeZone.fixed(try .init(-30));
    try expectWritten("-000030 -00:00:30", Pattern(Zoned, .write).literal("%z %:z").of(try Zoned.init(at, &odd), .{}));
    try testing.expectError(error.OutOfRange, Pattern(Timestamp, .write).literal("%s").of(.fromRaw(std.math.maxInt(i96)), .{}));
    // A second before 1970 is -1, and a half second before it too: the second it falls in.
    try expectWritten("-1 5", try Pattern(Timestamp, .write).literal("%s %f").of(.fromRaw(-500_000_000), .{}));
}

test "dates read, each way a pattern may name one" {
    const want = date(2026, 11, 5);
    const cases = [_]struct { []const u8, []const u8 }{
        .{ "%F", "2026-11-05" },
        .{ "%F", "2026-11-5" },
        .{ "%Y%m%d", "20261105" },
        .{ "%d %B %Y", "05 november 2026" },
        .{ "%d %B %Y", "5   NOVEMBER\t2026" },
        .{ "%a, %e %b %Y", "Thu,  5 Nov 2026" },
        .{ "%A %D", "Thursday 11/05/26" },
        .{ "%C%y-%m-%d", "2026-11-05" },
        .{ "%Y-%j", "2026-309" },
        .{ "%G-W%V-%u", "2026-W45-4" },
        .{ "%Y %U %w", "2026 44 4" },
        .{ "%Y %W %a", "2026 44 Thu" },
        .{ "%F is %F", "2026-11-05 is 2026-11-05" },
        .{ "100%% %F%n", "100%2026-11-05" },
    };
    for (cases) |case| {
        errdefer std.debug.print("{s} by {s}\n", .{ case[1], case[0] });
        try testing.expect((try (try Pattern(Date, .both).init(case[0], null)).read(case[1], .{})).eql(want));
    }
    // POSIX's window: 69 is 1969 and 68 is 2068.
    const short = Pattern(Date, .both).literal("%y-%m-%d");
    try testing.expect((try short.read("69-01-01", .{})).eql(date(1969, 1, 1)));
    try testing.expect((try short.read("68-01-01", .{})).eql(date(2068, 1, 1)));
    try testing.expect((try Pattern(Date, .both).literal("%Y/%m/%d").read("-0044/03/15", .{})).eql(date(-44, 3, 15)));
    try testing.expect((try Pattern(Date, .both).literal("%-Y/%m/%d").read("33/4/3", .{})).eql(date(33, 4, 3)));
}

test "texts refused: another shape, no such date, and fields that contradict each other" {
    const cases = [_]struct { []const u8, []const u8 }{
        .{ "%F", "26-11-05" },          .{ "%F", "2026-13-05" },               .{ "%F", "2026-02-29" },
        .{ "%F", "2026-11-05 " },       .{ "%F", " 2026-11-05" },              .{ "%F", "2026-11" },
        .{ "%F", "" },                  .{ "%d %b %Y", "5 Now 2026" },         .{ "%d %B %Y", "5 Nov 2026" },
        .{ "%a %F", "Fri 2026-11-05" }, .{ "%F %F", "2026-11-05 2026-11-06" }, .{ "%Y-%j", "2026-366" },
        .{ "%Y-%j", "2026-000" },       .{ "%G-W%V-%u", "2025-W53-1" },        .{ "%Y %U %w", "2026 00 0" },
        .{ "%D %j", "11/05/26 308" },   .{ "%F!", "2026-11-05?" },
    };
    for (cases) |case| {
        errdefer std.debug.print("accepted {s} by {s}\n", .{ case[1], case[0] });
        try testing.expectError(error.Invalid, (try Pattern(Date, .both).init(case[0], null)).read(case[1], .{}));
    }
    var diagnostics: almanac.pattern.Diagnostics = .{};
    try testing.expectError(error.Invalid, Pattern(Date, .both).literal("%d %b %Y").read("5 Now 2026", .{ .diagnostics = &diagnostics }));
    try testing.expectEqual(2, diagnostics.offset);
    // A weekday known to be wrong may be passed over.
    const named = Pattern(Date, .both).literal("%a %F");
    try testing.expect((try named.read("Fri 2026-11-05", .{ .weekday = .ignore })).eql(date(2026, 11, 5)));
}

test "times read: twelve hours, fractions, a leap second" {
    const cases = [_]struct { []const u8, []const u8, Time }{
        .{ "%T", "15:07:03", time(15, 7, 3, 0) },
        .{ "%R", "15:07", time(15, 7, 0, 0) },
        .{ "%H", "7", time(7, 0, 0, 0) },
        .{ "%I:%M %p", "12:30 AM", time(0, 30, 0, 0) },
        .{ "%I:%M %p", "12:30 pm", time(12, 30, 0, 0) },
        .{ "%l:%M%P", " 3:07PM", time(15, 7, 0, 0) },
        .{ "%H:%M %p", "15:07 PM", time(15, 7, 0, 0) },
        .{ "%T%.f", "15:07:03.25", time(15, 7, 3, 250_000_000) },
        .{ "%T%.f", "15:07:03", time(15, 7, 3, 0) },
        .{ "%T.%3f", "15:07:03.250", time(15, 7, 3, 250_000_000) },
        .{ "%H%M%S%6f", "150703000001", time(15, 7, 3, 1000) },
        .{ "%T", "23:59:60", time(23, 59, 59, 0) },
    };
    for (cases) |case| {
        errdefer std.debug.print("{s} by {s}\n", .{ case[1], case[0] });
        try testing.expect((try (try Pattern(Time, .both).init(case[0], null)).read(case[1], .{})).eql(case[2]));
    }
    const refused = [_]struct { []const u8, []const u8 }{
        .{ "%T", "24:00:00" },               .{ "%T", "15:60:00" },     .{ "%T", "15:07:61" },     .{ "%I %p", "13 PM" },
        .{ "%I %p", "0 AM" },                .{ "%H %p", "15 AM" },     .{ "%T%.f", "15:07:03." }, .{ "%T.%3f", "15:07:03.25" },
        .{ "%T%.f", "15:07:03.1234567890" }, .{ "%T%.3f", "15:07:03" },
    };
    for (refused) |case| {
        errdefer std.debug.print("accepted {s} by {s}\n", .{ case[1], case[0] });
        try testing.expectError(error.Invalid, (try Pattern(Time, .both).init(case[0], null)).read(case[1], .{}));
    }
}

test "instants read: an offset, `Z`, or a count of seconds" {
    const at = Timestamp.fromRaw(784_111_777 * std.time.ns_per_s);
    const cases = [_]struct { []const u8, []const u8 }{
        .{ "%FT%T%z", "1994-11-06T08:49:37+0000" },              .{ "%FT%T%z", "1994-11-06T03:49:37-0500" },
        .{ "%FT%T%:z", "1994-11-06T14:19:37+05:30" },            .{ "%FT%T%:z", "1994-11-06T08:49:37Z" },
        .{ "%FT%T%:::z", "1994-11-06T03:49:37-05" },             .{ "%FT%T%::z", "1994-11-06T08:50:07+00:00:30" },
        .{ "%FT%T%z", "1994-11-06T08:50:07+000030" },            .{ "%s", "784111777" },
        .{ "%s %FT%T%z", "784111777 1994-11-06T03:49:37-0500" },
    };
    for (cases) |case| {
        errdefer std.debug.print("{s} by {s}\n", .{ case[1], case[0] });
        try testing.expect((try (try Pattern(Timestamp, .both).init(case[0], null)).read(case[1], .{})).eql(at));
    }
    try testing.expectEqual(-500_000_000, (try Pattern(Timestamp, .both).literal("%s%.f").read("-1.5", .{})).raw());
    const refused = [_]struct { []const u8, []const u8 }{
        .{ "%FT%T%z", "1994-11-06T08:49:37" },         .{ "%FT%T%z", "1994-11-06T08:49:37+2600" },
        .{ "%FT%T%z", "1994-11-06T08:49:37+0060" },    .{ "%FT%T%:z", "1994-11-06T08:49:37+0000" },
        .{ "%FT%T%::z", "1994-11-06T08:49:37+00:00" }, .{ "%s", "9223372036854775807" },
        .{ "%s", "99999999999999999999" },             .{ "%s", "-" },
        .{ "%FT%T%z", "9999-12-31T23:59:59-0100" },    .{ "%s %F", "784111777 1994-11-07" },
    };
    for (refused) |case| {
        errdefer std.debug.print("accepted {s} by {s}\n", .{ case[1], case[0] });
        try testing.expectError(error.Invalid, (try Pattern(Timestamp, .both).init(case[0], null)).read(case[1], .{}));
    }
}

fn expectZoned(db: *almanac.Database, comptime text: []const u8, input: []const u8, options: almanac.pattern.ReadZonedOptions, want: []const u8) !void {
    var parsed = try Pattern(Zoned, .both).literal(text).readZoned(db, testing.io, input, options);
    defer parsed.release();
    var buffer: [Zoned.max_text_len]u8 = undefined;
    var w: std.Io.Writer = .fixed(&buffer);
    try parsed.zoned.format(&w);
    try testing.expectEqualStrings(want, w.buffered());
}

test "zoned values read: the zone from a database, a gap, a fold and an offset beside it" {
    var db = almanac.Database.init(testing.allocator, .{ .embedded = &almanac.tzdb });
    defer db.deinit();
    const wall = "%F %R %Q";
    try expectZoned(&db, wall, "2024-07-01 09:00 America/New_York", .{}, "2024-07-01T09:00:00-04:00[America/New_York]");
    // On March 10, 2024 New York goes from 02:00 to 03:00; on November 3 from 02:00 back to 01:00.
    try expectZoned(&db, wall, "2024-03-10 02:30 America/New_York", .{}, "2024-03-10T03:30:00-04:00[America/New_York]");
    try expectZoned(&db, wall, "2024-03-10 02:30 America/New_York", .{ .disambiguation = .earlier }, "2024-03-10T01:30:00-05:00[America/New_York]");
    const only = Pattern(Zoned, .both).literal(wall);
    try testing.expectError(error.Skipped, only.readZoned(&db, testing.io, "2024-03-10 02:30 America/New_York", .{ .disambiguation = .reject }));
    try testing.expectError(error.Ambiguous, only.readZoned(&db, testing.io, "2024-11-03 01:30 America/New_York", .{ .disambiguation = .reject }));
    try testing.expectError(error.ZoneNotFound, only.readZoned(&db, testing.io, "2024-11-03 01:30 America/Nowhere", .{}));
    try testing.expectError(error.Invalid, only.readZoned(&db, testing.io, "2024-11-03 01:30 ", .{}));
    // The offset written says which of the two half past ones it is.
    const with_offset = "%F %R%:z[%Q]";
    try expectZoned(&db, with_offset, "2024-11-03 01:30-05:00[America/New_York]", .{}, "2024-11-03T01:30:00-05:00[America/New_York]");
    try expectZoned(&db, with_offset, "2024-11-03 05:30Z[America/New_York]", .{}, "2024-11-03T01:30:00-04:00[America/New_York]");
    try expectZoned(&db, with_offset, "2024-07-01 09:00+05:30[+05:30]", .{}, "2024-07-01T09:00:00+05:30[+05:30]");
    const both = Pattern(Zoned, .both).literal(with_offset);
    try testing.expectError(error.OffsetConflict, both.readZoned(&db, testing.io, "2024-07-01 09:00-05:00[America/New_York]", .{}));
    try expectZoned(&db, with_offset, "2024-07-01 09:00-05:00[America/New_York]", .{ .offset = .ignore }, "2024-07-01T09:00:00-04:00[America/New_York]");
    try testing.expectError(error.Invalid, both.readZoned(&db, testing.io, "2024-07-01 09:00+05:30[+5:30]", .{}));
    // The pattern's own colon after a zone is no part of its name or its offset.
    try expectZoned(&db, "%Q: %F %R", "Europe/Lisbon: 2024-07-01 09:00", .{}, "2024-07-01T09:00:00+01:00[Europe/Lisbon]");
    try expectZoned(&db, "%Q: %F %R", "+05:30: 2024-07-01 09:00", .{}, "2024-07-01T09:00:00+05:30[+05:30]");
    try expectZoned(&db, "%F %R%:::z: %Q", "2024-07-01 09:00+01: Europe/Lisbon", .{}, "2024-07-01T09:00:00+01:00[Europe/Lisbon]");
    // A zone written twice is one zone.
    try expectZoned(&db, "%Q %F %R %Q", "Europe/Lisbon 2024-07-01 09:00 Europe/Lisbon", .{}, "2024-07-01T09:00:00+01:00[Europe/Lisbon]");
    const twice = Pattern(Zoned, .both).literal("%Q %F %R %Q");
    for ([_][]const u8{ "Europe/Lisbon 2024-07-01 09:00 America/New_York", "+01:00 2024-07-01 09:00 Europe/Lisbon", "+01:00 2024-07-01 09:00 +02:00" }) |text| {
        errdefer std.debug.print("accepted {s}\n", .{text});
        try testing.expectError(error.Invalid, twice.readZoned(&db, testing.io, text, .{}));
    }
    // 784111777 seconds after 1970 is 08:49:37 UTC, five hours ahead of New York in November.
    try expectZoned(&db, "%s %Q", "784111777 America/New_York", .{}, "1994-11-06T03:49:37-05:00[America/New_York]");
    // An offset beside the count is weighed as one beside a wall clock is, and `Z` contradicts no zone.
    const counted = "%s %R%:z %Q";
    try expectZoned(&db, counted, "784111777 03:49-05:00 America/New_York", .{}, "1994-11-06T03:49:37-05:00[America/New_York]");
    try expectZoned(&db, counted, "784111777 08:49Z America/New_York", .{}, "1994-11-06T03:49:37-05:00[America/New_York]");
    try expectZoned(&db, counted, "784111777 08:49+00:00 America/New_York", .{ .offset = .ignore }, "1994-11-06T03:49:37-05:00[America/New_York]");
    // Until November 18, 1883 New York is at -4:56:02, which an offset to the minute writes -04:56: 12:00:00 UTC on
    // January 1, 1880 (32872 days before 1970) is 07:03:58 there.
    try expectZoned(&db, "%s %T%:z %Q", "-2840097600 07:03:58-04:56 America/New_York", .{}, "1880-01-01T07:03:58-04:56[America/New_York]");
    const weighed = Pattern(Zoned, .both).literal(counted);
    // `Z` is UTC's wall clock beside a zone within the minute of it too.
    var near = try Pattern(Zoned, .both).literal("%s %T%:z %Q").readZoned(&db, testing.io, "0 00:00:00Z +00:00:20", .{});
    near.release();
    try testing.expectError(error.OffsetConflict, weighed.readZoned(&db, testing.io, "784111777 08:49+00:00 America/New_York", .{}));
    try testing.expectError(error.Invalid, weighed.readZoned(&db, testing.io, "784111777 08:49-05:00 America/New_York", .{}));
}

test "a year and month, and a month and day" {
    const expiry = Pattern(almanac.YearMonth, .both).literal("%m/%y");
    try testing.expect((try expiry.read("11/28", .{})).eql(try almanac.YearMonth.init(2028, 11)));
    try testing.expectError(error.Invalid, expiry.read("13/28", .{}));
    try expectWritten("11/28", expiry.of(try almanac.YearMonth.init(2028, 11), .{}));
    const birthday = Pattern(almanac.MonthDay, .both).literal("%B %-d");
    try testing.expect((try birthday.read("February 29", .{})).eql(try almanac.MonthDay.init(2, 29)));
    try testing.expectError(error.Invalid, birthday.read("February 30", .{}));
    try expectWritten("February 29", birthday.of(try almanac.MonthDay.init(2, 29), .{}));
}

test "patterns refused, alike at run time and at compile time" {
    const Case = struct { []const u8, usize };
    var diagnostics: almanac.pattern.Diagnostics = .{};
    // The grammar.
    for ([_]Case{
        .{ "%", 0 },     .{ "%F %", 3 }, .{ "%E", 0 },  .{ "%c", 0 },  .{ "%x", 0 },    .{ "%X", 0 },     .{ "%r", 0 },
        .{ "%-B", 0 },   .{ "%-F", 0 },  .{ "%.d", 0 }, .{ "%3d", 0 }, .{ "%:d", 0 },   .{ "%::::z", 0 }, .{ "%Od", 0 },
        .{ "ab%-%", 2 }, .{ "%0f", 0 },  .{ "%-z", 0 }, .{ "%^a", 0 }, .{ "%\xff", 0 }, .{ "%\x00", 0 },
    }) |case| {
        errdefer std.debug.print("accepted {s}\n", .{case[0]});
        try testing.expectError(error.InvalidPattern, Pattern(Zoned, .write).init(case[0], &diagnostics));
        try testing.expectEqual(case[1], diagnostics.offset);
        try testing.expect(diagnostics.expected.len > 0);
    }
    // What the type has not.
    for ([_][]const u8{ "%H", "%T", "%z", "%Q", "%Z", "%s", "%p" }) |text| try testing.expectError(error.InvalidPattern, Pattern(Date, .write).init(text, null));
    for ([_][]const u8{ "%Y", "%F", "%a", "%z" }) |text| try testing.expectError(error.InvalidPattern, Pattern(Time, .write).init(text, null));
    try testing.expectError(error.InvalidPattern, Pattern(Timestamp, .write).init("%Q", null));
    try testing.expectError(error.InvalidPattern, Pattern(almanac.YearMonth, .write).init("%F", null));
    try testing.expectError(error.InvalidPattern, Pattern(almanac.MonthDay, .write).init("%a", null));
    // What a reading lacks: the end of the pattern is where more was wanted.
    for ([_][]const u8{ "", "%Y-%m", "%m-%d", "%a", "%G-%V", "%Y %U", "%C-%m-%d" }) |text| {
        errdefer std.debug.print("accepted {s}\n", .{text});
        try testing.expectError(error.InvalidPattern, Pattern(Date, .both).init(text, &diagnostics));
        try testing.expectEqual(text.len, diagnostics.offset);
        _ = try Pattern(Date, .write).init(text, null);
    }
    for ([_][]const u8{ "%M", "%I:%M", "%H:%S", "%R%.f", "%p" }) |text| try testing.expectError(error.InvalidPattern, Pattern(Time, .both).init(text, null));
    try testing.expectError(error.InvalidPattern, Pattern(Timestamp, .both).init("%F %T", null));
    try testing.expectError(error.InvalidPattern, Pattern(Timestamp, .both).init("%F %T %z %Z", null));
    try testing.expectError(error.InvalidPattern, Pattern(Zoned, .both).init("%F %T %z", null));
    // One made at compile time is the one made at run time.
    const literal = Pattern(Date, .both).literal("%F");
    try testing.expectEqualStrings((try Pattern(Date, .both).init("%F", null)).text, literal.text);
}

/// Portuguese, whose months are written small, and a made-up form of them standing alone.
const portuguese: almanac.pattern.Names = .{
    .months = .{ "janeiro", "fevereiro", "março", "abril", "maio", "junho", "julho", "agosto", "setembro", "outubro", "novembro", "dezembro" },
    .months_short = .{ "jan.", "fev.", "mar.", "abr.", "mai.", "jun.", "jul.", "ago.", "set.", "out.", "nov.", "dez." },
    .months_alone = .{ "Janeiro", "Fevereiro", "Março", "Abril", "Maio", "Junho", "Julho", "Agosto", "Setembro", "Outubro", "Novembro", "Dezembro" },
    .weekdays = .{ "segunda-feira", "terça-feira", "quarta-feira", "quinta-feira", "sexta-feira", "sábado", "domingo" },
    .weekdays_short = .{ "seg.", "ter.", "qua.", "qui.", "sex.", "sáb.", "dom." },
    .day_periods = .{ "da manhã", "da tarde" },
    .day_periods_lower = .{ "da manhã", "da tarde" },
};

test "another language's names, given by the caller, written and read" {
    const long = Pattern(Date, .both).literal("%A, %-d de %B de %Y");
    const value = date(2026, 3, 5);
    // March 5, 2026 is 63 days, nine weeks, after January 1, a Thursday.
    try expectWritten("quinta-feira, 5 de março de 2026", long.of(value, .{ .names = &portuguese }));
    try testing.expect((try long.read("Quinta-feira, 5 de março de 2026", .{ .names = &portuguese })).eql(value));
    try testing.expectError(error.Invalid, long.read("Thursday, 5 de March de 2026", .{ .names = &portuguese }));
    const heading = Pattern(almanac.YearMonth, .both).literal("%OB %Y");
    try expectWritten("Março 2026", heading.of(.of(value), .{ .names = &portuguese }));
    // The longest name that fits is the one, and one that two have is neither.
    var odd = almanac.pattern.Names.english;
    odd.months[0] = "Mar";
    odd.months[1] = "";
    odd.months[2] = "March";
    odd.months[3] = "May";
    const months = Pattern(almanac.YearMonth, .both).literal("%B%Y");
    try testing.expect((try months.read("March2026", .{ .names = &odd })).eql(try almanac.YearMonth.init(2026, 3)));
    try testing.expect((try months.read("Mar2026", .{ .names = &odd })).eql(try almanac.YearMonth.init(2026, 1)));
    try testing.expectError(error.Invalid, months.read("May2026", .{ .names = &odd }));
    try testing.expectError(error.Invalid, months.read("2026", .{ .names = &odd }));
}

test "a language's own digits are written, and read beside ASCII's" {
    var names = almanac.pattern.Names.english;
    names.digits = &.{ "٠", "١", "٢", "٣", "٤", "٥", "٦", "٧", "٨", "٩" };
    names.weekdays_alone = names.weekdays;
    names.weekdays_alone.?[3] = "THURSDAY";
    names.weekdays_alone_short = names.weekdays_short;
    names.weekdays_alone_short.?[3] = "THU";
    const day = Pattern(Date, .both).literal("%OA %Oa %A %a %Y-%m-%-d %j %u");
    const value = date(2026, 3, 5);
    try expectWritten("THURSDAY THU Thursday Thu ٢٠٢٦-٠٣-٥ ٠٦٤ ٤", day.of(value, .{ .names = &names }));
    try testing.expect((try day.read("THURSDAY THU Thursday Thu ٢٠٢٦-٠٣-٥ ٠٦٤ ٤", .{ .names = &names })).eql(value));
    try testing.expect((try day.read("THURSDAY THU Thursday Thu ٢٠26-03-٠٥ ٠٦٤ 4", .{ .names = &names })).eql(value));
    try testing.expectError(error.Invalid, day.read("THURSDAY THU Thursday Thu ٢٠٢٦-٠٣- ٠٦٤ ٤", .{ .names = &names }));
    // An offset and a count of seconds are ASCII's in every language.
    const instant = Pattern(Timestamp, .both).literal("%Y-%m-%d %H:%M:%S%.3f %z %s");
    const at: Timestamp = .fromRaw(784_111_777 * std.time.ns_per_s + 250 * std.time.ns_per_ms);
    try expectWritten("١٩٩٤-١١-٠٦ ٠٨:٤٩:٣٧.٢٥٠ +0000 784111777", try instant.of(at, .{ .names = &names }));
    try testing.expect((try instant.read("١٩٩٤-١١-٠٦ ٠٨:٤٩:٣٧.٢٥٠ +0000 784111777", .{ .names = &names })).eql(at));
    try testing.expectError(error.Invalid, instant.read("١٩٩٤-١١-٠٦ ٠٨:٤٩:٣٧.٢٥ +0000 784111777", .{ .names = &names }));
    try testing.expectError(error.Invalid, instant.read("١٩٩٤-١١-٠٦ ٠٨:٤٩:٣٧.٢٥٠ +0000 784111777", .{}));
}

const whole_dates = [_][]const u8{ "%F", "%Y%m%d", "%a, %d %b %Y", "%A %-d %B %Y", "%Y-%j", "%G-W%V-%u", "%Y %U %a", "%Y %W %w", "%j/%_Y", "%e.%-m.%Y %V" };
const whole_times = [_][]const u8{ "%T%.f", "%I:%M:%S.%9f %p", "%H%M%S%9f", "%k.%M.%S.%f", "%l %P %-M %-S %f" };

fn anyValue(_: void, case: *shakedown.Case) !void {
    const g = shakedown.gen;
    var buffer: [128]u8 = undefined;
    const day = try Date.fromDays(g.intRange(case.source, i32, almanac.calendar.min_days, almanac.calendar.max_days));
    const dates = try Pattern(Date, .both).init(g.oneOf(case.source, []const u8, &whole_dates), null);
    var w: std.Io.Writer = .fixed(&buffer);
    try dates.of(day, .{}).format(&w);
    try testing.expect((try dates.read(w.buffered(), .{})).eql(day));
    const clock = try Time.fromNanosecondOfDay(g.intRange(case.source, u64, 0, Time.nanoseconds_per_day - 1));
    const times = try Pattern(Time, .both).init(g.oneOf(case.source, []const u8, &whole_times), null);
    w = .fixed(&buffer);
    try times.of(clock, .{}).format(&w);
    try testing.expect((try times.read(w.buffered(), .{})).eql(clock));
}

test "property: a date and a time written by a whole pattern read back" {
    try shakedown.check(testing.allocator, {}, anyValue, .{ .cases = 5000, .seed = 0x3347 });
}

fn anyPattern(_: void, case: *shakedown.Case) !void {
    const g = shakedown.gen;
    var pattern_buffer: [64]u8 = undefined;
    var text_buffer: [64]u8 = undefined;
    const pattern = g.mutated(case.source, &pattern_buffer, &.{ "%a, %d %b %Y %H:%M:%S %z", "%s%.f", "%G-W%V-%u %I:%M %p %:z", "%FT%T%.3f%:::z", "%C%y %U %w %k %z" });
    const text = g.mutated(case.source, &text_buffer, &.{ "Sun, 06 Nov 1994 08:49:37 +0000", "784111777.5", "2026-W45-4 03:07 PM +05:30", "1994-11-06T08:49:37.000Z", "1994 45 0 8 +0000" });
    const made = Pattern(Timestamp, .both).init(pattern, null) catch return;
    var out: [1024]u8 = undefined;
    var w: std.Io.Writer = .fixed(&out);
    try (try made.of(.fromRaw(784_111_777 * std.time.ns_per_s), .{})).format(&w);
    const at = made.read(text, .{}) catch return;
    try testing.expect(almanac.inRange(at));
}

test "fuzz: any pattern is made or refused, and any text read or refused" {
    try shakedown.check(testing.allocator, {}, anyPattern, .{ .cases = 5000, .seed = 0x3348 });
}
