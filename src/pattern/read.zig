//! Reading by a pattern: the walk that takes a text apart into the fields the directives name, and the
//! value those fields give together. A field written twice, or two that say one thing (a weekday and its
//! date, `%p` and `%H`), must agree: the value made is taken apart again, and each field read is compared
//! with what the writer would write for it.
const std = @import("std");
const aegis = @import("aegis");
const units = @import("../units.zig");
const calendar = @import("../calendar.zig");
const instant = @import("../instant.zig");
const Date = @import("../Date.zig");
const Time = @import("../Time.zig");
const DateTime = @import("../DateTime.zig");
const YearMonth = @import("../YearMonth.zig");
const MonthDay = @import("../MonthDay.zig");
const Cursor = @import("../text/Cursor.zig");
const Names = @import("../text/Names.zig");
const items = @import("items.zig");
const write = @import("write.zig");
const Field = items.Field;
const Timestamp = instant.Timestamp;
const ParseError = Cursor.ParseError;

/// Whether a weekday that is not the date's refuses the text.
pub const Weekday = enum { check, ignore };

pub const Options = struct {
    names: *const Names = &.english,
    /// Whether the pattern's own text is matched in any case of the ASCII letters.
    any_case: bool = false,
};

/// A zone as it was read: its name, or for one without a name the offset that stands for it.
pub const Zone = union(enum) {
    /// Borrowed from the text.
    name: []const u8,
    offset: units.Offset,

    fn eql(a: Zone, b: Zone) bool {
        return switch (a) {
            .name => |name_a| b == .name and std.mem.eql(u8, name_a, b.name),
            .offset => |offset_a| b == .offset and offset_a.eql(b.offset),
        };
    }
};

/// What was read, field by field.
pub const Fields = struct {
    numbers: std.EnumArray(Field, ?i64) = .initFill(null),
    /// `%Q`'s.
    zone: ?Zone = null,
    /// The offset was `Z`: the wall clock is UTC's, whatever the zone.
    zulu: bool = false,
    /// The offset was written with its seconds.
    offset_seconds: bool = false,

    pub fn get(f: *const Fields, field: Field) ?i64 {
        return f.numbers.get(field);
    }

    pub fn set(f: *Fields, field: Field, value: i64) void {
        f.numbers.set(field, value);
    }

    /// A year of four digits, or of two with its century or in POSIX's window (69 to 99 are 1969 to 1999).
    fn yearOf(f: *const Fields, whole: Field, short: Field) ?i64 {
        if (f.get(whole)) |year| return year;
        const of_century = f.get(short) orelse return null;
        if (short == .year_of_century) if (f.get(.century)) |century| return 100 * century + of_century;
        return of_century + @as(i64, if (of_century >= 69) 1900 else 2000);
    }

    /// The day count of the date the fields name, before it is known to be one; null where they name none.
    fn dayCount(f: *const Fields) ?i64 {
        if (f.yearOf(.year, .year_of_century)) |year| {
            if (f.get(.month)) |month| if (f.get(.day)) |day| {
                const named = Date.init(@intCast(year), @intCast(month), @intCast(day)) catch return null;
                return named.days();
            };
            if (f.get(.ordinal)) |ordinal| return calendar.daysFromCivilWide(year, 1, 1) + ordinal - 1;
            if (f.get(.weekday)) |day| {
                if (f.get(.week_from_monday)) |week| return calendar.daysFromWeekOfYear(year, @intCast(week), @intCast(day), @backingInt(units.Weekday.monday));
                if (f.get(.week_from_sunday)) |week| return calendar.daysFromWeekOfYear(year, @intCast(week), @intCast(day), @backingInt(units.Weekday.sunday));
            }
        }
        const year = f.yearOf(.iso_year, .iso_year_of_century) orelse return null;
        const week = f.get(.iso_week) orelse return null;
        const day = f.get(.weekday) orelse return null;
        return calendar.daysFromIsoWeek(year, @intCast(week), @intCast(day));
    }

    /// The date the fields give, checked by `agree` afterwards.
    pub fn date(f: *const Fields, in: *const Cursor) ParseError!Date {
        const count = std.math.cast(i32, f.dayCount() orelse return in.fail("a date of the calendar")) orelse return in.fail("a date of the calendar");
        return Date.fromDays(count) catch in.fail("a year from -9999 to 9999");
    }

    /// The time of day the fields give; each was in its range when it was read.
    pub fn time(f: *const Fields) Time {
        const hour = f.get(.hour) orelse blk: {
            // Twelve is the hour before one.
            const of_half = @mod(f.get(.hour_12) orelse 12, 12);
            break :blk of_half + 12 * (f.get(.day_period) orelse 0);
        };
        return Time.init(
            @intCast(hour),
            @intCast(f.get(.minute) orelse 0),
            @intCast(f.get(.second) orelse 0),
            @intCast(f.get(.fraction) orelse 0),
        ) catch aegis.assert.never("each field was in its range when it was read");
    }

    /// The offset read, UTC where none was.
    pub fn offset(f: *const Fields) units.Offset {
        return units.Offset.init(@intCast(f.get(.offset) orelse 0)) catch aegis.assert.never("the offset was in its range when it was read");
    }

    /// The instant the fields give: the count of seconds since 1970, or the date and time at the offset.
    pub fn timestamp(f: *const Fields, in: *const Cursor) ParseError!Timestamp {
        const outside = "an instant from -9999 to 9999";
        const seconds = f.get(.epoch_seconds) orelse
            return instant.fromDateTime(.{ .date = try f.date(in), .time = f.time() }, f.offset()) catch in.fail(outside);
        const whole = instant.inside(aegis.units.Instant(.real, .second, i64).fromRaw(seconds)) catch return in.fail(outside);
        const at = whole.add(.fromRaw(f.get(.fraction) orelse 0)) catch return in.fail(outside);
        return instant.timestamp(at) catch in.fail(outside);
    }

    /// Refuses fields that contradict the value made of them.
    pub fn agree(f: *const Fields, in: *const Cursor, parts: *const write.Parts, weekday: Weekday) ParseError!void {
        for (std.enums.values(Field)) |field| {
            const read_value = f.get(field) orelse continue;
            if (field == .weekday and weekday == .ignore) continue;
            if (read_value != parts.number(field))
                return in.fail(if (field == .weekday) "the date's own weekday" else "fields that agree with one another");
        }
    }
};

/// Takes all of `in` apart by a pattern checked when it was made.
pub fn read(in: *Cursor, pattern: []const u8, options: Options) ParseError!Fields {
    var fields: Fields = .{};
    var walk: items.Items = .{ .text = pattern };
    while (walk.next() catch aegis.assert.never("the pattern was checked when it was made")) |item| switch (item) {
        .literal => |text| {
            const same = if (options.any_case) std.ascii.startsWithIgnoreCase(in.rest(), text) else std.mem.startsWith(u8, in.rest(), text);
            if (!same) return in.fail("the pattern's own text");
            in.at += text.len;
        },
        .blank => skipBlanks(in),
        .directive => |d| try directive(in, &fields, d, options.names),
    };
    if (!in.atEnd()) return in.fail("the end of the text");
    return fields;
}

/// The value a pattern of `T` that is complete gives, its fields agreeing. A zoned value needs a zone too, which
/// is for whoever can look one up.
pub fn valueOf(comptime T: type, in: *const Cursor, fields: *const Fields, weekday: Weekday) ParseError!T {
    const value: T = switch (T) {
        Date => try fields.date(in),
        Time => fields.time(),
        DateTime => .{ .date = try fields.date(in), .time = fields.time() },
        YearMonth => YearMonth.init(
            @intCast(fields.yearOf(.year, .year_of_century) orelse return in.fail("a year")),
            @intCast(fields.get(.month) orelse return in.fail("a month")),
        ) catch aegis.assert.never("each field was in its range when it was read"),
        MonthDay => MonthDay.init(
            @intCast(fields.get(.month) orelse return in.fail("a month")),
            @intCast(fields.get(.day) orelse return in.fail("a day")),
        ) catch return in.fail("a day of that month"),
        Timestamp => try fields.timestamp(in),
        else => comptime unreachable, // unreachable: `Pattern` reads these types alone here
    };
    const parts = if (T == Timestamp) write.Parts.ofInstant(value, fields.offset()) else write.Parts.of(value);
    try fields.agree(in, &(parts catch return in.fail("a local time from -9999 to 9999")), weekday);
    return value;
}

pub fn skipBlanks(in: *Cursor) void {
    while (in.eatAny(items.white_space)) {}
}

fn directive(in: *Cursor, fields: *Fields, d: items.Directive, names: *const Names) ParseError!void {
    const start = in.at;
    if (d.form != .number) {
        const index = try name(in, write.table(names, d.field, d.form));
        return put(in, start, fields, d.field, if (d.field == .day_period) index else index + 1);
    }
    switch (d.field) {
        .fraction => if (try fraction(in, d, names)) |billionths| try put(in, start, fields, .fraction, billionths),
        .offset => {
            const seconds = try offset(in, fields, d.colons);
            try put(in, start, fields, .offset, seconds);
        },
        .zone_name => {
            const read_zone = try zone(in);
            if (fields.zone) |before| if (!before.eql(read_zone)) {
                in.at = start;
                return in.fail("the same as was read before");
            };
            fields.zone = read_zone;
        },
        .abbreviation => aegis.assert.never("a pattern that reads has no abbreviation"),
        .weekday_from_sunday => {
            const day = try number(in, d, names);
            // Sunday is ISO 8601's seventh.
            try put(in, start, fields, .weekday, if (day == 0) 7 else day);
        },
        else => try put(in, start, fields, d.field, try number(in, d, names)),
    }
}

/// Keeps a field, refused where it was read before as another value.
fn put(in: *Cursor, start: usize, fields: *Fields, field: Field, value: i64) ParseError!void {
    if (fields.get(field)) |before| if (before != value) {
        in.at = start;
        return in.fail("the same as was read before");
    };
    fields.set(field, value);
}

/// The place in `table` of the name here: the longest that fits. One that two have names neither.
pub fn name(in: *Cursor, table: []const []const u8) ParseError!u8 {
    var found: ?usize = null;
    var shared = false;
    for (table, 0..) |candidate, i| {
        if (candidate.len == 0 or !std.ascii.startsWithIgnoreCase(in.rest(), candidate)) continue;
        if (found) |before| {
            if (candidate.len < table[before].len) continue;
            shared = candidate.len == table[before].len;
        }
        found = i;
    }
    const index = found orelse return in.fail("a name of a month, a weekday or a half of the day");
    if (shared) return in.fail("a name that only one has");
    in.at += table[index].len;
    return std.math.cast(u8, index) orelse aegis.assert.never("the longest table has twelve names");
}

const Range = struct { low: i64, high: i64, expected: []const u8 };

fn rangeOf(field: Field) Range {
    return switch (field) {
        .year, .iso_year => .{ .low = -9999, .high = 9999, .expected = "a year of four digits" },
        // A negative year's century is written and not read: `-1` and the 56 years into it are year -44.
        .century => .{ .low = 0, .high = 99, .expected = "a century from 00 to 99" },
        .year_of_century, .iso_year_of_century => .{ .low = 0, .high = 99, .expected = "a year's last two digits" },
        .month => .{ .low = 1, .high = 12, .expected = "a month from 1 to 12" },
        .day => .{ .low = 1, .high = 31, .expected = "a day from 1 to 31" },
        .ordinal => .{ .low = 1, .high = 366, .expected = "a day of the year from 1 to 366" },
        .weekday => .{ .low = 1, .high = 7, .expected = "a weekday from 1 to 7" },
        .weekday_from_sunday => .{ .low = 0, .high = 6, .expected = "a weekday from 0 to 6" },
        .iso_week => .{ .low = 1, .high = 53, .expected = "a week from 1 to 53" },
        .week_from_monday, .week_from_sunday => .{ .low = 0, .high = 53, .expected = "a week from 0 to 53" },
        .hour => .{ .low = 0, .high = 23, .expected = "an hour from 0 to 23" },
        .hour_12 => .{ .low = 1, .high = 12, .expected = "an hour from 1 to 12" },
        .minute => .{ .low = 0, .high = 59, .expected = "a minute from 0 to 59" },
        .second => .{ .low = 0, .high = 60, .expected = "a second from 0 to 60" },
        .epoch_seconds => .{ .low = std.math.minInt(i64), .high = std.math.maxInt(i64), .expected = "seconds since 1970" },
        .fraction, .day_period, .offset, .zone_name, .abbreviation => aegis.assert.never("this field is read by a reader of its own"),
    };
}

/// A number: up to its width in digits, a padded year all four of them. A leap second is read as :59.
fn number(in: *Cursor, d: items.Directive, names: *const Names) ParseError!i64 {
    const start = in.at;
    const range = rangeOf(d.field);
    if (d.pad == .space) skipBlanks(in);
    const negative = range.low < 0 and in.eat('-');
    // A count of seconds has nineteen digits at the most.
    const most: usize = if (d.field == .epoch_seconds) 19 else items.width(d.field);
    const least: usize = if ((d.field == .year or d.field == .iso_year) and d.pad == .zero) most else 1;
    var value: i64 = 0;
    var count: usize = 0;
    while (count < most) : (count += 1) {
        const digit = digitOf(in, names) orelse break;
        value = std.math.add(i64, std.math.mul(i64, value, 10) catch return in.fail("a smaller number"), digit) catch return in.fail("a smaller number");
    }
    if (negative) value = -value;
    if (count < least or value < range.low or value > range.high) {
        in.at = start;
        return in.fail(range.expected);
    }
    return if (d.field == .second) @min(value, 59) else value;
}

/// The digit here, one of the language's own or of `0` to `9`; null where there is none.
fn digitOf(in: *Cursor, names: *const Names) ?u8 {
    if (in.isDigit(0)) {
        defer in.at += 1;
        return in.rest()[0] - '0';
    }
    const own = names.digits orelse return null;
    for (own, 0..) |digit, value| if (digit.len != 0 and std.mem.startsWith(u8, in.rest(), digit)) {
        in.at += digit.len;
        return @intCast(value);
    };
    return null;
}

/// A fraction's digits as nanoseconds, with its point where the directive has one: null where `%.f` finds
/// none.
fn fraction(in: *Cursor, d: items.Directive, names: *const Names) ParseError!?u32 {
    if (d.point and !in.eat('.')) return if (d.digits == 0) null else in.fail("'.' and a fraction");
    const most: usize = if (d.digits == 0) 9 else d.digits;
    var billionths: u32 = 0;
    var count: usize = 0;
    while (count < most) : (count += 1) billionths = 10 * billionths + (digitOf(in, names) orelse break);
    if (count == 0 or count < d.digits) return in.fail("a fraction's digits");
    for (count..9) |_| billionths *= 10;
    return billionths;
}

/// An offset in seconds: `Z`, or a sign, hours, and the parts and colons its directive has. Seconds are read where
/// they are written, as they are wherever an offset has some; a colon with no two digits after it is the
/// pattern's.
fn offset(in: *Cursor, fields: *Fields, colons: u8) ParseError!i64 {
    const start = in.at;
    if (in.eatAny("Zz")) {
        fields.zulu = true;
        return 0;
    }
    const sign = in.sign() orelse return in.fail("an offset or 'Z'");
    var seconds: i64 = 3600 * @as(i64, try in.digits(2, "two digits of hours"));
    const has_minutes = if (colons == 0) true else if (colons == 3) partAhead(in) and in.eat(':') else if (in.eat(':')) true else return in.fail("':' in the offset");
    if (has_minutes) {
        const minutes = try in.digits(2, "two digits of minutes");
        const has_seconds = if (colons == 0) in.isDigit(0) and in.isDigit(1) else partAhead(in) and in.eat(':');
        if (colons == 2 and !has_seconds) return in.fail("the offset's seconds");
        const rest = if (has_seconds) try in.digits(2, "two digits of seconds") else 0;
        if (minutes > 59 or rest > 59) {
            in.at = start;
            return in.fail("an offset's minutes and seconds under 60");
        }
        fields.offset_seconds = has_seconds;
        seconds += 60 * @as(i64, minutes) + rest;
    }
    if (seconds > 93_599) {
        in.at = start;
        return in.fail("an offset under 26 hours");
    }
    return sign * seconds;
}

/// Whether an offset goes on here: a colon and two digits.
fn partAhead(in: *const Cursor) bool {
    return in.peek() == ':' and in.isDigit(1) and in.isDigit(2);
}

/// A zone's name, the characters one is made of, or the offset that stands for a zone without one.
fn zone(in: *Cursor) ParseError!Zone {
    const start = in.at;
    if (in.peek() == '+' or in.peek() == '-') {
        var alone: Fields = .{};
        const seconds = try offset(in, &alone, 3);
        return .{ .offset = units.Offset.init(@intCast(seconds)) catch aegis.assert.never("the offset was in its range when it was read") };
    }
    while (in.peek()) |byte| {
        if (!std.ascii.isAlphanumeric(byte) and std.mem.findScalar(u8, "_-+/", byte) == null) break;
        in.at += 1;
    }
    if (in.at == start) return in.fail("a time zone's name");
    return .{ .name = in.bytes()[start..in.at] };
}
