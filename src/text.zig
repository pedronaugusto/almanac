//! Text that needs more than one type: an instant and a zoned value read from RFC 3339 and RFC 9557
//! as Temporal reads them, and an instant written. A date, a time, a date-time and a span each read
//! their own text (`Date.fromText` and its siblings), under the `Options` declared here. Every parser
//! takes any bytes at all and refuses what it does not read with `ParseError.Invalid`, `Diagnostics`
//! saying where and what was expected. `strict` answers whether a text is exactly RFC 3339.
const std = @import("std");
const units = @import("units.zig");
const iso = @import("text/iso.zig");
const write = @import("text/write.zig");
const instant = @import("instant.zig");
const resolve = @import("resolve.zig");
const Date = @import("Date.zig");
const Time = @import("Time.zig");
const DateTime = @import("DateTime.zig");
const Zoned = @import("Zoned.zig");
const Database = @import("Database.zig");
const Timestamp = instant.Timestamp;
const Offset = units.Offset;

pub const strict = @import("text/strict.zig");
/// HTTP's dates: RFC 9110's one form written, its three read.
pub const http = @import("text/http.zig");
/// Mail's dates: RFC 5322's form, and its obsolete ones read.
pub const mail = @import("text/mail.zig");
pub const ParseError = iso.ParseError;
pub const Diagnostics = iso.Diagnostics;
pub const Options = iso.Options;

const invalid = iso.refuse;

/// An instant written with its offset (`2026-10-31T09:00:00Z`, `2026-10-31T10:00:00+01:00`, an
/// RFC 9557 annotation after it allowed and passed over): Temporal's `Instant.from`.
pub fn parseTimestamp(text: []const u8, options: Options) ParseError!Timestamp {
    const dt = try iso.dateTimeNoCalendar(text, options);
    const time = dt.time orelse return invalid(options, text.len, "a time");
    const written = dt.offset orelse return invalid(options, text.len, "an offset or 'Z'");
    const offset_ns: iso.OffsetNs = switch (written) {
        .z => .fromRaw(0),
        .numeric => |n| n.nanoseconds,
    };
    const local = resolve.wallClock(.{ .date = Date.fromCivil(dt.date), .time = Time.fromCivil(time) });
    const at = local.sub(offset_ns) catch return invalid(options, 0, "an instant from -9999 to 9999");
    return instant.timestamp(at) catch invalid(options, 0, "an instant from -9999 to 9999");
}

pub const ParseZonedOptions = struct {
    /// How a wall clock the zone skips or repeats is resolved where no offset is written
    /// (Temporal's default).
    disambiguation: units.Disambiguation = .compatible,
    /// How a written offset is weighed against the zone's (Temporal's default: refused where it
    /// disagrees).
    offset: units.OffsetConflict = .reject,
    /// `Options.unknown_annotations`.
    unknown_annotations: @FieldType(Options, "unknown_annotations") = .ignore,
    /// Written where the text is refused as `Invalid`, during the call only.
    diagnostics: ?*Diagnostics = null,
};

/// A zoned value and the handle to the zone it borrows; release the handle when done with both.
pub const ParsedZoned = struct {
    zoned: Zoned,
    zone: Database.Zone,

    pub fn release(p: *ParsedZoned) void {
        p.zone.release();
    }
};

pub const ParseZonedError = ParseError || Database.ZoneError || resolve.ResolveError || error{OffsetConflict};

/// An RFC 9557 zoned date-time (`2026-10-31T09:00:00+00:00[Europe/Lisbon]`): Temporal's
/// `ZonedDateTime.from`. The zone annotation is required: a name from `db`, or an offset. A
/// written offset is weighed by `options.offset` (matched to the minute where it was written to
/// the minute); `Z` takes the instant as written; with no time, the day's start.
pub fn parseZoned(db: *Database, io: std.Io, text: []const u8, options: ParseZonedOptions) ParseZonedError!ParsedZoned {
    const reading: Options = .{ .unknown_annotations = options.unknown_annotations, .diagnostics = options.diagnostics };
    const dt = try iso.dateTime(text, reading);
    const annotation = dt.zone orelse return invalid(reading, text.len, "a time zone annotation");
    var zone = switch (annotation) {
        .name => |n| try db.zone(io, n),
        .offset => |o| try db.fixedZone(o),
    };
    errdefer zone.release();
    const tz = zone.get();
    const at: resolve.Epoch = if (dt.time) |time| blk: {
        const civil: DateTime = .{ .date = Date.fromCivil(dt.date), .time = Time.fromCivil(time) };
        const written = dt.offset orelse break :blk try resolve.resolve(tz, civil, options.disambiguation);
        break :blk switch (written) {
            .z => try resolve.checked(resolve.wallClock(civil)),
            .numeric => |n| blk2: {
                // An offset finer than a second matches no zone's: taken as written, or refused.
                const o = written.whole() orelse switch (options.offset) {
                    .use => break :blk2 try resolve.checked(resolve.wallClock(civil).sub(n.nanoseconds) catch return error.OutOfRange),
                    .ignore => break :blk2 try resolve.resolve(tz, civil, options.disambiguation),
                    .prefer => break :blk2 try resolve.resolve(tz, civil, options.disambiguation),
                    .reject => return error.OffsetConflict,
                };
                break :blk2 try resolve.resolveWithOffset(tz, civil, o, options.offset, options.disambiguation, !n.seconds);
            },
        };
    } else try resolve.startOfDay(tz, Date.fromCivil(dt.date));
    return .{ .zoned = try Zoned.init(at, tz), .zone = zone };
}

/// The most bytes `writeTimestamp` writes.
pub const timestamp_len = DateTime.max_text_len + write.offset_len;

/// An instant as RFC 3339 writes it: in UTC with `Z` (`offset` null), or at `offset`. The
/// fraction of the second where there is one.
pub fn writeTimestamp(w: *std.Io.Writer, at: anytype, offset: ?Offset) (std.Io.Writer.Error || units.RangeError)!void {
    const dt = try instant.toDateTime(at, offset orelse .utc);
    try dt.format(w);
    if (offset) |o| try write.offset(w, o.seconds.raw()) else try w.writeByte('Z');
}
