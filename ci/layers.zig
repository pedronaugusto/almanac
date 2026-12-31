//! Source layers, lowest first. Every production source has one place.
const gantry = @import("gantry");

pub const layers: []const gantry.rules.Layer = &.{
    .{ .name = "vocabulary", .patterns = &.{"src/units.zig"} },
    .{ .name = "kernels", .patterns = &.{ "src/calendar.zig", "src/round.zig", "src/text/write.zig", "src/text/strict.zig", "src/text/Cursor.zig", "src/text/iso.zig", "src/text/words.zig", "src/text/Names.zig" } },
    .{ .name = "rules", .patterns = &.{ "src/zone/posix.zig", "src/zone/tzif.zig", "src/zone/embedded.zig", "src/zone/windows.zig", "src/zone/android.zig", "src/zone.zig" } },
    .{ .name = "arithmetic", .patterns = &.{"src/arithmetic.zig"} },
    .{ .name = "span", .patterns = &.{ "src/Span.zig", "src/series.zig" } },
    .{ .name = "civil", .patterns = &.{ "src/Date.zig", "src/Time.zig", "src/DateTime.zig", "src/YearMonth.zig", "src/MonthDay.zig" } },
    .{ .name = "instant", .patterns = &.{"src/instant.zig"} },
    .{ .name = "zone", .patterns = &.{"src/TimeZone.zig"} },
    .{ .name = "resolve", .patterns = &.{"src/resolve.zig"} },
    .{ .name = "zoned", .patterns = &.{"src/Zoned.zig"} },
    .{ .name = "pattern parts", .patterns = &.{ "src/pattern/items.zig", "src/pattern/write.zig", "src/pattern/read.zig" } },
    .{ .name = "protocol dates", .patterns = &.{ "src/text/http.zig", "src/text/mail.zig" } },
    .{ .name = "database", .patterns = &.{"src/Database.zig"} },
    .{ .name = "system", .patterns = &.{"src/System.zig"} },
    .{ .name = "text", .patterns = &.{"src/text.zig"} },
    .{ .name = "pattern", .patterns = &.{"src/pattern.zig"} },
    .{ .name = "root", .patterns = &.{"src/almanac.zig"} },
};

pub const entries: []const []const u8 = &.{};

pub const modules: []const gantry.NamedModule = &.{
    .{ .name = "almanac", .path = "src/almanac.zig" },
};

const package_references = [_]gantry.rules.ReferenceRule{
    .{
        .name = "named dependencies",
        .unresolved_only = true,
        .except_targets = &.{ "std", "aegis", "shakedown", "builtin", "rejection_options", "zoneinfo", "almanac_options", "zic", "tzdata", "windows_tool", "test262_tool", "json_schema", "test262", "readme" },
    },
    .{ .name = "source siblings", .suffix = ".zig", .relative = true, .except_targets = &.{"src/**"} },
};

/// A family package is reached through its module name, never by a path into it.
pub const references: []const gantry.rules.ReferenceRule = &package_references;

/// Every production source, so a file added without a layer is refused.
pub const required = [_][]const u8{
    "src/units.zig",
    "src/calendar.zig",
    "src/round.zig",
    "src/arithmetic.zig",
    "src/Span.zig",
    "src/instant.zig",
    "src/zone/posix.zig",
    "src/zone/tzif.zig",
    "src/zone/embedded.zig",
    "src/zone/windows.zig",
    "src/zone/android.zig",
    "src/zone.zig",
    "src/TimeZone.zig",
    "src/resolve.zig",
    "src/Zoned.zig",
    "src/Database.zig",
    "src/System.zig",
    "src/text.zig",
    "src/text/iso.zig",
    "src/text/write.zig",
    "src/text/strict.zig",
    "src/text/Cursor.zig",
    "src/text/Names.zig",
    "src/text/words.zig",
    "src/text/http.zig",
    "src/text/mail.zig",
    "src/pattern.zig",
    "src/pattern/items.zig",
    "src/pattern/write.zig",
    "src/pattern/read.zig",
    "src/series.zig",
    "src/YearMonth.zig",
    "src/MonthDay.zig",
    "src/Date.zig",
    "src/Time.zig",
    "src/DateTime.zig",
    "src/almanac.zig",
};
