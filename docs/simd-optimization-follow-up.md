# SIMD optimization follow-up

Compare the Mandelbrot parallel CPU and SIMD benchmarks to measure the
effect of requesting SIMD on the same frame and worker pool. Repeat runs on an idle
machine and record the compiler revision, CPU, GPU, driver, operating system,
and sample distributions before publishing speedups.

## Numerical representation

- Track where floating-point results can be observed as bits. Defer or remove
  NaN canonicalization where a proof covers all intervening operations,
  comparisons and joins. At a bit cast, externally observable store, opaque
  call or other representation-sensitive use, preserve the specified bits.
  A path that executes zero operations must preserve the original payload.
- Recover uniform loop-carried state when the initial value, update and update
  schedule agree across participating lanes. Preserve the values recorded on
  each exit. An integer replacement for a floating-point counter requires proof
  of exact representation, arithmetic and conversion at every step.
- Apply these proofs to the ordinary, SIMD and device lowerings where the same
  facts hold. Preserve rounding, signed zero, subnormals, arithmetic order and
  any observable floating-point exception behavior. Evaluate native GPU
  operations only where device capabilities establish the required behavior.
  Retain the software arithmetic as the cross-device reference.

## Speculation and scheduling

- Record numerical traps and speculative exhaustion independently. Derive
  conservative step bounds from verified loop state and control flow, including
  the terminal condition and transitive calls. Remove budget checks only when
  the proof accounts for all work reachable with the available packet budget.
  Keep staged publication and scalar replay wherever a source failure or
  exhaustion remains possible.
- Evaluate backend-assisted interleaving and unroll-and-jam using target
  legality, operation costs and register pressure. Preserve each packet's
  independent exits and completed results. Measure lane utilization before
  evaluating more complex scheduling, including lane compaction.

## Storage and settlement

- Elide full-overwrite initialization and forward destinations when ownership,
  aliasing, initialization coverage and failure order are proved. Use the
  Mandelbrot renderer to track frame initialization and pixel writes without changing its source algorithm.
- Derive whether element release can have observable effects through the actual
  release implementation. A collection with proven trivial element release can
  skip the per-element traversal when its verified storage invariants imply the
  skipped checks. The backing allocation still requires disposal. Verify reverse
  release order for elements with effects and retain the traversal for unknown
  release implementations.

## Qualification

Compare native results against the ordinary implementation with LLVM's
automatic vectorizers disabled. Cover raw floating-point edge cases, empty and
tail packets, early exits, ordered failures, borrowed overlap, and both trivial
and effectful destruction. Inspect optimized IR or assembly to confirm each
transformation and measure its effect on the relevant workloads.
