//! Resolution and zoned values (Temporal's semantics): candidates in gaps and folds, every
//! disambiguation and offset conflict policy, the start of a day the zone skips midnight on,
//! arithmetic and differences across a change of offset, rounding by a day's own length, spans
//! measured from a zoned value, and resolution against a brute-force search of a zone's offsets.
const std = @import("std");
const shakedown = @import("shakedown");
const almanac = @import("almanac.zig");
const zoneinfo = @import("zoneinfo");
const TimeZone = almanac.TimeZone;
const Zoned = almanac.Zoned;
const Span = almanac.Span;
const DateTime = almanac.DateTime;
const resolve = almanac.resolve;
const testing = std.testing;
const ns_per_s = std.time.ns_per_s;

fn dt(y: i16, mo: u8, d: u8, h: u8, mi: u8, s: u8) DateTime {
    return .{ .date = almanac.Date.init(y, mo, d) catch unreachable, .time = almanac.Time.init(h, mi, s, 0) catch unreachable };
}

fn utc(y: i16, mo: u8, d: u8, h: u8, mi: u8, s: u8) almanac.resolve.Epoch {
    return .fromRaw((almanac.instant.fromDateTime(dt(y, mo, d, h, mi, s), .utc) catch unreachable).raw());
}

fn offset(seconds: i32) almanac.Offset {
    return almanac.Offset.init(seconds) catch unreachable;
}

fn span(f: Span.Signed) Span {
    return Span.fromSigned(f) catch unreachable;
}

fn expectSpan(want: Span.Signed, got: Span) !void {
    if (!span(want).eql(got)) {
        std.debug.print("want {any}\n got {any}\n", .{ want, got });
        return error.TestUnexpectedResult;
    }
}

fn newYork() !TimeZone {
    return TimeZone.fromTzif(testing.allocator, zoneinfo.America_New_York, "America/New_York");
}

fn at(zone: *const TimeZone, d: DateTime) !Zoned {
    return Zoned.fromDateTime(d, zone, .reject);
}

test "candidates: none in a gap, two in a fold, one elsewhere" {
    var ny = try newYork();
    defer ny.free();
    try testing.expectEqual(0, ny.candidates(dt(2024, 3, 10, 2, 30, 0)).count);
    const fold = ny.candidates(dt(2024, 11, 3, 1, 30, 0));
    try testing.expectEqual(2, fold.count);
    try testing.expectEqual(utc(2024, 11, 3, 5, 30, 0), fold.earliest().?);
    try testing.expectEqual(utc(2024, 11, 3, 6, 30, 0), fold.latest().?);
    try testing.expectEqual(1, ny.candidates(dt(2024, 7, 1, 12, 0, 0)).count);
    try testing.expectEqual(1, TimeZone.utc.candidates(dt(2024, 7, 1, 12, 0, 0)).count);
}

test "disambiguation in a gap and a fold" {
    var ny = try newYork();
    defer ny.free();
    const gap = dt(2024, 3, 10, 2, 30, 0);
    try testing.expectEqual(utc(2024, 3, 10, 7, 30, 0), try resolve.resolve(&ny, gap, .compatible));
    try testing.expectEqual(utc(2024, 3, 10, 7, 30, 0), try resolve.resolve(&ny, gap, .later));
    try testing.expectEqual(utc(2024, 3, 10, 6, 30, 0), try resolve.resolve(&ny, gap, .earlier));
    try testing.expectError(error.Skipped, resolve.resolve(&ny, gap, .reject));
    const fold = dt(2024, 11, 3, 1, 30, 0);
    try testing.expectEqual(utc(2024, 11, 3, 5, 30, 0), try resolve.resolve(&ny, fold, .compatible));
    try testing.expectEqual(utc(2024, 11, 3, 5, 30, 0), try resolve.resolve(&ny, fold, .earlier));
    try testing.expectEqual(utc(2024, 11, 3, 6, 30, 0), try resolve.resolve(&ny, fold, .later));
    try testing.expectError(error.Ambiguous, resolve.resolve(&ny, fold, .reject));
    // The wall clock of the gap's resolution is moved past it.
    const z = try Zoned.fromDateTime(gap, &ny, .compatible);
    try testing.expect(z.dateTime().eql(dt(2024, 3, 10, 3, 30, 0)));
    try testing.expectEqualStrings("EDT", z.info().abbreviation);
    // The range's edge: a wall clock whose instant would precede it.
    try testing.expectError(error.OutOfRange, resolve.resolve(&TimeZone.fixed(offset(3600)), dt(-9999, 1, 1, 0, 0, 0), .compatible));
}

test "a written offset against the zone's: use, ignore, prefer, reject" {
    var ny = try newYork();
    defer ny.free();
    const fold = dt(2024, 11, 3, 1, 30, 0);
    try testing.expectEqual(utc(2024, 11, 3, 6, 30, 0), try resolve.resolveWithOffset(&ny, fold, offset(-18000), .prefer, .compatible, false));
    try testing.expectEqual(utc(2024, 11, 3, 5, 30, 0), try resolve.resolveWithOffset(&ny, fold, offset(-14400), .reject, .reject, false));
    try testing.expectEqual(utc(2024, 11, 3, 5, 30, 0), try resolve.resolveWithOffset(&ny, fold, offset(-10800), .prefer, .compatible, false));
    try testing.expectError(error.OffsetConflict, resolve.resolveWithOffset(&ny, fold, offset(-10800), .reject, .compatible, false));
    try testing.expectEqual(utc(2024, 11, 3, 4, 30, 0), try resolve.resolveWithOffset(&ny, fold, offset(-10800), .use, .compatible, false));
    try testing.expectEqual(utc(2024, 11, 3, 6, 30, 0), try resolve.resolveWithOffset(&ny, fold, offset(-10800), .ignore, .later, false));
    // Lisbon's local mean time, -0:36:45, written to the minute as -00:37.
    var lisbon = try TimeZone.fromTzif(testing.allocator, zoneinfo.Europe_Lisbon, null);
    defer lisbon.free();
    const old = dt(1900, 1, 1, 0, 0, 0);
    try testing.expectError(error.OffsetConflict, resolve.resolveWithOffset(&lisbon, old, offset(-2220), .reject, .compatible, false));
    try testing.expectEqual(utc(1900, 1, 1, 0, 36, 45), try resolve.resolveWithOffset(&lisbon, old, offset(-2220), .reject, .compatible, true));
}

test "the start of a day the zone skips midnight on" {
    // Brazil's old rule: daylight saving began at midnight.
    const brazil = try TimeZone.posix("<-03>3<-02>,M10.1.0/0,M2.3.0/0");
    try testing.expectEqual(utc(2017, 10, 1, 3, 0, 0), try resolve.startOfDay(&brazil, dt(2017, 10, 1, 0, 0, 0).date));
    const z = try (try Zoned.fromDateTime(dt(2017, 10, 1, 12, 0, 0), &brazil, .reject)).startOfDay();
    try testing.expect(z.dateTime().eql(dt(2017, 10, 1, 1, 0, 0)));
    try testing.expectEqual(utc(2017, 10, 2, 2, 0, 0), try resolve.startOfDay(&brazil, dt(2017, 10, 2, 0, 0, 0).date));
}

test "adding across a change of offset: days by the wall clock, hours on the timeline" {
    var ny = try newYork();
    defer ny.free();
    const z = try at(&ny, dt(2024, 3, 9, 12, 0, 0));
    try testing.expect((try z.add(span(.{ .days = 1 }), .constrain)).dateTime().eql(dt(2024, 3, 10, 12, 0, 0)));
    try testing.expect((try z.add(span(.{ .hours = 24 }), .constrain)).dateTime().eql(dt(2024, 3, 10, 13, 0, 0)));
    const before_fold = try at(&ny, dt(2024, 11, 3, 0, 30, 0));
    const one = try before_fold.add(span(.{ .hours = 1 }), .constrain);
    const two = try before_fold.add(span(.{ .hours = 2 }), .constrain);
    try testing.expect(one.dateTime().eql(dt(2024, 11, 3, 1, 30, 0)) and two.dateTime().eql(dt(2024, 11, 3, 1, 30, 0)));
    try testing.expectEqualStrings("EDT", one.info().abbreviation);
    try testing.expectEqualStrings("EST", two.info().abbreviation);
    // A month into a gap: 2024-02-10 02:30 plus a month is skipped, so `compatible` moves past it.
    const feb = try at(&ny, dt(2024, 2, 10, 2, 30, 0));
    try testing.expect((try feb.add(span(.{ .months = 1 }), .constrain)).dateTime().eql(dt(2024, 3, 10, 3, 30, 0)));
    try testing.expectError(error.OutOfRange, (try at(&ny, dt(2024, 1, 31, 12, 0, 0))).add(span(.{ .months = 1 }), .reject));
    try testing.expect((try z.subtract(span(.{ .days = 1, .hours = 1 }), .constrain)).dateTime().eql(dt(2024, 3, 8, 11, 0, 0)));
}

test "differences across a change of offset, and rounding them" {
    var ny = try newYork();
    defer ny.free();
    const a = try at(&ny, dt(2024, 3, 9, 12, 0, 0));
    const b = try at(&ny, dt(2024, 3, 10, 12, 0, 0));
    try expectSpan(.{ .hours = 23 }, try a.until(b, .{}));
    try expectSpan(.{ .days = 1 }, try a.until(b, .{ .largest = .day }));
    try expectSpan(.{ .days = -1 }, try b.until(a, .{ .largest = .day }));
    try expectSpan(.{ .days = 1 }, try b.since(a, .{ .largest = .day }));
    const c = try at(&ny, dt(2024, 3, 10, 11, 30, 0));
    try expectSpan(.{ .hours = 22, .minutes = 30 }, try a.until(c, .{ .largest = .day }));
    // 22.5 hours of a 23-hour day rounds up to the whole day.
    try expectSpan(.{ .days = 1 }, try a.until(c, .{ .largest = .day, .smallest = .hour, .mode = .half_expand }));
    try expectSpan(.{ .days = 1 }, try a.until(c, .{ .largest = .month, .smallest = .day, .mode = .half_expand }));
    try expectSpan(.{}, try a.until(c, .{ .largest = .month, .smallest = .day, .mode = .trunc }));
    // A month across the change, and different zones refused in date units.
    const d = try at(&ny, dt(2024, 4, 9, 12, 0, 0));
    try expectSpan(.{ .months = 1 }, try a.until(d, .{ .largest = .year }));
    const other = TimeZone.fixed(offset(-18000));
    const e = try Zoned.init(d.timestamp, &other);
    try testing.expectError(error.InvalidOptions, a.until(e, .{ .largest = .day }));
    _ = try a.until(e, .{ .largest = .hour });
}

test "two nameless zones are one where every rule of theirs is the same" {
    const zero = TimeZone.fixed(offset(0)).initial;
    const one = TimeZone.fixed(offset(3600)).initial;
    const two = TimeZone.fixed(offset(7200)).initial;
    // UTC, then from 1970 an hour ahead, and two hours ahead.
    const a: TimeZone = .{ .initial = zero, .transitions = &.{0}, .kinds = &.{1}, .types = &.{ zero, one } };
    const same: TimeZone = .{ .initial = zero, .transitions = &.{0}, .kinds = &.{1}, .types = &.{ zero, one } };
    const b: TimeZone = .{ .initial = zero, .transitions = &.{0}, .kinds = &.{1}, .types = &.{ zero, two } };
    const start = try at(&a, dt(2024, 7, 1, 12, 0, 0));
    const end = try at(&a, dt(2024, 7, 3, 12, 0, 0));
    try testing.expect(start.eql(try Zoned.init(start.timestamp, &same)));
    try expectSpan(.{ .days = 2 }, try start.until(try Zoned.init(end.timestamp, &same), .{ .largest = .day }));
    try testing.expect(!start.eql(try Zoned.init(start.timestamp, &b)));
    try testing.expectError(error.InvalidOptions, start.until(try Zoned.init(end.timestamp, &b), .{ .largest = .day }));
}

test "rounding a zoned value: by the day's own length, or by the wall clock" {
    var ny = try newYork();
    defer ny.free();
    const short = try at(&ny, dt(2024, 3, 10, 12, 0, 0));
    // 11 of the day's 23 hours: short of half.
    try testing.expect((try short.round(.{ .smallest = .day })).dateTime().eql(dt(2024, 3, 10, 0, 0, 0)));
    const plain = try at(&ny, dt(2024, 3, 12, 12, 0, 0));
    try testing.expect((try plain.round(.{ .smallest = .day })).dateTime().eql(dt(2024, 3, 13, 0, 0, 0)));
    try testing.expect((try plain.round(.{ .smallest = .hour, .increment = 6, .mode = .floor })).dateTime().eql(dt(2024, 3, 12, 12, 0, 0)));
    try testing.expectError(error.InvalidOptions, plain.round(.{ .smallest = .day, .increment = 2 }));
    try testing.expectError(error.InvalidOptions, plain.round(.{ .smallest = .month }));
    // In the fold, rounding keeps the offset in force: the second 01:30 stays the second.
    const second = try Zoned.fromDateTime(dt(2024, 11, 3, 1, 29, 50), &ny, .later);
    const rounded = try second.round(.{ .smallest = .minute });
    try testing.expect(rounded.dateTime().eql(dt(2024, 11, 3, 1, 30, 0)));
    try testing.expectEqualStrings("EST", rounded.info().abbreviation);
    try expectSpan(.{ .hours = 23 }, try short.hoursInDay());
    try expectSpan(.{ .hours = 25 }, try (try at(&ny, dt(2024, 11, 3, 12, 0, 0))).hoursInDay());
}

test "rounding to the day where the zone, past midnight, goes back to the date before" {
    // St. John's fell back at 00:01 in 2006, to 23:01 on October 28; Casey at 02:00 on March 5 in
    // 2010, to 23:00 on the 4th.
    const Row = struct { zone: []const u8, value: DateTime, at_utc: DateTime, start: DateTime, start_offset: i32, end: DateTime, end_offset: i32 };
    const rows = [_]Row{
        // The first 23:30 and the second, and the 29th's first half minute.
        .{ .zone = "America/St_Johns", .value = dt(2006, 10, 28, 23, 30, 0), .at_utc = dt(2006, 10, 29, 2, 0, 0), .start = dt(2006, 10, 28, 0, 0, 0), .start_offset = -9000, .end = dt(2006, 10, 29, 0, 0, 0), .end_offset = -9000 },
        .{ .zone = "America/St_Johns", .value = dt(2006, 10, 28, 23, 30, 0), .at_utc = dt(2006, 10, 29, 3, 0, 0), .start = dt(2006, 10, 28, 0, 0, 0), .start_offset = -9000, .end = dt(2006, 10, 29, 0, 0, 0), .end_offset = -12600 },
        .{ .zone = "America/St_Johns", .value = dt(2006, 10, 29, 0, 0, 30), .at_utc = dt(2006, 10, 29, 2, 30, 30), .start = dt(2006, 10, 29, 0, 0, 0), .start_offset = -9000, .end = dt(2006, 10, 30, 0, 0, 0), .end_offset = -12600 },
        .{ .zone = "Antarctica/Casey", .value = dt(2010, 3, 4, 23, 30, 0), .at_utc = dt(2010, 3, 4, 15, 30, 0), .start = dt(2010, 3, 4, 0, 0, 0), .start_offset = 39600, .end = dt(2010, 3, 5, 0, 0, 0), .end_offset = 28800 },
    };
    for (rows, 0..) |row, i| {
        errdefer std.debug.print("row {d}\n", .{i});
        var zone = try TimeZone.fromTzif(testing.allocator, almanac.tzdb.find(row.zone).?, row.zone);
        defer zone.free();
        const z = try Zoned.init(try almanac.instant.fromDateTime(row.at_utc, .utc), &zone);
        try testing.expect(z.dateTime().eql(row.value));
        for ([_]almanac.RoundingMode{ .trunc, .floor }) |mode| {
            const down = try z.round(.{ .smallest = .day, .mode = mode });
            try testing.expect(down.dateTime().eql(row.start));
            try testing.expectEqual(offset(row.start_offset), down.offset);
            try testing.expect(down.order(z) != .gt);
        }
        for ([_]almanac.RoundingMode{ .ceil, .expand }) |mode| {
            const up = try z.round(.{ .smallest = .day, .mode = mode });
            try testing.expect(up.dateTime().eql(row.end));
            try testing.expectEqual(offset(row.end_offset), up.offset);
            try testing.expect(up.order(z) == .gt);
        }
    }
}

test "spans measured from a zoned value" {
    var ny = try newYork();
    defer ny.free();
    const rel = (try at(&ny, dt(2024, 3, 9, 12, 0, 0))).relativeTo();
    try expectSpan(.{ .days = 1, .hours = 1 }, try span(.{ .hours = 24 }).round(.{ .largest = .day, .relative_to = rel }));
    try expectSpan(.{ .hours = 23 }, try span(.{ .days = 1 }).round(.{ .largest = .hour, .relative_to = rel }));
    try expectSpan(.{ .days = 1 }, try span(.{ .hours = 23 }).round(.{ .largest = .day, .relative_to = rel }));
    try testing.expectEqual(.lt, try Span.compare(span(.{ .days = 1 }), span(.{ .hours = 24 }), rel));
    try testing.expectEqual(.eq, try Span.compare(span(.{ .days = 1 }), span(.{ .hours = 23 }), rel));
    try testing.expectEqual(.gt, try Span.compare(span(.{ .days = 1 }), span(.{ .hours = 24 }), (try at(&ny, dt(2024, 11, 2, 12, 0, 0))).relativeTo()));
}

test "a span rounded from a fold's second instant: from that instant in time units, in days from the first as Temporal does" {
    var ny = try newYork();
    defer ny.free();
    const second = try Zoned.fromDateTime(dt(2024, 11, 3, 1, 30, 0), &ny, .later);
    try testing.expectEqualStrings("EST", second.info().abbreviation);
    const rel = second.relativeTo();
    const s = span(.{ .hours = 23, .minutes = 30 });
    try expectSpan(.{ .hours = 23, .minutes = 30 }, try s.round(.{ .largest = .hour, .smallest = .minute, .relative_to = rel }));
    try expectSpan(.{ .hours = 24, .minutes = 30 }, try s.round(.{ .largest = .day, .smallest = .minute, .relative_to = rel }));
    // The first day is 25 hours, so 24 are short of it and 25 fill it.
    try expectSpan(.{ .hours = 24 }, try span(.{ .hours = 22 }).round(.{ .largest = .day, .smallest = .hour, .increment = 12, .relative_to = rel }));
    try expectSpan(.{ .days = 1 }, try s.round(.{ .largest = .day, .smallest = .hour, .relative_to = rel }));
}

test "a span measured from a zoned value past the calendar is out of range" {
    var ny = try newYork();
    defer ny.free();
    const rule = try TimeZone.posix("EST5EDT,M3.2.0,M11.1.0");
    for ([_]*const TimeZone{ &ny, &rule }) |zone| {
        const rel = (try at(zone, dt(2024, 3, 9, 12, 0, 0))).relativeTo();
        for ([_]i64{ 100_000_000_000, 400_000_000, -400_000_000, -100_000_000_000 }) |hours| {
            errdefer std.debug.print("{d} hours\n", .{hours});
            const s = span(.{ .hours = hours });
            try testing.expectError(error.OutOfRange, s.total(.day, rel));
            try testing.expectError(error.OutOfRange, s.round(.{ .largest = .day, .relative_to = rel }));
        }
    }
}

/// Every offset the zone ever uses.
fn offsetsOf(zone: *const TimeZone, out: *std.ArrayList(i32)) !void {
    try out.append(testing.allocator, zone.initial.offset.seconds.raw());
    for (zone.types) |t| try out.append(testing.allocator, t.offset.seconds.raw());
    if (zone.footer) |f| {
        try out.append(testing.allocator, f.std.offset.seconds.raw());
        if (f.dst) |d| try out.append(testing.allocator, d.local.offset.seconds.raw());
    }
}

fn anyWallClock(_: void, case: *shakedown.Case) !void {
    const files = [_][]const u8{ zoneinfo.America_New_York, zoneinfo.Europe_Lisbon, zoneinfo.Australia_Lord_Howe, zoneinfo.Pacific_Apia };
    var zone = try TimeZone.fromTzif(testing.allocator, files[shakedown.gen.intRange(case.source, usize, 0, files.len - 1)], null);
    defer zone.free();
    // Near a transition most of the time, where gaps and folds are.
    var base = shakedown.gen.intRange(case.source, i64, -3_000_000_000, 4_000_000_000);
    if (shakedown.gen.intRange(case.source, u8, 0, 3) != 0) {
        if (zone.nextChange(.fromRaw(@as(i128, base) * ns_per_s))) |t| base = @intCast(@divFloor(t.raw(), ns_per_s));
    }
    const local: i128 = (@as(i128, base) + shakedown.gen.intRange(case.source, i64, -10_000, 10_000)) * ns_per_s;
    var offsets: std.ArrayList(i32) = .empty;
    defer offsets.deinit(testing.allocator);
    try offsetsOf(&zone, &offsets);
    // Brute force: each offset the zone uses, kept where it is the offset in force there.
    var brute: std.ArrayList(i128) = .empty;
    defer brute.deinit(testing.allocator);
    for (offsets.items, 0..) |o, i| {
        if (std.mem.findScalar(i32, offsets.items[0..i], o) != null) continue;
        const candidate = local - @as(i128, o) * ns_per_s;
        if (zone.offsetAtNanoseconds(.fromRaw(candidate)).seconds.widen(i32) == o) try brute.append(testing.allocator, candidate);
    }
    std.mem.sort(i128, brute.items, {}, std.sort.asc(i128));
    const c = zone.candidatesAt(.fromRaw(local));
    try testing.expectEqual(brute.items.len, c.count);
    for (brute.items, c.slice()) |want, got| try testing.expectEqual(want, got.raw());
    // `compatible` is the first candidate, or in a gap the wall clock at the offset before it.
    const want = if (brute.items.len > 0) brute.items[0] else local - @as(i128, zone.offsetAtNanoseconds(.fromRaw(local - std.time.ns_per_day)).seconds.raw()) * ns_per_s;
    try testing.expectEqual(want, (try resolve.resolveWallClock(&zone, .fromRaw(local), .compatible)).raw());
}

test "property: resolution agrees with a brute-force search of the zone's offsets" {
    try shakedown.check(testing.allocator, {}, anyWallClock, .{ .cases = 2000, .seed = 0x2d1 });
}
