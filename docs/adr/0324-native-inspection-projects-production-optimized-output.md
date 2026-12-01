# 324. Native inspection projects production-optimized output

Status: Accepted — 2026-11-28. Extends
[0090](0090-the-backend-is-mlir-printed-rather-than-constructed.md) and
[0256](0256-run-and-test-compile-unoptimised-build-ships-optimised.md).

## Context

Readable inspection belongs in released compilers. A native dump that removes
library definitions before optimization answers a different question from what
`build` ships: inlining and constant propagation depend on the complete module.
The `.ll` file retained by `--keep` is the input to Clang, not its optimized
output. A native symbol can also disappear while its instructions survive in a
caller or a foreign entry adapter.

## Decision

Semantic inspection commands (`dump-expanded`, `dump-inferred`, `dump-mono`,
`dump-mir`, `dump-mlir`, `dump-llvm`, `dump-asm`) are available in every compiler
mode and grouped under `inspection` in help. Syntax-only token and AST dumps
remain Debug-only. Program inspection accepts a root path.

MIR and monomorphized-source views share retained source selection and compact
instance names; supporting type/static declarations remain. Their full renderer
entry points preserve compiler and conformance diagnostics.

Native inspection lowers and optimizes the complete production Linea module before
applying source selection. `dump-asm` uses production Clang assembly emission;
`dump-llvm` stops the same optimizer at LLVM text. Both default to the build's
optimization level, O2. Selection adds no preservation attributes, changes no
inlining choice and runs no alternative semantic pipeline. `emit-mlir` keeps
its complete backend artifact contract.

Source scope and declaration selection read retained expansion and MIR origins.
The backend exposes ephemeral native symbol bindings keyed by FunctionId,
sharing the emitter's symbol spelling and checked export/callback discovery.
Generated entry adapters remain associated with the body they call. Ownership
is never inferred from a symbol prefix or a module's written name.

The driver indexes native entity spans and actual references. A projection
retains selected bodies verbatim, including instructions originating in inlined
library code, and follows their referenced constants, aliases and native
support. Known omitted source bodies stay omitted from ordinary call edges;
an alias retains the actual definition it binds. Unknown function boundaries
fail explicitly rather than being reported as missing bodies.

A selected native symbol without a standalone function body is reported as
absent from that optimized artifact. The compiler does not guess whether it
was inlined, folded or removed. Surviving adapters are identified separately.
`--scope=all --detail=full` without a declaration filter prints the exact native
backend text. A projection is for reading and need not assemble or link alone.
Native commands expose no locations option until production location metadata
can support it without changing compilation.

## Consequences

Source selection cannot reduce compilation work. Native projections retain an
index linear in artifact entities and references, with no table of program
size allocated per function. Index keys and text live only for one inspection.
Referenced native data, including GPU image payloads, can remain large even in
compact projections; MLIR inspection's no-binary-payload rule is separate.
Extern declarations retain their canonical checked C binding, while separately
compiled C implementation bodies are not invented in the Linea module. Generated
providers attached to externs remain native support, not source-owned definitions.
The native syntax reader must track the pinned backend's output; unsupported
boundaries have a raw artifact escape hatch. Full raw output remains suitable
for independent backend verification and exact body comparisons.

## Alternatives considered

**Filter MIR before emission.** This changes optimizer inputs and can preserve
functions that production compilation removes.

**Print retained `.ll`.** It would label preoptimization input as optimized
LLVM output.

**Add `noinline`, debug attributes or a special optimizer pipeline.** This
would inspect another compilation instead of the shipped one.

**Keep all `std.` symbols out.** Symbol spelling is not source ownership, and
such filtering would also conceal library instructions inside user bodies.

**Explain every absent body as inlined.** Absence alone does not establish the
optimizer's reason. Only the presence fact is reported.
