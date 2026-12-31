# 369. GPU execution selects a device provider

Status: Proposed, 2026-12-18. Changes the root-selection sentence in 0308
("an immutable table maps admitted ordinary CPU function addresses to
ahead-of-time device images") to select an admitted image for the requested
device provider. The existing Vulkan implementation and arithmetic
qualification remain binding until the corresponding implementations land.

## Context

The resident graph, storage and pending abstractions in std.tensor, std.mem
and std.gpu are portable interfaces. The current runtime allocates and
submits through Vulkan, with an optional native Metal matrix provider using
shared Vulkan-exported Metal buffers and an ordered shared event. It is
therefore a mixed execution path, not a standalone Metal device. On Apple
Silicon the native matrix provider has demonstrated competitive dense
product timings on actual reference Transformer shapes. The remaining
work includes packed attention, normalization, elementwise expressions
and submission overhead. A standalone native backend must be compared
against forced Vulkan on the same hardware.

## Decision

Keep one public device and resident tensor interface and the existing
recorded graph and reverse-mode operation representation. Device selection
accepts an explicit provider or automatic selection. Automatic selection
chooses among available and qualified providers of the requested device
class. A forced unavailable provider fails explicitly. CPU execution uses
the existing CPU storage path. Neither Vulkan nor native Metal changes
device class or performs an implicit host transfer.

The private runtime device handle identifies its provider and implementation
state. All allocation handles, executable images and pending dependencies
belong to their device. Validate that ownership before binding them.
Provider implementations share the device-effect, shape, buffer extent,
offset and dependency contracts. A provider-specific submission holds its
inputs and outputs alive through completion and publishes an error through
the same pending interface. Its teardown drains outstanding work. It cannot
release a dependency or publish a successful result after a failed command.

Compiler-admitted numerical functions remain ordinary Linea functions. Emit
provider-specific kernel images from the same verified numerical operation
semantics. Preserve operation identity, source location and reverse-mode
provenance in generated kernels and in fused regions. The Vulkan provider
continues to use its validated SPIR-V images. The Metal provider uses
generated Metal kernels, and may select a qualified Apple system operation
for a region whose numerical and residency contracts it satisfies. An
unsupported system operation uses an admitted generated kernel or returns
a supported failure. Selection observes the numerical policy, dimensions,
strides, aliasing and provider capabilities. Report the selected backend,
kernel or library provider and the reason for refusal or fallback.

Keep Metal and Apple numerical framework bindings private to the native
runtime and compiler backend. Only Darwin targets configured for the Metal
provider resolve Apple SDK or framework dependencies. A Vulkan-only or
GPU-disabled build requires no Apple SDK. Native provider capabilities
are probed on the actual device and OS. Optional MPSGraph operations
are gated by both framework availability and their documented deployment
availability. A constructor refuses an unavailable forced backend.
Strict numerical behavior continues to use qualified arithmetic and a
separately selected performance policy may use other explicitly qualified
algorithms.

Cache executables and reusable plans by device/provider, numerical policy,
kernel or compiler identity, shapes, layouts and alias constraints. Bind
changing storage and scalar values at replay, pin resources until completion,
and invalidate stale cache observations. Bound resident workspace and cache
memory. Retain the current graph lifetime analysis and completion errors;
do not create a competing autodiff or model-specific execution stack.

## Implementation status

The initial standalone Metal device supports resident storage, arena views,
explicit transfers, and admitted 32-bit numerical operations through the
existing `std.gpu` interfaces. The compiler selects an entry from the
validated software-arithmetic SPIR-V image, validates the single-entry copy
and translates it to Metal Shading Language 2.4. Each translated entry
carries reflected binding indices for the original SPIR-V resources and
push constants. The immutable image descriptor contains admitted native
entries alongside the original SPIR-V. Metal pipelines are cached on the
device, and submissions use the shared runtime's buffer pins, queue
ordering and completion-worker handoff.

Select this experimental provider with `LINEA_GPU_BACKEND=metal` when
building and running a program on macOS. The build also retains its Vulkan
images. The default and `LINEA_GPU_BACKEND=vulkan` use the Vulkan device,
with its existing separately selectable matrix provider. Unsupported
native operations return the existing unavailable-capability error.
Native ordered products, reductions, binary maps and runtime geometry
kernels use the same asynchronous dispatch path. Large validated 32-bit
strided copies may use a native four-word copy or a tiled row-major
transpose. Both copy integer representations exactly, including every
floating-point payload. The runtime checks the source range, shape,
alignment and launch geometry before selection. Other layouts retain the
translated strided-copy image. The resident scalar collection can write
distinct slots of its exclusively owned destination. It gives each slot
one writer per collection and exposes no result until every completion
has been observed. The same buffer can be reused after that readback.
Eligible accelerated
products encode the classifier, indirect SIMD-group product and indirect
ordered alternative into one Metal command buffer. Admission stays on the
device. The aligned native classifier scans four words per invocation and
publishes rejection through a SIMD vote and idempotent atomic exchanges.
The same unsigned admission bounds generate both the portable and packed
classifier. The scan covers every active operand word including a partial
four-word tail. Unaligned storage or an unavailable packed pipeline retains
the translated classifier and its original launch geometry. A native device with `LINEA_GPU_MATRIX_PROVIDER=mps` can encode
one provisional MPS matrix product between the classifier and the
conditional ordered fallback. The same command owns all input and output
pins until terminal completion. A rejected product is overwritten in full
before another operation can consume its output. MPS plans use the same
binary32 admission envelope and qualified tile-aligned geometries. The
unaligned product control passed isolated checks, but an intermittent
nonfinite gradient in complete V9 training prevents qualification. Those
shapes execute the ordered alternative pending diagnosis.
Automatic provider selection may choose an admitted generated or ordered
product when preparation is refused. An explicit MPS request requires
MPS availability when the device opens. On eligible products, plan or
command preparation failure is returned through the runtime error model.
Geometries outside the qualified envelope continue through ordered
execution. The trace records the provisional MPS stage and the
classifier's actual publication decision; a numerical rejection counts
as strict execution even though MPS work was encoded. An interop
classifier readback failure retires accepted work before reporting the
error and does not publish the alternative result. Deferred primitive batches encode multiple
dependent dispatches into one command buffer, with resource pins retained until completion.
Profiling records a shared command interval for grouped stages. Per-stage
GPU durations require separate device evidence. Native optimizer and
training qualification remain required before native selection can become
automatic.

The focused physical qualification command is
`zig build test-gpu-native-metal-map` in the Nix development shell. It
requires the device and checks complete outputs of ordinary and
asynchronous maps, an explicitly compiled two-operation chain, exceptional
Float32 bit patterns, a partial workgroup and arena reset/reuse. The broader
`zig build test-gpu-native-metal-tensors` command also requires native
softmax, deferred reductions and products, transposed batched products,
recorded adjoints and padding. The `zig build test-gpu-native-metal-matrix`
step requires actual native SIMD and MPS admissions, including a recorded
backward pass and the ordered alternative for an unaligned vocabulary
projection. It rejects
missing, duplicate or inconsistent command evidence.
Run `linea-update` in the development shell, then
`fish build/qualification/qualify-native-map.fish build/bin/linea NEW_RUN_DIRECTORY`
for a same-executable Metal and Vulkan capture that verifies the fused
command, provider identities, complete event counts and artifact
checksums. The native path opens Metal before attempting any Vulkan loader
operation.

[ADR 0474](0474-execution-device-requests-select-a-backend-per-instance.md)
extends this decision with typed per-instance device requests and explicit
backend selection without changing the existing environment default.

[ADR 0478](0478-native-metal-prefers-qualified-mps-products.md) selects MPS by default for eligible native Metal products and records the resolved preference separately from the request.

## Consequences

A native Metal backend requires complete allocation, transfer, kernel
binding, dependency, completion, error and profiling implementations,
independent of Vulkan. The existing optional matrix provider is useful
evidence and may continue as a qualified Vulkan-provider optimization.
Its presence does not qualify native Metal execution.

The first vertical slice must run a shared resident forward, backward and
optimizer update on physical Metal and compare the actual outputs,
dispatches and elapsed time with forced Vulkan and CPU. Extend to
checkpoint handoff, generation and validation, and independently qualify
MPS matrix products and eligible MPSGraph regions. Exercise unavailable
provider selection, failed submissions, buffer ownership, queue draining
and cache eviction. A provider must qualify its numerical contract before
automatic selection can use it.

## Alternatives considered

Reusing Vulkan interop for all Metal work would retain Vulkan as a required
allocation and submission provider. It remains a useful measured control
but cannot demonstrate independent Metal execution. Exposing platform
objects in application code would duplicate portable algorithms and make
a model responsible for ownership and deployment rules. Replacing Vulkan
with Metal would discard a portable backend and prevent controlled
comparisons on the same device.
