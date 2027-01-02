# 438. Scalar recording uses verified MIR and the gradient tape

Status: Accepted, 2026-12-20. Extends
[0436](0436-function-gradients-select-recorded-inputs.md).

## Context

A typed recording callback can express a scalar or tensor objective, but an
ordinary scalar arithmetic function already has a checked representation in
MIR. Requiring the caller to express the same additions and products again
through tape operations obscures the mathematical objective. The backend
already collects address-taken functions for typed callable admission and has
shared named-slot and control-flow analyses.

## Decision

For a reached private standard-library scalar recording selector, the host
backend extracts a bounded forward-only descriptor from the verified MIR of
eligible unary homogeneous Float32 or Float64 functions. It uses the shared
address-taken function enumeration, local-value reaching definitions, control
flow and existing constant-bit encoding. Each accepted body follows one
acyclic unconditional return chain of scalar value operations. Constants,
sign negation, addition, subtraction, multiplication and division are admitted.
Negation preserves the scalar sign-bit contract. Float64 exponential, natural
logarithm and square root use their existing tape rules; a direct call to an
exact verified read-only intrinsic wrapper is recognized structurally using the
same ordinary callable ABI admission as scalar selection. Logarithm and square
root pullbacks require finite positive inputs. Exponential follows its native
IEEE result and existing tape rule. Branches, cycles, other calls, effects,
unsupported storage or operations are refused. No source callable executes
in order to discover its recording, and the compiler introduces no derivative
arithmetic.

The descriptor contains input node zero, the output node and constant, unary
and binary operations referencing prior nodes. The selected function address is checked
by the same typed callable ABI contract on CPU-only and GPU-enabled builds.
A private compiler-owned typed selector returns an immutable word after an
unsigned bound check. No unmanaged pointer or mutable descriptor is exposed
through the standard library. A descriptor count of zero reports
`GradientError.UnsupportedDerivative`. The frontend verifies the generic
selector signature and the MIR verifier confirms the concrete signature.
The host backend emits this metadata independently of GPU image availability.

`tensor.scalar_value_and_grad` interprets this forward recording through the
existing rank-zero GradientTape, including the exact input and constant bits,
and obtains its scalar primal and input pullback. `scalar_grad` returns the
selected derivative. The tape retains its numerical policy and existing
allocation and adjoint accumulation semantics. Repeated input references
contribute to the same derivative.

## Consequences

Both scalar widths can differentiate a supported ordinary function using the
same reverse-mode implementation. Unsupported functions fail before any
side effect or unsupported body executes. The descriptor is emitted only when
the private selector is reachable. Scratch analysis is bounded by the body
being inspected, and no second IR or autodiff engine is introduced. The
initial lookup checks the callable identity for each requested word. A
persistent selected descriptor and general ordinary tensor/device recording
remain further work; this CPU scalar interface alone is not a steady-state
training performance claim. The previous typed recording callback APIs remain
available for operations and custom derivatives beyond this admitted subset.

## Alternatives considered

Source rewriting would have to repeat settled type, evaluation and local
binding decisions. Symbolic differentiation in the compiler would duplicate
GradientTape rules and rounding behavior. Executing a callable to discover
its operations could execute effects or arbitrary control flow. Passing raw
addresses through the library would weaken the existing ownership boundary.
Verified forward-only data and a checked typed lookup reuse the existing
compiler analyses and numerical derivative engine.
