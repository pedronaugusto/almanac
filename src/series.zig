//! A repeating date: a start, and the start plus every multiple of a span. The nth member is reckoned from
//! the start each time, never from the member before, so a month's end stays one: from January 31 by
//! months come February 28 and then March 31. A series allocates nothing and ends at the calendar's edge.
const std = @import("std");
const arithmetic = @import("arithmetic.zig");
const units = @import("units.zig");

/// The series of a type `T` (`Date.Series`, `DateTime.Series`, `Zoned.Series`), made by its `every`.
///
/// `Policy` is what the caller chose where a member has no plain place, and `Refusal` the errors that choice
/// may bring. `T.reach(start, span, policy)` gives a member, or null past the calendar's edge; `settled` is
/// a policy with its refusals taken out, under which every member before the edge has a place.
pub fn Series(comptime T: type, comptime Policy: type, comptime Refusal: type, comptime settled: fn (Policy) Policy) type {
    return struct {
        const Self = @This();

        start: T,
        /// The span, as the arithmetic's record; never of no length.
        step: arithmetic.Internal,
        policy: Policy,
        /// Which member `next` gives: 0 is the start.
        index: i128 = 0,

        /// The next member, the start first; null once the series has left the calendar. An error is that
        /// member's alone, where the policy is to refuse one with no plain place: the call after it goes on
        /// with the member that follows.
        pub fn next(s: *Self) Refusal!?T {
            const found = s.member(s.index, s.policy) catch |err| {
                s.index += 1;
                return err;
            };
            if (found != null) s.index += 1;
            return found;
        }

        /// Goes on with the first member at or past `to`, in the series' direction; a series already there
        /// stays where it is. The members between are not walked: the search halves its way to it.
        pub fn skipTo(s: *Self, to: T) void {
            if (s.past(s.index, to)) return;
            // `low` lies before `to`; the width doubles until `low + width` is at or past it. A member is at
            // least a nanosecond from the one before, so that is reached within the calendar's 2^70.
            var low = s.index;
            var width: i128 = 1;
            while (!s.past(low + width, to)) {
                low += width;
                width *= 2;
            }
            var high = low + width;
            while (high - low > 1) {
                const middle = low + @divFloor(high - low, 2);
                if (s.past(middle, to)) high = middle else low = middle;
            }
            s.index = high;
        }

        fn member(s: *const Self, n: i128, policy: Policy) Refusal!?T {
            const span = arithmetic.times(s.step, n) catch return null;
            return T.reach(s.start, span, policy);
        }

        /// Whether member `n` is at or past `to`, or past the calendar's edge.
        fn past(s: *const Self, n: i128, to: T) bool {
            // The settled policy refuses no member.
            const found = (s.member(n, settled(s.policy)) catch return true) orelse return true;
            const order = T.order(found, to);
            return if (s.step.sign() < 0) order != .gt else order != .lt;
        }
    };
}

/// `Overflow` with its refusal taken out.
pub fn constrained(_: units.Overflow) units.Overflow {
    return .constrain;
}
