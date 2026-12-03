# 329. Device tensors preserve their element type

Status: Accepted. Extends [0309](0309-tensors-separate-storage-from-numerical-operations.md),
[0310](0310-device-admission-is-sealed-from-public-callables.md) and
[0322](0322-device-allocation-domains-retain-arena-observations.md).

## Context

An elementwise computation may change the type of its result. Until now that
required a separate word tensor, even though its ownership, dimensions and
transport followed the same rules as other device tensors.

## Decision

Device upload infers the element type, and typed resident storage carries that
element through tensor construction and typed download. A sealed element
contract fixes which types have admitted storage representations. Float32 and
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
submission and returns a completed value or error. Every admitted helper the
body calls executes within that submission. An expression combines typed
column and row inputs using independent static map and zip stages, then
supplies the composed function to ordinary device admission. Intermediate
stage values stay within the invocation. Existing eager operations combine preparation and completion at
the original call boundary.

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
