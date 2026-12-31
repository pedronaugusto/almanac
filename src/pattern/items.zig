//! A pattern's grammar: its text taken apart, one item at a time, in place. The writer, the reader and the
//! check made when a pattern is made all walk it here, so none can take a pattern another would not. It
//! runs at compile time as at run time.
//!
//! A directive is `%`, then perhaps a flag (`-` no padding, `_` spaces, `0` zeros), then for a fraction a
//! point and a count of digits, for an offset one to three colons, then its letter.
const std = @import("std");
const aegis = @import("aegis");

/// What a directive writes or reads, whatever its spelling: `%B`, `%b` and `%m` are all the month.
pub const Field = enum {
    year,
    century,
    year_of_century,
    iso_year,
    iso_year_of_century,
    month,
    day,
    ordinal,
    /// Monday 1 to Sunday 7.
    weekday,
    /// Sunday 0 to Saturday 6.
    weekday_from_sunday,
    iso_week,
    /// Weeks from the year's first Monday, the days before it week 0.
    week_from_monday,
    /// Weeks from the year's first Sunday.
    week_from_sunday,
    hour,
    hour_12,
    minute,
    second,
    /// Of a second, in nanoseconds.
    fraction,
    /// 0 before noon, 1 after.
    day_period,
    /// Seconds from UTC.
    offset,
    zone_name,
    abbreviation,
    /// Seconds since 1970-01-01T00:00:00Z.
    epoch_seconds,
};

pub const Set = std.EnumSet(Field);

/// What fills a number up to its width.
pub const Pad = enum { zero, space, none };

/// How a field is spelled: a number, or one of its tables of names.
pub const Form = enum { number, name, short, alone, alone_short };

pub const Directive = struct {
    field: Field,
    form: Form = .number,
    pad: Pad = .zero,
    /// A fraction's digits, 1 to 9; 0 for as many as it needs.
    digits: u8 = 0,
    /// A fraction with its point before it.
    point: bool = false,
    /// An offset's: none `+hhmm`, 1 `+hh:mm`, 2 `+hh:mm:ss`, 3 as much as it needs.
    colons: u8 = 0,
};

pub const Item = union(enum) {
    /// Text of the pattern's own, written and read as it is.
    literal: []const u8,
    /// White space, written as it is and read as any run of white space or none.
    blank: []const u8,
    directive: Directive,
};

pub const white_space = " \t\n\r\x0b\x0c";

/// `InvalidPattern`: a pattern's text breaks the grammar, or names what its type has not.
pub const PatternError = error{InvalidPattern};

/// A walk over a pattern.
pub const Items = struct {
    text: []const u8,
    at: usize = 0,
    /// What is left of a directive that stands for others (`%F`).
    inner: []const u8 = "",
    /// What was wanted where `next` refused, at `at`.
    expected: []const u8 = "",

    /// The next item, or null at the end.
    pub fn next(i: *Items) PatternError!?Item {
        if (i.inner.len > 0) return i.nextInner();
        if (i.at == i.text.len) return null;
        const start = i.at;
        const first = i.text[start];
        if (first == '%') return try i.directive();
        const blank = isBlank(first);
        while (i.at < i.text.len and i.text[i.at] != '%' and isBlank(i.text[i.at]) == blank) i.at += 1;
        const run = i.text[start..i.at];
        return if (blank) .{ .blank = run } else .{ .literal = run };
    }

    /// The next of a composite's: single letters after `%`, each a directive, and single bytes between.
    fn nextInner(i: *Items) Item {
        if (i.inner[0] != '%') {
            defer i.inner = i.inner[1..];
            return .{ .literal = i.inner[0..1] };
        }
        defer i.inner = i.inner[2..];
        return .{ .directive = named(i.inner[1]) orelse aegis.assert.never("`composite` holds letters `named` has") };
    }

    fn directive(i: *Items) PatternError!Item {
        const start = i.at;
        return i.directiveAfterPercent() catch |err| {
            i.at = start;
            return err;
        };
    }

    fn directiveAfterPercent(i: *Items) PatternError!Item {
        i.at += 1;
        const flag: ?Pad = switch (i.peek()) {
            '-' => .none,
            '_' => .space,
            '0' => .zero,
            else => null,
        };
        if (flag != null) i.at += 1;
        const point = i.peek() == '.';
        if (point) i.at += 1;
        const digits: u8 = switch (i.peek()) {
            '1'...'9' => |digit| digit - '0',
            else => 0,
        };
        if (digits != 0) i.at += 1;
        var colons: u8 = 0;
        while (i.peek() == ':' and colons < 3) : (colons += 1) i.at += 1;
        const alone = i.peek() == 'O';
        if (alone) i.at += 1;
        const letter = i.peek();
        if (i.at < i.text.len) i.at += 1;
        const plain = flag == null and !point and digits == 0 and colons == 0 and !alone;
        if (plain) {
            if (letter == '%') return .{ .literal = "%" };
            if (letter == 'n') return .{ .blank = "\n" };
            if (letter == 't') return .{ .blank = "\t" };
            if (composite(letter)) |inner| {
                i.inner = inner;
                return i.nextInner();
            }
        }
        var d = named(letter) orelse return i.refuse(if (composite(letter) != null) "no flag on a directive that stands for several" else "a directive almanac has");
        if (alone) {
            if ((d.field != .month and d.field != .weekday) or d.form == .number) return i.refuse("'B', 'b', 'A' or 'a' after 'O'");
            d.form = if (d.form == .name) .alone else .alone_short;
        }
        if (flag) |pad| {
            if (!padded(d)) return i.refuse("a flag on a number alone");
            d.pad = pad;
        }
        if ((point or digits != 0) and d.field != .fraction) return i.refuse("'f' after a point or a count of digits");
        if (colons != 0 and d.field != .offset) return i.refuse("'z' after a colon");
        d.point = point;
        d.digits = digits;
        d.colons = colons;
        return .{ .directive = d };
    }

    /// The byte here, 0 at the end, which no directive has.
    fn peek(i: *const Items) u8 {
        return if (i.at < i.text.len) i.text[i.at] else 0;
    }

    fn refuse(i: *Items, expected: []const u8) PatternError {
        i.expected = expected;
        return error.InvalidPattern;
    }
};

fn isBlank(byte: u8) bool {
    return std.mem.findScalar(u8, white_space, byte) != null;
}

/// Whether a directive writes a number padded to a width.
fn padded(d: Directive) bool {
    return d.form == .number and switch (d.field) {
        .fraction, .offset, .zone_name, .abbreviation, .day_period => false,
        else => true,
    };
}

/// The directives a letter stands for several of.
fn composite(letter: u8) ?[]const u8 {
    return switch (letter) {
        'F' => "%Y-%m-%d",
        'T' => "%H:%M:%S",
        'R' => "%H:%M",
        'D' => "%m/%d/%y",
        else => null,
    };
}

/// The directive of a letter.
fn named(letter: u8) ?Directive {
    return switch (letter) {
        'A' => .{ .field = .weekday, .form = .name },
        'a' => .{ .field = .weekday, .form = .short },
        'B' => .{ .field = .month, .form = .name },
        'b', 'h' => .{ .field = .month, .form = .short },
        'C' => .{ .field = .century },
        'd' => .{ .field = .day },
        'e' => .{ .field = .day, .pad = .space },
        'f' => .{ .field = .fraction },
        'G' => .{ .field = .iso_year },
        'g' => .{ .field = .iso_year_of_century },
        'H' => .{ .field = .hour },
        'I' => .{ .field = .hour_12 },
        'j' => .{ .field = .ordinal },
        'k' => .{ .field = .hour, .pad = .space },
        'l' => .{ .field = .hour_12, .pad = .space },
        'M' => .{ .field = .minute },
        'm' => .{ .field = .month },
        'P' => .{ .field = .day_period, .form = .short },
        'p' => .{ .field = .day_period, .form = .name },
        'Q' => .{ .field = .zone_name },
        'S' => .{ .field = .second },
        's' => .{ .field = .epoch_seconds, .pad = .none },
        'U' => .{ .field = .week_from_sunday },
        'u' => .{ .field = .weekday },
        'V' => .{ .field = .iso_week },
        'W' => .{ .field = .week_from_monday },
        'w' => .{ .field = .weekday_from_sunday },
        'Y' => .{ .field = .year },
        'y' => .{ .field = .year_of_century },
        'Z' => .{ .field = .abbreviation },
        'z' => .{ .field = .offset },
        else => null,
    };
}

/// A number's digits when padded.
pub fn width(field: Field) u8 {
    return switch (field) {
        .year, .iso_year => 4,
        .ordinal => 3,
        .weekday, .weekday_from_sunday, .epoch_seconds, .day_period, .offset, .zone_name, .abbreviation => 1,
        .fraction => 9,
        .century, .year_of_century, .iso_year_of_century, .month, .day, .iso_week, .week_from_monday, .week_from_sunday, .hour, .hour_12, .minute, .second => 2,
    };
}
