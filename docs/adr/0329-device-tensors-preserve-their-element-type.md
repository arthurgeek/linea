# 329. Device tensors preserve their element type

Status: Accepted. Extends [0309](0309-tensors-separate-storage-from-numerical-operations.md),
[0310](0310-device-admission-is-sealed-from-public-callables.md) and
[0322](0322-device-allocation-domains-retain-arena-observations.md).
Extended by [0332](0332-deferred-device-pipelines-have-one-submission-boundary.md),
[0333](0333-device-tensors-admit-64-bit-integers.md),
[0344](0344-row-gathers-stage-checked-host-indices.md) and
[0354](0354-resident-boolean-tensors-use-device-words.md)
Extended by [0473](0473-typed-elementwise-operations-share-storage-polymorphic-entry-points.md).

## Context

An elementwise computation may change the type of its result. Until now that
required a separate word tensor, even though its ownership, dimensions and
transport followed the same rules as other device tensors.

## Decision

Device upload infers the element type, and typed resident storage carries that
element through tensor construction and typed download. A sealed element
contract fixes which types have admitted storage representations. Float32, Int32 and
UInt32 each occupy four initialized bytes, and Float64 occupies eight. Admission
independently checks each callable and operation. Unsupported operations report the same device capability
error as other refused callables.

The result type of a binary elementwise or Cartesian operation follows the
ordinary callable. A Cartesian result takes its row count from its second input
and column count from its first. The left input determines the output allocation
domain in both operations. Both paths adopt output through the checked tensor
constructor.

A caller can prepare an elementwise callable and complete it later. A prepared
pipeline observes both inputs and carries an admitted kernel identity. It
allocates no device storage. Completion consumes the plan, starts one
submission and returns a completed value or error. A named function or a
captureless lambda can call several ordinary functions in one invocation.
Admission checks the complete call graph. Intermediate values stay within
the invocation, and only the final result becomes a tensor element. Existing eager
operations combine preparation and completion at the original call boundary.

Selecting a reusable elementwise computation retains the admitted image
identity. Each binding creates a prepared pipeline with its own shape and
input observations.

An explicit matrix epilogue admits an ordinary unary callable for each
completed dot product, publishing only the mapped elements. Each dot
product keeps the same ordered rounding and canonical result as eager
matrix multiplication.

An explicit mapped reduction admits two ordinary callables at the same
reached call site. Each input is transformed where the ordered reduction
loads it. The seed and internal tree values participate in reduction
directly.

## Consequences

A device computation can produce a different representation without changing
the tensor abstraction or operation name. Each element admitted to the sealed
contract must make its initialized representation safe to transfer and must
supply only the callable selectors it supports.

A prepared pipeline retains the inputs until consumed or discarded. Its result
can continue to inhabit the left input's device arena. Ordinary host callers
still choose when to transfer the result.

## Alternatives considered

Separate operations and containers for each possible output type duplicate the
shape and lifetime rules. Automatically merging eager operations would remove
allocation, submission and failure boundaries that the callers may observe.

A generic expression method that takes a bare function as a runtime argument
has access to its signature and value. Two functions with that signature have
the same type, so the type cannot name the selected body. Generic brackets
accept types and UInt64 lengths. They cannot express a function-valued
parameter. Returning a lambda that captures the function argument requires
a closure environment, which the bare device callable does not carry.
A captureless lambda names its callees directly, so device admission can
follow the ordinary call graph.
