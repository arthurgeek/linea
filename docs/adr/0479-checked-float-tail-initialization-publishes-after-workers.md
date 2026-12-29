# 479. Checked float-tail initialization publishes after workers

Status: Accepted, 2026-12-20. Extends
[0390](0390-paired-worker-views-write-direct-activation-results.md) and
[0121](0121-typed-storage-is-private-and-checked.md).

## Context

Paired eager GELU workers write their final activation and derivative
buffers directly. The recorder still pushes one zero into each reserved
slot serially before all those words are overwritten. At 12,582,912
inputs this adds 96 MiB of redundant stores to each activation.

The allocator guarantees initialized backing bytes. A Float32 word has a
valid scalar representation even when it contains a prior value, a
subnormal or a NaN. Other types can have ownership obligations or invalid
representations; exposing arbitrary reserved typed slots would violate
the vector invariant.

## Decision

Admit one standard-library-internal `Vec[Float32, A]` initialization
operation at the existing raw-View trust boundary. It checks reserved
capacity, lends the live prefix as a read-only slice and exactly the
requested spare extent as a mutable, scoped view. The body initializes
every offered output slot on success. Length changes only when the body
returns successfully. A refusal leaves the live prefix and length intact;
subsequent initialization can overwrite the valid words in the spare tail.
No caller outside the standard library can name this operation, and no
new arbitrary raw-address construction is admitted.

The tape reserves both output vectors before invoking a nested pair of
initialization scopes. Their only shared body executes the existing
bounded `task.for_each_view_pair` ranges, with the same scalar GELU rule
and sequential fallback on worker preparation refusal. Both suffixes are
complete before either scope returns successfully. No potentially failing
work occurs between the two length publications. This preserves atomic
recording and reuses the current worker scheduling and retention rules.

## Consequences

Existing `Vec.split` still lends only live elements. The new internal
operation carries no capability for arbitrary element types or for its
views to escape. The paired tape avoids redundant zero stores and checked
pushes when it reuses recording capacity; numerical parity, allocation
refusal, checked storage, optimized code and matched performance require
separate verification.

## Local verification

A Release compiler built in the Nix shell passed the reserved-tail
capacity/refusal/retry test, paired GELU capacity refusal test and parallel
GELU scalar-bit/reuse test. An application naming the internal operation
is rejected by [M-Vis]. The optimized LLVM caller and native AArch64
assembly each lost both serial zero-store loops. The paired operation
retains its two destination allocations.

The same isolated eight-worker tape activation ran with 3,145,728 and
12,582,912 elements. Five alternating pre-change and candidate pairs
each contain four invocations of the activation on a reused tape. The
first invocation is excluded from each pair's median.

| Elements | Baseline ms | Candidate ms | Median paired ratio | Peak RSS MiB (baseline/candidate) |
| ---: | ---: | ---: | ---: | ---: |
| 3,145,728 | 22.641 | 15.152 | 0.6682 | 74.281 / 74.281 |
| 12,582,912 | 78.649 | 49.137 | 0.6248 | 290.281 / 290.266 |

All output checksums match at each size. The two eliminated loops wrote
24 MiB and 96 MiB respectively, independent of the parallel arithmetic.
These are isolated local timings during other development activity, so
they do not qualify sustained model training or establish hardware
memory-controller traffic.
