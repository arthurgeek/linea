# 397. Native ordered sums preserve scalar prefixes

Status: Accepted, 2026-12-20. Extends
[0377](0377-native-compensated-sums-preserve-ordered-prefixes.md). Extended by
[0398](0398-native-ordered-sum-prefixes-group-loads.md).

## Context

The regular ordered axis reductions in the residual Transformer backward
pass perform the same checked Float32 addition as `tensor.add_elements`.
The old `std.gpu` and `std.nn` callbacks duplicated that expression and
therefore could not use the compiler's recognized canonical addition
identity. The six-window V4 production capture at `8a95788f` spends
2.0689375 ms of exclusive command time in regular axis reductions. Its
largest contributions reduce 768 rows at widths 128 and 512.

## Decision

Reuse `tensor.add_elements` throughout the standard library for the same
Float32 operation. The existing compiler-recognized addition callback may
carry an ordered native regular-axis entry alongside the compensated
entry. The runtime selects the matching entry only on qualified guarded
native Metal. Missing or refused native preparation retains the original
portable/guarded axis fold. Other binary callbacks and irregular axes
retain their existing implementations.

The ordered prefix starts with the exact initial Float32 bits and visits
the same inputs in the same order. It uses the admission bounds and proof
from 0377. Admitted terms and accumulators are multiples of 2^-123; an exact
nonzero result is normal, and the magnitude bound prevents overflow.
The native addition path uses separately rounded Float32 operations with
fast math disabled. At first refusal, the kernel passes the exact rounded
prefix bits and the next input to the original guarded scalar addition
callback, which processes the remainder of the line. Preserve signed zero,
exceptional values, all checked bounds and the existing reduction order.
The compiled entry has the same regular-axis binding ABI and a distinct
observable algorithm identity. Explicit blocked sums retain their existing
block boundaries and fold order.

## Evidence

The ordered-sum fixture checks all outputs against the increasing-order
scalar Float32 recurrence for 768×128, 768×512, 6×16384 and 130×17 tensors,
including normal values, cancellation, signed zeros, subnormal and extreme
terms, infinities and NaNs. Direct, retained and advancing column folds and
row folds produce bitwise-identical outputs on physical Metal, Vulkan and
explicit software Float32 mode. The native trace contains sixteen ordered
sum commands, one selected shader identity and zero dropped events. The
runtime dispatch regression first failed without the specialization; the
candidate passes 640 isolated fault cases including native preparation
refusal and unavailable guarded arithmetic. The compensated kernel retains
its existing prefix proof and source construction. Existing compensated
and axis tests pass on Metal and Vulkan. Five alternating matched V4
screens record 19.12925 ms/update against 12.365198 ms/update for PyTorch
(median paired 1.544340×). Five direct predecessor pairs give 0.963901×.
All 114 checkpoint tensor records are bitwise-identical. The separate
production trace binds all 154 ordered sum dispatches to the selected
native shader, with 1,386 MPS admissions, zero rejections or dropped
events, and unchanged command count. The hard gate remains open by
0.581453 ms/update.
