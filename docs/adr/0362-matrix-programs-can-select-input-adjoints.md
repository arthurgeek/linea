# 362. Matrix programs can select input adjoints

Status: Accepted, 2026-12-18.

## Context

A reusable matrix program can have fixed input bindings as well as trainable
inputs. Its forward graph needs both kinds of value. The derivative of a
constant input may involve an expensive broadcast reduction or contraction
that the caller never observes. Retiring the result after computing it still
pays those numerical and device execution costs.

## Decision

`GradientTape[Float32, 2].matrix_program_for_inputs(output, requested)`
compiles the same forward dependencies and binding order as `matrix_program`.
The requested IDs must name original input nodes within the recording up to
the output. Duplicate requests are idempotent. A reverse operation is needed
only when its result lies on a differentiable path to a requested input.
A detach terminates the path. Binary, concatenation and matrix-product
pullbacks independently omit each unneeded operand adjoint.

The retained derivative computations preserve their original arithmetic and
accumulation order. Nonrequested input adjoints are absent from the compiled
program. An empty request emits forward evaluation and retains the established
seed binding contract. `matrix_program(output)` continues to compile the
complete reverse program.

Layer normalization and cross-entropy retain saved backward state only for
active reverse paths, as in the complete program. The selected form uses the
same execution and checkpoint mechanisms as the complete program.

## Consequences

The planner uses one forward traversal over the reachable tape nodes to
identify descendants of the requested leaves. It allocates metadata
proportional to the recording. The resident executor needs no new operation
or special model-specific lowering. A caller must explicitly request every
input adjoint it intends to observe. Fixed values remain available to all
requested pullbacks.

## Alternatives considered

Discarding unused derivative slots after executing their operations reduces
live storage but still spends time computing the values. Rewriting attention
with a model-specific constant-scale backward routine would avoid one costly
operation while duplicating general differentiation logic. Remapping the
already-compiled reverse program would need to preserve hidden normalization
state dependencies and rewrite all output references. Selecting paths before
emission avoids that reconstruction.
