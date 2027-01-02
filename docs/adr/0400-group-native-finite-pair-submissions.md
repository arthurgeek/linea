# 400. Group native finite pair submissions

Status: Accepted, 2026-12-20. Extends the resident finite check contract.

## Context

A resident AdamW update checks each proposed weight and both moments
before publication. The native finite collection uses an integer flag
that can only transition from finite to nonfinite. V7b previously
submitted each contributing pair separately, consuming 74 command
buffers per update for the finite collection.

## Decision

Collect up to eight retained input pairs in one native Metal command.
Each pair runs the existing exact exponent-field predicate and sets the
same resident flag. The group has a bounded descriptor array. Validate
every input's device, shape, alias restrictions and producer generation
before attaching the submission. Retain the input buffers and producer
completions until the accepted command retires. A rejected submission
leaves its input owners with the caller. Dependency failures propagate
through the completion even when the group's own command succeeds.

Flush a full group immediately and flush the final partial group before
returning the finite observation. Unsupported grouped submissions use
individual pair submission. No host readback is introduced between pairs.
The final observation remains dependent on every contribution; optimizer
publication remains conditional on successful finite checks.

## Evidence

The native physical fixture checks 152 logical stages across 24 distinct
finite commands, including full and partial groups. The portable and
software Float32 paths agree. The trace verifier validates the expected
stage and command identities. The 644-case runtime fault suite exercises
pending producers, stale later generations, rejected recording, later
producer failure and device loss.

CPU-only build and execution also pass. Five alternating V7b short
pairs on physical Metal/MPS measure 24.4995 ms/update versus 14.85432275
ms for PyTorch (paired median 1.655091, range 1.620634–1.662965). Five
alternating direct predecessor comparisons give a median ratio of
0.941499. All 114 saved parameter and optimizer records after 14 updates
match the predecessor bitwise; the short PyTorch numerical comparison
passes. The trace retains all 1,022 finite accumulation stages, encoded
into 126 eight-stage commands and 14 singleton commands. Native MPS
admits 1,386 products with zero drops. Total command count falls from
589 to 526 per update. Median exclusive idle falls from 6.775023 to
5.3864465 ms. The sustained performance gate remains open.
