# Target cost-query helper

This LLVM21.1.8 component provides target cost queries for admitted numerical
regions. It neither proves semantic legality nor constructs vector code.
The Nix development shell builds it against the matching LLVM library, and
`zig build` installs `linea-target-plan` beside `linea`. Its private protocol
binds the queried target, iteration extent and operation descriptions to the
returned cost candidates.

## Build and focused checks

Inside the pinned Nix shell, use an installed LLVM21.1.8 `llvm-config`:

```sh
bash tools/target-plan/check.sh .scratch/target-plan-helper \
  target-plan-check-1 /path/to/llvm-config
```

The shell harness links the installed shared LLVM library; it does not build LLVM
or run Zig. It builds native C++ protocol and cost-state tests. Choose a new name
for each attempt: existing executables are preserved. It records exact compiler
argv, source/harness/compiler/config/library hashes, helper build identity,
executable hashes, build/test logs and all child inputs/outputs, including both
CC-probed target tuples. Cross-target tests compile a fixed C probe to LLVM text;
they do not execute target code or establish hardware performance. Set CXX and CC
to absolute pinned tools when invoking outside the development shell. No Python
is required or used. Earlier Python-driven results are historical evidence only.

The caller must provide exactly the production CC-probed triple, data layout,
CPU and feature string. No host detection, architecture-name width table or
fallback hardware width exists in the helper. It validates target/CPU/feature
names against LLVM's registered targets and checks the supplied data layout.
Explicit null optional target fields remain null; LLVM target defaults are used
without consulting the host. Deployment must pair the helper with the supported
production compiler/toolchain; cost estimates do not certify two arbitrary LLVM
versions have identical defaults.

## Protocol 3, selection policy 1

Protocol 3 requires `scalar_affine` in every candidate and carries the
split-vector request and adjacent-store cost operation. The compiler and helper
require matching protocol versions. The helper build identity fingerprints cost
results for caching. It cannot substitute for the wire version when locating
a helper on `PATH`. A mismatched pair requires refreshing both tools with
`nix develop -c zig build` from the current checkout.

One stdin JSON object produces one stdout JSON object. Unknown object fields,
wrong versions, invalid IDs/dependencies/types and malformed alignments are
protocol errors. Region and operation IDs are unsigned32 opaque caller keys.
Dependencies must reference preceding operations in the same region. This is a
cost dependency graph with implicit external inputs, not a verified SSA program:
operand arity, predicate/value typing, memory independence, bounds, alignment
truth, effects, arithmetic checks and refusal source paths remain caller duties.

```json
{
  "protocol": 3,
  "policy": 1,
  "request_digest": "opaque-caller-proof-fingerprint",
  "target": {"triple": "...", "layout": "...", "cpu": null, "features": null},
  "regions": [{"id": 7, "count": 65536, "ops": [
    {"id": 1, "op": "load", "kind": "float", "bits": 32, "alignment": 4, "deps": []},
    {"id": 2, "op": "add", "kind": "float", "bits": 32, "deps": [1]}
  ]}]
}
```

Each region can describe different scalar types and widths. Costs cover
arithmetic, comparisons, select, broadcast, numeric casts, and address-space0
load/store, masked gathers and scatters with supplied power-of-two alignment.
The caller can describe a verified unmasked strided operation as
`affine_load` or `affine_store`. A candidate reports `scalar_affine` when
none of those operations has a legal native gather or scatter. In that case
the helper costs the scalar lane loads and stores plus their vector
inserts or extracts. `affine_store_pair` represents two verified adjacent
floating-point fields. Scalar-affine packets cost a shuffle and a grouped
store per row. Other plans cost the two individual stores.
Irregular or masked accesses retain the variable-mask
cost query. Cast requests specify the
source width and the destination type. Integer operations describe already
expanded primitive work. Other masked memory operations, reductions, effects,
calls and scalable planning have no direct query. Unknown
operation names produce a region refusal with the first blocking operation ID.
The caller must not omit unsupported work or reinterpret refusal as permission
for a requested scalar full-width fallback.

Each region supplies its exact unsigned64 iteration count. The helper asks the
target's fixed register width, then enumerates powers of two from the minimum
multi-lane VF2 through the smaller of the count and register-bits/element-bits.
The normal element width is the widest operand. For admitted straight-line
loops over contiguous streams with different element widths, the driver can
set `split_wider_vectors` to `true`. The width cap can then rise to the lanes
that fit the narrowest memory element, up to twice the normal cap. LLVM costs
the operations at each full logical width and may legalize wider values into
multiple native registers. The emitter still checks the entire logical packet
before committing any of its stores and replays from its first lane if needed.
These are bounded candidates, not a claim of globally optimal widths. Each candidate costs
the entire submitted operation list using TTI reciprocal-throughput queries.
The selected valid candidate minimizes vector-cost/VF; ties keep the smaller VF.
The scalar cost is reported but never used to choose scalar execution merely for
profitability. No candidates, or only invalid vector costs, produce a refusal.
Counts zero and one have no multi-lane candidates; the caller retains the
language's empty-work and single-element legalization rules. A nontrivial extent
cannot receive a plan whose width would make all execution scalar cleanup.

IF is exactly1 in policy1. The target's maximum interleave is reported per
candidate; it is not an optimum. Each candidate also reports whether LLVM estimates an
unsigned maximum cheaper than bitwise OR for 32-bit and 64-bit active-lane
reductions at that width. The paired emitter uses this preference only for a
nonzero test, where both reductions answer the same question. Scheduled latency and register pressure are
explicitly `unknown`, so no estimate of latency hiding is fabricated. Extent
bounds the candidate set; loop-control and tail costs are not modeled. Scalar
cleanup is a required consumer strategy; its work is not included in the reported body-throughput cost. The
backend still has to preserve exact tails and use the selected plan explicitly.

A successful batch has `status: ok`, echoes the digest and target tuple, reports
SHA256 `target_identity`, `helper_build_id`, `llvm_version`,
`semantic_legality_certified: false`, fixed register bits and region outcomes.
Each plan reports `{minimum_lanes, scalable:false}`, IF, scalar/vector costs and
all candidates. `scalable` is reserved; no scalable execution support is claimed.
A cost is `{status: valid, value: integer}` or `{status: invalid}`. Unqueried
latency/pressure are `{status: unknown, reason: ...}`. Costs are LLVM target-cost
units, not measured cycles. The helper does not certify operation legality,
native register allocation, safe legalization or a speedup.

Exit0 means a valid batch, possibly containing region refusals. Exit2 is a
protocol error, exit3 a target-description error, and exit4 an input/tool error.
Refusals and error statuses carry stable reasons. Allocation exhaustion is not
yet translated to a structured response; process failure is a tooling failure.
No source-level refusal diagnostic should be inferred from a crashed tool.

## Integration responsibilities

The eventual driver must validate response version/digest, all returned IDs and
candidate membership, and retain owned typed plans. Map the blocking operation
back to the verified MIR FunctionId/InstId and retained transitive call path.
Only the semantic producer can distinguish genuine dependence from unsupported
lowering. Never infer it from cost or source/library names.

Keep authored/source MLIR width-independent. A target-prepared artifact must
contain explicit vector SSA independently of loop/SLP vectorizers. Public array
TypeId, layout, scalar ABI and ownership stay unchanged.

Distribution must install the helper and matching LLVM runtime closure. Add its
resolved executable and LLVM/build/protocol/policy identities to tool/cache
stamps, alongside the complete production target tuple and relevant verified
body/proof digest. Checked-library semantic caching remains target-independent.
Cost estimates remain separate from semantic admission and vector construction.
