//! Spans in words: the spellings read, what is refused because it has two meanings, what is written,
//! and that a span written is read back field for field.
const std = @import("std");
const shakedown = @import("shakedown");
const almanac = @import("almanac.zig");
const Span = almanac.Span;
const testing = std.testing;

fn span(fields: Span.Signed) Span {
    return Span.fromSigned(fields) catch unreachable; // unreachable: every test names a span within the bounds
}

test "words read: each unit stays the unit it names" {
    const cases = [_]struct { []const u8, Span.Signed }{
        .{ "2h 30m", .{ .hours = 2, .minutes = 30 } },
        .{ "2h30m", .{ .hours = 2, .minutes = 30 } },
        .{ "1 year, 2 months", .{ .years = 1, .months = 2 } },
        .{ "1 year, 2 months, and 3 days", .{ .years = 1, .months = 2, .days = 3 } },
        .{ "1 hour and 30 minutes", .{ .hours = 1, .minutes = 30 } },
        .{ "90 min", .{ .minutes = 90 } },
        .{ "30 days", .{ .days = 30 } },
        .{ "1y 2mo 3w 4d 5h 6m 7s 8ms 9us 10ns", .{ .years = 1, .months = 2, .weeks = 3, .days = 4, .hours = 5, .minutes = 6, .seconds = 7, .milliseconds = 8, .microseconds = 9, .nanoseconds = 10 } },
        .{ "3 days ago", .{ .days = -3 } },
        .{ "-2h", .{ .hours = -2 } },
        .{ "+2h", .{ .hours = 2 } },
        .{ "1.5 hours", .{ .hours = 1, .minutes = 30 } },
        .{ "1.5 hours ago", .{ .hours = -1, .minutes = -30 } },
        .{ "2h 0.25m", .{ .hours = 2, .seconds = 15 } },
        .{ "2.5ms", .{ .milliseconds = 2, .microseconds = 500 } },
        .{ "0.000000001s", .{ .nanoseconds = 1 } },
        .{ "4\u{b5}s", .{ .microseconds = 4 } },
        .{ "4 \u{3bc}s", .{ .microseconds = 4 } },
        .{ "2 HOURS", .{ .hours = 2 } },
        .{ "0s", .{} },
    };
    for (cases) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        try testing.expect((try Span.fromWords(case[0], .{})).eql(span(case[1])));
    }
}

test "words refused: two meanings, a wrong order, and what is no span" {
    for ([_][]const u8{
        "",                                           "5",                 "h",      "1M",       "1 fortnight",   "1h 2h",
        "30m 2h",                                     "1,000 hours",       "1,5h",   "1.5h 10m", "1.5 days",      "0.5 months",
        "0.0001us",                                   "1h ",               " 1h",    "1h,",      "1h, ago",       "-1h ago",
        "1h ago 2m",                                  "1h andthen 2m",     "1h and", "2:30",     "PT2H",          "- 2h",
        "4294967296 y",                               "104249991375 days", "1h\n2m", "1.h",      "1.0000000000s", "1hago",
        "99999999999999999999999999999999999999999h",
    }) |text| {
        errdefer std.debug.print("accepted {s}\n", .{text});
        try testing.expectError(error.Invalid, Span.fromWords(text, .{}));
    }
    var diagnostics: almanac.text.Diagnostics = .{};
    try testing.expectError(error.Invalid, Span.fromWords("2h 1M", .{ .diagnostics = &diagnostics }));
    try testing.expectEqual(4, diagnostics.offset);
    try testing.expectEqualStrings("'mo' for months or 'm' for minutes", diagnostics.expected);
    try testing.expectError(error.Invalid, Span.fromWords("30m 2h", .{ .diagnostics = &diagnostics }));
    try testing.expectEqual(5, diagnostics.offset);
}

fn expectWritten(want: []const u8, value: Span, options: Span.Words.Options) !void {
    var buffer: [Span.Words.max_text_len]u8 = undefined;
    var w: std.Io.Writer = .fixed(&buffer);
    try w.print("{f}", .{value.words(options)});
    try testing.expectEqualStrings(want, w.buffered());
}

test "words written: short and long, one and many, the sign before or after" {
    const value = span(.{ .years = 1, .months = 2, .days = 1, .hours = 5 });
    try expectWritten("1y 2mo 1d 5h", value, .{});
    try expectWritten("1 year, 2 months, 1 day, 5 hours", value, .{ .style = .long });
    try expectWritten("-1y 2mo 1d 5h", value.negate(), .{});
    try expectWritten("1 year, 2 months, 1 day, 5 hours ago", value.negate(), .{ .style = .long, .sign = .ago });
    try expectWritten("0s", .zero, .{});
    try expectWritten("0 seconds", .zero, .{ .style = .long, .sign = .ago });
    // 90 minutes stay 90 minutes: writing converts nothing.
    try expectWritten("90m", span(.{ .minutes = 90 }), .{});
}

fn anyWords(_: void, case: *shakedown.Case) !void {
    const g = shakedown.gen;
    const value = Span.init(if (g.boolean(case.source)) .negative else .positive, .{
        .years = g.intRange(case.source, u32, 0, std.math.maxInt(u32)),
        .months = g.intRange(case.source, u32, 0, 20),
        .weeks = g.intRange(case.source, u32, 0, 20),
        .days = g.intRange(case.source, u64, 0, 100_000_000_000),
        .hours = g.intRange(case.source, u64, 0, 30),
        .minutes = g.intRange(case.source, u64, 0, 1_000_000),
        .seconds = g.intRange(case.source, u64, 0, 100),
        .milliseconds = g.intRange(case.source, u64, 0, 2_000),
        // Past what a u64 counts, which a span of microseconds may be.
        .microseconds = @as(u128, g.intRange(case.source, u64, 0, 1_000_000_000)) * 1_000_000_000_000,
        .nanoseconds = g.intRange(case.source, u64, 0, 2_000_000_000),
    }) catch return;
    const options: Span.Words.Options = .{
        .style = if (g.boolean(case.source)) .long else .short,
        .sign = if (g.boolean(case.source)) .ago else .minus,
    };
    var buffer: [Span.Words.max_text_len]u8 = undefined;
    var w: std.Io.Writer = .fixed(&buffer);
    try value.words(options).format(&w);
    try testing.expect((try Span.fromWords(w.buffered(), .{})).eql(value));
}

test "property: a span written in words reads back field for field" {
    try shakedown.check(testing.allocator, {}, anyWords, .{ .cases = 3000, .seed = 0x3344 });
}

fn anyText(_: void, case: *shakedown.Case) !void {
    var buffer: [96]u8 = undefined;
    const text = shakedown.gen.mutated(case.source, &buffer, &.{ "1 year, 2 months and 3 days ago", "-1y 2mo 3w 4d 5h 6m 7s 8ms 9us 10ns", "1.5 hours", "4\u{b5}s" });
    const value = Span.fromWords(text, .{}) catch return;
    // What is read is a span, and says so in words that mean the same.
    var out: [Span.Words.max_text_len]u8 = undefined;
    var w: std.Io.Writer = .fixed(&out);
    try value.words(.{}).format(&w);
    try testing.expect((try Span.fromWords(w.buffered(), .{})).eql(value));
}

test "fuzz: words mutated are refused, or read as what they write" {
    try shakedown.check(testing.allocator, {}, anyText, .{ .cases = 5000, .seed = 0x3345 });
}
