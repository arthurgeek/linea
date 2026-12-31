# Native runtime migration

[ADR 0482](adr/0482-linea-owns-computational-algorithms.md) governs this
inventory. The supplied audit compared `771fed229` and `bfc5bab13`.
The working-tree index records named definitions, including static helpers and
embedded device entries. Numbers in parentheses give source lines at review.
Conditional definitions can have multiple locations. An equivalent identifies
the public surface or a reference calculation. It may still call the native
boundary. The reviewed source manifest in `build/native-boundary.txt` also
covers declarations, templates without functions and the compiler authority
tables. Generated artifacts, test oracles and third-party libraries are outside
the production index.

The boundary test walks the repository, including new source directories.
Its exclusions cover independent test inputs, generated Tree-sitter output,
the Zig dependency cache, local build products, other checkouts and the
ignored measurement harness. It pins device generators, native sources,
authority tables and complete library files containing foreign declarations
or numerical policies. Zig token checks cover multiline declaration lookups
and indirect references. The manifest requires review of changes to the
pinned files. New embedded code still requires human review, particularly
when its source is assembled dynamically.

The feature revision contained 21,088 lines of production runtime C. This
working tree contains 19,753 across the same 24 files, excluding tests and
headers. All 16 standalone Metal files and four embedded shader entries
were removed. The remaining embedded entry is `linea_matrix_product`.
The C count excludes the embedded shaders and the handwritten device
templates. The function index includes those implementations separately.

## Migration order

1. **Direct replacements.** Move expressible calculations to Linea, starting
   with scalar classification. Rounding and power parity now use Linea.
   Finite checks and gradient maxima now use the standard resident folds.
   Use `Float64.to_bits` and `from_bits` for bit operations. Isolate changes
   to the caller's floating environment behind one checked platform boundary.
   Retain exact signed-zero, subnormal, NaN, tie and hostile-environment tests.
   For device reductions, retain the pending inputs until publication succeeds.
   Exercise empty, odd, exceptional and repeated inputs and injected rejection.
2. **Device and simulation primitives.** Keep a single device implementation
   across targets. Move index arithmetic and per-element code into Linea.
   Workgroup memory, barriers, typed device regions and reduction ordering
   require general lowering. Compare every backend against the Linea reference
   for tails, overlapping views, duplicate indices and exceptional results.
   Preserve simulation replay, event order and virtual time in Linea.
3. **Platform bindings.** Bind the OS, libc and GPU drivers through checked
   Linea FFI. Move validation, path construction, handle ownership, retries
   and cleanup into Linea. Exercise interrupted calls, partial transfers,
   competing writers and cancellation. Keep platform ABI adapters small.
4. **Concurrent state.** Provide ownership-safe atomic fields, thread-local
   storage, cancellation and wait primitives. Move queues and scheduling into
   Linea. Test races, resource reuse, worker shutdown and lost wakeups.
5. **Bootstrap and context.** Isolate unavoidable stack switching, register
   state, signal entry and platform-specific ABI requirements. Verify both
   supported architectures, failed initialization, unwinding and storage
   checking before changing the trusted boundary.

The Zig compiler bootstraps the first Linea tools. Start with source locations,
diagnostics and the lexer. Continue through parsing, resolution, type checking,
ownership, MIR and emission. A Linea-built compiler must build its successor.
Compare conformance results and reproducible outputs between successive builds.

## Numerical and compiler boundaries

- **CPU.** The previous `runtime/math.c` NEON exponential, GELU, mask
  admission, softmax and row projection, the BLAS route and the gradient
  norm helpers have been removed. The corresponding paths are
  `std/scalar/float.lin`, `std/tensor/activation.lin`, `host_kernels.lin`,
  `cpu.lin` and `optimizer.lin`. Test ordered products, exceptional values,
  masked tails, adjoints and worker partitioning. The removed vector
  square-root ABI and architecture-specific arithmetic are replaced by
  the ordinary scalar operation in `src/backend/lane_vector.zig`. The
  remaining register accesses in `runtime/math.c`, `context.c` and
  `fiber.c` preserve floating state and execution context.
- **GPU normalization and activation.** The driver formerly selected
  handwritten Metal GELU, softmax, LayerNorm and sum implementations by
  private library identity. The replacement uses `std/gpu/record_matrix.lin`,
  `normalization.lin` and `layer_norm.lin` through split maps, ordered folds
  and composed operations. The generic axis submission receives two high
  bits from Linea. The generated fold interprets them as compensation and
  optional negative-zero exclusion. The runtime checks the extent and
  forwards the flags without interpreting the mathematical operation.
  Compare both policies on exceptional rows and
  retained adjoints. The Metal embedder now translates the validated Philox
  entries in `runtime/gpu_random.mlir`. The remaining recurrence duplicates
  `std/tensor/random.lin` and needs device-safe integer operations. Compare
  exact stream offsets, partial blocks and dropout masks.
- **GPU matrix arithmetic.** `src/backend/gpu/matmul.zig` and the remaining
  Metal matrix sources duplicate parts of the ordered Linea product. The
  packed classifier, transposed row and strided copies now use the
  generic translated device entries. The handwritten cooperative matrix
  shader needs a general
  workgroup abstraction. MPS is an optional external computational provider
  behind `runtime/gpu_metal.c` and `runtime/gpu.c`. Its automatic selection
  remains migration work. Verify actual provider identity, per-operand
  admission, seeded adjoints, unsupported geometry, device loss and
  allocation failure. Vulkan and Metal driver interfaces are platform
  dependencies. Neither requires an external numerical library.
- **Compiler privileges.** `src/sema/intrinsics.zig` defines raw access
  grants, handle sealing and trusted declaration identities.
  `src/support/runtime_symbols.zig` defines ABI shapes and migration
  contracts. The removed CPU GELU and softmax privileges and the removed
  GPU callback recognizers have no replacement exemptions. Remaining
  `gpu` recognition in `src/sema/instantiate.zig` and `src/mir/lower.zig`
  supports typed row, column and map-reduce adapters. Replace private
  identities with checked region, layout and foreign-call contracts.
  Test aliasing, partial initialization, forged handles and wrong signatures.
- **SIMD.** The existing lane analysis admits binary64 square root and
  preserves exact scalar exception behavior. `src/backend/lane_functions.zig`
  and `lane_vector.zig` currently lower a scalar call per lane because a
  plain vector instruction cannot restore the caller's floating environment.
  Preserve ownership, alignment, bounds and static dimensions through MLIR.
  Validate vector versus scalar output, odd tails and predicated lanes.
  Target instruction selection belongs in LLVM.

## Numerical policy review

`std/tensor/numerics.lin` maps the public default to the selected policies.
`std/nn/checkpoint.lin` preserves policy identity across restoration.
`std/tensor/record_matrix.lin` and `std/nn/graph.lin` retain the recorded
activation and masked-row policy. The masked-row tag currently
routes to the same composition. Strict live adjoints preserve the original
accumulator order. Host replay only applies lifetime reclamation in Strict
mode. `std/nn/attention.lin` selects the ordered single-plane composition.
`std/nn/indexed_forward.lin` uses ordered host scores for Strict and permits
resident Float32 scores for Accelerated. `std/nn/window_scoring.lin` checks
the corresponding exact and tolerance contracts.

`std/mem/gpu.lin`, `std/gpu/pending.lin`, `std/gpu/record_matrix.lin` and
`src/backend/gpu/arithmetic.zig` still select matrix layout, padding and
arithmetic admission. Keep the rounding and live-seed distinction. Remove
the provider-dependent arithmetic choice as the general device path takes
over. `std/gpu/attention_cache.lin` and `multihead_cache.lin` propagate
matrix policies across cache operations. Normalization uses the same ordered
computation for both modes. Recorded and direct layer normalization and CPU cache calls expose
only the inputs that affect their execution. Tests that select a policy to verify propagation, exceptional
values or reference tolerances are independent of production dispatch.

## Package and tooling boundaries

- Move SQLite transaction policy into `packages/sqlite/sqlite.lin`. Keep the
  authorizer callback and borrowed data access at the ABI. Exercise failed
  preparation, finalization, multi-statement rollback and first-error handling.
- Move SDL event classification and pointer policy into the Mandelbrot example.
  Retain window and texture lifetime checks, scaled coordinates and repaint
  behavior. The LLVM interface in `tools/target-plan/main.cpp` can be narrowed
  after migrating request validation. Preserve the protocol and target identity.
- `std/env/parallelism.lin` now resolves Linux cgroup mounts and reads the
  visible ancestor quotas using descriptor operations before scheduler startup.
  Fixtures cover malformed paths, escaped fields, competing quotas and missing
  controllers. Move deterministic simulation draws and
  fingerprints out of `runtime/sim.c` before the event queue. Move trace
  formatting out of `runtime/profile.c` before the publication boundary.

## Function index

### `editor-support/tree-sitter-linea/src/scanner.c` · Stage 5

Handle editor token boundaries. Linea surface or reference in `src/lexer`. Preserve tree-sitter state serialization and incremental recovery.

`tree_sitter_linea_external_scanner_create` (7), `tree_sitter_linea_external_scanner_destroy` (11), `tree_sitter_linea_external_scanner_serialize` (15), `tree_sitter_linea_external_scanner_deserialize` (21), `tree_sitter_linea_external_scanner_scan` (27).

### `examples/mandelbrot/sdl/shim.c` · Stage 3

Bind SDL windows, draw frames and translate input events. Linea surface or reference in `examples/mandelbrot/sdl`. Preserve window and renderer ownership, event coordinates, exposure and repaint.

`present` (14), `matches_frame` (20), `mandelbrot_sdl_show_rgba` (35), `draw_window` (103), `repaint_exposed` (129), `mandelbrot_sdl_close` (137), `mandelbrot_sdl_open` (148), `mandelbrot_sdl_dimensions` (177), `mandelbrot_sdl_draw` (187), `pointer_event` (252), `mandelbrot_sdl_event` (268).

### `packages/sqlite/shim.c` · Stage 3

Bind SQLite data and observe transaction state. Linea surface or reference in `packages/sqlite/sqlite.lin`. Preserve sQLite authorizer callbacks, borrowed column data, the first failure and implicit rollback.

`sqlite_shim_bind_text` (7), `sqlite_shim_bind_blob` (11), `sqlite_shim_column_blob` (15), `deny_transaction_control` (22), `sqlite_shim_guard_start` (43), `sqlite_shim_guard_end` (54), `sqlite_shim_guard_release` (58), `sqlite_shim_guard_failure_code` (63), `sqlite_shim_guard_failure_message` (67), `observe_guard` (74), `sqlite_shim_guard_step` (87), `sqlite_shim_guard_finalize` (94), `sqlite_shim_guard_exec` (105), `sqlite_shim_prepare` (136), `sqlite_shim_guard_prepare` (143).

### `runtime/clock.c` · Stage 4

Read clocks and wait until deadlines. Linea surface or reference in `std/time`, `std/task`. Preserve monotonic deadlines, interruption and scheduler handoff.

`linea_clock_read` (11), `linea_clock_sleep` (26).

### `runtime/completion.c` · Stage 4

Deliver readiness and wake parked work. Linea surface or reference in `std/io`, `std/task`. Preserve atomic queue access, poller lifetime and cancellation.

`completion_fail` (67), `load_acquire` (73), `store_release` (77), `advance` (83), `distance` (87), `probe_operations` (91), `completion_open` (104), `completion_close` (171), `slot_cookie` (181), `next_sqe` (185), `publish_sqe` (193), `completion_submit` (198), `completion_cancel` (259), `enter_queue` (271), `completion_flush` (311), `defer_accepted_result` (347), `completion_retry` (356), `retire_event` (370), `completion_next` (486), `linea_completion_replay_stale` (527), `linea_completion_open` (557), `linea_completion_close` (565), `linea_completion_submit` (573), `linea_completion_cancel` (581), `linea_completion_flush` (589), `linea_completion_retry` (597), `linea_completion_next` (605).

### `runtime/context.c` · Stage 5

Initialize and switch machine context. Linea surface or reference in `std/task`. Preserve stack switching, saved registers, ABI and unwind rules.

`linea_context_init` (84).

### `runtime/executable.c` · Stage 3

Locate and map the executable. Linea surface or reference in `std/env`, `std/fs`. Preserve oS image discovery and mapping lifetime.

`mapped_executable` (22), `linea_executable_validate` (46), `linea_executable_open` (67).

### `runtime/fiber.c` · Stage 5

Run fibers, save state and transfer ownership. Linea surface or reference in `std/task`. Preserve stack switching, TLS, atomic handoff and floating control state.

`fail` (256), `must` (261), `linea_fiber_metadata_held` (279), `lock_metadata` (281), `unlock_metadata` (287), `lock_carrier` (293), `unlock_carrier` (298), `lock_fiber` (303), `unlock_fiber` (308), `require_metadata` (313), `make_carrier_key` (317), `current_carrier` (321), `current_fiber` (326), `fiber_profile_slot` (331), `fiber_profile_origin_slot` (339), `fiber_profile_lane_slot` (347), `platform_control` (360), `platform_rounding` (376), `platform_set_rounding` (386), `platform_first` (405), `platform_carrier_begin` (410), `platform_check` (417), `platform_fibre_begin` (430), `platform_fake_frame` (443), `platform_fault_marker` (451), `platform_fault_target` (457), `platform_fault_wait` (467), `platform_fault_source` (478), `platform_fault_target` (485), `linea_fiber_restrict_current` (501), `linea_fiber_active` (525), `busy_test_observe` (530), `busy_test_wait` (577), `linea_fiber_current_carrier` (593), `now` (608), `trace_execution_eligible` (629), `trace_update_eligibility` (641), `trace_begin` (656), `trace_capture` (662), `trace_end` (677), `trace_dump` (684), `post_wake` (728), `wake_carrier` (751), `wake_idle_peers` (762), `enqueue_locked` (775), `dequeue` (805), `has_queued_work` (844), `canonical_net_kind` (851), `audited_wait_kind` (855), `completed_io_retired` (869), `clean_runnable` (880), `reserve_ready_runnable` (901), `require_transfer` (940), `abort_transfer` (949), `finish_transfer` (967), `commit_transfer` (1032), `steal_for_dispatch` (1038), `fiber_test_pause` (1077), `notify` (1171), `timer_exchange` (1190), `timer_up` (1198), `timer_remove_locked` (1207), `timer_add_locked` (1234), `timer_remove` (1252), `timer_add` (1258), `requeue_saved_dispatch` (1266), `normalize_completed_io` (1291), `normalize_completed_park` (1308), `unlink_waiter` (1344), `linea_fiber_unpark` (1355), `expire_timers` (1367), `finish_switch` (1396), `leave_fiber` (1408), `linea_fiber_yield` (1462), `linea_fiber_park` (1476), `fiber_entry` (1509), `make_poller` (1523), `io_slot_at` (1562), `release_slot` (1567), `disarm_operation` (1581), `arm_operation` (1607), `attempt_operation` (1676), `complete_operation` (1688), `perform_operation` (1761), `linea_fiber_perform` (1813), `linea_fiber_perform_net` (1817), `linea_fiber_wait_descriptor` (1821), `linea_fiber_sleep` (1826), `dispatch_io_cookie` (1836), `replay_stale_cookie` (1878), `drain_completions` (1910), `poll_carrier` (1971), `run_fiber` (2035), `run_carrier` (2155), `free_carrier` (2203), `linea_loop_open` (2215), `linea_io_traversal_lanes` (2273), `cacheable_stack` (2289), `linea_fiber_create` (2295), `start_fiber` (2350), `linea_fiber_start` (2392), `linea_fiber_start_compiled` (2396), `linea_fiber_destroy` (2400), `linea_fiber_sim_create` (2469), `linea_fiber_sim_switch` (2478), `linea_fiber_sim_destroy` (2522), `sim_poll` (2529), `linea_fiber_sim_step` (2539), `linea_fiber_sim_park` (2559).

### `runtime/float.zig` · Stage 1

Convert, parse and render binary floating values. Linea surface or reference in `std/scalar/float`, `std/mem/float`, `std/text`, `std/fmt`. Preserve exact decimal conversion, bounded output and scalar ABI.

`__truncdfsf2` (7), `__extendsfdf2` (11), `linea_float64_parse` (34), `linea_float32_parse` (41), `parseDecimal` (47), `decimalDigits` (88), `parseSyntax` (96), `linea_float64_debug` (101), `linea_float32_debug` (107), `debugWords` (111), `linea_float64_shortest` (130), `linea_float32_shortest` (138).

### `runtime/foreign.c` · Stage 4

Track calls crossing the foreign ABI. Linea surface or reference in `std/ffi`, `std/task`. Preserve thread-local nesting and destructor ordering.

`linea_foreign_enter` (13), `linea_foreign_leave` (22), `linea_foreign_depth` (30).

### `runtime/gpu.c` · Stage 5

Validate, submit and retire commands and track resources. Linea surface or reference in `std/gpu`, `std/mem/gpu`. Preserve vulkan and Metal handles, callbacks, pinned buffers and asynchronous settlement.

`admission_append` (226), `admission_remove` (233), `gpu_error` (342), `pipeline_release` (350), `storage_add` (362), `storage_subtract` (367), `profile_buffer_live` (372), `profile_buffer_idle` (384), `profile_buffer_allocate` (388), `buffer_destroy` (401), `drain_results` (417), `destroy_idle_scratch` (429), `evict_idle_scratch` (437), `recording_destroy` (444), `profile_calibrate_clock` (454), `device_destroy` (482), `device_retain` (515), `supports_common_float_mode` (524), `linea_gpu_supports_int64` (536), `resolved_matrix_provider` (543), `linea_gpu_execution_identity` (549), `linea_gpu_storage_observation` (569), `linea_gpu_close` (601), `device_mark_lost_locked` (611), `device_mark_lost` (618), `has_extension` (624), `linea_gpu_open` (632), `linea_gpu_open_backend` (636), `linea_gpu_buffer_drop` (1058), `storage_extent` (1087), `buffer_new_with_usage` (1091), `buffer_new` (1165), `linea_gpu_buffer_new` (1177), `gcd` (1185), `view_alignment` (1189), `linea_gpu_arena_new` (1203), `linea_gpu_arena_buffer_new` (1211), `arena_rewind` (1264), `linea_gpu_arena_reset` (1269), `linea_gpu_arena_drop` (1283), `cache_range` (1291), `buffer_access_begin` (1305), `buffer_access_end` (1315), `buffer_write` (1323), `buffer_read` (1346), `linea_gpu_buffers_share_device` (1371), `linea_gpu_buffer_matches_device` (1377), `linea_gpu_buffer_write` (1382), `linea_gpu_buffer_read` (1386), `submission_credit_available` (1481), `first_eligible_credit_waiter` (1489), `submission_acquire_credit` (1498), `submission_return_credit` (1534), `execution_time` (1547), `buffer_content_identity` (1555), `matrix_key` (1561), `matrix_keys_match` (1569), `matrix_find_contents` (1574), `matrix_remember_contents` (1583), `matrix_missed_probe` (1596), `matrix_range_admitted` (1605), `matrix_regular_evidence` (1621), `execution_saturated_add` (1638), `execution_median` (1642), `execution_trials` (1649), `execution_start_measurement` (1653), `execution_preparation_cost` (1663), `execution_cost_per_request` (1669), `execution_trial_affordable` (1676), `execution_recalibrate` (1684), `execution_measure_ready` (1693), `execution_select` (1720), `execution_preferred` (1780), `execution_validate_plan` (1786), `matrix_plan_current` (1800), `execution_finish_measurement` (1804), `pipeline_cache_misses` (1851), `matrix_tile_extent` (1857), `matrix_tiled_entry` (1874), `matrix_cold_classifiers` (1887), `matrix_create_plan` (1893), `matrix_plan_begin` (1901), `workgroup_plan_begin` (1994), `matrix_qualify_measurement` (2023), `execution_delay_retry` (2052), `batch_qualify_measurement` (2061), `execution_finish_preparation` (2082), `recording_index` (2106), `discard_classified_resources` (2113), `release_batch_pipelines` (2123), `drop_batch_region` (2136), `discard_batch_arguments` (2145), `cache_batch_scratch` (2155), `release_batch_resources` (2178), `discard_map_batch` (2200), `submission_buffers` (2208), `profile_prepare_submission` (2223), `profile_command_label` (2240), `profile_name_submission` (2247), `profile_record_prepare` (2262), `profile_record_begin` (2270), `profile_dispatch_begin` (2284), `profile_dispatch_end` (2313), `profile_collect_submission` (2320), `discard_metal_recording` (2417), `submission_detach` (2431), `submission_retain` (2480), `submission_release` (2487), `retire_metal_fence` (2516), `retire_rejected_metal_classifier` (2533), `read_metal_classifier_grid` (2548), `complete_submission` (2557), `submission_complete` (2707), `acquire_completion_worker` (2726), `linea_gpu_wait` (2760), `submission_matches_result` (2771), `linea_gpu_submission_retain_output` (2779), `linea_gpu_submission_drop` (2796), `buffer_overlap` (2801), `make_pipeline` (2808), `find_pipeline` (2868), `pipeline_cache_misses` (2880), `acquire_pipeline` (2890), `ceil_div` (2941), `dispatch_grid` (2948), `workgroup_entries` (2975), `dispatch_launch` (2991), `write_dispatch_descriptors` (3005), `bind_dispatch` (3027), `matrix_classified_grid` (3041), `record_matrix_classification` (3063), `record_matrix_fallback` (3086), `record_classified_matrix` (3096), `create_recording` (3110), `acquire_recording` (3134), `submission_allocate` (3162), `linea_gpu_ready` (3177), `submission_begin` (3201), `submission_discard_unattached` (3236), `submission_attach` (3250), `submission_reserve` (3330), `submission_follow_pending` (3354), `metal_matrix_available` (3366), `metal_matrix_buffers` (3391), `mps_cached_plan` (3413), `prepare_mps_candidate` (3439), `metal_matrix_submit` (3457), `submission_enqueue` (3513), `record_host_reads` (3567), `native_entry` (3590), `native_arithmetic_entry` (3622), `acquire_native_arithmetic_pipeline` (3634), `native_bindings` (3647), `native_matrix_pipeline` (3664), `native_matrix_minimum_work` (3683), `native_accelerated_geometry` (3687), `prepare_native_accelerated` (3696), `native_dispatch_selected` (3806), `native_dispatch` (3869), `gpu_dispatch` (3877), `submit_map` (4091), `linea_gpu_submit` (4101), `linea_gpu_buffer_sized_like` (4107), `private_result_buffer` (4116), `linea_gpu_result_buffer_sized_like` (4155), `linea_gpu_buffer_like` (4161), `linea_gpu_upload` (4166), `linea_gpu_download_into` (4170), `download_owned` (4174), `linea_gpu_download_owned` (4189), `linea_gpu_upload_bool` (4193), `linea_gpu_download_bool_into` (4198), `linea_gpu_download_bool_owned` (4203), `kernel_image` (4211), `linea_gpu_map` (4297), `push_scalar_bits` (4308), `submit_reduce` (4326), `linea_gpu_reduce` (4340), `linea_gpu_reduce_after` (4345), `submit_uniform` (4354), `linea_gpu_map_uniform` (4374), `map_dependency` (4383), `linea_gpu_map_after` (4399), `linea_gpu_map_retained` (4405), `linea_gpu_map_split_retained` (4413), `matrix_geometry` (4439), `linea_gpu_matrix_padding` (4451), `outer_result_count` (4486), `outer_grid_rows` (4492), `add_batch_choices` (4527), `qualified_batch_classification` (4544), `select_elementwise_launch` (4560), `select_pipeline_step` (4576), `select_pipeline_binary_step` (4599), `keep_last_pipeline_write` (4644), `append_pipeline_step` (4653), `plan_pipeline` (4659), `pipeline_matches` (4706), `pipeline_launch` (4718), `pipeline_step_present` (4722), `pipeline_cold_entries` (4731), `batch_matrix_contents` (4746), `pipeline_exploration_candidates` (4762), `pipeline_policy_begin` (4789), `pipeline_note_creation` (4877), `checkout_batch_scratch` (4890), `allocate_batch_region` (4912), `acquire_batch_region` (4920), `try_batch_scratch` (4935), `acquire_batch_scratch` (4958), `record_native_batch` (5004), `record_map_batch` (5052), `prepare_pipeline_scratch` (5132), `enqueue_map_batch` (5148), `submit_zip` (5208), `submit_matmul` (5211), `submit_outer` (5214), `submit_pipeline_batch` (5218), `valid_pipeline_arguments` (5322), `linea_gpu_pipeline_batch` (5328), `submit_zip_operand` (5359), `submit_zip` (5385), `linea_gpu_zip` (5391), `linea_gpu_zip_after` (5396), `zip_join` (5405), `submit_outer` (5420), `linea_gpu_zip_join` (5439), `linea_gpu_zip_retained_pair` (5445), `zip_rows_join` (5451), `linea_gpu_zip_rows_join` (5458), `linea_gpu_zip_rows_retained_pair` (5464), `linea_gpu_zip_columns_join` (5470), `prepare_native_uniform_stage` (5486), `submit_native_uniform_stages` (5500), `submit_uniform_zip_pair` (5555), `linea_gpu_zip_uniform_shared` (5609), `linea_gpu_zip_uniform_chain` (5626), `linea_gpu_uniform_map_group` (5649), `linea_gpu_uniform_zip_program` (5711), `linea_gpu_zip_uniform_join` (5819), `linea_gpu_zip_uniforms_join` (5827), `linea_gpu_outer_words` (5837), `dispatch_with_geometry` (5842), `submit_compaction` (5872), `linea_gpu_compact_words` (5892), `submit_gather_rows` (5905), `linea_gpu_gather_rows` (5942), `linea_gpu_gather_rows_after` (5948), `linea_gpu_gather_rows_retained` (5958), `linea_gpu_indexed_columns` (5977), `submit_scatter_add_rows` (6013), `linea_gpu_scatter_add_rows` (6077), `linea_gpu_scatter_add_rows_retained` (6083), `submit_copy_strided` (6099), `linea_gpu_copy_strided` (6153), `linea_gpu_broadcast_after` (6158), `linea_gpu_broadcast_retained` (6168), `linea_gpu_copy_strided_retained` (6174), `linea_gpu_store_words` (6188), `linea_gpu_store_scalar_after` (6212), `axis_regular_stride` (6222), `submit_reduce_axes` (6245), `linea_gpu_reduce_axes` (6319), `linea_gpu_reduce_axes_after` (6325), `linea_gpu_reduce_axes_retained` (6335), `scan_dispatch` (6353), `scan_words` (6373), `linea_gpu_scan_words` (6406), `linea_gpu_compact_pending` (6429), `linea_gpu_scan_axis` (6486), `linea_gpu_top_k` (6534), `linea_gpu_axis_sort` (6568), `linea_gpu_random_uniform` (6612), `random_submit` (6616), `linea_gpu_random_uniform_at` (6641), `linea_gpu_random_dropout_mask` (6645), `submit_maximum` (6652), `linea_gpu_argmax` (6682), `linea_gpu_classify_rows` (6687), `linea_gpu_window` (6692), `submit_concat` (6779), `linea_gpu_concat` (6805), `concat_join` (6810), `linea_gpu_concat_join` (6824), `linea_gpu_concat_retained_pair` (6830), `submit_pad` (6845), `linea_gpu_pad` (6917), `linea_gpu_pad_retained` (6923), `linea_gpu_outer_join` (6933), `submit_matmul` (6947), `linea_gpu_matmul` (6967), `submit_batched_matmul` (6973), `linea_gpu_batched_matmul` (7017), `batched_matmul_join` (7023), `linea_gpu_batched_matmul_join` (7039), `linea_gpu_batched_matmul_retained_pair` (7047), `linea_gpu_batched_matmul_rhs_transposed_join` (7055), `linea_gpu_batched_matmul_policy` (7064), `linea_gpu_matmul_after` (7079), `matmul_join` (7089), `linea_gpu_matmul_join` (7104), `linea_gpu_matmul_retained_pair` (7111).

### `runtime/gpu_axis_sort.mlir` · Stage 2

Order axes and select top-k elements. Linea surface or reference in `std/tensor/cpu`. Preserve stable ties, scratch lifetime and bounded device indexing.

`read_run` (11), `write_run` (35), `order_key` (56), `merge_runs` (65), `copy_line` (125), `merge_pass` (169), `axis_line` (197), `linea_axis_sort` (212), `top_k_read` (282), `top_k_write` (296), `top_k_precedes` (315), `top_k_sift` (330), `top_k_input` (381), `top_k_line` (390), `linea_top_k` (493).

### `runtime/gpu_broadcast.mlir` · Stage 2

Copy and broadcast logical words. Linea surface or reference in `std/tensor/cpu`. Preserve shape and stride proof, aliasing and tails.

`linea_broadcast` (11), `linea_store_words` (94).

### `runtime/gpu_compact_words.mlir` · Stage 2

Count and compact selected words. Linea surface or reference in `std/tensor`, `std/gpu`. Preserve prefix offsets, output bounds and stable order.

`linea_compact_count` (13), `linea_compact_words` (42).

### `runtime/gpu_concat.mlir` · Stage 2

Concatenate axis regions. Linea surface or reference in `std/tensor`, `std/gpu`. Preserve checked shapes and nonoverlapping writes.

`linea_concat` (11).

### `runtime/gpu_gather_rows.mlir` · Stage 2

Gather indexed rows. Linea surface or reference in `std/tensor/cpu`. Preserve index admission and repeated indices.

`linea_gather_rows` (11).

### `runtime/gpu_indexed_columns.mlir` · Stage 2

Read and update indexed columns. Linea surface or reference in `std/tensor`, `std/gpu`. Preserve checked index bounds and write ownership.

`linea_indexed_columns` (11).

### `runtime/gpu_maximum.mlir` · Stage 2

Select extrema, windows and their indices. Linea surface or reference in `std/tensor/cpu`. Preserve naN order, equal maxima and shape mapping.

`maximum_order_key` (16), `linea_classify_rows` (43), `linea_argmax` (199), `pool_offset` (289), `linea_window_pool` (342), `linea_reversed_windows` (449).

### `runtime/gpu_metal.c` · Stage 5

Bind Metal and optional MPS and manage objects. Linea surface or reference in `std/gpu`, `std/mem/gpu`. Preserve objective-C message ABI, retained objects and asynchronous failures.

`load_api` (67), `metal_release` (107), `linea_metal_close` (111), `linea_metal_open` (128), `default_device_queue` (149), `linea_metal_open_default` (160), `linea_metal_enable_mps` (174), `native_object_matches` (181), `linea_metal_max_buffer_length` (186), `linea_metal_memory_observation` (190), `linea_metal_device_identity` (197), `linea_metal_buffer_contents` (210), `linea_metal_buffer_new` (215), `linea_metal_native_object_drop` (227), `native_transfer` (234), `linea_metal_buffer_write` (249), `linea_metal_buffer_read` (254), `linea_metal_pipeline_new` (259), `linea_metal_matrix_pipeline` (287), `buffer_contains` (318), `linea_metal_mps_plan_drop` (330), `linea_metal_mps_plan_new` (340), `mps_bindings_valid` (388), `mps_bind` (400), `linea_metal_mps_prepare_timeline` (411), `linea_metal_mps_prepare` (453), `native_dispatch_valid` (460), `native_label` (481), `native_encode_dispatch` (492), `linea_metal_batch_prepare` (516), `linea_metal_mps_classified_prepare` (548), `linea_metal_dispatch_prepare` (579), `linea_metal_guarded_float32_supported` (597), `linea_float32_mode` (603), `linea_metal_matrix_prepare` (660), `linea_metal_command_commit` (721), `linea_metal_command_wait` (731), `linea_metal_command_times` (753), `linea_metal_shader_hash` (767), `linea_metal_command_drop` (776), `linea_metal_open` (789), `linea_metal_open_default` (792), `linea_metal_max_buffer_length` (793), `linea_metal_memory_observation` (794), `linea_metal_device_identity` (797), `linea_metal_guarded_float32_supported` (802), `linea_metal_buffer_contents` (803), `linea_metal_buffer_new` (804), `linea_metal_native_object_drop` (805), `linea_metal_buffer_write` (806), `linea_metal_buffer_read` (809), `linea_metal_matrix_pipeline` (812), `linea_metal_pipeline_new` (813), `linea_metal_enable_mps` (817), `linea_metal_mps_plan_new` (818), `linea_metal_mps_plan_drop` (825), `linea_metal_mps_prepare` (826), `linea_metal_mps_prepare_timeline` (832), `linea_metal_mps_classified_prepare` (841), `linea_metal_batch_prepare` (849), `linea_metal_dispatch_prepare` (853), `linea_metal_close` (861), `linea_metal_matrix_prepare` (862), `linea_metal_command_commit` (873), `linea_metal_command_wait` (874), `linea_metal_command_times` (875), `linea_metal_shader_hash` (878), `linea_metal_command_drop` (879).

### `runtime/gpu_metal_shader.h` · Stage 2

Contract matrix tiles on Metal. Linea surface or reference in `std/tensor/cpu`, `std/gpu/pending`. Preserve device cooperation, shared tiles, FMA policy and tail bounds.

`linea_matrix_product` (16).

### `runtime/gpu_pad.mlir` · Stage 2

Pad a logical region. Linea surface or reference in `std/tensor`, `std/gpu`. Preserve checked dimensions and initialized padding.

`linea_pad` (11).

### `runtime/gpu_random.mlir` · Stage 1

Generate Philox blocks, uniforms and dropout masks. Linea surface or reference in `std/tensor/random`. Preserve unsigned wrapping, offset carry, shifts and tail bounds.

`philox` (9), `random_output` (68), `linea_random_uniform` (144), `linea_random_dropout_mask` (175).

### `runtime/gpu_scatter_add_rows.mlir` · Stage 2

Accumulate repeated row indices. Linea surface or reference in `std/tensor/cpu`. Preserve ordered addition and disjoint output ownership.

`linea_scatter_add_rows` (11).

### `runtime/gpu_unavailable.c` · Stage 3

Return unsupported results for CPU-only builds. Linea surface or reference in `std/gpu`. Preserve link-compatible provider selection and explicit unavailable results.

`linea_gpu_open` (6), `linea_gpu_open_backend` (10), `linea_gpu_close` (15), `linea_gpu_execution_identity` (20), `linea_gpu_storage_observation` (26), `linea_gpu_supports_int64` (33), `linea_gpu_buffer_new` (38), `linea_gpu_buffer_drop` (44), `linea_gpu_buffers_share_device` (48), `linea_gpu_buffer_matches_device` (54), `linea_gpu_buffer_write` (60), `linea_gpu_buffer_read` (67), `linea_gpu_submit` (74), `linea_gpu_submission_retain_output` (83), `linea_gpu_ready` (89), `linea_gpu_wait` (94), `linea_gpu_submission_drop` (99), `linea_gpu_buffer_like` (103), `linea_gpu_matrix_padding` (108), `linea_gpu_buffer_sized_like` (119), `linea_gpu_result_buffer_sized_like` (125), `linea_gpu_upload` (131), `linea_gpu_download_owned` (138), `linea_gpu_download_into` (144), `linea_gpu_upload_bool` (151), `linea_gpu_download_bool_into` (158), `linea_gpu_download_bool_owned` (165), `linea_gpu_map` (171), `linea_gpu_pipeline_batch` (179), `linea_gpu_map_after` (192), `linea_gpu_uniform_zip_program` (204), `linea_gpu_uniform_map_group` (212), `linea_gpu_map_split_retained` (217), `linea_gpu_map_retained` (228), `linea_gpu_reduce` (241), `linea_gpu_matmul` (250), `linea_gpu_reduce_after` (261), `linea_gpu_batched_matmul` (267), `linea_gpu_batched_matmul_join` (274), `linea_gpu_batched_matmul_retained_pair` (283), `linea_gpu_batched_matmul_rhs_transposed_join` (291), `linea_gpu_batched_matmul_policy` (300), `linea_gpu_matmul_after` (308), `linea_gpu_matmul_join` (315), `linea_gpu_matmul_retained_pair` (323), `linea_gpu_map_uniform` (332), `linea_gpu_zip` (341), `linea_gpu_zip_after` (350), `linea_gpu_zip_rows_join` (356), `linea_gpu_zip_rows_retained_pair` (363), `linea_gpu_zip_columns_join` (369), `linea_gpu_zip_uniform_shared` (376), `linea_gpu_zip_uniform_chain` (386), `linea_gpu_zip_uniform_join` (396), `linea_gpu_zip_uniforms_join` (403), `linea_gpu_zip_join` (414), `linea_gpu_zip_retained_pair` (421), `linea_gpu_outer_words` (429), `linea_gpu_gather_rows` (440), `linea_gpu_gather_rows_after` (453), `linea_gpu_gather_rows_retained` (467), `linea_gpu_indexed_columns` (473), `linea_gpu_scatter_add_rows` (484), `linea_gpu_scatter_add_rows_retained` (496), `linea_gpu_store_words` (509), `linea_gpu_store_scalar_after` (518), `linea_gpu_copy_strided` (527), `linea_gpu_broadcast_after` (539), `linea_gpu_broadcast_retained` (551), `linea_gpu_reduce_axes` (564), `linea_gpu_reduce_axes_after` (578), `linea_gpu_reduce_axes_retained` (584), `linea_gpu_compact_pending` (591), `linea_gpu_compact_words` (602), `linea_gpu_scan_words` (609), `linea_gpu_scan_axis` (619), `linea_gpu_top_k` (632), `linea_gpu_axis_sort` (643), `linea_gpu_random_uniform` (653), `linea_gpu_random_uniform_at` (657), `linea_gpu_random_dropout_mask` (665), `linea_gpu_classify_rows` (676), `linea_gpu_argmax` (684), `linea_gpu_window` (693), `linea_gpu_copy_strided_retained` (706), `linea_gpu_concat_join` (720), `linea_gpu_concat_retained_pair` (733), `linea_gpu_pad_retained` (739), `linea_gpu_concat` (754), `linea_gpu_pad` (764), `linea_gpu_outer_join` (778), `linea_gpu_arena_new` (786), `linea_gpu_arena_buffer_new` (789), `linea_gpu_arena_reset` (792), `linea_gpu_arena_drop` (793).

### `runtime/host_action.h` · Stage 5

Dispatch host signal handlers. Linea surface or reference in `std/task`. Preserve async-signal-safe calls and original handler semantics.

`host_action_calls_handler` (28), `host_action_flags` (34), `host_action_call` (41).

### `runtime/identity.h` · Stage 3

Issue fresh object identities. Linea surface or reference in `std/mem`. Preserve atomic increment and exhaustion behavior.

`linea_next_identity` (9).

### `runtime/io.c` · Stage 3

Bind file descriptors and perform I/O. Linea surface or reference in `std/io`, `std/fs`. Preserve borrowed memory, descriptor lifetime and platform error conversion.

`std.fs.StagedFile` owns all publication decisions. Its descriptor primitives expose POSIX operations that need native flags, layout-dependent `stat` fields and descriptor lifetimes. The retained handle prevents inode reuse. The directory-relative comparison rejects substituted entries between calls. Synchronization reports file and directory errors separately from the rename result.

`linea_io_category` (51), `linea_errno` (82), `linea_io_byte_range` (93), `linea_read_some` (101), `linea_write_some` (112), `linea_read_at` (171), `linea_write_at` (183), `linea_close` (195), `linea_random_bytes` (203), `linea_random_words` (217), `path_bytes` (231), `linea_open_parent` (242), `linea_open_at` (260), `linea_mode_at` (279), `linea_duplicate_fd` (293), `linea_same_file_at` (301), `linea_sync_fd` (311), `linea_sync_directory` (321), `linea_set_mode` (329), `linea_publish_at` (338), `linea_unlink_at` (366), `linea_make_dir_at` (373), `linea_remove_dir_at` (382), `linea_symlink_at` (388), `open_stream` (398), `linea_dir_open` (416), `linea_dir_open_at` (422), `entry_kind` (430), `listed_kind` (437), `linea_dir_next` (446), `single_component` (494), `linea_dir_reopen` (498), `linea_dir_open_up` (567), `linea_dir_case_insensitive` (573), `linea_dir_identity` (583), `linea_dir_close` (623), `linea_raise_open_files` (634).

### `runtime/linea_rt.c` · Stage 5

Process bootstrap, storage, faults, arguments and diagnostics. Linea surface or reference in `std/mem`, `std/env`, `std/task`. Preserve allocator bootstrap, checked storage, signals and process ABI.
`std/env/env.lin` computes the stable host fingerprint from terminated OS fields.
`std/num/num.lin` supplies the low product using checked 32-bit limbs. Keep the
checkpoint encoding, field order and raw bytes stable across platform bindings.

`fail` (83), `create_thread_record_key` (155), `thread_token` (164), `claim_thread_token` (170), `clock_ns` (272), `fault_run_start` (282), `fault_run_abandoned` (289), `hold_fault_run` (306), `release_fault_run` (350), `end_fault_run` (361), `fault_left_unrepaired` (382), `fault_handler_returned` (411), `pass_on` (451), `on_fault` (484), `install_fault_handler` (503), `ensure_fault_handler` (521), `linea_thread_begin` (538), `linea_thread_guard_bounds` (565), `linea_thread_guard_prepare` (576), `linea_thread_guard_commit` (594), `linea_thread_end` (602), `block_pipe_signal_at_entry` (632), `begin_main_thread` (641), `aligned_heap_address` (669), `system_alloc` (676), `allocate_buffer` (703), `linea_alloc_for_overwrite` (718), `linea_alloc` (736), `linea_free` (756), `linea_lease_slots_new` (776), `linea_lease_slots_drop` (785), `linea_lease_slots_available` (792), `linea_lease_slots_claim` (802), `linea_lease_slots_retire` (815), `linea_storage_extent` (826), `linea_storage_relocate_rows` (840), `take_table` (962), `release_table` (970), `lock_storage` (974), `unlock_storage` (984), `round_up` (990), `span_of` (995), `region_holding` (999), `extent_below` (1007), `verdict` (1019), `check_extent_locked` (1029), `take_table_in_time` (1060), `owns_table` (1080), `storage_fault` (1104), `forget_other_threads` (1121), `set_up` (1130), `reserve` (1141), `spill_slot` (1169), `spill_insert` (1173), `spill_remove` (1195), `spill_alloc` (1208), `checked_alloc_locked` (1218), `intact` (1256), `untouched` (1266), `checked_free_locked` (1273), `check_extent` (1306), `checked_alloc` (1312), `checked_free` (1319), `linea_set_args` (1353), `linea_claim_identity` (1367), `linea_arg_count` (1372), `terminated_length` (1381), `linea_arg_span` (1395), `linea_host_fields` (1404), `linea_env_count` (1446), `linea_env_span` (1450), `report_location` (1459), `linea_trap` (1467), `linea_panic` (1478).

### `runtime/loop.c` · Stage 4

Drive tasks and I/O to completion. Linea surface or reference in `std/io`, `std/task`. Preserve queue ownership, cancellation and event-loop lifetime.

`fail` (39), `lock` (44), `unlock` (49), `make_keys` (53), `keys` (59), `slot_at` (63), `linea_loop_claim_kind` (67), `linea_loop_claim` (95), `live_slot` (100), `linea_loop_find` (108), `linea_loop_retire` (117), `linea_loop_running` (132), `linea_io_current` (137), `count_run` (144), `linea_loop_runs` (158), `linea_io_switch` (166), `linea_loop_kind` (178), `linea_io_is_simulated` (188).

### `runtime/math.c` · Stage 1

Isolate the floating environment around platform math. Linea policy in `std/scalar/float.lin` handles rounding, exponent parity, power identities and special cases. Preserve signed zero, NaN, errno, exception flags and gradual underflow.

`control` (19), `set_control` (33), `enter` (48), `leave` (66), `nearest` (72), `square_root` (79), `linea_math_sqrt` (81), `linea_math_sin` (85), `linea_math_cos` (86), `linea_math_ln` (87), `linea_math_exp` (88), `linea_math_pow` (90).

### `runtime/net.c` · Stage 3

Bind sockets and resolve addresses. Linea surface or reference in `std/net`. Preserve oS socket structures, address ownership and readiness.

`unpack` (24), `pack` (33), `configure` (41), `stream_socket` (54), `linea_net_listen` (63), `failed` (83), `attempt_accept` (87), `connect_finished` (98), `attempt_connect` (117), `attempt_read` (129), `attempt_write` (137), `attempt` (145), `monotonic_now` (152), `wait_ready` (166), `perform_in_place` (207), `linea_io_perform` (236), `linea_net_accept` (265), `linea_net_connect` (270), `linea_net_read` (275), `linea_net_write` (283), `linea_net_local_address` (294), `linea_net_peer_address` (314), `linea_net_shutdown_write` (332), `linea_net_reset` (338), `linea_net_close` (358), `linea_net_resolve` (368).

### `runtime/parallelism.c` · Stage 3

Query Linux affinity or Darwin active processor count. `std/env` applies
cgroup limits. The remaining boundary uses platform CPU masks and sysctl.

`affinity_count` (14), `linea_available_parallelism` (33).

### `runtime/park.c` · Stage 4

Suspend and wake waiting tasks. Linea surface or reference in `std/task`. Preserve atomic wakeups, timeout races and lost-wakeup prevention.

`fail` (17), `must` (25), `linea_park_init` (29), `linea_park_destroy` (50), `linea_park_lock` (55), `linea_park_unlock` (60), `linea_unpark` (64), `monotonic_now` (69), `nanoseconds_of` (77), `linea_park_deadline_after` (84), `linea_park` (97).

### `runtime/pipe_signal.h` · Stage 3

Write without process-wide signal side effects. Linea surface or reference in `std/io`, `std/process`. Preserve signal mask restoration and interrupted writes.

`send_without_signal` (60), `report_bytes` (72).

### `runtime/process.c` · Stage 3

Spawn, wait and manage process pipes. Linea surface or reference in `std/process`. Preserve descriptor inheritance, environment lifetime and child cleanup.

`fail` (44), `refuse_simulated` (51), `children_reaped_by_kernel` (59), `split` (67), `above_standard` (87), `open_pipe` (100), `close_inherited` (139), `stream_action` (168), `linea_process_spawn` (195), `decode` (313), `wait_in_place` (326), `exit_descriptor` (342), `linea_process_wait` (377), `linea_process_kill` (408), `wait_ready` (417), `transfer` (433), `linea_pipe_read` (449), `linea_pipe_write` (453).

### `runtime/profile.c` · Stage 3

Collect and publish trace records. Linea surface or reference in `std/profile`, `std/fs`. Preserve concurrent writers, low-level hooks and atomic no-clobber publication.

`profile_context_slot` (64), `profile_origin_slot` (69), `profile_lane` (74), `omit_host_scope` (81), `trace_string` (89), `profile_clock` (111), `profile_parent` (121), `profile_stage` (140), `profile_discard` (154), `profile_open` (161), `linea_profile_open` (253), `linea_profile_finish_runtime` (257), `close_runtime_gpu_profile` (265), `open_runtime_gpu_profile` (269), `profile_runtime_gpu_open` (288), `profile_submission_credit_limit` (294), `profile_gpu_enabled` (295), `profile_timestamps_enabled` (296), `profile_labels_enabled` (297), `profile_classifier_enabled` (298), `profile_identity` (299), `linea_profile_begin` (301), `profile_source_capture` (345), `linea_profile_enabled` (354), `linea_profile_capture_origin` (355), `linea_profile_link_origin` (356), `append_host_event` (363), `linea_profile_end` (372), `profile_omit` (400), `provider_stage` (412), `profile_summary_record` (430), `profile_gpu_record` (451), `profile_device_record` (461), `profile_device_metal` (475), `profile_device_storage_final` (491), `profile_clock_record` (506), `matrix_provider_name` (517), `trace_device` (526), `trace_clock_sample` (563), `trace_source` (573), `trace_host` (582), `trace_gpu_dispatch` (591), `linea_profile_close` (629).

### `runtime/signals.c` · Stage 5

Install, chain and restore signal actions. Linea surface or reference in `std/task`. Preserve async-signal-safe operations and lock-free publication.

`publish_action` (71), `snapshot_action` (85), `fail` (101), `lock` (106), `unlock` (110), `check` (114), `claims_host_call` (122), `route` (149), `require_router` (179), `make_wake` (189), `linea_signal_acquire` (213), `linea_signal_release` (252), `linea_signal_wake_descriptor` (277), `linea_signal_watch` (284), `linea_signal_unwatch` (300), `catch_up` (313), `linea_signal_drain` (319), `linea_signal_catch_up` (330), `linea_signal_deliver_simulated` (336).

### `runtime/sim.c` · Stage 2

Simulate network, time and scheduled choices. Linea surface or reference in `std/io`, `std/task`, `std/net`. Preserve deterministic ordering, virtual time and event replay.

`fail` (101), `lock` (106), `unlock` (110), `outside` (114), `add_saturating` (118), `reserve` (123), `remove_index` (134), `draw` (149), `up_to` (157), `note` (164), `note_bytes` (182), `traced_answer` (192), `descriptor_of` (203), `index_of` (207), `entry_of` (212), `at` (219), `port_of` (224), `make_entry` (228), `free_contents` (260), `drop_entry` (278), `delay` (292), `schedule` (298), `append_received` (315), `deliver` (344), `next_event` (377), `host_of` (387), `port_in_use` (393), `free_port` (403), `listener_for` (414), `close_end` (428), `close_listener` (461), `settle` (478), `attempt_accept` (495), `attempt_connect` (509), `attempt_read` (546), `attempt_write` (566), `attempt` (600), `finish_operation` (609), `perform` (632), `linea_sim_open` (651), `linea_sim_advance` (675), `linea_sim_fingerprint` (688), `linea_sim_close` (700), `linea_sim_takes` (727), `running_sim` (741), `linea_sim_attempt` (747), `linea_sim_perform` (761), `linea_sim_listen` (794), `linea_sim_local_address` (815), `linea_sim_peer_address` (822), `linea_sim_shutdown_write` (833), `linea_sim_reset` (853), `linea_sim_release` (863), `linea_sim_clock_read` (893), `linea_sim_now` (912), `linea_sim_ready` (920), `linea_sim_next_event` (941), `linea_sim_jump` (950), `linea_sim_sleep` (958), `linea_sim_carrier` (965), `linea_sim_choice` (971).

### `runtime/sim.h` · Stage 2

Simulate network, time and scheduled choices. Linea surface or reference in `std/io`, `std/task`, `std/net`. Preserve deterministic ordering, virtual time and event replay.

`linea_sim_running` (59), `linea_sim_descriptor` (68).

### `runtime/task.c` · Stage 4

Schedule tasks and manage channels. Linea surface or reference in `std/task`. Preserve atomic queues, cancellation, joins and worker lifetimes.

`fail` (161), `execution_context` (168), `task_of` (175), `round_up` (179), `destroy_execution` (185), `destroy_record` (194), `run` (199), `join_thread` (239), `join` (253), `prepare_thread` (260), `run_fiber_body` (320), `fiber_body_finished` (328), `linea_task_prepare_on` (337), `start_task` (354), `linea_task_start` (374), `linea_task_start_migratable` (379), `linea_task_cancel` (384), `linea_chan_send` (397), `queued_for` (429), `take_oldest` (437), `linea_chan_recv` (450), `linea_chan_choose` (459), `linea_chan_offer` (464), `linea_chan_watch` (471), `linea_chan_unwatch` (485), `close_end` (497), `release_body` (509), `linea_chan_close` (514), `linea_task_join_result` (525), `linea_owner_open` (559), `linea_owner_call` (570), `linea_owner_next` (591), `linea_owner_answer` (607), `linea_owner_done` (619), `linea_owner_close` (632), `linea_owner_free` (641), `linea_chan_recv_until` (647).

### `runtime/tls.c` · Stage 3

Exchange encrypted data through the platform TLS provider. Linea surface or reference in `std/tls`. Preserve provider ownership, partial I/O and handshake failure.

`bytes_at` (13), `failure` (22), `held_session` (42), `adopt` (46), `name_hash` (67), `name_slot` (78), `names_room` (88), `linea_tls_client_open` (106), `linea_tls_server_open` (149), `give` (163), `linea_tls_receive` (173), `take` (206), `linea_tls_transmit` (216), `linea_tls_state` (229), `linea_tls_read` (239), `linea_tls_pending` (260), `linea_tls_write` (272), `linea_tls_close_notify` (284), `linea_tls_alpn` (289), `linea_tls_free` (303), `linea_tls_reason` (310).

### `runtime/tls_config.c` · Stage 3

Configure credentials and manage provider state. Linea surface or reference in `std/tls`. Preserve provider ABI, borrowed credentials and cancellation.

`bytes_at` (14), `failure` (23), `alpn_slices` (31), `root_store` (56), `accept_any_certificate` (65), `certified_key` (73), `linea_tls_client_config` (101), `linea_tls_server_config` (165), `linea_tls_client_config_free` (225), `linea_tls_server_config_free` (231).

### `runtime/tls_ops.h` · Stage 3

Release TLS configuration state. Linea surface or reference in `std/tls`. Preserve foreign object lifetime and error cleanup.

`tls_config_release` (69).

### `runtime/waitset.c` · Stage 4

Register, wake and retire readiness interests. Linea surface or reference in `std/io`, `std/task`. Preserve kernel event queues, stale identities and cancellation.

`fail` (93), `set_of` (101), `slot_at` (107), `load_state` (111), `swap_state` (115), `cookie_of` (119), `now_on` (124), `post` (154), `unqueue` (167), `linea_registration_signal` (175), `earlier` (183), `heap_set` (187), `heap_up` (192), `heap_down` (203), `heap_remove` (217), `expire` (229), `linea_waitset_open` (238), `linea_waitset_identity` (255), `linea_waitset_reserve` (259), `release_slot` (290), `reserved_slot` (302), `linea_waitset_unreserve` (309), `publish` (315), `linea_waitset_received` (321), `linea_waitset_returned` (329), `ensure_kernel` (340), `linea_waitset_descriptor` (408), `linea_waitset_ready` (440), `linea_waitset_timer` (447), `linea_waitset_signal` (465), `disarm` (485), `observe` (595), `simulated_set_ready` (614), `wait_in_simulation` (623), `linea_waitset_next` (634), `catch_up_signal` (678), `linea_waitset_take` (682), `linea_waitset_withdraw` (703), `linea_waitset_rehome` (720), `waitset_test_age` (748), `linea_waitset_close` (755).

### `src/backend/gpu/axis_fold.mlir` · Stage 2

Fold a strided axis. Linea surface or reference in `std/tensor/host_kernels`. Preserve ordered scalar recurrence and compensation.

`$entry$` (1).

### `src/backend/gpu/axis_reduce.mlir` · Stage 2

Map logical axis coordinates and scan values. Linea surface or reference in `std/tensor/cpu`. Preserve shape proof and ordered partials.

`linea_axis_offset` (4), `linea_axis_scan` (49).

### `src/backend/gpu/dispatch.mlir` · Stage 2

Translate dispatch coordinates. Linea surface or reference in `std/gpu`. Preserve checked linearized device indices.

`linea_dispatch_index` (3).

### `src/backend/gpu/float32.mlir` · Stage 2

Emulate IEEE binary32 primitives. Linea surface or reference in `std/scalar/float`. Preserve exact rounding, subnormal preservation and exceptional values.

`linea_f32_jam` (21), `linea_f32_clz` (42), `linea_f32_pack` (54), `linea_f32_add` (111), `linea_f32_sub` (204), `linea_f32_mul` (216), `linea_f32_div` (327), `linea_f32_unordered` (615), `linea_f32_eq` (627), `linea_f32_ne` (641), `linea_f32_lt` (650), `linea_f32_le` (674), `linea_f32_gt` (681), `linea_f32_ge` (686).

### `src/backend/gpu/float64_division.mlir` · Stage 2

Emulate binary64 division. Linea surface or reference in `std/scalar/float`. Preserve exact integer significands and rounding.

`linea_f64_div_shift` (5), `linea_f64_div_pack` (23), `linea_f64_div` (86).

### `src/backend/gpu/map.mlir` · Stage 2

Apply scalar callbacks. Linea surface or reference in `std/gpu/pending`. Preserve checked element access and exact extent.

`ENTRY` (1).

### `src/backend/gpu/map_split.mlir` · Stage 2

Write both outputs of a scalar callback. Linea surface or reference in `std/gpu/record_matrix`. Preserve disjoint destinations and complete publication.

`ENTRY` (1).

### `src/backend/gpu/matmul.mlir` · Stage 2

Compute a matrix product. Linea surface or reference in `std/tensor/cpu`. Preserve reduction order, strides and live seeds.

`$entry$` (3).

### `src/backend/gpu/matmul_classify.mlir` · Stage 2

Admit operands to device arithmetic. Linea surface or reference in `std/tensor/cpu`. Preserve numerical envelope, exceptional inputs and fallback.

`linea_matmul_admits$suffix$` (5), `linea_matmul_classify$suffix$` (11).

### `src/backend/gpu/matmul_cooperative.mlir` · Stage 2

Contract cooperative matrix tiles. Linea surface or reference in `std/tensor/cpu`. Preserve tile memory, barriers and arithmetic order.

`$entry$` (6).

### `src/backend/gpu/matmul_tiled.mlir` · Stage 2

Contract tiled matrix products. Linea surface or reference in `std/tensor/cpu`. Preserve workgroup storage, bounds and ordered arithmetic.

`$entry$` (3).

### `src/backend/gpu/outer.mlir` · Stage 2

Apply a pairwise outer operation. Linea surface or reference in `std/tensor`, `std/gpu`. Preserve checked broadcast indexing.

`ENTRY` (1).

### `src/backend/gpu/reduce.mlir` · Stage 2

Reduce values into a scalar. Linea surface or reference in `std/tensor/host_kernels`. Preserve associativity, ordered arithmetic and synchronization.

`linea_reduce` (3).

### `src/backend/gpu/scan_words.mlir` · Stage 2

Scan words across device groups. Linea surface or reference in `std/tensor`, `std/gpu`. Preserve prefix order and workgroup barriers.

`linea_scan_words` (5), `linea_scan_cooperative` (117).

### `src/backend/gpu/uint32_to_float32.mlir` · Stage 2

Convert unsigned words to binary32. Linea surface or reference in `std/scalar/float`. Preserve nearest-even rounding and exact conversion.

`linea_u32_to_f32` (3).

### `src/backend/gpu/uint64_to_float32.mlir` · Stage 2

Convert wide unsigned words to binary32. Linea surface or reference in `std/scalar/float`. Preserve nearest-even rounding and exact conversion.

`linea_u64_to_f32` (4).

### `src/backend/gpu/uniform_map.mlir` · Stage 2

Apply a callback with shared arguments. Linea surface or reference in `std/gpu/pending`. Preserve uniform lifetime and checked extents.

`ENTRY` (1).

### `src/backend/gpu/zip.mlir` · Stage 2

Apply a binary callback. Linea surface or reference in `std/gpu/pending`. Preserve disjoint output and broadcast bounds.

`ENTRY` (1).

### `tools/target-plan/main.cpp` · Stage 5

Query LLVM target capabilities and decode planning requests. Linea surface or reference in `src/driver/target_plan.zig`. Preserve typed request validation, LLVM ABI and deterministic answers.

`require` (38), `keys` (41), `string` (48), `id` (53), `castOpcode` (87), `floatToInteger` (96), `integerBits` (99), `numericType` (102), `integerPredicate` (106), `affineMemory` (119), `irregularMemory` (122), `memory` (125), `supported` (128), `preferScalarAffine` (136), `cost` (150), `preferMaximumReduction` (215), `main` (222).
