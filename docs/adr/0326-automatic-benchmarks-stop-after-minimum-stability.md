# 0326. Automatic benchmarks stop after minimum stability

**Status:** Accepted; extends 0319; supersedes 0319 (calibration/warmup exclusion only for partial automatic limit results).

## Context

Three calibration probes followed by nine measured rounds can stop before a
cold workload settles. A slow operation may correctly need one invocation per
batch, but nine such batches give little evidence of minimum stability. Fixed
comparison schedules in examples hide the library default instead of fixing it.

## Decision

Default automatic sampling waits one second after the latest strictly lower
minimum batch time. Equal readings do not restart this quiet window. A separate
one-millisecond batch target may grow repetitions, capped at 1,048,576; changed
repetitions discard all earlier retained samples so statistics remain uniform.

Automatic defaults also impose thirty seconds overall and 10,000 completed
trials, including calibration and warmup. These budgets never restart on batch
changes. Validated `Automatic` options use positive Duration limits and a finite
trial cap whose maximum invocation product fits UInt64. Limits are observed
between completed batches, without interrupting a callback or batch.

`Completion` distinguishes fixed schedules, minimum stability, overall time,
trial and clock limits. Limits return a valid measurement marked NOT stabilized.
A limit retains the just-completed provisional batch when needed, including on
the first trial; it never summarizes an empty vector. A backwards clock, or a
clock with no elapsed progress before the finite trial cap, is a clock limit.

Reports preserve shared adaptive units and distinguish uniformly measured
iterations from all completed invocations, including discarded work. Explicit
Schedule counts and callback error/ownership contracts are unchanged.

## Consequences

One repetition per batch can still yield hundreds of measured invocations.
A continuing downward trend may hit a limit rather than pretend stabilization.
Long callbacks can exceed the overall target before the next policy check.
The sample buffer is bounded by the validated trial cap. No mutable global
sampler or example-specific schedule is needed.

## Alternatives considered

Fixed nine rounds and three cold probes provide no minimum-stability evidence.
Universally larger batches change expensive workloads without addressing cold
startup. Restarting overall limits after growth can fail to terminate. Combining
samples from different repetition counts makes raw distribution statistics
incomparable. Dropping every provisional batch on a first-trial limit cannot
return a valid Measurement.
