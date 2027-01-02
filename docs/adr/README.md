# Architecture Decision Records

Each record captures one decision, the constraints that forced it, and the
alternatives that lost along with the technical reason they lost. That last
section is the point of the exercise: the decision itself is usually visible in
the code, while the reasoning that ruled out the obvious alternative is not.

## Conventions

Records are append-only. A decision that changes gets a **new** record marked
`Supersedes NNNN`, and the original is marked `Superseded by NNNN` and
otherwise left alone.

Supersession applies to decisions that were accepted and built against — where
a reader needs to know the code once worked differently. An option weighed and
discarded during design was never a decision; it belongs under *Alternatives
considered* in the record that rejected it.

The same boundary decides when a record may be corrected in place instead. A
clause describing behaviour nothing ever implemented is a design sketch, not a
decision that shaped code, so refining it is closer to fixing an error than to
rewriting history. Once a clause has shaped code, it is superseded rather than
edited. The test is not how old the record is — it is whether anything was
built against the specific clause being changed.

Format is Nygard-style: Status, Context, Decision, Consequences, Alternatives
considered. Consequences include the costs, not only the benefits.

Every record here describes the compiler as it stands, and a reader is entitled
to read it that way. The one exception is a record whose status begins
**Proposed**: it states a direction taken before the code exists, and says in its status which sentence of an existing
record it would change. A Proposed record states no `extends` or `supersedes`
relation, so the records it would change are not marked and stay true of the
compiler as it stands; building the form turns the status to Accepted and adds
the relations in the same change. Any other decision with no code behind it
is a design sketch: it belongs in the *Alternatives considered* of
whatever record eventually settles it. The test for whether something has
earned a record is whether a constraint forced it — an interesting question
nothing is blocked on is a question, and the place for one is *Open questions*
below.

## How we decide

Records governing how the architecture is allowed to grow.

| # | Decision | Status |
| --- | --- | --- |
| [0001](0001-staged-compiler-evolution.md) | Evolve the compiler in stages rather than building the final architecture | Accepted |
| [0011](0011-zig-is-inspiration-not-template.md) | Zig is an inspiration, not a template | Accepted |

## Language rules

Records about what Linea means, rather than how its compiler is built. They
constrain the compiler because it must implement them, but they would still be
true of a different implementation.

| # | Rule | Status |
| --- | --- | --- |
| [0013](0013-no-undefined-behaviour.md) | No operation has undefined behaviour | Accepted; extended by 0091, 0228 and 0249 |
| [0014](0014-unused-declarations-are-errors.md) | An unused declaration is an error | Accepted; extended by 0331 |
| [0331](0331-library-internal-exports-may-have-unloaded-callers.md) | Check internal declarations in their owning root | Accepted; extends 0014 |
| [0189](0189-a-names-case-is-part-of-its-kind.md) | A name's case is part of its kind | Accepted; extended by 0190 and 0307 |
| [0194](0194-an-alias-names-a-type-that-exists.md) | An alias names a type that exists | Accepted; extended by 0206, 0215 and 0336; path clause for a generic alias superseded by 0211 |
| [0211](0211-a-generic-alias-heads-a-path-and-the-call-settles-its-parameters.md) | A generic alias heads a path, and the call settles its parameters | Accepted; supersedes the path clause of 0194; extends 0206 |
| [0215](0215-a-type-parameter-may-default-its-argument.md) | A type parameter may default its argument | Accepted; supersedes 0206; extends 0098 and 0194; extended by 0217, 0219 and 0225 |
| [0217](0217-a-call-leaves-an-undetermined-parameter-to-its-types-default.md) | A call leaves an undetermined parameter to its type's default | Accepted; extends 0215; extended by 0219 |
| [0219](0219-a-function-type-parameter-and-its-parameter-may-default.md) | A function type parameter and its parameter may default | Accepted; extends 0077, 0215 and 0217; extended by 0225 |
| [0199](0199-tuple-syntax-denotes-a-positional-aggregate-with-a-prelude-identity.md) | Tuple syntax denotes a positional aggregate whose identity is a prelude declaration | Accepted; builds on 0060, 0129, 0151, 0179 and 0188; extended by 0200 and 0313; field spelling superseded by 0330 |
| [0330](0330-tuple-components-use-numeric-selectors.md) | Tuple components use numeric selectors | Accepted; supersedes the field spelling in 0199 |
| [0200](0200-a-tuples-arity-is-a-readability-policy-the-parser-enforces.md) | A tuple's arity is a readability policy the parser enforces | Accepted; extends 0199; extended by 0313 |
| [0201](0201-a-tuple-pattern-binds-by-position-and-does-not-nest.md) | A tuple pattern binds by position wherever a struct pattern binds by name, and does not nest | Accepted; extends 0129 and 0147; nesting clause and lending-walk place superseded by 0224; declaration-parameter clause superseded by 0242 |
| [0224](0224-a-pattern-nests-wherever-a-binder-stands.md) | A pattern nests wherever a binder stands | Accepted; supersedes the nesting clause and lending-walk place of 0201; extends 0129, 0147 and 0167; extended by 0242 |
| [0242](0242-a-parameter-may-carry-a-label-and-a-pattern.md) | A parameter may carry a label and a pattern | Accepted; supersedes the declaration-parameter clause of 0201; extends 0177 and 0224 |
| [0207](0207-linea-converts-nothing-implicitly.md) | Linea converts nothing implicitly | Accepted; extends 0018 and 0061 |
| [0208](0208-defer-let-binds-and-schedules-its-release.md) | `defer let` binds a value and schedules its release | Accepted; extends 0063 and narrows 0104's no-scheduling sentence to "never without a written `defer`" |
| [0203](0203-zip-and-skip-require-discardable-items-and-zip-is-left-biased.md) | `zip` and `skip` require the items they dispose of to be Discardable, and `zip` is left-biased | Accepted; extends 0192; extended by 0245 and 0418 |
| [0245](0245-iterator-adapters-are-lazy.md) | Iterator adapters are lazy, reversal needs a double-ended source, and only a terminal allocates | Accepted; extends 0192 and 0203; extended by 0418 |
| [0418](0418-checked-zip-validates-both-extents-before-drawing.md) | Checked zip validates both extents before drawing | Accepted; extends 0192, 0203 and 0245 |
| [0017](0017-failure-is-a-trap-or-a-value.md) | Failure is either a trap or a value, never both | Accepted; refined by 0106; extended by 0305 and 0325 |
| [0018](0018-the-integer-model.md) | Fixed-width integers, literals typed by context, conversions explicit | Accepted; extended by 0092, 0152, 0207 and 0226 |
| [0019](0019-entry-point-is-main-returning-u8.md) | A program is `fn main() -> u8` | Superseded by 0024 |
| [0020](0020-a-constant-expression-is-defined.md) | A constant expression is defined by the language, not discovered by a pass | Accepted; extended by 0059, 0078, 0083, 0127, 0140, 0146, 0157, 0311 and 0420 |
| [0058](0058-a-constant-declaration-is-a-binding-the-definition-covers.md) | A constant declaration is a binding the definition already covers | Superseded by 0059 |
| [0059](0059-one-table-answers-both-questions-about-a-constant-expression.md) | One table answers both questions about a constant expression | Accepted; supersedes 0058, extends 0020; extended by 0127, 0140, 0146 and 0420 |
| [0024](0024-a-program-is-a-list-of-declarations.md) | A program is a list of declarations | Accepted; supersedes 0019, extended by 0071 |
| [0025](0025-mutation-through-a-parameter-is-marked.md) | Mutation through a parameter is a convention, marked at the call | Accepted; exclusivity clause superseded by 0053; reference and ABI clauses superseded by 0123; extended by 0267 |
| [0040](0040-conditional-control-flow-has-one-form.md) | Conditional control flow has one form | Accepted |
| [0041](0041-a-newline-ends-a-statement.md) | A newline ends a statement, decided by the token before it | Superseded by 0196; refined by 0151, 0167 and 0190 |
| [0042](0042-nesting-is-bounded-by-a-stated-number.md) | Nesting is bounded by a stated number | Superseded by 0054 |
| [0043](0043-a-separator-that-answers-a-note-is-kept.md) | A separator that answers a note is kept | Accepted; refined by 0190 and 0202 |
| [0190](0190-a-variant-line-is-not-a-continuation.md) | A variant line is not a continuation | Accepted; refines 0041 and 0043; extends 0189; lowercase-selection clause superseded by 0196; refined by 0202 |
| [0196](0196-a-selection-line-continues-the-line-above.md) | A newline ends a statement, unless the next line selects from it | Accepted; supersedes 0041 and the lowercase-selection clause of 0190; refined by 0202 |
| [0202](0202-a-line-beginning-with-a-parenthesis-is-noted-only-as-an-empty-call.md) | A line beginning with `(` is noted only as an empty call | Accepted; refines 0043, 0190 and 0196 |
| [0046](0046-the-universe-of-an-instantiation-is-computed.md) | The universe of an instantiation is computed | Accepted; refines 0034, refined by 0051 and 0123; classification superseded by 0124 |
| [0047](0047-instantiation-is-a-backend-concern.md) | Instantiation is a backend concern | Accepted; extended by 0142; ordinary-fields clause superseded by 0248 |
| [0248](0248-an-instantiation-holding-a-parameter-is-written-when-read.md) | An instantiation holding a parameter is written when it is read | Accepted; supersedes the ordinary-fields clause of 0047; written-parts clause superseded by 0251 |
| [0251](0251-an-alike-instantiation-is-answered-from-one-representative.md) | An alike instantiation is answered from one representative | Accepted; supersedes the written-parts clause of 0248; extends 0241 |
| [0051](0051-a-part-obliges-when-no-argument-can-remove-it.md) | A part obliges when it is Linear for a reason no argument can remove | Accepted; refines 0046; superseded by 0124 |
| [0053](0053-exclusivity-is-triggered-by-mutation.md) | Exclusivity is triggered by mutation, not by the marker | Accepted; supersedes the exclusivity clause of 0025 |
| [0054](0054-the-bound-is-on-height-and-covers-written-types.md) | The nesting bound is on height, and a written type answers to it | Accepted; supersedes 0042 |
| [0056](0056-a-modifier-is-refused-where-it-says-nothing.md) | A modifier is refused where it says nothing | Accepted; extended by 0145 |
| [0065](0065-a-phantom-type-parameter-is-declared.md) | A phantom type parameter is declared, not inferred from disuse | Accepted; its bound clause superseded by 0099; extended by 0254 |
| [0066](0066-a-blocks-state-is-its-dominators-plus-what-it-changed.md) | A block's state is its dominator's, plus what it changed | Accepted; refined by 0073 |
| [0067](0067-a-place-is-updated-through-itself.md) | A compound assignment updates a place through itself | Accepted |
| [0068](0068-a-declaration-may-name-a-symbol-the-runtime-provides.md) | A declaration may name a symbol the runtime provides | Accepted; extended by 0150 and 0156; `std/` clause superseded by 0171; integer-only, linear and callable clauses superseded by 0228 |
| [0150](0150-float-math-crosses-a-checked-scalar-boundary.md) | Float math crosses a checked scalar boundary | Accepted; extends 0068; general-Float64 clause superseded by 0228; extended by 0249 |
| [0226](0226-float32-is-a-second-binary-floating-point-width.md) | Float32 is a second binary floating-point width | Accepted; extends 0018 and 0152; extended by 0249 and 0420 |
| [0249](0249-a-float-has-a-total-order-and-a-computed-nan-is-canonical.md) | A float has a total order, and a computed NaN is canonical | Accepted; extends 0013, 0143, 0150 and 0226 |
| [0156](0156-every-declaration-of-an-extern-symbol-is-one-function.md) | Every declaration of an extern symbol is one function | Accepted; extends 0068 |
| [0228](0228-a-granted-module-calls-c.md) | A granted module calls C | Accepted; supersedes clauses of 0068, 0150 and 0171; extends 0013, 0101 and 0229; extended by 0246, 0260 and 0262 |
| [0151](0151-a-named-structure-literal-carries-a-written-type.md) | A named structure literal carries a written type | Accepted; refines 0041; extended by 0183 |
| [0183](0183-a-structure-literal-may-take-its-other-fields-from-a-base.md) | A structure literal may take its other fields from a base | Accepted; extends 0151 and 0140 |
| [0152](0152-an-integer-literals-type-is-settled-by-its-uses.md) | An integer literal's type is settled by its uses | Accepted; extends 0018, partially supersedes 0092; extended by 0176 and 0226; method-call fallback refined by 0192 |
| [0144](0144-context-selects-single-payload-enum-constructor-values.md) | Context selects single-payload enum constructor values | Accepted; extends 0128 and 0132 |
| [0069](0069-a-view-is-a-value-rooted-at-a-place.md) | A view is a value rooted at a place | Superseded by 0123 |
| [0070](0070-explicit-failure-is-acknowledged.md) | Explicit failure is acknowledged | Accepted |
| [0071](0071-a-failure-may-leave-through-the-entry-point.md) | A failure may leave through the entry point | Accepted; extends 0024; refined by 0432 |
| [0432](0432-generated-failure-reporting-settles-owned-errors.md) | Generated failure reporting settles owned errors | Accepted; refines 0071 |
| [0072](0072-a-declaration-only-generated-code-calls-is-named-by-its-module.md) | A declaration only generated code calls is named by its module | Accepted; refines 0060, refined by 0106 |
| [0073](0073-a-scope-exit-names-a-stretch-of-the-live-stack.md) | A scope exit names a stretch of the live stack | Accepted; refines 0066 |
| [0074](0074-a-module-is-emitted-as-several-compilation-units.md) | A module is emitted as several compilation units | Superseded by 0094 |
| [0075](0075-a-program-root-is-a-directory-holding-a-manifest.md) | A program root is a directory holding a manifest | Accepted; command-line-file clause superseded by 0171; extended by 0227 and 0280 |
| [0421](0421-cli-completions-reuse-command-parsing.md) | Shell completion reuses command parsing | Accepted; extended by 0428 |
| [0061](0061-an-array-is-a-value-of-a-fixed-size-type.md) | An array is a value of a fixed-size type | Accepted; extended by 0083, 0137, 0149, 0166, 0172, 0198, 0207, 0307 and 0311 |
| [0311](0311-numeric-arrays-apply-scalar-arithmetic-elementwise.md) | Numeric arrays apply scalar arithmetic elementwise | Accepted; extends 0020 and 0061 |
| [0314](0314-fixed-matrices-have-nominal-arithmetic-and-ordered-products.md) | Fixed matrices have nominal arithmetic and ordered products | Accepted |
| [0315](0315-generated-index-loops-carry-checked-bounds-witnesses.md) | Generated index loops carry checked bounds witnesses | Accepted |
| [0316](0316-device-aggregate-calls-use-independent-caller-storage.md) | Device aggregate calls use independent caller storage | Accepted. Extended by 0367 |
| [0317](0317-matrix-layout-follows-measured-access-patterns.md) | Matrix layout follows measured access patterns | Accepted |
| [0318](0318-benchmark-observation-preserves-typed-storage.md) | Benchmark observation preserves typed storage | Accepted |
| [0319](0319-named-benchmarks-return-measurements.md) | Named benchmarks return measurements | Accepted; extended by 0326; calibration/warmup exclusion for partial limit results superseded by 0326 |
| [0321](0321-duration-units-are-shared-with-benchmark-reports.md) | Duration units are shared with benchmark reports | Accepted; supersedes the duration display clause of 0174 |
| [0312](0312-array-swizzles-gather-values-and-scatter-distinct-components.md) | Array swizzles gather values and scatter distinct components | Accepted |
| [0313](0313-index-brackets-can-hold-a-tuple-key.md) | Index brackets can hold a tuple key | Accepted; extends 0199 and 0200 |
| [0062](0062-an-indexed-place-is-a-place-and-every-index-is-checked.md) | An indexed place is a place, and every index is checked | Accepted; bracket clause, never implemented, replaced by 0181 |
| [0063](0063-disposal-is-scheduled-never-inserted.md) | Disposal is scheduled, never inserted | Accepted; extends 0034, extended by 0104 and 0208, refined by 0114 |
| [0103](0103-linear-constrains-consumption-release-grants-one-way.md) | Linear constrains consumption; Release grants one way to consume | Accepted; extends 0104 with container decisions; extended by 0124 and 0138 |
| [0064](0064-heap-memory-is-a-linear-value-from-an-explicit-allocator.md) | Heap memory is a linear value obtained from an explicit allocator | Superseded by 0095 |
| [0077](0077-arguments-match-by-name-and-evaluate-by-declaration.md) | Arguments match by name and evaluate by declaration order | Accepted; refined by 0136 and 0146; extended by 0219 |
| [0078](0078-a-truth-value-is-a-constant-expression.md) | A truth value is a constant expression | Accepted; extends 0020; representation superseded by 0127 |
| [0079](0079-a-projection-is-one-structural-step.md) | A projection is one structural step for the termination measure | Accepted |
| [0080](0080-a-dotted-type-name-resolves-through-its-module.md) | A dotted type name resolves through its module | Accepted; trait-slot clause superseded by 0110 |
| [0081](0081-an-implementation-is-generic-over-its-head.md) | An implementation is generic over its head, and coherence keys on the constructor | Accepted; extended by 0087, 0093, 0139 and 0213; head restriction superseded by 0148; partially superseded by 0142 and 0182; constructor key superseded by 0272 |
| [0182](0182-a-types-own-implementation-may-fix-its-type-arguments.md) | A type's own implementation may fix its type arguments | Accepted; partially supersedes 0081; head clause superseded by 0252 |
| [0252](0252-a-types-own-implementation-may-write-a-parameter-inside-an-argument.md) | A type's own implementation may write a parameter inside an argument | Accepted; supersedes the head clause of 0182 |
| [0082](0082-a-comparison-is-a-trait-call.md) | A comparison is a call on the trait it names | Accepted; extended by 0112 and 0138 |
| [0083](0083-an-arrays-length-is-part-of-its-type-everywhere-it-is-written.md) | An array's length is part of its type, everywhere it is written | Accepted; extends 0061 and 0020; extended by 0149, 0172, 0198 and 0307 |
| [0307](0307-a-length-may-be-a-parameter.md) | A length may be a parameter: `let n: UInt64` | Accepted; extends 0061, 0083, 0181 and 0189; supersedes the view rows of 0166 |
| [0308](0308-device-tensors-run-ordinary-numerical-functions.md) | Device tensors run ordinary numerical functions | Library placement and result API superseded by 0309, shader arithmetic implementation by 0328 |
| [0328](0328-device-float32-selects-qualified-native-operations.md) | Device Float32 selects qualified native operations | Accepted. Supersedes the shader arithmetic implementation in 0308. Extended by 0368 |
| [0309](0309-tensors-separate-storage-from-numerical-operations.md) | Tensors separate storage from numerical operations | Accepted; supersedes the library placement and result API of 0308; extended by 0310, 0322, 0329, 0337, 0342, 0344, 0382, 0390 and 0473 |
| [0310](0310-device-admission-is-sealed-from-public-callables.md) | Device admission is sealed from public callables | Accepted; extends 0309; extended by 0322, 0329, 0394 and 0473 |
| [0322](0322-device-allocation-domains-retain-arena-observations.md) | Device allocation domains retain arena observations | Accepted; extends 0309 and 0310; extended by 0329 and 0337 |
| [0329](0329-device-tensors-preserve-their-element-type.md) | Device tensors preserve their element type | Accepted; extends 0309, 0310 and 0322; extended by 0332, 0333, 0344, 0354 and 0473 |
| [0332](0332-deferred-device-pipelines-have-one-submission-boundary.md) | Deferred device pipelines have one submission boundary | Accepted; extends 0329 |
| [0333](0333-device-tensors-admit-64-bit-integers.md) | Device tensors admit 64-bit integers | Accepted; extends 0329 |
| [0354](0354-resident-boolean-tensors-use-device-words.md) | Resident Boolean tensors use device words | Accepted. Extends 0329 |
| [0334](0334-fixed-array-columnar-storage-is-a-qualification.md) | Columnar storage qualifies a fixed array | Accepted; extended by 0336 |
| [0336](0336-array-aliases-preserve-storage-and-infer-lengths-at-bindings.md) | Array aliases preserve storage and infer lengths at bindings | Accepted; extends 0194 and 0334 |
| [0337](0337-tensor-reshape-and-broadcast-preserve-storage-placement.md) | Tensor reshape and broadcast preserve storage placement | Accepted. Extends 0309 and 0322; extended by 0338, 0339 and 0343 |
| [0338](0338-tensor-axis-permutation-copies-within-its-storage-domain.md) | Tensor axis permutation copies within its storage domain | Accepted. Extends 0337 |
| [0339](0339-tensor-axis-reductions-fold-in-row-major-order.md) | Tensor axis reductions fold in row-major order | Accepted. Extends 0337. Extended by 0360 and 0365 |
| [0342](0342-batched-matrix-products-share-strict-contraction.md) | Batched matrix products share strict contraction | Accepted. Extends 0309. Extended by 0363, 0364, 0381 and 0383 |
| [0343](0343-tensor-slices-copy-a-checked-window.md) | Tensor slices copy a checked window | Accepted. Extends 0337 |
| [0344](0344-row-gathers-stage-checked-host-indices.md) | Row gathers stage checked host indices | Accepted. Extends 0309 and 0329, extended by 0345 |
| [0345](0345-row-scatter-retains-source-order.md) | Row scatter retains source order | Accepted. Extends 0344 |
| [0346](0346-argmax-returns-first-axis-coordinates.md) | Argmax returns first axis coordinates | Accepted. Extended by 0357 |
| [0347](0347-concat-preserves-blocks-and-placement.md) | Concatenation preserves blocks and placement | Accepted |
| [0348](0348-padding-copies-a-checked-interior.md) | Padding copies a checked interior | Accepted |
| [0349](0349-pooling-reduces-complete-windows.md) | Pooling reduces complete windows | Accepted. Extended by 0350, 0351 and 0357 |
| [0350](0350-mean-pooling-folds-in-window-order.md) | Mean pooling folds in window order | Accepted. Extends 0349. Extended by 0356 |
| [0351](0351-convolution-contracts-reversed-windows.md) | Convolution contracts reversed windows | Accepted. Extends 0349 |
| [0356](0356-cpu-mean-pooling-uses-the-element-type.md) | CPU mean pooling uses the element type | Accepted. Extends 0350 |
| [0357](0357-cpu-maximum-selection-keeps-float64-precision.md) | CPU maximum selection keeps Float64 precision | Accepted. Extends 0346 and 0349 |
| [0358](0358-axis-gather-copies-checked-index-selections.md) | Axis gather copies checked index selections | Accepted. Extended by 0359 |
| [0359](0359-axis-scatter-adds-updates-in-input-order.md) | Axis scatter adds updates in input order | Accepted. Extends 0358 |
| [0379](0379-address-constructors-belong-to-address.md) | Address constructors belong to Address | Accepted; extends 0154 |
| [0380](0380-accept-schedules-own-connection-limits-and-retries.md) | Accept schedules own connection limits and retries | Accepted; supersedes the serving-helper interface of 0299 |
| [0323](0323-simd-qualifies-an-ordinary-array.md) | SIMD qualifies an ordinary array | Accepted; extended by 0327 |
| [0327](0327-callers-request-a-general-simd-execution-domain.md) | Callers request a general SIMD execution domain | Accepted; extends 0323 |
| [0324](0324-native-inspection-projects-production-optimized-output.md) | Native inspection projects production-optimized output | Accepted; extends 0090 and 0256 |
| [0325](0325-function-preconditions-are-declaration-local-entry-checks.md) | Function preconditions are declaration-local entry checks | Accepted; extends 0017 and 0107 |
| [0326](0326-automatic-benchmarks-stop-after-minimum-stability.md) | Automatic benchmarks stop after minimum stability | Accepted; extends 0319; supersedes 0319 (calibration/warmup exclusion only for partial automatic limit results) |
| [0084](0084-test-is-a-reserved-word-not-a-contextual-one.md) | `test` is a reserved word, not a contextual one | Accepted; function-modifier premise superseded by 0277 |
| [0247](0247-a-test-in-an-impl-is-a-member-of-nothing.md) | A test in an inherent `impl` is a member of nothing | Accepted; extended by 0269; namespace clause superseded by 0277 |
| [0269](0269-a-test-in-a-trait-declaration-is-a-member-of-nothing.md) | A test in a trait declaration is a member of nothing | Accepted; extends 0247; namespace clause superseded by 0277 |
| [0277](0277-a-test-is-named-by-a-string.md) | A test is named by a string | Accepted; supersedes the function-modifier premise of 0084 and the namespace clauses of 0247 and 0269; extended by 0320 |
| [0320](0320-a-skipped-test-is-reported-and-hardware-qualification-rejects-it.md) | A skipped test is reported, and hardware qualification rejects it | Accepted; extends 0277 |
| [0304](0304-template-is-a-contextual-word.md) | `template` is a contextual word | Accepted; builds on 0084 and 0179 |
| [0085](0085-the-library-is-imported.md) | The library is imported, and the prelude is what the syntax obliges | Accepted; reserved-root clause superseded by 0171; minimal-prelude and no-shadowing clauses superseded by 0179 |
| [0171](0171-the-standard-library-is-an-ordinary-library.md) | The standard library is an ordinary library, known by its manifest | Accepted; supersedes clauses of 0068, 0075, 0085 and 0111; extends 0096; extended by 0229 and 0295; boolean grant superseded by 0228; direct runtime call clause superseded by 0255 |
| [0179](0179-the-prelude-holds-the-core-vocabulary-and-yields-to-a-module.md) | The prelude holds the core vocabulary, and yields to a module's own names | Accepted; supersedes the minimal-prelude and no-shadowing clauses of 0085 |
| [0087](0087-an-associated-type-is-a-function-of-the-coherence-key.md) | An associated type is a function of the coherence key | Accepted; extends 0081; extended by 0088, 0142 and 0241 |
| [0241](0241-declared-answers-are-settled-when-first-needed.md) | Declared answers are settled when first needed | Accepted; extends 0087 and 0165; extended by 0251 and 0278 |
| [0278](0278-a-settled-type-may-read-another-of-its-own-implementation.md) | A settled type may read another of its own implementation | Accepted; extends 0241 |
| [0088](0088-a-projecting-member-is-a-place-not-a-function.md) | A projecting member is a place, not a function | Accepted; extends 0087; extended by 0089, 0121 and 0126; partially superseded by 0135 |
| [0135](0135-field-delegation-uses-checked-projection-plans.md) | Field delegation and bound indexing share checked projection plans; traversal is explicit | Accepted; partially supersedes 0088; extends 0122 |
| [0089](0089-a-from-end-index-is-a-value-the-container-interprets.md) | A from-end index is a value the container interprets | Accepted; extends 0088 |
| [0093](0093-two-implementations-that-could-answer-once-are-refused.md) | Two implementations that could answer for one instantiation are refused | Accepted; extends 0081; extended by 0113, 0213, 0272 and 0274; default tier superseded by 0139; coherence partition superseded by 0148 |
| [0272](0272-two-applications-of-one-type-may-each-implement-a-trait.md) | Two applications of one type may each implement a trait | Accepted; supersedes the constructor key of 0081 and the Duplicates clause of 0213; extends 0093; extended by 0303; standalone application request superseded by 0303 |
| [0096](0096-a-root-is-a-program-or-a-library.md) | A root is a program or a library, and its manifest says which | Accepted; builds on 0075 and 0024; extended by 0101, 0171, 0227 and 0229 |
| [0101](0101-a-library-publishes-what-it-exports.md) | A library publishes what it exports, under the name its source spells | Accepted; extends 0096; extended by 0228 |
| [0106](0106-a-non-completing-expression-has-type-never.md) | A non-completing expression has type `Never` | Accepted; refines 0072, preserves 0017; extended by 0305 |
| [0305](0305-a-call-site-is-a-parameter-default-the-compiler-fills.md) | A call site is a parameter default the compiler fills: `at: Location = caller`, and `panic(message, at)` | Accepted; extends 0017 and 0106 |
| [0107](0107-a-trailing-where-predicate-constrains-any-open-type-expression.md) | A trailing `where` predicate constrains any open type expression | Accepted; extended by 0306 and 0325 |
| [0306](0306-a-where-clause-may-equate-two-types.md) | A `where` clause may equate two types | Accepted; extends 0107 and 0192 |
| [0108](0108-an-internal-name-stops-at-its-root.md) | An internal name stops at its loaded root | Accepted; extended by 0229 |
| [0229](0229-an-application-depends-on-a-library-by-path.md) | An application depends on a library by path | Accepted; extends 0096, 0108, 0111 and 0171; extended by 0228 and 0280 |
| [0280](0280-a-manifest-source-is-a-path-down-from-its-directory.md) | A manifest's source is a path down from its directory | Accepted; extends 0075 and 0229 |
| [0109](0109-text-io-and-formatting-have-separate-modules.md) | Text, I/O and formatting have separate modules | Accepted |
| [0110](0110-a-trait-reference-may-be-qualified.md) | A trait reference may be qualified | Accepted; supersedes ADR 0080's bare trait-slot clause |
| [0112](0112-comparable-carries-equality-compatible-order.md) | Comparable carries an equality-compatible order | Accepted; extends 0082 |
| [0113](0113-structural-derivation-is-library-defined-source.md) | Structural derivation is library-defined source | Accepted; extends 0035, 0045, 0049 and 0093; extended by 0138, 0145, 0209, 0258 and 0419; partially superseded by 0142 and 0274; one-template clause superseded by 0424; extended by 0437, 0449 and 0451 |
| [0258](0258-a-template-decides-what-its-descriptors-settle.md) | A template decides what its descriptors settle | Accepted; extends 0113 |
| [0261](0261-an-owning-task-holds-nothing-that-waits.md) | An owning task holds nothing that waits | Accepted; supersedes the owning-task clause of 0250 §9 and the `Owned` job clause of 0253 §4; extends 0250 §5 |
| [0145](0145-closed-attributes-attach-ordinary-derive-requests.md) | Closed attributes attach ordinary derive requests | Accepted; extends 0056 and 0113; extended by 0209 and 0303; generic constraint clause superseded by 0165; standalone-derive clauses superseded by 0303; extended by 0437 |
| [0165](0165-an-attached-derive-requires-each-field-type.md) | An attached derive requires each field type | Accepted; partially supersedes 0142, 0145 and 0148; extended by 0241 and 0303; standalone clause superseded by 0303 |
| [0303](0303-a-derive-is-requested-only-by-an-attribute-on-its-type.md) | A derive is requested only by an attribute on its type: binders name trait-only parameters, `where` states an environment, `for` one application | Accepted; supersedes the standalone-derive clauses of 0145, 0165 and 0272 and the derive-binder clauses of 0142; extends 0145, 0165 and 0272 |
| [0122](0122-a-traversal-may-read-its-receiver.md) | A traversal may read its receiver | Accepted; extended by 0135 |
| [0123](0123-observations-carry-owner-dependencies-through-callable-contracts.md) | Observations carry owner dependencies through callable contracts | Accepted; supersedes 0069 and parts of 0025 and 0121; refines 0046; refined by 0124 and 0175; projection syntax superseded by 0126; extended by 0128, 0131, 0137, 0178, 0193, 0221 and 0291; source-clause spelling superseded by 0132; mandatory backing-buffer shape superseded by 0133 |
| [0291](0291-a-place-lent-inout-comes-back-with-its-parts-merged.md) | A place lent `inout` comes back with its parts merged | Accepted; extends 0123 |
| [0124](0124-copyability-and-settlement-are-independent-capabilities.md) | Copyability and settlement are independent capabilities | Accepted; supersedes classification in 0034, 0046, and 0051; extends 0103; refines 0123; extended by 0125, 0131, 0193 and 0221 |
| [0125](0125-scalar-value-positions-take-snapshots.md) | Scalar value positions take snapshots | Accepted; supersedes universal explicit-copy clause of 0034; extends 0124 |
| [0221](0221-owned-admits-a-type-that-can-carry-no-borrow.md) | `Owned` admits a type that can carry no borrow | Accepted; extends 0123 and 0124 |
| [0250](0250-tasks-are-structured-through-linear-sessions.md) | Tasks are structured through linear sessions | Proposed; stages 0 to 4 are built (`mem.Carried`, `Shareable`, [T-Dual], postfix session operations through 0252, and `std.task`, `session.Chan`, [O-Cross] with the runtime that runs a task), and stage 6 in the form 0253 records; the many-to-one mailbox is not built, and the rest lands in the stages it lists; `Shareable` containment clause superseded by 0255; owning-task clause of §9 superseded by 0261; rendezvous of §8 and the slot clauses of §10 superseded by 0288; extended by 0260, 0261 and 0288 |
| [0253](0253-independent-work-runs-through-an-explicit-executor-policy.md) | Independent work runs through an explicit policy, and shared state through an owning task | Proposed; built: `task.Policy` and the combinators, [T-ThreadStart], `task.own`, and `http.serve` concurrent by default with a handler per serving task; complements 0250; extended by 0259; `Owned` job clause of §4 superseded by 0261; `task.map_results` name of §2 superseded by 0270; chunked and batched scheduling of §1 superseded by 0276; extended by 0276 |
| [0265](0265-waits-go-through-the-runtimes-poller-and-a-loop-runs-tasks-as-fibers.md) | Waits go through the runtime's poller, and a loop runs tasks as fibers | Phases 1 to 5 accepted and built; affected clauses of 0154, 0250 and 0253 listed in its status; fixed-carrier clause superseded by 0282, which implements phases 6 and 7; delivery and host-handler clauses of §4.5, and its sentence on the share a taken or closed registration answers, superseded by 0281; the reason §4.1 gives for an endpoint's readiness superseded by 0288; relative connect and accept bounds of §10 superseded by 0299; extended by 0295 |
| [0282](0282-clean-fiber-continuations-can-change-carriers.md) | Clean fiber continuations can change carriers | Accepted; supersedes the fixed-carrier clause of 0265; implements its migration and Linux completion phases |
| [0281](0281-the-signal-router-chains-to-a-snapshot-of-the-hosts-action-as-the-system-would-call-it.md) | The signal router chains to a snapshot of the host's action, as the system would call it | Accepted; supersedes the delivery and host-handler clauses of 0265 §4.5 and its sentence on the share a taken or closed registration answers |
| [0270](0270-a-fallible-map-is-task-map.md) | A fallible map is `task.map` | Accepted; supersedes the `task.map_results` name of 0253 §2 |
| [0276](0276-independent-jobs-run-through-one-bounded-window.md) | Independent jobs run through one bounded window of workers, and a lazy map yields from it | Accepted; supersedes the chunked and batched scheduling of 0253 §1; extends 0253 §2; extended by 0288, 0302, 0390 and 0411 |
| [0288](0288-a-session-send-leaves-its-value-queued-and-returns.md) | A session send leaves its value queued and returns | Accepted; supersedes the rendezvous of 0250 §8, the slot clauses of 0250 §10 and the reason 0265 §4.1 gives for an endpoint's readiness; extends 0250 §9 and 0276 |
| [0295](0295-a-child-process-is-a-linear-value-reaped-by-its-wait.md) | A child process is a linear value, reaped by its wait | Accepted; extends 0265 §1, §4.5 and §5, 0171 and 0255 |
| [0302](0302-a-lazy-map-yields-in-input-or-completion-order.md) | A lazy map yields in input order or, when asked, in completion order | Accepted; extends 0276; extended by 0411 |
| [0411](0411-lazy-maps-reuse-worker-local-state.md) | Lazy maps reuse worker-local state | Accepted; extends 0276 and 0302 |
| [0299](0299-a-deadline-is-an-absolute-moment-passed-explicitly.md) | A deadline is an absolute moment, passed explicitly to every wait | Accepted; supersedes the relative connect and accept bounds of 0265 §10; extended by 0300 and 0301; serving-helper interface superseded by 0380 |
| [0259](0259-a-handler-factory-may-fail-and-serving-begins-once-every-task-has-one.md) | A handler factory may fail, and serving begins once every task has its handler | Accepted; extends 0253; `Shareable` error clause of §2 superseded by 0284; §4 superseded by 0285 |
| [0284](0284-serving-moves-a-factory-error-and-keeps-its-listener.md) | Serving moves a factory's error and keeps its listener on the calling task | Accepted; supersedes the `Shareable` error clause of 0259 §2; bound on the factory's error superseded by 0290 |
| [0290](0290-a-handler-factory-error-holds-no-end-of-a-session.md) | A handler factory's error holds no end of a session | Accepted; supersedes the bound 0284 gives a factory's error |
| [0285](0285-a-serving-task-announces-the-bound-address.md) | A serving task announces the bound address once every task has its handler | Accepted; supersedes 0259 §4 |
| [0255](0255-an-erased-value-is-reached-through-an-address-that-names-its-type.md) | An erased value is reached through an address that names its type | Accepted; supersedes the writer containment clause of 0193, the `Shareable` containment clause of 0250, the direct runtime call clause of 0171 and the granted-address, corpus and skip clauses of 0197; extends 0254; extended by 0264, 0295 and 0447; dependency-table clause superseded by 0264 |
| [0264](0264-an-address-lives-no-longer-than-what-it-was-made-from.md) | An address lives no longer than what it was made from | Accepted; supersedes the dependency-table clause of 0255 §1; extends 0255 §2 |
| [0260](0260-a-handle-to-a-c-object-is-not-shareable-unless-its-wrapper-vouches.md) | A handle to a C object is not `Shareable` unless its wrapper vouches | Accepted; extends 0228 and 0250 |
| [0262](0262-a-hand-written-c-declaration-is-held-to-the-c-compilers-prototype.md) | A hand-written C declaration is held to the C compiler's prototype | Accepted; extends 0228; `ifunc` clause superseded by 0279 |
| [0279](0279-an-extern-naming-a-c-ifunc-is-held-to-its-declared-type.md) | An `extern` naming a C `ifunc` is held to the type C declares for it | Accepted; supersedes the `ifunc` clause of 0262 |
| [0126](0126-observations-project-referent-places-transparently.md) | Observations project referent places transparently | Accepted; supersedes projection syntax of 0123; extends 0088 |
| [0127](0127-constants-retain-distinct-values-and-infer-their-types.md) | Constants infer initializer types and retain distinct integer, boolean and text values | Accepted; extends 0020 and 0059, supersedes the representation decision in 0078; extended by 0140, 0146, 0157 and 0420 |
| [0420](0420-floating-literal-constants-retain-checked-bits.md) | Floating literal constants retain checked bits | Accepted; extends 0020, 0059, 0127 and 0226; supersedes the float exclusion of 0140 |
| [0140](0140-aggregate-constants-retain-checked-construction-plans.md) | Aggregate constants retain shared data and checked construction plans | Accepted; extends 0020, 0059 and 0127; extended by 0157, 0183 and 0227; float exclusion superseded by 0420; materialization clause superseded by 0178; unit-expression clause superseded by 0188 |
| [0188](0188-the-unit-value-is-written-as-its-type.md) | The unit value is written as its type is, `()` | Accepted; supersedes the unit-expression clause of 0140 |
| [0223](0223-a-function-returning-nothing-writes-no-result.md) | A function returning nothing writes no result | Accepted |
| [0178](0178-a-constant-is-a-static-place.md) | A constant is a static place | Accepted; supersedes the materialization clause of 0140; extends 0123 and 0147; extended by 0227 |
| [0141](0141-json-documents-own-bounded-trees-and-number-tokens.md) | JSON documents own bounded trees and validated number tokens | Accepted; same-allocator `from_value` sentence superseded by 0286; enum mapping restriction superseded by 0468; extended by 0292 and 0417 |
| [0286](0286-a-document-decodes-into-any-allocator.md) | A JSON document decodes into an allocator of its own | Accepted; supersedes the same-allocator `from_value` sentence of 0141 |
| [0292](0292-json-lines-are-read-lazily-one-bounded-line-at-a-time.md) | JSON Lines are read lazily, one bounded line at a time, and a failed line is an item | Accepted; extends 0141 |
| [0417](0417-json-records-select-decode-policies.md) | JSON records select decode policies | Accepted; extends 0141 |
| [0154](0154-sockets-and-http-follow-go.md) | Sockets and HTTP follow Go's shape where ownership allows | Accepted; extended by 0174, 0180, 0185, 0300, 0301 and 0379; subtree clause superseded by 0222; arena-memory clause superseded by 0263; test clause superseded by 0297 |
| [0174](0174-logging-is-a-leveled-structured-logger-and-http-logs-through-middleware.md) | Logging is a leveled, structured logger, and HTTP logs through middleware | Accepted; extends 0154; extended by 0180; duration display clause superseded by 0321 |
| [0180](0180-state-is-lent-down-through-every-handler.md) | The application's state is lent down through every handler | Accepted; extends 0154, 0173 and 0174; extended by 0185 and 0214 |
| [0185](0185-a-handler-reads-its-inputs-through-extractors.md) | A handler reads its inputs through extractors | Accepted; extends 0154 and 0180; refined by 0214; `Message.add_header` sentence superseded by 0297; extended by 0410 |
| [0222](0222-a-route-pattern-matches-its-own-path.md) | A route pattern matches its own path | Accepted; supersedes the subtree clause of 0154 |
| [0263](0263-an-arena-grows-in-chunks-up-to-its-size-and-a-rewind-returns-them.md) | An arena grows in chunks up to its size, and a rewind returns them | Accepted; supersedes the arena-memory clause of 0154; disposal clause superseded by 0283 |
| [0283](0283-an-arena-disposes-without-rechecking-where-a-buffer-lies.md) | An arena disposes of a buffer without rechecking where it lies | Accepted; supersedes the disposal clause of 0263 |
| [0297](0297-a-handler-test-sends-a-request-built-in-the-arena-serve-would-give-it.md) | A handler test sends a request built in the arena `serve` would give it | Accepted; supersedes the test clause of 0154, the `new_request` example of 0220 and the `Message.add_header` sentence of 0185; extended by 0410; extended by 0442 |
| [0410](0410-http-adapts-body-transformations-into-endpoints.md) | HTTP adapts body transformations into endpoints | Accepted; extends 0185, 0214 and 0297; extended by 0442 |
| [0442](0442-fallible-body-adapters-map-domain-errors-and-share-json-decoding.md) | Fallible body adapters map domain errors and share JSON decoding | Accepted; extends 0410 and 0297 |
| [0232](0232-a-cookie-value-is-percent-encoded-text.md) | A cookie value is percent-encoded text: `set_cookie` takes any text and `Request.cookie` decodes it, reading a value that does not decode as absent | Accepted; extended by 0416 |
| [0301](0301-an-http-client-settles-each-response-through-the-client-that-sent-it.md) | An HTTP client settles each response through the client that sent it | Accepted; extends 0154, 0299 and 0300; extended by 0416 |
| [0416](0416-http-client-owns-encoded-components-and-bounded-link-pagination.md) | HTTP client owns encoded components and bounded Link pagination | Accepted; extends 0301 and 0232; extended by 0453 |
| [0453](0453-request-query-appends-retain-canonical-targets.md) | Request query appends retain canonical targets | Accepted; extends 0416 |
| [0294](0294-a-directory-walk-is-a-lazy-linear-iterator.md) | A directory walk is a lazy, linear iterator with bounded open directories | Accepted |
| [0300](0300-tls-runs-over-rustls-linked-into-the-runtime.md) | TLS runs over rustls, linked into the runtime, and drives any transport from Linea | Accepted; extends 0154 and 0299; extended by 0301 |
| [0142](0142-construction-derives-expand-to-ordinary-source.md) | Construction derives expand to ordinary source | Accepted; partially supersedes 0081 and 0113; extends 0047 and 0087; extended by 0419, 0422, 0425, 0450 and 0449; attached-derive predicate clause superseded by 0165; derive-binder clauses superseded by 0303; one-template clause superseded by 0424 |
| [0419](0419-type-only-product-components-expand-without-a-subject.md) | Type-only product components expand without a subject | Accepted; extends 0113 and 0142; extended by 0423, 0425 and 0430 |
| [0422](0422-checked-newtype-construction-supports-derived-parsing.md) | Checked newtype construction supports derived parsing | Accepted; extends 0142; extended by 0424 and 0428 |
| [0424](0424-structural-templates-may-select-disjoint-declaration-shapes.md) | Structural templates may select disjoint declaration shapes | Accepted; partially supersedes 0113 and 0142; extends 0422; extended by 0468 and 0469 |
| [0425](0425-type-only-sum-cases-expand-without-a-subject.md) | Type-only sum cases expand without a subject | Accepted; extends 0142 and 0419; extended by 0428 and 0430 |
| [0430](0430-structural-reflection-exposes-documentation-text.md) | Structural reflection exposes declaration documentation | Accepted; extends 0419, 0425 and 0428; extended by 0431; extended by 0437; extended by 0443 |
| [0143](0143-checked-decimal-conversion-uses-integer-rounding.md) | Checked decimal conversion uses bounded integer rounding | Accepted; extended by 0249 |
| [0146](0146-payload-free-variants-are-constant-expressions.md) | Payload-free variants are constant expressions | Accepted; extends 0020, 0059 and 0127; refines 0033 and 0077 |
| [0157](0157-a-newtype-built-from-a-constant-is-a-constant-expression.md) | A newtype built from a constant is a constant expression | Accepted; extends 0020, 0127 and 0140 |
| [0160](0160-a-postfix-call-reaches-the-types-own-operation-first.md) | A postfix call reaches the type's own operation before a trait's | Accepted; extended by 0186 and 0187 |
| [0186](0186-a-type-reaches-the-operations-of-the-traits-it-implements.md) | A type reaches the operations of the traits it implements | Accepted; extends 0160; extended by 0187; clause on a literal several implementations answer superseded by 0289 |
| [0289](0289-a-literal-settles-the-one-implementation-its-value-fits.md) | A literal settles the one implementation its value fits | Accepted; supersedes the clause of 0186 on a literal several implementations answer |
| [0187](0187-a-bound-brings-its-traits-operations-into-reach.md) | A bound brings its trait's operations into reach | Accepted; extends 0160 and 0186; extended by 0243 |
| [0243](0243-a-bound-reaches-its-supertraits-associated-types.md) | A bound reaches the associated types its supertraits declare | Accepted; extends 0187 |
| [0161](0161-a-postfix-call-reaches-an-operation-never-a-field.md) | A postfix call reaches an operation, never a field | Accepted; replaces the field-precedence sentence of the semantics; extended by 0181 |
| [0181](0181-a-call-may-name-its-type-arguments.md) | A call may name its type arguments | Accepted; replaces the unimplemented bracket clause of 0062; extends 0161; refines 0176; extended by 0275, which replaces its cost consequence; extended by 0307 |
| [0275](0275-an-expression-inside-a-type-is-read-once.md) | An expression inside a type is read once | Accepted; extends 0181 and replaces its cost consequence |
| [0162](0162-question-mark-converts-an-error-through-from.md) | `?` converts a different error through `From` | Accepted; extended by 0184 and 0218 |
| [0163](0163-a-raw-string-literal-holds-its-bytes.md) | A raw string literal holds its bytes: `r"…"`, with hashes for embedded quotes | Accepted |
| [0167](0167-a-binding-handles-its-failure-with-else.md) | A binding handles its failure with `else` | Accepted; builds on 0070 and 0106; refines 0041; extended by 0224 |
| [0168](0168-multi-line-text-is-a-run-of-backslash-lines.md) | Multi-line text is a run of `\\` lines, raw, joined with line breaks | Accepted |
| [0227](0227-a-program-embeds-a-files-bytes.md) | A program embeds a file's text or bytes, read when it is compiled: `embed` and `embed_bytes` | Accepted; extends 0075, 0096, 0140 and 0178 |
| [0169](0169-an-interpolation-lays-out-its-value-through-a-format-spec.md) | An interpolation lays out its value through a format spec checked against its type and applied by `std.fmt` | Accepted; extended by 0231 |
| [0231](0231-a-format-spec-writes-an-integer-in-hexadecimal.md) | A format spec writes an integer in hexadecimal with `x` or `X`, and the library has one hexadecimal alphabet: `text.hex_encoded`, `hex_decode` | Accepted; extends 0169 |
| [0170](0170-a-marked-postfix-call-lends-its-receiver.md) | A marked postfix call lends its receiver | Accepted; extended by 0195; temporary receiver clause superseded by 0267 |
| [0267](0267-an-inout-parameter-takes-a-temporary.md) | An `inout` parameter takes a temporary, and each library operation has one form | Accepted; extends 0025 and 0175; supersedes clauses of 0131, 0170 and 0192 |
| [0195](0195-a-walk-may-borrow-the-iterator-it-advances.md) | A walk may borrow the iterator it advances | Accepted; extends 0170 |
| [0175](0175-a-borrowed-temporary-lives-until-the-end-of-its-statement.md) | A borrowed temporary lives until the end of its statement, and an interpolation borrows what it renders | Accepted; refines 0123; extended by 0267 |
| [0246](0246-a-call-holds-what-it-lends-until-it-runs.md) | A call holds what it lends until it runs | Accepted; extends 0034, 0204 and 0228 |

## Compiler invariants

Records that constrain every pass and every representation, including ones not
yet written. A new representation is expected to satisfy all of these, and to
say so.

| # | Invariant | Status |
| --- | --- | --- |
| [0003](0003-infallible-frontend.md) | The lexer and parser never fail | Accepted; refined by 0205 |
| [0009](0009-stable-ids-across-passes.md) | All cross-pass references are stable typed IDs | Accepted; extended by 0100 |
| [0100](0100-a-per-element-table-is-keyed-and-sized-by-its-domain.md) | A per-element table is keyed and sized by the domain it holds | Accepted; extends 0009 |
| [0010](0010-data-oriented-not-soa-everywhere.md) | Data-oriented design is the principle; SoA is one technique | Accepted |
| [0012](0012-immutable-representations.md) | Representations are immutable once produced | Accepted |
| [0015](0015-when-to-introduce-a-representation.md) | A new representation must discard, add, or simplify | Accepted |
| [0016](0016-passes-are-functions.md) | A pass is a function, and its arena is its caller's | Superseded by 0120 |
| [0120](0120-pass-results-and-scratch-have-distinct-caller-owned-lifetimes.md) | Pass results and scratch have distinct caller-owned lifetimes | Accepted; supersedes 0016 |
| [0048](0048-one-question-has-one-answer.md) | One question has one answer, and one place that computes it | Accepted; extended by 0115 |
| [0049](0049-generated-code-is-verified-before-it-is-emitted.md) | Generated code is verified before it is emitted | Accepted; extended by 0113 and 0204 |
| [0205](0205-passes-run-on-a-stack-sized-for-the-nesting-limit.md) | Passes run on a stack sized for the nesting limit | Accepted; refines 0003 |
| [0091](0091-the-optimiser-is-given-proofs-not-premises.md) | The optimiser is given proofs, not premises | Accepted; extends 0013 |
| [0092](0092-a-settled-type-parameter-flows-inward.md) | A settled type parameter flows inward | Accepted; extends 0018; partially superseded by 0152 |

## Current decisions

Records about representations and machinery that exist today. These are the
ones most likely to be superseded as the compiler grows.

| # | Decision | Status |
| --- | --- | --- |
| [0412](0412-typed-sql-operations-own-statement-settlement.md) | Typed SQL operations own statement settlement | Accepted; extended by 0426; refined by 0444 |
| [0426](0426-typed-sql-rows-preserve-storage-classes.md) | Typed SQL rows preserve their storage classes | Accepted; extends 0412 |
| [0444](0444-managed-sqlite-transactions-observe-native-rollback-and-poison-failed-recovery.md) | Managed SQLite transactions observe native rollback and poison failed recovery | Accepted; refines 0412 |
| [0427](0427-local-html-paths-and-line-ending-normalization.md) | Local HTML paths and line ending normalization carry explicit contracts | Accepted |
| [0429](0429-owned-native-paths-preserve-validated-bytes.md) | Owned native paths preserve validated bytes | Accepted; extends 0414, 0423 and 0428 |
| [0413](0413-validated-gregorian-dates-own-calendar-arithmetic.md) | Validated Gregorian dates own calendar arithmetic | Accepted |
| [0002](0002-project-structure.md) | Compiler lives under `src/`, one directory per pass | Accepted |
| [0004](0004-soa-token-representation.md) | Tokens are stored SoA as `{ tag, span }` | Accepted |
| [0005](0005-lossless-token-stream.md) | The token stream is lossless; the syntax tree is abstract | Accepted |
| [0006](0006-typed-per-category-ast.md) | Syntax nodes are typed SoA arrays per category, storing token ranges | Accepted |
| [0007](0007-full-diagnostics-engine.md) | Build the complete diagnostics engine in Stage 1 | Accepted |
| [0008](0008-golden-conformance-suite.md) | Correctness is defined by a golden-file conformance suite | Accepted; extended by 0155 |
| [0021](0021-identifiers-are-interned.md) | Identifiers are interned; a token carries the handle | Accepted |
| [0022](0022-mir-is-explicit-control-flow.md) | MIR is the first representation whose control flow is explicit | Accepted |
| [0023](0023-one-symbol-space-and-two-phase-resolution.md) | One symbol space, resolved in two phases | Accepted |
| [0026](0026-the-corpus-checks-properties-a-golden-cannot.md) | The corpus checks metamorphic properties, not only recorded outputs | Superseded by 0134 |
| [0134](0134-conformance-compiles-ordinary-cases-once.md) | Ordinary conformance cases compile once; recompilation properties use focused witnesses | Accepted; supersedes 0026 |
| [0155](0155-transcript-cases-replace-one-line-command-cases.md) | A command case is a transcript of shell commands with their output inline | Accepted; extends 0008 |
| [0027](0027-generated-programs-are-well-typed-by-construction.md) | Generated programs are well-typed by construction | Accepted; extended by 0273 |
| [0028](0028-a-type-is-a-pool-handle-and-layout-is-a-table.md) | A type is a pool handle, and layout is a table the module carries | Accepted; payload clause superseded by 0030; extended by 0102 |
| [0029](0029-a-suite-must-be-able-to-fail-for-what-it-omits.md) | A suite must be able to fail for what it omits | Accepted; extended by 0055, 0057 and 0273 |
| [0055](0055-a-rule-name-is-not-the-unit-of-enforcement.md) | A rule name is not the unit of enforcement | Accepted; extends 0029, extended by 0057 |
| [0057](0057-a-mutation-answers-for-the-rules-it-declares.md) | A mutation answers for the rules it declares | Accepted; extends 0029 and 0055; extended by 0273 |
| [0273](0273-one-generator-reaches-every-rule-and-limit-and-many-oracles-judge-it.md) | One generator reaches every rule and limit, and many oracles judge its programs | Accepted; extends 0027, 0029 and 0057 |
| [0030](0030-a-variant-carries-several-values.md) | A variant carries several values; what stops a layout is a cycle | Accepted; supersedes the payload clause of 0028 |
| [0031](0031-fields-are-packed-at-their-natural-alignment.md) | Fields are packed at their natural alignment, in declaration order | Accepted; slot clause clarified by 0052; scalar-word consequence superseded by 0102 |
| [0032](0032-a-module-is-a-directory.md) | A module is a directory, and the entry may be a file | Accepted; import-path clause superseded by 0111 |
| [0033](0033-sealing-is-checked-not-omitted.md) | Sealing is checked, not omitted | Accepted; refined by 0146 |
| [0034](0034-ownership-is-positions-and-a-graph.md) | Ownership is positions and a graph, not a type system feature | Accepted; refined by 0046 and 0114, extended by 0063 and 0246; classification and copying clauses superseded by 0124 and 0125 |
| [0035](0035-representation-and-behaviour-are-declared-apart.md) | Representation and behaviour are declared apart | Accepted; extended by 0113 |
| [0036](0036-formatting-is-comma-driven.md) | Formatting is comma-driven, and never rewrites a token | Accepted |
| [0037](0037-comments-are-placed-by-a-token-cursor.md) | Comments are placed by a token cursor, not an attachment pass | Accepted |
| [0038](0038-the-formatter-has-an-escape-hatch-and-no-configuration.md) | The formatter has an escape hatch and no configuration | Accepted |
| [0039](0039-formatting-is-a-normal-form.md) | Formatting is a normal form, checked by perturbation | Accepted |
| [0044](0044-the-hatch-covers-whole-nodes-or-refuses.md) | The hatch covers whole nodes, or the formatter refuses | Accepted |
| [0045](0045-sugar-is-expanded-by-one-renderer.md) | Sugar is expanded by one renderer, and it is compiled | Accepted; extended by 0113 |
| [0050](0050-the-layout-rule-has-a-second-implementation.md) | The layout rule has a second implementation, and it lives in the test | Accepted; extended by 0204 |
| [0052](0052-a-slot-is-as-wide-as-the-widest-access-to-it.md) | A slot is as wide as the widest access to it | Accepted; clarifies 0031; scalar-word consequence superseded by 0102 |
| [0060](0060-a-library-declaration-is-named-through-the-prelude.md) | A library declaration the compiler must name is named through the prelude | Accepted; refined by 0072 |
| [0076](0076-a-raw-access-is-a-declaration-lowering-replaces.md) | A raw access is a declaration lowering replaces | Accepted; uses 0072's mechanism; extended by 0121 |
| [0090](0090-the-backend-is-mlir-printed-rather-than-constructed.md) | The backend is MLIR, printed rather than constructed | Accepted; extended by 0116 and 0324 |
| [0094](0094-a-module-is-emitted-as-one-compilation-unit.md) | A module is emitted as one compilation unit | Accepted; supersedes 0074 |
| [0095](0095-the-system-allocator-is-named-rather-than-received.md) | The system allocator is named rather than received | Accepted; supersedes 0064; extended by 0191 |
| [0097](0097-release-is-named-never-scheduled.md) | Release is named, never scheduled | Superseded by 0104 |
| [0098](0098-a-container-names-its-allocator-in-its-type.md) | A container names its allocator in its type | Accepted; extended by 0133, 0173, 0191, 0206 and 0215 |
| [0191](0191-the-caller-chooses-every-allocator.md) | The caller chooses every allocator, a test instrument's included | Accepted; extends 0095 and 0098; every-allocating-API clause superseded by 0220; instrument superseded by 0287 |
| [0287](0287-tests-allocate-through-a-test-allocator.md) | Tests allocate through `testing.TestAllocator` and `testing.SharedTestAllocator` | Accepted; supersedes the instrument of 0191; release check and `close()` superseded by 0293; extended by 0298 |
| [0293](0293-a-test-allocator-counts-and-the-compiler-decides-what-must-be-disposed.md) | A test allocator counts, and the compiler decides what must be disposed | Accepted; supersedes the release check of 0287; extended by 0298 |
| [0298](0298-a-refused-allocation-is-answered-by-the-test-or-the-main-that-needed-it.md) | A refused allocation is answered by the test or the `main` that needed it | Accepted; extends 0287 and 0293 |
| [0220](0220-a-constructor-or-function-that-allocates-pairs-a-system-form-with-an-in-form.md) | A constructor or function that allocates pairs a system form with an `_in` form | Accepted; supersedes the every-allocating-API clause of 0191; server-parent clause superseded by 0225; `new_request` example superseded by 0297 |
| [0225](0225-a-library-signature-states-its-allocator.md) | A library's public signature states its allocator | Accepted; extends 0215 and 0219; supersedes the server-parent clause of 0220 |
| [0206](0206-allocator-spelling-is-shortened-by-alias-never-by-default.md) | Allocator spelling is shortened by an alias, never by a default type argument | Superseded by 0215; extends 0098 and 0194; extended by 0211 |
| [0209](0209-a-from-derive-converts-the-variant-the-source-names.md) | A `From` derive converts the variant its source type names | Accepted; extends 0113 and 0145; variant selection superseded by 0274; extended by 0437 |
| [0274](0274-a-from-derive-selects-its-variant-by-type-identity.md) | A `From` derive selects its variant by type identity | Accepted; supersedes the variant selection of 0209 and the erasure of `reflect.wrap` before checking in 0113; extends 0093; extended by 0437 |
| [0437](0437-enum-member-annotations-select-ordinary-display-and-from-derives.md) | Enum member annotations select ordinary Display and From derives | Accepted; extends 0113, 0145, 0209, 0274 and 0430 |
| [0213](0213-a-trait-may-be-implemented-for-a-callable-type.md) | A trait may be implemented for a callable type, keyed by its shape | Accepted; extends 0081, 0093 and 0148; parameter cap superseded by 0271; Duplicates clause superseded by 0272 |
| [0271](0271-a-callable-head-of-any-length-has-a-shape.md) | A callable head of any length has a shape | Accepted; supersedes the parameter cap of 0213 |
| [0214](0214-a-route-takes-a-function-whose-parameters-name-its-inputs.md) | A route is a function whose parameters name its inputs | Accepted; refines 0185; extends 0180; `where carries(request)` clause superseded by 0216; extended by 0410 |
| [0216](0216-a-carrier-type-supplies-its-signatures-default-contract.md) | A carrier type supplies its signatures' default contract | Accepted; supersedes the `where carries(request)` clause of 0214 |
| [0099](0099-a-phantom-parameter-carries-its-bound.md) | A phantom parameter carries its bound | Accepted; supersedes the bound clause of 0065; extended by 0254 |
| [0254](0254-a-newtype-takes-type-parameters.md) | A newtype takes type parameters | Accepted; extends 0065 and 0099; extended by 0255 |
| [0102](0102-computation-and-storage-representations-are-separate.md) | Computation and storage representations are separate | Accepted; extends 0028; partially supersedes 0031 and 0052 |
| [0104](0104-release-is-optional-and-never-scheduled.md) | Release is optional and never scheduled | Accepted; supersedes 0097, extends 0063; extended by 0103, 0158, 0184 and 0208 |
| [0184](0184-a-failure-holding-an-owned-value-settles-to-its-reason.md) | A failure holding an owned value settles to its reason | Accepted; extends 0104 and 0162; `http.Error` settling clause superseded by 0218 |
| [0218](0218-the-library-gives-up-no-value-at-question-mark.md) | The library gives up no value at `?`; `.settled()` says so | Accepted; extends 0162; supersedes the `http.Error` settling clause of 0184 |
| [0128](0128-qualified-enum-constructors-are-contextual-callables.md) | Qualified enum constructors are contextual callables | Accepted; extends 0105 and 0123; extended by 0144 |
| [0129](0129-struct-destructuring-may-infer-its-type.md) | Struct destructuring may infer its type | Accepted; extended by 0147, 0201 and 0224 |
| [0147](0147-a-borrowed-let-pattern-reads-a-stable-place.md) | A borrowed let pattern reads a stable place | Accepted; extends 0129; extended by 0178, 0201 and 0224 |
| [0130](0130-explicit-captures-use-inline-environments.md) | Explicit captures use inline environments | Accepted; supersedes the capture exclusion in 0105; read-only restriction superseded by 0131; extended by 0173 and 0193 |
| [0131](0131-closure-invocation-and-capture-ownership-are-independent.md) | Closure invocation and capture ownership are independent | Accepted; supersedes the read-only restriction in 0130; extends 0123 and 0124; extended by 0132, 0158 and 0173; stored inout capture clause superseded by 0193; `_inout` naming clause superseded by 0267 |
| [0193](0193-a-closure-may-hold-a-place-lent-inout.md) | A closure may hold a place lent `inout` | Accepted; supersedes the stored inout capture clause of 0131; extends 0123, 0124, 0130 and 0173; writer containment clause superseded by 0255 |
| [0132](0132-callable-results-separate-types-from-dependencies.md) | Callable results separate types from dependencies | Accepted; supersedes source-clause spelling in 0123; extends 0131; extended by 0144, 0164 and 0173 |
| [0158](0158-a-function-value-implements-release.md) | A function value implements Release | Accepted; extends 0104 and 0131; extended by 0173 |
| [0173](0173-a-capturing-closure-is-erased-into-allocator-owned-storage.md) | A capturing closure is erased into allocator-owned storage | Accepted; extends 0098, 0105, 0130, 0131, 0132 and 0158; extended by 0176, 0180 and 0193 |
| [0105](0105-callable-values-have-static-call-targets.md) | Callable values have static call targets | Accepted; extended by 0117, 0128, 0153, 0173, 0176 and 0177; capture exclusion superseded by 0130; conversion name equality superseded by 0136 |
| [0153](0153-an-inherent-impl-function-is-a-function-value.md) | An inherent implementation's function is a function value | Accepted; extends 0105; extended by 0176 |
| [0176](0176-a-function-name-is-a-value-its-uses-instantiate.md) | A function name is a value, and its uses instantiate it | Accepted; extends 0105, 0152, 0153 and 0173; extended by 0177; refined by 0181 |
| [0177](0177-a-parameter-name-is-a-label-not-part-of-a-function-type.md) | A parameter's name is a label, not part of a function type | Accepted; supersedes labels in callable identity from 0136; extends 0105 and 0176; extended by 0242 |
| [0114](0114-ownership-records-the-disposal-plan.md) | Ownership records the disposal plan that lowering emits | Accepted; refines 0034 and 0063 |
| [0115](0115-emission-reads-settled-semantic-answers.md) | Emission reads settled semantic answers | Accepted; extends 0048 |
| [0116](0116-external-mlir-tools-exchange-bytecode.md) | External MLIR tools exchange bytecode | Accepted; extends 0090 |
| [0117](0117-local-callable-selections-preserve-their-targets.md) | Local callable selections preserve their targets | Accepted; extends 0105 |
| [0118](0118-unobserved-array-initializers-are-omitted-during-lowering.md) | Unobserved array initializers are omitted during lowering | Accepted |
| [0119](0119-zeroed-allocation-facts-survive-opaque-calls.md) | Zeroed allocation facts survive opaque calls | Accepted |
| [0197](0197-a-checking-runtime-makes-a-use-of-freed-storage-abort.md) | A checking runtime makes a use of freed storage abort | Accepted; granted-address, corpus and skip clauses superseded by 0255 |
| [0256](0256-run-and-test-compile-unoptimised-build-ships-optimised.md) | `run` and `test` compile unoptimised; `build` ships optimised | Accepted; builds on 0090 and 0091; extended by 0324 |
| [0459](0459-ordinary-vector-growth-relocates-typed-live-prefixes.md) | Ordinary vector growth relocates typed live prefixes | Accepted; extends 0121 |
| [0121](0121-typed-storage-is-private-and-checked.md) | Typed storage is private and checked | Accepted; extends 0076 and 0088; storage lifetime clauses superseded by 0123; extended by 0459 and 0479 |
| [0111](0111-import-paths-are-root-relative.md) | Import paths are root-relative | Accepted; supersedes ADR 0032's descending-path clause; reserved-root sentence superseded by 0171; extended by 0229 |
| [0133](0133-empty-typed-storage-needs-no-allocation.md) | Empty typed storage needs no allocation | Accepted; supersedes mandatory backing-buffer shape in 0123; extends 0098 |
| [0136](0136-callback-binders-are-local-to-the-implementation.md) | Callback implementations choose local binders while contextual interfaces retain labels | Accepted; supersedes conversion name equality in 0105; refines 0077; extended by 0159; conversion contract equality superseded by 0159; labels in callable identity superseded by 0177 |
| [0159](0159-a-converted-function-fits-its-carries-bound.md) | A converted function fits its `carries` bound | Accepted; extends 0136; supersedes conversion contract equality in 0136; extended by 0164 |
| [0164](0164-a-trait-implementation-adopts-its-traits-contract.md) | A trait implementation adopts its trait's contract | Accepted; extends 0132 and 0159 |
| [0210](0210-receiver-wins-contract-inference-is-not-adopted.md) | Receiver-wins borrow-contract inference is not adopted | Accepted |
| [0137](0137-arrays-expose-checked-borrowed-slices.md) | Arrays expose checked borrowed slices | Accepted; extends 0061 and 0123; extended by 0166 and 0172 |
| [0138](0138-hash-maps-preserve-entry-ownership.md) | Hash maps preserve complete entry ownership | Accepted; extends 0082, 0103 and 0113; extended by 0139 |
| [0139](0139-default-implementations-follow-ordinary-selection.md) | Default implementations follow ordinary selection | Accepted; supersedes 0093 for defaults; extends 0081 and 0138 |
| [0148](0148-parameter-heads-match-complete-trait-keys.md) | Parameter-headed implementations match complete trait keys | Accepted; supersedes head/partition clauses in 0081 and 0093; derived-cycle clause superseded by 0165; disjointness refined by 0192; extended by 0213 |
| [0149](0149-local-array-literals-infer-written-lengths.md) | Local array literals infer written lengths | Accepted; extends 0061 and 0083; extended by 0198 |
| [0198](0198-array-literal-bindings-infer-written-lengths.md) | Array literal bindings infer written lengths | Accepted; extends 0061, 0083 and 0149 |
| [0166](0166-an-array-compares-through-its-slice-view.md) | An array compares, hashes and prints through its slice view | Accepted; extends 0061 and 0137; view rows superseded by 0307 |
| [0172](0172-an-array-reports-its-length.md) | An array reports its length | Accepted; extends 0061, 0083 and 0137 |
| [0192](0192-iterator-operations-belong-to-every-sequence.md) | Iterator operations belong to every sequence, and every iterator is a sequence | Accepted; builds on 0186 and 0187; refines 0148 and 0152; extended by 0203, 0245, 0306 and 0418; `_inout` forms superseded by 0267 |
| [0204](0204-mir-verification-re-derives-storage-safety.md) | MIR verification re-derives the storage safety ownership promised | Accepted; extends 0049 and 0050; extended by 0246 |
| [0257](0257-the-driver-keeps-the-checked-standard-library-on-disk.md) | The driver keeps the checked standard library on disk | Accepted |
| [0296](0296-a-command-answers-main-for-a-mistake-and-for-help.md) | A command answers `main` for a mistake and for help | Accepted |
| [0414](0414-typed-command-fields-share-one-parser.md) | Typed command fields share one parser | Accepted; extended by 0423, 0428, 0429 and 0431; extended by 0443, 0455, 0460 and 0461 |
| [0423](0423-derived-argument-records-share-typed-command-schema.md) | Derived argument records share the typed command schema | Accepted; extends 0414 and 0419; extended by 0428, 0429 and 0431; extended by 0443 |
| [0428](0428-enum-choices-and-subcommand-records-share-cli-schema.md) | Enum choices and subcommand records share the command schema | Accepted; extends 0414, 0421, 0422, 0423 and 0425; extended by 0429, 0430 and 0431 |
| [0431](0431-typed-repeated-fields-preserve-command-schema.md) | Typed repeated fields preserve the command schema | Accepted; extends 0414, 0423, 0428 and 0430; refined by 0434 |
| [0434](0434-named-relationships-keep-structural-field-identities.md) | Named relationships keep structural field identities | Accepted; refines 0431; extended by 0443 |
| [0443](0443-inline-argument-metadata-shares-the-typed-command-schema.md) | Inline argument metadata shares the typed command schema | Accepted; extends 0414, 0423, 0430 and 0434; extended by 0447, 0450, 0455, 0460 and 0461; partially superseded by 0462, 0463, 0464 and 0467 |
| [0447](0447-deferred-cli-decoding-proves-registered-type-identity.md) | Deferred CLI decoding proves registered type identity | Accepted; extends 0443 and 0255; witness representation superseded by 0456 |
| [0450](0450-reflected-construction-can-prioritize-annotated-fields.md) | Reflected construction can prioritize annotated fields | Accepted; extends 0142 and 0443; partially superseded by 0462 and 0466 |
| [0455](0455-canonical-text-preserves-typed-value-spellings.md) | Canonical text preserves typed value spellings | Accepted; extends 0414 and 0443 |
| [0456](0456-type-equality-witnesses-follow-emission-order.md) | Type equality witnesses follow emission order | Accepted; supersedes the witness representation clause of 0447 |
| [0460](0460-explicit-cli-versions-and-flattened-argument-groups-share-schema.md) | Explicit CLI versions and flattened argument groups share the schema | Accepted; extends 0414 and 0443 |
| [0461](0461-refinement-expectations-follow-concrete-types.md) | Refinement expectations follow concrete types | Accepted; extends 0414 and 0443 |
| [0462](0462-site-annotations-name-a-member.md) | Site annotations name a member | Accepted; partially supersedes 0443 and 0450; extended by 0463 and 0466 |
| [0463](0463-component-requirements-and-type-heads.md) | Component requirements and type heads | Accepted; extends 0462; partially supersedes 0443; extended by 0464, 0467 and 0468 |
| [0464](0464-reflected-product-field-names.md) | Reflected product field names | Accepted; extends 0463; partially supersedes 0443; extended by 0465 |
| [0465](0465-unique-reflected-names.md) | Unique reflected names | Accepted; extends 0464 |
| [0466](0466-site-annotations-resolve-declarations.md) | Site annotations resolve declarations | Accepted; extends 0462; partially supersedes 0450; extended by 0468 |
| [0467](0467-reflected-literal-requirements.md) | Reflected literal requirements | Accepted; extends 0463; partially supersedes 0443; extended by 0468 and 0472 |
| [0468](0468-structural-validation-follows-expansion.md) | Structural validation follows expansion | Accepted; extends 0424, 0463, 0466 and 0467 and supersedes the enum mapping restriction in 0141; extended by 0469 and 0470 |
| [0469](0469-reflect-trait-methods-through-static-companions.md) | Reflect trait methods through static companions | Accepted. Extends 0424 and 0468; extended by 0470 and 0471 |
| [0470](0470-scalar-predicates-in-structural-templates.md) | Scalar predicates in structural templates | Accepted. Extends 0468 and 0469 |
| [0471](0471-reflect-annotations-on-result-type-arguments.md) | Reflect annotations on result type arguments | Accepted. Extends 0469; extended by 0472 |
| [0472](0472-reflect-cases-of-result-arguments.md) | Reflect cases of result arguments | Accepted. Extends 0467 and 0471 |
| [0360](0360-softmax-compensates-axis-weight-sums.md) | Softmax compensates axis weight sums | Accepted. Extends 0339 |
| [0362](0362-matrix-programs-can-select-input-adjoints.md) | Matrix programs can select input adjoints | Accepted |
| [0363](0363-selected-matrix-replay-can-read-right-transposes-directly.md) | Selected matrix replay can read right transposes directly | Accepted. Extends 0342. Extended by 0366, 0399 and 0406. Leading-binding exception superseded by 0407 |
| [0364](0364-matrix-products-select-a-numerical-contract.md) | Matrix products select a numerical contract | Accepted. Extends 0342. Extended by 0381, 0406 and 0452. CPU provider and independent CPU adjoints superseded by 0482 |
| [0365](0365-blocked-matrix-sums-specify-their-order.md) | Blocked matrix sums specify their order | Accepted. Extends 0339 |
| [0366](0366-selected-matrix-replay-reads-row-group-windows-directly.md) | Selected matrix replay reads row-group windows directly | Accepted. Extends 0363 |
| [0367](0367-device-helpers-admit-homogeneous-records.md) | Device helpers admit homogeneous records | Accepted. Extends 0316 |
| [0368](0368-device-int64-and-float32-capabilities-are-independent.md) | Device Int64 and Float32 capabilities are independent | Accepted. Extends 0328 |
| [0369](0369-gpu-execution-selects-a-device-provider.md) | GPU execution selects a device provider | Proposed; extended by 0392, 0393, 0474 and 0478 |
| [0370](0370-selected-matrix-replay-joins-disjoint-slice-adjoints.md) | Selected matrix replay joins disjoint slice adjoints | Accepted |
| [0371](0371-device-maps-return-two-resident-results.md) | Device maps return two resident results | Accepted |
| [0372](0372-recorded-gelu-admits-a-qualified-gaussian-cdf-algorithm.md) | Recorded GELU admits a qualified Gaussian-CDF algorithm | Accepted; handwritten specialization superseded by 0482 |
| [0373](0373-recorded-causal-softmax-admits-qualified-row-algorithms.md) | Recorded causal softmax admits qualified row algorithms | Accepted; extended by 0476; handwritten specialization superseded by 0482 |
| [0374](0374-recorded-layer-normalization-admits-qualified-row-algorithms.md) | Recorded layer normalization admits qualified row algorithms | Accepted; extended by 0475; handwritten specialization superseded by 0482 |
| [0375](0375-native-gradient-peaks-preserve-folded-binary32-results.md) | Native gradient peaks preserve folded binary32 results | Accepted |
| [0376](0376-accelerated-softmax-adjoints-use-qualified-row-dots.md) | Accelerated softmax adjoints use qualified row dots | Accepted. Extended by 0404 |
| [0377](0377-native-compensated-sums-preserve-ordered-prefixes.md) | Native compensated sums preserve ordered prefixes | Accepted; extended by 0397; handwritten specialization superseded by 0482 |
| [0378](0378-native-philox-uses-explicit-checked-entry-sources.md) | Native Philox uses explicit checked entry sources | Accepted; handwritten specialization superseded by 0482 |
| [0381](0381-pending-operations-and-selections-own-execution.md) | Pending operations and selections own execution | Accepted; extends 0342 and 0364; extended by 0385 and 0394 |
| [0382](0382-model-parameters-outlive-graph-recordings.md) | Model parameters outlive graph recordings | Accepted; extends 0309; extended by 0383, 0384, 0387, 0391, 0477 and 0454 |
| [0383](0383-feed-forward-weights-use-output-major-layout.md) | Feed-forward weights use output-major layout | Accepted; extends 0342 and 0382 |
| [0384](0384-neural-network-layers-bind-persistent-parameters.md) | Neural-network layers bind persistent parameters | Accepted; extends 0382; extended by 0389 |
| [0385](0385-execution-plan-leases-track-retirement.md) | Execution-plan leases track retirement | Accepted; extends 0381; extended by 0388 |
| [0386](0386-executable-identity-is-bound-to-the-running-image.md) | Executable identity is bound to the running image | Accepted |
| [0387](0387-model-optimizer-state-follows-named-parameters.md) | Model optimizer state follows named parameters | Accepted; extends 0382; extended by 0388, 0392 and 0477 |
| [0388](0388-resident-training-plans-own-replays.md) | Resident training plans own replays | Accepted; extends 0385 and 0387; extended by 0389 |
| [0389](0389-cpu-training-plans-own-recordings.md) | CPU training plans own recordings | Accepted; extends 0384 and 0388; extended by 0480 |
| [0390](0390-paired-worker-views-write-direct-activation-results.md) | Paired worker views write direct activation results | Accepted; extends 0276 and 0309; extended by 0473 and 0479 |
| [0391](0391-model-state-dictionaries-preserve-canonical-aliases.md) | Model state dictionaries preserve canonical aliases | Accepted; extends 0382 |
| [0392](0392-pair-resident-finite-checks-before-publication.md) | Pair resident finite checks before publication | Accepted; extends 0369 and 0387; extended by 0396 |
| [0393](0393-admit-direct-32-aligned-mps-contractions.md) | Admit direct 32-aligned MPS contractions | Accepted; extends 0369; extended by 0478 |
| [0394](0394-device-zips-carry-bounded-uniform-scalars.md) | Device zips carry bounded uniform scalars | Accepted; extends 0310 and 0381; extended by 0395 |
| [0395](0395-resident-adamw-fuses-rounded-intermediates.md) | Resident AdamW fuses rounded intermediates | Accepted; extends 0394 |
| [0396](0396-accumulate-resident-finite-failures-in-one-flag.md) | Accumulate resident finite failures in one flag | Accepted; extends 0392 |
| [0397](0397-native-ordered-sums-preserve-scalar-prefixes.md) | Native ordered sums preserve scalar prefixes | Accepted; extends 0377; extended by 0398; handwritten specialization superseded by 0482 |
| [0398](0398-native-ordered-sum-prefixes-group-loads.md) | Native ordered sum prefixes group loads | Accepted; extends 0397; handwritten specialization superseded by 0482 |
| [0399](0399-selected-replay-fuses-exclusive-relu-bias-and-pullback.md) | Selected replay fuses exclusive ReLU bias and pullback | Accepted; extends 0363 |
| [0400](0400-group-native-finite-pair-submissions.md) | Group native finite pair submissions | Accepted. Extended by 0403 |
| [0401](0401-shared-input-zips-retain-independent-results.md) | Shared-input zips retain independent results | Accepted. Extended by 0402 |
| [0402](0402-dependent-zips-share-a-command-with-private-scratch.md) | Dependent zips share a command with private scratch | Accepted. Extends 0401. Extended by 0403 and 0405 |
| [0403](0403-native-uniform-map-groups-publish-independent-results.md) | Native uniform map groups publish independent results | Accepted. Extends 0400 and 0402. Extended by 0405 |
| [0404](0404-ordered-softmax-adjoint-fallback-parallelizes-rounded-products.md) | Ordered softmax adjoint fallback parallelizes rounded products | Accepted. Extends 0376; handwritten specialization superseded by 0482 |
| [0405](0405-native-uniform-zip-programs-publish-selected-destinations.md) | Native uniform zip programs publish selected destinations | Accepted. Extends 0402 and 0403 |
| [0406](0406-selected-matrix-products-consume-both-transposed-layouts.md) | Selected matrix products consume both transposed layouts | Accepted. Extends 0363 and 0364. Leading-binding exception superseded by 0407. Extended by 0408 |
| [0407](0407-exclusive-binding-transposes-are-selected-directly.md) | Exclusive binding transposes are selected directly | Accepted. Partially supersedes 0363 and 0406. Extended by 0408 |
| [0408](0408-selected-products-can-publish-transposed-results-directly.md) | Selected products can publish transposed results directly | Accepted. Extends 0406 and 0407 |
| [0409](0409-graph-numerics-inherit-a-shared-policy.md) | Graph numerics inherit a shared policy | Accepted; extended by 0477 |
| [0473](0473-typed-elementwise-operations-share-storage-polymorphic-entry-points.md) | Typed elementwise operations share storage-polymorphic entry points | Accepted; extends 0309, 0310, 0329 and 0390; extended by 0435 |
| [0474](0474-execution-device-requests-select-a-backend-per-instance.md) | Execution device requests select a backend per instance | Accepted; extends 0369; extended by 0435 |
| [0475](0475-native-layer-normalization-preserves-ordered-forward-statistics.md) | Native layer normalization preserves ordered forward statistics | Accepted; extends 0374; handwritten specialization superseded by 0482 |
| [0476](0476-native-softmax-preserves-ordered-probability-statistics.md) | Native softmax preserves ordered probability statistics | Accepted; extends 0373; extended by 0458; handwritten specialization superseded by 0482 |
| [0458](0458-excluded-softmax-weights-do-not-advance-compensation.md) | Excluded softmax weights do not advance compensation | Accepted; extends 0476; handwritten specialization superseded by 0482 |
| [0477](0477-module-specifications-build-owned-trainers.md) | Module specifications build owned trainers | Accepted; extends 0382, 0387 and 0409; extended by 0480 and 0454 |
| [0454](0454-structural-models-derive-canonical-parameter-paths.md) | Structural models derive canonical parameter paths | Accepted; extends 0382, 0477 and 0449; extended by 0457 |
| [0457](0457-reuse-structural-parameter-name-storage.md) | Reuse structural parameter name storage | Accepted; extends 0454 |
| [0478](0478-native-metal-prefers-qualified-mps-products.md) | Native Metal prefers qualified MPS products | Accepted; extends 0369 and 0393 |
| [0479](0479-checked-float-tail-initialization-publishes-after-workers.md) | Checked float-tail initialization publishes after workers | Accepted; extends 0121 and 0390 |
| [0480](0480-prepared-indexed-training-accumulates-physical-batches.md) | Prepared indexed training accumulates physical batches | Accepted; extends 0389 and 0477; extended by 0446; phase timing superseded by 0483 |
| [0435](0435-execution-contexts-reuse-ordinary-numerical-functions.md) | Execution contexts reuse ordinary numerical functions | Accepted; extends 0473 and 0474; extended by 0436, 0481 and 0439 |
| [0436](0436-function-gradients-select-recorded-inputs.md) | Function gradients select recorded inputs | Accepted; extends 0435; extended by 0438 |
| [0481](0481-shape-aware-matrices-share-execution-storage.md) | Shape-aware matrices share execution storage | Accepted; extends 0435 |
| [0482](0482-linea-owns-computational-algorithms.md) | Linea owns computational algorithms | Accepted; supersedes the CPU provider and independent CPU adjoints in 0364 and handwritten specializations in 0372, 0373, 0374, 0377, 0378, 0397, 0398, 0404, 0458, 0475 and 0476 |
| [0483](0483-training-observes-published-gradients.md) | Training observes published gradients | Accepted; supersedes phase timing in 0480 and 0446 |
| [0438](0438-scalar-recording-uses-verified-mir-and-the-gradient-tape.md) | Scalar recording uses verified MIR and the gradient tape | Accepted; extends 0436 |
| [0439](0439-indexed-forward-plans-snapshot-authoritative-model-values.md) | Indexed forward plans snapshot authoritative model values | Accepted; extends 0435; extended by 0440, 0445, 0446 and 0448 |
| [0440](0440-resident-row-stores-preserve-exclusive-destinations.md) | Resident row stores preserve exclusive destinations | Accepted; extends 0439; extended by 0441 |
| [0441](0441-logical-prefix-products-own-resident-attention-publication.md) | Logical prefix products own resident attention publication | Accepted; extends 0440; extended by 0445 |
| [0445](0445-decoder-segments-share-cache-publication-and-recorded-execution.md) | Decoder segments share cache publication and recorded execution | Accepted; extends 0439 and 0441 |
| [0446](0446-prepared-training-records-one-objective-on-each-backend.md) | Prepared training records one objective on each backend | Accepted; extends 0480 and 0439; extended by 0452; phase timing superseded by 0483 |
| [0448](0448-indexed-window-scoring-observes-per-target-losses.md) | Indexed window scoring observes per-target losses | Accepted; extends 0439 |
| [0452](0452-strict-recorded-contractions-preserve-live-adjoint-seeds.md) | Strict recorded contractions preserve live adjoint seeds | Accepted; extends 0364 and 0446 |
| [0361](0361-profiling-origins-link-recorded-and-executed-operations.md) | Profiling origins link recorded and executed operations | Accepted |
| [0451](0451-structural-templates-inherit-provided-operations.md) | Structural templates inherit provided operations | Accepted; extends 0113; extended by 0449 |
| [0449](0449-structural-product-type-folds-answer-associated-types.md) | Structural product type folds answer associated types | Accepted; extends 0113, 0142 and 0451; extended by 0454 |

## Open questions

Decisions deliberately not made yet — pipeline order of normalisation and
resolution, where ownership is represented, and the name of the post-semantic
representation. Each becomes a record here when its stage arrives, and each has **a question
that settles it**:

- Order of normalisation and resolution: does any planned desugaring require
  semantic information?
- Where ownership is represented: do ownership constructs conflict with what
  optimisation passes need from MIR?
- The name of the post-semantic representation: "Typed HIR" understates a
  representation that carries resolved names, inferred types, instantiated
  generics, ownership facts and monomorphisation state; "Semantic IR" is the
  working name.

Nine further questions have been identified but not yet scheduled.

How **incremental compilation** interacts with
[0012](0012-immutable-representations.md), which a rebuild-and-swap model
preserves and in-place patching does not.

What **identifies a declaration across two compilations**, which
[0009](0009-stable-ids-across-passes.md) does not answer: its IDs are positions,
and a position moves when anything is written above it.

Read-only observations and their allocator lifetime model are decided by
[0123](0123-observations-carry-owner-dependencies-through-callable-contracts.md).
Writable stored observations remain outside that decision.

What **records which implementation answered a settled reference at a call**,
which [0048](0048-one-question-has-one-answer.md) leaves with no answer to read.
`Self.Item` written inside an implementation is settled by that implementation
and is recorded against the token that wrote it, so one table says what it
means. Written in a trait's own *signature* it means whatever the call settled
`Self` to, which is a different type per call — so it is deliberately recorded
nowhere, because a table keyed by the token would hold the last call's answer
for a signature every implementation shares. The consequence is that the
signature half is checked by nothing: the conformance property
`settled_refs` compares a recorded settled reference against the text of the
implementation that settles it, and reports the signature half as passed over
on a line of its own. What would settle it is a record keyed by the *call*
rather than by the token, which is the same key `call_impls` already uses to say
which implementation a call reaches; whether one table should answer both, or
whether a settled reference's answer belongs beside the call's implementation
rather than beside it, is the question.

A reference read through a **bound** is recorded, and is checked as far as the
record goes. What the checker writes against the token there is the key the
instantiation will settle — the trait the bound named, the member, and the
parameter standing for the type — and the property derives that key a second
time from the source: which of the parameter's bounds names a trait declaring
the name. So reading a reference through the wrong bound is caught, and the
counts say how many were checked that way. What each instantiation settles the
key *to* is the half nothing records, which is the same question as above with
the same answer missing.

This no longer blocks generic iteration. A call whose key holds a type parameter
— `fn each[S: Sequence](read s: S)`, whose body calls an operation answering
`Self.Item` with `Self` still a parameter — stands for the key itself while the
body is checked once, and each instantiation settles it through the
implementation the argument names. What is open is what checks the answer, not
whether there is one.

Whether **a contract source may name a variant**, as `carries(.Err: self.Err)`.
`Result.settled` and `map_err` can only write `carries(.Err: self)`, so the
error side is taken to carry whatever the success side borrowed; recorded in
[0184](0184-a-failure-holding-an-owned-value-settles-to-its-reason.md#open-questions).

Whether **the entry wrapper should be a function the compiler builds rather than
text it prints.** The C entry point is written straight to the output after the
module has been emitted, so it is the one function in a program that the
emission verifier, the duplicate-symbol check and `dump-mir`
never see. It is nine lines and it is the same nine lines in every program,
which is why printing it was enough; the cost is that
[0049](0049-generated-code-is-verified-before-it-is-emitted.md) is now true of
everything the compiler emits except one function. What settles it is whether
the wrapper ever varies — a program with no `main`, which the test runner needs,
is the first thing that would make it.

Whether **a contract may be gated on a type**, so that `iter.extend` drops
its retention for an instantiation whose `Item` is `Owned`; recorded in
[0221](0221-owned-admits-a-type-that-can-carry-no-borrow.md#open-questions).

None of them is answered here. The third came close: a buffered writer, `slice`, and building text from
computed bytes appeared to reach it together, and on inspection only the last
one does. They are recorded so that whoever reaches them finds the questions
already asked rather than a record implying they were settled.
