//! Compile-error fixtures: a pattern is of a type that has one, is checked where it is written, and reads only
//! where it was made to and by the call its type is read by. build.zig names the message each is refused with.
const std = @import("std");
const almanac = @import("almanac");
const case = @import("rejection_options").case;
const Date = almanac.Date;
const Pattern = almanac.Pattern;
const Timestamp = almanac.Timestamp;
const Zoned = almanac.Zoned;

export fn rejected() void {
    var db: almanac.Database = .init(std.heap.page_allocator, .{});
    defer db.deinit();
    const io = std.Options.debug_io;
    switch (case) {
        0 => _ = Pattern(u32, .write),
        1 => _ = Pattern(Date, .write).literal("%c"),
        2 => _ = Pattern(Date, .write).literal("%F %H"),
        3 => _ = Pattern(Date, .both).literal("%Y"),
        4 => _ = Pattern(Timestamp, .both).literal("%F %T %Z"),
        5 => _ = Pattern(Date, .write).literal("%F").read("", .{}) catch return,
        6 => _ = Pattern(Zoned, .both).literal("%s %Q").read("", .{}) catch return,
        7 => _ = Pattern(Date, .both).literal("%F").readZoned(&db, io, "", .{}) catch return,
        else => @compileError("no such case"),
    }
}
