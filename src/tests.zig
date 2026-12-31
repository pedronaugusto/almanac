//! Every test of almanac, run by `bay dev test`.
test {
    _ = @import("almanac.zig");
    _ = @import("calendar.zig");
    _ = @import("calendar_test.zig");
    _ = @import("month_test.zig");
    _ = @import("round.zig");
    _ = @import("arithmetic.zig");
    _ = @import("span_test.zig");
    _ = @import("words_test.zig");
    _ = @import("series_test.zig");
    _ = @import("pattern_test.zig");
    _ = @import("mail_http_test.zig");
    _ = @import("instant_test.zig");
    _ = @import("zone_test.zig");
    _ = @import("zoned_test.zig");
    _ = @import("database_test.zig");
    _ = @import("android_test.zig");
    _ = @import("system_test.zig");
    _ = @import("tzdb_test.zig");
    _ = @import("text_test.zig");
    _ = @import("test262_test.zig");
}
