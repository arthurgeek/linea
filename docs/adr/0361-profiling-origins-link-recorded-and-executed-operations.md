# 361. Profiling origins link recorded and executed operations

Status: Accepted, 2026-12-18.

## Context

GPU execution already records the authored call chain of a live submission.
A reusable recorded computation can be built earlier, replayed repeatedly,
and execute derivatives generated from its original operations. Its replay
call chain alone loses the source location that requested the computation.

## Decision

`std.profile` exposes copyable, opaque invocation identities. A recording can
capture the current trace invocation and associate subsequent work with it.
The association belongs to the logical continuation, including across carrier
migration, and is restored on scope exit. The runtime snapshots the origin
with the ordinary submission metadata before asynchronous work is handed off.
An origin is neither a storage address nor a synchronization authority.

Only the certified `std.profile` declarations reach the three diagnostic
runtime boundaries. In an ordinary compilation, these UInt64-returning calls
lower to zero without native effects. In a profiling compilation they use the
runtime's current invocation and origin. Tape and matrix-plan metadata reserve
storage for origins only when profiling is enabled. The matrix plan carries
origins separately from its numerical values and copies an operation's origin
to the forward and reverse steps it generates.

The trace adds `origin_call_id` alongside the dynamic call identities. An
absent or omitted recording remains distinguishable from a retained origin.

The GPU trace footer records one physical device metadata entry per opened
profile device. Each entry carries the process-local dispatch device identity,
selected backend, device name, Vulkan device UUID and enumerated physical
device count where applicable, and the Metal registry ID when available.
An exported Metal device can attach its registry identity when the optional
provider opens. The bounded metadata storage counts omitted or conflicting
records among the dropped GPU events. The registry identity is scoped to the
operating system's device registry. A cross-process benchmark must establish
compatible physical identities and the host and OS configuration independently.

A runtime-only compact summary retains actual provider-stage outcome counts
per physical device without a per-command event array. It forces classifier
observation and disables device timestamp collection. Unknown classifier
outcomes, conflicting devices and overflowing counters cannot qualify
complete provider provenance. The summary is distinct from a timeline trace
and cannot qualify exclusive wall-time attribution.

## Consequences

The same GPU submission has both a dynamic replay location and the recording
location. An origin is meaningful only within one execution's trace. A bounded
trace may omit an origin's host event; consumers report that missing record
rather than inventing a location. The API can be used by arbitrary recorded
computations. The additional storage is proportional to profiled plan size.

## Alternatives considered

Storing source strings in every operation would duplicate compiler-provided
source metadata. Using the thread's current call alone would lose recording
identity across deferred execution and fiber migration. Always calling a
runtime no-op from ordinary builds would impose instrumentation overhead on
uninstrumented numerical code.
