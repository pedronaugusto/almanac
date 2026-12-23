//! The machine's database: what `open` opens `close` closes, on a failed `open` too; a machine with
//! no zone files reads the embedded data; a directory that is there and cannot be opened is an
//! error; a zone outlives the system it came from (under a quarantine allocator, where a use after
//! free faults); and a system moved after `open` reads as before. The directories are a temporary
//! tree's, and the machine's own opens are failed under shakedown's FaultIo, so no answer here
//! depends on the zone files of the machine that runs the tests.
const std = @import("std");
const shakedown = @import("shakedown");
const almanac = @import("almanac.zig");
const zoneinfo = @import("zoneinfo");
const System = almanac.System;
const testing = std.testing;
const windows = @import("builtin").target.os.tag == .windows;

/// A zoneinfo directory holding Lisbon alone, given to `open` by its path.
const Tree = struct {
    tmp: testing.TmpDir,

    fn init() !Tree {
        var tmp = testing.tmpDir(.{});
        errdefer tmp.cleanup();
        try tmp.dir.createDirPath(testing.io, "zoneinfo/Europe");
        try tmp.dir.writeFile(testing.io, .{ .sub_path = "zoneinfo/Europe/Lisbon", .data = zoneinfo.Europe_Lisbon });
        return .{ .tmp = tmp };
    }

    fn deinit(t: *Tree) void {
        t.tmp.cleanup();
    }

    /// The path of `name` in the tree, from the current directory.
    fn path(t: *const Tree, buffer: []u8, name: []const u8) ![]const u8 {
        return std.mem.print(buffer, ".zig-cache/tmp/{s}/{s}", .{ &t.tmp.sub_path, name });
    }
};

/// Lisbon's offset in July 2024, in seconds.
fn summerOffset(zone: *const almanac.Zone) !i32 {
    const dt: almanac.DateTime = .{ .date = try almanac.Date.init(2024, 7, 1) };
    return (try zone.get().offsetAt(try almanac.instant.fromDateTime(dt, .utc))).seconds.raw();
}

test "a system database closes what it opened" {
    var tree = try Tree.init();
    defer tree.deinit();
    var buffer: [128]u8 = undefined;
    const path = try tree.path(&buffer, "zoneinfo");
    const fio = try shakedown.FaultIo.init(testing.allocator, testing.io, .{});
    defer fio.deinit();
    const io = fio.io();
    // The zone files' directory, and `/etc` where there is a `localtime` link to read.
    const opened: u64 = if (windows) 1 else 2;
    {
        var system = try System.open(testing.allocator, io, .{ .zoneinfo_path = path, .embedded = &almanac.tzdb });
        defer system.close(io);
        var lisbon = try system.database.zone(io, "Europe/Lisbon");
        defer lisbon.release();
        try testing.expectEqual(.system, lisbon.source());
        var rule = try system.database.local(io, "EST5EDT,M3.2.0,M11.1.0");
        defer rule.release();
        // A lookup closes what it opens (a listing, where the file system ignores case).
        try testing.expectEqual(opened, fio.count(.dirOpenDir) - fio.count(.dirClose));
    }
    try testing.expectEqual(fio.count(.dirOpenDir), fio.count(.dirClose));
    if (windows) return;
    // `/etc` refused: the zone files' directory, already open, is closed.
    const closed = fio.count(.dirClose);
    try fio.setPlan(&.{.{ .at = .{ .nth = .{ .call = .dirOpenDir, .n = 1, .path = .{ .exact = "/etc" } } }, .fault = .{ .fail = error.AccessDenied } }});
    try testing.expectError(error.ReadFailed, System.open(testing.allocator, io, .{ .zoneinfo_path = path }));
    try testing.expectEqual(closed + 1, fio.count(.dirClose));
}

test "a missing zoneinfo falls back to the embedded data" {
    const fio = try shakedown.FaultIo.init(testing.allocator, testing.io, .{});
    defer fio.deinit();
    const io = fio.io();
    // A machine with none of the directories zone files are kept in.
    try fio.setPlan(&.{.{ .at = .{ .nth = .{ .call = .dirOpenDir, .n = 1, .path = .{ .suffix = "/zoneinfo" } } }, .fault = .{ .fail = error.FileNotFound }, .times = 0 }});
    {
        var system = try System.open(testing.allocator, io, .{ .embedded = &almanac.tzdb });
        defer system.close(io);
        var lisbon = try system.database.zone(io, "Europe/Lisbon");
        defer lisbon.release();
        try testing.expectEqual(.embedded, lisbon.source());
        try testing.expectEqual(3600, try summerOffset(&lisbon));
    }
    {
        // Nor the embedded data: UTC and fixed offsets alone.
        var system = try System.open(testing.allocator, io, .{});
        defer system.close(io);
        var utc = try system.database.zone(io, "UTC");
        defer utc.release();
        try testing.expectEqual(.builtin, utc.source());
        try testing.expectError(error.ZoneNotFound, system.database.zone(io, "Europe/Lisbon"));
    }
    // A path the caller gave is no guess: naming no directory, it is an error.
    var tree = try Tree.init();
    defer tree.deinit();
    var buffer: [128]u8 = undefined;
    for ([_][]const u8{ "nowhere", "zoneinfo/Europe/Lisbon" }) |name| {
        errdefer std.debug.print("{s}\n", .{name});
        try testing.expectError(error.NotFound, System.open(testing.allocator, io, .{ .zoneinfo_path = try tree.path(&buffer, name), .embedded = &almanac.tzdb }));
    }
}

test "an unreadable zoneinfo is ReadFailed" {
    var tree = try Tree.init();
    defer tree.deinit();
    var buffer: [128]u8 = undefined;
    const path = try tree.path(&buffer, "zoneinfo");
    const fio = try shakedown.FaultIo.init(testing.allocator, testing.io, .{});
    defer fio.deinit();
    const io = fio.io();
    try fio.setPlan(&.{.{ .at = .{ .nth = .{ .call = .dirOpenDir, .n = 1 } }, .fault = .{ .fail = error.AccessDenied } }});
    try testing.expectError(error.ReadFailed, System.open(testing.allocator, io, .{ .zoneinfo_path = path, .embedded = &almanac.tzdb }));
    try fio.setPlan(&.{.{ .at = .{ .nth = .{ .call = .dirOpenDir, .n = 1 } }, .fault = .cancel }});
    try testing.expectError(error.Canceled, System.open(testing.allocator, io, .{ .zoneinfo_path = path, .embedded = &almanac.tzdb }));
    if (windows) return;
    // The first of the machine's own that is there answers: refused, no later one is tried and the
    // embedded data does not stand in for it.
    const before = fio.count(.dirOpenDir);
    try fio.setPlan(&.{.{ .at = .{ .nth = .{ .call = .dirOpenDir, .n = 1 } }, .fault = .{ .fail = error.AccessDenied } }});
    try testing.expectError(error.ReadFailed, System.open(testing.allocator, io, .{ .embedded = &almanac.tzdb }));
    try testing.expectEqual(before + 1, fio.count(.dirOpenDir));
}

test "a zone outlives the system it came from" {
    var tree = try Tree.init();
    defer tree.deinit();
    const io = testing.io;
    var buffer: [128]u8 = undefined;
    var quarantine = shakedown.alloc.Quarantine.init(.{});
    defer quarantine.deinit();
    var system = try System.open(quarantine.allocator(), io, .{ .zoneinfo_path = try tree.path(&buffer, "zoneinfo") });
    var lisbon = system.database.zone(io, "Europe/Lisbon") catch |err| {
        system.close(io);
        return err;
    };
    defer lisbon.release();
    system.close(io);
    // Under the quarantine a freed zone would fault here.
    try testing.expectEqual(3600, try summerOffset(&lisbon));
    try testing.expectEqualStrings("Europe/Lisbon", lisbon.get().name().?);
}

test "a system may be moved after open" {
    var tree = try Tree.init();
    defer tree.deinit();
    const io = testing.io;
    var buffer: [128]u8 = undefined;
    const moved = try testing.allocator.create(System);
    defer testing.allocator.destroy(moved);
    var opened = try System.open(testing.allocator, io, .{ .zoneinfo_path = try tree.path(&buffer, "zoneinfo") });
    moved.* = opened;
    // A pointer into where it was opened would read this.
    opened = undefined;
    defer moved.close(io);
    var lisbon = try moved.database.zone(io, "Europe/Lisbon");
    defer lisbon.release();
    try testing.expectEqual(.system, lisbon.source());
    try testing.expectEqual(3600, try summerOffset(&lisbon));
}
