# almanac

almanac is civil time for Zig: instants, calendar dates and times, zoned times from the IANA time zone database (the
system's files or an embedded copy), text (RFC 3339 and RFC 9557, ISO 8601 durations, mail's and HTTP's dates, and any
other form by a pattern), and calendar arithmetic with Temporal's semantics: an explicit policy at every ambiguous
point, and no hidden global state.

## Status

Everything the design names is built: the calendar, civil arithmetic and spans, repeating dates, instants, time zones
(TZif files, POSIX TZ strings), the zone database over the system's files and an embedded copy of the IANA database,
Windows' zone mapping, zoned times, text (RFC 3339, RFC 9557, ISO 8601 durations, spans in words, RFC 5322's and RFC
9110's dates, the strict RFC 3339 checks), and patterns.
[The design](docs/design.md) says what is built.

## Install

Requires Zig 0.17.1. Fetch with `zig fetch --save "git+https://github.com/pedronaugusto/almanac#v0.3.0"`, then
obtain the `almanac` module through `b.dependency` and add it to your module's imports. It depends on
[aegis](https://github.com/pedronaugusto/aegis) alone.

## Usage

```zig
// Zones come from a database: the machine's zone files, and the embedded IANA data where it has
// no such zone (Windows has none).
var system = try almanac.System.open(init.gpa, io, .{ .embedded = &almanac.tzdb });
defer system.close(io);
var lisbon = try system.database.zone(io, "Europe/Lisbon");
defer lisbon.release();

// An instant read from RFC 3339 text, seen in Lisbon.
const t = try almanac.text.parseTimestamp("2026-03-29T00:30:00Z", .{});
const before = try almanac.Zoned.init(t, lisbon.get());

// The same instant in the local zone: `$TZ`, or the machine's where it is unset.
var local = try system.database.local(io, init.environ_map.get("TZ"));
defer local.release();
std.debug.assert((try almanac.toZoned(t, local.get())).timestamp.eql(before.timestamp));

// A day later by the calendar is 23 hours later: the clocks went forward.
const after = try before.add(try almanac.Span.fromSigned(.{ .days = 1 }), .constrain);
const hours = try before.until(after, .{ .largest = .hour });

var buffer: [128]u8 = undefined;
var w: std.Io.Writer = .fixed(&buffer);
try w.print("{f} -> {f}: {f}", .{ before, after, hours });
std.debug.assert(std.mem.eql(u8, w.buffered(), "2026-03-29T00:30:00+00:00[Europe/Lisbon] -> 2026-03-30T00:30:00+01:00[Europe/Lisbon]: PT23H"));

// Civil arithmetic: January 31 plus a month is February's last day, or refused.
const jan31 = try almanac.Date.init(2024, 1, 31);
const month = try almanac.Span.fromSigned(.{ .months = 1 });
std.debug.assert((try jan31.add(month, .constrain)).eql(try almanac.Date.init(2024, 2, 29)));
std.debug.assert(jan31.add(month, .reject) == error.OutOfRange);

// A date by a pattern, both ways: this one is checked at compile time, `init` checks one from settings.
const Day = almanac.Pattern(almanac.Date, .both);
const day = Day.literal("%A, %-d %B %Y");
const release = try day.read("Thursday, 12 November 2026", .{});
w = .fixed(&buffer);
try w.print("{f}", .{day.of(release, .{})});
std.debug.assert(std.mem.eql(u8, w.buffered(), "Thursday, 12 November 2026"));

// Every month's end from January 31, each reckoned from the start, and a month's second Tuesday.
var ends = try jan31.every(month, .constrain);
for ([_]u8{ 31, 29, 31, 30 }) |last| std.debug.assert((try ends.next()).?.day.widen(u8) == last);
const november = try almanac.YearMonth.init(2026, 11);
std.debug.assert((try november.nthWeekday(2, .tuesday)).eql(try almanac.Date.init(2026, 11, 10)));

// A span as people write one.
const wait = try almanac.Span.fromWords("1 hour and 30 minutes", .{});
w = .fixed(&buffer);
try w.print("{f}", .{wait.words(.{})});
std.debug.assert(std.mem.eql(u8, w.buffered(), "1h 30m"));

// Mail's and HTTP's own dates.
const sent = try almanac.text.mail.read("Fri, 21 Nov 1997 09:55:06 -0600", .{});
w = .fixed(&buffer);
try almanac.text.http.write(&w, sent.timestamp);
std.debug.assert(std.mem.eql(u8, w.buffered(), "Fri, 21 Nov 1997 15:55:06 GMT"));
```

The block is `examples/usage.zig`, built and run with the tests.

`System` finds and opens the machine's zone files, and closes them. Android's are one file, which the tests read on
every system; no test runs on Android itself, so its local zone, which its libc gives, is untested there. A program that
opens its directories itself (a sandbox, a test), or wants the embedded data alone, makes a `Database` with
`Database.init`. almanac reads no environment: `$TZ` is the caller's to pass. A date, a time, a date-time and a span read text by `parse`, or by
`fromText` with `text.Options`, whose `diagnostics` say where a text was refused and what was expected.

A pattern's letters are `strftime`'s; `src/pattern.zig` lists them. Month and weekday names are English unless the
caller hands in others (`pattern.Names`). `system.database.names` lists the zones there are, for a person to choose from.
almanac has no RRULE, no calendar but the Gregorian, and no other language's names.

## Conformance

almanac follows Temporal (TC39). test262's Temporal tests for the types almanac shares, read as text,
give 10660 cases from 1259 of the 1402 files that apply to a Zig API (the rest test JavaScript's object
protocol): 10317 pass, 341 are refused by design and listed by file, almost all values outside almanac's
years -9999 to 9999, and 2 use calendar eras, which almanac leaves out.

Three readings concern the hours a zone repeats (a fold) or skips, where test262 has no case yet.
Rounding a span whose largest unit is a time unit, measured from a zoned time inside a fold, starts from
that time's own instant. A difference to a date unit from the fold's second occurrence, and a span rounded
to a time unit with a date unit as its largest, follow the spec's DifferenceZonedDateTime and
NudgeToZonedTime, which resolve the wall clock they start from as `compatible` (the first occurrence): the
time to an end on a later date counts the repeated hour, the first day is 25 hours long, and the result can
hold 24 hours or more past its days.
Rounding that carries past a day shorter than 24 hours into weeks or months follows BubbleRelativeDuration,
which sets the time to zero.

Every zone of the embedded IANA database agrees with zic's compilation of the same release, in
offsets, abbreviations and DST flags.

## Stability

almanac is 0.x and tracks Zig 0.17.x. A breaking change comes only in a minor release (0.1 to 0.2), with a
CHANGELOG entry saying what changed and what to write instead; a patch release never breaks.

## License

MIT. The IANA time zone database, vendored in tzdata/ (release 2026f) and compiled into src/zone/tzdb.bin, and the
test data in testdata/zoneinfo drawn from it, are in the public domain. CLDR's windowsZones.xml, vendored in cldr/
(release 49) and compiled into src/zone/windows.zig, is under the Unicode License v3 (LICENSES/cldr-unicode-v3.txt). The format cases in testdata/json-schema are from
JSON-Schema-Test-Suite (release 23.2.0), under the MIT licence (LICENSES/JSON-Schema-Test-Suite-MIT.txt). The cases
in testdata/test262 are transcribed from test262 (2e58f87), under its BSD licence (LICENSES/test262-BSD.txt).
