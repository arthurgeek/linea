# 403. Native uniform map groups publish independent results

Status: Accepted, 2026-12-20. Extends
[0400](0400-group-native-finite-pair-submissions.md) and
[0402](0402-dependent-zips-share-a-command-with-private-scratch.md). Extended by [0405](0405-native-uniform-zip-programs-publish-selected-destinations.md).

## Context

Each target-weighted gradient has its own shape, buffer, producer and
mean calculation. V7b executes 37 singleton target-mean maps per update.
Individually submitting each map incurs command preparation and queue
costs. The rounded scaling and division must remain identical, including
exceptional values and overflow.

## Decision

Use a bounded native group of up to eight independent uniform maps.
Each map uses its ordinary selected scalar image, uniform argument and
launch geometry. Allocate each result once in its original allocation
domain. Validate device, source generation and aliases before attachment;
reserve one independent write generation and one caller completion
reference for every result. Keep additional result generations on the
submission until the last reference retires, including after the command
and batch resources have been detached. Generation exhaustion rejects the
whole group before publication. Keep every producer and buffer pinned
through accepted command retirement. A rejected group leaves the source
owners with the caller. Unsupported grouping submits the same ordinary
maps using the already allocated outputs.

The trainer owns reusable group capacity, flushes groups in original
reverse collection order, and flushes before passing a count-one gradient
through unchanged. Gradient order, clipping, optimizer updates, and
finite checks are unchanged. Grouped maps and zip pairs share native
uniform recording and submission machinery.

## Evidence

The 653-case runtime fault suite exercises device loss, a failed last
producer, rejected encoding, invalid generation, generation exhaustion,
and a stale result after retirement without invalidating other outputs.
The CPU-only gate passes. The grouped gradient fixture compares all
result bits, shapes and ordering with ordinary maps on guarded and
software Metal Float32 and Vulkan, including full and partial groups,
count-one bypass, accumulated means, and exceptional values. Four
resident trainer and training-plan tests pass on physical Metal.

V7b short matched pairs give 22.652 ms/update versus 14.6935625 ms,
paired median 1.544192 (1.532010–1.555335). Direct predecessor comparisons
median 0.979771. All 518 logical mean maps over 14 updates are present
in 56 eight-stage and 14 five-stage native commands. The actual trace
shader hash 6f0ae14b2243af1d matches the emitted uniform Metal source.
Command count falls from 452 to 420 per update, median exclusive idle
from 4.538833 to 4.0238135 ms. All 1,386 native MPS matrix admissions
are verified with zero drops. All 114 final tensor records match the
predecessor bitwise. The independently computed short reference passes
in this panel; prior failing trajectory comparisons remain open and must
not be discarded. Sustained timing and numerical qualification remain open.
