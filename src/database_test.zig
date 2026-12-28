//! The zone database: names read beneath the caller's zoneinfo directory and nothing else, in the
//! spelling its entries have, links followed while they stay beneath it, damaged and oversized files refused, the cache's handles,
//! the local zone from `$TZ` and the `localtime` link, a refresh that frees nothing in use (under
//! a quarantine allocator, where a use after free faults), and every read's failure and cancel
//! under shakedown's FaultIo.
const std = @import("std");
const shakedown = @import("shakedown");
const almanac = @import("almanac.zig");
const zoneinfo = @import("zoneinfo");
const Database = almanac.Database;
const tzdb = &almanac.tzdb;
const testing = std.testing;

/// A zoneinfo tree in a temporary directory, and an `etc` beside it.
const Tree = struct {
    tmp: testing.TmpDir,
    zones: std.Io.Dir,
    etc: std.Io.Dir,

    fn init() !Tree {
        const io = testing.io;
        var tmp = testing.tmpDir(.{});
        errdefer tmp.cleanup();
        try tmp.dir.createDirPath(io, "zoneinfo/America");
        try tmp.dir.createDirPath(io, "zoneinfo/Europe");
        try tmp.dir.createDirPath(io, "zoneinfo/US");
        try tmp.dir.createDirPath(io, "zoneinfo/Bad");
        try tmp.dir.createDirPath(io, "etc");
        try tmp.dir.writeFile(io, .{ .sub_path = "zoneinfo/America/New_York", .data = zoneinfo.America_New_York });
        try tmp.dir.writeFile(io, .{ .sub_path = "zoneinfo/Europe/Lisbon", .data = zoneinfo.Europe_Lisbon });
        try tmp.dir.writeFile(io, .{ .sub_path = "zoneinfo/Bad/Zone", .data = "TZif2 but nothing more" });
        try tmp.dir.writeFile(io, .{ .sub_path = "outside", .data = zoneinfo.Europe_Lisbon });
        const big: [2 << 20]u8 = @splat('x');
        try tmp.dir.writeFile(io, .{ .sub_path = "zoneinfo/Big", .data = &big });
        try tmp.dir.symLink(io, "../America/New_York", "zoneinfo/US/Eastern", .{});
        try tmp.dir.symLink(io, "../../outside", "zoneinfo/US/Escape", .{});
        try tmp.dir.symLink(io, "/etc/passwd", "zoneinfo/US/Absolute", .{});
        try tmp.dir.symLink(io, "Loop", "zoneinfo/Loop", .{});
        try tmp.dir.symLink(io, "/var/db/timezone/zoneinfo/Europe/Lisbon", "etc/localtime", .{});
        const zones = try tmp.dir.openDir(io, "zoneinfo", .{});
        const etc = try tmp.dir.openDir(io, "etc", .{});
        return .{ .tmp = tmp, .zones = zones, .etc = etc };
    }

    fn deinit(t: *Tree) void {
        t.zones.close(testing.io);
        t.etc.close(testing.io);
        t.tmp.cleanup();
    }
};

fn offsetAt(z: *const Database.Zone, y: i16, m: u8, d: u8) !i32 {
    const dt: almanac.DateTime = .{ .date = try almanac.Date.init(y, m, d) };
    return (try z.get().offsetAt(try almanac.instant.fromDateTime(dt, .utc))).seconds.raw();
}

test "names: read beneath the directory, links followed while they stay beneath it" {
    var tree = try Tree.init();
    defer tree.deinit();
    const io = testing.io;
    var db = Database.init(testing.allocator, .{ .zoneinfo = .of(tree.zones) });
    defer db.deinit();
    var ny = try db.zone(io, "America/New_York");
    defer ny.release();
    try testing.expectEqual(.system, ny.source());
    try testing.expectEqualStrings("America/New_York", ny.get().name().?);
    try testing.expectEqual(-14400, try offsetAt(&ny, 2024, 7, 1));
    // A second lookup is the cache's zone.
    var again = try db.zone(io, "America/New_York");
    defer again.release();
    try testing.expect(ny.same(&again));
    var eastern = try db.zone(io, "US/Eastern");
    defer eastern.release();
    try testing.expectEqual(-18000, try offsetAt(&eastern, 2024, 1, 1));
    for ([_][]const u8{ "../outside", "/etc/passwd", "America//New_York", "", "America/./New_York", "US/Escape", "US/Absolute", "Loop", "Nowhere/Zone", "America", "a b" }) |name| {
        errdefer std.debug.print("{s}\n", .{name});
        try testing.expectError(error.ZoneNotFound, db.zone(io, name));
    }
    try testing.expectError(error.Corrupt, db.zone(io, "Bad/Zone"));
    try testing.expectError(error.TooLarge, db.zone(io, "Big"));
    // UTC that no source has is the built-in one.
    var system_only = Database.init(testing.allocator, .{ .zoneinfo = .of(tree.zones) });
    defer system_only.deinit();
    var utc = try system_only.zone(io, "UTC");
    defer utc.release();
    try testing.expectEqual(.builtin, utc.source());
    try testing.expectError(error.ZoneNotFound, system_only.zone(io, "Asia/Tokyo"));
    // Only the embedded data: the tree's damaged file is not read, the embedded zone is.
    var embedded = Database.init(testing.allocator, .{ .embedded = tzdb });
    defer embedded.deinit();
    var bundled = try embedded.zone(io, "America/New_York");
    defer bundled.release();
    try testing.expectEqual(.embedded, bundled.source());
    try testing.expectEqual(-14400, try offsetAt(&bundled, 2024, 7, 1));
    try testing.expectError(error.ZoneNotFound, embedded.zone(io, "Bad/Zone"));
    // The system first, the embedded data only where the system has no such zone.
    var both = Database.init(testing.allocator, .{ .zoneinfo = .of(tree.zones), .embedded = tzdb });
    defer both.deinit();
    var tokyo = try both.zone(io, "Asia/Tokyo");
    defer tokyo.release();
    try testing.expectEqual(.embedded, tokyo.source());
    try testing.expectEqual(32400, try offsetAt(&tokyo, 2024, 7, 1));
    try testing.expectError(error.Corrupt, both.zone(io, "Bad/Zone"));
    try testing.expectEqualStrings("2026f", tzdb.version());
}

test "embedded data a caller gives is read as any zone's file is: a damaged entry is Corrupt, a cut one names nothing" {
    const io = testing.io;
    // One name, one file: the layout `tools/generate.zig` writes.
    const blob = "ATZB\x01" ++ "\x01x" ++ "\x00\x00\x00\x01" ++ "\x08Bad/Zone" ++ "\x00\x00\x00\x00" ++
        "\x00\x00\x00\x01" ++ "\x00\x00\x00\x16" ++ "TZif2 but nothing more";
    const damaged: almanac.Embedded = .{ .blob = blob };
    try testing.expectEqualStrings("x", damaged.version());
    try testing.expectEqual(1, damaged.count());
    var db = Database.init(testing.allocator, .{ .embedded = &damaged });
    defer db.deinit();
    try testing.expectError(error.Corrupt, db.zone(io, "Bad/Zone"));
    for (0..blob.len) |len| {
        const cut: almanac.Embedded = .{ .blob = blob[0..len] };
        _ = cut.version();
        _ = cut.count();
        try testing.expectEqual(null, cut.find("Bad/Zone"));
    }
    // A version longer than what is left of the blob: no version, so no count after it.
    const short: almanac.Embedded = .{ .blob = "ATZB\x01" ++ "\xff" ++ "2026f and more" };
    try testing.expectEqualStrings("", short.version());
    try testing.expectEqual(0, short.count());
}

test "names: one whose link leaves the directory is the embedded data's, and UTC the built-in one where nothing else has it" {
    var tree = try Tree.init();
    defer tree.deinit();
    const io = testing.io;
    try tree.zones.createDirPath(io, "Asia");
    try tree.zones.symLink(io, "/nowhere/zoneinfo/Asia/Tokyo", "Asia/Tokyo", .{});
    try tree.zones.symLink(io, "../outside", "UTC", .{});
    try tree.zones.symLink(io, "Paris", "Europe/Paris", .{});
    var both = Database.init(testing.allocator, .{ .zoneinfo = .of(tree.zones), .embedded = tzdb });
    defer both.deinit();
    for ([_][]const u8{ "Asia/Tokyo", "UTC", "Europe/Paris" }) |name| {
        errdefer std.debug.print("{s}\n", .{name});
        var z = try both.zone(io, name);
        defer z.release();
        try testing.expectEqual(.embedded, z.source());
        try testing.expectEqualStrings(name, z.get().name().?);
    }
    var system_only = Database.init(testing.allocator, .{ .zoneinfo = .of(tree.zones) });
    defer system_only.deinit();
    var utc = try system_only.zone(io, "UTC");
    defer utc.release();
    try testing.expectEqual(.builtin, utc.source());
    for ([_][]const u8{ "Asia/Tokyo", "Europe/Paris" }) |name| try testing.expectError(error.ZoneNotFound, system_only.zone(io, name));
    // A zone read from the directory, whose link leaves it now: dropped, then the embedded one.
    var eastern = try both.zone(io, "US/Eastern");
    defer eastern.release();
    try testing.expectEqual(.system, eastern.source());
    try tree.zones.deleteFile(io, "US/Eastern");
    try tree.zones.symLink(io, "../../outside", "US/Eastern", .{});
    try testing.expectEqual(Database.Refreshed{ .removed = 1 }, try both.refresh(io));
    var embedded = try both.zone(io, "US/Eastern");
    defer embedded.release();
    try testing.expectEqual(.embedded, embedded.source());
}

test "the built-in UTC is the zone of that name: written so, and one zone with UTC from any source" {
    const io = testing.io;
    var none = Database.init(testing.allocator, .{});
    defer none.deinit();
    var z = try none.zone(io, "UTC");
    defer z.release();
    try testing.expectEqual(.builtin, z.source());
    try testing.expectEqualStrings("UTC", z.get().name().?);
    var parsed = try almanac.text.parseZoned(&none, io, "2024-07-01T12:00:00Z[UTC]", .{});
    defer parsed.release();
    var buffer: [almanac.Zoned.max_text_len]u8 = undefined;
    try testing.expectEqualStrings("2024-07-01T12:00:00+00:00[UTC]", try std.mem.print(&buffer, "{f}", .{parsed.zoned}));
    var embedded = Database.init(testing.allocator, .{ .embedded = tzdb });
    defer embedded.deinit();
    var bundled = try embedded.zone(io, "UTC");
    defer bundled.release();
    try testing.expectEqual(.embedded, bundled.source());
    const later = try almanac.Zoned.init(try almanac.instant.fromDateTime(.{ .date = try almanac.Date.init(2024, 7, 3) }, .utc), bundled.get());
    const from = try almanac.Zoned.init(try almanac.instant.fromDateTime(.{ .date = try almanac.Date.init(2024, 7, 1) }, .utc), z.get());
    try testing.expect((try from.until(later, .{ .largest = .day })).eql(try almanac.Span.fromSigned(.{ .days = 2 })));
}

test "names: a zone's own spelling and no other, whatever the file system makes of case" {
    var tree = try Tree.init();
    defer tree.deinit();
    const io = testing.io;
    // A link to a directory, the rest of the name past it.
    try tree.zones.symLink(io, "America", "Old", .{ .is_directory = true });
    var db = Database.init(testing.allocator, .{ .zoneinfo = .of(tree.zones), .embedded = tzdb });
    defer db.deinit();
    for ([_][]const u8{ "Europe/Lisbon", "US/Eastern", "Old/New_York" }) |name| {
        errdefer std.debug.print("{s}\n", .{name});
        var z = try db.zone(io, name);
        defer z.release();
        try testing.expectEqual(.system, z.source());
        try testing.expectEqualStrings(name, z.get().name().?);
    }
    for ([_][]const u8{ "europe/Lisbon", "Europe/lisbon", "EUROPE/LISBON", "Europe/LisboN", "us/Eastern", "US/eastern", "old/New_York", "Old/new_york" }) |name| {
        errdefer std.debug.print("{s}\n", .{name});
        try testing.expectError(error.ZoneNotFound, db.zone(io, name));
    }
    // The cache holds the zones, each once.
    var guard = try db.cache.read(io);
    defer guard.deinit(io);
    try testing.expectEqual(3, guard.value().entries.count());
}

test "the local zone: $TZ as POSIX reads it, else the localtime link" {
    var tree = try Tree.init();
    defer tree.deinit();
    const io = testing.io;
    var db = Database.init(testing.allocator, .{ .zoneinfo = .of(tree.zones), .localtime = .of(tree.etc) });
    defer db.deinit();
    var named = try db.local(io, "Europe/Lisbon");
    defer named.release();
    try testing.expectEqualStrings("Europe/Lisbon", named.get().name().?);
    var colon = try db.local(io, ":America/New_York");
    defer colon.release();
    try testing.expectEqualStrings("America/New_York", colon.get().name().?);
    var rule = try db.local(io, "EST5EDT,M3.2.0,M11.1.0");
    defer rule.release();
    try testing.expectEqual(.builtin, rule.source());
    try testing.expectEqual(-14400, try offsetAt(&rule, 2024, 7, 1));
    var empty = try db.local(io, "");
    defer empty.release();
    try testing.expectEqualStrings("UTC", (try empty.get().infoAt(almanac.instant.min)).abbreviation);
    try testing.expectError(error.ZoneNotFound, db.local(io, "Not a zone"));
    if (@import("builtin").target.os.tag == .windows) {
        // Unset on Windows, which has no localtime link: the system's own zone, by its time zone
        // key through CLDR, read from the embedded data, never a file of the zoneinfo tree.
        var windows = Database.init(testing.allocator, .{ .zoneinfo = .of(tree.zones), .embedded = tzdb });
        defer windows.deinit();
        var own = try windows.local(io, null);
        defer own.release();
        try testing.expect(own.source() != .system);
        return;
    }
    // Unset: the localtime link's target, past "zoneinfo/".
    var system = try db.local(io, null);
    defer system.release();
    try testing.expectEqualStrings("Europe/Lisbon", system.get().name().?);
    // With no localtime at all, UTC.
    var bare = Database.init(testing.allocator, .{ .zoneinfo = .of(tree.zones) });
    defer bare.deinit();
    var none = try bare.local(io, null);
    defer none.release();
    try testing.expectEqual(.builtin, none.source());
}

test "refresh: a changed file is a new zone, and the old one lives while held" {
    var tree = try Tree.init();
    defer tree.deinit();
    const io = testing.io;
    var quarantine = shakedown.alloc.Quarantine.init(.{});
    defer quarantine.deinit();
    var db = Database.init(quarantine.allocator(), .{ .zoneinfo = .of(tree.zones) });
    defer db.deinit();
    var old = try db.zone(io, "America/New_York");
    defer old.release();
    try testing.expectEqual(Database.Refreshed{}, try db.refresh(io));
    // The file now holds Lisbon's rules.
    try tree.zones.deleteFile(io, "America/New_York");
    try tree.zones.writeFile(io, .{ .sub_path = "America/New_York", .data = zoneinfo.Europe_Lisbon });
    try testing.expectEqual(Database.Refreshed{ .replaced = 1 }, try db.refresh(io));
    var fresh = try db.zone(io, "America/New_York");
    defer fresh.release();
    try testing.expect(!old.same(&fresh));
    try testing.expectEqual(3600, try offsetAt(&fresh, 2024, 7, 1));
    // The old block was not freed: under the quarantine a freed one would fault here.
    try testing.expectEqual(-14400, try offsetAt(&old, 2024, 7, 1));
    try tree.zones.deleteFile(io, "America/New_York");
    try testing.expectEqual(Database.Refreshed{ .removed = 1 }, try db.refresh(io));
    try testing.expectEqual(3600, try offsetAt(&fresh, 2024, 7, 1));
}

test "refresh: a name whose link reaches another file now, or none" {
    var tree = try Tree.init();
    defer tree.deinit();
    const io = testing.io;
    var db = Database.init(testing.allocator, .{ .zoneinfo = .of(tree.zones) });
    defer db.deinit();
    var old = try db.zone(io, "US/Eastern");
    defer old.release();
    try testing.expectEqual(Database.Refreshed{}, try db.refresh(io));
    // The link's first target is left as it was.
    try tree.zones.deleteFile(io, "US/Eastern");
    try tree.zones.symLink(io, "../Europe/Lisbon", "US/Eastern", .{});
    try testing.expectEqual(Database.Refreshed{ .replaced = 1 }, try db.refresh(io));
    var fresh = try db.zone(io, "US/Eastern");
    defer fresh.release();
    try testing.expectEqual(3600, try offsetAt(&fresh, 2024, 7, 1));
    try testing.expectEqualStrings("US/Eastern", fresh.get().name().?);
    try testing.expectEqual(-14400, try offsetAt(&old, 2024, 7, 1));
    // A file of its own in the link's place.
    try tree.zones.deleteFile(io, "US/Eastern");
    try tree.zones.writeFile(io, .{ .sub_path = "US/Eastern", .data = zoneinfo.America_New_York });
    try testing.expectEqual(Database.Refreshed{ .replaced = 1 }, try db.refresh(io));
    // A link out of the directory, which names no zone; then none at all.
    try tree.zones.deleteFile(io, "US/Eastern");
    try tree.zones.symLink(io, "../../outside", "US/Eastern", .{});
    try testing.expectEqual(Database.Refreshed{ .removed = 1 }, try db.refresh(io));
    try testing.expectError(error.ZoneNotFound, db.zone(io, "US/Eastern"));
    try tree.zones.deleteFile(io, "US/Eastern");
    try tree.zones.symLink(io, "../Europe/Lisbon", "US/Eastern", .{});
    var again = try db.zone(io, "US/Eastern");
    defer again.release();
    try tree.zones.deleteFile(io, "US/Eastern");
    try testing.expectEqual(Database.Refreshed{ .removed = 1 }, try db.refresh(io));
}

test "every read's failure and cancel, and the cache left as it was" {
    var tree = try Tree.init();
    defer tree.deinit();
    const fio = try shakedown.FaultIo.init(testing.allocator, testing.io, .{});
    defer fio.deinit();
    const io = fio.io();
    var db = Database.init(testing.allocator, .{ .zoneinfo = .of(tree.zones) });
    defer db.deinit();
    try fio.setPlan(&.{.{ .at = .{ .nth = .{ .call = .dirOpenFile, .n = 1 } }, .fault = .{ .fail = error.AccessDenied } }});
    try testing.expectError(error.ReadFailed, db.zone(io, "America/New_York"));
    try fio.setPlan(&.{.{ .at = .{ .nth = .{ .call = .dirOpenFile, .n = 1 } }, .fault = .cancel }});
    try testing.expectError(error.Canceled, db.zone(io, "America/New_York"));
    try fio.setPlan(&.{.{ .at = .{ .nth = .{ .call = .fileReadPositional, .n = 1 } }, .fault = .{ .fail = error.InputOutput } }});
    try testing.expectError(error.ReadFailed, db.zone(io, "America/New_York"));
    // A short read is read on: the zone loads whole.
    try fio.setPlan(&.{.{ .at = .{ .nth = .{ .call = .fileReadPositional, .n = 1 } }, .fault = .{ .short = 1 } }});
    var short = try db.zone(io, "America/New_York");
    defer short.release();
    try testing.expectEqual(-14400, try offsetAt(&short, 2024, 7, 1));
    try fio.setPlan(&.{});
    var ny = try db.zone(io, "America/New_York");
    defer ny.release();
    try testing.expectEqual(-14400, try offsetAt(&ny, 2024, 7, 1));
}

fn listed(names: *const Database.ZoneNames, wanted: []const u8) bool {
    for (names.items) |name| if (std.mem.eql(u8, name, wanted)) return true;
    return false;
}

test "zone names: what the directory and the embedded data have, sorted, each once" {
    var tree = try Tree.init();
    defer tree.deinit();
    const io = testing.io;
    // A second copy of the zones, a file that is none, and a directory a link reaches.
    try tree.zones.createDirPath(io, "posix/Europe");
    try tree.zones.writeFile(io, .{ .sub_path = "posix/Europe/Lisbon", .data = zoneinfo.Europe_Lisbon });
    try tree.zones.writeFile(io, .{ .sub_path = "posixrules", .data = zoneinfo.America_New_York });
    try tree.zones.writeFile(io, .{ .sub_path = "tzdata.zi", .data = "# version 2026f\n" });
    try tree.zones.writeFile(io, .{ .sub_path = "empty", .data = "" });
    try tree.zones.createDirPath(io, "America/Argentina");
    try tree.zones.writeFile(io, .{ .sub_path = "America/Argentina/Ushuaia", .data = zoneinfo.America_New_York });
    try tree.zones.symLink(io, "Europe", "Old", .{});
    var db = Database.init(testing.allocator, .{ .zoneinfo = .of(tree.zones) });
    defer db.deinit();
    var system = try db.names(io, testing.allocator, .{});
    defer system.deinit();
    // `Bad/Zone` begins as a zone's file does; `Big` does not, and the links that leave or go round reach none.
    const want = [_][]const u8{ "America/Argentina/Ushuaia", "America/New_York", "Bad/Zone", "Europe/Lisbon", "US/Eastern", "UTC" };
    try testing.expectEqual(want.len, system.items.len);
    for (want, system.items) |name, found| try testing.expectEqualStrings(name, found);
    // A name typed in any case becomes the one `zone` takes.
    try testing.expectEqualStrings("Europe/Lisbon", system.find("europe/LISBON").?);
    try testing.expectEqual(null, system.find("Europe/Porto"));
    var both = Database.init(testing.allocator, .{ .zoneinfo = .of(tree.zones), .embedded = tzdb });
    defer both.deinit();
    var all = try both.names(io, testing.allocator, .{});
    defer all.deinit();
    for ([_][]const u8{ "Asia/Tokyo", "Europe/Lisbon", "Bad/Zone", "UTC" }) |name| try testing.expect(listed(&all, name));
    for (all.items[0 .. all.items.len - 1], all.items[1..]) |a, b| try testing.expectEqual(std.math.Order.lt, std.mem.order(u8, a, b));
    // No source: UTC, which is always answered.
    var none = Database.init(testing.allocator, .{});
    defer none.deinit();
    var only = try none.names(io, testing.allocator, .{ .max_names = 1 });
    defer only.deinit();
    try testing.expectEqual(1, only.items.len);
    try testing.expectError(error.TooLarge, both.names(io, testing.allocator, .{ .max_names = 100 }));
}

test "the embedded data's names: as many as it counts, each found; cut anywhere, no more than are whole" {
    var it = tzdb.names();
    var count: usize = 0;
    while (it.next()) |name| : (count += 1) if (count % 50 == 0) try testing.expect(tzdb.find(name) != null);
    try testing.expectEqual(tzdb.count(), count);
    const blob = "ATZB\x01" ++ "\x01x" ++ "\x00\x00\x00\x02" ++ "\x03UTC" ++ "\x00\x00\x00\x00" ++ "\x03GMT" ++ "\x00\x00\x00\x00";
    for (0..blob.len + 1) |len| {
        const cut: @TypeOf(tzdb.*) = .{ .blob = blob[0..len] };
        var names = cut.names();
        var whole: usize = 0;
        while (names.next()) |_| whole += 1;
        // The header is 11 bytes and each name 8.
        try testing.expectEqual(if (len < 11) 0 else @divFloor(len - 11, 8), whole);
    }
}

fn namesUnder(gpa: std.mem.Allocator, db: *const Database, io: std.Io) !void {
    var names = try db.names(io, gpa, .{});
    names.deinit();
}

test "zone names: memory running out, a failed read and a cancel leave nothing behind" {
    var tree = try Tree.init();
    defer tree.deinit();
    var db = Database.init(testing.allocator, .{ .zoneinfo = .of(tree.zones) });
    defer db.deinit();
    try testing.checkAllAllocationFailures(testing.allocator, namesUnder, .{ &db, testing.io });
    const fio = try shakedown.FaultIo.init(testing.allocator, testing.io, .{});
    defer fio.deinit();
    const io = fio.io();
    try fio.setPlan(&.{.{ .at = .{ .nth = .{ .call = .dirOpenFile, .n = 1 } }, .fault = .{ .fail = error.AccessDenied } }});
    try testing.expectError(error.ReadFailed, db.names(io, testing.allocator, .{}));
    try fio.setPlan(&.{.{ .at = .{ .nth = .{ .call = .dirOpenFile, .n = 2 } }, .fault = .cancel }});
    try testing.expectError(error.Canceled, db.names(io, testing.allocator, .{}));
}
