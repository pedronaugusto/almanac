//! A `Database` over this machine's zone files, with the directories it reads. `open` finds the
//! zone files' directory and opens it, and `/etc` for the `localtime` link `Database.local` reads;
//! `close` closes both and frees the database. A `Zone` handle outlives it, as it outlives a
//! `Database`. It may be moved until its first use: the database holds the handles by value, not
//! pointers into the `System`. A program that opens its directories itself (a sandbox, a test)
//! makes a `Database` over them instead.
const System = @This();
const std = @import("std");
const aegis = @import("aegis");
const Database = @import("Database.zig");
const Embedded = @import("zone.zig").embedded.Embedded;
const target_os = @import("builtin").target.os.tag;
const Io = std.Io;
const Allocator = std.mem.Allocator;

/// `zone`, `local` and `refresh` are its.
database: Database,
/// Private: the zone files' directory, lent to the database and closed by `close`.
zoneinfo: ?aegis.own.Dir,
/// Private: `/etc`, lent to the database and closed by `close`.
etc: ?aegis.own.Dir,

pub const Options = struct {
    /// `&almanac.tzdb`, read where the machine has no such zone. Null adds nothing to the program;
    /// Windows has no zone files, so there, with no `zoneinfo_path`, null leaves no named zone but UTC.
    embedded: ?*const Embedded = null,
    /// Where the zone files are; null tries `/usr/share/zoneinfo`, `/usr/share/lib/zoneinfo`,
    /// `/etc/zoneinfo`, and Android's `/apex/com.android.tzdata/etc/tz` and `/system/usr/share/zoneinfo`,
    /// and takes the first there is.
    zoneinfo_path: ?[]const u8 = null,
    max_zone_bytes: aegis.units.Bytes(u32) = .literal("1MiB"),
};

/// `NotFound`: `zoneinfo_path` names no directory. `ReadFailed`: a directory is there and cannot be
/// opened. `Canceled`: the caller's `Io` canceled an open.
pub const OpenError = error{ NotFound, ReadFailed, Canceled };

/// Where the zone files are where `zoneinfo_path` is null, in the order tried.
const zoneinfo_paths = [_][]const u8{ "/usr/share/zoneinfo", "/usr/share/lib/zoneinfo", "/etc/zoneinfo", "/apex/com.android.tzdata/etc/tz", "/system/usr/share/zoneinfo" };

/// Opens the machine's zone files. A machine with none (a container, Windows) is no error: the
/// database then has `embedded` alone. A directory that is there and cannot be opened is
/// `ReadFailed`, never a silent second answer.
pub fn open(gpa: Allocator, io: Io, options: Options) OpenError!System {
    const zones: ?Io.Dir = if (options.zoneinfo_path) |path|
        try openDirectory(io, path) orelse return error.NotFound
    else
        try openZoneinfo(io);
    errdefer if (zones) |dir| dir.close(io);
    // Windows has no `localtime` link: `Database.local` asks the system there.
    const links: ?Io.Dir = if (target_os == .windows) null else try openDirectory(io, "/etc");
    return .{
        .database = .init(gpa, .{
            .zoneinfo = if (zones) |dir| .of(dir) else null,
            .embedded = options.embedded,
            .localtime = if (links) |dir| .of(dir) else null,
            .max_zone_bytes = options.max_zone_bytes,
        }),
        .zoneinfo = if (zones) |dir| .init(dir) else null,
        .etc = if (links) |dir| .init(dir) else null,
    };
}

/// Frees the database and closes the directories it read. Handles to its zones stay valid.
pub fn close(s: *System, io: Io) void {
    s.database.deinit();
    if (s.zoneinfo) |*dir| dir.deinit(io);
    if (s.etc) |*dir| dir.deinit(io);
    s.* = undefined;
}

/// The first of `zoneinfo_paths` there is, or null where the machine has none.
fn openZoneinfo(io: Io) OpenError!?Io.Dir {
    if (target_os == .windows) return null;
    for (zoneinfo_paths) |path| {
        if (try openDirectory(io, path)) |dir| return dir;
    }
    return null;
}

/// The directory at `path`, or null where there is none.
fn openDirectory(io: Io, path: []const u8) OpenError!?Io.Dir {
    const dir = Io.Dir.cwd().openDir(io, path, .{}) catch |err| return switch (err) {
        error.FileNotFound, error.NotDir, error.NetworkNotFound => null,
        error.Canceled => error.Canceled,
        else => error.ReadFailed,
    };
    return dir;
}
