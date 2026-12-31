# Changelog

All notable changes to this project are documented here. The format follows
[Keep a Changelog 1.1.0](https://keepachangelog.com/en/1.1.0/), and versions
follow [Semantic Versioning](https://semver.org/).

## [Unreleased]

## [0.3.1] - 2026-12-31

### Added

- `Database` and `System` on Android: the zones are read out of its one file of them, `tzdata`, listed by `Database.names`
  and loaded again by `refresh` as any others are. `Database.local` is the zone its settings name, in a program that links
  libc.
- `pattern.Names.digits`, for a language that writes dates with digits of its own: `%d` and every other number of a date and a time
  are written with them, and read in them or in `0` to `9`. `weekdays_alone` and `weekdays_alone_short`, written and read by
  `%OA` and `%Oa`, as `%OB` and `%Ob` are a month's.
- `cldr_version`: the release of CLDR that Windows's names of zones are read by.

### Changed

- Developed on preflight 0.28.0.

## [0.3.0] - 2026-12-29

### Added

- `Date.next`, `Date.previous`, `Date.nextOrSame` and `Date.previousOrSame`: the nearest date of a weekday, after or
  before a date.
- `Date.fromIsoWeek`: the date of an ISO 8601 week date, `isoWeek` turned round. A week 53 the year has not is
  `OutOfRange`.
- `YearMonth` and `MonthDay`, Temporal's `PlainYearMonth` and `PlainMonthDay`: a card's expiry and a birthday, with
  their text (`2026-11`, `11-13`). `YearMonth` has a month's `first` and `last` date and its `nthWeekday`, from either
  end; `MonthDay.inYear` says what February 29 is in a common year.
- `Span.fromWords` and `Span.words`: a span as people write one (`2h 30m`, `1 year, 2 months`, `3 days ago`), short or
  long, every unit kept as it was written. `1M` and `1,000 hours` have two meanings and are refused.
- `Date.every`, `DateTime.every` and `Zoned.every`: a series of dates by a span, each member reckoned from the start, so
  the 31st by months stays the month's end. The caller says what becomes of a day a month lacks and of a wall
  clock a zone skips or repeats; `skipTo` goes on from the first member at or past a value.
- `Database.names`: the zones a database's sources have, for a person to choose from, and `Database.ZoneNames.find`, which
  gives a name typed in any case the spelling `Database.zone` takes. `Embedded.names` lists the embedded data's alone.
- `Pattern`: dates and times written and read by a pattern in `strftime`'s letters, for `Date`, `Time`, `DateTime`, `Timestamp`,
  `Zoned`, `YearMonth` and `MonthDay`. `Pattern(T, use).literal` checks one at compile time and `init` one known at run time, by the
  same check. Month and weekday names are `pattern.Names`, English unless the caller gives others.
- `calendar.daysFromIsoWeek`, `calendar.weekOfYear` and `calendar.daysFromWeekOfYear`: the kernels beneath ISO weeks and
  C's weeks of the year (`%U`, `%W`).
- `text.http` and `text.mail`: HTTP's dates, one form written and RFC 9110's three read, and mail's, RFC 5322's form written and
  its obsolete ones read. Two-digit years and zone letters mean what each RFC says; a mail date whose zone is not known has no
  offset.

### Changed

- Requires Zig 0.17.1 (`minimum_zig_version`).
- Every name a module exports has a doc comment.
- `Database.ZoneError.TooLarge` is also what `Database.names` gives past `max_names`; from `Database.zone` it means what it did.
- Pins aegis 0.7.0.

## [0.2.0] - 2026-12-25

### Breaking

- `text.parseTimestamp` and `text.parseZoned` take `[]const u8`: pass the text itself where `.init(text)`
  was passed.
- `text.ParseZoned` is `text.ParseZonedOptions`, with `text.ParseZoned.disambiguation` and `text.ParseZoned.offset` as
  they were, and the two fields of `text.ParseZoned.options` its own: write `.{ .diagnostics = &d }` for
  `.{ .options = .{ .diagnostic = &d } }`.
- `text.Options.diagnostic` is `diagnostics: ?*Diagnostics`: `text.Diagnostic` is `text.Diagnostics`, with
  `text.Diagnostic.offset` and `text.Diagnostic.expected` as they were.
- `TimeZone.posix` and `TimeZone.fromTzif` take `[]const u8`: pass the bytes themselves.
- `Database.zone` and `Database.local` take `[]const u8`: `db.zone(io, "Europe/Lisbon")`,
  `db.local(io, environ_map.get("TZ"))`.
- `lint_rules` holds more: `AL001` names the rest of std's epoch arithmetic (under Added), so a lint that reads it can
  find what it passed before.

### Added

- `System`: a `Database` over this machine's zone files, with the directories it reads. `System.open(gpa, io, options)`
  finds and opens them, `system.database` answers, and `system.close(io)` closes them; a `Zone` handle outlives it. No
  directory found is no error: the database then has `embedded` alone. A `zoneinfo_path` that is missing is `NotFound`,
  and a directory that is there and cannot be opened is `ReadFailed`.
- `AL001` names the rest of std's epoch arithmetic too: `std.time.epoch.YearAndDay`, `MonthAndDay` and `getDaysInYear`
  (`Date`), `DaySeconds` (`Time`) and `Month` (`Month`).

### Changed

- Pins aegis 0.6.0.

### Removed

- Breaking: `text.parseDate`, `text.parseTime`, `text.parseDateTime` and `text.parseSpan`: write `Date.fromText`,
  `Time.fromText`, `DateTime.fromText` and `Span.fromText`, which take the text as `[]const u8`.

### Fixed

- `Time.fromText` writes the diagnostics only where it refuses the text.
- A POSIX rule answers at every second an `i64` counts: a span measured from a zoned value past the calendar is
  `OutOfRange` in a zone with daylight saving as in one without, and a zone file whose last transition is past
  almanac's range resolves and lists its transitions.
- `TimeZone.previousTransition` gives only instants at which the offset changed: none for daylight saving all year whose
  every start is at the instant of the next year's end (`EST5EDT,J365/24,0/1`).
- `Zoned.eql`, and `until` and `since` in date units, take two nameless zones as one only where every local time type of
  theirs is the same too.
- `Database.zone` takes a zone's exact spelling on a file system that ignores case too: `europe/LISBON` is
  `ZoneNotFound`, as from the embedded data, and a zone has one entry in the cache.
- `Database.refresh` follows a name's links again: a zone whose link reaches another file is replaced, and one whose
  link is gone, or leaves the directory, is dropped.
- `TimeZone.nextTransition` and `previousTransition` find a POSIX rule's change however far it is: one whose start and
  end meet in most years, as `J60/0,59/1` does but in a leap year, may go up to 40 years between changes, and had
  none told past the fourth year on or the fifth back.
- `Diagnostics.offset` is a byte of the whole text where the offset in a zone annotation is refused (`[+5x]`).
- `Zoned.round` to the day gives a day boundary around the value where the zone, past midnight, goes back to the date
  before (St. John's until 2010): the start of the value's own date, or the midnight after it, where it gave the next
  date's start for the first and 23:00 for the second.
- `Database.zone` asks the embedded data, and gives the built-in UTC, for a name whose link leaves the `zoneinfo`
  directory (a tree of absolute links into a store): such a link was `ZoneNotFound` whatever the other sources had.
- `TimeZone.utc`, and the built-in UTC a `Database` gives, has the name `UTC`: a value read from `[UTC]` is written
  `[UTC]` with no zone files too, where it became `[+00:00]`, and is in one zone with UTC from any other source.
- `Database.zone` checks a zone of the embedded data as it does a file: a damaged entry of an `Embedded` the caller made
  is `Corrupt`, or `LeapSeconds`, where it was undefined behaviour in `ReleaseFast`; and an `Embedded` too short to hold
  its header, or the version it gives the length of, has no version and counts no zones.

## [0.1.1] - 2026-12-20

### Changed

- Development on preflight 0.23.1, the workflow generated for it; `site` in ci/preflight.json says what the package
  is in a release's `site.json`.
- Development on preflight 0.21.1, the workflow generated for it. The consumer check no longer lists its packages by
  hand (`.packages`, gone in preflight 0.21): its build reads what a fetch of the package brings from its manifest.
- Pins aegis 0.5.1.
- The development build pins shakedown 0.8.0, its release, where it pinned commit a81b600 under a tag name shakedown never made (v0.7.0).

## [0.1.0] - 2026-11-27

### Added

- `Date`, `Time`, `DateTime` and `Span` declare `text_form`, `.{ .max_len = max_text_len }`: the declaration a format reads and writes a value as text by (strand's text form), through their existing `parse` and `format`. A plain literal: almanac imports nothing for it. None names a JSON Schema format, as none would hold for every value: Schema's `date` covers only the years 0000 to 9999, its `time` and `date-time` carry an offset, and its `duration` takes no sign or fraction. Tests: the declarations and signatures, and each one's documented examples.
- `Time.sinceMidnight`, `Time.fromSinceMidnight` and `Time.wrapped`; `Offset.nanoseconds` and `Offset.eql`;
  `instant.inside` and `instant.checked`.
- The calendar: the proleptic Gregorian calendar's date to day count conversions by Neri and Schneider's Euclidean
  affine functions, ISO weekdays and week dates, days of the year, leap years and month lengths, over the years -9999
  to 9999; `Date`, `Time` and `DateTime`, each field a ranged integer and a date's day checked against its month;
  `Offset`, the units, the rounding modes and the policies (`Overflow`, `Disambiguation`, `OffsetConflict`).
- Civil arithmetic with Temporal's semantics: `Span` (Temporal's `Duration`: one sign, years, months and weeks below
  2^32, days and time together below 2^53 seconds), its `add`, `subtract`, `compare` and `round` (every rounding
  mode, increments, balancing, calendar units measured from a date); `Date` and `DateTime` `add` and `subtract`
  (month ends constrained or refused) and `until` and `since` with a largest and smallest unit, an increment and a
  rounding mode.
- Instants: `Timestamp` (aegis's `Instant(.real, .nanosecond, i96)`) and operations on any aegis instant of the
  real clock at its own unit and representation: `now`, `inRange`, `timestamp`, `convert`, civil time at an offset
  and back (`toDateTime`, `fromDateTime`), `round`, `until`, `since`, `add` and `subtract` with Temporal's
  `Instant` semantics; an instant of another clock is a compile error.
- Time zones: `TimeZone`, one compiled form for TZif files (RFC 8536, versions 1 to 4, read as untrusted bytes),
  POSIX TZ strings (with RFC 8536's extensions), fixed offsets and UTC; `offsetAt`, `infoAt` (offset, daylight
  saving, abbreviation), a caller's `Cursor`, and `nextTransition` and `previousTransition`.
- Resolution and zoned values: `TimeZone.candidates`, `resolve` (every `Disambiguation`, a written offset under
  every `OffsetConflict`, the start of a day), and `Zoned` (Temporal's `ZonedDateTime`: `add`, `subtract`, `until`,
  `since`, `round`, `startOfDay`, `hoursInDay`); a zoned value as a span's `relativeTo`.
- The zone database: `Database` with counted `Zone` handles (`aegis.Shared`), a cache under `aegis.RwGuarded`,
  zones read beneath the caller's zoneinfo directory (links followed only while they stay beneath it), the local
  zone from the caller's `$TZ` or the `localtime` link, and `refresh`, which frees nothing in use.
- The embedded database: the IANA time zone database (release 2026f, vendored in `tzdata/`) compiled by almanac's
  own zic compiler (`tools/zic.zig`) into `src/zone/tzdb.bin`, linked by `-Dtzdb=embedded` or `both` (the
  default) and read by `Database` where the system has no such zone; regeneration is checked byte for byte.
- Windows: its time zone names mapped to IANA names by CLDR's windowsZones (release 49, vendored), and
  `Database.local` reading Windows' dynamic time zone where no `$TZ` is given.
- Text: RFC 3339 and RFC 9557 read as Temporal reads them (`text.parseTimestamp`, `parseDate`, `parseTime`,
  `parseDateTime`, `parseSpan`, `parseZoned`), each type's `parse`, `format` and `max_text_len`,
  `text.writeTimestamp`, and `text.strict`'s exact RFC 3339 checks (`isDateTime`, `isDate`, `isTime`,
  `isDuration`).
- test262's Temporal cases, transcribed as text by `tools/test262.zig`: the `from` strings and the arithmetic
  of every type, 10660 cases from 1259 of the 1402 applicable files; 10317 pass, 341 are refused by design
  (listed by file), 2 use calendar eras.
- `Time.add`, `subtract`, `until`, `since` and `round`; `DateTime.round`; `Span.total`.
- `lint_rules` for glint; the benchmark rows (`bench/main.zig`, compiled in CI); a usage example run with the
  tests and shown in the README.

### Changed

- Pins aegis f52eabe, still 0.2.4 (its addition: `id.raws`), the one aegis the family builds on; development on preflight's ci-standard f991816 and shakedown 327bc61. Nothing this package calls changed.
- Development on preflight's ci-standard 9c18016 and shakedown b99b768.
- almanac's own development holds it to the family's policy: `"policy": "family"` in ci/preflight.json, beside the hardened profile ci/workflow.json already declares; the hardened and hardened-tsan legs pass. `zig build check-consumer` builds ci/consumer.zig as a project that depends on almanac alone would, and runs among the gate's extra checks.
- The zone sources are chosen where a program makes its `Database`, and the build has no `-Dtzdb` option (nor
  `Tzdb`): `Database.Options.source` is gone, and `Database.Options.embedded` takes almanac's copy of the IANA
  database, `&almanac.tzdb`. The sources are what the options give: `zoneinfo` alone reads the system's files,
  `embedded` alone the embedded data, and both read the system's files first and the embedded data where the
  system has no such zone. The data (about 280 KiB) is compiled only into a program that names `almanac.tzdb`.
  Before: `.{ .source = .embedded }`, `.{ .zoneinfo = .of(dir), .source = .system }`, `.{ .zoneinfo = .of(dir) }`.
  After: `.{ .embedded = &almanac.tzdb }`, `.{ .zoneinfo = .of(dir) }`, `.{ .zoneinfo = .of(dir), .embedded =
  &almanac.tzdb }`. `Database.embeddedBytes(name)` and `Database.embeddedVersion()` are `almanac.tzdb.find(name)`
  and `almanac.tzdb.version()` (with `count()`, on `almanac.Embedded`).
- Time is carried as aegis units through the arithmetic: a length as `Duration(.nanosecond, i128)`, a place on the
  timeline as `Instant(.real, .nanosecond, i128)`, an offset converted from its ranged seconds, so seconds and
  nanoseconds cannot be mixed. `resolve.wallClock`, `resolve.checked`, `resolve.resolveWallClock`, `resolve.resolve`,
  `resolve.resolveWithOffset` and `resolve.startOfDay` take and return `resolve.Epoch`;
  `TimeZone.candidatesAt`, `TimeZone.offsetAtNanoseconds` (now returning an `Offset`) and `TimeZone.nextChange` take
  one, and `TimeZone.Candidates.instants` holds them.
- `Database.Options.zoneinfo` and `Database.Options.localtime` are `aegis.own.Unowned(Io.Dir)`: directories the
  caller opens and closes, given as `.of(dir)`.
- `text`'s written offset holds its length as a nanosecond `Duration`.
- Text reading follows test262: U+2212 is no minus sign; offsets are read to the nanosecond; only the first
  calendar annotation names the calendar, and a time or an instant reads past any; annotation values may be
  of any length; a time without `T` is read unless it is also a date.
- Arithmetic follows test262: NudgeToCalendarUnit's window moves on where a constrained month's end leaves the
  destination past it; two nameless zones of the same rules are the same zone.
- Pins aegis 0.5.0.

### Fixed

- On Windows, a link in the zoneinfo directory whose target climbs out of it is refused, as on POSIX: Windows gives a link's target with `\` for its separator (and an absolute one with a drive), which the check read as one name and followed.
