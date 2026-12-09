# Growable SoA Representation Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Establish checked column geometry and verified physical transport for qualified growable collection descriptors.

**Architecture:** Share the fixed-array column placement rules with runtime-capacity layouts. Keep each concrete collection representation and its enclosing aggregate or callable layout independent of the logical type and execution request.

**Tech Stack:** Zig 0.16.0, Linea, Nix, MIR and MLIR.

**Spec:** [Growable SoA design](../specs/2026-12-08-growable-soa-design.md).

## Global constraints

- Preserve the fixed-array contract and ordinary Vec, Slice and View ABI.
- Qualify existing collection types by resolved library declaration identity.
- Require a settled physical representation at every admitted storage boundary.
- Leave runtime dispatch, hidden relayout and temporary row loans outside the representation machinery.
- Borrowing, owning collection operations, explicit relayout, raw ownership transfer, SIMD and GPU integration keep the remaining milestones and exit evidence in the spec.

## Review focus

- An empty column with a stricter alignment still sets the next placement and final alignment.
- Capacity can exceed the fixed-layout offset width while still fitting a runtime allocation's extent.
- An equal-sized descriptor with the wrong physical kind fails compatibility and verification.
- Match, unwrap, a generic forwarder and a fixed indirect signature preserve the affected payload and return-buffer representation.
- Contextual construction applies to resolved collection construction and diagnoses an ordinary user function assigned directly to a columnar place.

## Task 1. Checked placement for fixed and runtime column extents

**Files:** `src/support/column_layout.zig`, `src/sema/types.zig`, `docs/architecture.md`.

**Interface:** `Placement` consumes capacity and a byte limit as `u64`. `append(size: u32, alignment: u32)` returns a column's offset and stride or refuses placement. `extent()` returns the final padded size and aggregate alignment or refuses tail padding. Fixed placement uses `Layout.max_size`.

- [x] Add a test with capacity three and fields `(1, 1)`, `(0, 8)`, `(4, 4)`. Expect offsets 0, 8 and 8, strides 1, 0 and 4, and extent 24 aligned to 8. Expect refusal when multiplication, inter-column alignment rounding, final alignment rounding, or the supplied limit would fail. Verify a failed append preserves the previous placement.
- [x] Run `zig test src/support/column_layout.zig` and observe the missing placement implementation.
- [x] Implement placement and replace the fixed-array field accumulation with the shared authority. Leave target field sizes, strides and alignment sourced from the type layout.
- [x] Run the direct placement tests and the existing fixed-column layout tests under the pinned toolchain. Check formatting. Commit the tested change.
- [x] Expose the same target row geometry at a supplied growable capacity and backing-byte limit. Check that the fixed and growable layouts agree at capacity two and that a capacity of `2^32` succeeds only under a suitable backing limit.
- [x] Return the checked offsets, strides and element representations of the runtime-sized columns from the same placement calculation. Test a nested qualified column whose offset exceeds `UInt32.max`.

## Task 2. Resolve collection qualification sites and contextual construction

**Files:** `src/parser/parser.zig`, `src/sema/intrinsics.zig`, `src/sema/typecheck.zig`, `src/sema/instantiate.zig`, formatter and Tree-sitter tests.

**Interface:** Resolve the qualified application to the prelude's actual Vec, Slice or View identity and retain the concrete row and allocator type arguments. Contextual formation by `Vec.new` and `new_in` publishes the selected descriptor. Keep dynamic collection syntax gated until that fact can reach verified MIR.

- [x] Add frontend cases for both annotation orders, qualified collection syntax, and a lookalike user type whose qualifier must survive to a diagnostic. Run them before and after implementing syntax retention and the typing gate.
- [x] Verify formatter and editor qualification handling. Commit without enabling any unresolved physical ABI.
- [x] Test resolved collection identities, a user-defined lookalike, invalid scalar rows, and a record row that reaches the representation gate. Resolve the actual collection and row argument before qualification checks.
- [x] Type resolved calls in a directly qualified local against the written row and allocator. Identify `Vec.new` and `Vec.new_in` as contextual candidates and diagnose the ordinary user-defined result in the constructor transcript.
- [x] Verify empty descriptor formation for both canonical constructor identities. Check `Vec.new_in` with a borrowed arena allocator through emitted MLIR. The source qualification gate stays in place while ownership and settlement operations are implemented.
- [x] Connect local and return annotations to verified physical formation. Run both canonical constructors from qualified returns and bindings, then populate and settle the returned vectors. Refuse ordinary results at a qualified destination.

## Task 3. Carry collection representations into aggregate and callable ABI

**Files:** `src/support/column_layout.zig`, `src/sema/types.zig`, `src/sema/instantiate.zig`, `src/mir/mir.zig`, `src/mir/lower.zig`, `src/mir/verify.zig`, `src/mir/dump.zig`, `src/backend/mlir.zig`.

**Interface:** Extend settled storage descriptors to represent a collection's ordinary or columnar ABI and the affected paths in enclosing aggregates. Publish them at reachable instance inputs and outputs. Lowering and verification consume the same descriptor for locals, transfers, payload paths and callable signatures.

- [x] Share row-window arithmetic with fixed-column verification. Check live length against capacity, preserve absolute origins through narrowing, and reject windows that reach only spare capacity.
- [x] Share checked column byte-window arithmetic with fixed range verification. Bound the full column by its allocation and then derive the selected subrange's byte offset and extent.
- [x] Define the target layout and physical identity of the borrowed row descriptor. Verify that its layout is incompatible with ordinary storage of the same size and that MIR rejects descriptors until a verified formation path exists.
- [x] Preserve the canonical collection declarations across finished and reopened type pools. Use their identity to check which logical types can carry the borrowed descriptor.
- [x] Use one checked layout query in MIR and lowering for the canonical collection kind and settled row capabilities. Verify that primitive, linear and dependency-carrying rows cannot use a growable columnar layout, including after reopening the type pool.
- [x] Give columnar `Vec` a distinct storage identity while using the library header's physical layout, including allocator-specific size and alignment. Keep descriptor formation gated until its construction and provenance rules are available.
- [x] Include the storage mode as well as the formal ordinal in callable instance keys and symbols. Keep SIMD requests independent and preserve the existing fixed-array spelling.
- [x] Preserve owned and borrowed columnar modes as distinct facts through storage settlement. Publish a mode only when all known origins agree and no origin remains unresolved.
- [x] Compute direct parameter and return conventions from the selected physical storage in lowering and MIR. Keep indirect calls on the ordinary signature ABI until representation-bearing callable signatures are supported.
- [x] Cover every non-ordinary storage mode at code-pointer and raw-address boundaries. Refuse ordinary field projections into growable descriptors until their own projection rules are verified.
- [x] Verify direct managed-address forwarding of canonical columnar vector and range parameters. Reject a mismatched callee parameter and refuse the specialized convention at external boundaries. Descriptor formation remains gated.
- [x] Verify that direct callable results can forward an existing observation of a columnar vector or range. Refuse a mismatched result, a return that loses the layout, or exposure at an external boundary. Owned descriptor results still need verified formation and transfer.
- [x] Compute the physical layouts of canonical Option and Result values with columnar success payloads, including the payload offset and the ordinary failure variant's contribution to the extent. Preserve their declaration identities across reopened pools.
- [x] Share the payload placement query between MIR lowering and verification. Allow named projections from canonical sum addresses, and reject erased qualification, incorrect offsets, and unnamed displacements.
- [x] Verify construction and direct-call return of a canonical Result from an existing checked collection descriptor. Treat the discriminant as an ordinary word, and require compatible physical layouts for the payload transfer and result buffer.
- [x] Verify that both Option alternatives use the qualified result buffer. None carries no payload. Some carries a layout-checked collection descriptor.
- [x] Verify owned Vec payload transport through known calls, matching, `?`, `let … else` and explicit early failure returns. Refuse an incompatible `else` fallback and a columnar payload written into an ordinary failure slot.
- [ ] Add MIR cases for equal-sized incompatible descriptors, generic identity, `Some` and `None`, successful and refused `Result` payloads, qualified record field offsets after substitution, and matching/mismatching indirect signatures. Add adversarial mutation checks for an ordinary result substituted at a columnar ABI.
- [x] Add a `dump-mir` command transcript for ordinary, storage-only, execution-only and combined fixed-array cases. Show settled storage on parameters, local slots and results and show SIMD requests where MIR records them. Inherited facts appear even when the callee wrote no qualifiers.
- [x] Verify that MIR inspection shows settled growable layouts on parameters, results, descriptor moves and direct call results using checked vector and range descriptors.
- [ ] Extend MIR inspection coverage to source-level growable formations and to their execution requests as those paths reach lowering.
- [ ] Run the focused MIR tests, then implement canonical settlement, layout, reachability and ABI verification. Extend emission only for verified descriptors.
- [ ] Run the focused MIR and representation tests, including unchanged ordinary callables and arrays. Enable the supported formation paths and commit. Continue with the numbered storage, borrowing, interoperability and qualification milestones in the spec.

## Native GPU evidence

On arm64 macOS with an Apple M1 Pro, the standard-library test
`projected uploads hold device inputs through pending zip settlement` passed
with skips denied. It checks a narrowed slice and the complete live vector,
releases the host owner before waiting, and compares every downloaded value.
It covers an empty range, abandoning a second queued job after releasing
the same host vector, and refusal of a function that forwards its complete row.
The `examples/growable_soa.lin` test passed with skips denied on the same
device. It compares each narrowed device result with the ordinary function
on the CPU and verifies that a submission from a writable split snapshots
that side's original field values. Physical GPU execution on other hardware
remains unverified.

## Informative throughput measurement

Run `linea bench -O3 examples/growable_soa.lin` in the development shell.
The AoS and SoA cases update one Float32 field across 16,384 live rows
through the same ordinary function. Setup and allocation occur outside the
timed body. The update alternates multiplication by 0.5 and 2.0.

On the Apple M1 Pro with LLVM 21.1.8, the example measured 6.834 µs per
AoS update and 1.297 µs per SoA update. The same traversal in two earlier
runs measured 6.846–6.879 µs for AoS and 1.300–1.307 µs for SoA. These
measurements describe the single-field workload on that machine.
