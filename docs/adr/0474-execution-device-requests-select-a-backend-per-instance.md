# 474. Execution device requests select a backend per instance

Status: Accepted, 2026-12-20. Extends
[0369](0369-gpu-execution-selects-a-device-provider.md).

## Context

An application can choose a CPU or GPU allocation domain without rewriting
its algorithm. The existing low-level device constructor reads a process
environment variable to select Vulkan or Metal. An application that wants
two explicit device backends, or a typed device choice from its CLI, needs a
per-instance selection that doesn't mutate process-global state.

## Decision

`gpu.Device.open_backend` accepts the existing `gpu.ExecutionBackend` type
and opens exactly the requested backend. The native runtime's explicit
request overrides the backend environment default for that device. The
existing `Device.open()` preserves its environment-based behavior. The
matrix provider and Float32 mode requests continue to apply independently.
An explicit unavailable backend returns the existing Unavailable error;
allocation and other runtime failures propagate.

`gpu.DeviceRequest` is the application-side choice, with values Cpu, Gpu,
Metal, Vulkan and Auto. It implements the ordinary typed parsing contract.
Its `open()` returns an optional owned device. Cpu returns None without
opening a GPU. Gpu uses the existing environment-selected GPU and refuses
unavailability. Metal and Vulkan require their respective explicit
backend. Auto tries native Metal, then Vulkan, then CPU, advancing only
after an Unavailable result. Auto propagates other errors. No operation
changes an already-open device or silently migrates resident storage.

The CPU-only runtime exports the same ABI and refuses all GPU requests.
Existing execution identity identifies the actual backend and remains
authoritative for checkpoints and qualification.

An ordinary executable built with the Metal shader converter configured
includes admitted native Metal images alongside the portable SPIR-V images.
The backend environment setting affects device opening at run time, not
which available provider images the compiler emits. GPU-disabled and
non-Apple builds retain their existing toolchain isolation.

## Consequences

A single program can use a typed device choice during initialization,
while generic numerical operations and trainers continue to receive the
selected allocation domain or optional device. Legacy CLI flags can
remain aliases for their existing choices. Device requests are separate
from resource ownership and numerical policy.

## Alternatives considered

Changing the process environment to select a backend introduces global
state and makes independent devices interfere. Changing the existing
environment-selected constructor's default would alter previously
qualified invocations and diagnostic controls. A separate per-instance
request preserves those contracts and exposes the explicit and automatic
choices through the same device implementation.
