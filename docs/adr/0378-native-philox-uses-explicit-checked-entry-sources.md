# 378. Native Philox uses explicit checked entry sources

Status: Accepted, 2026-12-19. Extends [ADR 0369](0369-gpu-execution-selects-a-device-provider.md).

## Context

The portable GPU Philox implementation emits four unsigned words per
invocation. Native Metal previously optimized the translated source by
recognizing the spelling of a general extended-multiply helper and a loop.
An unrelated translator formatting change could silently remove the
inlining or unrolling that the measured random kernels rely on.

## Decision

The native uniform and dropout-mask entries use a shared explicit Metal
Philox recurrence with unsigned wrapping products and `mulhi`. The ten
rounds have an explicit full-unroll directive. The two wrappers preserve
the portable operation's distinct push layouts and the common storage
binding. The build still selects and validates the portable SPIR-V entry
and reflects the native signature against its logical resource identities
before embedding the native source. All other shader entries continue
through the existing translation path.

The native recurrence keeps the same seed and counter words, carry,
stream, lane skip, partial block and grid linearization. Uniform words
are widened from the upper 24 integer bits and scaled by 2^-24 exactly.
Dropout compares those same integer bits with the resolved threshold and
writes the selected multiplier's bits. Separate round order, offset and
mask semantics remain part of the portable contract.

## Consequences

The native shader identity and source are directly inspectable and no
longer depend on generated text transformations. The portable path remains
available to Vulkan and other existing callers. Physical qualification
compares complete uniform and dropout outputs, including high counters,
partial blocks, threshold boundaries and multidimensional dispatches.
