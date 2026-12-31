//! almanac: civil time. Calendar dates and times, instants, spans and their arithmetic, time zones,
//! the zone database, zoned times, and text (docs/design.md says what is built).
const std = @import("std");
pub const units = @import("units.zig");
pub const calendar = @import("calendar.zig");
pub const Date = @import("Date.zig");
pub const Time = @import("Time.zig");
pub const DateTime = @import("DateTime.zig");
pub const YearMonth = @import("YearMonth.zig");
pub const MonthDay = @import("MonthDay.zig");
pub const Span = @import("Span.zig");
pub const instant = @import("instant.zig");
pub const TimeZone = @import("TimeZone.zig");
pub const Zoned = @import("Zoned.zig");
pub const resolve = @import("resolve.zig");
pub const Database = @import("Database.zig");
pub const System = @import("System.zig");
pub const text = @import("text.zig");
pub const pattern = @import("pattern.zig");
pub const Pattern = pattern.Pattern;
pub const Zone = Database.Zone;
pub const ZoneError = Database.ZoneError;
/// almanac's copy of the IANA time zone database, a `System`'s or a `Database`'s `embedded` source
/// (`.{ .embedded = &almanac.tzdb }`): about 280 KiB, compiled into a program only where it is
/// named.
pub const tzdb = @import("zone/embedded.zig").tzdb;
pub const Embedded = @import("zone/embedded.zig").Embedded;
/// The release of CLDR whose table gives Windows's names of zones their IANA ones: `49`.
pub const cldr_version = windows.cldr_version["release-".len..];
const windows = @import("zone/windows.zig");

/// An instant in a zone.
pub const toZoned = Zoned.init;

pub const Timestamp = instant.Timestamp;
pub const Exact = instant.Exact;
pub const now = instant.now;
pub const round = instant.round;
pub const inRange = instant.inRange;

pub const Year = units.Year;
pub const Month = units.Month;
pub const Day = units.Day;
pub const Offset = units.Offset;
pub const Weekday = units.Weekday;
pub const Unit = units.Unit;
pub const RoundingMode = units.RoundingMode;
pub const Overflow = units.Overflow;
pub const Disambiguation = units.Disambiguation;
pub const OffsetConflict = units.OffsetConflict;
pub const Difference = units.Difference;
pub const RangeError = units.RangeError;
pub const DifferenceError = units.DifferenceError;
pub const ArithmeticError = units.ArithmeticError;
pub const ResolveError = resolve.ResolveError;
pub const OffsetError = resolve.OffsetError;

/// What glint replaces in a program that imports almanac: std's epoch arithmetic, which reads UTC
/// only and checks no range, by almanac's checked civil time.
pub const lint_rules = .{
    .version = 2,
    .rules = .{
        .{ .id = .AL001, .name = "epoch arithmetic", .kind = .ban, .reads = .replaces, .default = true, .purpose = "std's epoch arithmetic reads UTC only and checks no range: almanac's civil time takes any zone and refuses what is out of range" },
    },
    .replaces = .{
        .{ .rule = .AL001, .decl = std.time.epoch.EpochSeconds, .with = toZoned, .why = "UTC only and no range check; almanac's civil time takes any zone and refuses out of range" },
        .{ .rule = .AL001, .decl = std.time.epoch.EpochDay, .with = Date, .why = "a Date is checked against its month and range; EpochDay's arithmetic is unchecked" },
        .{ .rule = .AL001, .decl = std.time.epoch.YearAndDay, .with = Date, .why = "a Date holds its year, month and day, and Date.ordinal its day of the year; YearAndDay takes any day of any year" },
        .{ .rule = .AL001, .decl = std.time.epoch.MonthAndDay, .with = Date, .why = "a Date's day is checked against its month and counted from 1; MonthAndDay counts from 0 and checks neither" },
        .{ .rule = .AL001, .decl = std.time.epoch.Month, .with = units.Month, .why = "almanac's month is the checked field its dates hold; std's Month goes only with std's unchecked dates" },
        .{ .rule = .AL001, .decl = std.time.epoch.DaySeconds, .with = Time, .why = "a Time is checked and holds nanoseconds; DaySeconds takes any count, past the day's end too" },
        .{ .rule = .AL001, .decl = std.time.epoch.isLeapYear, .with = Date.init, .why = "a Date checks its day; leap years are the calendar's, not the caller's" },
        .{ .rule = .AL001, .decl = std.time.epoch.getDaysInMonth, .with = Date.init, .why = "a Date checks its day against its month" },
        .{ .rule = .AL001, .decl = std.time.epoch.getDaysInYear, .with = Date.ordinal, .why = "a Date's ordinal is its day of the year, December 31's the year's length; the year is checked" },
    },
};

test "lint_rules names declarations that are there" {
    _ = lint_rules;
}
