//! The names a pattern writes and reads for months, weekdays and the halves of the day: a language's
//! own, given by the caller, with English built in. The texts are borrowed, and written as they are.
//! They are read in any case of the ASCII letters and otherwise byte for byte.
//!
//! What a language needs that is not here yet comes as a field with a default, so tables filled today
//! stay whole.
const Names = @This();

/// January first, as they stand in a date (`%B`): the genitive in a language that has one.
months: [12][]const u8,
/// `%b`.
months_short: [12][]const u8,
/// As they stand alone, in a calendar's heading (`%OB`); null where that is no different.
months_alone: ?[12][]const u8 = null,
/// `%Ob`.
months_alone_short: ?[12][]const u8 = null,
/// Monday first, as ISO 8601 counts them (`%A`).
weekdays: [7][]const u8,
/// `%a`.
weekdays_short: [7][]const u8,
/// Before noon and after it (`%p`).
day_periods: [2][]const u8,
/// The same in small letters (`%P`).
day_periods_lower: [2][]const u8,

/// English's, the default wherever names are taken.
pub const english: Names = .{
    .months = .{ "January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December" },
    .months_short = .{ "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec" },
    .weekdays = .{ "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday" },
    .weekdays_short = .{ "Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun" },
    .day_periods = .{ "AM", "PM" },
    .day_periods_lower = .{ "am", "pm" },
};
