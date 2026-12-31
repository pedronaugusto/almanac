//! Writing by a pattern: a value taken apart into what the directives name, and the walk that writes it.
//! `Parts.number` is what every numeric field is, for the writer and for the reader's check that what
//! it read agrees.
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
const Zoned = @import("../Zoned.zig");
const Names = @import("../text/Names.zig");
const offset_text = @import("../text/write.zig");
const items = @import("items.zig");
const Writer = std.Io.Writer;

/// A value as the directives see it. What its type has not is left at a default no pattern of that type
/// names.
pub const Parts = struct {
    date: Date = .{ .year = .literal(2000), .month = .literal(1), .day = .literal(1) },
    time: Time = .midnight,
    offset: units.Offset = .utc,
    /// Whole seconds since 1970, rounded down.
    epoch_seconds: i64 = 0,
    zoned: ?Zoned = null,

    /// An instant's parts are its civil time in UTC; one past almanac's range has none.
    pub fn of(value: anytype) units.RangeError!Parts {
        return switch (@TypeOf(value)) {
            Date => .{ .date = value },
            Time => .{ .time = value },
            DateTime => .{ .date = value.date, .time = value.time },
            YearMonth => .{ .date = value.first() },
            // February 29 has a place in a leap year.
            MonthDay => .{ .date = try value.inYear(2000, .reject) },
            instant.Timestamp => ofInstant(value, .utc),
            Zoned => blk: {
                var parts = try ofInstant(value.timestamp, value.offset);
                parts.zoned = value;
                break :blk parts;
            },
            else => comptime unreachable, // unreachable: `Pattern` takes these types alone
        };
    }

    /// An instant's civil time at an offset.
    pub fn ofInstant(at: instant.Timestamp, offset: units.Offset) units.RangeError!Parts {
        const local = try instant.toDateTime(at, offset);
        const seconds = try instant.convert(aegis.units.Instant(.real, .second, i64), at, .floor);
        return .{ .date = local.date, .time = local.time, .offset = offset, .epoch_seconds = seconds.raw() };
    }

    /// A field as a number. A name's is its place in its table, a month's and a weekday's from 1.
    pub fn number(p: *const Parts, field: items.Field) i64 {
        const year = p.date.year.widen(i64);
        return switch (field) {
            .year => year,
            .century => @divFloor(year, 100),
            .year_of_century => @mod(year, 100),
            .iso_year => p.date.isoWeek().year,
            .iso_year_of_century => @mod(p.date.isoWeek().year, 100),
            .month => p.date.month.widen(i64),
            .day => p.date.day.widen(i64),
            .ordinal => p.date.ordinal().widen(i64),
            .weekday => @backingInt(p.date.weekday()),
            .weekday_from_sunday => @mod(@as(i64, @backingInt(p.date.weekday())), 7),
            .iso_week => p.date.isoWeek().week.widen(i64),
            .week_from_monday => p.weekFrom(.monday),
            .week_from_sunday => p.weekFrom(.sunday),
            .hour => p.time.hour.widen(i64),
            .hour_12 => @mod(p.time.hour.widen(i64) + 11, 12) + 1,
            .minute => p.time.minute.widen(i64),
            .second => p.time.second.widen(i64),
            .fraction => p.time.nanosecond.widen(i64),
            .day_period => @intFromBool(p.time.hour.widen(i64) >= 12),
            .offset => p.offset.seconds.widen(i64),
            .epoch_seconds => p.epoch_seconds,
            .zone_name, .abbreviation => aegis.assert.never("a zone's name is no number"),
        };
    }

    fn weekFrom(p: *const Parts, first: units.Weekday) i64 {
        return calendar.weekOfYear(p.date.ordinal().widen(u32), @backingInt(p.date.weekday()), @backingInt(first));
    }
};

/// Writes `parts` by a pattern checked when it was made.
pub fn write(w: *Writer, pattern: []const u8, parts: *const Parts, names: *const Names) Writer.Error!void {
    var walk: items.Items = .{ .text = pattern };
    while (walk.next() catch aegis.assert.never("the pattern was checked when it was made")) |item| switch (item) {
        .literal, .blank => |text| try w.writeAll(text),
        .directive => |d| try directive(w, d, parts, names),
    };
}

fn directive(w: *Writer, d: items.Directive, parts: *const Parts, names: *const Names) Writer.Error!void {
    if (d.form != .number) {
        const place = parts.number(d.field);
        // A month's and a weekday's number is counted from 1, a half of the day's from 0.
        const index: usize = @intCast(if (d.field == .day_period) place else place - 1);
        return w.writeAll(table(names, d.field, d.form)[index]);
    }
    return switch (d.field) {
        .fraction => fraction(w, parts.time.nanosecond.raw(), d, names),
        .offset => offsetWritten(w, parts.offset.seconds.raw(), d.colons),
        .abbreviation => w.writeAll(if (parts.zoned) |z| z.info().abbreviation else "UTC"),
        .zone_name => zoneName(w, parts.zoned orelse aegis.assert.never("a zoned value's pattern alone names its zone")),
        .epoch_seconds => w.print("{d}", .{parts.epoch_seconds}),
        else => padded(w, parts.number(d.field), items.width(d.field), d.pad, names),
    };
}

/// The names a directive writes and reads.
pub fn table(names: *const Names, field: items.Field, form: items.Form) []const []const u8 {
    return switch (field) {
        .month => switch (form) {
            .short => &names.months_short,
            .alone => if (names.months_alone) |*alone| alone else &names.months,
            .alone_short => if (names.months_alone_short) |*alone| alone else &names.months_short,
            .name, .number => &names.months,
        },
        .weekday => switch (form) {
            .short => &names.weekdays_short,
            .alone => if (names.weekdays_alone) |*alone| alone else &names.weekdays,
            .alone_short => if (names.weekdays_alone_short) |*alone| alone else &names.weekdays_short,
            .name, .number => &names.weekdays,
        },
        .day_period => if (form == .short) &names.day_periods_lower else &names.day_periods,
        else => aegis.assert.never("only a month, a weekday and a half of the day have names"),
    };
}

fn padded(w: *Writer, value: i64, width: usize, pad: items.Pad, names: *const Names) Writer.Error!void {
    var buffer: [20]u8 = undefined;
    const digits = std.mem.print(&buffer, "{d}", .{@abs(value)}) catch aegis.assert.never("a u64 has at most twenty digits");
    const missing = width -| digits.len;
    if (pad == .space) try w.splatByteAll(' ', missing);
    if (value < 0) try w.writeByte('-');
    if (pad == .zero) for (0..missing) |_| try digitsOf(w, "0", names);
    try digitsOf(w, digits, names);
}

/// Writes `digits`, `0` to `9`, as the language does.
fn digitsOf(w: *Writer, digits: []const u8, names: *const Names) Writer.Error!void {
    const own = names.digits orelse return w.writeAll(digits);
    for (digits) |digit| try w.writeAll(own[digit - '0']);
}

fn fraction(w: *Writer, nanoseconds: u32, d: items.Directive, names: *const Names) Writer.Error!void {
    // `%.f` writes nothing for a whole second.
    if (d.point and d.digits == 0 and nanoseconds == 0) return;
    var digits: [9]u8 = undefined;
    _ = std.mem.print(&digits, "{d:0>9}", .{nanoseconds}) catch aegis.assert.never("a fraction of a second has nine digits");
    var len: usize = d.digits;
    if (len == 0) {
        len = digits.len;
        while (len > 1 and digits[len - 1] == '0') len -= 1;
    }
    if (d.point) try w.writeByte('.');
    try digitsOf(w, digits[0..len], names);
}

/// Seconds are written where the offset has some, whatever the form: an offset is never rounded here.
fn offsetWritten(w: *Writer, seconds: i32, colons: u8) Writer.Error!void {
    const total: u32 = @abs(seconds);
    const minute = (total / 60) % 60;
    const second = total % 60;
    const between = if (colons == 0) "" else ":";
    try w.print("{c}{d:0>2}", .{ @as(u8, if (seconds < 0) '-' else '+'), total / 3600 });
    if (colons == 3 and minute == 0 and second == 0) return;
    try w.print("{s}{d:0>2}", .{ between, minute });
    if (colons == 2 or second != 0) try w.print("{s}{d:0>2}", .{ between, second });
}

/// The zone's IANA name; for a zone without one, the offset in force.
fn zoneName(w: *Writer, z: Zoned) Writer.Error!void {
    return if (z.zone.name()) |name| w.writeAll(name) else offset_text.offset(w, z.offset.seconds.raw());
}
