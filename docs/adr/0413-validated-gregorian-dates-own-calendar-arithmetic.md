# 413. Validated Gregorian dates own calendar arithmetic

Status: Accepted, 2026-12-20.

## Context

Calendar Export carries a separate table of month lengths and a weekday
algorithm. The time library already represents UTC timestamps, with
Gregorian calendar arithmetic and a weekday calculation for HTTP dates.

## Decision

`time.Date.new(year, month, day)` checks the date in the same proleptic
Gregorian year range, 0000 through 9999, as a timestamp. A checked date
provides its day of the year, weekday and ISO date display. An independent
month-length operation uses the same leap-year rule. The weekday conversion
from the number of days since year zero is shared with HTTP date formatting.
A UTC timestamp exposes its checked calendar date through `date()`.

Calendar Export uses these operations directly and retains its narrower
application year refinement, 1 through 9999, and streaming response.

## Consequences

Application arithmetic operates on valid dates, and formatting does not need
a second representation or independent calendar policy. Weekday values are
enumerated, with their full English names available through `name`. This
does not introduce timezone conversion, locale-specific calendars or civil
time arithmetic beyond dates.

## Alternatives considered

Adding only a weekday function leaves callers free to pass inconsistent
year, month and day values. A general temporal object containing date,
timezone, time of day and offset imposes state the calendar does not need.
