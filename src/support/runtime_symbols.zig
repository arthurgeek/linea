const std = @import("std");
const testing = std.testing;

pub const library_name = "linea_rt";
pub const archive_name = "lib" ++ library_name ++ ".a";
/// The same runtime with the checking allocator, which turns a use of freed
/// storage, a second disposal or a store outside an allocation into an abort.
pub const checked_archive_name = "lib" ++ library_name ++ "_checked.a";

pub const entry = "main";
pub const trap = "linea_trap";
pub const panic = "linea_panic";
pub const set_args = "linea_set_args";
/// What the runtime's I/O entries hand every extent to before a system call.
pub const storage_extent = "linea_storage_extent";
pub const storage_relocate_rows = "linea_storage_relocate_rows";
/// What the socket operations call to check the bytes they are handed, as the
/// I/O entries do.
pub const byte_range = "linea_io_byte_range";
/// Defined only by the checking runtime, so an archive answers whether it
/// checks storage.
pub const storage_checked = "linea_storage_checked";
/// What a task's thread calls before and after it runs Linea code, to install
/// and remove its alternate signal stack and record its stack's guard.
pub const thread_begin = "linea_thread_begin";
pub const thread_end = "linea_thread_end";

/// Whether a runtime archive holds the checking allocator: whether its bytes
/// name the symbol only that allocator defines. Every archive format spells a
/// defined symbol in its symbol table.
pub fn holdsStorageChecks(archive: []const u8) bool {
    return std.mem.indexOf(u8, archive, storage_checked) != null;
}

/// Every symbol the runtime and the C startup path own.
///
/// A symbol this language defines carries a prefix, and that prefix is what
/// stops a declaration called `linea_trap` linking against the runtime's — a
/// trap that does not trap is the worst shape of failure. An `export`
/// deliberately steps outside the prefix, because a C header has to read like
/// the source, so it needs this instead: the one place that says which names
/// are already spoken for.
///
/// Two passes read it for opposite reasons. The checker reads it to refuse an
/// export that would collide, before anything is emitted. The backend reads it
/// to spell the symbols themselves, so what is refused and what is defined
/// cannot drift into disagreeing about a name.
const owned = [_][]const u8{
    // What the C runtime calls, which the entry wrapper defines for a program.
    entry,
    // What a trap reaches, and what a program hands its arguments to.
    trap,
    panic,
    set_args,
    // What the runtime's own files call between themselves.
    storage_extent,
    byte_range,
    storage_checked,
    thread_begin,
    thread_end,
};

/// Private C provider interface shared by gpu.c and gpu_metal.c. Its
/// opaque pointers, structures and conditional platform implementations
/// are checked by the C compiler against gpu_metal.h. The language must
/// never call this interface directly, even though its symbols are global.
pub const private_provider_functions = [_][]const u8{
    "linea_metal_open",
    "linea_metal_close",
    "linea_metal_open_default",
    "linea_metal_max_buffer_length",
    "linea_metal_memory_observation",
    "linea_metal_device_identity",
    "linea_metal_guarded_float32_supported",
    "linea_metal_buffer_contents",
    "linea_metal_buffer_new",
    "linea_metal_native_object_drop",
    "linea_metal_buffer_write",
    "linea_metal_buffer_read",
    "linea_metal_matrix_pipeline",
    "linea_metal_pipeline_new",
    "linea_metal_batch_prepare",
    "linea_metal_dispatch_prepare",
    "linea_metal_enable_mps",
    "linea_metal_mps_plan_new",
    "linea_metal_mps_plan_drop",
    "linea_metal_mps_prepare",
    "linea_metal_mps_classified_prepare",
    "linea_metal_mps_prepare_timeline",
    "linea_metal_matrix_prepare",
    "linea_metal_command_commit",
    "linea_metal_command_wait",
    "linea_metal_command_times",
    "linea_metal_shader_hash",
    "linea_metal_command_drop",
};

pub fn isPrivateProviderFunction(name: []const u8) bool {
    for (private_provider_functions) |symbol| {
        if (std.mem.eql(u8, symbol, name)) return true;
    }
    return false;
}

/// Whether a name is one the runtime already owns.
pub fn holds(name: []const u8) bool {
    if (isPrivateProviderFunction(name)) return true;
    for (owned) |s| {
        if (std.mem.eql(u8, s, name)) return true;
    }
    for (std.enums.values(@import("float_math.zig").Operation)) |operation| {
        if (std.mem.eql(u8, operation.symbol(), name)) return true;
    }
    for (internal_functions) |signature| {
        if (std.mem.eql(u8, signature.symbol, name)) return true;
    }
    return false;
}

/// Whether the runtime calls a symbol it does not define, on any target it is
/// built for: a C library function such as `free`, or one of the runtime's own
/// files calls in another. A C host linking a library beside the runtime links
/// one definition of each name, so a library exporting one would replace the
/// function the runtime calls. Read from the undefined symbols of the
/// runtime's objects compiled for every target (`build/runtime_imports.zig`
/// writes them one per line, as C spells them), so a call the runtime gains is
/// covered without a list to keep, and the set does not depend on the host.
pub fn imports(name: []const u8) bool {
    return listingImports(@embedFile("runtime_imports"), name);
}

/// Whether a listing of one name per line names `name`.
fn listingImports(listing: []const u8, name: []const u8) bool {
    if (name.len == 0) return false;
    var lines = std.mem.tokenizeScalar(u8, listing, '\n');
    while (lines.next()) |line| {
        if (std.mem.eql(u8, line, name)) return true;
    }
    return false;
}

/// A scalar a runtime function's signature names, as C and Linea agree on it.
/// `ptr` is an address the compiler passes as a pointer: no Linea declaration
/// spells it, so only the symbols the compiler owns use it. `callback` is the
/// address of a function C calls: the Linea declaration spells a plain `fn`
/// type, whose parameters and result [T-ExternCallback] holds to what
/// crosses, and C a function pointer type.
pub const Scalar = enum { u8, i32, u32, i64, u64, f32, f64, ptr, callback, unit };

/// How a runtime function takes a parameter: by value, or through a pointer
/// the callee writes, which a Linea declaration spells `inout`.
pub const Passing = enum { read, inout };

/// The function a `callback` parameter's address names, as C calls it: the
/// scalars it takes, each by value, and the one it answers. `address` is the
/// position of a parameter C passes an address of typed bytes in, the one the
/// call that took the callback was given; the function a program passes may
/// declare that parameter as a `mem.address.Address`, which crosses as its
/// `UInt64`.
pub const Callback = struct {
    parameters: []const Scalar,
    result: Scalar,
    address: ?u8 = null,
    /// The outer runtime-call argument whose typed bytes are handed back in
    /// `address`. This is a compiler contract, independent of the C ABI shape.
    address_argument: ?u8 = null,
};

/// A parameter's scalar, how it is passed, and for a `callback` the shape of
/// the function C calls through it, which [T-ExternRuntime] holds the Linea
/// declaration's function type to. `address` marks a `u64` that is the
/// address of bytes the runtime reads, writes or frees: typed bytes it copies
/// to another task before the call returns, writes with bytes another task
/// sent, or keeps for a task it starts, and a buffer's or a slice's bytes it
/// hands a system call, parses or frees. It is the one place [T-RawAddress]
/// lets `address.raw` turn an address into a number, so the argument there
/// is an `Address` the standard library made from what owns the bytes.
pub const Parameter = struct { scalar: Scalar, passing: Passing = .read, callback: ?*const Callback = null, address: bool = false, held: Held = .none };

/// What a number crossing to or from the runtime stands for, where a value
/// must own it for the call to be safe: the address of bytes a buffer or a
/// slice holds, a descriptor, an allocation, a directory stream, the
/// process ID of a child not yet reaped, or a TLS configuration or session.
/// The runtime trusts each such
/// number, so a symbol taking or answering one is confined to the standard
/// library module whose types keep it, which the table's test holds.
pub const Held = enum { none, bytes, descriptor, allocation, stream, child, tls, gpu };

/// Whether two parameters are the same as C declares them, a callback's shape
/// compared by what it holds rather than by where it is. Which parameter is an
/// address of typed bytes is the table's to say, and C's prototype says
/// nothing of it, so the mark is not compared.
pub fn sameParameter(a: Parameter, b: Parameter) bool {
    if (a.scalar != b.scalar or a.passing != b.passing) return false;
    const left = a.callback orelse return b.callback == null;
    const right = b.callback orelse return false;
    return left.result == right.result and std.mem.eql(Scalar, left.parameters, right.parameters);
}

/// Where a symbol's definition comes from.
pub const Provider = enum {
    /// The runtime library defines it; `runtime/` holds its C prototype.
    runtime,
    /// Lowering replaces the standard library's declaration of it with a
    /// checked access or a bit cast, so no definition exists anywhere to link
    /// against.
    lowering,
    /// The emitted module defines it, because C's startup calls it.
    generated,
};

/// Which declarations may name a symbol ([T-ExternRuntime]).
pub const DeclaredBy = union(enum) {
    /// The compiler, which refuses the name in any declaration ([T-Extern]).
    compiler,
    /// Any module its root grants `extern`, the standard library's included.
    /// Only a symbol that neither answers nor takes a number something must
    /// own -- an allocation, a descriptor, an address of bytes -- is open.
    granted,
    /// The standard library's `module` alone. The runtime trusts every call of
    /// such a symbol with a number only that module's types keep: an
    /// allocation, a descriptor, a prepared task, a call queue or an endpoint
    /// that a linear value owns, the address of bytes a buffer or a slice
    /// holds, or the address of typed bytes `address.raw` gives. A symbol lowering replaces
    /// is held here too, since only that module's declaration is replaced.
    /// `reached_through` is the standard library operation a program calls
    /// instead, which the refusal of another declaration names.
    library: struct { module: []const u8, reached_through: []const u8 },

    /// The standard library module that alone may declare the symbol, or null.
    pub fn home(self: DeclaredBy) ?[]const u8 {
        return switch (self) {
            .library => |library| library.module,
            else => null,
        };
    }
};

/// Migration behavior of a compiler-owned native boundary. Conditional
/// callbacks still require invocation-level coverage; a symbol alone cannot
/// certify its callbacks or the suspension paths reached by an invocation.
pub const MigrationContract = enum {
    neutral,
    /// The runtime checks each invocation before any native effects. This
    /// does not certify every path through the symbol as migration-neutral.
    runtime_guarded,
    conditional_callbacks,
    bound_by_context,
    unknown,
};

/// One function in the `linea_` namespace and the signature it has.
pub const Signature = struct {
    symbol: []const u8,
    parameters: []const Parameter,
    result: Scalar,
    /// What the result stands for, where something must own it.
    answers: Held = .none,
    provider: Provider = .runtime,
    /// Which declarations may name it. Every row states it, so a symbol added
    /// to the table is not open to every module granted `extern` unless its
    /// row says so.
    declared_by: DeclaredBy,
    /// Control never returns from a call to it.
    noreturn: bool = false,
    /// The runtime calls back into Linea code in a task it starts, so a
    /// body handed to it runs while its caller goes on ([T-ThreadStart]).
    starts_task: bool = false,
    /// The certified device-acquisition boundary also requires GPU support in
    /// the compiler, independently of the runtime archive supplied at link time.
    opens_gpu: bool = false,
    /// This diagnostic boundary answers UInt64 zero in an ordinary build; no
    /// native call or profiling side effect occurs.
    profile_only: bool = false,
    migration_contract: MigrationContract = .unknown,
};

fn p(scalar: Scalar) Parameter {
    return .{ .scalar = scalar };
}

/// The address of typed bytes another task reads or writes; see
/// `Parameter.address`.
const typed_bytes: Parameter = .{ .scalar = .u64, .address = true };

/// A `callback` parameter naming a function C calls with `parameters` and
/// expects `result` from, whose parameter at `address` is the address the
/// call was given for it.
fn cb(comptime parameters: []const Scalar, comptime result: Scalar, comptime address: ?u8) Parameter {
    const shape = comptime Callback{ .parameters = parameters, .result = result, .address = address };
    return .{ .scalar = .callback, .callback = &shape };
}

fn cbFrom(comptime parameters: []const Scalar, comptime result: Scalar, comptime address: u8, comptime argument: u8) Parameter {
    const shape = comptime Callback{ .parameters = parameters, .result = result, .address = address, .address_argument = argument };
    return .{ .scalar = .callback, .callback = &shape };
}

const written: Parameter = .{ .scalar = .u64, .passing = .inout };

/// The address of bytes a buffer or a slice holds, which the runtime reads or
/// writes. Passed as `address.raw` of an `Address[UInt8]` the standard
/// library made from the buffer or slice.
const bytes_at: Parameter = .{ .scalar = .u64, .held = .bytes, .address = true };
/// A descriptor a linear value owns.
const descriptor: Parameter = .{ .scalar = .i32, .held = .descriptor };
/// The address of the runtime's stream over one open directory, which a
/// linear `mem.DirStream` keeps.
const dir_stream: Parameter = .{ .scalar = .u64, .held = .stream };
/// The address of the runtime's rustls configuration or session, which a
/// linear `mem.TlsConfig` or `mem.TlsSession` keeps.
const tls_object: Parameter = .{ .scalar = .u64, .held = .tls };
/// The address of an allocation a buffer owns, which the runtime frees.
const allocation: Parameter = .{ .scalar = .u64, .held = .allocation, .address = true };
/// The parent's end of a child's pipe, which a spawn writes and a linear
/// `process.PipeReader` or `process.PipeWriter` then owns.
const spawned_pipe: Parameter = .{ .scalar = .i32, .passing = .inout, .held = .descriptor };
/// The process ID of a child a linear `process.Child` owns: until `wait`
/// reaps it, no other process can be given the number.
const child: Parameter = .{ .scalar = .i32, .held = .child };

const gpu_object: Parameter = .{ .scalar = .u64, .held = .gpu };
const gpu_output: Parameter = .{ .scalar = .u64, .passing = .inout, .held = .gpu };

/// What C's startup calls: the wrapper the emitted module defines around the
/// program's entry. The runtime's `linea_set_args` receives what it is passed.
pub const entry_signature: Signature = .{
    .symbol = entry,
    .declared_by = .compiler,
    .parameters = &.{ p(.i32), p(.ptr) },
    .result = .i32,
    .provider = .generated,
};
/// A trap: the kind's number, then the file name and the line and column.
pub const trap_signature: Signature = .{
    .symbol = trap,
    .declared_by = .compiler,
    .parameters = &.{ p(.i32), p(.ptr), p(.i32), p(.i32) },
    .result = .unit,
    .noreturn = true,
};
/// A panic: the message's address and length, then the file name and the line
/// and column.
pub const panic_signature: Signature = .{
    .symbol = panic,
    .declared_by = .compiler,
    .parameters = &.{ p(.u64), p(.u64), p(.ptr), p(.i32), p(.i32) },
    .result = .unit,
    .noreturn = true,
};
/// The program's argument count and vector, handed over before it runs.
pub const set_args_signature: Signature = .{
    .symbol = set_args,
    .declared_by = .compiler,
    .parameters = &.{ p(.i32), p(.ptr) },
    .result = .unit,
};
pub const storage_extent_signature: Signature = .{
    .symbol = storage_extent,
    .declared_by = .compiler,
    .parameters = &.{ p(.u64), p(.u64) },
    .result = .unit,
};
/// The alternate signal stack's address and size, then the bounds of the
/// stack's guard pages. It answers zero, or the errno that kept the signal
/// stack from being installed.
/// The address and length of a program's bytes; it answers zero, or the errno
/// that keeps them from a system call.
pub const byte_range_signature: Signature = .{
    .symbol = byte_range,
    .declared_by = .compiler,
    .parameters = &.{ p(.u64), p(.u64) },
    .result = .i32,
};
pub const thread_begin_signature: Signature = .{
    .symbol = thread_begin,
    .declared_by = .compiler,
    .parameters = &.{ p(.u64), p(.u64), p(.u64), p(.u64) },
    .result = .i32,
};
pub const thread_end_signature: Signature = .{
    .symbol = thread_end,
    .declared_by = .compiler,
    .parameters = &.{},
    .result = .unit,
};

pub const fiber_restrict_signature: Signature = .{ .symbol = "linea_fiber_restrict_current", .declared_by = .compiler, .parameters = &.{}, .result = .unit };

pub const foreign_enter = "linea_foreign_enter";
pub const foreign_leave = "linea_foreign_leave";
pub const foreign_depth = "linea_foreign_depth";
pub const foreign_enter_signature: Signature = .{ .symbol = foreign_enter, .declared_by = .compiler, .parameters = &.{}, .result = .unit };
pub const foreign_leave_signature: Signature = .{ .symbol = foreign_leave, .declared_by = .compiler, .parameters = &.{}, .result = .unit };
pub const foreign_depth_signature: Signature = .{ .symbol = foreign_depth, .declared_by = .compiler, .parameters = &.{}, .result = .u64 };

/// The signature of every float-math operation, in the operation's own order.
pub const math_functions = math: {
    const operations = std.enums.values(@import("float_math.zig").Operation);
    var table: [operations.len]Signature = undefined;
    for (operations, 0..) |operation, i| {
        table[i] = .{
            .symbol = operation.symbol(),
            .parameters = if (operation.arity() == 2) &.{ p(.f64), p(.f64) } else &.{p(.f64)},
            .result = .f64,
            .declared_by = .compiler,
            // The runtime restores errno, rounding, exception state and
            // architecture control words before returning numeric results.
            .migration_contract = .neutral,
        };
    }
    break :math table;
};

pub const math_sqrt_packet_signature: Signature = .{
    .symbol = "linea_math_sqrt_packet",
    .parameters = &.{ p(.ptr), p(.ptr), p(.u64) },
    .result = .unit,
    .declared_by = .compiler,
    .migration_contract = .neutral,
};

/// Both start paths publish the same body, release callback and typed storage.
pub const task_start_signature: Signature = .{
    .symbol = "linea_task_start",
    .parameters = &.{ p(.u64), cbFrom(&.{ .u64, .u64, .u64 }, .unit, 1, 3), cbFrom(&.{ .u64, .u64 }, .unit, 0, 5), typed_bytes, p(.u64), typed_bytes },
    .result = .u64,
    .starts_task = true,
    // The callbacks run in the child or on its later join. Starting publishes
    // the child's logical execution record without borrowing the caller's TLS.
    .migration_contract = .neutral,
    .declared_by = .{ .library = .{ .module = "task", .reached_through = "`start` on a `task.Slot`" } },
};

pub const task_start_migratable_signature: Signature = blk: {
    var signature = task_start_signature;
    signature.symbol = "linea_task_start_migratable";
    signature.declared_by = .compiler;
    break :blk signature;
};

/// What the runtime's own files call between themselves: park and registration
/// operations, execution contexts and simulated backends. No Linea declaration
/// names them; they are owned so that no `export` takes their names.
pub const profile_open_signature: Signature = .{ .symbol = "linea_profile_open", .declared_by = .compiler, .parameters = &.{ p(.ptr), p(.i32), p(.ptr) }, .result = .i32 };
pub const profile_begin_signature: Signature = .{ .symbol = "linea_profile_begin", .declared_by = .compiler, .parameters = &.{ p(.ptr), p(.ptr), p(.ptr), p(.u64), p(.u64), p(.u64) }, .result = .u64 };
pub const profile_end_signature: Signature = .{ .symbol = "linea_profile_end", .declared_by = .compiler, .parameters = &.{ p(.u64), p(.ptr), p(.ptr), p(.ptr), p(.u64), p(.u64), p(.u64) }, .result = .unit };
pub const profile_finish_runtime_signature: Signature = .{ .symbol = "linea_profile_finish_runtime", .declared_by = .compiler, .parameters = &.{p(.i32)}, .result = .i32 };
pub const profile_close_signature: Signature = .{ .symbol = "linea_profile_close", .declared_by = .compiler, .parameters = &.{}, .result = .i32 };

pub const internal_functions = [_]Signature{
    math_sqrt_packet_signature,
    profile_open_signature,
    profile_begin_signature,
    profile_end_signature,
    profile_close_signature,
    profile_finish_runtime_signature,
    task_start_migratable_signature,
    .{ .symbol = "linea_alloc_for_overwrite", .declared_by = .compiler, .parameters = &.{p(.u64)}, .result = .u64 },
    .{ .symbol = "linea_gpu_submit", .declared_by = .compiler, .parameters = &.{ p(.u64), p(.u64), p(.ptr), p(.u64), p(.u64) }, .result = .i64 },
    .{ .symbol = "linea_gpu_buffer_write", .declared_by = .compiler, .parameters = &.{ p(.u64), p(.ptr), p(.u64) }, .result = .i64 },
    .{ .symbol = "linea_gpu_buffer_read", .declared_by = .compiler, .parameters = &.{ p(.u64), p(.ptr), p(.u64) }, .result = .i64 },
    .{ .symbol = "linea_gpu_supports_int64", .declared_by = .compiler, .parameters = &.{p(.u64)}, .result = .i32 },
    .{ .symbol = "linea_fiber_metadata_held", .declared_by = .compiler, .parameters = &.{}, .result = .i32 },
    .{ .symbol = "linea_fiber_sim_create", .declared_by = .compiler, .parameters = &.{p(.u64)}, .result = .ptr },
    .{ .symbol = "linea_fiber_sim_switch", .declared_by = .compiler, .parameters = &.{ p(.u64), p(.u64) }, .result = .unit },
    .{ .symbol = "linea_fiber_sim_destroy", .declared_by = .compiler, .parameters = &.{p(.ptr)}, .result = .unit },
    .{ .symbol = "linea_fiber_sim_step", .declared_by = .compiler, .parameters = &.{p(.u64)}, .result = .i32 },
    .{ .symbol = "linea_fiber_sim_park", .declared_by = .compiler, .parameters = &.{ p(.ptr), p(.u64) }, .result = .i32 },
    .{ .symbol = "linea_sim_carrier", .declared_by = .compiler, .parameters = &.{p(.u64)}, .result = .ptr },
    .{ .symbol = "linea_sim_choice", .declared_by = .compiler, .parameters = &.{p(.u64)}, .result = .u64 },
    .{ .symbol = "linea_sim_attempt", .declared_by = .compiler, .parameters = &.{p(.ptr)}, .result = .i64 },
    fiber_restrict_signature,
    foreign_enter_signature,
    foreign_leave_signature,
    foreign_depth_signature,
    .{ .symbol = "linea_fiber_perform", .declared_by = .compiler, .parameters = &.{ p(.ptr), cb(&.{.ptr}, .i64, 0) }, .result = .i64 },
    .{ .symbol = "linea_fiber_perform_net", .declared_by = .compiler, .parameters = &.{ p(.ptr), cb(&.{.ptr}, .i64, 0) }, .result = .i64 },
    .{ .symbol = "linea_completion_open", .declared_by = .compiler, .parameters = &.{p(.i32)}, .result = .ptr },
    .{ .symbol = "linea_completion_close", .declared_by = .compiler, .parameters = &.{p(.ptr)}, .result = .unit },
    .{ .symbol = "linea_completion_submit", .declared_by = .compiler, .parameters = &.{ p(.ptr), p(.ptr), p(.ptr) }, .result = .u64 },
    .{ .symbol = "linea_completion_cancel", .declared_by = .compiler, .parameters = &.{ p(.ptr), p(.u64) }, .result = .unit },
    .{ .symbol = "linea_completion_next", .declared_by = .compiler, .parameters = &.{ p(.ptr), p(.ptr) }, .result = .i32 },
    .{ .symbol = "linea_completion_flush", .declared_by = .compiler, .parameters = &.{p(.ptr)}, .result = .unit },
    .{ .symbol = "linea_completion_retry", .declared_by = .compiler, .parameters = &.{p(.ptr)}, .result = .i32 },
    .{ .symbol = "linea_completion_replay_stale", .declared_by = .compiler, .parameters = &.{ p(.ptr), p(.u64) }, .result = .i32 },
    .{ .symbol = "linea_fiber_wait_descriptor", .declared_by = .compiler, .parameters = &.{ p(.i32), p(.u8), p(.u64) }, .result = .i64 },
    .{ .symbol = "linea_fiber_sleep", .declared_by = .compiler, .parameters = &.{p(.u64)}, .result = .i64 },
    .{ .symbol = "linea_context_init", .declared_by = .compiler, .parameters = &.{ p(.ptr), p(.ptr), p(.u64), cb(&.{.ptr}, .unit, 0), p(.ptr) }, .result = .unit },
    .{ .symbol = "linea_context_switch", .declared_by = .compiler, .parameters = &.{ p(.ptr), p(.ptr) }, .result = .unit },
    .{ .symbol = "linea_thread_guard_bounds", .declared_by = .compiler, .parameters = &.{ .{ .scalar = .u64, .passing = .inout }, .{ .scalar = .u64, .passing = .inout } }, .result = .unit },
    .{ .symbol = "linea_thread_guard_prepare", .declared_by = .compiler, .parameters = &.{ p(.u64), p(.u64) }, .result = .unit },
    .{ .symbol = "linea_thread_guard_commit", .declared_by = .compiler, .parameters = &.{}, .result = .unit },
    .{ .symbol = "linea_fiber_create", .declared_by = .compiler, .parameters = &.{ p(.u64), p(.u64), cb(&.{.ptr}, .unit, 0), cb(&.{.ptr}, .unit, 0), p(.ptr), .{ .scalar = .i32, .passing = .inout } }, .result = .ptr },
    .{ .symbol = "linea_fiber_start", .declared_by = .compiler, .parameters = &.{p(.ptr)}, .result = .unit },
    .{ .symbol = "linea_fiber_start_compiled", .declared_by = .compiler, .parameters = &.{p(.ptr)}, .result = .unit },
    .{ .symbol = "linea_fiber_destroy", .declared_by = .compiler, .parameters = &.{p(.ptr)}, .result = .unit },
    .{ .symbol = "linea_fiber_active", .declared_by = .compiler, .parameters = &.{}, .result = .i32 },
    .{ .symbol = "linea_fiber_park", .declared_by = .compiler, .parameters = &.{ p(.ptr), p(.u64) }, .result = .i32 },
    .{ .symbol = "linea_fiber_unpark", .declared_by = .compiler, .parameters = &.{p(.ptr)}, .result = .unit },
    .{ .symbol = "linea_fiber_yield", .declared_by = .compiler, .parameters = &.{}, .result = .unit },
    .{ .symbol = "linea_loop_claim_kind", .declared_by = .compiler, .parameters = &.{ p(.ptr), p(.u8) }, .result = .u64 },
    .{ .symbol = "linea_loop_kind", .declared_by = .compiler, .parameters = &.{p(.u64)}, .result = .u8 },
    .{ .symbol = "linea_park_init", .declared_by = .compiler, .parameters = &.{p(.ptr)}, .result = .i32 },
    .{ .symbol = "linea_park_destroy", .declared_by = .compiler, .parameters = &.{p(.ptr)}, .result = .unit },
    .{ .symbol = "linea_park_lock", .declared_by = .compiler, .parameters = &.{p(.ptr)}, .result = .unit },
    .{ .symbol = "linea_park_unlock", .declared_by = .compiler, .parameters = &.{p(.ptr)}, .result = .unit },
    .{ .symbol = "linea_park", .declared_by = .compiler, .parameters = &.{ p(.ptr), p(.u64) }, .result = .i32 },
    .{ .symbol = "linea_unpark", .declared_by = .compiler, .parameters = &.{p(.ptr)}, .result = .unit },
    .{ .symbol = "linea_park_deadline_after", .declared_by = .compiler, .parameters = &.{p(.u64)}, .result = .u64 },
    .{ .symbol = "linea_registration_signal", .declared_by = .compiler, .parameters = &.{p(.ptr)}, .result = .unit },
    .{ .symbol = "linea_chan_watch", .declared_by = .compiler, .parameters = &.{ p(.u64), p(.ptr), p(.i32) }, .result = .unit },
    .{ .symbol = "linea_chan_unwatch", .declared_by = .compiler, .parameters = &.{p(.u64)}, .result = .unit },
    .{ .symbol = "linea_signal_wake_descriptor", .declared_by = .compiler, .parameters = &.{}, .result = .i32 },
    .{ .symbol = "linea_signal_watch", .declared_by = .compiler, .parameters = &.{ p(.ptr), p(.ptr), p(.u64), p(.u8) }, .result = .unit },
    .{ .symbol = "linea_signal_unwatch", .declared_by = .compiler, .parameters = &.{p(.ptr)}, .result = .unit },
    .{ .symbol = "linea_signal_drain", .declared_by = .compiler, .parameters = &.{}, .result = .unit },
    .{ .symbol = "linea_signal_catch_up", .declared_by = .compiler, .parameters = &.{p(.ptr)}, .result = .unit },
    .{ .symbol = "linea_sim_now", .declared_by = .compiler, .parameters = &.{}, .result = .u64 },
    .{ .symbol = "linea_sim_ready", .declared_by = .compiler, .parameters = &.{ p(.i32), p(.u8) }, .result = .i32 },
    .{ .symbol = "linea_sim_next_event", .declared_by = .compiler, .parameters = &.{}, .result = .u64 },
    .{ .symbol = "linea_sim_jump", .declared_by = .compiler, .parameters = &.{p(.u64)}, .result = .unit },
    .{ .symbol = "linea_loop_claim", .declared_by = .compiler, .parameters = &.{p(.ptr)}, .result = .u64 },
    .{ .symbol = "linea_loop_find", .declared_by = .compiler, .parameters = &.{p(.u64)}, .result = .ptr },
    .{ .symbol = "linea_loop_retire", .declared_by = .compiler, .parameters = &.{p(.u64)}, .result = .unit },
    .{ .symbol = "linea_loop_running", .declared_by = .compiler, .parameters = &.{}, .result = .ptr },
    .{ .symbol = "linea_loop_runs", .declared_by = .compiler, .parameters = &.{p(.u64)}, .result = .u64 },
    .{ .symbol = "linea_sim_takes", .declared_by = .compiler, .parameters = &.{p(.i32)}, .result = .i32 },
    .{ .symbol = "linea_sim_perform", .declared_by = .compiler, .parameters = &.{p(.ptr)}, .result = .i64 },
    .{ .symbol = "linea_sim_listen", .declared_by = .compiler, .parameters = &.{ p(.u64), p(.u64) }, .result = .i64 },
    .{ .symbol = "linea_sim_local_address", .declared_by = .compiler, .parameters = &.{p(.i32)}, .result = .i64 },
    .{ .symbol = "linea_sim_peer_address", .declared_by = .compiler, .parameters = &.{p(.i32)}, .result = .i64 },
    .{ .symbol = "linea_sim_shutdown_write", .declared_by = .compiler, .parameters = &.{p(.i32)}, .result = .i64 },
    .{ .symbol = "linea_sim_reset", .declared_by = .compiler, .parameters = &.{p(.i32)}, .result = .i64 },
    .{ .symbol = "linea_sim_release", .declared_by = .compiler, .parameters = &.{p(.i32)}, .result = .i64 },
    .{ .symbol = "linea_sim_clock_read", .declared_by = .compiler, .parameters = &.{ p(.u8), .{ .scalar = .i64, .passing = .inout }, .{ .scalar = .u64, .passing = .inout } }, .result = .i64 },
    .{ .symbol = "linea_sim_sleep", .declared_by = .compiler, .parameters = &.{p(.u64)}, .result = .i64 },
};

/// Every function the compiler owns, with the signature its emitted calls and
/// declarations are written from and that the runtime's C is held to. The
/// emitter prints from these rows rather than restating widths, so a width
/// changed here changes the module and is compared with the C by the test in
/// `build/`.
pub const owned_functions = [_]Signature{
    entry_signature,
    trap_signature,
    panic_signature,
    set_args_signature,
    storage_extent_signature,
    byte_range_signature,
    thread_begin_signature,
    thread_end_signature,
} ++ math_functions ++ internal_functions;

fn heldBy(comptime module: []const u8, comptime reached_through: []const u8) DeclaredBy {
    return .{ .library = .{ .module = module, .reached_through = reached_through } };
}

// An allocation is a number the runtime answers and takes back; `mem.Buffer`,
// a linear value, is what keeps it, so a second disposal or one at another
// size is unwritable outside `mem`.
const mem_allocation = heldBy("mem", "`acquire` on an allocator");
const mem_release = heldBy("mem", "`release` on a `mem.Buffer`");
// A descriptor is a number a linear `fs.File`, `net.Connection` or
// `net.Listener` keeps, and each of these also takes the address of bytes a
// `mem.Buffer` or `mem.Slice` holds.
const mem_transfer = heldBy("mem", "the reads and writes of `io`, `fs.File` and `net.Connection`");
const mem_close = heldBy("mem", "`close` on an `fs.File`");
const mem_files = heldBy("mem", "the standard library's `fs` operations");
const mem_arguments = heldBy("mem", "`env.args`");
const mem_environment = heldBy("mem", "`env.variable` and `env.variables`");
const mem_parse = heldBy("mem", "parsing a `Float64` or a `Float32` from text");
const mem_tls = heldBy("mem", "`tls.ClientConfig`, `tls.ServerConfig` and `tls.Stream`");
const mem_resolve = heldBy("mem", "`net.resolve`");
const fs_mode = heldBy("fs", "the standard library's `fs` operations");
const net_listener = heldBy("net", "`net.listen` and the `net.Listener` it answers");
const net_connection = heldBy("net", "`net.connect` and the `net.Connection` it answers");
const net_close = heldBy("net", "`close` on a `net.Connection` or a `net.Listener`");
// A spawn hands out a child's process ID and its pipes' descriptors, and
// takes the address of the bytes of its arguments, environment and pointer
// table; a child's ID is reaped and signalled only through the
// `process.Child` that owns it.
const mem_spawn = heldBy("mem", "`spawn` on a `process.Command`");
const mem_pipe = heldBy("mem", "the reads and writes of a `process.PipeReader` and a `process.PipeWriter`");
const process_child = heldBy("process", "`wait` and `kill` on a `process.Child`");
// A loop's identity is a number an `io.Io` keeps, and a simulation's one a
// linear `io.Simulation` keeps; switching the thread's loop is what
// `Simulation.run` does around its body.
const io_loop = heldBy("io", "`Simulation.run`");
const io_execution = heldBy("core", "`io.current`, `io.Io` and `io.Loop.open`");
// A wait set's number names registrations whose values the set's own vector
// keeps, so a call naming a set or a slot it does not hold would deliver or
// take a value that is not there.
const task_wait_set = heldBy("task", "`task.WaitSet`");
// A share is counted by the router, and the last one released restores the
// signal's saved action.
const io_signal = heldBy("core", "`signal` on a `task.WaitSet` and the `io.SignalShare` it delivers");
const io_simulation = heldBy("io", "`io.Simulation` and the `io.World` its run lends");

/// Every `linea_` function an `extern` may name, with its signature. The
/// namespace is the runtime's: a declaration of one of these is held to the
/// signature here in whatever root declares it, the standard library's
/// included, and a `linea_` symbol this table does not hold is refused
/// ([T-ExternRuntime]). A test in `build/` reads the runtime's C and holds this
/// table to it, so the two cannot drift.
///
/// A row's `declared_by` says which roots may declare it: any module granted
/// `extern`, or one module of the standard library, whose types keep what the
/// runtime hands out and takes in.
///
/// The symbols `holds` names -- the entry point, traps, argument setup and the
/// float-math operations -- are owned by the compiler and refused by name
/// ([T-Extern]), so they are not repeated here.
pub const runtime_functions = [_]Signature{
    .{ .symbol = "linea_profile_enabled", .parameters = &.{}, .result = .u64, .declared_by = heldBy("profile", "`profile.enabled`"), .profile_only = true, .migration_contract = .neutral },
    .{ .symbol = "linea_profile_capture_origin", .parameters = &.{}, .result = .u64, .declared_by = heldBy("profile", "`profile.capture`"), .profile_only = true, .migration_contract = .neutral },
    .{ .symbol = "linea_profile_link_origin", .parameters = &.{p(.u64)}, .result = .u64, .declared_by = heldBy("profile", "`profile.link`"), .profile_only = true, .migration_contract = .neutral },
    .{ .symbol = "linea_cpu_squared_sum_f32", .parameters = &.{ typed_bytes, p(.u64), written, written }, .result = .i32, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "ordered compensated CPU squared sum" } }, .migration_contract = .neutral },
    .{ .symbol = "linea_cpu_matrix_admissions", .parameters = &.{}, .result = .u64, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "CPU matrix provider evidence" } } },
    .{ .symbol = "linea_cpu_direct_row_admissions", .parameters = &.{}, .result = .u64, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "CPU direct row provider evidence" } } },
    .{ .symbol = "linea_cpu_gelu_f32", .parameters = &.{ typed_bytes, typed_bytes, p(.u64) }, .result = .i32, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "CPU GELU" } }, .migration_contract = .neutral },
    .{ .symbol = "linea_cpu_softmax_rows_f32", .parameters = &.{ typed_bytes, typed_bytes, typed_bytes, p(.u64), p(.u64), p(.u32) }, .result = .u64, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "CPU masked softmax" } }, .migration_contract = .neutral },
    .{ .symbol = "linea_cpu_matrix_available", .parameters = &.{ p(.u64), p(.u64), p(.u64), p(.u64), p(.u64) }, .result = .i32, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "CPU matrix multiplication" } }, .migration_contract = .neutral },
    .{ .symbol = "linea_cpu_matmul_f32", .parameters = &.{ typed_bytes, p(.u64), typed_bytes, p(.u64), typed_bytes, p(.u64), p(.u64), p(.u64), p(.u64), p(.u64), p(.u64) }, .result = .i32, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "CPU matrix multiplication" } }, .migration_contract = .neutral },
    .{ .symbol = "linea_gpu_ready", .parameters = &.{gpu_object}, .result = .i64, .answers = .gpu, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "published device tensor dependencies" } } },
    .{ .symbol = "linea_gpu_wait", .declared_by = .{ .library = .{ .module = "mem", .reached_through = "the GPU tensor operations" } }, .parameters = &.{gpu_object}, .result = .i64 },
    .{ .symbol = "linea_gpu_submission_retain_output", .parameters = &.{ gpu_object, gpu_object }, .result = .i64, .answers = .gpu, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "the dependent GPU tensor operations" } } },
    .{ .symbol = "linea_gpu_submission_drop", .declared_by = .{ .library = .{ .module = "mem", .reached_through = "the GPU tensor operations" } }, .parameters = &.{gpu_object}, .result = .unit },
    .{ .symbol = "linea_lease_slots_new", .parameters = &.{p(.u64)}, .result = .u64, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "GPU replay lease slots" } }, .migration_contract = .neutral },
    .{ .symbol = "linea_lease_slots_drop", .parameters = &.{p(.u64)}, .result = .unit, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "GPU replay lease slots" } }, .migration_contract = .neutral },
    .{ .symbol = "linea_lease_slots_available", .parameters = &.{p(.u64)}, .result = .u64, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "GPU replay lease slots" } }, .migration_contract = .neutral },
    .{ .symbol = "linea_lease_slots_claim", .parameters = &.{ p(.u64), written }, .result = .u64, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "GPU replay lease slots" } }, .migration_contract = .neutral },
    .{ .symbol = "linea_lease_slots_retire", .parameters = &.{ p(.u64), p(.u64), p(.u64) }, .result = .unit, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "GPU replay lease slots" } }, .migration_contract = .neutral },
    .{ .symbol = "linea_gpu_open", .opens_gpu = true, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "the GPU tensor operations" } }, .parameters = &.{}, .result = .i64 },
    .{ .symbol = "linea_gpu_open_backend", .opens_gpu = true, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "the GPU tensor operations" } }, .parameters = &.{p(.u64)}, .result = .i64 },
    .{ .symbol = "linea_gpu_storage_observation", .parameters = &.{ gpu_object, typed_bytes, p(.u64) }, .result = .i64, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "GPU memory observation" } } },
    .{ .symbol = "linea_gpu_buffers_share_device", .parameters = &.{ gpu_object, gpu_object }, .result = .u64, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "resident buffer device admission" } } },
    .{ .symbol = "linea_gpu_buffer_matches_device", .parameters = &.{ gpu_object, gpu_object }, .result = .u64, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "resident cache device admission" } } },
    .{ .symbol = "linea_gpu_execution_identity", .parameters = &.{ gpu_object, p(.u64) }, .result = .u64, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "GPU execution identity" } } },
    .{ .symbol = "linea_gpu_close", .declared_by = .{ .library = .{ .module = "mem", .reached_through = "the GPU tensor operations" } }, .parameters = &.{gpu_object}, .result = .unit },
    .{ .symbol = "linea_gpu_arena_new", .parameters = &.{ gpu_object, p(.u64) }, .result = .i64, .answers = .gpu, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "GPU arenas" } } },
    .{ .symbol = "linea_gpu_arena_buffer_new", .parameters = &.{ gpu_object, p(.u64) }, .result = .i64, .answers = .gpu, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "GPU arena tensors" } } },
    .{ .symbol = "linea_gpu_arena_reset", .parameters = &.{gpu_object}, .result = .i64, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "GPU arena reset" } } },
    .{ .symbol = "linea_gpu_arena_drop", .parameters = &.{gpu_object}, .result = .unit, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "GPU arena release" } } },
    .{ .symbol = "linea_gpu_buffer_new", .declared_by = .{ .library = .{ .module = "mem", .reached_through = "the GPU tensor operations" } }, .parameters = &.{ gpu_object, p(.u64) }, .result = .i64 },
    .{ .symbol = "linea_gpu_buffer_drop", .declared_by = .{ .library = .{ .module = "mem", .reached_through = "the GPU tensor operations" } }, .parameters = &.{gpu_object}, .result = .unit },
    .{ .symbol = "linea_gpu_buffer_sized_like", .parameters = &.{ gpu_object, p(.u64) }, .result = .i64, .answers = .gpu, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "tensor reduction and matrix multiplication" } } },
    .{ .symbol = "linea_gpu_result_buffer_sized_like", .parameters = &.{ gpu_object, p(.u64) }, .result = .i64, .answers = .gpu, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "tensor job output allocation" } } },
    .{ .symbol = "linea_gpu_reduce", .parameters = &.{ gpu_object, gpu_object, gpu_object, p(.u64), p(.u64) }, .result = .i64, .answers = .gpu, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "tensor reduction" } } },
    .{ .symbol = "linea_gpu_matmul", .parameters = &.{ gpu_object, gpu_object, gpu_object, gpu_object, p(.u64), p(.u64), p(.u64) }, .result = .i64, .answers = .gpu, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "tensor matrix multiplication" } } },
    .{ .symbol = "linea_gpu_batched_matmul", .parameters = &.{ gpu_object, gpu_object, gpu_object, gpu_object, p(.u64), p(.u64), p(.u64), p(.u64) }, .result = .i64, .answers = .gpu, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "batched tensor matrix multiplication" } } },
    .{ .symbol = "linea_gpu_matrix_padding", .parameters = &.{ gpu_object, gpu_object, p(.u64), p(.u64), p(.u64), p(.u64) }, .result = .i64, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "native matrix product geometry" } } },
    .{ .symbol = "linea_gpu_batched_matmul_policy", .parameters = &.{ gpu_object, gpu_object, gpu_object, gpu_object, gpu_object, gpu_object, p(.u64), p(.u64), p(.u64), p(.u64), p(.u64) }, .result = .i64, .answers = .gpu, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "tensor matrix arithmetic policy" } } },
    .{ .symbol = "linea_gpu_batched_matmul_join", .parameters = &.{ gpu_object, gpu_object, gpu_object, gpu_object, gpu_object, gpu_object, p(.u64), p(.u64), p(.u64), p(.u64) }, .result = .i64, .answers = .gpu, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "batched tensor matrix multiplication" } } },
    .{ .symbol = "linea_gpu_batched_matmul_retained_pair", .parameters = &.{ gpu_object, gpu_object, gpu_object, gpu_object, gpu_object, gpu_object, p(.u64), p(.u64), p(.u64), p(.u64) }, .result = .i64, .answers = .gpu, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "batched tensor matrix multiplication" } } },
    .{ .symbol = "linea_gpu_batched_matmul_rhs_transposed_join", .parameters = &.{ gpu_object, gpu_object, gpu_object, gpu_object, gpu_object, gpu_object, p(.u64), p(.u64), p(.u64), p(.u64), p(.u64) }, .result = .i64, .answers = .gpu, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "batched tensor matrix multiplication" } } },
    .{ .symbol = "linea_gpu_buffer_like", .parameters = &.{gpu_object}, .result = .i64, .answers = .gpu, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "tensor map" } } },
    .{ .symbol = "linea_gpu_upload", .parameters = &.{ gpu_object, bytes_at, p(.u64) }, .result = .i64, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "tensor upload" } } },
    .{ .symbol = "linea_gpu_download_into", .parameters = &.{ gpu_object, bytes_at, p(.u64) }, .result = .i64, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "tensor download into a byte vector" } } },
    .{ .symbol = "linea_gpu_download_owned", .parameters = &.{ gpu_object, p(.u64) }, .result = .i64, .answers = .allocation, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "tensor download" } } },
    .{ .symbol = "linea_gpu_upload_bool", .parameters = &.{ gpu_object, bytes_at, p(.u64) }, .result = .i64, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "Boolean tensor upload" } } },
    .{ .symbol = "linea_gpu_download_bool_into", .parameters = &.{ gpu_object, bytes_at, p(.u64) }, .result = .i64, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "Boolean tensor download into a vector" } } },
    .{ .symbol = "linea_gpu_download_bool_owned", .parameters = &.{ gpu_object, p(.u64) }, .result = .i64, .answers = .allocation, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "Boolean tensor download" } } },
    .{ .symbol = "linea_gpu_map", .parameters = &.{ gpu_object, gpu_object, gpu_object, p(.u64) }, .result = .i64, .answers = .gpu, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "tensor map" } } },
    .{ .symbol = "linea_gpu_map_after", .parameters = &.{ gpu_object, gpu_object, gpu_object, gpu_object, p(.u64), p(.u64), p(.u64) }, .result = .i64, .answers = .gpu, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "the dependent GPU tensor operations" } } },
    .{ .symbol = "linea_gpu_row_softmax_available", .parameters = &.{ gpu_object, p(.u64) }, .result = .i32, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "accelerated row normalization" } } },
    .{ .symbol = "linea_gpu_row_softmax_retained", .parameters = &.{ gpu_object, gpu_object, gpu_object, gpu_object, gpu_object, gpu_object, p(.u64), p(.u64) }, .result = .i64, .answers = .gpu, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "accelerated row normalization" } } },
    .{ .symbol = "linea_gpu_row_softmax_adjoint_retained", .parameters = &.{ gpu_object, gpu_object, gpu_object, gpu_object, gpu_object, gpu_object, p(.u64) }, .result = .i64, .answers = .gpu, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "accelerated softmax adjoint" } } },
    .{ .symbol = "linea_gpu_finite_pair_available", .parameters = &.{ gpu_object, gpu_object, p(.u64), p(.u64) }, .result = .i32, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "resident finite checks" } } },
    .{ .symbol = "linea_gpu_finite_accumulate_available", .parameters = &.{ gpu_object, gpu_object, p(.u64), p(.u64) }, .result = .i32, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "resident finite checks" } } },
    .{ .symbol = "linea_gpu_finite_pair_retained", .parameters = &.{ gpu_object, gpu_object, gpu_object, gpu_object, gpu_object, p(.u64), p(.u64) }, .result = .i64, .answers = .gpu, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "resident finite checks" } } },
    .{ .symbol = "linea_gpu_finite_accumulate_retained", .parameters = &.{ gpu_object, gpu_object, gpu_object, gpu_object, gpu_object, p(.u64), p(.u64) }, .result = .i64, .answers = .gpu, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "resident finite checks" } } },
    .{ .symbol = "linea_gpu_uniform_map_group", .parameters = &.{ bytes_at, p(.u64) }, .result = .i64, .answers = .gpu, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "resident uniform map groups" } } },
    .{ .symbol = "linea_gpu_uniform_zip_program", .parameters = &.{ bytes_at, p(.u64), bytes_at, p(.u64), bytes_at, p(.u64) }, .result = .i64, .answers = .gpu, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "resident uniform zip programs" } } },
    .{ .symbol = "linea_gpu_finite_accumulate_group", .parameters = &.{ gpu_object, bytes_at, p(.u64) }, .result = .i64, .answers = .gpu, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "resident finite checks" } } },
    .{ .symbol = "linea_gpu_gradient_peak_available", .parameters = &.{ gpu_object, p(.u64), p(.u64) }, .result = .i32, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "resident gradient clipping" } } },
    .{ .symbol = "linea_gpu_gradient_peak_retained", .parameters = &.{ gpu_object, gpu_object, gpu_object, p(.u64), p(.u64), p(.u64) }, .result = .i64, .answers = .gpu, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "resident gradient clipping" } } },
    .{ .symbol = "linea_gpu_row_layer_norm_available", .parameters = &.{ gpu_object, gpu_object, p(.u64), p(.u64), p(.u64) }, .result = .i32, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "accelerated layer normalization" } } },
    .{ .symbol = "linea_gpu_row_layer_norm_retained", .parameters = &.{ gpu_object, gpu_object, gpu_object, gpu_object, gpu_object, gpu_object, p(.u64), p(.u64), p(.u64), p(.u64) }, .result = .i64, .answers = .gpu, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "accelerated layer normalization" } } },
    .{ .symbol = "linea_gpu_map_split_retained", .parameters = &.{ gpu_object, gpu_object, gpu_object, gpu_object, gpu_object, p(.u64) }, .result = .i64, .answers = .gpu, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "the dependent GPU tensor operations" } } },
    .{ .symbol = "linea_gpu_map_retained", .parameters = &.{ gpu_object, gpu_object, gpu_object, gpu_object, p(.u64), p(.u64), p(.u64) }, .result = .i64, .answers = .gpu, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "the dependent GPU tensor operations" } } },
    .{ .symbol = "linea_gpu_pipeline_batch", .parameters = &.{ gpu_object, gpu_object, gpu_output, .{ .scalar = .u64, .passing = .inout }, bytes_at, .{ .scalar = .u64, .passing = .inout }, p(.u64) }, .result = .i64, .answers = .gpu, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "deferred GPU tensor operations" } } },
    .{ .symbol = "linea_gpu_zip_after", .parameters = &.{ gpu_object, gpu_object, gpu_object, gpu_object, gpu_object, p(.u64) }, .result = .i64, .answers = .gpu, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "the dependent GPU tensor operations" } } },
    .{ .symbol = "linea_gpu_zip_join", .parameters = &.{ gpu_object, gpu_object, gpu_object, gpu_object, gpu_object, gpu_object, p(.u64) }, .result = .i64, .answers = .gpu, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "the dependent GPU tensor operations" } } },
    .{ .symbol = "linea_gpu_zip_retained_pair", .parameters = &.{ gpu_object, gpu_object, gpu_object, gpu_object, gpu_object, gpu_object, p(.u64) }, .result = .i64, .answers = .gpu, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "the dependent GPU tensor operations" } } },
    .{ .symbol = "linea_gpu_zip_rows_join", .parameters = &.{ gpu_object, gpu_object, gpu_object, gpu_object, gpu_object, gpu_object, p(.u64), p(.u64) }, .result = .i64, .answers = .gpu, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "the dependent GPU tensor operations" } } },
    .{ .symbol = "linea_gpu_zip_columns_join", .parameters = &.{ gpu_object, gpu_object, gpu_object, gpu_object, gpu_object, gpu_object, p(.u64), p(.u64), p(.u64) }, .result = .i64, .answers = .gpu, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "the dependent GPU tensor operations" } } },
    .{ .symbol = "linea_gpu_zip_rows_retained_pair", .parameters = &.{ gpu_object, gpu_object, gpu_object, gpu_object, gpu_object, gpu_object, p(.u64), p(.u64) }, .result = .i64, .answers = .gpu, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "the dependent GPU tensor operations" } } },
    .{ .symbol = "linea_gpu_zip_uniform_shared", .parameters = &.{ gpu_object, gpu_object, gpu_object, gpu_object, gpu_object, gpu_object, gpu_object, gpu_object, gpu_object, gpu_object, p(.u64), p(.u64), p(.u64) }, .result = .i64, .answers = .gpu, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "the dependent GPU tensor operations" } } },
    .{ .symbol = "linea_gpu_zip_uniform_chain", .parameters = &.{ gpu_object, gpu_object, gpu_object, gpu_object, gpu_object, gpu_object, gpu_object, gpu_object, gpu_object, gpu_object, p(.u64), p(.u64), p(.u64), p(.u64) }, .result = .i64, .answers = .gpu, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "the dependent GPU tensor operations" } } },
    .{ .symbol = "linea_gpu_zip_uniform_join", .parameters = &.{ gpu_object, gpu_object, gpu_object, gpu_object, gpu_object, gpu_object, p(.u64), p(.u64) }, .result = .i64, .answers = .gpu, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "the dependent GPU tensor operations" } } },
    .{ .symbol = "linea_gpu_zip_uniforms_join", .parameters = &.{ gpu_object, gpu_object, gpu_object, gpu_object, gpu_object, gpu_object, p(.u64), p(.u64), p(.u64), p(.u64), p(.u64) }, .result = .i64, .answers = .gpu, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "the dependent GPU tensor operations" } } },
    .{ .symbol = "linea_gpu_reduce_after", .parameters = &.{ gpu_object, gpu_object, gpu_object, gpu_object, p(.u64), p(.u64) }, .result = .i64, .answers = .gpu, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "the dependent GPU tensor operations" } } },
    .{ .symbol = "linea_gpu_matmul_after", .parameters = &.{ gpu_object, gpu_object, gpu_object, gpu_object, gpu_object, p(.u64), p(.u64), p(.u64) }, .result = .i64, .answers = .gpu, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "the dependent GPU tensor operations" } } },
    .{ .symbol = "linea_gpu_matmul_join", .parameters = &.{ gpu_object, gpu_object, gpu_object, gpu_object, gpu_object, gpu_object, p(.u64), p(.u64), p(.u64) }, .result = .i64, .answers = .gpu, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "the dependent GPU tensor operations" } } },
    .{ .symbol = "linea_gpu_matmul_retained_pair", .parameters = &.{ gpu_object, gpu_object, gpu_object, gpu_object, gpu_object, gpu_object, p(.u64), p(.u64), p(.u64) }, .result = .i64, .answers = .gpu, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "the dependent GPU tensor operations" } } },
    .{ .symbol = "linea_gpu_map_uniform", .parameters = &.{ gpu_object, gpu_object, gpu_object, p(.u64), p(.u64) }, .result = .i64, .answers = .gpu, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "tensor map with uniform parameters" } } },
    .{ .symbol = "linea_gpu_zip", .parameters = &.{ gpu_object, gpu_object, gpu_object, gpu_object, p(.u64) }, .result = .i64, .answers = .gpu, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "tensor binary elementwise operations" } } },
    .{ .symbol = "linea_gpu_outer_words", .parameters = &.{ gpu_object, gpu_object, gpu_object, gpu_object, p(.u64), p(.u64) }, .result = .i64, .answers = .gpu, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "tensor outer map" } } },
    .{ .symbol = "linea_gpu_gather_rows", .parameters = &.{ gpu_object, gpu_object, bytes_at, p(.u64), p(.u64), p(.u64), p(.u64) }, .result = .i64, .answers = .gpu, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "tensor row gathering" } } },
    .{ .symbol = "linea_gpu_gather_rows_after", .parameters = &.{ gpu_object, gpu_object, gpu_object, bytes_at, p(.u64), p(.u64), p(.u64), p(.u64) }, .result = .i64, .answers = .gpu, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "dependent tensor row gathering" } } },
    .{ .symbol = "linea_gpu_gather_rows_retained", .parameters = &.{ gpu_object, gpu_object, gpu_object, bytes_at, p(.u64), p(.u64), p(.u64), p(.u64) }, .result = .i64, .answers = .gpu, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "retained tensor row gathering" } } },
    .{ .symbol = "linea_gpu_indexed_columns", .parameters = &.{ gpu_object, gpu_object, gpu_object, gpu_object, p(.u64), p(.u64) }, .result = .i64, .answers = .gpu, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "indexed tensor columns" } } },
    .{ .symbol = "linea_gpu_scatter_add_rows", .parameters = &.{ gpu_object, gpu_object, gpu_object, bytes_at, p(.u64), p(.u64), p(.u64) }, .result = .i64, .answers = .gpu, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "tensor row scatter addition" } } },
    .{ .symbol = "linea_gpu_scatter_add_rows_retained", .parameters = &.{ gpu_object, gpu_object, gpu_object, bytes_at, p(.u64), p(.u64), p(.u64) }, .result = .i64, .answers = .gpu, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "retained tensor row scatter addition" } } },
    .{ .symbol = "linea_gpu_copy_strided", .parameters = &.{ gpu_object, gpu_object, bytes_at, bytes_at, p(.u64), p(.u64), p(.u64) }, .result = .i64, .answers = .gpu, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "strided tensor copies" } } },
    .{ .symbol = "linea_gpu_broadcast_after", .parameters = &.{ gpu_object, gpu_object, gpu_object, bytes_at, bytes_at, p(.u64), p(.u64) }, .result = .i64, .answers = .gpu, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "dependent tensor broadcasting" } } },
    .{ .symbol = "linea_gpu_store_words", .parameters = &.{ gpu_object, gpu_object, gpu_object, p(.u64) }, .result = .i64, .answers = .gpu, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "checked resident contiguous store" } } },
    .{ .symbol = "linea_gpu_store_scalar_after", .parameters = &.{ gpu_object, gpu_object, gpu_object, p(.u64) }, .result = .i64, .answers = .gpu, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "private resident scalar collection" } } },
    .{ .symbol = "linea_gpu_broadcast_retained", .parameters = &.{ gpu_object, gpu_object, gpu_object, bytes_at, bytes_at, p(.u64), p(.u64) }, .result = .i64, .answers = .gpu, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "retained tensor permutation" } } },
    .{ .symbol = "linea_gpu_reduce_axes", .parameters = &.{ gpu_object, gpu_object, gpu_object, bytes_at, bytes_at, p(.u64), p(.u64) }, .result = .i64, .answers = .gpu, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "tensor axis reduction" } } },
    .{ .symbol = "linea_gpu_reduce_axes_after", .parameters = &.{ gpu_object, gpu_object, gpu_object, gpu_object, bytes_at, bytes_at, p(.u64), p(.u64) }, .result = .i64, .answers = .gpu, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "dependent tensor axis reduction" } } },
    .{ .symbol = "linea_gpu_reduce_axes_retained", .parameters = &.{ gpu_object, gpu_object, gpu_object, gpu_object, bytes_at, bytes_at, p(.u64), p(.u64) }, .result = .i64, .answers = .gpu, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "retained tensor axis reduction" } } },
    .{ .symbol = "linea_gpu_sum_softmax_weights", .parameters = &.{ gpu_object, gpu_object, gpu_object, bytes_at, bytes_at, p(.u64) }, .result = .i64, .answers = .gpu, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "tensor softmax" } } },
    .{ .symbol = "linea_gpu_sum_softmax_weights_after", .parameters = &.{ gpu_object, gpu_object, gpu_object, gpu_object, bytes_at, bytes_at, p(.u64) }, .result = .i64, .answers = .gpu, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "dependent tensor softmax" } } },
    .{ .symbol = "linea_gpu_sum_masked_softmax_weights_after", .parameters = &.{ gpu_object, gpu_object, gpu_object, gpu_object, bytes_at, bytes_at, p(.u64) }, .result = .i64, .answers = .gpu, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "dependent masked tensor softmax" } } },
    .{ .symbol = "linea_gpu_scan_axis", .parameters = &.{ gpu_object, gpu_object, gpu_object, p(.u64), p(.u64), p(.u64), p(.u64) }, .result = .i64, .answers = .gpu, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "tensor axis scan" } } },
    .{ .symbol = "linea_gpu_compact_pending", .parameters = &.{ gpu_object, gpu_object, gpu_object, gpu_object, gpu_object, gpu_object }, .result = .i64, .answers = .gpu, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "queued vector compaction" } } },
    .{ .symbol = "linea_gpu_compact_words", .parameters = &.{ gpu_object, gpu_object, gpu_object }, .result = .i64, .answers = .gpu, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "stable vector compaction" } } },
    .{ .symbol = "linea_gpu_scan_words", .parameters = &.{ gpu_object, gpu_object, gpu_object, p(.u64), p(.u64) }, .result = .i64, .answers = .gpu, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "associative vector scan" } } },
    .{ .symbol = "linea_gpu_classify_rows", .parameters = &.{ gpu_object, gpu_object, p(.u64), p(.u64) }, .result = .i64, .answers = .gpu, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "resident classification" } } },
    .{ .symbol = "linea_gpu_argmax", .parameters = &.{ gpu_object, gpu_object, p(.u64), p(.u64), p(.u64) }, .result = .i64, .answers = .gpu, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "tensor argmax" } } },
    .{ .symbol = "linea_gpu_axis_sort", .parameters = &.{ gpu_object, gpu_object, p(.u64), p(.u64), p(.u64) }, .result = .i64, .answers = .gpu, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "tensor axis sort" } } },
    .{ .symbol = "linea_gpu_top_k", .parameters = &.{ gpu_object, gpu_object, gpu_object, p(.u64), p(.u64), p(.u64) }, .result = .i64, .answers = .gpu, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "tensor top-k" } } },
    .{ .symbol = "linea_gpu_random_uniform", .parameters = &.{ gpu_object, p(.u64), p(.u64) }, .result = .i64, .answers = .gpu, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "keyed uniform tensors" } } },
    .{ .symbol = "linea_gpu_random_uniform_at", .parameters = &.{ gpu_object, p(.u64), p(.u64), p(.u64) }, .result = .i64, .answers = .gpu, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "keyed uniform tensors at a sample offset" } } },
    .{ .symbol = "linea_gpu_random_dropout_mask", .parameters = &.{ gpu_object, p(.u64), p(.u64), p(.u64), p(.u64), p(.u64) }, .result = .i64, .answers = .gpu, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "keyed inverted dropout masks" } } },
    .{ .symbol = "linea_gpu_window", .parameters = &.{ gpu_object, gpu_object, bytes_at, bytes_at, bytes_at, p(.u64), p(.u64) }, .result = .i64, .answers = .gpu, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "tensor window pooling" } } },
    .{ .symbol = "linea_gpu_copy_strided_retained", .parameters = &.{ gpu_object, gpu_object, gpu_object, bytes_at, bytes_at, p(.u64), p(.u64), p(.u64) }, .result = .i64, .answers = .gpu, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "retained strided copies" } } },
    .{ .symbol = "linea_gpu_concat_join", .parameters = &.{ gpu_object, gpu_object, gpu_object, gpu_object, gpu_object, p(.u64), p(.u64) }, .result = .i64, .answers = .gpu, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "queued tensor concatenation" } } },
    .{ .symbol = "linea_gpu_concat_retained_pair", .parameters = &.{ gpu_object, gpu_object, gpu_object, gpu_object, gpu_object, p(.u64), p(.u64) }, .result = .i64, .answers = .gpu, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "queued tensor concatenation" } } },
    .{ .symbol = "linea_gpu_pad_retained", .parameters = &.{ gpu_object, gpu_object, gpu_object, bytes_at, bytes_at, bytes_at, p(.u64), p(.u64), p(.u64) }, .result = .i64, .answers = .gpu, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "retained tensor padding" } } },
    .{ .symbol = "linea_gpu_concat", .parameters = &.{ gpu_object, gpu_object, gpu_object, p(.u64), p(.u64) }, .result = .i64, .answers = .gpu, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "tensor concatenation" } } },
    .{ .symbol = "linea_gpu_pad", .parameters = &.{ gpu_object, gpu_object, bytes_at, bytes_at, bytes_at, p(.u64), p(.u64), p(.u64) }, .result = .i64, .answers = .gpu, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "tensor padding" } } },
    .{ .symbol = "linea_gpu_outer_join", .parameters = &.{ gpu_object, gpu_object, gpu_object, gpu_object, gpu_object, gpu_object, p(.u64), p(.u64) }, .result = .i64, .answers = .gpu, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "the dependent GPU tensor operations" } } },
    .{ .symbol = "linea_gpu_scan_function", .parameters = &.{cb(&.{ .u32, .u32 }, .u32, null)}, .result = .u64, .answers = .gpu, .provider = .lowering, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "associative word scan" } } },
    .{ .symbol = "linea_gpu_reduce_function", .parameters = &.{cb(&.{ .f32, .f32 }, .f32, null)}, .result = .u64, .answers = .gpu, .provider = .lowering, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "tensor reduction" } } },
    .{ .symbol = "linea_gpu_zip_uniform_function", .parameters = &.{cb(&.{ .f32, .f32, .f32 }, .f32, null)}, .result = .u64, .answers = .gpu, .provider = .lowering, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "tensor zip with a uniform scalar" } } },
    .{ .symbol = "linea_gpu_zip_uniform_pair_function", .parameters = &.{cb(&.{ .f32, .f32, .f32, .f32 }, .f32, null)}, .result = .u64, .answers = .gpu, .provider = .lowering, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "tensor zip with a uniform scalar" } } },
    .{ .symbol = "linea_gpu_zip_uniform_triple_function", .parameters = &.{cb(&.{ .f32, .f32, .f32, .f32, .f32 }, .f32, null)}, .result = .u64, .answers = .gpu, .provider = .lowering, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "tensor zip with a uniform scalar" } } },
    .{ .symbol = "linea_gpu_matmul_function", .parameters = &.{}, .result = .u64, .answers = .gpu, .provider = .lowering, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "tensor matrix multiplication" } } },
    .{ .symbol = "linea_gpu_function", .parameters = &.{cb(&.{.f32}, .f32, null)}, .result = .u64, .answers = .gpu, .provider = .lowering, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "tensor map" } } },
    .{ .symbol = "linea_gpu_function_f64", .parameters = &.{cb(&.{.f64}, .f64, null)}, .result = .u64, .answers = .gpu, .provider = .lowering, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "tensor map" } } },
    .{ .symbol = "linea_gpu_reduce_function_f64", .parameters = &.{cb(&.{ .f64, .f64 }, .f64, null)}, .result = .u64, .answers = .gpu, .provider = .lowering, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "tensor reduction" } } },
    .{ .symbol = "linea_gpu_matmul_function_f64", .parameters = &.{}, .result = .u64, .answers = .gpu, .provider = .lowering, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "tensor matrix multiplication" } } },

    .{ .symbol = "linea_alloc", .parameters = &.{ p(.u64), p(.u64) }, .result = .u64, .answers = .allocation, .declared_by = mem_allocation, .migration_contract = .neutral },
    .{ .symbol = "linea_free", .parameters = &.{ allocation, p(.u64), p(.u64) }, .result = .unit, .declared_by = mem_release, .migration_contract = .neutral },
    .{ .symbol = storage_relocate_rows, .parameters = &.{ typed_bytes, p(.u64), typed_bytes, p(.u64), p(.u64), p(.u64) }, .result = .u8, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "vector reserve" } }, .migration_contract = .neutral },
    // A process-local identity claim changes one atomic counter and retains no thread identity.
    .{ .symbol = "linea_claim_identity", .parameters = &.{}, .result = .u64, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "process-local identity claims" } }, .migration_contract = .neutral },
    // Startup records these process-lifetime views before any task starts.
    // Querying them neither changes native state nor retains a thread identity.
    .{ .symbol = "linea_arg_count", .parameters = &.{}, .result = .u64, .declared_by = .granted, .migration_contract = .neutral },
    .{ .symbol = "linea_arg_span", .parameters = &.{ p(.u64), written }, .result = .u64, .answers = .bytes, .declared_by = mem_arguments, .migration_contract = .neutral },
    .{ .symbol = "linea_env_count", .parameters = &.{}, .result = .u64, .declared_by = .granted, .migration_contract = .neutral },
    .{ .symbol = "linea_env_span", .parameters = &.{ p(.u64), written }, .result = .u64, .answers = .bytes, .declared_by = mem_environment, .migration_contract = .neutral },
    .{ .symbol = "linea_io_category", .parameters = &.{p(.i32)}, .result = .u8, .declared_by = .granted, .migration_contract = .neutral },
    // errno reads the current OS thread's native error slot.
    .{ .symbol = "linea_errno", .parameters = &.{}, .result = .i32, .declared_by = .granted, .migration_contract = .bound_by_context },
    // Descriptor I/O captures native errors before return. Writes restore
    // their temporary SIGPIPE mask and consume only the signal they raised.
    // These entries may block, but retain no caller-thread dependency.
    .{ .symbol = "linea_read_some", .parameters = &.{ descriptor, bytes_at, p(.u64) }, .result = .i64, .declared_by = mem_transfer, .migration_contract = .neutral },
    .{ .symbol = "linea_write_some", .parameters = &.{ descriptor, bytes_at, p(.u64) }, .result = .i64, .declared_by = mem_transfer, .migration_contract = .neutral },
    .{ .symbol = "linea_net_read", .parameters = &.{ descriptor, bytes_at, p(.u64), p(.u64) }, .result = .i64, .declared_by = mem_transfer, .migration_contract = .runtime_guarded },
    .{ .symbol = "linea_net_write", .parameters = &.{ descriptor, bytes_at, p(.u64), p(.u64) }, .result = .i64, .declared_by = mem_transfer, .migration_contract = .runtime_guarded },
    // File offsets, anchors, permissions and directory entries belong to
    // descriptors or the filesystem. Each operation captures its native error
    // before returning and retains no carrier. These operations may block.
    .{ .symbol = "linea_read_at", .parameters = &.{ descriptor, bytes_at, p(.u64), p(.u64) }, .result = .i64, .declared_by = mem_transfer, .migration_contract = .neutral },
    .{ .symbol = "linea_write_at", .parameters = &.{ descriptor, bytes_at, p(.u64), p(.u64) }, .result = .i64, .declared_by = mem_transfer, .migration_contract = .neutral },
    .{ .symbol = "linea_close", .parameters = &.{descriptor}, .result = .i64, .declared_by = mem_close, .migration_contract = .neutral },
    .{ .symbol = "linea_random_bytes", .parameters = &.{ bytes_at, p(.u64) }, .result = .i64, .declared_by = mem_files, .migration_contract = .neutral },
    // getentropy fills stack-local words and returns a captured error. No
    // generator state or native thread identity survives the call.
    .{ .symbol = "linea_random_words", .parameters = &.{ written, written }, .result = .i64, .declared_by = .granted, .migration_contract = .neutral },
    .{ .symbol = "linea_executable_validate", .parameters = &.{descriptor}, .result = .i64, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "env.executable_identity" } }, .migration_contract = .neutral },
    .{ .symbol = "linea_executable_open", .parameters = &.{}, .result = .i64, .answers = .descriptor, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "env.executable_identity" } }, .migration_contract = .neutral },
    .{ .symbol = "linea_open_parent", .parameters = &.{ bytes_at, p(.u64) }, .result = .i64, .answers = .descriptor, .declared_by = mem_files, .migration_contract = .neutral },
    .{ .symbol = "linea_open_at", .parameters = &.{ descriptor, bytes_at, p(.u64), p(.u8), p(.u64) }, .result = .i64, .answers = .descriptor, .declared_by = mem_files, .migration_contract = .neutral },
    .{ .symbol = "linea_mode_at", .parameters = &.{ descriptor, bytes_at, p(.u64) }, .result = .i64, .declared_by = mem_files, .migration_contract = .neutral },
    .{ .symbol = "linea_set_mode", .parameters = &.{ descriptor, p(.u64) }, .result = .i64, .declared_by = fs_mode, .migration_contract = .neutral },
    .{ .symbol = "linea_publish_at", .parameters = &.{ descriptor, bytes_at, p(.u64), bytes_at, p(.u64), p(.u8) }, .result = .i64, .declared_by = mem_files, .migration_contract = .neutral },
    .{ .symbol = "linea_unlink_at", .parameters = &.{ descriptor, bytes_at, p(.u64) }, .result = .i64, .declared_by = mem_files, .migration_contract = .neutral },
    .{ .symbol = "linea_make_dir_at", .parameters = &.{ descriptor, bytes_at, p(.u64), p(.u64) }, .result = .i64, .declared_by = mem_files, .migration_contract = .neutral },
    .{ .symbol = "linea_remove_dir_at", .parameters = &.{ descriptor, bytes_at, p(.u64) }, .result = .i64, .declared_by = mem_files, .migration_contract = .neutral },
    .{ .symbol = "linea_symlink_at", .parameters = &.{ descriptor, bytes_at, p(.u64), bytes_at, p(.u64) }, .result = .i64, .declared_by = mem_files, .migration_contract = .neutral },
    // A directory stream is the address of the runtime's stream, which a
    // linear `mem.DirStream` keeps from the open that writes it to the close
    // that ends it. Reading one fills a buffer's bytes with the next record.
    .{ .symbol = "linea_dir_open", .parameters = &.{ bytes_at, p(.u64), p(.u8), written }, .result = .i64, .declared_by = mem_files, .migration_contract = .neutral },
    .{ .symbol = "linea_dir_open_at", .parameters = &.{ dir_stream, bytes_at, p(.u64), p(.u8), written }, .result = .i64, .declared_by = mem_files, .migration_contract = .neutral },
    .{ .symbol = "linea_dir_next", .parameters = &.{ dir_stream, bytes_at, p(.u64), p(.u8) }, .result = .i64, .declared_by = mem_files, .migration_contract = .neutral },
    .{ .symbol = "linea_dir_reopen", .parameters = &.{ dir_stream, bytes_at, p(.u64), bytes_at, p(.u64), p(.u8), written, written }, .result = .i64, .declared_by = mem_files, .migration_contract = .neutral },
    .{ .symbol = "linea_dir_open_up", .parameters = &.{ dir_stream, written }, .result = .i64, .declared_by = mem_files, .migration_contract = .neutral },
    .{ .symbol = "linea_dir_case_insensitive", .parameters = &.{dir_stream}, .result = .i64, .declared_by = mem_files, .migration_contract = .neutral },
    .{ .symbol = "linea_dir_identity", .parameters = &.{ dir_stream, written, written, written, written }, .result = .i64, .declared_by = mem_files, .migration_contract = .neutral },
    .{ .symbol = "linea_dir_close", .parameters = &.{dir_stream}, .result = .i64, .declared_by = mem_files, .migration_contract = .neutral },
    // A TLS configuration or session is the address of the runtime's rustls
    // object, which a linear `mem.TlsConfig` or `mem.TlsSession` keeps from
    // the call that writes it to the one that frees it. Sessions read and
    // write no descriptor: ciphertext crosses as a buffer's or a slice's
    // bytes, and each call computes over the session alone and returns.
    .{ .symbol = "linea_tls_client_config", .parameters = &.{ bytes_at, p(.u64), p(.u8), bytes_at, p(.u64), bytes_at, p(.u64), bytes_at, p(.u64), written }, .result = .i64, .declared_by = mem_tls, .migration_contract = .neutral },
    .{ .symbol = "linea_tls_server_config", .parameters = &.{ bytes_at, p(.u64), bytes_at, p(.u64), bytes_at, p(.u64), p(.u8), bytes_at, p(.u64), written }, .result = .i64, .declared_by = mem_tls, .migration_contract = .neutral },
    .{ .symbol = "linea_tls_client_config_free", .parameters = &.{tls_object}, .result = .unit, .declared_by = mem_tls, .migration_contract = .neutral },
    .{ .symbol = "linea_tls_server_config_free", .parameters = &.{tls_object}, .result = .unit, .declared_by = mem_tls, .migration_contract = .neutral },
    .{ .symbol = "linea_tls_client_open", .parameters = &.{ tls_object, bytes_at, p(.u64), written }, .result = .i64, .declared_by = mem_tls, .migration_contract = .neutral },
    .{ .symbol = "linea_tls_server_open", .parameters = &.{ tls_object, written }, .result = .i64, .declared_by = mem_tls, .migration_contract = .neutral },
    .{ .symbol = "linea_tls_receive", .parameters = &.{ tls_object, bytes_at, p(.u64) }, .result = .i64, .declared_by = mem_tls, .migration_contract = .neutral },
    .{ .symbol = "linea_tls_transmit", .parameters = &.{ tls_object, bytes_at, p(.u64) }, .result = .i64, .declared_by = mem_tls, .migration_contract = .neutral },
    .{ .symbol = "linea_tls_state", .parameters = &.{tls_object}, .result = .u8, .declared_by = mem_tls, .migration_contract = .neutral },
    .{ .symbol = "linea_tls_read", .parameters = &.{ tls_object, bytes_at, p(.u64) }, .result = .i64, .declared_by = mem_tls, .migration_contract = .neutral },
    .{ .symbol = "linea_tls_pending", .parameters = &.{tls_object}, .result = .u8, .declared_by = mem_tls, .migration_contract = .neutral },
    .{ .symbol = "linea_tls_write", .parameters = &.{ tls_object, bytes_at, p(.u64) }, .result = .i64, .declared_by = mem_tls, .migration_contract = .neutral },
    .{ .symbol = "linea_tls_close_notify", .parameters = &.{tls_object}, .result = .unit, .declared_by = mem_tls, .migration_contract = .neutral },
    .{ .symbol = "linea_tls_alpn", .parameters = &.{ tls_object, bytes_at, p(.u64) }, .result = .i64, .declared_by = mem_tls, .migration_contract = .neutral },
    .{ .symbol = "linea_tls_free", .parameters = &.{tls_object}, .result = .unit, .declared_by = mem_tls, .migration_contract = .neutral },
    // Classifying a result code reads no object.
    .{ .symbol = "linea_tls_reason", .parameters = &.{p(.i64)}, .result = .u8, .declared_by = .granted, .migration_contract = .neutral },
    // The descriptor limit is process-wide; errors are captured before return.
    .{ .symbol = "linea_raise_open_files", .parameters = &.{}, .result = .i64, .declared_by = .granted, .migration_contract = .neutral },
    // Socket setup and endpoint queries return descriptors or captured errors.
    // Descriptor state belongs to the socket, independently of the caller's
    // OS thread; only the async operations need invocation-level guards.
    .{ .symbol = "linea_net_listen", .parameters = &.{ p(.u64), p(.u64) }, .result = .i64, .answers = .descriptor, .declared_by = net_listener, .migration_contract = .neutral },
    .{ .symbol = "linea_net_accept", .parameters = &.{ descriptor, p(.u64) }, .result = .i64, .answers = .descriptor, .declared_by = net_listener, .migration_contract = .runtime_guarded },
    // A lookup reads the name's bytes and the system's resolver; it changes no
    // native state the calling thread keeps.
    .{ .symbol = "linea_net_resolve", .parameters = &.{ bytes_at, p(.u64) }, .result = .i64, .declared_by = mem_resolve, .migration_contract = .neutral },
    .{ .symbol = "linea_net_connect", .parameters = &.{ p(.u64), p(.u64) }, .result = .i64, .answers = .descriptor, .declared_by = net_connection, .migration_contract = .runtime_guarded },
    .{ .symbol = "linea_net_local_address", .parameters = &.{descriptor}, .result = .i64, .declared_by = net_listener, .migration_contract = .neutral },
    // Accept's synchronous endpoint lookup retains no OS-thread dependency.
    .{ .symbol = "linea_net_peer_address", .parameters = &.{descriptor}, .result = .i64, .declared_by = net_connection, .migration_contract = .neutral },
    .{ .symbol = "linea_net_shutdown_write", .parameters = &.{descriptor}, .result = .i64, .declared_by = net_connection, .migration_contract = .neutral },
    .{ .symbol = "linea_net_reset", .parameters = &.{descriptor}, .result = .i64, .declared_by = net_connection, .migration_contract = .neutral },
    .{ .symbol = "linea_net_close", .parameters = &.{descriptor}, .result = .i64, .declared_by = net_close, .migration_contract = .neutral },
    // A spawn is synchronous and leaves no state on the calling thread. A
    // wait and a pipe transfer park a fiber through the runtime's descriptor
    // wait, which retains no carrier, and block a thread in place.
    .{ .symbol = "linea_process_spawn", .parameters = &.{ bytes_at, p(.u64), p(.u64), bytes_at, p(.u64), p(.u64), bytes_at, p(.u64), bytes_at, p(.u64), p(.u8), spawned_pipe, spawned_pipe, spawned_pipe }, .result = .i64, .answers = .child, .declared_by = mem_spawn, .migration_contract = .neutral },
    .{ .symbol = "linea_process_wait", .parameters = &.{ child, written }, .result = .i64, .declared_by = process_child, .migration_contract = .runtime_guarded },
    .{ .symbol = "linea_process_kill", .parameters = &.{child}, .result = .i64, .declared_by = process_child, .migration_contract = .neutral },
    .{ .symbol = "linea_pipe_read", .parameters = &.{ descriptor, bytes_at, p(.u64) }, .result = .i64, .declared_by = mem_pipe, .migration_contract = .runtime_guarded },
    .{ .symbol = "linea_pipe_write", .parameters = &.{ descriptor, bytes_at, p(.u64) }, .result = .i64, .declared_by = mem_pipe, .migration_contract = .runtime_guarded },
    // The loop table and the simulations in it.
    .{ .symbol = "linea_io_current", .parameters = &.{}, .result = .u64, .declared_by = io_execution, .migration_contract = .neutral },
    // A simulation run replaces carrier TLS and invokes arbitrary Linea on
    // that OS thread. Bind the outer fiber before entering the context;
    // nested simulated callbacks need not have a current real fiber.
    .{ .symbol = "linea_io_switch", .parameters = &.{p(.u64)}, .result = .u64, .declared_by = io_loop, .migration_contract = .bound_by_context },
    .{ .symbol = "linea_io_is_simulated", .parameters = &.{p(.u64)}, .result = .u8, .declared_by = io_execution, .migration_contract = .neutral },
    .{ .symbol = "linea_io_traversal_lanes", .parameters = &.{p(.u64)}, .result = .u64, .declared_by = io_execution, .migration_contract = .neutral },
    // Creating, inspecting and closing an inactive simulation uses owned
    // records and the registry locks without installing caller-thread TLS.
    .{ .symbol = "linea_sim_open", .parameters = &.{ p(.u64), p(.u64), p(.u64), p(.u64), p(.u64), p(.u8), p(.u64) }, .result = .u64, .declared_by = io_simulation, .migration_contract = .neutral },
    .{ .symbol = "linea_sim_advance", .parameters = &.{ p(.u64), p(.u64) }, .result = .unit, .declared_by = io_simulation, .migration_contract = .bound_by_context },
    .{ .symbol = "linea_sim_fingerprint", .parameters = &.{p(.u64)}, .result = .u64, .declared_by = io_simulation, .migration_contract = .neutral },
    .{ .symbol = "linea_sim_close", .parameters = &.{p(.u64)}, .result = .unit, .declared_by = io_simulation, .migration_contract = .neutral },
    // Only wall and monotonic clocks are supported; values and native errors
    // are captured before return, with no surviving thread-specific state.
    .{ .symbol = "linea_clock_read", .parameters = &.{ p(.u8), .{ .scalar = .i64, .passing = .inout }, written }, .result = .i64, .declared_by = .granted, .migration_contract = .neutral },
    .{ .symbol = "linea_clock_sleep", .parameters = &.{p(.u64)}, .result = .i64, .declared_by = .granted, .migration_contract = .runtime_guarded },
    // A wait set, which a linear `task.WaitSet` keeps; a share of a signal's
    // disposition, which a linear `io.SignalShare` keeps.
    // These records belong to a logical loop/task, not an OS thread. Native
    // next invokes no Linea callback; its resumed source cleanup stays in the
    // logical frame after completed-park normalization. Registration retirement
    // disarms sources under their locks before releasing slots; rehome validates
    // logical loop boundaries without retaining a carrier. Descriptor waits
    // still enforce their attempt contract in fiber_perform.
    .{ .symbol = "linea_waitset_open", .parameters = &.{}, .result = .u64, .declared_by = task_wait_set, .migration_contract = .neutral },
    .{ .symbol = "linea_waitset_identity", .parameters = &.{p(.u64)}, .result = .u64, .declared_by = task_wait_set, .migration_contract = .neutral },
    .{ .symbol = "linea_waitset_reserve", .parameters = &.{p(.u64)}, .result = .u64, .declared_by = task_wait_set, .migration_contract = .neutral },
    .{ .symbol = "linea_waitset_unreserve", .parameters = &.{ p(.u64), p(.u64) }, .result = .unit, .declared_by = task_wait_set, .migration_contract = .neutral },
    .{ .symbol = "linea_waitset_received", .parameters = &.{ p(.u64), p(.u64), p(.u64) }, .result = .unit, .declared_by = task_wait_set, .migration_contract = .neutral },
    .{ .symbol = "linea_waitset_returned", .parameters = &.{ p(.u64), p(.u64), p(.u64) }, .result = .unit, .declared_by = task_wait_set, .migration_contract = .neutral },
    .{ .symbol = "linea_waitset_descriptor", .parameters = &.{ p(.u64), p(.u64), descriptor, p(.u8) }, .result = .i64, .declared_by = heldBy("core", "`readable` and `writable` on a `task.WaitSet`"), .migration_contract = .neutral },
    .{ .symbol = "linea_waitset_ready", .parameters = &.{ p(.u64), p(.u64) }, .result = .unit, .declared_by = task_wait_set, .migration_contract = .neutral },
    .{ .symbol = "linea_waitset_timer", .parameters = &.{ p(.u64), p(.u64), p(.u64) }, .result = .unit, .declared_by = task_wait_set, .migration_contract = .neutral },
    .{ .symbol = "linea_waitset_signal", .parameters = &.{ p(.u64), p(.u64), p(.u8), p(.u64) }, .result = .i64, .declared_by = task_wait_set, .migration_contract = .neutral },
    .{ .symbol = "linea_waitset_next", .parameters = &.{p(.u64)}, .result = .i64, .declared_by = task_wait_set, .migration_contract = .neutral },
    .{ .symbol = "linea_waitset_take", .parameters = &.{ p(.u64), p(.u64), p(.u64), p(.u8) }, .result = .u8, .declared_by = task_wait_set, .migration_contract = .neutral },
    .{ .symbol = "linea_waitset_withdraw", .parameters = &.{p(.u64)}, .result = .i64, .declared_by = task_wait_set, .migration_contract = .neutral },
    .{ .symbol = "linea_waitset_rehome", .parameters = &.{p(.u64)}, .result = .unit, .declared_by = task_wait_set, .migration_contract = .neutral },
    .{ .symbol = "linea_waitset_close", .parameters = &.{p(.u64)}, .result = .unit, .declared_by = task_wait_set, .migration_contract = .neutral },
    // Signal shares lease a process-wide disposition under the router lock.
    // Their registrations retain a logical loop, never the acquiring thread.
    .{ .symbol = "linea_signal_acquire", .parameters = &.{p(.u8)}, .result = .i64, .declared_by = io_signal, .migration_contract = .neutral },
    .{ .symbol = "linea_signal_release", .parameters = &.{ p(.u8), p(.u64) }, .result = .unit, .declared_by = io_signal, .migration_contract = .neutral },
    .{ .symbol = "linea_signal_deliver_simulated", .parameters = &.{ p(.u64), p(.u8) }, .result = .unit, .declared_by = io_simulation, .migration_contract = .bound_by_context },
    // A task's thread and the queue of its session.
    .{ .symbol = "linea_host_execution_identity", .parameters = &.{}, .result = .u64, .declared_by = .{ .library = .{ .module = "env", .reached_through = "`env.host_execution_identity`" } }, .migration_contract = .neutral },
    .{ .symbol = "linea_available_parallelism", .parameters = &.{}, .result = .u64, .declared_by = .{ .library = .{ .module = "env", .reached_through = "`env.available_parallelism`" } }, .migration_contract = .neutral },
    .{ .symbol = "linea_fiber_current_carrier", .declared_by = heldBy("task", "`task.current_carrier`"), .parameters = &.{}, .result = .u64, .migration_contract = .neutral },
    // New carriers install their own TLS. The preparing thread only waits
    // for startup and receives a process-lifetime logical loop identity.
    .{ .symbol = "linea_loop_open", .parameters = &.{p(.u64)}, .result = .i64, .declared_by = io_execution, .migration_contract = .neutral },
    // Preparation owns the new task's stack and logical Io. Its latch wait
    // retains only the task record; neither success nor failure retains the
    // preparing carrier. Cancellation joins that same unstarted record.
    .{ .symbol = "linea_task_prepare_on", .parameters = &.{ p(.u64), p(.u64) }, .result = .i64, .declared_by = .{ .library = .{ .module = "task", .reached_through = "`task.prepare` and `task.prepare_in`" } }, .migration_contract = .neutral },
    .{ .symbol = "linea_owner_open", .parameters = &.{}, .result = .u64, .declared_by = .{ .library = .{ .module = "task", .reached_through = "`task.own`" } }, .migration_contract = .neutral },
    // The caller only exchanges fixed-stack request/result storage under the
    // queue's park lock. The owner executes the job in its own task; no callback
    // runs here. Completed-park normalization retires carrier-local state before
    // the caller resumes and reacquires the queue lock on another carrier.
    .{ .symbol = "linea_owner_call", .parameters = &.{ p(.u64), typed_bytes, p(.u64), typed_bytes, p(.u64) }, .result = .unit, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "`call` on a `task.Client`" } }, .migration_contract = .neutral },
    // The owning task invokes jobs in Linea after next returns. These entries
    // exchange bytes under the queue's source lock and retain logical loop
    // identities, never carrier TLS. Job-side native guards still bind an
    // owner that actually acquires a thread-dependent foreign resource.
    .{ .symbol = "linea_owner_next", .parameters = &.{ p(.u64), typed_bytes, p(.u64) }, .result = .u8, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "`task.own`" } }, .migration_contract = .neutral },
    .{ .symbol = "linea_owner_answer", .parameters = &.{ p(.u64), typed_bytes, p(.u64) }, .result = .unit, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "`call` on a `task.Client`" } }, .migration_contract = .neutral },
    .{ .symbol = "linea_owner_done", .parameters = &.{p(.u64)}, .result = .unit, .declared_by = .{ .library = .{ .module = "task", .reached_through = "`task.own`" } }, .migration_contract = .neutral },
    .{ .symbol = "linea_owner_close", .parameters = &.{p(.u64)}, .result = .unit, .declared_by = .{ .library = .{ .module = "task", .reached_through = "`close` on a `task.Owner`" } }, .migration_contract = .neutral },
    .{ .symbol = "linea_owner_free", .parameters = &.{p(.u64)}, .result = .unit, .declared_by = .{ .library = .{ .module = "task", .reached_through = "`close` on a `task.Owner`" } }, .migration_contract = .neutral },
    task_start_signature,
    .{ .symbol = "linea_task_cancel", .parameters = &.{p(.u64)}, .result = .unit, .declared_by = .{ .library = .{ .module = "task", .reached_through = "`cancel` on a `task.Slot`" } }, .migration_contract = .neutral },
    .{ .symbol = "linea_chan_send", .parameters = &.{ p(.u64), typed_bytes, p(.u64) }, .result = .unit, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "`send` on a `session.Chan`" } }, .migration_contract = .neutral },
    .{ .symbol = "linea_chan_recv", .parameters = &.{ p(.u64), typed_bytes, p(.u64) }, .result = .unit, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "`recv` on a `session.Chan`" } }, .migration_contract = .neutral },
    .{ .symbol = "linea_task_join_result", .parameters = &.{ p(.u64), typed_bytes, p(.u64) }, .result = .unit, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "a scoped task reduction" } }, .migration_contract = .neutral },
    // Branch operations send or receive one stack-local byte through the
    // same session queue as payload transfers, with no carrier state.
    .{ .symbol = "linea_chan_choose", .parameters = &.{ p(.u64), p(.u8) }, .result = .unit, .declared_by = .{ .library = .{ .module = "session", .reached_through = "`choose_left` and `choose_right` on a `session.Chan`" } }, .migration_contract = .neutral },
    .{ .symbol = "linea_chan_offer", .parameters = &.{p(.u64)}, .result = .u8, .declared_by = .{ .library = .{ .module = "session", .reached_through = "`offer` on a `session.Chan`" } }, .migration_contract = .neutral },
    // Task.start installs the compiler-confined release_kept_bytes callback;
    // the child consumes its body. A resumed join retains only child-owned
    // task/storage pointers. Callback-side foreign effects retain their own
    // entry guards and can monotonically restrict the joining fiber.
    .{ .symbol = "linea_chan_close", .parameters = &.{p(.u64)}, .result = .unit, .declared_by = .{ .library = .{ .module = "session", .reached_through = "`close` on a `session.Chan`" } }, .migration_contract = .neutral },
    .{ .symbol = "linea_chan_recv_until", .parameters = &.{ p(.u64), typed_bytes, p(.u64), p(.u64) }, .result = .u8, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "`recv_until` on a `session.Chan`" } }, .migration_contract = .neutral },
    // Decimal conversion uses caller-owned buffers and stack-local integer
    // algorithms with immutable tables. No allocator, callback, locale or
    // thread-specific error state survives these synchronous calls.
    .{ .symbol = "linea_float64_parse", .parameters = &.{ bytes_at, p(.u64), written, written }, .result = .u64, .declared_by = mem_parse, .migration_contract = .neutral },
    .{ .symbol = "linea_float64_debug", .parameters = &.{ p(.u64), written, written, written, written }, .result = .u64, .declared_by = .granted, .migration_contract = .neutral },
    .{ .symbol = "linea_float64_shortest", .parameters = &.{ p(.u64), .{ .scalar = .i64, .passing = .inout } }, .result = .u64, .declared_by = .granted, .migration_contract = .neutral },
    .{ .symbol = "linea_float32_parse", .parameters = &.{ bytes_at, p(.u64), written, written }, .result = .u64, .declared_by = mem_parse, .migration_contract = .neutral },
    .{ .symbol = "linea_float32_debug", .parameters = &.{ p(.u64), written, written, written, written }, .result = .u64, .declared_by = .granted, .migration_contract = .neutral },
    .{ .symbol = "linea_float32_shortest", .parameters = &.{ p(.u64), .{ .scalar = .i64, .passing = .inout } }, .result = .u64, .declared_by = .granted, .migration_contract = .neutral },
    .{ .symbol = "linea_raw_load", .parameters = &.{ bytes_at, p(.u64), p(.u64) }, .result = .u64, .provider = .lowering, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "the standard library's checked storage operations" } } },
    .{ .symbol = "linea_raw_load8", .parameters = &.{ bytes_at, p(.u64), p(.u64) }, .result = .u8, .provider = .lowering, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "the standard library's checked storage operations" } } },
    .{ .symbol = "linea_raw_store", .parameters = &.{ bytes_at, p(.u64), p(.u64), p(.u64) }, .result = .unit, .provider = .lowering, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "the standard library's checked storage operations" } } },
    .{ .symbol = "linea_raw_store8", .parameters = &.{ bytes_at, p(.u64), p(.u64), p(.u8) }, .result = .unit, .provider = .lowering, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "the standard library's checked storage operations" } } },
    // A float's IEEE 754 bits as the unsigned integer of its width, and back.
    // Lowering replaces each with a bit-for-bit reinterpretation.
    .{ .symbol = "linea_float64_to_bits", .parameters = &.{p(.f64)}, .result = .u64, .provider = .lowering, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "`Float64.to_bits`" } } },
    .{ .symbol = "linea_float64_from_bits", .parameters = &.{p(.u64)}, .result = .f64, .provider = .lowering, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "`Float64.from_bits`" } } },
    .{ .symbol = "linea_float32_to_bits", .parameters = &.{p(.f32)}, .result = .u32, .provider = .lowering, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "`Float32.to_bits`" } } },
    .{ .symbol = "linea_float32_from_bits", .parameters = &.{p(.u32)}, .result = .f32, .provider = .lowering, .declared_by = .{ .library = .{ .module = "mem", .reached_through = "`Float32.from_bits`" } } },
};

/// The prefix that marks a symbol as the runtime's.
pub const namespace = "linea_";

/// The signature the runtime gives `name`, or null where it gives none.
pub fn signatureOf(name: []const u8) ?*const Signature {
    for (&runtime_functions) |*signature| {
        if (std.mem.eql(u8, signature.symbol, name)) return signature;
    }
    return null;
}

/// Emitted code also calls compiler-owned entries, which ordinary extern
/// declarations cannot name. Their contracts use the same registry without
/// granting declarations access to those privileged signatures.
pub fn migrationContractOf(name: []const u8) MigrationContract {
    if (signatureOf(name)) |signature| return signature.migration_contract;
    for (internal_functions) |signature| {
        if (std.mem.eql(u8, signature.symbol, name)) return signature.migration_contract;
    }
    for (math_functions) |signature| {
        if (std.mem.eql(u8, signature.symbol, name)) return signature.migration_contract;
    }
    return .unknown;
}

test "an archive holds the checking allocator where it names its marker" {
    try testing.expect(holdsStorageChecks("!<arch>\n..._linea_storage_checked..."));
    try testing.expect(!holdsStorageChecks("!<arch>\n..._linea_alloc..._linea_free..."));
}

test "a runtime symbol is refused and an ordinary name is not" {
    try testing.expect(holds("linea_trap"));
    try testing.expect(holds("linea_panic"));
    try testing.expect(holds("main"));
    try testing.expect(!holds("square"));
    // A name that merely begins the same way is a different symbol: a linker
    // compares the whole of one.
    try testing.expect(!holds("linea_trap_of_mine"));
    try testing.expect(!holds(""));
}

test "the runtime calls the C library's allocator and nothing a program names" {
    try testing.expect(imports("free"));
    try testing.expect(imports("calloc"));
    // Both platforms' imports, whichever the compiler runs on.
    try testing.expect(imports("kqueue"));
    try testing.expect(imports("epoll_create1"));
    try testing.expect(!imports("square"));
    try testing.expect(!imports(""));
    try testing.expect(listingImports("free\nread\n", "read"));
    try testing.expect(!listingImports("free\nread\n", "fre"));
}

test "parameters are compared by the callback shape they hold" {
    const three: Callback = .{ .parameters = &.{ .u64, .u64, .u64 }, .result = .unit };
    const also: Callback = .{ .parameters = &.{ .u64, .u64, .u64 }, .result = .unit };
    const two: Callback = .{ .parameters = &.{ .u64, .u64 }, .result = .unit };
    try testing.expect(sameParameter(.{ .scalar = .callback, .callback = &three }, .{ .scalar = .callback, .callback = &also }));
    try testing.expect(!sameParameter(.{ .scalar = .callback, .callback = &three }, .{ .scalar = .callback, .callback = &two }));
    try testing.expect(!sameParameter(.{ .scalar = .callback, .callback = &three }, .{ .scalar = .callback }));
    try testing.expect(sameParameter(.{ .scalar = .u64 }, .{ .scalar = .u64 }));
}

test "private Metal provider functions are reserved and have no Linea-callable signature" {
    for (private_provider_functions) |symbol| {
        try testing.expect(holds(symbol));
        try testing.expect(signatureOf(symbol) == null);
    }
    try testing.expect(!isPrivateProviderFunction("linea_metal_unregistered"));
}

test "every function the compiler owns is a name the runtime refuses" {
    for (owned_functions) |signature| try testing.expect(holds(signature.symbol));
}

test "migration contracts include audited compiler entries without exposing extern declarations" {
    try testing.expect(signatureOf(task_start_migratable_signature.symbol) == null);
    try testing.expectEqual(MigrationContract.neutral, migrationContractOf(task_start_migratable_signature.symbol));
    for (math_functions) |signature| {
        try testing.expect(signatureOf(signature.symbol) == null);
        try testing.expectEqual(MigrationContract.neutral, migrationContractOf(signature.symbol));
    }
    try testing.expectEqual(MigrationContract.unknown, migrationContractOf("unclassified_user_ffi"));
}

test "profiling-only runtime functions return an unsigned zero when elided" {
    var found = false;
    for (runtime_functions) |signature| {
        if (!signature.profile_only) continue;
        found = true;
        try testing.expectEqual(Scalar.u64, signature.result);
        try testing.expect(!signature.noreturn);
    }
    try testing.expect(found);
}

test "a runtime function is found by its whole symbol" {
    const close = signatureOf("linea_close").?;
    try testing.expectEqual(Scalar.i64, close.result);
    try testing.expectEqual(@as(usize, 1), close.parameters.len);
    try testing.expectEqual(Provider.lowering, signatureOf("linea_raw_load8").?.provider);
    try testing.expect(signatureOf("linea_close_all") == null);
    try testing.expect(signatureOf("linea_trap") == null);
    // Each symbol appears once, and none is one the compiler owns.
    for (runtime_functions, 0..) |signature, i| {
        try testing.expect(std.mem.startsWith(u8, signature.symbol, namespace));
        try testing.expect(!holds(signature.symbol));
        for (runtime_functions[i + 1 ..]) |other| try testing.expect(!std.mem.eql(u8, signature.symbol, other.symbol));
        // The compiler's own symbols are refused by name, so no row of this
        // table is one of them.
        try testing.expect(signature.declared_by != .compiler);
        // Only the standard library's declaration of a symbol lowering
        // replaces is replaced. A symbol taking the address of typed bytes or
        // a callback, or starting a thread, is trusted with numbers only its
        // module's types keep.
        // A symbol taking or answering an allocation, a descriptor or the
        // address of bytes is trusted with a number a value must own.
        const confined = signature.provider == .lowering or signature.starts_task or signature.answers != .none or
            for (signature.parameters) |parameter| {
                if (parameter.address or parameter.callback != null or parameter.held != .none) break true;
            } else false;
        if (confined) try testing.expect(signature.declared_by.home() != null);
        // A runtime the program calls reads, writes or frees bytes only at
        // the number in an `Address`, so every parameter naming them is
        // typed. Only a call lowering replaces checks a plain number.
        if (signature.provider == .runtime) for (signature.parameters) |parameter| {
            if (parameter.held == .bytes or parameter.held == .allocation) try testing.expect(parameter.address);
        };
        if (signature.declared_by.home() != null) try testing.expect(signature.declared_by.library.reached_through.len > 0);
    }
    for (owned_functions) |signature| try testing.expect(signature.declared_by == .compiler);
}

test "an allocation, a descriptor and an address of bytes are confined to the module that owns them" {
    for ([_][]const u8{ "linea_alloc", "linea_free", "linea_close", "linea_read_some", "linea_write_some", "linea_random_bytes", "linea_open_at", "linea_float64_parse" }) |name| {
        try testing.expectEqualStrings("mem", signatureOf(name).?.declared_by.home().?);
    }
    try testing.expectEqualStrings("fs", signatureOf("linea_set_mode").?.declared_by.home().?);
    try testing.expectEqualStrings("net", signatureOf("linea_net_accept").?.declared_by.home().?);
    try testing.expectEqualStrings("mem", signatureOf("linea_process_spawn").?.declared_by.home().?);
    try testing.expectEqualStrings("process", signatureOf("linea_process_wait").?.declared_by.home().?);
    try testing.expectEqualStrings("process", signatureOf("linea_process_kill").?.declared_by.home().?);
    try testing.expect(signatureOf("linea_clock_sleep").?.declared_by == .granted);
}

test "unclassified native boundaries have unknown migration behavior" {
    for (internal_functions) |signature| {
        if (std.mem.eql(u8, signature.symbol, task_start_migratable_signature.symbol) or
            std.mem.eql(u8, signature.symbol, math_sqrt_packet_signature.symbol))
        {
            try testing.expectEqual(MigrationContract.neutral, signature.migration_contract);
        } else try testing.expectEqual(MigrationContract.unknown, signature.migration_contract);
    }
    try testing.expect(signatureOf("unclassified_user_ffi") == null);
}

test "task callback typed environments name their exact outer arguments" {
    for ([_]Signature{ task_start_signature, task_start_migratable_signature }) |signature| {
        const entry_callback = signature.parameters[1].callback.?;
        const release = signature.parameters[2].callback.?;
        try testing.expectEqual(@as(?u8, 1), entry_callback.address);
        try testing.expectEqual(@as(?u8, 3), entry_callback.address_argument);
        try testing.expectEqual(@as(?u8, 0), release.address);
        try testing.expectEqual(@as(?u8, 5), release.address_argument);
        try testing.expect(signature.parameters[entry_callback.address_argument.?].address);
        try testing.expect(signature.parameters[release.address_argument.?].address);
        try testing.expect(entry_callback.address_argument != release.address_argument);
    }

    const left: Callback = .{
        .parameters = &.{ .u64, .u64, .u64 },
        .result = .unit,
        .address = 1,
        .address_argument = 3,
    };
    var right = left;
    right.address_argument = 5;
    try testing.expect(sameParameter(
        .{ .scalar = .callback, .callback = &left },
        .{ .scalar = .callback, .callback = &right },
    ));
}
