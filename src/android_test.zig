//! Android's one file of zones: names found in it where the directory has no file of their own, listed, and
//! loaded again when it changes; a file cut short or with places outside it refused, one of another kind passed
//! over; each read's failure and cancel; arbitrary bytes for the file; and Java's names for an offset. The file
//! is written here as Android's `ZoneCompactor` lays it out.
const std = @import("std");
const shakedown = @import("shakedown");
const almanac = @import("almanac.zig");
const android = @import("zone.zig").android;
const zoneinfo = @import("zoneinfo");
const Database = almanac.Database;
const testing = std.testing;

const Zone = struct { name: []const u8, start: u32, length: u32 };

/// The file: its header, its `index` and `data` after it.
fn file(buffer: []u8, index: []const Zone, data: []const u8) ![]const u8 {
    var w: std.Io.Writer = .fixed(buffer);
    const start: u32 = @intCast(android.Header.len + index.len * android.Entry.len);
    try w.writeAll("tzdata2026f\x00");
    for ([_]u32{ android.Header.len, start, @intCast(start + data.len) }) |n| try w.writeInt(u32, n, .big);
    for (index) |z| {
        try w.writeAll(z.name);
        try w.splatByteAll(0, 40 - z.name.len);
        for ([_]u32{ z.start, z.length, 0 }) |n| try w.writeInt(u32, n, .big);
    }
    try w.writeAll(data);
    return w.buffered();
}

const lisbon = zoneinfo.Europe_Lisbon;
const new_york = zoneinfo.America_New_York;
const both = lisbon ++ new_york;
const zones = [_]Zone{
    .{ .name = "America/New_York", .start = lisbon.len, .length = new_york.len },
    .{ .name = "Europe/Lisbon", .start = 0, .length = lisbon.len },
    // A link has its target's place.
    .{ .name = "Portugal", .start = 0, .length = lisbon.len },
};

/// A directory holding `tzdata`.
const Tree = struct {
    tmp: testing.TmpDir,

    fn init(data: []const u8) !Tree {
        var tmp = testing.tmpDir(.{});
        errdefer tmp.cleanup();
        try tmp.dir.writeFile(testing.io, .{ .sub_path = "tzdata", .data = data });
        return .{ .tmp = tmp };
    }

    fn deinit(t: *Tree) void {
        t.tmp.cleanup();
    }
};

fn summer(z: *const Database.Zone) !i32 {
    const dt: almanac.DateTime = .{ .date = try almanac.Date.init(2024, 7, 1) };
    return (try z.get().offsetAt(try almanac.instant.fromDateTime(dt, .utc))).seconds.raw();
}

fn expectSummer(db: *Database, name: []const u8, seconds: i32) !void {
    var z = try db.zone(testing.io, name);
    defer z.release();
    try testing.expectEqual(.system, z.source());
    try testing.expectEqualStrings(name, z.get().name().?);
    try testing.expectEqual(seconds, try summer(&z));
}

test "Android's file: a zone by its name, a link, and no other name" {
    var buffer: [16 << 10]u8 = undefined;
    var tree = try Tree.init(try file(&buffer, &zones, both));
    defer tree.deinit();
    const io = testing.io;
    // A file of its own is the zone's before one in `tzdata` is.
    try tree.tmp.dir.writeFile(io, .{ .sub_path = "Here", .data = new_york });
    var db = Database.init(testing.allocator, .{ .zoneinfo = .of(tree.tmp.dir), .embedded = &almanac.tzdb });
    defer db.deinit();
    try expectSummer(&db, "Europe/Lisbon", 3600);
    try expectSummer(&db, "Portugal", 3600);
    try expectSummer(&db, "America/New_York", -14400);
    try expectSummer(&db, "Here", -14400);
    for ([_][]const u8{ "Europe", "Europe/Lisbo", "europe/lisbon", "Europe/Lisbon/x" }) |name| {
        errdefer std.debug.print("{s}\n", .{name});
        try testing.expectError(error.ZoneNotFound, db.zone(io, name));
    }
    // One it does not have is the next source's.
    var tokyo = try db.zone(io, "Asia/Tokyo");
    defer tokyo.release();
    try testing.expectEqual(.embedded, tokyo.source());
}

test "Android's file: its names are listed, across more entries than one read takes" {
    var many: [150]Zone = undefined;
    var names: [150][8]u8 = undefined;
    for (&many, &names, 0..) |*z, *name, i| z.* = .{ .name = try std.mem.print(name, "Zone/{d:0>3}", .{i}), .start = 0, .length = lisbon.len };
    var buffer: [32 << 10]u8 = undefined;
    var tree = try Tree.init(try file(&buffer, &many, lisbon));
    defer tree.deinit();
    var db = Database.init(testing.allocator, .{ .zoneinfo = .of(tree.tmp.dir) });
    defer db.deinit();
    var found = try db.names(testing.io, testing.allocator, .{});
    defer found.deinit();
    // And UTC, which is always answered.
    try testing.expectEqual(151, found.items.len);
    try testing.expectEqualStrings("Zone/149", found.items[150]);
    try testing.expectEqualStrings("Zone/063", found.find("zone/063").?);
    for ([_][]const u8{ "Zone/000", "Zone/063", "Zone/064", "Zone/149" }) |name| try expectSummer(&db, name, 3600);
    try testing.expectError(error.TooLarge, db.names(testing.io, testing.allocator, .{ .max_names = 100 }));
}

test "Android's file: changed, its zones are loaded again; gone, they are dropped" {
    var buffer: [16 << 10]u8 = undefined;
    var tree = try Tree.init(try file(&buffer, &zones, both));
    defer tree.deinit();
    const io = testing.io;
    var db = Database.init(testing.allocator, .{ .zoneinfo = .of(tree.tmp.dir) });
    defer db.deinit();
    try expectSummer(&db, "Europe/Lisbon", 3600);
    try expectSummer(&db, "America/New_York", -14400);
    try testing.expectEqual(Database.Refreshed{}, try db.refresh(io));
    // The next release's file: New York is in it no more, and Lisbon has its rules.
    try tree.tmp.dir.deleteFile(io, "tzdata");
    try tree.tmp.dir.writeFile(io, .{ .sub_path = "tzdata", .data = try file(&buffer, &.{.{ .name = "Europe/Lisbon", .start = 0, .length = new_york.len }}, new_york) });
    try testing.expectEqual(Database.Refreshed{ .replaced = 1, .removed = 1 }, try db.refresh(io));
    try expectSummer(&db, "Europe/Lisbon", -14400);
    // A file of its own takes its place, and gives it back.
    try tree.tmp.dir.createDirPath(io, "Europe");
    try tree.tmp.dir.writeFile(io, .{ .sub_path = "Europe/Lisbon", .data = lisbon });
    try testing.expectEqual(Database.Refreshed{ .replaced = 1 }, try db.refresh(io));
    try expectSummer(&db, "Europe/Lisbon", 3600);
    try tree.tmp.dir.deleteFile(io, "Europe/Lisbon");
    try testing.expectEqual(Database.Refreshed{ .replaced = 1 }, try db.refresh(io));
    try expectSummer(&db, "Europe/Lisbon", -14400);
    try tree.tmp.dir.deleteFile(io, "tzdata");
    try testing.expectEqual(Database.Refreshed{ .removed = 1 }, try db.refresh(io));
}

test "Android's file: damaged it is Corrupt, and another's of its name is passed over" {
    var buffer: [16 << 10]u8 = undefined;
    const whole = try file(&buffer, &zones, both);
    var changed: [16 << 10]u8 = undefined;
    const Case = struct { at: usize, to: []const u8, want: anyerror, len: usize = 0 };
    const cases = [_]Case{
        // No header of Android's.
        .{ .at = 0, .to = "TZDATA", .want = error.ZoneNotFound },
        .{ .at = 11, .to = "x", .want = error.ZoneNotFound },
        .{ .at = 0, .to = "", .want = error.ZoneNotFound, .len = 10 },
        // The index in the header, after the zones, or no whole number of entries.
        .{ .at = 12, .to = "\x00\x00\x00\x04", .want = error.Corrupt },
        .{ .at = 12, .to = "\xff\x00\x00\x00", .want = error.Corrupt },
        .{ .at = 16, .to = "\x00\x00\x00\x30", .want = error.Corrupt },
        // The index cut; the zone before the file's end cut, or past it, or no zone, or larger than one may be.
        .{ .at = 0, .to = "", .want = error.Corrupt, .len = 100 },
        .{ .at = 0, .to = "", .want = error.Corrupt, .len = 24 + 3 * 52 + 100 },
        .{ .at = 24 + 52 + 40, .to = "\xff\xff\xff\x00", .want = error.Corrupt },
        .{ .at = 24 + 52 + 40, .to = "\x00\x00\x00\x01", .want = error.Corrupt },
        .{ .at = 24 + 52 + 44, .to = "\x00\x00\x00\x00", .want = error.Corrupt },
        .{ .at = 24 + 52 + 44, .to = "\x7f\x00\x00\x00", .want = error.TooLarge },
    };
    for (cases, 0..) |c, i| {
        errdefer std.debug.print("case {d}\n", .{i});
        @memcpy(changed[0..whole.len], whole);
        @memcpy(changed[c.at..][0..c.to.len], c.to);
        var tree = try Tree.init(changed[0..if (c.len == 0) whole.len else c.len]);
        defer tree.deinit();
        var db = Database.init(testing.allocator, .{ .zoneinfo = .of(tree.tmp.dir) });
        defer db.deinit();
        try testing.expectError(c.want, db.zone(testing.io, "Europe/Lisbon"));
    }
}

fn load(gpa: std.mem.Allocator, dir: std.Io.Dir, io: std.Io) !void {
    var db = Database.init(gpa, .{ .zoneinfo = .of(dir) });
    defer db.deinit();
    var z = try db.zone(io, "Europe/Lisbon");
    defer z.release();
    _ = try db.refresh(io);
    var names = try db.names(io, gpa, .{});
    names.deinit();
}

test "Android's file: a failed read, a cancel and memory running out leave nothing behind" {
    var buffer: [16 << 10]u8 = undefined;
    var tree = try Tree.init(try file(&buffer, &zones, both));
    defer tree.deinit();
    try testing.checkAllAllocationFailures(testing.allocator, load, .{ tree.tmp.dir, testing.io });
    const fio = try shakedown.FaultIo.init(testing.allocator, testing.io, .{});
    defer fio.deinit();
    const io = fio.io();
    // The header's read, the index's and the zone's.
    for ([_]u32{ 1, 2, 3 }) |n| {
        try fio.setPlan(&.{.{ .at = .{ .nth = .{ .call = .fileReadPositional, .n = n } }, .fault = .{ .fail = error.InputOutput } }});
        try testing.expectError(error.ReadFailed, load(testing.allocator, tree.tmp.dir, io));
        try fio.setPlan(&.{.{ .at = .{ .nth = .{ .call = .fileReadPositional, .n = n } }, .fault = .cancel }});
        try testing.expectError(error.Canceled, load(testing.allocator, tree.tmp.dir, io));
        try fio.setPlan(&.{.{ .at = .{ .nth = .{ .call = .fileReadPositional, .n = n } }, .fault = .{ .short = 1 } }});
        try load(testing.allocator, tree.tmp.dir, io);
    }
    try fio.setPlan(&.{.{ .at = .{ .nth = .{ .call = .dirOpenFile, .n = 1 } }, .fault = .{ .fail = error.AccessDenied } }});
    try testing.expectError(error.ReadFailed, load(testing.allocator, tree.tmp.dir, io));
    try testing.expectEqual(fio.count(.dirOpenFile) - 1, fio.count(.fileClose));
}

fn damaged(_: void, case: *shakedown.Case) anyerror!void {
    const s = case.source;
    var written: [16 << 10]u8 = undefined;
    const whole = try file(&written, &zones, both);
    var buffer: [16 << 10]u8 = undefined;
    const bytes = shakedown.gen.mutated(s, &buffer, &.{ whole, whole[0..200] });
    var tree = try Tree.init(bytes);
    defer tree.deinit();
    var db = Database.init(testing.allocator, .{ .zoneinfo = .of(tree.tmp.dir) });
    defer db.deinit();
    for ([_][]const u8{ "Europe/Lisbon", "America/New_York", "Asia/Tokyo" }) |name| {
        var z = db.zone(testing.io, name) catch |err| switch (err) {
            error.ZoneNotFound, error.Corrupt, error.TooLarge, error.LeapSeconds => continue,
            else => return err,
        };
        z.release();
    }
    var names = db.names(testing.io, testing.allocator, .{}) catch |err| switch (err) {
        error.Corrupt => return,
        else => return err,
    };
    names.deinit();
}

test "Android's file of arbitrary bytes is a zone's or an error" {
    try shakedown.check(testing.allocator, {}, damaged, .{ .cases = 300 });
}

test "Java's names for an offset: east is plus" {
    const Case = struct { []const u8, ?i32 };
    for ([_]Case{
        .{ "GMT+3", 3 * 3600 },  .{ "GMT-3", -3 * 3600 },    .{ "GMT+03:30", 12600 },
        .{ "GMT-0330", -12600 }, .{ "GMT+330", 12600 },      .{ "GMT+23:59", 86340 },
        .{ "GMT+0", 0 },         .{ "GMT", null },           .{ "GMT+", null },
        .{ "GMT+24", null },     .{ "GMT+3:60", null },      .{ "GMT+3:", null },
        .{ "GMT+:30", null },    .{ "GMT+3:5", null },       .{ "GMT+12345", null },
        .{ "GMT 3", null },      .{ "UTC+3", null },         .{ "GMT+3x", null },
        .{ "GMT+003:30", null }, .{ "Europe/Lisbon", null }, .{ "", null },
    }) |c| {
        errdefer std.debug.print("{s}\n", .{c[0]});
        try testing.expectEqual(c[1], android.customOffset(c[0]));
    }
}
