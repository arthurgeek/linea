# 478. Native Metal prefers qualified MPS products

Status: Accepted, 2026-12-20. Extends
[0369](0369-gpu-execution-selects-a-device-provider.md) and
[0393](0393-admit-direct-32-aligned-mps-contractions.md).

## Context

The native Metal backend had selected generated matrix kernels by default.
In the same executable, an exploratory V4 residual synthetic-corpus benchmark
on Apple M1 Pro took 246.555 ms per forward/backward pair with automatic
selection and 31.177 ms with an explicit MPS request. Both used Accelerated,
six windows, 128 positions, four blocks and the same AdamW configuration.
The automatic trace recorded generated admissions and no MPS admissions.
The three consecutive actual V8a updates also passed production parity with
explicit MPS at the established tolerances. These observations motivate the
provider preference; sustained timing and longer numerical qualification
remain separate gates.

## Decision

When opening a native Metal device with automatic matrix provider selection,
probe the optional MPS framework and prefer it when available. The existing
classifier, layouts, geometric admission envelope and ordered publication
fallback remain in force. If the optional framework is absent, select the
generated Metal provider. If an eligible automatic preparation is refused
before submission, execute the ordered alternative. A forced MPS request
retains the previous fail-closed preparation and availability contract.

`LINEA_GPU_MATRIX_PROVIDER=generated` requires the native Metal backend and
selects the previous generated-kernel path for independent controls. Explicit
Vulkan selection and Vulkan's existing optional Metal interop behavior keep
their contracts. The request is recorded separately from the resolved native
preference. An automatic Vulkan request remains automatic because its
interop decision is deferred. Actual classifier and product evidence still
records what executed per operation, including ordered rejection.

## Consequences

The ordinary native Metal application can obtain the qualified MPS path
without a provider override. Execution identities expose both requested and
resolved preferences, and compact traces reject provider evidence inconsistent
with either. Historical traces lacking the new field still use the recorded
request and actual admission counts. Forced generated and missing-framework
cases remain testable through the native fault harness. Qualification of a
specific workload continues to require actual execution and numerical evidence.

The physical matrix fixture additionally checks the recorded right- and
left-adjoint products as direct transposed operands. The earlier evidence
checker expected materialized adjoints and rejected all three provider
selections despite successful numerical execution. The corrected checker
requires the two specific transposes and rejects either materialized
substitution. The medium-geometry fixture also checks that its left operand
stays in the original layout.

On the updated executable the native fixture passes with all three provider
requests and the medium MPS fixture passes. In the same short synthetic V4
control the automatic request measured 30.521 ms per pair, generated
245.075 ms and forced MPS 30.823 ms. Separate compact and full native
captures for automatic selection each record 1,980 MPS admissions across
1,980 logical products, with zero rejected products or dropped events. The
compact and full-trace runs measured 30.870 ms and 30.633 ms respectively.
The median of three alternating public/low-level pairs was 1.00117. These
are exploratory measurements under concurrent development CPU load, with
two warmup updates and three samples of three pairs. Sustained comparisons
and storage-observation overhead require their own qualification.

The current Release executable also passes the production V8b geometry
(12 windows, context and width 256, feed-forward width 1024, three
consecutive updates) with automatic native Metal selection. The test denies
skips and compares the new CPU and GPU trainers against the independent
historical CPU and resident GPU paths at the existing tolerances. Longer
independent trajectories and the sustained V8b timing remain to be qualified.
