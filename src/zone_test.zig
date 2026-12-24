//! Zones: POSIX TZ strings parsed and evaluated (both hemispheres, rule times past 24 hours,
//! daylight saving all year), TZif files of the IANA database read (testdata/zoneinfo, compiled by
//! zic from tzdata 2026f, public domain) and checked against zdump's account of them, transitions
//! that change only an abbreviation passed over, fixed offsets, the cursor, and the reader and the
//! rules on arbitrary bytes.
const std = @import("std");
const shakedown = @import("shakedown");
const almanac = @import("almanac.zig");
const posix = @import("zone.zig").posix;
const tzif = @import("zone.zig").tzif;
const TimeZone = almanac.TimeZone;
const Timestamp = almanac.Timestamp;
const testing = std.testing;

const zoneinfo = @import("zoneinfo");
const new_york = zoneinfo.America_New_York;
const lisbon = zoneinfo.Europe_Lisbon;
const lord_howe = zoneinfo.Australia_Lord_Howe;
const apia = zoneinfo.Pacific_Apia;
const files = [_][]const u8{ new_york, lisbon, lord_howe, apia };

/// An instant at a UTC civil time.
fn utc(y: i16, mo: u8, d: u8, h: u8, mi: u8, s: u8) Timestamp {
    const dt: almanac.DateTime = .{ .date = almanac.Date.init(y, mo, d) catch unreachable, .time = almanac.Time.init(h, mi, s, 0) catch unreachable };
    return almanac.instant.fromDateTime(dt, .utc) catch unreachable;
}

fn later(t: Timestamp, seconds: i96) Timestamp {
    return t.add(.fromRaw(seconds * std.time.ns_per_s)) catch unreachable;
}

fn expectInfo(zone: *const TimeZone, at: Timestamp, offset: i32, dst: bool, abbreviation: []const u8) !void {
    const i = try zone.infoAt(at);
    errdefer std.debug.print("at {d}: {d} {} {s}\n", .{ at.raw(), i.offset.seconds.raw(), i.dst, i.abbreviation });
    try testing.expectEqual(offset, i.offset.seconds.raw());
    try testing.expectEqual(dst, i.dst);
    try testing.expectEqualStrings(abbreviation, i.abbreviation);
}

fn zoneOf(text: []const u8) !TimeZone {
    return TimeZone.posix(text);
}

test "POSIX strings: what is refused" {
    const refused = [_][]const u8{
        "",                           "EST",                     "EST5EDT",                      "ES5",
        "<AB>5",                      "EST25",                   "EST5EDT,M3.2.0",               "EST5EDT,M13.1.0,M11.1.0",
        "EST5EDT,M3.6.0,M11.1.0",     "EST5EDT,M3.2.7,M11.1.0",  "EST5EDT,J0,J1",                "EST5EDT,366,0",
        "EST5EDT,M3.2.0/168,M11.1.0", "EST5EDT,M3.2.0,M11.1.0x", "EST5:60",                      "<ABCDEFGHIJKLMNOPQ>5",
        "EST5EDT,M3.2.0,M11.1.0,J1",  "EST+5EDT+4,,",            "EST5EDT4,M3.2.0/2:60,M11.1.0", "5EST",
    };
    for (refused) |text| {
        errdefer std.debug.print("accepted {s}\n", .{text});
        try testing.expectError(error.Invalid, zoneOf(text));
    }
}

test "POSIX strings: North America, both edges of each transition" {
    const z = try zoneOf("EST5EDT,M3.2.0,M11.1.0");
    try testing.expectEqual(null, z.name());
    try expectInfo(&z, utc(2024, 3, 10, 6, 59, 59), -18000, false, "EST");
    try expectInfo(&z, utc(2024, 3, 10, 7, 0, 0), -14400, true, "EDT");
    try expectInfo(&z, utc(2024, 11, 3, 5, 59, 59), -14400, true, "EDT");
    try expectInfo(&z, utc(2024, 11, 3, 6, 0, 0), -18000, false, "EST");
    const next = (try z.nextTransition(utc(2024, 1, 1, 0, 0, 0))).?;
    try testing.expectEqual(utc(2024, 3, 10, 7, 0, 0), next.at);
    try testing.expectEqualStrings("EDT", next.info.abbreviation);
    try testing.expectEqual(utc(2024, 11, 3, 6, 0, 0), (try z.nextTransition(next.at)).?.at);
    try testing.expectEqual(utc(2024, 3, 10, 7, 0, 0), (try z.previousTransition(utc(2024, 6, 1, 0, 0, 0))).?.at);
    // Strictly before and after: at a transition, the previous is the one before it.
    try testing.expectEqual(utc(2023, 11, 5, 6, 0, 0), (try z.previousTransition(next.at)).?.at);
    try testing.expectEqual(utc(2024, 3, 10, 7, 0, 0), (try z.previousTransition(Timestamp.fromRaw(next.at.raw() + 1))).?.at);
    // Far years, where the rule alone governs.
    try expectInfo(&z, utc(9999, 7, 1, 0, 0, 0), -14400, true, "EDT");
    try expectInfo(&z, utc(-9999, 7, 1, 0, 0, 0), -14400, true, "EDT");
    try testing.expectEqual(null, try z.nextTransition(almanac.instant.max));
}

test "POSIX strings: the south, quoted names, half hours, times past 24 hours" {
    const howe = try zoneOf("<+1030>-10:30<+11>-11,M10.1.0,M4.1.0");
    try expectInfo(&howe, utc(2024, 1, 15, 0, 0, 0), 39600, true, "+11");
    try expectInfo(&howe, utc(2024, 4, 6, 14, 59, 59), 39600, true, "+11");
    try expectInfo(&howe, utc(2024, 4, 6, 15, 0, 0), 37800, false, "+1030");
    try expectInfo(&howe, utc(2024, 10, 5, 15, 30, 0), 39600, true, "+11");
    try testing.expectEqual(utc(2024, 10, 5, 15, 30, 0), (try howe.nextTransition(utc(2024, 6, 1, 0, 0, 0))).?.at);
    // Israel: the Friday before the last Sunday, as Thursday at 26:00.
    const israel = try zoneOf("IST-2IDT,M3.4.4/26,M10.5.0");
    try expectInfo(&israel, utc(2024, 3, 28, 23, 59, 59), 7200, false, "IST");
    try expectInfo(&israel, utc(2024, 3, 29, 0, 0, 0), 10800, true, "IDT");
    try expectInfo(&israel, utc(2024, 10, 26, 23, 0, 0), 7200, false, "IST");
    // Greenland: a negative rule time.
    const nuuk = try zoneOf("<-02>2<-01>,M3.5.0/-1,M10.5.0/0");
    // The last Sunday of March 2024 is the 31st; an hour before its midnight, in -02, is 01:00Z.
    try expectInfo(&nuuk, utc(2024, 3, 31, 0, 59, 59), -7200, false, "-02");
    try expectInfo(&nuuk, utc(2024, 3, 31, 1, 0, 0), -3600, true, "-01");
    // Julian days never count February 29; zero-based days do.
    const j = try zoneOf("AAA0BBB,J60/0,J61/0");
    try expectInfo(&j, utc(2024, 3, 1, 0, 0, 0), 3600, true, "BBB");
    try expectInfo(&j, utc(2024, 2, 29, 23, 59, 59), 0, false, "AAA");
    const z = try zoneOf("AAA0BBB,59/0,60/0");
    try expectInfo(&z, utc(2024, 2, 29, 0, 0, 0), 3600, true, "BBB");
    try expectInfo(&z, utc(2023, 3, 1, 0, 0, 0), 3600, true, "BBB");
}

test "POSIX strings: daylight saving all year, and no daylight saving" {
    const always = try zoneOf("EST5EDT,0/0,J365/25");
    for ([_]Timestamp{ utc(2024, 1, 1, 0, 0, 0), utc(2024, 1, 1, 5, 0, 0), utc(2024, 7, 1, 0, 0, 0), utc(2023, 12, 31, 23, 59, 59) }) |t|
        try expectInfo(&always, t, -14400, true, "EDT");
    try testing.expectEqual(null, try always.nextTransition(utc(2024, 1, 1, 0, 0, 0)));
    try testing.expectEqual(null, try always.previousTransition(utc(2024, 1, 1, 0, 0, 0)));
    // Each year's start at the instant of the next year's end.
    const onward = try zoneOf("EST5EDT,J365/24,0/1");
    for ([_]Timestamp{ utc(2020, 1, 1, 5, 0, 0), utc(2024, 1, 1, 5, 0, 0), utc(2024, 6, 1, 0, 0, 0) }) |t| {
        try expectInfo(&onward, t, -14400, true, "EDT");
        try testing.expectEqual(null, try onward.previousTransition(t));
        try testing.expectEqual(null, try onward.nextTransition(t));
    }
    const plain = try zoneOf("<-03>3");
    try expectInfo(&plain, utc(2024, 7, 1, 0, 0, 0), -10800, false, "-03");
    try testing.expectEqual(null, try plain.nextTransition(utc(2024, 7, 1, 0, 0, 0)));
}

test "POSIX strings: a rule whose start and end meet in most years changes in the others, however far apart" {
    // The day after February 28 is March 1, and the two meet, but in a leap year: none between 2096 and 2104.
    const leap = try zoneOf("AAA0BBB,J60/0,59/1");
    try expectInfo(&leap, utc(2100, 2, 28, 12, 0, 0), 3600, true, "BBB");
    try expectInfo(&leap, utc(2104, 2, 29, 12, 0, 0), 0, false, "AAA");
    for ([_]Timestamp{ utc(2096, 3, 1, 0, 0, 0), utc(2097, 7, 1, 0, 0, 0), utc(2103, 12, 31, 0, 0, 0) }) |t|
        try testing.expectEqual(utc(2104, 2, 29, 0, 0, 0), (try leap.nextTransition(t)).?.at);
    for ([_]Timestamp{ utc(2096, 3, 1, 0, 0, 1), utc(2102, 7, 1, 0, 0, 0), utc(2104, 2, 29, 0, 0, 0) }) |t|
        try testing.expectEqual(utc(2096, 3, 1, 0, 0, 0), (try leap.previousTransition(t)).?.at);
    // February's last Sunday is its fourth but where February 29 is a Sunday: 2060, 2088, then 2128.
    const sunday = try zoneOf("AAA0BBB,M2.5.0/0,M2.4.0/1");
    try testing.expectEqual(utc(2088, 2, 22, 0, 0, 0), (try sunday.nextTransition(utc(2060, 2, 29, 0, 0, 0))).?.at);
    for ([_]Timestamp{ utc(2088, 2, 29, 0, 0, 0), utc(2089, 1, 1, 0, 0, 0), utc(2110, 7, 1, 0, 0, 0) }) |t|
        try testing.expectEqual(utc(2128, 2, 22, 0, 0, 0), (try sunday.nextTransition(t)).?.at);
    for ([_]Timestamp{ utc(2110, 7, 1, 0, 0, 0), utc(2127, 12, 31, 0, 0, 0), utc(2128, 2, 22, 0, 0, 0) }) |t|
        try testing.expectEqual(utc(2088, 2, 29, 0, 0, 0), (try sunday.previousTransition(t)).?.at);
}

test "POSIX strings: a rule answers at every second an i64 counts" {
    const rule = try posix.parse("EST5EDT,M3.2.0,M11.1.0");
    // 400 years, after which the calendar and its weekdays repeat.
    const cycle = 146_097 * 86_400;
    const first = std.math.minInt(i64);
    const last = std.math.maxInt(i64);
    for ([_]i64{ first, first + 1, -(1 << 62), -cycle, 0, cycle, 1 << 62, last - 1, last }) |seconds| {
        errdefer std.debug.print("at {d}\n", .{seconds});
        const within = @mod(seconds, cycle);
        try testing.expectEqual(rule.at(within).offset, rule.at(seconds).offset);
        if (rule.next(seconds)) |n| {
            try testing.expect(n > seconds);
            try testing.expectEqual(rule.next(within).? - within, n - seconds);
        }
        if (rule.previous(seconds)) |p| {
            try testing.expect(p < seconds);
            try testing.expectEqual(within - rule.previous(within).?, seconds - p);
        }
    }
    try testing.expectEqual(null, rule.next(last));
    try testing.expectEqual(null, rule.previous(first));
    try testing.expect(rule.next(first) != null);
    try testing.expect(rule.previous(last) != null);
}

test "fixed offsets and UTC" {
    try expectInfo(&TimeZone.utc, utc(2024, 7, 1, 0, 0, 0), 0, false, "UTC");
    const india = TimeZone.fixed(try almanac.Offset.init(19800));
    try expectInfo(&india, utc(2024, 7, 1, 0, 0, 0), 19800, false, "+05:30");
    const odd = TimeZone.fixed(try almanac.Offset.init(-30));
    try expectInfo(&odd, utc(2024, 7, 1, 0, 0, 0), -30, false, "-00:00:30");
    try testing.expectEqual(null, try india.nextTransition(utc(2024, 7, 1, 0, 0, 0)));
}

test "TZif: New York from local mean time to the rule past the table" {
    var z = try TimeZone.fromTzif(testing.allocator, new_york, "America/New_York");
    defer z.free();
    try testing.expectEqualStrings("America/New_York", z.name().?);
    try expectInfo(&z, utc(1883, 11, 18, 16, 59, 59), -17762, false, "LMT");
    try expectInfo(&z, utc(1883, 11, 18, 17, 0, 0), -18000, false, "EST");
    try expectInfo(&z, utc(2024, 3, 10, 6, 59, 59), -18000, false, "EST");
    try expectInfo(&z, utc(2024, 3, 10, 7, 0, 0), -14400, true, "EDT");
    try expectInfo(&z, utc(2024, 11, 3, 6, 0, 0), -18000, false, "EST");
    try expectInfo(&z, utc(2100, 7, 1, 0, 0, 0), -14400, true, "EDT");
    try expectInfo(&z, utc(-9999, 1, 1, 0, 0, 0), -17762, false, "LMT");
    try testing.expectEqual(utc(1883, 11, 18, 17, 0, 0), (try z.nextTransition(utc(1800, 1, 1, 0, 0, 0))).?.at);
    try testing.expectEqual(utc(2024, 3, 10, 7, 0, 0), (try z.nextTransition(utc(2024, 1, 1, 0, 0, 0))).?.at);
    try testing.expectEqual(utc(2100, 3, 14, 7, 0, 0), (try z.nextTransition(utc(2100, 1, 1, 0, 0, 0))).?.at);
    try testing.expectEqual(utc(2099, 11, 1, 6, 0, 0), (try z.previousTransition(utc(2100, 1, 1, 0, 0, 0))).?.at);
    try testing.expectEqual(null, try z.previousTransition(utc(1883, 11, 18, 17, 0, 0)));
}

test "TZif: Lisbon's years on Central European time, where only the name changed" {
    var z = try TimeZone.fromTzif(testing.allocator, lisbon, null);
    defer z.free();
    try expectInfo(&z, utc(1992, 9, 27, 0, 59, 59), 3600, true, "WEST");
    try expectInfo(&z, utc(1992, 9, 27, 1, 0, 0), 3600, false, "CET");
    try expectInfo(&z, utc(1993, 7, 1, 0, 0, 0), 7200, true, "CEST");
    try expectInfo(&z, utc(1996, 3, 31, 1, 0, 0), 3600, true, "WEST");
    try expectInfo(&z, utc(1996, 10, 27, 1, 0, 0), 0, false, "WET");
    // WEST to CET keeps the offset: no transition, as Temporal counts them.
    try testing.expectEqual(utc(1993, 3, 28, 1, 0, 0), (try z.nextTransition(utc(1992, 9, 1, 0, 0, 0))).?.at);
    try testing.expectEqual(utc(1996, 10, 27, 1, 0, 0), (try z.nextTransition(utc(1995, 9, 24, 1, 0, 0))).?.at);
    try testing.expectEqual(utc(1992, 3, 29, 1, 0, 0), (try z.previousTransition(utc(1993, 3, 28, 1, 0, 0))).?.at);
}

test "TZif: Lord Howe's half hour, and Apia's lost day" {
    var howe = try TimeZone.fromTzif(testing.allocator, lord_howe, null);
    defer howe.free();
    try expectInfo(&howe, utc(2024, 4, 6, 14, 59, 59), 39600, true, "+11");
    try expectInfo(&howe, utc(2024, 4, 6, 15, 0, 0), 37800, false, "+1030");
    try expectInfo(&howe, utc(2024, 10, 5, 15, 30, 0), 39600, true, "+11");
    var samoa = try TimeZone.fromTzif(testing.allocator, apia, null);
    defer samoa.free();
    try expectInfo(&samoa, utc(2011, 12, 30, 9, 59, 59), -36000, true, "-10");
    try expectInfo(&samoa, utc(2011, 12, 30, 10, 0, 0), 50400, true, "+14");
    try expectInfo(&samoa, utc(2021, 4, 3, 14, 0, 0), 46800, false, "+13");
    try expectInfo(&samoa, utc(2200, 1, 1, 0, 0, 0), 46800, false, "+13");
    try testing.expectEqual(utc(2011, 12, 30, 10, 0, 0), (try samoa.nextTransition(utc(2011, 10, 1, 0, 0, 0))).?.at);
    try testing.expectEqual(null, try samoa.nextTransition(utc(2022, 1, 1, 0, 0, 0)));
}

/// A version 2 file of one type, New York's standard time, one transition to it at `at`, and New
/// York's rule past that.
fn lateTransitionFile(comptime at: i64) []const u8 {
    const zeros: [15]u8 = @splat(0);
    const when = comptime std.mem.toBytes(std.mem.nativeToBig(i64, at));
    const file = "TZif2" ++ zeros ++
        // isutcnt, isstdcnt, leapcnt, timecnt, typecnt, charcnt, and the version 1 block they give
        [_]u8{ 0, 0, 0, 0 } ++ [_]u8{ 0, 0, 0, 0 } ++ [_]u8{ 0, 0, 0, 0 } ++ [_]u8{ 0, 0, 0, 0 } ++ [_]u8{ 0, 0, 0, 1 } ++ [_]u8{ 0, 0, 0, 1 } ++
        [_]u8{ 0, 0, 0, 0, 0, 0 } ++ [_]u8{0} ++
        "TZif2" ++ zeros ++
        [_]u8{ 0, 0, 0, 0 } ++ [_]u8{ 0, 0, 0, 0 } ++ [_]u8{ 0, 0, 0, 0 } ++ [_]u8{ 0, 0, 0, 1 } ++ [_]u8{ 0, 0, 0, 1 } ++ [_]u8{ 0, 0, 0, 4 } ++
        // the transition, its type, the type (-18000 seconds, not daylight saving, abbreviation at 0)
        when ++ [_]u8{0} ++ [_]u8{ 0xff, 0xff, 0xb9, 0xb0, 0, 0 } ++ "EST\x00" ++ "\nEST5EDT,M3.2.0,M11.1.0\n";
    return file;
}

test "TZif: a transition past almanac's range, and the rule past it" {
    inline for (.{ 1 << 62, std.math.maxInt(i64) }) |at| {
        var z = try TimeZone.fromTzif(testing.allocator, lateTransitionFile(at), null);
        defer z.free();
        const noon = utc(2026, 7, 1, 12, 0, 0);
        try expectInfo(&z, noon, -18000, false, "EST");
        try testing.expectEqual(null, try z.nextTransition(noon));
        try testing.expectEqual(null, try z.previousTransition(noon));
        const civil = try almanac.instant.toDateTime(noon, .utc);
        try testing.expectEqual(1, z.candidates(civil).count);
        const resolved = try almanac.Zoned.fromDateTime(civil, &z, .compatible);
        try testing.expectEqual(utc(2026, 7, 1, 17, 0, 0), resolved.timestamp);
        try testing.expectEqual(utc(2026, 7, 1, 5, 0, 0), (try resolved.startOfDay()).timestamp);
    }
}

test "TZif: what the reader refuses" {
    const gpa = testing.allocator;
    try testing.expectError(error.Corrupt, tzif.parse(gpa, ""));
    try testing.expectError(error.Corrupt, tzif.parse(gpa, "TZif"));
    try testing.expectError(error.Corrupt, tzif.parse(gpa, new_york[0 .. new_york.len - 1]));
    var extra: [new_york.len + 1]u8 = undefined;
    @memcpy(extra[0..new_york.len], new_york);
    extra[new_york.len] = 'x';
    try testing.expectError(error.Corrupt, tzif.parse(gpa, &extra));
    // A version byte past 4.
    var v5 = new_york.*;
    v5[4] = '5';
    try testing.expectError(error.Corrupt, tzif.parse(gpa, &v5));
    // A leap second table in the first header only: the block it describes no longer fits.
    var leap = new_york.*;
    std.mem.writeInt(u32, leap[28..32], 1, .big);
    try testing.expectError(error.Corrupt, tzif.parse(gpa, &leap));
    try testing.expectError(error.LeapSeconds, tzif.parse(gpa, leapSecondFile()));
}

/// A version 1 file of one type and one leap second.
fn leapSecondFile() []const u8 {
    const zeros: [16]u8 = @splat(0);
    const file = "TZif" ++ zeros ++
        // isutcnt, isstdcnt, leapcnt, timecnt, typecnt, charcnt
        [_]u8{ 0, 0, 0, 0 } ++ [_]u8{ 0, 0, 0, 0 } ++ [_]u8{ 0, 0, 0, 1 } ++ [_]u8{ 0, 0, 0, 0 } ++ [_]u8{ 0, 0, 0, 1 } ++ [_]u8{ 0, 0, 0, 4 } ++
        // one type: offset 0, not daylight saving, abbreviation at 0; "UTC\0"; one leap second record
        [_]u8{ 0, 0, 0, 0, 0, 0 } ++ "UTC\x00" ++ [_]u8{ 0x04, 0xb2, 0x6c, 0x00, 0, 0, 0, 1 };
    return file;
}

fn linear(zone: *const TimeZone, seconds: i64) almanac.Offset {
    var current = zone.initial.offset;
    var last: ?i64 = null;
    for (zone.transitions, zone.kinds) |t, k| {
        if (t > seconds) break;
        current = zone.types[k].offset;
        last = t;
    }
    if (zone.footer) |f| {
        if (zone.transitions.len == 0 or (last != null and last.? == zone.transitions[zone.transitions.len - 1] and seconds > last.?))
            return f.at(seconds).offset;
    }
    return current;
}

fn anyLookups(_: void, case: *shakedown.Case) !void {
    const which = shakedown.gen.intRange(case.source, usize, 0, files.len - 1);
    var z = try TimeZone.fromTzif(testing.allocator, files[which], null);
    defer z.free();
    var cursor: TimeZone.Cursor = .{ .index = shakedown.gen.intRange(case.source, usize, 0, 1000) };
    // A run of nearby instants, as a caller with a cursor makes them.
    var seconds = shakedown.gen.intRange(case.source, i64, -4_000_000_000, 5_000_000_000);
    for (0..20) |_| {
        seconds += shakedown.gen.intRange(case.source, i64, -40_000_000, 40_000_000);
        const t: Timestamp = .fromRaw(@as(i96, seconds) * std.time.ns_per_s);
        const offset = try z.offsetAt(t);
        try testing.expectEqual(linear(&z, seconds), offset);
        try testing.expectEqual(offset, try z.offsetAtCursor(&cursor, t));
        // The next and previous transitions change the offset, and nothing between changes it.
        if (try z.nextTransition(t)) |n| {
            try testing.expect(n.at.compare(t) == .gt);
            try testing.expect((try z.offsetAt(later(n.at, -1))).seconds.compare(n.info.offset.seconds) != .eq);
            try testing.expectEqual(offset, try z.offsetAt(later(n.at, -1)));
        }
        // The previous transition is strictly before `t`, so it set the offset in force just before
        // `t`, which differs from `t`'s own when `t` is itself a transition.
        if (try z.previousTransition(t)) |p| {
            const just_before = try z.offsetAt(later(t, -1));
            try testing.expect(p.at.compare(t) == .lt);
            try testing.expectEqual(just_before, try z.offsetAt(p.at));
            try testing.expect((try z.offsetAt(later(p.at, -1))).seconds.compare(just_before.seconds) != .eq);
        }
    }
}

test "property: lookups agree with a linear scan, with any cursor, and transitions bound them" {
    try shakedown.check(testing.allocator, {}, anyLookups, .{
        .cases = 400,
        .seed = 0x7a1,
        // Lord Howe at the instant its daylight saving starts in 2035.
        .regressions = &.{"2:0:f8fd5b03:3:3:3:1984e20"},
    });
}

const rule_examples = [_][]const u8{
    "EST5EDT,M3.2.0,M11.1.0",          "<+1030>-10:30<+11>-11,M10.1.0,M4.1.0", "IST-2IDT,M3.4.4/26,M10.5.0",
    "<-02>2<-01>,M3.5.0/-1,M10.5.0/0", "EST5EDT,0/0,J365/25",                  "AAA0BBB,J60/0,J61/0",
    "WET0WEST,M3.5.0/1,M10.5.0",       "<-03>3",                               "AAA-24:59:59BBB,M1.1.0/-167,M12.5.6/167",
    "EST5EDT,J365/24,0/1",             "AAA0BBB,J60/0,59/1",                   "AAA0BBB,M2.5.0/0,M2.4.0/1",
};

fn anyRule(_: void, case: *shakedown.Case) !void {
    var buffer: [64]u8 = undefined;
    const text = shakedown.gen.mutated(case.source, &buffer, &rule_examples);
    const z = zoneOf(text) catch return;
    const seconds = shakedown.gen.intRange(case.source, i64, -300_000_000_000, 250_000_000_000);
    const t: Timestamp = .fromRaw(@as(i96, seconds) * std.time.ns_per_s);
    const offset = try z.offsetAt(t);
    // Where no change is told, there is none.
    if (try z.nextTransition(t) == null) {
        const on = shakedown.gen.intRange(case.source, i64, seconds, 250_000_000_000);
        try testing.expectEqual(offset, try z.offsetAt(Timestamp.fromRaw(@as(i96, on) * std.time.ns_per_s)));
    }
    if (try z.previousTransition(t) == null) {
        const back = shakedown.gen.intRange(case.source, i64, -300_000_000_001, seconds - 1);
        try testing.expectEqual(try z.offsetAt(later(t, -1)), try z.offsetAt(Timestamp.fromRaw(@as(i96, back) * std.time.ns_per_s)));
    }
    if (try z.nextTransition(t)) |n| {
        try testing.expect(n.at.compare(t) == .gt);
        try testing.expectEqual(offset, try z.offsetAt(later(n.at, -1)));
        try testing.expect(n.info.offset.seconds.compare(offset.seconds) != .eq);
    }
    if (try z.previousTransition(t)) |p| {
        try testing.expect(p.at.compare(t) == .lt);
        try testing.expectEqual(try z.offsetAt(later(t, -1)), try z.offsetAt(p.at));
        try testing.expect((try z.offsetAt(later(p.at, -1))).seconds.compare(p.info.offset.seconds) != .eq);
    }
}

test "fuzz: TZ strings on mutated rules parse or are refused, and what parses evaluates consistently" {
    try shakedown.check(testing.allocator, {}, anyRule, .{ .cases = 3000, .seed = 0x7a2 });
}

fn anyFile(_: void, case: *shakedown.Case) !void {
    var buffer: [4096]u8 = undefined;
    const bytes = shakedown.gen.mutated(case.source, &buffer, &files);
    var z = TimeZone.fromTzif(testing.allocator, bytes, "fuzzed") catch return;
    defer z.free();
    const seconds = shakedown.gen.intRange(case.source, i64, -300_000_000_000, 250_000_000_000);
    const t: Timestamp = .fromRaw(@as(i96, seconds) * std.time.ns_per_s);
    _ = try z.infoAt(t);
    if (try z.nextTransition(t)) |n| try testing.expect(n.at.compare(t) == .gt);
    if (try z.previousTransition(t)) |p| try testing.expect(p.at.compare(t) == .lt);
}

test "fuzz: the TZif reader on mutated files refuses or reads, and what it reads answers" {
    try shakedown.check(testing.allocator, {}, anyFile, .{ .cases = 3000, .seed = 0x7a3 });
}
