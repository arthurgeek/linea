# 458. Excluded softmax weights do not advance compensation

Status: Accepted, 2026-12-21. Extends [ADR 0476](0476-native-softmax-preserves-ordered-probability-statistics.md).

## Context

The historical one-window, small-normalization-epsilon decoder's Metal
raw gradients differed enough near AdamW's epsilon to change its first
updates beyond the existing parity threshold. On the captured update the
CPU and device inputs, Q/K/V and replayed visible logits of block 2 matched
bitwise. The saved probabilities differed. Replaying the device softmax on
the CPU's identical logits reproduced the discrepancy, while context and
output matrix products with identical inputs matched. The actual matrix
products selected the portable provider.

ADR 0476 requires exclusion to omit a term from the ordered compensated
fold. CPU causal attention, eager/recorded masked CPU normalization and
the fused native masked row kernel omit it. The portable mask-to-exponential
pipeline previously converted an excluded logit to a zero weight, then
advanced the compensation recurrence over that zero. A zero can change
the rounded total when it consumes the compensation carried from a prior
term. A kept term that underflows to zero must still advance the recurrence.

## Decision

Carry explicit mask provenance in the private device masked-softmax
pipeline. The mask operation canonicalizes visible NaNs and encodes an
excluded logit with a separate NaN payload. The masked maximum uses the private marker as its empty-line identity
and omits excluded terms; the centered exponential emits a negative-zero
weight marker for each excluded logit. Visible logits, including
negative infinity, still use the ordinary exponential, which returns
positive zero when it underflows. No caller supplies this marker directly.

The masked compensated fold skips only negative-zero markers, preserving
both its sum and correction. Its regular and general axis entries and
guarded native compensated implementation use the same mode. Input
element counts already fit in 30 bits (four bytes per element under the
existing runtime limit); one existing flag bit selects compensation and
the other selects the masked recurrence. Other reductions retain their
existing modes. Normalization changes the private excluded marker to
positive zero before publishing a value. An empty explicitly masked line yields positive zeros. A nonfinite kept
maximum induces canonical NaNs at the kept positions through the ordinary
centered exponential; excluded positions remain positive zeros. This agrees
with the CPU masked normalization, including lines of only kept negative
infinities.

Use this pipeline for the pending explicitly masked operation, the
recorded strict masked operation and the fallback of the accelerated
masked row operation. The fused native row operation already omits explicit exclusions. Its
forward dispatch carries an explicit-mask flag so the exceptional branch
can distinguish actual exclusions from the synthesized zero mask of the
unmasked accelerated operation. Its finite arithmetic and admission remain
unchanged. The unmasked pending operation and eager tensor softmax retain
their current behavior, including an all-negative-infinity unmasked
pending line's existing zero result.

A direct second mask operand would require a new device dependency
through the native-row fallback and a separate binding from the geometry
buffer used by general axis reductions. A second marking dispatch would
also retain that mask and add a command. The private encoding permits
one existing owned weight buffer and no extra dispatch while preserving
visible negative infinity and NaN behavior. Skipping every zero weight
would incorrectly change finite underflow and visible negative infinity.

## Evidence and consequences

The independently evaluated CPU recurrence reproduces the entire physical
GPU probability tensor at block 2 when the excluded zero suffix is folded:
one denominator (head 2, row 3) changes from binary32 word 1065933757
to 1065933758, changing four probabilities. All 16,384 resulting
probability words have the same SHA-256 as the physical GPU capture.
A separate exact three-score fixture reproduces the fault on both Metal
Strict and Vulkan Strict/Accelerated fallback; Metal Accelerated's fused
row result agrees with the CPU result.

The focused regression uses two visible logits whose compensated sum
rounds differently when a masked zero is appended. It compares the
strict and accelerated pending paths with CPU masked normalization on
trailing and nontrailing axes, and checks visible negative infinity,
finite underflow, NaN payloads, signed-zero mask entries and fully masked
lines. A recorded Strict regression exercises the program replay path.
The primary numerical qualification retains the original seed,
arithmetic policy, optimizer and tolerances. Physical regression and
provider fallback qualification use the actual selected device path.

The corrected exact fixture agrees bit-for-bit on physical Metal and
Vulkan under both policies. The two new pending and recorded regressions
and three existing masked statistics/causal regressions pass on both
devices. The runtime's isolated failure and lifetime tests also pass.
The V2 raw and three-update comparisons pass on both devices, and the V1
three-update comparison progresses past its earlier one-window failure.
Later V1 scenarios remain separate open numerical failures, with no
change to their acceptance tolerances.
