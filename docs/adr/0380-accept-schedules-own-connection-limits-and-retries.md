# 380. Accept schedules own connection limits and retries

Status: Accepted, 2026-12-19. Supersedes the public serving-helper interface of
[0299](0299-a-deadline-is-an-absolute-moment-passed-explicitly.md).

## Context

Sequential TCP serving, an owning acceptor task and the HTTP dispatcher each
held a connection count, the same limit and a backoff. The shared free
functions required every caller to update the count and reset the backoff
consistently.

## Decision

`net.AcceptSchedule` owns the accepted count, limit and retry backoff. An
attempt at the limit answers `Done` without calling the listener. A successful
accept increments the count and resets the pause. Transient failures grow the
pause from 5 ms to one second without consuming a connection. Terminal
failures remain explicit. Callers still own listeners and connections, and
choose how to wait for retry pauses. The accepting task retains its absolute
retry deadline, while HTTP retains its readiness registrations and capacity
limits. The public individual count and backoff helpers are removed.

## Consequences

TCP and HTTP share one count and retry contract, including a zero limit.
Application code using the old free helpers migrates to the schedule. The
existing concurrent HTTP default and resource settlement rules are preserved.

## Alternatives considered

Keeping separate count and retry state would retain an obligation on each
caller to update both. Owning the listener in the schedule would constrain
HTTP readiness registration and TCP task ownership unnecessarily.
