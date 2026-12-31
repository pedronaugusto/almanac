//! Dates and times written and read by a pattern in `strftime`'s letters: `%Y-%m-%d`, `%a, %e %b %Y`. A
//! pattern is made once, for one type, and everything that can be wrong with it is found then: at compile
//! time by `literal`, at run time by `init`, by the same check. Writing with it then fails only as its
//! writer does, and reading only for what the text holds.
//!
//! | | written | read |
//! |---|---|---|
//! | `%Y` | the year, four digits | four digits; `%-Y` one to four |
//! | `%C` `%y` | its century, its last two digits | without `%C`, 69 to 99 are 1969 to 1999 (POSIX) |
//! | `%m` `%B` `%b` `%h` | the month: `11`, its name, its short name | |
//! | `%OB` `%Ob` `%OA` `%Oa` | the month's name standing alone, the weekday's | |
//! | `%d` `%e` `%j` | the day, the day after a space, the day of the year | |
//! | `%A` `%a` `%u` `%w` | the weekday: its name, short name, Monday 1 to 7, Sunday 0 to 6 | |
//! | `%G` `%g` `%V` | ISO 8601's week-year, its last two digits, its week | with a weekday |
//! | `%U` `%W` | the week of the year from its first Sunday, its first Monday | with a weekday |
//! | `%H` `%k` `%I` `%l` | the hour of 24, after a space; of 12, after a space | |
//! | `%M` `%S` | the minute, the second | a second of 60 is 59 |
//! | `%p` `%P` | the half of the day: `AM`, `am` | |
//! | `%f` `%3f` `%.f` `%.3f` | the fraction of the second; three digits; with its point, if any; both | |
//! | `%z` `%:z` `%::z` `%:::z` | the offset: `+0530`, `+05:30`, `+05:30:00`, as short as it goes | also `Z` |
//! | `%Q` | the zone's IANA name, or a nameless zone's offset | |
//! | `%Z` | the zone's abbreviation | not read: `CST` is three zones |
//! | `%s` | seconds since 1970, rounded down: with `%f`, half a second before is `-1` and `5` | |
//! | `%F` `%T` `%R` `%D` | `%Y-%m-%d`, `%H:%M:%S`, `%H:%M`, `%m/%d/%y` | |
//! | `%n` `%t` `%%` | a new line, a tab, `%` | white space, `%` |
//!
//! `-` after the `%` leaves a number's padding off, `_` pads with spaces and `0` with zeros. When read, numbers
//! may lack their leading zeros, white space in the pattern matches any run of white space or none, and
//! everything else in the pattern matches itself.
const std = @import("std");
const aegis = @import("aegis");
const units = @import("units.zig");
const arithmetic = @import("arithmetic.zig");
const rounding = @import("round.zig");
const instant = @import("instant.zig");
const resolve = @import("resolve.zig");
const Date = @import("Date.zig");
const Time = @import("Time.zig");
const DateTime = @import("DateTime.zig");
const YearMonth = @import("YearMonth.zig");
const MonthDay = @import("MonthDay.zig");
const Zoned = @import("Zoned.zig");
const Database = @import("Database.zig");
const text_reading = @import("text.zig");
const Cursor = @import("text/Cursor.zig");
const items = @import("pattern/items.zig");
const writing = @import("pattern/write.zig");
const reading = @import("pattern/read.zig");
const Timestamp = instant.Timestamp;

pub const Names = @import("text/Names.zig");
pub const ParseError = Cursor.ParseError;
/// Where a pattern or a text was refused and what was expected there.
pub const Diagnostics = Cursor.Diagnostics;
/// `InvalidPattern`: the text is no pattern, or not one for its type.
pub const PatternError = items.PatternError;

/// What a pattern is for. One that only writes may leave parts of the value out, and name a zone's
/// abbreviation.
pub const Use = enum { write, both };

/// How a weekday that is not the date's is taken when read: refused, or passed over.
pub const Weekday = reading.Weekday;

/// How a value is written by a pattern.
pub const WriteOptions = struct {
    /// Borrowed while the value is written.
    names: *const Names = &.english,
};

/// How a text is read by a pattern.
pub const ReadOptions = struct {
    names: *const Names = &.english,
    weekday: Weekday = .check,
    /// Written where the text is refused as `Invalid`, during the call only.
    diagnostics: ?*Diagnostics = null,
};

/// How a text with a zone in it is read by a pattern.
pub const ReadZonedOptions = struct {
    names: *const Names = &.english,
    weekday: Weekday = .check,
    /// How a wall clock the zone skips or repeats is resolved where no offset is read.
    disambiguation: units.Disambiguation = .compatible,
    /// How an offset read is weighed against the zone's.
    offset: units.OffsetConflict = .reject,
    /// Written where the text is refused as `Invalid`, during the call only.
    diagnostics: ?*Diagnostics = null,
};

const date_fields: items.Set = .initMany(&.{
    .year,                .century,  .year_of_century,  .iso_year,         .iso_year_of_century, .month, .day, .ordinal, .weekday,
    .weekday_from_sunday, .iso_week, .week_from_monday, .week_from_sunday,
});
const time_fields: items.Set = .initMany(&.{ .hour, .hour_12, .minute, .second, .fraction, .day_period });
const instant_fields: items.Set = .initMany(&.{ .offset, .abbreviation, .epoch_seconds });

/// The fields a type has; null for a type with no pattern.
fn fieldsOf(comptime T: type) ?items.Set {
    return switch (T) {
        Date => date_fields,
        Time => time_fields,
        DateTime => date_fields.unionWith(time_fields),
        Timestamp => date_fields.unionWith(time_fields).unionWith(instant_fields),
        Zoned => date_fields.unionWith(time_fields).unionWith(instant_fields).unionWith(.initOne(.zone_name)),
        YearMonth => .initMany(&.{ .year, .century, .year_of_century, .month }),
        MonthDay => .initMany(&.{ .month, .day }),
        else => null,
    };
}

/// A pattern for values of `T`: a `Date`, a `Time`, a `DateTime`, a `Timestamp` (in UTC when written), a `Zoned`,
/// a `YearMonth` or a `MonthDay`. It borrows its text and holds nothing else.
pub fn Pattern(comptime T: type, comptime use: Use) type {
    const has = fieldsOf(T) orelse @compileError(@typeName(T) ++ " has no pattern: almanac's Date, Time, DateTime, Timestamp, Zoned, YearMonth and MonthDay do");
    return struct {
        const Self = @This();

        /// The pattern, checked by `init` or `literal`: a value is made by them alone.
        text: []const u8,

        /// The pattern `text`, checked at compile time.
        pub fn literal(comptime text: []const u8) Self {
            return comptime blk: {
                @setEvalBranchQuota(10_000 + 2_000 * text.len);
                var diagnostics: Diagnostics = .{};
                break :blk init(text, &diagnostics) catch
                    @compileError(std.fmt.comptimePrint("the pattern \"{s}\" at byte {d}: expected {s}", .{ text, diagnostics.offset, diagnostics.expected }));
            };
        }

        /// The pattern `text`, from settings or a person: borrowed while the pattern is used. Refused where it
        /// breaks the grammar, names a field `T` has not or, for one that reads, does not give a
        /// whole `T`.
        pub fn init(text: []const u8, diagnostics: ?*Diagnostics) PatternError!Self {
            var walk: items.Items = .{ .text = text };
            var named: items.Set = .empty;
            var start: usize = 0;
            while (true) {
                // A directive that stands for several is refused where it stands.
                if (walk.inner.len == 0) start = walk.at;
                const item = walk.next() catch return refuse(diagnostics, walk.at, walk.expected);
                switch (item orelse break) {
                    .literal, .blank => {},
                    .directive => |d| {
                        if (!has.contains(d.field)) return refuse(diagnostics, start, "a directive its type has a value for");
                        if (use == .both and d.field == .abbreviation) return refuse(diagnostics, start, "a directive that can be read: an abbreviation names no zone");
                        named.insert(d.field);
                    },
                }
            }
            if (use == .both) if (lacking(T, named)) |expected| return refuse(diagnostics, text.len, expected);
            return .{ .text = text };
        }

        /// `value` to be written by the pattern: `w.print("{f}", .{pattern.of(date, .{})})`. A `Timestamp` outside
        /// almanac's range is `OutOfRange`; every other value has its parts.
        pub fn of(p: Self, value: T, options: WriteOptions) if (T == Timestamp) units.RangeError!Written else Written {
            const parts = writing.Parts.of(value) catch |err| {
                if (T == Timestamp) return err;
                aegis.assert.never("a value checked when it was made has its parts");
            };
            return .{ .pattern = p.text, .parts = parts, .names = options.names };
        }

        /// The `T` a text holds. All of the text must match. A `Zoned` is read by `readZoned`.
        pub fn read(p: Self, text: []const u8, options: ReadOptions) ParseError!T {
            comptime if (use == .write) @compileError("this pattern only writes: make it a Pattern(T, .both) to read by it");
            comptime if (T == Zoned) @compileError("a zoned value's zone is looked up in a Database: read it by readZoned");
            var in: Cursor = .init(text, options.diagnostics);
            const fields = try reading.read(&in, p.text, .{ .names = options.names });
            return reading.valueOf(T, &in, &fields, options.weekday);
        }

        /// The `Zoned` a text holds, its zone from `db`: `%Q`'s name, or an offset for a zone of that offset. An
        /// offset read beside it is weighed as `options.offset` says, matched to the minute where it was
        /// written to the minute, and `Z` takes the wall clock as UTC's: as `text.parseZoned`. Beside `%s`, which is
        /// the instant already, an offset is the zone's own or `OffsetConflict` under `.reject`, and otherwise passed over.
        pub fn readZoned(p: Self, db: *Database, io: std.Io, text: []const u8, options: ReadZonedOptions) text_reading.ParseZonedError!text_reading.ParsedZoned {
            comptime if (use == .write) @compileError("this pattern only writes: make it a Pattern(T, .both) to read by it");
            comptime if (T != Zoned) @compileError("only a Zoned is read by readZoned: read a " ++ @typeName(T) ++ " by read");
            return zonedBy(p.text, db, io, text, options);
        }
    };
}

fn refuse(diagnostics: ?*Diagnostics, offset: usize, expected: []const u8) PatternError {
    if (diagnostics) |d| d.* = .{ .offset = offset, .expected = expected };
    return error.InvalidPattern;
}

/// What a pattern that names these fields leaves a `T` without, or null where it gives a whole one.
fn lacking(comptime T: type, named: items.Set) ?[]const u8 {
    const year = named.contains(.year) or named.contains(.year_of_century);
    const iso_year = named.contains(.iso_year) or named.contains(.iso_year_of_century);
    const weekday = named.contains(.weekday) or named.contains(.weekday_from_sunday);
    const in_year = (named.contains(.month) and named.contains(.day)) or named.contains(.ordinal) or
        (weekday and (named.contains(.week_from_monday) or named.contains(.week_from_sunday)));
    const no_date: ?[]const u8 = if ((year and in_year) or (iso_year and weekday and named.contains(.iso_week))) null else "directives for a whole date: its year, month and day";
    const no_civil: ?[]const u8 = no_date orelse lackingTime(named);
    const counted = named.contains(.epoch_seconds);
    switch (T) {
        Date => return no_date,
        Time => return lackingTime(named),
        DateTime => return no_civil,
        Timestamp => {
            if (counted) return null;
            if (no_civil) |expected| return expected;
            return if (named.contains(.offset)) null else "'%z': an instant's offset from UTC";
        },
        Zoned => {
            if (!named.contains(.zone_name)) return "'%Q': the zone's name";
            return if (counted) null else no_civil;
        },
        YearMonth => return if (year and named.contains(.month)) null else "directives for a year and a month",
        MonthDay => return if (named.contains(.month) and named.contains(.day)) null else "directives for a month and a day",
        else => comptime unreachable, // unreachable: `fieldsOf` has no fields for another type
    }
}

/// A time is an hour at the least, and what is smaller only with what is above it.
fn lackingTime(named: items.Set) ?[]const u8 {
    if (!named.contains(.hour) and !(named.contains(.hour_12) and named.contains(.day_period))) return "directives for the hour: '%H', or '%I' and '%p'";
    if (named.contains(.second) and !named.contains(.minute)) return "'%M' beside the second";
    if (named.contains(.fraction) and !named.contains(.second)) return "'%S' beside the fraction";
    return null;
}

/// A value and the pattern it is written by. It borrows the pattern's text, the names and a zoned value's zone.
pub const Written = struct {
    pattern: []const u8,
    parts: writing.Parts,
    names: *const Names,

    pub fn format(self: Written, w: *std.Io.Writer) std.Io.Writer.Error!void {
        return writing.write(w, self.pattern, &self.parts, self.names);
    }
};

/// Whether an offset written is a zone's own, which is matched to the minute where it was written to the minute.
fn sameOffset(own: units.Offset, written: units.Offset, with_seconds: bool) bool {
    if (own.eql(written)) return true;
    if (with_seconds) return false;
    const to_minute = rounding.toIncrementNs(own.nanoseconds(), arithmetic.length(.minute), .half_expand) catch return false;
    return to_minute.eql(written.nanoseconds());
}

fn zonedBy(pattern: []const u8, db: *Database, io: std.Io, text: []const u8, options: ReadZonedOptions) text_reading.ParseZonedError!text_reading.ParsedZoned {
    var in: Cursor = .init(text, options.diagnostics);
    const fields = try reading.read(&in, pattern, .{ .names = options.names });
    // The wall clock as it was read, which a gap's resolution may move.
    const counted = fields.get(.epoch_seconds) != null;
    const civil: DateTime = if (counted) .{ .date = .{ .year = .literal(1970), .month = .literal(1), .day = .literal(1) } } else .{ .date = try fields.date(&in), .time = fields.time() };
    if (!counted) try fields.agree(&in, &.{ .date = civil.date, .time = civil.time, .offset = fields.offset() }, options.weekday);
    const named = fields.zone orelse return in.fail("a time zone's name");
    var zone = switch (named) {
        .name => |name| try db.zone(io, name),
        .offset => |offset| try db.fixedZone(offset),
    };
    errdefer zone.release();
    const tz = zone.get();
    if (counted) {
        // The count is the instant; what is written beside it is what a clock at the offset beside it shows.
        const zoned = try Zoned.init(try fields.timestamp(&in), tz);
        const written = fields.get(.offset) != null;
        const same = !written or (!fields.zulu and sameOffset(zoned.offset, fields.offset(), fields.offset_seconds));
        var parts = try writing.Parts.ofInstant(zoned.timestamp, if (same) zoned.offset else fields.offset());
        // One written to the minute is the zone's with its seconds left out.
        if (written) parts.offset = fields.offset();
        try fields.agree(&in, &parts, options.weekday);
        if (!same and !fields.zulu and options.offset == .reject) return error.OffsetConflict;
        return .{ .zoned = zoned, .zone = zone };
    }
    const at: resolve.Epoch = if (fields.zulu)
        try resolve.checked(resolve.wallClock(civil))
    else if (fields.get(.offset) != null)
        try resolve.resolveWithOffset(tz, civil, fields.offset(), options.offset, options.disambiguation, !fields.offset_seconds)
    else
        try resolve.resolve(tz, civil, options.disambiguation);
    return .{ .zoned = try Zoned.init(at, tz), .zone = zone };
}
