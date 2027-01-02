# 454. Structural models derive canonical parameter paths

Status: Accepted, 2026-12-21. Extends
[0382](0382-model-parameters-outlive-graph-recordings.md),
[0477](0477-module-specifications-build-owned-trainers.md) and
[0449](0449-structural-product-type-folds-answer-associated-types.md). Extended by
[0457](0457-reuse-structural-parameter-name-storage.md).

## Context

A model specification already owns its declared layer configuration and
builds a model with an associated static type. Explicit composition required
the author to spell both the nested type and the parameter name of each
layer. A structural type and value fold now permits those facts to follow
from declared fields and their order. Existing saved names and explicit
parameter registrations must remain usable.

## Decision

Derive `nn.ModuleSpec` for a nonempty record of specifications. Its associated
`Built` type folds the fields' built types using `nn.Sequential`. Each
adjacent module must satisfy the same feature equality required by the
composition constructor. This extends the value-construction guarantee in
0477 to explicitly named and structurally generated types. Homogeneous stacks
accept a borrowed collection of shape-preserving specifications and use the
collection's index as the child name. An empty stack is an identity module.

An unnamed layer uses its enclosing structural field path. A sole unnamed
root uses `0`; a binary sequence uses children `0` and `1`, including at the
root. Explicit canonical layer names remain valid. Registration and
initialization streams follow declaration order. Nested registration scopes
are restored along fallible returns. A failed build through `build_module`
removes newly appended aliases,
canonical entries and weights and restores the caller's initialization stream.
Changing anonymous composition or field names may change checkpoint paths;
explicit canonical names preserve compatibility where a model evolves.
The public existing-weight publication operations refuse during construction.
Custom specifications receive an opaque, linear `ParameterScope` with a
borrowed lifetime. It holds the registry privately and exposes only
registration, tying, handle lookup and nested builds. `ParameterBuilder.scoped`
uses the same ownership boundary for the builder and its initialization
source. Neither capability satisfies `Owned`, and callbacks cannot retain the
scope in another argument or return it. Each owner is restored before a
callback outcome can propagate.

Canonical handles include the slot, name, shape and optimizer group. Direct
alias registration and authoritative value observation validate that schema.
Equivalent restored registries can use the same schema-qualified handles.
One canonical parameter continues to own its weight, adjoint and optimizer
state. A tied layer explicitly supplies the handle rather than registering
another weight or discovering sharing from equal values. Legacy parameter
names and checkpoint layouts remain explicit at the compatibility boundary.

Model layers expose read-only handles for their actual parameters. Snapshot
consumers can retrieve authoritative values through those handles and convert
to their external schema without repeating the registration names. A packed
attention projection does not pretend to expose three separately owned
projection handles.

## Consequences

The same structural model declaration establishes static adjacent geometry,
registration order, hierarchical names and the concrete model type. A custom
routed model can implement `ModuleSpec` directly. The scope operations incur
construction work including the owned paths for binary sequence children and
unnamed layers. There is no additional per-update traversal. Qualification must
measure setup and sustained execution separately and cover failed construction,
exact alias identity, legacy archives, and the existing ownership guarantees.
