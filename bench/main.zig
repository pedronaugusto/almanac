//! almanac's benchmarks. `bay bench` runs them in ReleaseFast and writes one JSON line per row to
//! stdout; `bay test` runs each row once with `--smoke`. Timings are taken by hand, never in CI,
//! and none are claimed from a development machine. `zig-out/bench/bench <row prefix>` runs the rows
//! whose name starts with the prefix.
//!
//! - civil/from-days, civil/to-days: a date and its day count;
//! - zoned/from-timestamp/<zone>, zoned/from-datetime/<zone>: in UTC, New York and Lisbon;
//! - tz/load/<zone>: a zone from the embedded data;
//! - parse/rfc3339, format/rfc3339, parse/rfc9557;
//! - span/add-months, span/until-days.
const std = @import("std");
const almanac = @import("almanac");
const shakedown = @import("shakedown");
const provenance = @import("preflight_bench_options");

const WorkloadError = almanac.text.ParseZonedError || almanac.ArithmeticError || std.Io.Writer.Error;
const Row = shakedown.bench.Row(Bench, WorkloadError);

const Bench = struct {
    gpa: std.mem.Allocator,
    io: std.Io,
    db: almanac.Database = undefined,
    zone: almanac.Zone = undefined,
    sink: i128 = 0,

    fn fromDays(_: *Bench, units: u64) WorkloadError!void {
        for (0..@intCast(units)) |i| std.mem.doNotOptimizeAway((try almanac.Date.fromDays(@intCast(spread(i, 2_000_000)))).day);
    }

    fn toDays(b: *Bench, units: u64) WorkloadError!void {
        for (0..@intCast(units)) |i| b.sink +%= (try almanac.Date.init(@intCast(1900 + i % 200), @intCast(1 + i % 12), @intCast(1 + i % 28))).days();
    }

    fn parseRfc3339(_: *Bench, units: u64) WorkloadError!void {
        for (0..@intCast(units)) |_| std.mem.doNotOptimizeAway(try almanac.text.parseTimestamp("2026-10-31T09:00:00.123456789+01:00", .{}));
    }

    fn formatRfc3339(b: *Bench, units: u64) WorkloadError!void {
        for (0..@intCast(units)) |i| {
            var buffer: [almanac.text.timestamp_len]u8 = undefined;
            var w: std.Io.Writer = .fixed(&buffer);
            try almanac.text.writeTimestamp(&w, almanac.Timestamp.fromRaw(@as(i96, spread(i, 1_000_000)) * 1_000_000_007), null);
            b.sink +%= w.end;
        }
    }

    /// The zone is in the database's cache, as it is from a program's second reading on.
    fn parseRfc9557(b: *Bench, units: u64) WorkloadError!void {
        for (0..@intCast(units)) |_| {
            var p = try almanac.text.parseZoned(&b.db, b.io, "2026-10-31T09:00:00+00:00[Europe/Lisbon]", .{});
            defer p.release();
            std.mem.doNotOptimizeAway(p.zoned.timestamp);
        }
    }

    fn addMonths(b: *Bench, units: u64) WorkloadError!void {
        const d = try almanac.Date.init(2024, 1, 31);
        for (0..@intCast(units)) |i| b.sink +%= (try d.add(try almanac.Span.fromSigned(.{ .months = @intCast(i % 120) }), .constrain)).days();
    }

    fn untilDays(b: *Bench, units: u64) WorkloadError!void {
        const from = try almanac.Date.init(2000, 2, 29);
        for (0..@intCast(units)) |i| b.sink +%= (try from.until(try almanac.Date.fromDays(@intCast(spread(i, 40_000))), .{ .largest = .year })).get(.day);
    }

    fn zoneTeardown(b: *Bench) WorkloadError!void {
        b.zone.release();
        b.db.deinit();
    }
};

/// The `i`th input of `n`, in steps of a prime: every one is met, and the few a short batch holds
/// lie all over the range, not at its start.
fn spread(i: u64, comptime n: u32) u32 {
    const stride = 7919;
    comptime std.debug.assert(n % stride != 0);
    return @intCast((i *% stride) % n);
}

/// The workloads of one zone of the embedded data.
fn InZone(comptime name: []const u8) type {
    return struct {
        const fixture: Row.Fixture = .{ .lifetime = .row, .setup = setup, .teardown = Bench.zoneTeardown };

        fn setup(b: *Bench) WorkloadError!void {
            b.db = .init(b.gpa, .{ .embedded = &almanac.tzdb });
            errdefer b.db.deinit();
            b.zone = try b.db.zone(b.io, name);
        }

        /// An instant on the hour, over the 114 years from 1970.
        fn fromTimestamp(b: *Bench, units: u64) WorkloadError!void {
            for (0..@intCast(units)) |i| {
                const t = almanac.Timestamp.fromRaw(@as(i96, spread(i, 1_000_000)) * std.time.ns_per_hour);
                std.mem.doNotOptimizeAway((try almanac.Zoned.init(t, b.zone.get())).dateTime().time.hour);
            }
        }

        /// A wall clock at half past, over the 54 years from 1970.
        fn fromDateTime(b: *Bench, units: u64) WorkloadError!void {
            for (0..@intCast(units)) |i| {
                const dt: almanac.DateTime = .{ .date = try almanac.Date.fromDays(@intCast(spread(i, 20_000))), .time = try almanac.Time.init(@intCast(i % 24), 30, 0, 0) };
                std.mem.doNotOptimizeAway((try almanac.Zoned.fromDateTime(dt, b.zone.get(), .compatible)).timestamp);
            }
        }

        fn load(b: *Bench, units: u64) WorkloadError!void {
            for (0..@intCast(units)) |_| {
                var loaded = try almanac.TimeZone.fromTzif(b.gpa, almanac.tzdb.find(name) orelse return error.ZoneNotFound, name);
                defer loaded.free();
                b.sink +%= loaded.transitions.len;
            }
        }
    };
}

fn zoneRows(comptime name: []const u8) [3]Row {
    const Zone = InZone(name);
    return .{
        .{ .name = "zoned/from-timestamp/" ++ name, .unit = "conversion", .run = Zone.fromTimestamp, .fixture = Zone.fixture },
        .{ .name = "zoned/from-datetime/" ++ name, .unit = "conversion", .run = Zone.fromDateTime, .fixture = Zone.fixture },
        .{ .name = "tz/load/" ++ name, .unit = "zone", .run = Zone.load },
    };
}

const rows = [_]Row{
    .{ .name = "civil/from-days", .unit = "date", .run = Bench.fromDays },
    .{ .name = "civil/to-days", .unit = "date", .run = Bench.toDays },
} ++ zoneRows("UTC") ++ zoneRows("America/New_York") ++ zoneRows("Europe/Lisbon") ++ [_]Row{
    .{ .name = "parse/rfc3339", .unit = "text", .run = Bench.parseRfc3339 },
    .{ .name = "format/rfc3339", .unit = "text", .run = Bench.formatRfc3339 },
    .{ .name = "parse/rfc9557", .unit = "text", .run = Bench.parseRfc9557, .fixture = InZone("Europe/Lisbon").fixture },
    .{ .name = "span/add-months", .unit = "addition", .run = Bench.addMonths },
    .{ .name = "span/until-days", .unit = "difference", .run = Bench.untilDays },
};

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    const options = try shakedown.bench.Options.fromArguments(args[1..]);
    var buffer: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writerStreaming(init.io, &buffer);
    var b: Bench = .{ .gpa = init.gpa, .io = init.io };
    try shakedown.bench.run(WorkloadError, init.gpa, init.io, &stdout.interface, &b, &rows, .{ .commit = provenance.commit, .cpu = provenance.cpu, .os = provenance.os }, options);
    try stdout.interface.flush();
    std.mem.doNotOptimizeAway(b.sink);
}
