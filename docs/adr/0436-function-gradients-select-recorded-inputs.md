# 436. Function gradients select recorded inputs

Status: Accepted, 2026-12-20. Extends
[0435](0435-execution-contexts-reuse-ordinary-numerical-functions.md).

## Context

The CPU gradient tape already records a mathematical function from input
nodes, evaluates its forward values and computes reverse adjoints. A caller
that needs the derivative of one scalar objective still needs to allocate a
tape, record inputs, validate the objective and extract the relevant adjoint.

## Decision

`tensor.value_and_grad` takes a fixed array of borrowed typed tensors, an
explicit target input index and a typed recording callback. It records the
leaves using the existing tape, invokes the callback once, verifies a scalar
output and runs its existing reverse pass. The scalar value is copied from
the checked tape view and the selected gradient is independently owned.
`tensor.grad` returns the gradient alone. Rank and the element type are
inferred from the tensor inputs; Float32 and Float64 use the same existing
arithmetic and derivative implementations. Arithmetic and worker overrides
remain available.

A recording callback can append tape operations. Resetting or replacing the
tape invalidates the recording witness and the facade reports UnknownNode,
including when the replacement uses the same node indices. The existing
lease-table mechanism retains the identity independently of the recording
and prevents address reuse. Invalid target indices, zero-worker policies and
nonscalar objectives report Shape; failures from
the callback and the existing tape propagate. The borrowed input owners and
all internally acquired recording and adjoint storage have deterministic
lifetimes. Unsupported derivatives keep the existing explicit error.

## Consequences

This removes repetitive tape orchestration from custom numerical functions
without adding a competing differentiation engine. It supports typed recorded
functions on the CPU. `execution.Context.value_and_grad` and `Context.grad` accept the same
rank-two Float32 recording callback on CPU and GPU. The GPU tape records
resident input shapes without staging their host values, and the existing
matrix-program compiler emits only the selected input's pullback. The
resident binding path retains existing published device buffers with
`gpu.ready`, and binds concrete callback constants and masks explicitly.
A disconnected input receives an independently owned zero derivative. Both
objective and derivative remain in the selected storage until observed.
Whole sum uses a row-major reshape and ordered axis reduction at the default
zero sum-block policy, with an expanded scalar pullback. Explicit blocked
matrix-program reductions retain their opt-in grouping contract.

Compiler-generated scalar recording is extended by [0438](0438-scalar-recording-uses-verified-mir-and-the-gradient-tape.md).
General ordinary matrix functions,
mixed-rank input collections, indexed and labeled resident callbacks, and
persistent function-level gradient plans are further extensions. The existing explicit tape and device
matrix-program APIs remain available.

## Alternatives considered

A second reverse-mode engine would duplicate the established numerical rules.
An implicit gradient target would make multi-input functions ambiguous.
An independent scalar result and an owned selected gradient avoid exposing
recording node identities or tying result lifetime to the input or tape.
