//! Finding, loading and caching zones. The system's zone files are read beneath the caller's
//! `zoneinfo` directory handle, never by an absolute path, through the caller's `Io` on each call,
//! so a load is canceled at its reads. Each zone loaded is one `aegis.Shared` block, handed out as
//! counted `Zone` handles; the cache holds one handle per name under an `aegis.RwGuarded`, so a
//! lookup of a loaded zone is a shared read. `refresh` never frees a zone in use: a zone whose file
//! changed is loaded as a new block that replaces the cache's handle, and the old block lives until
//! its last holder releases it. There is no global database: a program keeps the one it makes.
const Database = @This();
const std = @import("std");
const aegis = @import("aegis");
const TimeZone = @import("TimeZone.zig");
const units = @import("units.zig");
const Embedded = @import("zone.zig").embedded.Embedded;
const windows_zones = @import("zone.zig").windows;
const android = @import("zone.zig").android;
const builtin_target = @import("builtin").target;
const target_os = builtin_target.os.tag;
const Io = std.Io;
const Allocator = std.mem.Allocator;

/// `ZoneNotFound`: no source has the zone (a name that climbs out of the zoneinfo directory names
/// none). `Corrupt`: its file, or its entry in the embedded data, is no TZif file. `LeapSeconds`:
/// it counts leap seconds (a `right/` zone). `TooLarge`: its file is over `max_zone_bytes`, or `names`
/// met more of them than it was given room for.
/// `Canceled`: the caller's `Io` canceled a read. `ReadFailed`: the system refused a read.
pub const ZoneError = error{ ZoneNotFound, Corrupt, LeapSeconds, TooLarge, Canceled, ReadFailed, OutOfMemory };

pub const Source = enum {
    /// The system's zoneinfo.
    system,
    /// almanac's copy of the IANA data (`almanac.tzdb`), where the options name it.
    embedded,
    /// Made here: UTC when no source has it, a POSIX string from `$TZ`, a local zone with no name.
    builtin,
};

pub const Options = struct {
    /// The system's zoneinfo, opened by the caller (`/usr/share/zoneinfo` on most systems; `System`
    /// finds and opens the machine's); null where there is none (Windows) or only the embedded data
    /// is wanted. Android's holds no file a zone but one of them all, `tzdata`, which is read for a
    /// name the directory itself does not have.
    zoneinfo: ?aegis.own.Unowned(Io.Dir) = null,
    /// almanac's copy of the IANA data, `&almanac.tzdb`, read where the system has no such zone
    /// (or there is no `zoneinfo`); null reads the system's files alone. A program that names
    /// `almanac.tzdb` carries its 280 KiB; one that does not compiles none of it.
    embedded: ?*const Embedded = null,
    /// The directory holding the system's `localtime` link (`/etc` on most systems), opened by the
    /// caller; null where there is none.
    localtime: ?aegis.own.Unowned(Io.Dir) = null,
    max_zone_bytes: aegis.units.Bytes(u32) = .literal("1MiB"),
};

/// A counted handle to a zone: it stays valid until released, whatever `refresh` does.
pub const Zone = struct {
    shared: aegis.Shared(TimeZone, TimeZone.free),
    from: Source,

    pub fn get(z: *const Zone) *const TimeZone {
        return z.shared.get();
    }

    pub fn source(z: *const Zone) Source {
        return z.from;
    }

    /// Another handle to the same zone; release both.
    pub fn retain(z: *const Zone) Zone {
        return .{ .shared = z.shared.retain(), .from = z.from };
    }

    pub fn release(z: *Zone) void {
        z.shared.release();
    }

    /// Whether two handles hold the same loaded zone (a refreshed zone is a new one).
    pub fn same(a: *const Zone, b: *const Zone) bool {
        return a.get() == b.get();
    }
};

/// A file's modification time, on the real clock.
const Mtime = aegis.units.Instant(.real, .nanosecond, i96);

/// What identifies a file's contents for `refresh`: its inode, size and modification time.
const Stamp = struct {
    inode: Io.File.INode,
    size: u64,
    mtime: Mtime,

    fn of(s: Io.File.Stat) Stamp {
        return .{ .inode = s.inode, .size = s.size, .mtime = .fromTimestamp(s.mtime, .exact) };
    }

    fn eql(a: Stamp, b: Stamp) bool {
        return a.inode == b.inode and a.size == b.size and a.mtime.eql(b.mtime);
    }
};

const Entry = struct {
    zone: Zone,
    /// For a system file: the path read beneath `zoneinfo` (links followed) and its stamp. A zone out of
    /// Android's file has that file's.
    path: ?[]u8 = null,
    stamp: ?Stamp = null,
};

const Cache = struct {
    entries: std.StringHashMapUnmanaged(Entry) = .empty,
};

gpa: Allocator,
options: Options,
cache: aegis.RwGuarded(Cache),

/// The IANA zone CLDR gives a Windows time zone name by default (`Eastern Standard Time` is
/// `America/New_York`), or null for a name CLDR does not map.
pub fn ianaForWindows(name: []const u8) ?[]const u8 {
    const pairs = &windows_zones.pairs;
    var low: usize = 0;
    var high: usize = pairs.len;
    while (low < high) {
        const mid = low + (high - low) / 2;
        switch (std.mem.order(u8, pairs[mid].windows, name)) {
            .eq => return pairs[mid].iana,
            .lt => low = mid + 1,
            .gt => high = mid,
        }
    }
    return null;
}

pub fn init(gpa: Allocator, options: Options) Database {
    return .{ .gpa = gpa, .options = options, .cache = .init(.{}) };
}

/// Releases the cache's handles. Handles held elsewhere stay valid: each zone is its own block.
pub fn deinit(db: *Database) void {
    const cache = db.cache.teardown();
    var it = cache.entries.iterator();
    while (it.next()) |e| db.dropEntry(e.key_ptr.*, e.value_ptr);
    cache.entries.deinit(db.gpa);
    db.* = undefined;
}

fn dropEntry(db: *Database, key: []const u8, e: *Entry) void {
    e.zone.release();
    if (e.path) |p| db.gpa.free(p);
    db.gpa.free(key);
}

/// The bytes of the longest zone name.
const longest_name = 255;

/// An IANA zone name as almanac reads one: components of letters, digits, `_`, `-` and `+`,
/// separated by `/`, none empty, `.` or `..`, and no longer than 255 bytes. Anything else names no
/// zone, so no path outside the zoneinfo directory is ever formed from a name.
pub fn validName(name: []const u8) bool {
    if (name.len == 0 or name.len > longest_name) return false;
    var parts = std.mem.splitScalar(u8, name, '/');
    while (parts.next()) |part| {
        if (part.len == 0) return false;
        for (part) |c| if (!(std.ascii.isAlphanumeric(c) or c == '_' or c == '-' or c == '+')) return false;
    }
    return true;
}

/// The zone `name` names, from the cache or loaded from the sources the options name: the system's
/// files beneath `zoneinfo`, then the embedded data, read only when the system has no such zone (a
/// name whose link leaves the directory is one it does not have); a damaged or unreadable system
/// file is an error, never a silent second answer. "UTC" that no source has is the built-in UTC.
/// Any text may be given: one that is no `validName` names no zone, and a name is its exact
/// spelling, `europe/lisbon` no zone, on a file system that ignores case too.
pub fn zone(db: *Database, io: Io, name: []const u8) ZoneError!Zone {
    if (!validName(name)) return error.ZoneNotFound;
    {
        var guard = db.cache.read(io) catch |err| return lockError(err);
        defer guard.deinit(io);
        if (guard.value().entries.get(name)) |e| return e.zone.retain();
    }
    var loaded = try db.load(io, name);
    errdefer loaded.zone.release();
    errdefer if (loaded.path) |p| db.gpa.free(p);
    var guard = db.cache.write(io) catch |err| return lockError(err);
    defer guard.deinit(io);
    const cache = guard.value();
    // Another caller may have loaded it meanwhile: theirs is kept.
    if (cache.entries.get(name)) |e| {
        loaded.zone.release();
        if (loaded.path) |p| db.gpa.free(p);
        return e.zone.retain();
    }
    const key = try db.gpa.dupe(u8, name);
    errdefer db.gpa.free(key);
    try cache.entries.put(db.gpa, key, loaded);
    return loaded.zone.retain();
}

fn lockError(err: anyerror) ZoneError {
    return switch (err) {
        error.Canceled => error.Canceled,
        else => error.ReadFailed,
    };
}

/// Loads a zone, its one handle the caller's.
fn load(db: *Database, io: Io, name: []const u8) ZoneError!Entry {
    if (db.options.zoneinfo) |dir| {
        if (try db.loadSystem(io, dir.get(), name)) |e| return e;
    }
    if (db.options.embedded) |data| if (data.find(name)) |bytes| {
        var value = try TimeZone.fromTzif(db.gpa, bytes, name);
        errdefer value.free();
        return .{ .zone = .{ .shared = try .createFrom(db.gpa, &value), .from = .embedded } };
    };
    if (std.mem.eql(u8, name, "UTC")) return .{ .zone = try db.builtin(TimeZone.utc) };
    return error.ZoneNotFound;
}

/// A zone of one offset for all time, as a handle (the zone an RFC 9557 `[+05:30]` names).
pub fn fixedZone(db: *Database, offset: units.Offset) ZoneError!Zone {
    return db.builtin(TimeZone.fixed(offset));
}

/// A zone made here, as a handle.
fn builtin(db: *Database, value: TimeZone) ZoneError!Zone {
    return .{ .shared = try .create(db.gpa, value), .from = .builtin };
}

/// The longest chain of links followed, and the deepest name reached through them.
const max_links = 8;

/// Whether a name's spelling is to be checked against the directory's, or came from its listing.
const Spelling = enum { unchecked, listed };

/// The path `name` reaches beneath `dir`, each link in it followed while it stays beneath; null
/// where the directory has no such zone: nothing is there, spelled as it is, or a link leaves the
/// directory or leads round in a circle.
fn resolvePath(io: Io, dir: Io.Dir, name: []const u8, spelling: Spelling, buffer: *[512]u8) ZoneError!?[]const u8 {
    var path: std.ArrayList(u8) = .initBuffer(buffer[0..256]);
    path.appendSliceAssumeCapacity(name);
    var hops: usize = 0;
    // The bytes at the path's end that are still `name`'s, their spelling not checked yet; what a
    // link's target gives is the directory's own.
    var unchecked: usize = if (spelling == .listed) 0 else name.len;
    // Each prefix of the path, shortest first, is checked for a link.
    var end: usize = 0;
    while (end < path.items.len) {
        end = std.mem.findScalarPos(u8, path.items, end + 1, '/') orelse path.items.len;
        var target_buffer: [256]u8 = undefined;
        const linked: ?usize = dir.readLink(io, path.items[0..end], &target_buffer) catch |err| switch (err) {
            error.NotLink => null,
            error.FileNotFound, error.NotDir => return null,
            error.Canceled => return error.Canceled,
            else => return error.ReadFailed,
        };
        if (path.items.len - end < unchecked) {
            if (!try spelledSo(io, dir, path.items[0..end])) return null;
            unchecked = path.items.len - end;
        }
        const n = linked orelse continue;
        hops += 1;
        if (hops > max_links) return null;
        const target = target_buffer[0..n];
        // Windows gives a link's target with its own separator, `\`, and an absolute one with a
        // drive: read as the `/` and the root they are, so a climb above the directory is seen.
        if (target_os == .windows) for (target) |*c| {
            if (c.* == '\\') c.* = '/';
        };
        if (target.len == 0 or target[0] == '/' or (target_os == .windows and target.len >= 2 and target[1] == ':')) return null;
        // The target, relative to the link's own directory, joined and normalized; climbing above
        // the zoneinfo directory names no zone.
        var joined: [512]u8 = undefined;
        const parent = if (std.mem.findScalarLast(u8, path.items[0..end], '/')) |slash| path.items[0..slash] else "";
        const rest = path.items[end..];
        const raw = std.mem.print(&joined, "{s}{s}{s}{s}", .{ parent, if (parent.len > 0) "/" else "", target, rest }) catch return null;
        var parts: [64][]const u8 = undefined;
        var depth: usize = 0;
        var it = std.mem.splitScalar(u8, raw, '/');
        while (it.next()) |part| {
            if (part.len == 0 or std.mem.eql(u8, part, ".")) continue;
            if (std.mem.eql(u8, part, "..")) {
                if (depth == 0) return null;
                depth -= 1;
                continue;
            }
            if (depth == parts.len) return null;
            parts[depth] = part;
            depth += 1;
        }
        if (depth == 0) return null;
        var next: std.ArrayList(u8) = .initBuffer(buffer[256..]);
        for (parts[0..depth], 0..) |part, i| {
            if (i > 0) next.appendBounded('/') catch return null;
            next.appendSliceBounded(part) catch return null;
        }
        path.clearRetainingCapacity();
        path.appendSliceAssumeCapacity(next.items);
        end = 0;
    }
    return path.items;
}

/// Whether the entry `path` reaches beneath `dir` has its last component's very spelling: a file
/// system that ignores case reaches `Lisbon` as `LISBON` too. `path` exists and is no longer than
/// 256 bytes, and only its last component may be a link.
fn spelledSo(io: Io, dir: Io.Dir, path: []const u8) ZoneError!bool {
    const start = if (std.mem.findScalarLast(u8, path, '/')) |slash| slash + 1 else 0;
    const letter = for (path[start..], start..) |c, i| {
        if (std.ascii.isAlphabetic(c)) break i;
    } else return true;
    // With one letter's case changed it is not there: the file system tells case apart.
    var changed_buffer: [256]u8 = undefined;
    const changed = changed_buffer[0..path.len];
    @memcpy(changed, path);
    changed[letter] = if (std.ascii.isUpper(path[letter])) std.ascii.toLower(path[letter]) else std.ascii.toUpper(path[letter]);
    var target: [256]u8 = undefined;
    const there = if (dir.readLink(io, changed, &target)) |_| true else |err| switch (err) {
        error.NotLink => true,
        error.FileNotFound => false,
        error.Canceled => return error.Canceled,
        else => return error.ReadFailed,
    };
    if (!there) return true;
    // It ignores case, or holds both: the directory's own listing says.
    const parent = if (start == 0) "." else path[0 .. start - 1];
    var listing = dir.openDir(io, parent, .{ .iterate = true }) catch |err| return readError(err);
    defer listing.close(io);
    var entries = listing.iterate();
    while (entries.next(io) catch |err| return readError(err)) |entry| {
        if (std.mem.eql(u8, entry.name, path[start..])) return true;
    }
    return false;
}

/// Loads `name` from the system's zoneinfo, or null where the system has no such zone, so the next
/// source is asked.
fn loadSystem(db: *Database, io: Io, dir: Io.Dir, name: []const u8) ZoneError!?Entry {
    var buffer: [512]u8 = undefined;
    const path = try resolvePath(io, dir, name, .unchecked, &buffer) orelse return db.readBundled(io, dir, name);
    const read = try db.readZone(io, dir, path, name);
    return read;
}

/// Android's one file of zones, open, its index walked an entry at a time.
const Bundle = struct {
    file: aegis.own.File,
    stat: Io.File.Stat,
    path: []const u8,
    /// Where the next entry not read yet is, and where the index ends, which is where the zones start.
    at: u32,
    data: u32,
    entries: [64 * android.Entry.len]u8 = undefined,
    /// The entries read and not given yet.
    given: usize = 0,
    held: usize = 0,

    /// The file beneath `dir`, or null where it holds none; `buffer` holds its path.
    fn open(io: Io, dir: Io.Dir, buffer: *[512]u8) ZoneError!?Bundle {
        const path = try resolvePath(io, dir, android.file_name, .unchecked, buffer) orelse return null;
        const file = dir.openFile(io, path, .{ .allow_directory = false }) catch |err| return switch (err) {
            error.FileNotFound, error.NotDir, error.IsDir => null,
            else => readError(err),
        };
        errdefer file.close(io);
        const stat = file.stat(io) catch |err| return readError(err);
        var start: [android.Header.len]u8 = undefined;
        const n = file.readPositionalAll(io, &start, 0) catch |err| return readError(err);
        const header = if (n < start.len) null else try android.Header.read(&start);
        const h = header orelse {
            file.close(io);
            return null;
        };
        return .{ .file = .init(file), .stat = stat, .path = path, .at = h.index, .data = h.data };
    }

    fn close(b: *Bundle, io: Io) void {
        b.file.deinit(io);
    }

    fn next(b: *Bundle, io: Io) ZoneError!?android.Entry {
        if (b.given == b.held) {
            if (b.at == b.data) return null;
            const wanted = @min(b.entries.len, b.data - b.at);
            const n = b.file.borrow().readPositionalAll(io, b.entries[0..wanted], b.at) catch |err| return readError(err);
            if (n < wanted) return error.Corrupt;
            b.at += @intCast(wanted);
            b.given = 0;
            b.held = wanted;
        }
        defer b.given += android.Entry.len;
        return .read(b.entries[b.given..][0..android.Entry.len]);
    }
};

/// Reads and parses the zone `name` out of Android's file beneath `dir`, or null where there is no
/// such file or it has no such zone.
fn readBundled(db: *Database, io: Io, dir: Io.Dir, name: []const u8) ZoneError!?Entry {
    var buffer: [512]u8 = undefined;
    var bundle = try Bundle.open(io, dir, &buffer) orelse return null;
    defer bundle.close(io);
    while (try bundle.next(io)) |entry| {
        if (!std.mem.eql(u8, entry.name(), name)) continue;
        return try db.readPart(io, bundle.file.borrow().*, bundle.stat, bundle.path, .{ .start = @as(u64, bundle.data) + entry.start, .len = entry.length }, name);
    }
    return null;
}

/// Reads and parses one zone file beneath `dir`, its handle and owned path the caller's.
fn readZone(db: *Database, io: Io, dir: Io.Dir, path: []const u8, name: ?[]const u8) ZoneError!?Entry {
    const file = dir.openFile(io, path, .{ .allow_directory = false }) catch |err| return switch (err) {
        error.FileNotFound, error.NotDir, error.IsDir => null,
        error.Canceled => error.Canceled,
        else => error.ReadFailed,
    };
    defer file.close(io);
    const stat = file.stat(io) catch |err| return readError(err);
    return try db.readPart(io, file, stat, path, .{ .start = 0, .len = stat.size }, name);
}

/// Where in a file a zone's TZif file is.
const Part = struct { start: u64, len: u64 };

/// Reads and parses the zone at `part` of `file`, which is `path` beneath `zoneinfo`.
fn readPart(db: *Database, io: Io, file: Io.File, stat: Io.File.Stat, path: []const u8, part: Part, name: ?[]const u8) ZoneError!Entry {
    if (aegis.units.Bytes(u64).fromRaw(part.len).compare(db.options.max_zone_bytes.convert(u64)) == .gt) return error.TooLarge;
    const bytes = try db.gpa.alloc(u8, @intCast(part.len));
    defer db.gpa.free(bytes);
    const n = file.readPositionalAll(io, bytes, part.start) catch |err| return readError(err);
    var value = TimeZone.fromTzif(db.gpa, bytes[0..n], name) catch |err| return switch (err) {
        error.Corrupt => error.Corrupt,
        error.LeapSeconds => error.LeapSeconds,
        error.OutOfMemory => error.OutOfMemory,
    };
    errdefer value.free();
    const owned_path = try db.gpa.dupe(u8, path);
    errdefer db.gpa.free(owned_path);
    return .{ .zone = .{ .shared = try .createFrom(db.gpa, &value), .from = .system }, .path = owned_path, .stamp = .of(stat) };
}

/// The names of the zones a database's sources have, as `names` found them.
pub const ZoneNames = struct {
    gpa: Allocator,
    /// Sorted by their bytes, each once.
    items: []const []const u8,

    pub fn deinit(n: *ZoneNames) void {
        for (n.items) |item| n.gpa.free(item);
        n.gpa.free(n.items);
        n.* = undefined;
    }

    /// The name as it is spelled here, of one written in any case: `Europe/Lisbon` for `europe/lisbon`.
    /// What a person typed becomes by it the one spelling `zone` takes.
    pub fn find(n: *const ZoneNames, written: []const u8) ?[]const u8 {
        for (n.items) |item| if (std.ascii.eqlIgnoreCase(item, written)) return item;
        return null;
    }
};

/// How much `names` may list.
pub const NamesOptions = struct {
    /// The most names taken from the sources, one that two of them have counted twice, and as many
    /// directories; past it the listing is `TooLarge`. The IANA database has about 600.
    max_names: u32 = 16_384,
};

/// Every zone the sources have, for a person to choose from: the embedded data's names, and the zone
/// files beneath `zoneinfo`, links to one that stay beneath it and what Android's `tzdata` holds among them; a directory that a link reaches is
/// not walked. A file is a zone's where it begins as a TZif file does, which is all that is read of it: one
/// damaged further on is listed, and `Corrupt` when it is loaded. Passed over are the second copies a system keeps: `posix/`, `right/`, `posixrules` and `localtime`.
/// The directory is read at each call; the names are `gpa`'s, freed by `deinit`.
pub fn names(db: *const Database, io: Io, gpa: Allocator, options: NamesOptions) ZoneError!ZoneNames {
    var found: Listing = .{ .gpa = gpa, .max = options.max_names };
    defer found.deinit();
    // Always answered: built in where no source has it.
    try found.add("UTC");
    if (db.options.embedded) |data| {
        var it = data.names();
        while (it.next()) |name| if (validName(name)) try found.add(name);
    }
    if (db.options.zoneinfo) |dir| {
        var beneath: Listing = .{ .gpa = gpa, .max = options.max_names };
        defer beneath.deinit();
        try listDirectory(io, dir.get(), "", &found, &beneath);
        // Grows as directories are found in directories: a name's length bounds how deep.
        var at: usize = 0;
        while (at < beneath.items.items.len) : (at += 1) try listDirectory(io, dir.get(), beneath.items.items[at], &found, &beneath);
        var buffer: [512]u8 = undefined;
        if (try Bundle.open(io, dir.get(), &buffer)) |opened| {
            var bundle = opened;
            defer bundle.close(io);
            while (try bundle.next(io)) |entry| if (validName(entry.name())) try found.add(entry.name());
        }
    }
    found.sortOnce();
    const items = try found.items.toOwnedSlice(gpa);
    return .{ .gpa = gpa, .items = items };
}

/// Names gathered, each its own allocation.
const Listing = struct {
    gpa: Allocator,
    max: usize,
    items: std.ArrayList([]const u8) = .empty,

    fn deinit(l: *Listing) void {
        for (l.items.items) |item| l.gpa.free(item);
        l.items.deinit(l.gpa);
    }

    fn add(l: *Listing, name: []const u8) ZoneError!void {
        if (l.items.items.len >= l.max) return error.TooLarge;
        const owned = try l.gpa.dupe(u8, name);
        errdefer l.gpa.free(owned);
        try l.items.append(l.gpa, owned);
    }

    /// Sorts the names and keeps one of each.
    fn sortOnce(l: *Listing) void {
        const items = l.items.items;
        std.mem.sort([]const u8, items, {}, struct {
            fn less(_: void, a: []const u8, b: []const u8) bool {
                return std.mem.order(u8, a, b) == .lt;
            }
        }.less);
        var kept: usize = 0;
        for (items) |item| {
            if (kept > 0 and std.mem.eql(u8, items[kept - 1], item)) {
                l.gpa.free(item);
                continue;
            }
            items[kept] = item;
            kept += 1;
        }
        l.items.shrinkRetainingCapacity(kept);
    }
};

/// The zones directly in `parent` beneath `dir` into `found`, and the directories in it into `beneath`.
fn listDirectory(io: Io, dir: Io.Dir, parent: []const u8, found: *Listing, beneath: *Listing) ZoneError!void {
    var open = dir.openDir(io, if (parent.len == 0) "." else parent, .{ .iterate = true }) catch |err| return readError(err);
    defer open.close(io);
    var entries = open.iterate();
    const before = if (parent.len == 0) 0 else parent.len + 1;
    while (entries.next(io) catch |err| return readError(err)) |entry| {
        if (before + entry.name.len > longest_name) continue;
        var buffer: [longest_name]u8 = undefined;
        const name = std.mem.print(&buffer, "{s}{s}{s}", .{ parent, if (parent.len == 0) "" else "/", entry.name }) catch aegis.assert.never("the name is no longer than the longest");
        if (!validName(name) or secondCopy(name)) continue;
        switch (entry.kind) {
            .directory => try beneath.add(name),
            // A file system may not say what an entry is.
            .file, .sym_link, .unknown => switch (try whatIs(io, dir, name)) {
                .zone => try found.add(name),
                .directory => try beneath.add(name),
                .other => {},
            },
            else => {},
        }
    }
}

/// What a system keeps beside its zones that holds them again: whole trees counting POSIX time and leap
/// seconds, and the files old readers take for the default rules and the local zone.
fn secondCopy(name: []const u8) bool {
    for ([_][]const u8{ "posix", "right", "posixrules", "localtime" }) |copy| if (std.mem.eql(u8, name, copy)) return true;
    return false;
}

const Entity = enum { zone, directory, other };

/// What a listed name reaches: a file that begins as a TZif file does, a directory by no link (one a link
/// reaches is not walked, so none is walked twice or in a circle), or something else.
fn whatIs(io: Io, dir: Io.Dir, name: []const u8) ZoneError!Entity {
    var buffer: [512]u8 = undefined;
    const path = try resolvePath(io, dir, name, .listed, &buffer) orelse return .other;
    const linked = !std.mem.eql(u8, path, name);
    const file = dir.openFile(io, path, .{ .allow_directory = false }) catch |err| return switch (err) {
        error.IsDir => if (linked) .other else .directory,
        error.FileNotFound, error.NotDir => .other,
        else => readError(err),
    };
    defer file.close(io);
    var magic: [4]u8 = undefined;
    const n = file.readPositionalAll(io, &magic, 0) catch |err| return readError(err);
    return if (std.mem.eql(u8, magic[0..n], "TZif")) .zone else .other;
}

/// What a failed read is to a caller: canceled, or failed.
fn readError(err: anyerror) ZoneError {
    return if (err == error.Canceled) error.Canceled else error.ReadFailed;
}

/// The local zone. `tz` is the caller's `$TZ`, read as POSIX reads it: unset (null) is the
/// system's, empty is UTC, `:name` or a zone name is that zone, anything else a POSIX TZ string.
/// The system's is the zone the `localtime` link names (its target's path past `zoneinfo/`), or the
/// file it reaches where that names none; with no `localtime`, UTC. Windows and Android say theirs
/// themselves, Android to a program that links libc: to another, unset is `ReadFailed` there, and the
/// zone's name is for the caller to find and give as `tz`. almanac reads no environment.
pub fn local(db: *Database, io: Io, tz: ?[]const u8) ZoneError!Zone {
    if (tz) |text| {
        if (text.len == 0) return db.zone(io, "UTC");
        const name = if (text[0] == ':') text[1..] else text;
        if (validName(name)) {
            if (db.zone(io, name)) |z| return z else |err| if (err != error.ZoneNotFound) return err;
        }
        const rule = TimeZone.posix(text) catch return error.ZoneNotFound;
        return db.builtin(rule);
    }
    if (target_os == .windows) return db.windowsLocal(io);
    if (comptime builtin_target.abi.isAndroid()) return db.androidLocal(io);
    const etc = (db.options.localtime orelse return db.zone(io, "UTC")).get();
    var target: [512]u8 = undefined;
    const linked: ?usize = if (etc.readLink(io, "localtime", &target)) |n| n else |err| switch (err) {
        error.NotLink => null,
        error.FileNotFound => return db.zone(io, "UTC"),
        error.Canceled => return error.Canceled,
        else => return error.ReadFailed,
    };
    if (linked) |n| {
        const link = target[0..n];
        if (std.mem.findLast(u8, link, "zoneinfo/")) |at| {
            const name = link[at + "zoneinfo/".len ..];
            if (validName(name)) {
                if (db.zone(io, name)) |z| return z else |err| if (err != error.ZoneNotFound) return err;
            }
        }
    }
    // A copy, or a link naming no zone: the file it reaches, with no name.
    var entry = try db.readZone(io, etc, "localtime", null) orelse return db.zone(io, "UTC");
    if (entry.path) |p| db.gpa.free(p);
    entry.zone.from = .builtin;
    return entry.zone;
}

/// sys/system_properties.h: the length of the property's value, which with its zero is 92 bytes at most.
extern "c" fn __system_property_get(name: [*:0]const u8, value: *[92]u8) c_int;

/// Android's local zone: the property its settings keep, a zone's name or an offset as Java writes one.
fn androidLocal(db: *Database, io: Io) ZoneError!Zone {
    if (comptime !@import("builtin").link_libc) return error.ReadFailed;
    var value: [92]u8 = undefined;
    const n = __system_property_get("persist.sys.timezone", &value);
    // Not set yet, as while a device is first started.
    if (n <= 0) return db.zone(io, "UTC");
    const id = value[0..@intCast(n)];
    if (db.zone(io, id)) |z| return z else |err| if (err != error.ZoneNotFound) return err;
    const offset = android.customOffset(id) orelse return error.ZoneNotFound;
    return db.fixedZone(units.Offset.init(offset) catch return error.ZoneNotFound);
}

/// TIME_DYNAMIC_ZONE_INFORMATION (timezoneapi.h).
const DynamicZone = extern struct {
    bias: i32,
    standard_name: [32]u16,
    standard_date: [8]u16,
    standard_bias: i32,
    daylight_name: [32]u16,
    daylight_date: [8]u16,
    daylight_bias: i32,
    key_name: [128]u16,
    dynamic_daylight_time_disabled: u8,
};

extern "kernel32" fn GetDynamicTimeZoneInformation(info: *DynamicZone) callconv(.winapi) u32;

/// Windows' local zone: its time zone key name mapped to an IANA name through CLDR, read from the
/// sources the options name (the embedded data, as Windows has no zoneinfo). Where the user turned daylight saving adjustment off,
/// the clock keeps standard time all year: a fixed offset.
fn windowsLocal(db: *Database, io: Io) ZoneError!Zone {
    var info: DynamicZone = undefined;
    if (GetDynamicTimeZoneInformation(&info) == 0xFFFF_FFFF) return error.ReadFailed;
    if (info.dynamic_daylight_time_disabled != 0) {
        const offset = units.Offset.init(-info.bias * 60) catch return error.Corrupt;
        return db.builtin(TimeZone.fixed(offset));
    }
    const length = std.mem.findScalar(u16, &info.key_name, 0) orelse info.key_name.len;
    var name: [512]u8 = undefined;
    const n = std.unicode.utf16LeToUtf8(&name, info.key_name[0..length]) catch return error.ZoneNotFound;
    return db.zone(io, ianaForWindows(name[0..n]) orelse return error.ZoneNotFound);
}

pub const Refreshed = struct {
    /// Zones whose files changed, or whose names reach another file now, loaded again.
    replaced: usize = 0,
    /// Zones whose names reach no file now, dropped from the cache (their holders keep them).
    removed: usize = 0,
};

/// Re-reads the cached system zones whose files changed (by inode, size and modification time) or
/// whose names reach another file now, their links followed again, each as a new zone with a new
/// identity; handles to the old ones keep them until released.
/// Nothing in use is freed. The cache is held for writing while files are checked.
pub fn refresh(db: *Database, io: Io) ZoneError!Refreshed {
    var out: Refreshed = .{};
    const dir = (db.options.zoneinfo orelse return out).get();
    var guard = db.cache.write(io) catch |err| return lockError(err);
    defer guard.deinit(io);
    const cache = guard.value();
    var gone: std.ArrayList([]const u8) = .empty;
    defer gone.deinit(db.gpa);
    var it = cache.entries.iterator();
    while (it.next()) |e| {
        const old_path = e.value_ptr.path orelse continue;
        const old = e.value_ptr.stamp.?;
        var buffer: [512]u8 = undefined;
        const own = try resolvePath(io, dir, e.key_ptr.*, .unchecked, &buffer);
        // With no file of its own it is out of Android's, or gone.
        const path = own orelse try resolvePath(io, dir, android.file_name, .unchecked, &buffer) orelse {
            try gone.append(db.gpa, e.key_ptr.*);
            continue;
        };
        if (std.mem.eql(u8, path, old_path)) {
            const stat = dir.statFile(io, path, .{}) catch |err| switch (err) {
                error.FileNotFound, error.NotDir => {
                    try gone.append(db.gpa, e.key_ptr.*);
                    continue;
                },
                error.Canceled => return error.Canceled,
                else => return error.ReadFailed,
            };
            if (Stamp.of(stat).eql(old)) continue;
        }
        const read = if (own != null) try db.readZone(io, dir, path, e.key_ptr.*) else try db.readBundled(io, dir, e.key_ptr.*);
        const fresh = read orelse {
            try gone.append(db.gpa, e.key_ptr.*);
            continue;
        };
        e.value_ptr.zone.release();
        db.gpa.free(old_path);
        e.value_ptr.* = fresh;
        out.replaced += 1;
    }
    for (gone.items) |key| {
        var removed = cache.entries.fetchRemove(key).?;
        db.dropEntry(removed.key, &removed.value);
        out.removed += 1;
    }
    return out;
}
