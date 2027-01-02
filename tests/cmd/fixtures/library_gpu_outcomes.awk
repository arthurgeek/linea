# Only the named GPU results vary with host capability. Preserve every other byte.
BEGIN {
    gpu["gpu.resident classification preserves ties and rejects nonfinite scores anywhere in a row"] = 1
    gpu["nn.resident predictors remain reusable after rejected inputs"] = 1
    gpu["nn.regression GPU averages over rows and outputs"] = 1
    gpu["nn.decoder profile resident activation reductions count signed zeros and reject nonfinite input"] = 1
    gpu["nn.autoregressive resident generation agrees with repeated full-prefix inference"] = 1
    gpu["gpu.resident matrix program replays exact mean division and empty group adjoints"] = 1
    gpu["gpu.resident matrix program replays planned axis sums and seeded adjoints"] = 1
    gpu["gpu.resident row overwrite preserves prefix suffix and wide element bits"] = 1
    gpu["gpu.resident row overwrite copies multiple workgroups and a partial tail"] = 1
    gpu["nn.indexed forward plan refreshes class labels and refuses invalid samples before mutation"] = 1
    gpu["nn.indexed forward plan snapshots current weights and replays changing coordinates"] = 1
    gpu["tensor.execution.fixed and runtime-row matrices retain checked shapes on GPU"] = 1

    gpu["tensor.execution.resident function differentiation inherits numerical execution policy"] = 1
    gpu["tensor.execution.ordinary GPU outer context reuses resident axes and explicitly reads back"] = 1
    gpu["tensor.execution.execution context recorded differentiation retains GPU inputs and results"] = 1
    gpu["tensor.execution.ordinary execution context reuses resident functions and rejects mixed devices"] = 1
    gpu["gpu.fixed matrix downloads decode arena booleans and empty matrices"] = 1
    gpu["gpu.fixed matrix downloads reuse host storage and check both dimensions before reading"] = 1
    gpu["gpu.ready starts independent pending chains from immutable resident storage"] = 1
    gpu["gpu.learning rate uses completed resident Adam steps without downloading moments"] = 1
    gpu["gpu.parameter groups keep the restored schedule in resident Adam moments"] = 1
    gpu["gpu.pending broadcast zip consumes two live branches with compact row factors"] = 1
    gpu["gpu.pending broadcast zip preserves nontrailing expansion and rejects incompatible axes"] = 1
    gpu["gpu.pending broadcast zip repeats compact values over a trailing suffix in operand order"] = 1
    gpu["gpu.pending uniform zip preserves operand order and the runtime scalar"] = 1
    gpu["gpu.pending uniform zip reads an earlier value of its own advancing chain"] = 1
    gpu["gpu.pending uniform zip refuses equal counts with incompatible shapes"] = 1
    gpu["gpu.pending uniform zip rejects a saved shape mismatch without consuming the producer"] = 1
    gpu["gpu.queued Adam moments reject incompatible destinations before changing them"] = 1
    gpu["gpu.queued Adam moments resume CPU training and preserve the clock and orientation"] = 1
    gpu["gpu.queued Adam moment upload retains bitwise snapshots after host changes and release"] = 1
    gpu["gpu.queued AdamW scales a large gradient before the square overflows"] = 1
    gpu["gpu.queued affine layer normalization and its three gradients match the reference"] = 1
    gpu["gpu.queued cross entropy matches the CPU gradient on asymmetric class rows"] = 1
    gpu["gpu.queued layer normalization rejects invalid epsilon and incompatible backward rows"] = 1
    gpu["gpu.resident global clipping accepts empty groups and zero gradients"] = 1
    gpu["gpu.resident global clipping combines an odd number of tensors"] = 1
    gpu["gpu.resident global clipping combines different shapes and keeps the original chains"] = 1
    gpu["gpu.resident global clipping measures a subnormal without squaring it directly"] = 1
    gpu["gpu.resident global clipping preserves arena loans and handles empty tensors"] = 1
    gpu["gpu.resident global clipping rejects nonfinite gradients before updates"] = 1
    gpu["gpu.resident global clipping returns allocation failure without losing the gradient"] = 1
    gpu["gpu.resident global clipping scales before squaring and avoids a vanishing multiplier"] = 1
    gpu["gpu.resident casts round integer ties to even and preserve shape"] = 1
    gpu["gpu.queued AdamW preserves two resident moments across consecutive steps"] = 1
    gpu["gpu.queued AdamW rejects invalid settings and inconsistent shapes"] = 1
    gpu["gpu.queued AdamW resolves gradients around epsilon against a Float64 reference"] = 1
    gpu["gpu.queued saved maps leave the producer available for advancement"] = 1
    gpu["gpu.queued uniform pairs preserve argument order and producer advancement"] = 1
    gpu["gpu.queued cross entropy stages one index per row and preserves single class failures"] = 1
    gpu["gpu.queued retained branches preserve the source and scatter duplicate rows in order"] = 1
    gpu["gpu.queued retained invalid permutations and indices leave the producer usable"] = 1
    gpu["gpu.pending broadcast expands an embedding row before a resident map"] = 1
    gpu["gpu.pending reshape returns the same operation on a shape error"] = 1
    gpu["gpu.queued retained reduction rejects repeated axes and leaves the producer usable"] = 1
    gpu["gpu.queued retained reductions branch without consuming the original chain"] = 1
    gpu["gpu.queued causal softmax backward keeps masked gradients at zero"] = 1
    gpu["gpu.queued causal softmax normalizes large logits and leaves masked positions at zero"] = 1
    gpu["gpu.queued cross entropy from large logits returns the mean loss and scaled gradients"] = 1
    gpu["gpu.queued cross entropy marks nonfinite logits without contaminating other row gradients"] = 1
    gpu["gpu.queued cross entropy preserves finite means of extreme row losses"] = 1
    gpu["gpu.queued cross entropy preserves tiny losses and both signed gradients"] = 1
    gpu["gpu.queued masked softmax handles interior axes and fully masked lines"] = 1
    gpu["gpu.queued masked softmax retains small weights around a dominant score"] = 1
    gpu["gpu.SIMD GPU Float32 operations and helper calls preserve raw component bits"] = 1
    gpu["gpu.an arena handle copies rows directly without changing their bits"] = 1
    gpu["gpu.an arena opens without committing bytes and rejects a zero budget reservation"] = 1
    gpu["gpu.reset permits another epoch after the last observation"] = 1
    gpu["gpu.resident tensor broadcast preserves arena allocation and empty scalar shapes"] = 1
    gpu["gpu.resident tensor broadcast preserves wide bits across an interior axis"] = 1
    gpu["gpu.compiled maps preserve composition reduction and product order"] = 1
    gpu["gpu.compiled zip maps the ordered difference and refuses unequal shapes"] = 1
    gpu["gpu.deferred compiled matrix epilogue runs after the complete dot product"] = 1
    gpu["gpu.deferred compiled matrix join applies its epilogue to both mapped inputs"] = 1
    gpu["gpu.deferred compiled reduction applies the seed to mapped values"] = 1
    gpu["gpu.deferred compiled zip joins both mapped branches in operand order"] = 1
    gpu["gpu.deferred compiled zip maps the difference after its predecessor"] = 1
    gpu["gpu.pending compiled matrix epilogue runs after the complete dot product"] = 1
    gpu["gpu.pending compiled matrix join applies its epilogue to both mapped inputs"] = 1
    gpu["gpu.pending compiled reduction applies the seed to mapped values"] = 1
    gpu["gpu.pending compiled zip joins both mapped branches in operand order"] = 1
    gpu["gpu.pending compiled zip maps the difference after its predecessor"] = 1
    gpu["gpu.completed map preserves GPU subnormals and refuses unsupported ordinary bodies"] = 1
    gpu["gpu.matrix dimensions follow nested array lengths"] = 1
    gpu["gpu.matrix execution plan bounds and recycles leased workspaces"] = 1
    gpu["gpu.opening a device reports unavailable capability or owns a device"] = 1
    gpu["gpu.pending batched products preserve batch order and reject oversized results"] = 1
    gpu["gpu.pending left transposed products preserve rectangular batched layouts and fallback"] = 1
    gpu["gpu.pending maps publish the final result after dependent dispatch"] = 1
    gpu["gpu.pending ordinary matrix product preserves policy and rectangular geometry"] = 1
    gpu["gpu.pending row gather stages host indices before a dependent map"] = 1
    gpu["gpu.pending row scatter stages indices and accumulates in source order"] = 1
    gpu["gpu.projected uploads hold device inputs through pending zip settlement"] = 1
    gpu["gpu.raw byte downloads preserve the complete device representation"] = 1
    gpu["gpu.typed resident Boolean masks preserve logical values and device words"] = 1
    gpu["gpu.upload preserves raw bits and checks zero dimensions before overflow"] = 1
    gpu["gpu.resident Float32 logarithm matches CPU bits and a decimal oracle"] = 1
    gpu["gpu.resident batched matmul isolates batch offsets and initializes empty contractions"] = 1
    gpu["gpu.resident batched matmul rejects mismatched storage and overflowing output bytes"] = 1
    gpu["gpu.resident broadcast zip aligns trailing axes and preserves operand order"] = 1
    gpu["gpu.resident queued clipping handles empty zero and invalid groups"] = 1
    gpu["gpu.resident queued clipping preserves a normal product with a tiny factor"] = 1
    gpu["gpu.resident queued clipping shares one multiplier across independent shapes"] = 1
    gpu["gpu.resident row softmax matches host bits and handles exceptional values"] = 1
    gpu["gpu.resident GELU map and backward zip preserve preactivation signs and tails"] = 1
    gpu["gpu.dropout device bypass avoids submission and enabled masks check extents"] = 1
    gpu["gpu.dropout device keeps Philox masks resident for both directions"] = 1
    gpu["gpu.queued layer normalization preserves mixed magnitude adjoints"] = 1
    gpu["gpu.queued AdamW marks unrepresentable stored variance on the affected weights"] = 1
    gpu["gpu.resident finite checks preserve pending ownership across mixed shapes"] = 1
    gpu["gpu.resident finite checks retain early and late failures across lanes"] = 1
    gpu["gpu.dropout offsets retain all lanes across a workgroup and high counter carry"] = 1
    gpu["gpu.dropout queued attention retains original probabilities for score gradients"] = 1
    gpu["gpu.dropout queued backward rejects a different shape even on bypass"] = 1
    gpu["gpu.dropout queued forward and backward share one mask or bypass both"] = 1
    gpu["gpu.accelerated GELU replay preserves guarded values and bounds ordinary rounding"] = 1
    gpu["gpu.accelerated causal softmax replay honors supplied mask and exceptional adjoint"] = 1
    gpu["nn.sampled classification retries across an epoch with the same complete checkpoint"] = 1
    gpu["nn.external callback progress is independent of committed training progress"] = 1
    gpu["gpu.indexed generation reads each argument and writes only the result"] = 1
    gpu["gpu.resident layer normalization retains ordered exceptional row and adjoint results"] = 1
    gpu["gpu.dependent uniform zip preserves the rounded intermediate and weight"] = 1
    gpu["gpu.uniform zip program preserves three published rounded results"] = 1
    gpu["gpu.grouped gradient means preserve order shape and independently rounded values"] = 1
    gpu["gpu.shared uniform zip preserves both independently rounded results"] = 1
    gpu["gpu.softmax adjoint rejected rows preserve exact ordered rounding"] = 1
    gpu["gpu.accelerated softmax adjoint agrees with an independent row dot"] = 1
    gpu["gpu.device identity survives reopening on the same execution configuration"] = 1
    gpu["gpu.device split map retains both result generations for independent consumers"] = 1
    gpu["gpu.dropout device matches exact masks for extreme probabilities"] = 1
    gpu["gpu.gpu completion keeps arena storage live until settlement"] = 1
    gpu["gpu.gpu completion without a result preserves both queued consumers"] = 1
    gpu["gpu.gpu completion without a result settles an unconsumed operation"] = 1
    gpu["gpu.layer normalization backward preserves subnormal upstream values across independently prepared states"] = 1
    gpu["gpu.matrix program warmup deduplicates shapes and includes reverse products"] = 1
    gpu["gpu.prepared matrix transposes are reused only for the exact source storage"] = 1
    gpu["gpu.queued blocked matrix sums preserve retained producers and grouping"] = 1
    gpu["gpu.queued optimizer detects invalid moments without replacing the CPU checkpoint"] = 1
    gpu["gpu.queued optimizer follows all six CPU rules through schedule and restoration"] = 1
    gpu["gpu.queued optimizer publishes a complete group only after the last download validates"] = 1
    gpu["gpu.queued optimizer rejects incompatible clocks shapes rates and rules before publication"] = 1
    gpu["gpu.queued retained broadcasts read the saved row across rank changes"] = 1
    gpu["gpu.resident compensated sums preserve ordered Float32 prefixes"] = 1
    gpu["gpu.resident finite checks retain failures across 1, 64 and 1024 lanes"] = 1
    gpu["gpu.resident fused GELU pullback preserves separate slope and multiplication bits"] = 1
    gpu["gpu.resident gradient peak preserves first NaN in the historical fold order"] = 1
    gpu["gpu.resident gradient peak preserves unaligned subnormal magnitude"] = 1
    gpu["gpu.resident matrix normalization branches preserve their source through both pullbacks"] = 1
    gpu["gpu.resident matrix pullback combines tied lookup and projection gradients for repeated tokens"] = 1
    gpu["gpu.resident matrix pullback excludes nonfinite seeds across two softmax axes"] = 1
    gpu["gpu.resident matrix pullback rebinds affine normalization and skips detached statistics"] = 1
    gpu["gpu.resident matrix pullback rebinds class labels and scales a transposed mean loss"] = 1
    gpu["gpu.resident matrix pullback rebinds weights and computes the shared residual derivative"] = 1
    gpu["gpu.resident matrix pullback reduces a broadcast bias after exact GELU"] = 1
    gpu["gpu.resident matrix pullback replays causal attention with shared queries and keys"] = 1
    gpu["gpu.resident matrix pullback reuses a fresh attention dropout mask in both passes"] = 1
    gpu["gpu.resident matrix pullback reverses packed column gathers and scatters in an arena"] = 1
    gpu["gpu.resident matrix pullback splits and rejoins two causal heads on device"] = 1
    gpu["gpu.resident matrix pullback validates arena labels before queuing row losses"] = 1
    gpu["gpu.resident matrix retained pair reads a matrix twice and leaves its original chain usable"] = 1
    gpu["gpu.resident matrix saved concatenation and broadcast preserve order and shared producers"] = 1
    gpu["gpu.resident queued clipping includes every lane of a large aligned gradient"] = 1
    gpu["gpu.resident scalar collection writes ordered slots and reuses its buffer"] = 1
    gpu["gpu.resident selected matrix replay keeps requested values and settles shared inputs"] = 1
    gpu["gpu.resident stacked matrix replay can read one batched producer twice"] = 1
    gpu["gpu.resident strided copy preserves large tiled packed and fallback layouts"] = 1
    gpu["gpu.retained dense result combines compact columns without advancing either producer"] = 1
    gpu["gpu.selected matrix replay fuses disjoint padded adjoints with exact zero addition"] = 1
    gpu["gpu.selected matrix replay opts into blocked broadcast adjoints"] = 1
    gpu["gpu.selected matrix replay reads a permuted column slice directly"] = 1
    gpu["gpu.selected matrix replay shares GELU slope only with an exclusive source slot"] = 1
    gpu["gpu.selected preparation skips exclusive binding transposes and preserves pinned ones"] = 1
    gpu["gpu.selected transposed product outputs preserve rounded rectangular contractions"] = 1
    gpu["gpu.selected warmup distinguishes stacked transposes and inherits the resolved arithmetic"] = 1
    gpu["gpu.target accumulation consumes invalid pending inputs without publishing a mean"] = 1
    gpu["gpu.target accumulation queues an uneven mean before one resident step"] = 1
    gpu["nn.queued feed forward computes every adjoint"] = 1
    gpu["nn.resident plan inherits strict recording and permits deliberate override"] = 1
    gpu["nn.resident plan maps a parameter after a constant input"] = 1
    gpu["nn.resident projected attention matches every CPU projection adjoint"] = 1
    gpu["nn.resident trainer disabled clipping still rejects nonfinite gradients"] = 1
    gpu["nn.resident trainer refuses nonfinite loss before publishing any weight"] = 1
    gpu["nn.resident trainer reports target-weighted unequal microbatch losses"] = 1
    gpu["gpu.paired finite checks preserve both retained inputs and reject exceptional words"] = 1
    gpu["gpu.pending multi-uniform zip retains both producers and rejects incompatible shapes"] = 1
    gpu["gpu.single target batch mean preserves the ordered rounded scale and divide"] = 1
    gpu["nn.resident training plan owns non-prefix bindings and reuses both replay depths"] = 1
    gpu["nn.resident training plan validates a replacement model and device"] = 1
    gpu["nn.supervised minibatches refresh features and labels without changing the compiled model"] = 1
    gpu["nn.classification evaluation retains logits and loss from the same CPU and resident model"] = 1
    gpu["nn.classification batch metrics refresh resident features and targets with one plan"] = 1
    gpu["gpu.GPU generic tensor maps and zips admit integer and Boolean callbacks"] = 1
    gpu["gpu.GPU outer map preserves empty geometry and refuses foreign devices"] = 1
    gpu["gpu.GPU outer map shares the CPU algorithm and chains resident output"] = 1
    gpu["gpu.GPU typed tensor map and zip share an algorithm and preserve mixed resident output"] = 1
    gpu["gpu.accelerated masked softmax preserves ordered finite row statistics"] = 1
    gpu["gpu.explicit execution device requests report the actual selected backend"] = 1
    gpu["gpu.resident generic tensor outer map preserves types and shape"] = 1
    gpu["nn.indexed GPU microbatches publish one clipped effective update at either replay depth"] = 1
    gpu["nn.indexed supervised fit shares sampled updates and complete state on CPU and GPU"] = 1
    gpu["nn.joined resident trainer uploads the authoritative model instead of captured weights"] = 1
    gpu["nn.scoped changing GPU batches agree exactly with direct supervised fit"] = 1
    gpu["gpu.GPU finite scalar predicate retains resident Boolean results across IEEE boundaries"] = 1
    gpu["gpu.consuming pending reshape settles both invalid head geometries and retains the producer"] = 1
    gpu["gpu.managed attention cache prefill append reset and retained publication"] = 1
    gpu["gpu.resident multihead prefill and advance publish each head together"] = 1
    gpu["gpu.resident prefix products read only live cache rows in either layout"] = 1
    gpu["nn.cached resident decoder composes two heads over an independent model definition"] = 1
    gpu["nn.packed tied resident decoder preserves cached append and rolling position reset"] = 1
    gpu["nn.resident indexed forward takes two selected outputs and recycles one replay"] = 1
    gpu["nn.resident projected head reuses its cache and matches independent attention"] = 1
    gpu["nn.resident recorded dense input takes a pending producer without host readback"] = 1
    gpu["gpu.resident row class losses retain extreme and tiny losses without gradients"] = 1
    gpu["nn.indexed resident row-loss failure after admission settles the replay and invalidates the plan"] = 1
    gpu["nn.resident indexed window scoring excludes nonfinite padding but refuses scored rows"] = 1
    gpu["gpu.resident seeded matrix contraction preserves live ordered accumulators"] = 1
    gpu["nn.resident indexed later-root refusal preserves the next selected replay"] = 1
    gpu["nn.resident strict recorded derivative retains the live contraction seed"] = 1
    gpu["gpu.masked pending softmax omits excluded compensation terms and preserves visible zero weights"] = 1
    gpu["gpu.masked softmax preserves the ordered fold through holes and SIMD boundaries"] = 1
    gpu["gpu.ordered layer normalization preserves the square boundary and V9 width"] = 1
    gpu["gpu.pending transposed row products keep batches separate and exceptional dots strict"] = 1
    gpu["gpu.recorded Strict masked softmax does not fold excluded padding"] = 1
    for (name in gpu) named_gpu++
}
pending_blank && !/^[0-9]+ passed, / { bad = 1 }
pending_skip {
    pending_skip = 0
    if ($0 == "        GPU device unavailable") next
    bad = 1
}
/^        GPU device unavailable$/ { bad = 1 }
substr($0, 7) in gpu {
    name = substr($0, 7)
    if (seen[name]++ || ($1 != "ok" && $1 != "SKIP")) {
        bad = 1
        print
        next
    }
    observed++
    if ($1 == "ok") observed_pass++
    pending_skip = $1 == "SKIP"
    if (pending_skip) skipped_gpu++
    print "GPU   " name
    next
}
/^ok    / { observed++; observed_pass++ }
/^(SKIP|FAIL)  / { bad = 1 }
/^$/ {
    if (pending_blank) bad = 1
    pending_blank = 1
    next
}
/^[0-9]+ passed, [0-9]+ failed(, [0-9]+ skipped)?$/ {
    if (!pending_blank) bad = 1
    pending_blank = 0
    summaries++
    skipped = NF == 6 ? $5 : 0
    passed += $1
    total_skipped += skipped
    if ($3 != 0 || total_skipped != skipped_gpu || observed != passed + total_skipped || observed_pass != passed) bad = 1
    next
}
{ print }
END {
    for (name in gpu) if (seen[name] != 1) bad = 1
    if (summaries != (parts ? parts : 1) || observed != expected || pending_blank || pending_skip || bad) exit 1
    print ""
    print "non-GPU: " passed - (named_gpu - skipped_gpu) " passed, 0 failed"
}
