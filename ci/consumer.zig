//! What a project that depends on almanac and nothing else writes. Built by
//! `zig build check-consumer` with no packages to fetch beyond aegis, so
//! almanac's build.zig must work without any of its own CI dependencies.
const std = @import("std");
const almanac = @import("almanac");

pub fn main(init: std.process.Init) !void {
    var db = almanac.Database.init(init.gpa, .{ .embedded = &almanac.tzdb });
    defer db.deinit();
    var lisbon = try db.zone(init.io, .init("Europe/Lisbon"));
    defer lisbon.release();
    const t = try almanac.text.parseTimestamp(.init("2026-03-29T00:30:00Z"), .{});
    _ = try almanac.Zoned.init(t, lisbon.get());
}
