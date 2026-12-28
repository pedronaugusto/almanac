//! Mail's and HTTP's dates: the examples RFC 5322 (§3.3, §4.3, appendix A) and RFC 9110 (§5.6.7) give, the
//! obsolete forms each says a reader takes, two-digit years at the edges the RFCs set, and what is refused.
const std = @import("std");
const shakedown = @import("shakedown");
const almanac = @import("almanac.zig");
const http = almanac.text.http;
const mail = almanac.text.mail;
const DateTime = almanac.DateTime;
const Offset = almanac.Offset;
const Timestamp = almanac.Timestamp;
const testing = std.testing;

fn utc(y: i16, mo: u8, d: u8, h: u8, mi: u8, s: u8) Timestamp {
    const dt: DateTime = .{
        .date = almanac.Date.init(y, mo, d) catch unreachable, // unreachable: every test names a date of the calendar
        .time = almanac.Time.init(h, mi, s, 0) catch unreachable, // unreachable: every test names a time of day
    };
    return almanac.instant.fromDateTime(dt, .utc) catch unreachable; // unreachable: every test names an instant in range
}

const now = utc(2026, 6, 15, 0, 0, 0);

test "HTTP: RFC 9110's example in its three forms, and in any case" {
    // The RFC gives the same instant three times; it is 784111777 seconds after 1970.
    const want = Timestamp.fromRaw(784_111_777 * std.time.ns_per_s);
    for ([_][]const u8{
        "Sun, 06 Nov 1994 08:49:37 GMT",
        "Sunday, 06-Nov-94 08:49:37 GMT",
        "Sun Nov  6 08:49:37 1994",
        "sun, 06 NOV 1994 08:49:37 gmt",
    }) |text| {
        errdefer std.debug.print("{s}\n", .{text});
        try testing.expect((try http.read(text, now, .{})).eql(want));
    }
    var buffer: [http.text_len]u8 = undefined;
    var w: std.Io.Writer = .fixed(&buffer);
    try http.write(&w, want);
    try testing.expectEqualStrings("Sun, 06 Nov 1994 08:49:37 GMT", w.buffered());
}

test "HTTP: a two-digit year is not more than fifty years ahead" {
    const cases = [_]struct { []const u8, Timestamp }{
        // Fifty years on to the second is not more; a second later is, and is the year past.
        .{ "Monday, 15-Jun-76 00:00:00 GMT", utc(2076, 6, 15, 0, 0, 0) },
        .{ "Tuesday, 15-Jun-76 00:00:01 GMT", utc(1976, 6, 15, 0, 0, 1) },
        .{ "Wednesday, 01-Jan-76 00:00:00 GMT", utc(2076, 1, 1, 0, 0, 0) },
        .{ "Thursday, 01-Jul-76 00:00:00 GMT", utc(1976, 7, 1, 0, 0, 0) },
    };
    for (cases) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        try testing.expect((try http.read(case[0], now, .{})).eql(case[1]));
    }
    // At the calendar's end the years ahead are not there.
    try testing.expect((try http.read("Monday, 01-Jan-00 00:00:00 GMT", utc(9999, 6, 1, 0, 0, 0), .{ .weekday = .ignore })).eql(utc(9900, 1, 1, 0, 0, 0)));
}

test "HTTP: what is refused, and an instant the form has no year for" {
    for ([_][]const u8{
        "",                                 "Sun",                         "Sun,",
        "Mon, 06 Nov 1994 08:49:37 GMT",    "Sun, 06 Nov 1994 08:49:37",   "Sun, 06 Nov 1994 08:49:37 UTC",
        "Sun, 31 Nov 1994 08:49:37 GMT",    "Sun, 06 Nov 94 08:49:37 GMT", "Sun, 06 Nov 1994 24:49:37 GMT",
        "Sun, 06 Nov 1994 08:49:37 GMT ",   "1994-11-06T08:49:37Z",        "Sun, 06 Nov 1994 08:49:37 +0000",
        "Sunday, 06-Nov-1994 08:49:37 GMT",
    }) |text| {
        errdefer std.debug.print("accepted {s}\n", .{text});
        try testing.expectError(error.Invalid, http.read(text, now, .{}));
    }
    _ = try http.read("Mon, 06 Nov 1994 08:49:37 GMT", now, .{ .weekday = .ignore });
    var buffer: [http.text_len]u8 = undefined;
    var w: std.Io.Writer = .fixed(&buffer);
    try testing.expectError(error.OutOfRange, http.write(&w, utc(-1, 12, 31, 23, 59, 59)));
    try testing.expectEqual(0, w.buffered().len);
    try http.write(&w, utc(0, 1, 1, 0, 0, 0));
}

fn expectMail(text: []const u8, at: Timestamp, offset: ?i32) !void {
    errdefer std.debug.print("{s}\n", .{text});
    const stamp = try mail.read(text, .{});
    try testing.expect(stamp.timestamp.eql(at));
    try testing.expectEqual(offset, if (stamp.offset) |o| o.seconds.raw() else null);
}

test "mail: RFC 5322's examples" {
    // A.1.1, A.1.2, A.5 (folded, a comment after it), A.6.2 (a two-digit year, a zone by name) and A.6.3.
    try expectMail("Fri, 21 Nov 1997 09:55:06 -0600", utc(1997, 11, 21, 15, 55, 6), -6 * 3600);
    try expectMail("Tue, 1 Jul 2003 10:52:37 +0200", utc(2003, 7, 1, 8, 52, 37), 2 * 3600);
    try expectMail("Thu,\r\n      13\r\n        Feb\r\n          1969\r\n      23:32\r\n               -0330 (Newfoundland Time)", utc(1969, 2, 14, 3, 2, 0), -(3 * 3600 + 1800));
    try expectMail("21 Nov 97 09:55:06 GMT", utc(1997, 11, 21, 9, 55, 6), 0);
    try expectMail(" Fri, 21 Nov 1997 09(comment):   55  :  06 -0600", utc(1997, 11, 21, 15, 55, 6), -6 * 3600);
}

test "mail: §4.3's years and zones, in the RFC's words" {
    // "between 00 and 49 ... adding 2000"; "between 50 and 99, or any three digit year ... adding 1900".
    const years = [_]struct { []const u8, i16 }{ .{ "00", 2000 }, .{ "49", 2049 }, .{ "50", 1950 }, .{ "99", 1999 }, .{ "100", 2000 }, .{ "126", 2026 }, .{ "2026", 2026 }, .{ "1900", 1900 } };
    for (years) |case| {
        var buffer: [64]u8 = undefined;
        const text = try std.mem.print(&buffer, "1 Jan {s} 00:00 +0000", .{case[0]});
        try expectMail(text, utc(case[1], 1, 1, 0, 0, 0), 0);
    }
    const zones = [_]struct { []const u8, ?i32 }{
        .{ "+0000", 0 },    .{ "UT", 0 },     .{ "GMT", 0 },  .{ "gmt", 0 },
        .{ "EST", -5 },     .{ "EDT", -4 },   .{ "CST", -6 }, .{ "CDT", -5 },
        .{ "MST", -7 },     .{ "MDT", -6 },   .{ "PST", -8 }, .{ "PDT", -7 },
        // A zone that is not known: the time is UTC.
        .{ "-0000", null }, .{ "Z", null },   .{ "A", null }, .{ "y", null },
        .{ "CEST", null },  .{ "JST", null },
    };
    for (zones) |case| {
        var buffer: [64]u8 = undefined;
        const text = try std.mem.print(&buffer, "21 Nov 1997 12:00:00 {s}", .{case[0]});
        const hours = case[1] orelse 0;
        try expectMail(text, utc(1997, 11, 21, @intCast(12 - hours), 0, 0), if (case[1]) |h| h * 3600 else null);
    }
}

test "mail: comments nest and quote, and a leap second is :59" {
    try expectMail("(a (nested \\) one)) Fri (b), (c) 21 (d) Nov(e)1997(f)09:55:06(g)-0600(h)", utc(1997, 11, 21, 15, 55, 6), -6 * 3600);
    try expectMail("31 Dec 1998 23:59:60 +0000", utc(1998, 12, 31, 23, 59, 59), 0);
    // As deep as a text likes.
    const deep = @as([10_000]u8, @splat('(')) ++ @as([10_000]u8, @splat(')')) ++ "21 Nov 1997 09:55:06 GMT".*;
    try expectMail(&deep, utc(1997, 11, 21, 9, 55, 6), 0);
}

test "mail: what is refused" {
    for ([_][]const u8{
        "",                                 "Fri",                             "Thu, 21 Nov 1997 09:55:06 -0600",
        "Fri 21 Nov 1997 09:55:06 -0600",   "31 Nov 1997 09:55:06 -0600",      "21 Nov 1997 09:55:06",
        "21 Nov 1997 09:55:06 J",           "21 Nov 1997 09:55:06 -060",       "21 Nov 1997 09:55:06 -0660",
        "21 Nov 1997 09:55:06 +9900",       "21 Nov 1997 09:55:06-0600",       "21 Nov 1997 9:55:06 -0600",
        "21 Nov 1997 24:00:00 -0600",       "21 Nov 1997 09:60:00 -0600",      "21 Nov 1997 09:55:61 -0600",
        "21 Nov 1899 09:55:06 -0600",       "21 Nov 7 09:55:06 -0600",         "21 Nov 10000 09:55:06 -0600",
        "21 Nov 1997 09:55:06 -0600 (open", "21 Nov 1997 09:55:06 -0600 (a\\", "21 Nov 1997 09:55:06 -0600\r\nTo: x",
        "21 November 1997 09:55:06 -0600",  "0 Nov 1997 09:55:06 -0600",       "21 Nov 99999999999 09:55:06 -0600",
        "21 Nov 1997 09:55:06 -06:00",      "21 Nov 1997 09:55:06 GMT+1",
    }) |text| {
        errdefer std.debug.print("accepted {s}\n", .{text});
        try testing.expectError(error.Invalid, mail.read(text, .{}));
    }
    _ = try mail.read("Thu, 21 Nov 1997 09:55:06 -0600", .{ .weekday = .ignore });
    var diagnostics: almanac.text.Diagnostics = .{};
    try testing.expectError(error.Invalid, mail.read("21 Nov 1997 09:60:00 -0600", .{ .diagnostics = &diagnostics }));
    try testing.expectEqual(15, diagnostics.offset);
}

fn expectWritten(want: []const u8, at: Timestamp, offset: ?Offset) !void {
    var buffer: [mail.text_len]u8 = undefined;
    var w: std.Io.Writer = .fixed(&buffer);
    try mail.write(&w, at, offset);
    try testing.expectEqualStrings(want, w.buffered());
}

test "mail: written, at an offset and at none known" {
    const at = utc(1997, 11, 21, 15, 55, 6);
    try expectWritten("Fri, 21 Nov 1997 09:55:06 -0600", at, try .init(-6 * 3600));
    try expectWritten("Fri, 21 Nov 1997 15:55:06 +0000", at, .utc);
    try expectWritten("Fri, 21 Nov 1997 15:55:06 -0000", at, null);
    // An offset with seconds goes to its minute, and the clock with it: 15:55:06 and 30 seconds is +0001.
    try expectWritten("Fri, 21 Nov 1997 15:56:06 +0001", at, try .init(30));
    var buffer: [mail.text_len]u8 = undefined;
    var w: std.Io.Writer = .fixed(&buffer);
    try testing.expectError(error.OutOfRange, mail.write(&w, utc(1899, 12, 31, 23, 59, 59), null));
    try testing.expectEqual(0, w.buffered().len);
}

fn anyInstant(_: void, case: *shakedown.Case) !void {
    const g = shakedown.gen;
    // Whole seconds from 1900-01-02 to 9999-12-30, so an offset keeps the year.
    const seconds = g.intRange(case.source, i64, -2_208_902_400, 253_402_127_999);
    const at = Timestamp.fromRaw(@as(i96, seconds) * std.time.ns_per_s);
    const offset: ?Offset = if (g.boolean(case.source)) try .init(60 * g.intRange(case.source, i32, -1439, 1439)) else null;
    var buffer: [mail.text_len]u8 = undefined;
    var w: std.Io.Writer = .fixed(&buffer);
    try mail.write(&w, at, offset);
    try testing.expectEqual(mail.text_len, w.buffered().len);
    const stamp = try mail.read(w.buffered(), .{});
    try testing.expect(stamp.timestamp.eql(at));
    try testing.expectEqual(if (offset) |o| o.seconds.raw() else null, if (stamp.offset) |o| o.seconds.raw() else null);
    w = .fixed(buffer[0..http.text_len]);
    try http.write(&w, at);
    try testing.expect((try http.read(w.buffered(), now, .{})).eql(at));
}

test "property: a mail date and an HTTP date read back" {
    try shakedown.check(testing.allocator, {}, anyInstant, .{ .cases = 3000, .seed = 0x3349 });
}

fn anyText(_: void, case: *shakedown.Case) !void {
    var buffer: [96]u8 = undefined;
    const text = shakedown.gen.mutated(case.source, &buffer, &.{
        "Sun, 06 Nov 1994 08:49:37 GMT",
        "Sunday, 06-Nov-94 08:49:37 GMT",
        "Sun Nov  6 08:49:37 1994",
        "Fri, 21 Nov 1997 09(comment):   55  :  06 -0600",
        "Thu,\r\n 13 Feb 1969 23:32 -0330 (Newfoundland (\\) Time))",
    });
    if (http.read(text, now, .{})) |at| try testing.expect(almanac.inRange(at)) else |_| {}
    if (mail.read(text, .{})) |stamp| try testing.expect(almanac.inRange(stamp.timestamp)) else |_| {}
}

test "fuzz: any text is an HTTP or a mail date in range, or refused" {
    try shakedown.check(testing.allocator, {}, anyText, .{ .cases = 5000, .seed = 0x3350 });
}
