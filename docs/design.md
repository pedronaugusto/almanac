# Architecture

almanac owns civil time: calendar dates and times, instants, zones and their rules, text forms and
calendar arithmetic. Its runtime closure is almanac → aegis → std.

This describes the implementation in this repository. Change it with the code when an owner, an
invariant or a decision changes.

## Scope

In: instants, civil dates and times, offsets, zones (UTC, fixed offsets, TZif files, POSIX TZ strings,
an embedded copy of the IANA database), zoned times, spans with Temporal's semantics, year-months and
month-days, series of dates, RFC 3339, RFC 9557 and ISO 8601 text both ways, patterns in `strftime`'s
directives both ways, mail's and HTTP's dates, spans in words, and RFC 3339's strict grammar checks (JSON
Schema's formats live with the grammar's owner).

Out, by decision:

- Non-ISO calendars, and the names and usual patterns of other languages: CLDR's domain, a data
  dependency the size of a dictionary. English is built in, and a pattern takes any other language's names
  from its caller (§ Patterns).
- Leap seconds: almanac counts POSIX time, as Temporal, jiff, Go and java.time do.
- ASN.1 times and git's date grammar: each is its protocol's grammar and stays with it. The dates of mail
  and HTTP are here: one form serves many protocols, and reading them right is calendar work.
- Recurrence rules (iCalendar's RRULE): a language of its own. A series here is a start and a span.
- Monotonic time and timers: `std.Io`'s clocks and aegis's instants.

Everything but the zone database (`Database`, `System`, and `text.parseZoned` and a `Zoned` pattern's `readZoned`, which
ask one for their zone) is
bounded work with no allocation and no `Io`, but for two functions: `TimeZone.fromTzif` copies a file's tables into the
allocator it is given, which `free` returns them to, and `now` reads the real clock through the caller's `Io`. There is
no global database and no lazy global: a program that wants one zone for its life loads it once and keeps the handle.
Nothing recurses; the zic compiler in `tools/` is not shipped.

## Layers

[ci/layers.zig](../ci/layers.zig) checks the production import graph, lowest first: the vocabulary
(`units.zig`: ranged fields, `Offset`, units, rounding modes, policies and errors), the kernels
(`calendar.zig`, the calendar's conversions; `round.zig`, rounding), the arithmetic (`arithmetic.zig`,
Temporal's abstract operations over plain records), the span (`Span.zig`) and the series (`series.zig`), the civil values (`Date.zig`,
`Time.zig`, `DateTime.zig`, `YearMonth.zig`, `MonthDay.zig`), instants (`instant.zig`), the zone's sources (`zone/posix.zig`, `zone/tzif.zig`, which sit beneath the
arithmetic beside the kernels), the zone (`TimeZone.zig`), resolution (`resolve.zig`), zoned values (`Zoned.zig`), a pattern's walk, writer and reader (`pattern/`), mail's and HTTP's dates (`text/mail.zig`, `text/http.zig`), the zone database (`Database.zig`), the machine's database (`System.zig`), text (`text.zig`; beneath it, with the kernels, `text/Cursor.zig`, a place in a text, `text/iso.zig`,
the reader, `text/write.zig`, the writers, `text/words.zig`, `text/Names.zig` and `text/strict.zig`), patterns (`pattern.zig`), and the root.
Arithmetic in a zone reaches the zone through `arithmetic.Zone`, two functions (the wall clock at an
instant, and a wall clock's instant under `compatible`), since the zone sits above the arithmetic. The span sits beneath the types it is added to, so what gives its
calendar units a length (`Span.RelativeTo`) holds their records and is made by them (`Date.relativeTo`).

## The calendar

The proleptic Gregorian (ISO 8601) calendar over the years -9999 to 9999. A date converts to its day
count (days since 1970-01-01) and back by Neri and Schneider's Euclidean affine functions ("Euclidean
affine functions and their application to calendar algorithms", 2021): the calendar is shifted by 82
400-year cycles so every year read is positive and starts in March, so the leap day comes last, and each
step is a multiply and a shift. The weekday is ISO's (Monday 1); the ISO week date takes the year of the
week's Thursday. Every kernel is total over the range and evaluable at `comptime`.

## Civil values

`Date`, `Time` and `DateTime` hold aegis `Ranged` fields, so no value outside its calendar exists, and a
date's day is checked against its month when it is made. There is no leap second: almanac counts POSIX
time, as Temporal, jiff, Go and java.time do.

## Arithmetic

almanac's arithmetic is Temporal's, transcribed from its abstract operations in `arithmetic.zig`:

- **Spans.** `Span` is Temporal's `Duration`, its fields Temporal's (years to nanoseconds, milliseconds and
  microseconds among them), one sign and unsigned magnitudes, each field bounded as IsValidDuration bounds it and the
  days and time together below 2^53 seconds. Internally a span is Temporal's internal duration record: a signed date
  part and a time part in nanoseconds (`i128`).
- **Adding.** Years and months first, the day regulated (`Overflow`: constrained to the month's end, or refused),
  then weeks and days (CalendarDateAdd); a date takes the span's time as whole days toward zero, a date and time adds
  the time to its time of day first and carries the whole days into the date part. Intermediate years are read wide
  (`calendar.daysFromCivilWide`) and only the result is checked against the range.
- **Differences.** CalendarDateUntil counts each unit while the date reached, its day unregulated, does not pass the
  end; that test is monotone in the count, so the count is the distance in the unit, less one where the day
  overshoots. A unit test runs the specification's loops as written against the closed form. A date and time borrows
  a day where the time runs against the dates (DifferenceISODateTime). `since` is the same difference, rounded with
  the mode negated, then negated, so it is not the reverse `until`.
- **Rounding.** RoundRelativeDuration: a calendar unit by the destination's exact progress between the truncated
  count and one increment more, as dates (NudgeToCalendarUnit); days and time as one count of nanoseconds
  (NudgeToDayOrTime); then a carry bubbles up through the units to the largest. Every comparison is exact integer
  arithmetic: progress is a fraction of two `i128`s, never a float. A span rounded without a date may hold no calendar
  units, and a day is 24 hours.
- **In a zone** (AddZonedDateTime, DifferenceZonedDateTime, NudgeToZonedTime): days are calendar units,
  added to the wall clock and resolved `compatible`, so a day across a change of offset is 23 or 25 hours;
  a difference finds whole days by stepping back from the end's date until the time left runs the same way
  as the whole; rounding to the day uses the day's own length. Where NudgeToCalendarUnit's start is the
  origin itself, the origin's instant is used rather than its wall clock resolved again, which in a fold
  could be the other of its two instants. NudgeToZonedTime has no such step in the specification, and none
  here: it measures the day from the wall clock resolved `compatible`, as DifferenceZonedDateTime measured the
  time to an end on a later date, so from a fold's second occurrence both count the repeated hour. Taking the
  origin's instant in one of the two alone would set a 24-hour day against a time an hour longer. The time to
  an end on the origin's own date is measured from the origin's instant, and that day is 25 hours long too.
- **Totals** (`Span.total`) are TotalRelativeDuration's exact ratio, converted to the nearest f64 once.
  NudgeToCalendarUnit moves its window on by an increment where a constrained month's end leaves the
  destination past the window's end (a year from February 29). `Time` has Temporal's `PlainTime`
  arithmetic (wrapping at midnight) and rounding; `DateTime` rounds with its carry into the date.

## Weekdays, months and series

`Date.next` and `Date.previous` give the nearest date of a weekday past the date itself, `nextOrSame` and
`previousOrSame` the date itself where it is one. `Date.fromIsoWeek` is `isoWeek` and `weekday` turned round; week 53
is refused in a week-year without one.

`YearMonth` (Temporal's `PlainYearMonth`: a card's expiry, a month's bill) is where everything about one month is:
its first and last date, its nth weekday (counted from the end where negative; a fifth that is not there is
refused, never the next month's), a date in it. A date reaches them by `YearMonth.of(date)`, so there is no second
set on `Date`. Its arithmetic is in years and months alone; a smaller unit is refused rather than rounded away.
`MonthDay` (`PlainMonthDay`: a birthday) has no arithmetic; `inYear` makes it a date, and February 29 in a common year
is constrained or refused as the caller says. Their text is Temporal's: `2026-11`, `11-13` (`--11-13` is read too).

A series (`every` on `Date`, `DateTime` and `Zoned`) is a start and a span: its nth member is the start plus n
times the span, never the member before plus the span, which would stay on the 28th once February had been
passed. It allocates nothing and ends at the calendar's edge. What has no plain answer is the caller's choice, in the words
used elsewhere: `Overflow` for a day the month lacks, `Disambiguation` for a wall clock the zone skips or repeats. Under
`.reject` such a member is an error from `next`, and the series goes on past it, so a caller that wants to pass over
it does. Days and larger units of a zoned series are the wall clock's, hours and smaller the timeline's, as in
`Zoned.add`. `skipTo` finds the first member at or past a value by bisection, members being in order, so the next
one after now costs the same from a start long ago. A span of no length is refused, and for a `Date` one with
hours or smaller.

## Instants

`Timestamp` is aegis's `Instant(.real, .nanosecond, i96)`, not a wrapper. Every operation in `instant.zig`
takes any aegis instant of the real clock, at its own unit and representation, read through its
`aegis_scalar` declaration (`.kind = .instant`, `.clock`, `.unit`, `.representation`): chronicle's `Time`
(milliseconds in an `i64`), a `u64` count of seconds and a `Timestamp` meet without a conversion layer.
Anything else is a compile error saying why: an instant of another clock (`.awake`, `.boot`) names no
civil time, and a duration or a plain integer is no instant. Instants are read as nanoseconds in an
`i128`, which holds every instant a 64-bit count of any aegis unit up to days can name; past that an
instant is simply out of range.

The range is the calendar's in UTC, -9999-01-01T00:00:00Z to 9999-12-31T23:59:59.999999999Z; civil time
at an offset that carries an instant past the calendar's edge is refused. The operations are Temporal's
`Instant`'s: rounding on the timeline (RoundNumberToIncrementAsIfPositive, so `.trunc` before 1970 goes
back), increments that divide a day; differences in time units only, the second the default largest;
adding a span of time units (days and calendar units have no fixed length on a timeline). `round` keeps
the instant's type, refusing a length that is neither a multiple nor a divisor of its unit; `add` returns
an exact `Timestamp`, and `convert` takes it to a coarser type under an explicit rounding mode.

## Zones

Every zone has one compiled form, `TimeZone`: an initial local time type, a sorted array of
transitions (seconds since 1970) with the type each starts, and an optional POSIX rule for times past
the table. A TZif file fills all of it; a POSIX string is a zone of a rule alone; a fixed offset and
UTC have neither transitions nor rule. A local time type holds its offset, its daylight saving flag
and its abbreviation inline (up to 16 bytes), so `Info.abbreviation` is borrowed from the zone and a
zone made by value (`utc`, `fixed`, `posix`) holds no pointer into itself.

A lookup is a binary search, then the rule. A zone is immutable and holds no hint of its own; a
caller's `Cursor` remembers the last transition found and is tried, with its neighbour, before the
search. Any cursor gives the same answers.

**POSIX strings** (`std offset [dst [offset] ,start[/time],end[/time]]`, with RFC 8536's rule times
from -167 to 167 hours) parse into a `Rule` of fixed size. Daylight saving time without a rule is
refused rather than given an implementation's default. A rule is evaluated in closed form: the
transitions of the years around an instant are computed and sorted, an end before a start at the same
instant, so daylight saving all year (an end and the next start at once) stays in force. The next and
previous changes are searched a few years at a time and reported only where every event at that instant
is known. A rule whose start and end meet in most years may go long without one: 40 years at the most, the
longest between two leap years that begin on one weekday, so the search ends past that. The calendar repeats every 400 years, weekdays too, so an instant is first taken to its place
in the 400 years from 1970, and a rule answers at every second an `i64` counts: a table's last
transition, and an instant a span reaches, may lie far outside the calendar.

**TZif files** (RFC 8536, versions 1 to 4) are untrusted bytes: each block's length is computed from
its counts and checked against what the file still holds before anything is allocated; transitions
must ascend strictly, every index, flag, offset (within ±25:59:59) and abbreviation is checked, and the
footer must be the file's last line. A file with a leap second table (a `right/` zone) is refused as
`LeapSeconds`: almanac counts POSIX time.

Transitions are Temporal's: `nextTransition` and `previousTransition` report instants where the
offset changes, so a change of abbreviation or daylight saving flag alone (Lisbon's WEST to CET in
1992) is none.

## Resolution and zoned values

A wall clock's candidates in a zone are found by trying each offset in force within two days either side
of it: the wall clock less that offset is a candidate where that offset is the one in force there. A gap
has none, a fold two. `Disambiguation` picks among them as Temporal does (in a gap, `compatible` and
`later` move the wall clock forward by the gap's length, `earlier` back); `OffsetConflict` weighs an
offset written beside the wall clock (`use`, `ignore`, `prefer`, `reject`, with RFC 3339's minute
precision as an option). `Zoned` holds an instant, a borrowed zone and the offset in force, and is
refused where its wall clock would leave the calendar. Its arithmetic, differences (the hour the default
largest unit), rounding and `startOfDay` are Temporal's `ZonedDateTime`'s. Temporal's rounding to the day
takes the value to lie before the next date's first midnight; where a zone reached that midnight and went
back over it, the day ends at the midnight that comes after the value, so rounding down gives the start of
the value's date and rounding up an instant after it. Differences in date units need the same zone (the
same zone value, the same IANA name, or two nameless zones whose rules are all the same, their offsets
among them).

## The zone database

`Database` finds and loads zones and caches one counted handle per name. Each zone is its own
`aegis.Shared` block, so handles stay valid after a `refresh` replaced their zone and after the
database itself is gone; the cache sits under an `aegis.RwGuarded` taken through the caller's `Io`, and
a loaded zone's lookup is a shared read. A miss is loaded with no lock held, then inserted, keeping
whichever load another caller finished first.

Names are untrusted. A name is components of letters, digits, `_`, `-` and `+` joined by `/`, none
empty, `.` or `..`; anything else names no zone, so no path outside the zoneinfo directory is formed
from one. The system's files are read beneath the caller's `zoneinfo` directory handle: every prefix
of the path is checked for a link, and a link is followed only while it stays beneath, at most eight
links deep: a name whose link is absolute, climbs out or goes round in a circle is one the directory does
not have, and the next source is asked. A name is its exact spelling:
where the file system finds a component with a letter's case changed, the directory's listing says
whether the component is spelled so, and a zone has one name, one cache entry and one answer on every
file system, as in the embedded data. A file over `max_zone_bytes`
is `TooLarge` before it is read; a damaged one is `Corrupt`, never a silent fallback to the embedded
data, which is consulted only where the system has no such zone. Embedded data is read by the same checks: a caller
may give its own, and a damaged entry in it is `Corrupt` too.

`local` takes the caller's `$TZ` (almanac reads no environment) as POSIX reads it: empty is UTC,
`:name` or a zone name is that zone, anything else a POSIX TZ string. Unset, it is the zone the
`localtime` link names (its target past `zoneinfo/`), or the file it reaches where that names none,
or UTC where there is no `localtime`. On Android it is the zone its settings name (`persist.sys.timezone`), which libc alone
gives: in a program without it, unset is `ReadFailed`, not UTC. `refresh` follows each cached system name's links again, compares
the file it reaches, by its path, inode, size and modification time, with what was loaded, and loads the
changed ones again as new zones; a name that reaches no file is dropped.

Android has one file for all its zones, `tzdata`: a header, an index of names and places, and the TZif files end to end
(`zone/android.zig`). A name the directory has no file of is looked for in it, so nothing says which kind a directory
is. The index is read a piece at a time and held nowhere, `max_zone_bytes` bounds the zone taken from it, and each zone has the stamp
of the whole file, so a new release loads each again. A file cut short or with a place outside it is
`Corrupt`; one that does not start as Android's is another's, and is passed over.

`Database` borrows its directories: it opens none. `System` is a `Database` over the machine's own, with what it
opened: `open` takes the path given or the first there is of `/usr/share/zoneinfo`, `/usr/share/lib/zoneinfo`,
`/etc/zoneinfo` and Android's two (`/apex/com.android.tzdata/etc/tz`, `/system/usr/share/zoneinfo`), opens `/etc` for the `localtime` link, and `close` closes both. A machine with no zone files is no
error, and its database has the embedded data alone; a given path that names no directory is `NotFound`; a directory
that is there and cannot be opened is `ReadFailed`, by the rule a damaged file follows: never a silent second answer.
The directories are lent to the database as handles, so a `System` may be moved until its first use. On Windows it
opens a directory only where one is given.

## The embedded database

almanac carries its own compiler of the zic language (`tools/zic.zig`, a development tool, not
shipped): it reads an IANA release's source files (vendored in `tzdata/` with their version, public
domain), computes each zone's transitions as zic's `outzone` does (rules run year by year with each
time's suffix, a zone line's start and until, zic's merge of a transition that falls at or before the
one before it in local time), writes each zone as a TZif file with its POSIX TZ string for the years
past 2037 (zic's `stringzone`, including RFC 8536's rule times past 24 hours and negative daylight
saving), and packs them with every name and link into `src/zone/tzdb.bin` (about 280 KiB). One
choice differs from a literal reading of zic: a rule-driven zone line starts from its own rules' save
(standard time where none has fired yet), not the previous line's, which is what zic's own output for
Shanghai's 1949 line shows.

`bay dev tzdb` regenerates the file; a unit test regenerates it in memory and fails unless it is the
same byte for byte. A program carries it only where it names `almanac.tzdb`, as a `Database`'s
`embedded` source (`.{ .embedded = &almanac.tzdb }`): nothing in almanac names it, so a program
that reads only the system's files compiles none of it. `Database` reads it where the system has no
such zone, or where it is the only source given.

`Database.names` lists the zones the sources have, sorted, each once: the embedded data's names and, beneath
`zoneinfo`, every file that begins as a TZif file does, links followed by the rule a lookup follows. The trees `posix`
and `right` and the files `posixrules` and `localtime` hold the same zones again and are passed over. It reads the
directory on each call, up to the caller's count of names. A name stays its exact spelling; `ZoneNames.find` gives the
listed spelling of a name in any case, so a user's `europe/lisbon` becomes the one name the cache knows.
`Embedded.names` walks the embedded names with no allocation.

## Windows

Windows has no zoneinfo: a program there names its zones' source as the embedded data
(`.{ .embedded = &almanac.tzdb }`). Its time zone names are mapped to IANA
names by CLDR's `windowsZones.xml` (vendored in `cldr/` with its release, Unicode License v3 in
`LICENSES/cldr-unicode-v3.txt`), each name's default (territory 001), generated into
`src/zone/windows.zig` by `tools/windows.zig` with the rest of `bay dev tzdb` and checked by
regeneration. `Database.local` with no `$TZ` asks Windows for its dynamic time zone
(`GetDynamicTimeZoneInformation`), maps its key name, and reads that zone; where the user turned
daylight saving adjustment off, it is the standard offset all year.

## Text

`text/iso.zig` reads ISO 8601 and RFC 9557 as Temporal does and returns plain checked fields, so it sits
with the kernels and each type builds itself from them: `Date`, `Time`, `DateTime` and `Span` publish
`parse`, `format` and `max_text_len` (the text-form contract strand reads) and `fromText`, which is
`parse` with `text.Options`; `text.zig` adds what needs more than one type: `parseTimestamp` (an instant written with its offset), `parseZoned` (the zone
annotation from a `Database`, a written offset weighed by `OffsetConflict`, matched to the minute where it
was written to the minute, `Z` as the exact instant, a date alone as the day's start), and
`writeTimestamp`. The reading: dates extended or basic with six-digit signed years (`-000000` refused),
`T`, `t` or a space, times to nine fractional digits with `.` or `,`, a leap second read as :59, offsets
`Z` or `±HH[:MM[:SS[.f]]]` to the nanosecond (an instant takes it whole; a zoned value matches whole
seconds), annotations with the time zone first and once, the first `u-ca` naming `iso8601` for a value
with a calendar (a time or an instant reads past any), later ones passed over unless one is critical,
other keys passed over or refused by option and refused when critical; a time without `T` refused where
it reads as a year and month or a month and day too. U+2212 is not a minus sign, as Temporal no longer
reads it. Durations: a sign,
`P`, `Y M W D`, `T`, `H M S`, a fraction only on the last unit, carried into the units below. Every refusal
is `Invalid` with `Diagnostics` (where, and what was expected). Every parser takes the bytes as they are: the
reader holds them as aegis's `Untrusted` and checks each as it reads it.

`text/strict.zig` is RFC 3339's grammar alone: `isDateTime`, `isDate`, `isTime`, `isDuration`
(Appendix A), case-insensitive literals, the offset required, a leap second only at 23:59:60 UTC, any
fraction length, no sign or fraction in a duration. Every text it accepts is read by the lenient reader to
the same value, past two limits of the lenient reading: at most nine fractional digits, and Temporal's
bounds on a span.

Writing is Temporal's: four-digit years (six and a sign outside 0000 to 9999), the fraction's trailing
zeros left off, a zoned value's offset rounded to the minute and its zone's name or fixed offset in
brackets, durations with the seconds and smaller units as one fraction and `PT0S` for zero.

**Spans in words** (`text/words.zig`): `2h 30m`, `1 year, 2 months`, `3 days ago`. `Span.fromWords` reads them and
`Span.words` writes them, short or long; both keep every field, so a span comes back as it was. Each word names one
of the span's own units, so a month stays a calendar unit and an hour a length, and what may be done with each is the
span's to say, as for ISO 8601's text. Units go from large to small, each once; only the last may have a fraction, and
only a unit of fixed length on the clock (the hour and below), exact to the nanosecond. Refused because it has two
meanings: a lone `M`, and a comma as the decimal point (`1,000 hours`). `2:30` is a time of day here, and no span.
The words are English: another language's need its plural rules, so the whole phrase is for a package of language data.

**Mail and HTTP** (`text/mail.zig`, `text/http.zig`). `text.http` writes RFC 9110's IMF-fixdate and reads its three forms, names
and `GMT` in any case as RFC 9111 §4.2 asks of a cache. The two-digit year of the RFC 850 form is the last such year not
more than 50 years ahead of `now`, which the caller gives (RFC 9110 §5.6.7). `text.mail` writes RFC 5322's date-time
and reads it with section 4.3's obsolete forms: comments and folding anywhere, two- and three-digit years, zones by
name. The RFC's own words decide what is ambiguous: 00 to 49 are 2000 to 2049, other short years add 1900; a
military letter, or a name the RFC does not list, is `-0000`, a time in UTC whose zone is not known. So a mail date is read as an instant and
an offset that may be null, and null is written `-0000`. A weekday that is not the date's is refused, or
passed over by option.

## Patterns

`Pattern(T, use)` is a pattern for one type: the directives are `strftime`'s, with the flags `-`, `_` and `0`, and
jiff's additions for fractions (`%f`, `%.3f`), offsets (`%:z`) and zone names (`%Q`). `T` is `Date`, `Time`, `DateTime`,
`Timestamp`, `Zoned`, `YearMonth` or `MonthDay`; `use` is `.write`, or `.both` for one that reads too. What is checked is checked once, when the pattern is made:
its grammar, that `T` has each field it names, and, for `.both`, that its fields together give a whole `T`
(a month and day without a year give no `Date`). `literal` does this at compile time and `init` at run time, by the same function, so a
pattern from a settings file and one in the source are the same thing afterwards, and writing and reading have no
error for a bad pattern.

There is one grammar and one walk over it (`pattern/items.zig`): the writer (`pattern/write.zig`) and the reader
(`pattern/read.zig`) are each one switch over its fields. The text is walked in place each time: a pattern is its text,
borrowed, with no allocation and no bound on its length. The reader is as strict as the
writer is exact: `%Y` takes four digits (`26` is no year 26), `%-Y` fewer; other numbers may lack their leading zeros, and white
space matches any run of it, or none, as in `strptime`. Fields that say one thing twice must agree, the weekday with the date, `%p` with
`%H`: the value made of them is taken apart by the writer's own `Parts`, and each number read compared with it. A two-digit year without a
century is POSIX's: 69 to 99 are 1969 to 1999, 00 to 68 are 2000 to 2068. A zoned value's fields are compared as they were read,
before a gap moves the clock.

`%Z` is written and not read: an abbreviation is no zone (`CST` is three). `%c`, `%x`, `%X` and `%r` are refused: what they
mean is a language's choice. There is no upper-case flag: letters past ASCII need tables almanac has not, and names can be handed in
as they should be written.

**Names** are the caller's to give. `Names` holds the months, the weekdays and the halves of the day, each whole and short, and the months'
and weekdays' stand-alone forms (`%OB`, `%OA`, for a language that declines a month beside its day), and the ten digits of a language that
writes dates with its own, which are then read beside `0` to `9`; `Names.english` is the default of `WriteOptions.names` and
`ReadOptions.names`. Nothing else in a pattern depends on a language, so a package of language data gives almanac two things and
almanac needs none of its types: a `Names` it fills from its tables, and a pattern's text for `init` (its own
`d 'de' MMMM` turned into `%-d de %B`). What such data has that `Names` has no place for yet (more
periods of the day) is a field with a default, and no caller changes. Names are read in any case of the ASCII
letters and otherwise byte for byte, the longest that fits; one that two months share is refused.

## Validation

The kernels are checked against Hinnant's independent `days_from_civil` on every day of the range, ISO
weeks at the years' edges, and a shakedown property over random day counts. The arithmetic is checked on cases
worked from Temporal's specification (month ends, leap days, `since` against `until`, every rounding mode at and
around ties, increments, carries into larger units, the bounds), CalendarDateUntil's loops against the closed form,
and properties over random dates and date-times that adding a difference reaches its end in every largest unit, its
`since` negated likewise, and that truncation never passes the end. Instants are checked at the range's
edges, at offsets, in conversion and rounding before and after 1970, chronicle's `Time` and a `u64` of
milliseconds against a `Timestamp` of the same instant, a property that civil time at any offset and back
is the instant, and compile-error fixtures (`src/testing/instant_rejected.zig`) for the `.awake` and
`.boot` clocks, a duration and an integer. Patterns that are none, or are not one for their type or their use, are
refused by such fixtures too (`src/testing/pattern_rejected.zig`). Zones are checked on POSIX strings of both hemispheres,
rule times past 24 hours and negative, Julian and zero-based days, daylight saving all year, and what
is refused; on TZif files of the IANA database (testdata/zoneinfo: New York, Lisbon, Lord Howe and
Apia, compiled by zic from tzdata 2026f) against zdump's account of each transition tested; on a
property that lookups with any cursor agree with a linear scan and that the next and previous
transitions bound the offset in force; and on mutated rules and mutated files, which parse or are
refused and, when parsed, answer consistently. Resolution is checked on New York's gap and fold under
every disambiguation and offset policy, Lisbon's local mean time written to the minute, a day whose
midnight is skipped, zoned arithmetic, differences, rounding and spans across changes of offset, and a
property that the candidates and the `compatible` resolution agree with a brute-force search over every
offset the zone uses. The database is checked on a temporary zoneinfo tree: names that climb out, names in another case, links
inside and escaping it, a link loop, damaged and oversized files, the cache's handles, `$TZ`'s forms
and the `localtime` link, a refresh that replaces and removes zones while the old ones are held, a retargeted link's among them, under
shakedown's quarantine allocator (where a use after free faults), and failures, a short read and a
cancel of the reads under shakedown's FaultIo, after which the cache loads the zone as before. Android's
file is written by the tests as its format says, whole, cut, pointing outside itself and mutated; no test runs on Android. `System` is
checked under FaultIo too: its opens and closes counted, on a failed `open` as well, a machine with no zone
files, and a directory refused; and a zone read after its system closed, under the quarantine allocator. The
embedded database is checked byte for byte against its regeneration, every name in it loads, and its
zones agree with zic's compiled output on the offset at every transition of either (and the second
before it) to 2400 and at every hour from 1800 to 2100: the four zones of testdata/zoneinfo in the unit
tests, and every zone of a zoneinfo directory in a trial (`-Dzic-out=<dir>`, run in a release build).
Against the system's zoneinfo of the same release (2026f) all 598 zones agree; against zic 2022g's
compilation of 2026f, 595 do, the other three (America/Ojinaga in 2022, Asia/Gaza and Asia/Hebron in
2073) being where that older zic differs from 2026f's own compiled files, which almanac matches. The Windows table is checked by regeneration, its order, and every name it gives
being a zone of the embedded data; on Windows the tests ask the machine for its local zone. Text is checked on
Temporal's forms and refusals, zoned text through the embedded database, writing and reading back (each
type's `parse`, `format` and `max_text_len` at its widest values, and a property over random values), the
strict checks against JSON-Schema-Test-Suite's `date-time`, `date`, `time` and `duration` cases (release
23.2.0, vendored in testdata/json-schema), properties that every date-time and duration the strict checks
accept is read leniently to the same value, and every parser and check on mutated text. test262's
Temporal cases (test262 2e58f87) are transcribed as text by `tools/test262.zig` (`bay dev test262`), which
runs no JavaScript: it reads the subset of JavaScript those files repeat (`const` and `let` bindings,
assignments, `new Temporal.<Type>(...)` and `Temporal.<Type>.from(...)`, object and array literals with
shorthand, array destructuring with defaults, loops over a table) and the assertions they make
(`TemporalHelpers.assert*`, `assert.sameValue`, `assert.throws(RangeError, ...)`), and records each call
of `from`, `until`, `since`, `round`, `add`, `subtract` and `total` whose receiver and arguments it could
evaluate into `testdata/test262/temporal.json`, with the files it read no case from. Regenerating it
reproduces it byte for byte. Equality assertions (`assertDurationsEqual` and its kin, `assert(a.equals(b))`)
are cases too, checked by running both sides. `src/test262_test.zig` runs every case through almanac:
10660 cases from 1259 files; 10317 pass, 341 are refused by design and listed by file with the reason
(values past -9999 to 9999, and one case of Temporal's duration fields being doubles where almanac's are
exact integers), 2 use calendar eras almanac leaves out. 27 more assertions from four files whose
expectations are computed in JavaScript's doubles are transcribed by hand, in the same double arithmetic.
The 762 files read no case from are listed in `temporal.json`, each classified: 619 are not applicable to
a Zig API (JavaScript's object protocol: getters and property observation, the order options are read
in, TypeErrors for JavaScript types, prototypes and descriptors, functions as options, unit names as
strings, calendar eras) and 143 are applicable and unread, none in a group of more than six (the largest,
`month-boundary`, is procedural JavaScript whose invariant is the add/until property above). Of the 1402
applicable files, 1259 are read. No test262 case at this commit exercises rounding from a zoned value in
a fold, so almanac's reading of the origin instant there (§ Arithmetic) rests on its own reasoning.

## Lint rules and benchmark rows

`almanac.lint_rules` tells glint what almanac replaces in a program that imports it: std's
epoch arithmetic, which reads UTC only and checks no range. `time.epoch.EpochSeconds` is replaced by `toZoned`;
`EpochDay`, `YearAndDay`, `MonthAndDay`, `isLeapYear`, `getDaysInMonth` and `getDaysInYear` by `Date`; `DaySeconds` by
`Time`; and `Month` by almanac's own. `bench/main.zig` holds the benchmark rows (civil conversions, zoned
conversions in UTC, New York and Lisbon, zone loading, RFC 3339 and RFC 9557 reading and writing, span arithmetic),
measured through `shakedown.bench`; CI compiles them and times none, and a timing is the machine's that took it.
