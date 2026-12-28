//! What a project that depends on almanac and nothing else writes. Built by
//! `zig build check-consumer` with no packages to fetch beyond aegis, so
//! almanac's build.zig must work without any of its own CI dependencies.
const std = @import("std");
const almanac = @import("almanac");

pub fn main(init: std.process.Init) !void {
    var db = almanac.Database.init(init.gpa, .{ .embedded = &almanac.tzdb });
    defer db.deinit();
    var lisbon = try db.zone(init.io, "Europe/Lisbon");
    defer lisbon.release();
    const t = try almanac.text.parseTimestamp("2026-03-29T00:30:00Z", .{});
    const seen = try almanac.Zoned.init(t, lisbon.get());
    const day = almanac.Pattern(almanac.Date, .both).literal("%a, %d %b %Y");
    const date = try day.read("Sun, 29 Mar 2026", .{});
    if (!date.eql(seen.dateTime().date)) return error.WrongDate;
}
