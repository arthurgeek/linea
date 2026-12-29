# 404. Ordered softmax adjoint fallback parallelizes rounded products

Status: Accepted, 2026-12-20. Extends
[0376](0376-accelerated-softmax-adjoints-use-qualified-row-dots.md).

## Context

The native softmax adjoint retains an exact ordered fallback when a row
fails the accelerated row-dot admission. The original implementation
performs every weighted product and ordered addition in one SIMD lane
using the scalar software helpers. Actual V7b traces show four adjoint
commands per update, growing from 1.377497 ms inclusive in a fresh run
to 5.718473 ms at completed update 1,100, despite identical geometry
and complete matrix admission.

## Decision

Leave the accelerated row admission and admitted algorithm unchanged.
For rejected rows, compute each independently rounded weighted product
in its assigned SIMD lane and store its binary32 word in private
threadgroup scratch. Separate scratch per SIMD group and a SIMD-group
barrier permit a mixed admitted/rejected group or a partial final group.
The first lane reads the products and adds them in original column order.
The final element callback and its treatment of zero probabilities and
exceptional values remain unchanged.

Qualified native Float32 computes a product when both operands and the
result are finite normal values; all other products use the original
exact helper. The ordered addition admits zeros and finite magnitudes
from 2^-100 through 2^110. Those operands are multiples of 2^-123, so a
nonzero cancellation cannot produce a subnormal. The upper bound leaves
headroom for a binary32 addition. Rejected additions use the exact
helper. These guards preserve the original rounded result, including
signed zero, overflow, underflow, and exceptional values. No changes to
SoftmaxArithmetic or the checkpoint numerical contract are needed.

## Evidence

An isolated physical diagnostic compares the actual prior generated
shader with the parallel weighted-term fallback, guarded ordered additions,
and guarded normal products. All output words match for randomized
exceptional and ordinary data, widths 1 through 256 at SIMD boundaries,
and mixed rejected/admitted rows. At 6,144 × 256 with 100% synthetic
rejected rows, median GPU elapsed time falls from 4.518208 to 0.673958 ms.
At 50% it falls from 2.461 to 0.39125 ms, and at 10% from 0.647312 to
0.160145 ms. Fully admitted rows measure 0.244729 vs 0.250958 ms.
The production rejected-row fixture passes on the original and candidate
native implementation with bitwise comparison against the ordered path.

The same executable's update-1100 direct comparison with the previous
signed implementation gives a median paired ratio of 0.859636, with
median elapsed 23.178 vs 26.978 ms/update. The actual adjoint stage
inclusive total falls from 5.718473 to 2.170822 ms/update, and the
trained command span from 26.291771 to 22.765083 ms. All 114 tensor
records after fourteen updates from the same checkpoint match bitwise.
The fresh direct ratio is 1.007386; the fresh short matched PyTorch
ratio is 1.553940, with the prior independent-trajectory numerical
failure retained. The five-pair 600-update shared checkpoint panel
improves from 1.685391 to 1.569675 (1.562131–1.575837), median elapsed
22.93347 versus 14.60857646 ms/update. All 59,400 MPS products are
admitted and the full 600-update Linea checkpoint tensor payload is
bitwise identical to the predecessor. The independent PyTorch trajectory
still fails 138 tensor-field gates. Performance and numerical workload
qualification remain open.

Seventeen focused softmax tests pass on native Metal and Vulkan, two
adjoint tests pass on software Float32 Metal, and the compiler generator
unit passes. These include the original independently computed admitted
row comparison and the rejected-row exact comparisons. The integration
transcript's GPU allowlist and total test counts have been reconciled.
