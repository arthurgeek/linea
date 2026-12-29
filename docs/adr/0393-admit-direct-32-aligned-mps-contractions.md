# 393. Admit direct 32-aligned MPS contractions

Status: Accepted, 2026-12-20. Extends
[0369](0369-gpu-execution-selects-a-device-provider.md).

## Context

Native Metal's generated matrix kernel requires complete 64-wide output
tiles. The existing native MPS admission used the same geometry and
materialized padded matrices even for the byte decoder's 32-wide heads.
The runtime fixture now independently requires the original narrow
geometry and the actual MPS command.

## Decision

The native MPS path admits rows, columns and contraction lengths aligned
to 32, at the existing minimum logical work and binary32 admission domain.
It supplies a nonzero classifier admission word independent of a generated
Metal tile count, including results smaller than one 64×64 tile. The
classifier still covers every logical operand word. The conditional
ordered overwrite, submission pins, error behavior and provider selection
are unchanged. The generated Metal and Vulkan paths keep their existing
tile constraints. Other MPS geometries keep the existing bounded 64-wide
padding policy when eligible.

## Evidence

The mocked production suite reproduces the missing narrow admission and
passes 630 cases after the fix. Physical native MPS verifies fourteen
geometry/layout cases, including 32×32 output with contraction 8192. All
pass the existing independent binary64 error bound, exact ordered fallback
and full Float32 mantissa probe. The trace verifier requires 28 native
admissions and 14 intentional rejections with exact logical dimensions,
and rejects the former padded geometry.

The 6×128 V4 screen retains the complete prior model and optimizer tensor
payload byte-for-byte after fourteen updates. Both same-device exact
continuation and CPU/GPU numerical handoff pass. Compared with the
singleton-mean runtime, five alternating direct pairs have median elapsed
ratio 0.975615. The complete screen reduces 777 to 745 physical commands
per update, with 1,386 native admissions and zero rejections over fourteen
updates. Matched PyTorch median paired ratio is 1.871925, leaving the
1.50× V4 gate open. This qualification does not extend the contract to
arbitrary unaligned MPS geometries.
