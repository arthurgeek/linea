# 395. Resident AdamW fuses rounded intermediates

Status: Accepted, 2026-12-20. Extends
[0394](0394-device-zips-carry-bounded-uniform-scalars.md).

## Context

A resident AdamW update previously dispatched six independent elementwise
operations. Two produced temporary tensors holding the bias-corrected
denominator and decayed weight, respectively. Static scalar functions
already define these arithmetic steps.

## Decision

Use four elementwise dispatches: the two moment updates, a three-uniform
zip over the retained moments, and a two-uniform zip for weight decay and
the final descent. The direction computes the same rounded denominator
and corrected first moment as before, and the last function multiplies
the weight by its decay factor before applying the existing scalar descent.
Each intermediate keeps its original binary32 arithmetic contract even
when it no longer resides in a separate device buffer. The moment update
clock, exceptional-value checks, finite publication checks, and optimizer
state representation retain their existing behavior. Both advancing and
saved-weight forms preserve the weight allocation domain.

## Evidence

The physical fixture compares every output word of six updates on 4097
elements with the previous decomposed implementation, including extreme
and exceptional Float32 values, zero rate, and both weight owner forms.
Native Metal, Vulkan and the software Float32 control match all 73,746
words exactly. The Linea verifier requires four distinct optimizer
expressions, exact uniform words and complete shader identities, and
rejects both the prior six-dispatch trace and incomplete or forged
captures. Five existing optimizer and three resident trainer tests pass
on each backend. Exact same-device continuation and numerical cross-device
continuation pass in the ordinary V4 program.

Five alternating V4 runtime pairs measure a median paired ratio 0.924608
relative to the prior Linea implementation. The separate matched PyTorch
screen has median 21.36775 ms versus 12.60653125 ms per update, paired ratio
1.695379. There are 671 physical commands per update, previously 745.
All 114 model and optimizer records of the fourteen-update state are
byte-identical to the preceding implementation. The same-binary trace
records 1,386 native MPS admissions with no rejections or dropped events.
The hard 1.50× V4 gate remains open.
