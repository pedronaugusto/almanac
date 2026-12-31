//! Android's zone files, which are one: `tzdata`, a header, an index of names, and each zone's TZif file
//! end to end after it (bionic's `libc/tzcode/bionic.cpp` reads it so). And the names Android gives a zone
//! that is an offset alone, which are Java's.
const std = @import("std");

/// The file's name in its directory.
pub const file_name = "tzdata";

/// Where the file's index and its zones are, from its start.
pub const Header = struct {
    pub const len = 24;

    /// The first entry; the last ends where `data` starts.
    index: u32,
    /// What each entry's `start` is counted from.
    data: u32,

    /// Null for a file that is not Android's: another may have the name.
    pub fn read(bytes: *const [len]u8) error{Corrupt}!?Header {
        // `tzdata2025b` and a zero.
        if (!std.mem.startsWith(u8, bytes, "tzdata") or bytes[11] != 0) return null;
        const h: Header = .{ .index = std.mem.readInt(u32, bytes[12..16], .big), .data = std.mem.readInt(u32, bytes[16..20], .big) };
        if (h.index < len or h.index > h.data or (h.data - h.index) % Entry.len != 0) return error.Corrupt;
        return h;
    }
};

/// A name and where its zone's TZif file is; a link has its target's.
pub const Entry = struct {
    pub const len = 52;

    /// Its first zero byte ends the name.
    bytes: [40]u8,
    start: u32,
    length: u32,

    pub fn read(bytes: *const [len]u8) Entry {
        return .{ .bytes = bytes[0..40].*, .start = std.mem.readInt(u32, bytes[40..44], .big), .length = std.mem.readInt(u32, bytes[44..48], .big) };
    }

    pub fn name(e: *const Entry) []const u8 {
        return std.mem.sliceTo(&e.bytes, 0);
    }
};

/// The seconds east of UTC that Java's custom id is, `GMT+3`, `GMT+0330` or `GMT-03:30`; null for any other
/// name. East is `+`, as people write it, and not as a POSIX string does.
pub fn customOffset(id: []const u8) ?i32 {
    if (id.len < 5 or !std.mem.startsWith(u8, id, "GMT") or (id[3] != '+' and id[3] != '-')) return null;
    const digits = id[4..];
    const colon = std.mem.findScalar(u8, digits, ':');
    // The last two of three digits or four are the minutes.
    const split = colon orelse if (digits.len > 2) digits.len - 2 else digits.len;
    const hours = number(digits[0..split]) orelse return null;
    const after = if (colon == null) digits[split..] else digits[split + 1 ..];
    const minutes = if (after.len == 0 and colon == null) 0 else if (after.len == 2) number(after) orelse return null else return null;
    if (hours > 23 or minutes > 59) return null;
    const seconds = @as(i32, hours) * 3600 + @as(i32, minutes) * 60;
    return if (id[3] == '-') -seconds else seconds;
}

/// The number one or two digits write.
fn number(digits: []const u8) ?u8 {
    if (digits.len == 0 or digits.len > 2) return null;
    var n: u8 = 0;
    for (digits) |c| {
        if (!std.ascii.isDigit(c)) return null;
        n = n * 10 + (c - '0');
    }
    return n;
}
