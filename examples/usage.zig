//! almanac's README example, built and run with the tests.
const std = @import("std");
const almanac = @import("almanac");

pub fn main(init: std.process.Init) !void {
    const io = init.io;
    // README-BEGIN
    // Zones come from a database: the machine's zone files, and the embedded IANA data where it has
    // no such zone (Windows has none).
    var system = try almanac.System.open(init.gpa, io, .{ .embedded = &almanac.tzdb });
    defer system.close(io);
    var lisbon = try system.database.zone(io, "Europe/Lisbon");
    defer lisbon.release();

    // An instant read from RFC 3339 text, seen in Lisbon.
    const t = try almanac.text.parseTimestamp("2026-03-29T00:30:00Z", .{});
    const before = try almanac.Zoned.init(t, lisbon.get());

    // The same instant in the local zone: `$TZ`, or the machine's where it is unset.
    var local = try system.database.local(io, init.environ_map.get("TZ"));
    defer local.release();
    std.debug.assert((try almanac.toZoned(t, local.get())).timestamp.eql(before.timestamp));

    // A day later by the calendar is 23 hours later: the clocks went forward.
    const after = try before.add(try almanac.Span.fromSigned(.{ .days = 1 }), .constrain);
    const hours = try before.until(after, .{ .largest = .hour });

    var buffer: [128]u8 = undefined;
    var w: std.Io.Writer = .fixed(&buffer);
    try w.print("{f} -> {f}: {f}", .{ before, after, hours });
    std.debug.assert(std.mem.eql(u8, w.buffered(), "2026-03-29T00:30:00+00:00[Europe/Lisbon] -> 2026-03-30T00:30:00+01:00[Europe/Lisbon]: PT23H"));

    // Civil arithmetic: January 31 plus a month is February's last day, or refused.
    const jan31 = try almanac.Date.init(2024, 1, 31);
    const month = try almanac.Span.fromSigned(.{ .months = 1 });
    std.debug.assert((try jan31.add(month, .constrain)).eql(try almanac.Date.init(2024, 2, 29)));
    std.debug.assert(jan31.add(month, .reject) == error.OutOfRange);

    // A date by a pattern, both ways: this one is checked at compile time, `init` checks one from settings.
    const Day = almanac.Pattern(almanac.Date, .both);
    const day = Day.literal("%A, %-d %B %Y");
    const release = try day.read("Thursday, 12 November 2026", .{});
    w = .fixed(&buffer);
    try w.print("{f}", .{day.of(release, .{})});
    std.debug.assert(std.mem.eql(u8, w.buffered(), "Thursday, 12 November 2026"));

    // Every month's end from January 31, each reckoned from the start, and a month's second Tuesday.
    var ends = try jan31.every(month, .constrain);
    for ([_]u8{ 31, 29, 31, 30 }) |last| std.debug.assert((try ends.next()).?.day.widen(u8) == last);
    const november = try almanac.YearMonth.init(2026, 11);
    std.debug.assert((try november.nthWeekday(2, .tuesday)).eql(try almanac.Date.init(2026, 11, 10)));

    // A span as people write one.
    const wait = try almanac.Span.fromWords("1 hour and 30 minutes", .{});
    w = .fixed(&buffer);
    try w.print("{f}", .{wait.words(.{})});
    std.debug.assert(std.mem.eql(u8, w.buffered(), "1h 30m"));

    // Mail's and HTTP's own dates.
    const sent = try almanac.text.mail.read("Fri, 21 Nov 1997 09:55:06 -0600", .{});
    w = .fixed(&buffer);
    try almanac.text.http.write(&w, sent.timestamp);
    std.debug.assert(std.mem.eql(u8, w.buffered(), "Fri, 21 Nov 1997 15:55:06 GMT"));
    // README-END
}
