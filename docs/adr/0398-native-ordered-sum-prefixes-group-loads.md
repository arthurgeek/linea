# 398. Native ordered sum prefixes group loads

Status: Accepted, 2026-12-20. Extends
[0397](0397-native-ordered-sums-preserve-scalar-prefixes.md).

## Context

The exact ordered regular-axis prefix reduces the V4 residual update to
19.12925 ms. The twelve measured-update capture still spends 1.320457 ms
of exclusive device time in ordered sums. The two largest shapes reduce
768 terms at widths 128 and 512, with inclusive median command durations
of 234.375 and 256.542 microseconds. Each iteration loads a strided word,
validates admission and advances the sum.

## Decision

In the admitted native regular-axis fold, load four consecutive terms in
storage order before advancing the accumulator. Check each term against
0397's existing lower and upper magnitude bounds and check the accumulator
at the group boundary. Then perform four separate, ordered Float32
additions. The accumulator bound of 2^110 and term bound of 2^80 keep all
four intermediate results finite. Their exact values are multiples of
2^-123, so any nonzero intermediate remains normal.

If any term in a group is refused, the original guarded callback receives
the exact sum bits at the start of that group and processes the remaining
terms from that point. This may use the callback for a few already admitted
terms. It preserves their individual rounding and all exceptional-value
behavior. A short final group uses the existing scalar prefix until refusal.
No changed reduction grouping, precision, dispatch geometry or host
observation is required. The specialized shader retains the existing
regular-axis ABI and semantic identity.

## Evidence

Extend the ordered-sum fixture with refusal at the second and third terms
of the first group. All 52,795 output words match the scalar reference on
physical Metal, Vulkan and explicit software Float32. The native provider
gate verifies sixteen ordered-sum commands and rejects missing and forged
trace evidence. The production V4 CPU and GPU two-update checkpoints and
resumed checkpoints exactly match the preceding implementation. Both
cross-device numerical handoffs pass.

Five alternating matched V4 residual preliminary pairs measure 17.702 ms
per update against 12.59998975 ms for PyTorch, median paired ratio
1.411390 (range 1.374797–1.476570). All 114 tensor records match the
preceding Linea implementation exactly. The short-run numerical gate
passes the existing 1e-5 absolute and 5% relative L2 thresholds. The direct
predecessor comparison yields median paired ratio 0.926195. The production
trace records the same 597 commands per update and 1,386 MPS admissions,
zero rejections and zero dropped GPU events. Native ordered sum exclusive
command time decreases to 0.31446 ms. Sustained qualification is separate.

A sustained five-pair screen with 500 warmup and 600 measured updates
records 17.781285 ms against 15.058731455 ms, median paired ratio
1.181182 (range 1.174755–1.182165). All 108,900 observed matrix products
are admitted to MPS. The preceding Linea executable and this candidate
produce bitwise identical weights, moments and cursor after 1,100 updates
(all 114 tensor records, payload SHA-256
6377823ae29550f1899d21c86debfa4d8778436739c6f2bec93419a3d2a8f15e).
Independently evolved PyTorch checkpoints fail the existing tensor gate
at the warmup boundary and at the final update. The timing gate passes;
full numerical qualification remains open. Common-state continuation
comparisons are needed to localize the discrepancy.
