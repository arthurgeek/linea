//! Prints MLIR.
//!
//! Emission is a function from a module to text a caller writes somewhere, so
//! the module stays immutable, the pass stays a function, and what the backend
//! produced can be compared against a golden. MLIR offers a library that would
//! build a module instead, and taking it would mean a long-lived mutable
//! object between MIR and the machine that this compiler neither owns nor
//! controls.
//!
//! What is printed is `func`, `cf` and `arith`, with `llvm` where those three
//! have nothing to say -- a frame slot, an overflow intrinsic, a call to a
//! runtime symbol. Above the LLVM dialect, because emitting that directly would
//! reduce translation to a copy and give up the conversions that are the whole
//! reason for this backend.
//!
//! An exhaustive instruction switch covers every MIR operation. Emission may
//! forward a terminal aggregate call into the caller's result storage, eliding
//! its temporary copy and empty return join without changing the MIR.

const std = @import("std");
const floating = @import("floating.zig");
const address_bounds = @import("address_bounds.zig");
const gpu = @import("gpu.zig");
const tracy = @import("../support/tracy.zig");
const testing = std.testing;

const source_mod = @import("../support/source.zig");
const FileTable = source_mod.FileTable;
const FileId = source_mod.FileId;
const SourceMap = source_mod.SourceMap;
const mir_mod = @import("../mir/mir.zig");
const verify = @import("../mir/verify.zig").verify;
const Sink = @import("../diagnostics/sink.zig").Sink;
const Mir = mir_mod.Mir;
const Module = mir_mod.Module;
const FunctionId = mir_mod.FunctionId;
const InstId = mir_mod.InstId;
const BlockId = mir_mod.BlockId;
const TrapKind = mir_mod.TrapKind;
const types_mod = @import("../sema/types.zig");
const TypeId = types_mod.TypeId;
const Span = @import("../support/span.zig").Span;

const FloatMathOperation = @import("../support/float_math.zig").Operation;
const runtime_symbols = @import("../support/runtime_symbols.zig");
const symbol_names = @import("../support/symbol.zig");

/// The names a trap expansion gives the constants holding its line and its
/// column. Public because the conformance comparator classifies these by name
/// -- their values are position, not code, and a rewritten program's traps
/// report other lines -- and one spelling shared is what keeps the emitter and
/// the comparator one implementation of that rule rather than two that drift.
/// Nothing else in this file may mint a name with either prefix.
pub const trap_file_name = "tf";
pub const panic_file_name = "pf";
pub const trap_line_name = "tl";
pub const trap_col_name = "tc";

/// The names a `source_site` gives the constant it reads its part from: the
/// path's address or length, or the line or column of a call a `Location`
/// names. Public and reserved for the reason the trap names are: the values
/// are position, so the comparator classifies them by these names.
pub const site_file_name = "sf";
pub const site_line_name = "sl";
pub const site_col_name = "sc";

/// The version of the contract between generated code and the runtime. The
/// symbol it builds is resolved by the linker on every program, so a program
/// built against the wrong runtime refuses to link rather than running with
/// halves that disagree. It stays 1 until the runtime ships separately from the
/// compiler.
pub const runtime_abi = 1;

/// The width the C runtime exchanges a status in. Named once: the wrapper's
/// result, the entry's, and the narrowing between them have to agree, and
/// three spellings of one width is three places to be wrong.
const runtime_int = mlirType(.i32);

/// The register type every integer is computed in, and the width of an
/// address: this backend targets 64-bit pointers, stated here as the invariant
/// it is rather than left as a consequence of two spellings agreeing. A
/// narrower target is a different decision, recorded before it exists.
///
///
/// Not the width its type names. `[T-Overflow]` is enforced by a `check`
/// instruction that range-tests a result, so the arithmetic before it happens
/// at full width and the narrowing is the check's business. Printing `i8` for a
/// `UInt8` add would move where overflow happens into the arithmetic, which is
/// a second answer to a question the module already answers -- and the two
/// would disagree exactly on the program that overflows.
const int_type = "i64";

comptime {
    // A tag is computed and stored in the register type, so that type is as
    // wide as the layout gives the tag.
    const register_bits = std.fmt.parseInt(u32, int_type[1..], 10) catch unreachable;
    if (register_bits != types_mod.Layout.tag_width * 8) @compileError("the register type is not as wide as an enum tag");
}

const floatType = floating.floatType;
const floatConstantBits = floating.constantBits;
const CanonicalNames = floating.Names;

/// Writes `%result` as `%raw` with every NaN made the positive quiet NaN,
/// ending each line with the source location `here` gives, or with none.
/// Every float a program holds passes through it once, where it is made:
/// by arithmetic, a conversion or a math call, or by C. LLVM leaves which NaN
/// an arithmetic operation produces to the target and to constant folding
/// (x86's is negative, AArch64's positive), C may build any NaN, and a NaN's
/// bits are observable through `to_bits`, so without it a program's result
/// would depend on where and how it was built. A select is not arithmetic, so
/// it keeps the bits it chooses, and folding it can only produce the
/// canonical NaN.
fn writeCanonicalNan(w: *std.Io.Writer, names: CanonicalNames, bits: u8, here: ?FunctionEmitter.Here) std.Io.Writer.Error!void {
    try floating.writeCanonicalNan(w, names, bits, .{}, here, endLine);
}

fn endLine(w: *std.Io.Writer, here: ?FunctionEmitter.Here) std.Io.Writer.Error!void {
    if (here) |at| try at.emitter.here(at.span) else try w.writeAll("\n");
}

/// Writes the float C left at `address` back canonicalised, where `ty` is a
/// float: C wrote it through an `inout` parameter, or a C caller handed it to
/// an entry by address. `tag` keeps the names apart.
fn writeCanonicalNanAt(w: *std.Io.Writer, module: *const Module, ty: TypeId, address: []const u8, tag: []const u8, here: ?FunctionEmitter.Here) std.Io.Writer.Error!void {
    const bits = floatBitsOf(module.representationOf(ty).computation) orelse return;
    const t = floatType(bits);
    // The longest tag a caller builds is 43 bytes, and one letter follows it.
    var buffers: [4][64]u8 = undefined;
    const names: CanonicalNames = .{
        .raw = std.fmt.bufPrint(&buffers[0], "{s}l", .{tag}) catch unreachable,
        .unordered = std.fmt.bufPrint(&buffers[1], "{s}u", .{tag}) catch unreachable,
        .quiet = std.fmt.bufPrint(&buffers[2], "{s}q", .{tag}) catch unreachable,
        .result = std.fmt.bufPrint(&buffers[3], "{s}c", .{tag}) catch unreachable,
    };
    try w.print("    %{s} = llvm.load {s} : !llvm.ptr -> {s}", .{ names.raw, address, t });
    try endLine(w, here);
    try writeCanonicalNan(w, names, bits, here);
    try w.print("    llvm.store %{s}, {s} : {s}, !llvm.ptr", .{ names.result, address, t });
    try endLine(w, here);
}

/// The width of a float computation, or null for any other.
fn floatBitsOf(computation: mir_mod.ComputationRepresentation) ?u8 {
    return switch (computation) {
        .float => |bits| bits,
        else => null,
    };
}

/// References recorded by the production emitter while it writes selected
/// bodies. Storage is sized once by the whole module, never once per function.
/// This records actual implicit operations too (traps, guards and intrinsics),
/// rather than deriving a second account of lowering from instruction tags.
const InspectionReferences = struct {
    functions: []bool,
    callbacks: []u2,
    bytes: []bool,
    statics: []bool,
    files: []bool,
    math: [FloatMathOperation.count]bool = @splat(false),
    trap: bool = false,
    panic_: bool = false,
    enter: bool = false,
    leave: bool = false,
    restrict: bool = false,
    assumptions: bool = false,
    set_args: bool = false,

    fn flags(gpa: std.mem.Allocator, count: usize) ![]bool {
        const out = try gpa.alloc(bool, count);
        @memset(out, false);
        return out;
    }

    fn init(gpa: std.mem.Allocator, module: *const Module, files: usize, definitions: []const bool) !InspectionReferences {
        const functions = try gpa.dupe(bool, definitions);
        const callbacks = try gpa.alloc(u2, module.functions.len);
        @memset(callbacks, 0);
        return .{ .functions = functions, .callbacks = callbacks, .bytes = try flags(gpa, module.bytes.len), .statics = try flags(gpa, module.statics.len), .files = try flags(gpa, files) };
    }

    fn keepsEntry(self: *const InspectionReferences, one: CheckedForeignEntry, definitions: []const bool) bool {
        return switch (one.entry) {
            .exported => definitions[one.id.index()],
            .called_back => self.callbacks[one.id.index()] & 1 != 0,
            .runtime_called_back => self.callbacks[one.id.index()] & 2 != 0,
        };
    }
};

/// Answers whether anything was written. A refusal has already said why,
/// through the sink.
///
/// The module is verified here, inside the function emitting is a precondition
/// of: a check placed in a caller is discharged by everyone who remembers, and
/// this function's callers are several rather than one.
pub fn emit(
    gpa: std.mem.Allocator,
    w: *std.Io.Writer,
    module: *const Module,
    table: *FileTable,
    sink: *Sink,
    requested_options: Options,
) (std.mem.Allocator.Error || std.Io.Writer.Error)!bool {
    const zone = tracy.beginZone(@src(), "emit.mlir");
    defer zone.end();

    {
        const z = tracy.beginZone(@src(), "emit.mlir.verify");
        defer z.end();
        if (!try verify(gpa, module, sink)) return false;
    }

    var bulk_plans = try @import("bulk.zig").Plans.init(gpa, module);
    defer bulk_plans.deinit(gpa);
    if (requested_options.dynamic_stages) try bulk_plans.enableDynamic(gpa, module, measureDynamicScaffold);
    var region_index = try @import("lane_region_vector.zig").Index.init(gpa, requested_options.vector_regions);
    defer region_index.deinit(gpa);
    if (@import("lane_region_vector.zig").invalid(module, &region_index)) |failure| {
        try sink.add(.{ .severity = .err, .message = try std.fmt.allocPrint(sink.arena, "compiler defect: invalid vector emission selection {d}: {s}", .{ failure.row, @tagName(failure.reason) }) });
        return false;
    }
    try region_index.planReturnedArrays(gpa, module);
    var options = requested_options;
    options.region_index = &region_index;
    options.bulk_plans = &bulk_plans;

    // Every C-callable entry is built and checked before anything is
    // written, so a module refused for one leaves nothing behind.
    const entries = (try foreignEntries(gpa, module, sink)) orelse return false;
    defer {
        for (entries) |one| one.body.deinit(gpa);
        gpa.free(entries);
    }

    const link_symbols = try linkSymbols(gpa, module, options.foreign_symbols);
    defer gpa.free(link_symbols);
    const file_symbols = try gpa.alloc(?u32, table.count());
    defer gpa.free(file_symbols);
    @memset(file_symbols, null);
    var file_order: std.ArrayList(FileId) = .empty;
    defer file_order.deinit(gpa);
    for (module.functions, 0..) |*f, index| {
        // An external declaration with no overrides has no emitted body
        // instruction that could consume source text.
        if (f.file.index() >= table.count() and module.isExternal(.at(@intCast(index))) and f.instruction_sources.len == 0) continue;
        if (!try retainEmissionFile(gpa, table, sink, f.file, file_symbols, &file_order)) return false;
        for (f.instruction_sources) |source| {
            const at = f.instructionLocation(source.instruction);
            if (!try retainEmissionFile(gpa, table, sink, at.file, file_symbols, &file_order)) return false;
            const text = table.get(at.file).text;
            if (at.span.start > at.span.end or at.span.end > text.len) {
                try sink.add(.{ .severity = .err, .message = try std.fmt.allocPrint(sink.arena, "compiler defect: instruction %{d} in `{s}` has source span {d}..{d} outside `{s}` ({d} bytes)", .{ source.instruction.index(), module.nameOf(.at(@intCast(index))), at.span.start, at.span.end, table.get(at.file).path, text.len }) });
                return false;
            }
        }
    }
    const map_allocator = options.map_allocator orelse gpa;
    for (file_order.items) |file| _ = try table.buildMap(map_allocator, file);
    const emission_sources: EmissionSources = .{ .table = table, .symbols = file_symbols };
    var reference_arena = std.heap.ArenaAllocator.init(gpa);
    defer reference_arena.deinit();
    var references: ?InspectionReferences = if (options.definitions) |definitions|
        try InspectionReferences.init(reference_arena.allocator(), module, table.count(), definitions)
    else
        null;
    var selected_bodies: std.Io.Writer.Allocating = .init(gpa);
    defer selected_bodies.deinit();
    if (references) |*r| {
        var selected_options = options;
        selected_options.references = r;
        for (module.functions, 0..) |*f, i| {
            const id = FunctionId.at(@intCast(i));
            if (!options.definitions.?[i] or module.isExternal(id)) continue;
            try emitFunction(gpa, &selected_bodies.writer, module, f, table.mapOf(f.file), table.get(f.file).path, id, file_symbols[f.file.index()].?, selected_options, link_symbols, &emission_sources);
        }
        for (entries) |one| {
            if (!r.keepsEntry(one, options.definitions.?)) continue;
            r.functions[one.id.index()] = true;
            for (one.body.steps) |step| switch (step) {
                .enter => r.enter = true,
                .leave => r.leave = true,
                else => {},
            };
        }
        // Static initializers can reference byte blobs, but not other statics
        // or functions: StaticPart.Value is the exhaustive source of truth.
        for (module.statics, r.statics) |entry, needed| {
            if (!needed) continue;
            for (entry.parts) |part| switch (part.value) {
                .bytes => |blob| r.bytes[blob] = true,
                .constant => {},
            };
        }
        r.set_args = module.entry != .none and options.definitions.?[module.entry.index()];
    }

    // A type alias is declared outside the module it is used in.
    for (module.statics, 0..) |entry, i| {
        if (references) |r| if (!r.statics[i]) continue;
        try writeStaticType(w, module, entry, i);
    }
    try @import("loops.zig").Preparation.of(module).writeHeader(w);
    if (options.compact and references != null) try w.writeAll(selected_bodies.written());
    if (if (references) |r| r.assumptions else module.zeroed_allocator != .none) {
        try w.writeAll("  func.func private @llvm.is.constant.i1(i1) -> i1\n");
        try w.writeAll("  func.func private @llvm.assume(i1)\n");
    }

    if (references == null) {
        // A relocation against the runtime's version symbol, pinned by
        // `llvm.used`. It is never read at run time; its only job is to make a
        // version mismatch a link failure. The pin is load-bearing and was found
        // by its absence: an internal global nothing references is dropped at code
        // generation even unoptimised, and it takes the undefined reference -- the
        // whole point of the data -- with it. Assembly text needed no pin, because
        // an assembler emits what is written; a code generator keeps what is used.
        try w.print(
            "  llvm.mlir.global external @linea_runtime_abi_{d}() {{addr_space = 0 : i32}} : i64\n",
            .{runtime_abi},
        );
        try w.writeAll("  llvm.mlir.global internal @linea_abi() {addr_space = 0 : i32} : !llvm.ptr {\n");
        try w.print("    %a = llvm.mlir.addressof @linea_runtime_abi_{d} : !llvm.ptr\n", .{runtime_abi});
        try w.writeAll("    llvm.return %a : !llvm.ptr\n");
        try w.writeAll("  }\n");
        try w.writeAll("  llvm.mlir.global appending @llvm.used() {addr_space = 0 : i32, section = \"llvm.metadata\"} : !llvm.array<1 x ptr> {\n");
        try w.writeAll("    %a = llvm.mlir.addressof @linea_abi : !llvm.ptr\n");
        try w.writeAll("    %u = llvm.mlir.undef : !llvm.array<1 x ptr>\n");
        try w.writeAll("    %v = llvm.insertvalue %a, %u[0] : !llvm.array<1 x ptr>\n");
        try w.writeAll("    llvm.return %v : !llvm.array<1 x ptr>\n");
        try w.writeAll("  }\n");
    }

    // Keep production ordinals even when inspection omits other file globals.
    for (file_order.items, 0..) |file, ordinal| {
        if (references) |r| if (!r.files[file.index()]) continue;
        const path = table.get(file).path;
        try w.print("  llvm.mlir.global internal constant @linea_file{d}(\"", .{ordinal});
        try writeMlirString(w, path);
        try w.print("\\00\") : !llvm.array<{d} x i8>\n", .{path.len + 1});
    }

    if (options.profile) |profile| {
        try writeProfileShaderManifest(gpa, w, module, options.gpu_images);
        try w.writeAll("  llvm.mlir.global internal constant @linea_profile_path(\"");
        try writeMlirString(w, profile.path);
        try w.print("\\00\") : !llvm.array<{d} x i8>\n", .{profile.path.len + 1});
        for (module.functions, 0..) |_, i| {
            const name = module.nameOf(.at(@intCast(i)));
            try w.print("  llvm.mlir.global internal constant @linea_profile_name{d}(\"", .{i});
            try writeMlirString(w, name);
            try w.print("\\00\") : !llvm.array<{d} x i8>\n", .{name.len + 1});
        }
        try declareOwned(w, runtime_symbols.profile_open_signature);
        try declareOwned(w, runtime_symbols.profile_begin_signature);
        try declareOwned(w, runtime_symbols.profile_end_signature);
        try declareOwned(w, runtime_symbols.profile_close_signature);
    }

    // The blobs a literal names. No terminating zero: a `Str` carries its
    // length, nothing hands one to C as a C string, and leaving it off is what
    // would let two blobs share a tail later.
    for (module.bytes, 0..) |b, i| {
        if (references) |r| if (!r.bytes[i]) continue;
        try w.print("  llvm.mlir.global internal constant @linea_str{d}(\"", .{i});
        try writeMlirString(w, b);
        try w.print("\") : !llvm.array<{d} x i8>\n", .{b.len});
    }

    for (module.statics, 0..) |entry, i| {
        if (references) |r| if (!r.statics[i]) continue;
        try writeStatic(w, module, entry, i);
    }

    // What the runtime provides, declared: MLIR refuses a call to a name the
    // module does not hold, where an assembler would have left an unknown
    // symbol for the linker.
    if (references == null or references.?.set_args) try declareOwned(w, runtime_symbols.set_args_signature);
    if (references) |r| {
        if (r.enter) try declareOwned(w, runtime_symbols.foreign_enter_signature);
        if (r.leave) try declareOwned(w, runtime_symbols.foreign_leave_signature);
    } else {
        for (module.functions, 0..) |_, i| {
            const id = FunctionId.at(@intCast(i));
            if (module.exportedNameOf(id) != null or
                (module.isExternal(id) and runtime_symbols.signatureOf(module.nameOf(id)) == null))
            {
                try declareOwned(w, runtime_symbols.foreign_enter_signature);
                try declareOwned(w, runtime_symbols.foreign_leave_signature);
                break;
            }
        }
    }
    // Generated arithmetic and cleanup can cross a native boundary even
    // when the source function contains no extern declaration.
    if (references == null or references.?.restrict) try declareOwned(w, runtime_symbols.fiber_restrict_signature);
    // `noreturn` states interprocedurally what every call site already says
    // locally with `llvm.unreachable`: the trap does not come back. Without
    // it the optimiser must plan a continuation after every trap call it
    // considers moving code around.
    if (references == null or references.?.trap) try declareOwned(w, runtime_symbols.trap_signature);
    if (references == null or references.?.panic_) try declareOwned(w, runtime_symbols.panic_signature);

    // Runtime declarations follow the checked operations present in this module.
    var math_operations: [FloatMathOperation.count]bool = @splat(false);
    if (references) |r| {
        math_operations = r.math;
    } else {
        for (module.functions) |*function| {
            for (function.insts.items(.tag), function.insts.items(.data)) |tag, data| {
                if (tag == .float_math) math_operations[@intFromEnum(data.float_math.operation)] = true;
            }
        }
    }
    for (options.vector_regions) |selection| {
        if (options.definitions) |definitions| if (!definitions[selection.function.index()]) continue;
        if (selection.report.functions) |*functions| {
            if (@import("lane_vector.zig").needsSqrtPacket(module, functions)) {
                math_operations[@intFromEnum(FloatMathOperation.sqrt)] = true;
                try declareOwned(w, runtime_symbols.math_sqrt_packet_signature);
                break;
            }
        }
    }
    for (math_operations, runtime_symbols.math_functions) |used, signature| {
        if (used) try declareOwned(w, signature);
    }

    // A declaration per external, because MLIR refuses a call to a name the
    // module does not hold. The body is the linker's to find; writing one here
    // would put this compiler's invention under a name the runtime already
    // answers to.
    // Two externals C gives one symbol, which the prototype check holds to
    // one signature, are declared once.
    var declared: std.StringHashMapUnmanaged(void) = .empty;
    defer declared.deinit(gpa);
    for (module.functions, 0..) |*f, i| {
        const id = FunctionId.at(@intCast(i));
        if (!module.isExternal(id) or ((gpuSelector(module, id) or module.scalarRecordingSelector(id)) and options.definitions == null)) continue;
        if (references) |r| if (!r.functions[i]) continue;
        if ((try declared.getOrPut(gpa, link_symbols[i])).found_existing) continue;
        try w.writeAll("  func.func private @");
        try writeCallee(w, module, link_symbols, id);
        try w.writeAll("(");
        const indirect = module.returnsIndirectly(id);
        if (indirect) try w.writeAll("!llvm.ptr");
        for (0..f.param_count) |pi| {
            if (pi > 0 or indirect) try w.writeAll(", ");
            try w.writeAll(paramTypeOf(module, id, f, pi));
            if (!module.arrivesByAddress(f, pi)) try writeForeignExtension(w, module, f.locals[pi]);
        }
        try w.writeAll(")");
        // The callable signature records the declared result even though an
        // external has no local body. Verification holds every call to it.
        const answered = module.types.erased(module.types.get(f.signature).callable.result);
        if (resultTypeOf(module, id, answered)) |t| {
            if (foreignExtension(module, answered)) |extension| {
                try w.print(" -> ({s} {s})", .{ t, extension });
            } else {
                try w.print(" -> {s}", .{t});
            }
        }
        if (answered == .never) try w.writeAll(" attributes {passthrough = [\"noreturn\"]}");
        try w.writeAll("\n");
    }

    // Inspection leaves device lookup symbolic: a fabricated no-image body
    // would describe a fallback rather than the production lookup, and images
    // belong only to the exact backend artifact.
    if (options.definitions == null and module.hasGpuSelectors()) try writeGpuSelector(w, module, options.gpu_images, link_symbols);
    if (options.definitions == null and module.scalar_recording_decl != .none)
        try writeScalarRecordingSelectors(gpa, w, module, link_symbols);

    if (references) |r| {
        for (module.functions, 0..) |*f, i| {
            const id = FunctionId.at(@intCast(i));
            if (module.isExternal(id) or options.definitions.?[i] or !r.functions[i]) continue;
            try writeInternalSignature(w, module, f, id, false, options.display_names);
            try w.writeAll("\n");
        }
        if (!options.compact) try w.writeAll(selected_bodies.written());
    } else {
        for (module.functions, 0..) |*f, i| {
            const id = FunctionId.at(@intCast(i));
            if (module.isExternal(id)) continue;
            if (options.definitions) |definitions| {
                if (!definitions[i]) {
                    try writeInternalSignature(w, module, f, id, false, options.display_names);
                    try w.writeAll("\n");
                    continue;
                }
            }
            try emitFunction(gpa, w, module, f, table.mapOf(f.file), table.get(f.file).path, id, file_symbols[f.file.index()].?, options, link_symbols, &emission_sources);
        }
    }

    // Only where something is to be entered. A library holds no entry point, so
    // there is nothing for the runtime to call and no wrapper that could call
    // it -- and an object without one is exactly what a library is.
    if (module.entry != .none and (references == null or references.?.set_args)) {
        const runtime_profile = options.profile == null and canOpenGpu(module);
        if (runtime_profile) try declareOwned(w, runtime_symbols.profile_finish_runtime_signature);
        try emitEntryWrapperDisplayed(w, module, options.sanitize, options.display_names, options.profile, runtime_profile);
    }

    // What a library is entered through instead: one thunk per export, after
    // every body, so a reader meets a symbol only once its callee is defined,
    // then one C-callable entry per function passed to C as a callback.
    for (entries) |one| {
        if (references) |r| if (!r.keepsEntry(one, options.definitions.?)) continue;
        try emitForeignEntry(w, module, &module.functions[one.id.index()], one.id, one.entry, options.sanitize, one.body, options);
    }

    if (references == null and try moduleStartsMigratableTask(gpa, module, options)) try emitTaskStartFallback(w, options.sanitize);
    try w.writeAll("}\n");
    return true;
}

/// The LLVM function attribute that makes a body probe each page of a frame
/// larger than one as it allocates it, inline rather than through a call.
const probe_stack = "[\"probe-stack\", \"inline-asm\"]";

/// A sanitizer the program is built with, which instruments every function
/// the module defines, so its reads and writes are watched as the runtime's
/// C is: a race between two tasks' Linea code, or a read of freed storage in
/// it, is reported at run time as one in the runtime would be.
pub const Sanitizer = enum {
    address,
    thread,

    /// The LLVM function attribute that has the sanitizer's pass instrument
    /// a function.
    fn attribute(self: Sanitizer) []const u8 {
        return switch (self) {
            .address => "sanitize_address",
            .thread => "sanitize_thread",
        };
    }

    /// The sanitizer a build names, as `LINEA_SANITIZE` spells it, or null
    /// for none or a name this emitter does not instrument for.
    pub fn named(name: ?[]const u8) ?Sanitizer {
        return std.meta.stringToEnum(Sanitizer, name orelse return null);
    }
};

/// What emission is asked to add to the module beyond what the MIR says.
pub const ProfileOptions = struct { path: []const u8, gpu: bool, include_calls: []const []const u8 = &.{} };

pub const Options = struct {
    /// Source maps belong to the file table, which can outlive emission.
    map_allocator: ?std.mem.Allocator = null,
    /// Independently admitted source regions with target-selected shapes.
    vector_regions: []const @import("lane_region_vector.zig").Selection = &.{},
    /// Owned by this emission call, indexed once by source function and entry.
    region_index: ?*const @import("lane_region_vector.zig").Index = null,
    /// Stage eligible pure dynamic maps after their verified original walk.
    /// Tests may disable this to compare the untouched source lowering.
    dynamic_stages: bool = true,
    /// Pass-owned annotations, never retained beyond this emission.
    bulk_plans: ?*const @import("bulk.zig").Plans = null,
    /// Inspection externalizes omitted bodies using their internal ABI. Null
    /// preserves the exact production artifact, including device images.
    definitions: ?[]const bool = null,
    display_names: ?[]const ?[]const u8 = null,
    compact: bool = false,
    locations: bool = true,
    profile: ?ProfileOptions = null,
    /// Internal recording pass used only by inspection; never caller-owned.
    references: ?*InspectionReferences = null,
    gpu_images: []const gpu.Image = &.{},
    sanitize: ?Sanitizer = null,
    /// Only complete source executables can prove the native boundaries of
    /// their task bodies. Object and MIR-only emission leave this false.
    migratable_task_entries: bool = false,
    /// The symbol C gives each `extern` whose C declaration links it under
    /// another one than its name, such as `lseek64` for `lseek` where C reads
    /// files with 64-bit offsets ([T-ExternPrototype]).
    foreign_symbols: []const ForeignSymbol = &.{},
};

/// Debug coverage from the verified MIR. Only the full-source driver may bind
/// these rows to an emitted artifact; MIR verification alone does not establish
/// the source language's typed-storage provenance.
pub fn writeCallableCoverage(w: *std.Io.Writer, module: *const Module) std.Io.Writer.Error!void {
    for (module.functions, 0..) |*mir, function_index| {
        if (module.isExternal(FunctionId.at(@intCast(function_index)))) continue;
        for (0..mir.insts.len) |index| {
            const id = InstId.at(@intCast(index));
            switch (mir.tagOf(id)) {
                .function_addr => {
                    const target = mir.functionOf(id);
                    try w.writeAll("// callable-origin\t@");
                    try writeSymbol(w, module, target);
                    try w.writeAll("\t");
                    try writeOrdinaryFunctionType(w, module, target);
                    try w.writeAll("\n");
                },
                .call_indirect, .call_indirect_noreturn => {
                    const signature = module.indirectSignatureOf(mir, id);
                    const params = module.types.callableParams(signature);
                    const by_address = module.indirectReturnsByAddress(mir, id);
                    try w.writeAll("// callable-site\t@");
                    try writeSymbol(w, module, FunctionId.at(@intCast(function_index)));
                    try w.writeAll("\t(");
                    if (by_address) try w.writeAll("!llvm.ptr");
                    for (params, 0..) |param, i| {
                        if (i > 0 or by_address) try w.writeAll(", ");
                        try w.writeAll(callableParamType(module, param));
                    }
                    try w.writeAll(") -> ");
                    if (by_address or mir.tagOf(id) == .call_indirect_noreturn)
                        try w.writeAll("()")
                    else
                        try w.writeAll(computationType(module.representationOf(signature.result).computation));
                    try w.writeAll("\n");
                },
                else => {},
            }
        }
    }
}

fn writeOrdinaryFunctionType(w: *std.Io.Writer, module: *const Module, target: FunctionId) std.Io.Writer.Error!void {
    const function = module.functionOf(target);
    const by_address = module.returnsIndirectly(target);
    try w.writeAll("(");
    if (by_address) try w.writeAll("!llvm.ptr");
    for (0..function.param_count) |i| {
        if (i > 0 or by_address) try w.writeAll(", ");
        try w.writeAll(paramTypeOf(module, target, function, i));
    }
    try w.writeAll(") -> ");
    try w.writeAll(resultTypeOf(module, target, function.return_type) orelse "()");
}

/// An `extern`'s name and the symbol its C declaration gives it, as LLVM
/// spells a symbol: without the underscore Darwin puts before every C name.
pub const ForeignSymbol = struct {
    name: []const u8,
    symbol: []const u8,
};

/// Writes `options`' sanitizer attribute as one more entry of a `passthrough`
/// list that already holds `before` entries.
fn writeSanitizeEntry(w: *std.Io.Writer, sanitize: ?Sanitizer, before: bool) std.Io.Writer.Error!void {
    const chosen = sanitize orelse return;
    if (before) try w.writeAll(", ");
    try w.print("\"{s}\"", .{chosen.attribute()});
}

test "a sanitized body names its sanitizer beside its stack probe" {
    var buffer: [64]u8 = undefined;
    var w = std.Io.Writer.fixed(&buffer);
    try writeSanitizeEntry(&w, .thread, true);
    try testing.expectEqualStrings(", \"sanitize_thread\"", w.buffered());
    var none = std.Io.Writer.fixed(&buffer);
    try writeSanitizeEntry(&none, null, true);
    try testing.expectEqualStrings("", none.buffered());
    try testing.expectEqual(@as(?Sanitizer, .address), Sanitizer.named("address"));
    try testing.expectEqual(@as(?Sanitizer, null), Sanitizer.named(null));
}

/// The MLIR type a runtime signature's scalar is passed as.
fn mlirType(scalar: runtime_symbols.Scalar) []const u8 {
    return switch (scalar) {
        .u8 => "i8",
        .i32, .u32 => "i32",
        .i64, .u64 => "i64",
        .f32 => "f32",
        .f64 => "f64",
        .ptr, .callback => "!llvm.ptr",
        .unit => unreachable,
    };
}

/// A declaration of a symbol the compiler owns, printed from its signature so
/// the widths the runtime is held to are the widths the module declares.
fn declareOwned(w: *std.Io.Writer, signature: runtime_symbols.Signature) std.Io.Writer.Error!void {
    try w.print("  func.func private @{s}(", .{signature.symbol});
    try writeParameterTypes(w, signature);
    try w.writeAll(")");
    if (signature.result != .unit) try w.print(" -> {s}", .{mlirType(signature.result)});
    if (signature.noreturn) try w.writeAll(" attributes {passthrough = [\"noreturn\"]}");
    try w.writeAll("\n");
}

fn writeParameterTypes(w: *std.Io.Writer, signature: runtime_symbols.Signature) std.Io.Writer.Error!void {
    for (signature.parameters, 0..) |parameter, i| {
        if (i > 0) try w.writeAll(", ");
        try w.writeAll(mlirType(parameter.scalar));
    }
}

/// The type of a call to a symbol the compiler owns: `(parameters) -> result`.
fn writeOwnedCallType(w: *std.Io.Writer, signature: runtime_symbols.Signature) std.Io.Writer.Error!void {
    try w.writeAll(" : (");
    try writeParameterTypes(w, signature);
    try w.writeAll(") -> ");
    if (signature.result == .unit) try w.writeAll("()") else try w.writeAll(mlirType(signature.result));
}

test "owned runtime symbols are declared and called with their table's widths" {
    var buffer: [512]u8 = undefined;
    var out: std.Io.Writer = .fixed(&buffer);
    try declareOwned(&out, runtime_symbols.trap_signature);
    try testing.expectEqualStrings(
        "  func.func private @linea_trap(i32, !llvm.ptr, i32, i32) attributes {passthrough = [\"noreturn\"]}\n",
        out.buffered(),
    );
    out = .fixed(&buffer);
    try declareOwned(&out, runtime_symbols.math_functions[@intFromEnum(FloatMathOperation.pow)]);
    try testing.expectEqualStrings("  func.func private @linea_math_pow(f64, f64) -> f64\n", out.buffered());
    out = .fixed(&buffer);
    try writeOwnedCallType(&out, runtime_symbols.panic_signature);
    try testing.expectEqualStrings(" : (i64, i64, !llvm.ptr, i32, i32) -> ()", out.buffered());

    // The widths the emitter spells for a trap's line and column and for a
    // panic's message extent are the table's.
    const trap = runtime_symbols.trap_signature.parameters;
    try testing.expectEqualStrings(runtime_int, mlirType(trap[0].scalar));
    try testing.expectEqualStrings(runtime_int, mlirType(trap[2].scalar));
    try testing.expectEqualStrings(runtime_int, mlirType(trap[3].scalar));
    const panic = runtime_symbols.panic_signature.parameters;
    try testing.expectEqualStrings(int_type, mlirType(panic[0].scalar));
    try testing.expectEqualStrings(int_type, mlirType(panic[1].scalar));
    try testing.expectEqualStrings(runtime_int, mlirType(panic[3].scalar));
}

// Only a GPU open can enable the environment-driven runtime profile.
fn canOpenGpu(module: *const Module) bool {
    if (!@import("build_options").gpu) return false;
    for (module.functions, 0..) |_, i| {
        const id = FunctionId.at(@intCast(i));
        if (!module.isExternal(id)) continue;
        const signature = runtime_symbols.signatureOf(module.nameOf(id)) orelse continue;
        if (signature.opens_gpu) return true;
    }
    return false;
}

/// The symbol the C runtime calls, which is not the entry point the program
/// wrote.
///
/// It takes what a C `main` is passed, hands both to the runtime, and calls the
/// written entry. Emitted wherever a module has one to call, rather than only
/// where a program reads its arguments: a second shape for how a program starts
/// would be a second answer to one question. A module with no entry point has
/// nothing to wrap, and a library never has one.
fn emitEntryWrapperDisplayed(w: *std.Io.Writer, module: *const Module, sanitize: ?Sanitizer, display_names: ?[]const ?[]const u8, profile: ?ProfileOptions, runtime_profile: bool) std.Io.Writer.Error!void {
    const entry = runtime_symbols.entry_signature;
    try w.print("  func.func @{s}(%argc: {s}, %argv: {s}) -> {s}", .{
        entry.symbol, mlirType(entry.parameters[0].scalar), mlirType(entry.parameters[1].scalar), mlirType(entry.result),
    });
    if (sanitize != null) {
        try w.writeAll(" attributes {passthrough = [");
        try writeSanitizeEntry(w, sanitize, false);
        try w.writeAll("]}");
    }
    try w.writeAll(" {\n");
    try w.print("    func.call @{s}(%argc, %argv)", .{runtime_symbols.set_args});
    try writeOwnedCallType(w, runtime_symbols.set_args_signature);
    try w.writeAll("\n");
    if (profile) |setting| {
        try w.writeAll("    %profile_path = llvm.mlir.addressof @linea_profile_path : !llvm.ptr\n");
        try w.print("    %profile_gpu = arith.constant {d} : i32\n", .{@intFromBool(setting.gpu)});
        try w.writeAll("    %profile_images = llvm.mlir.addressof @linea_profile_images : !llvm.ptr\n");
        try w.writeAll("    %profile_open = func.call @linea_profile_open(%profile_path, %profile_gpu, %profile_images)");
        try writeOwnedCallType(w, runtime_symbols.profile_open_signature);
        try w.writeAll("\n    %profile_zero = arith.constant 0 : i32\n    %profile_ready = arith.cmpi eq, %profile_open, %profile_zero : i32\n    cf.cond_br %profile_ready, ^profile_run, ^profile_failed\n  ^profile_failed:\n    func.return %profile_open : i32\n  ^profile_run:\n");
    }
    try w.writeAll("    %status = func.call @");
    try writeDisplayedSymbol(w, module, module.entry, display_names);
    try w.print("() : () -> {s}\n", .{int_type});
    // The status narrows to the runtime's width here and nowhere else -- the
    // one place a 64-bit computation meets a 32-bit interface.
    try w.print("    %status32 = arith.trunci %status : {s} to {s}\n", .{ int_type, mlirType(entry.result) });
    if (profile != null) {
        try w.writeAll("    %profile_status = func.call @linea_profile_close()");
        try writeOwnedCallType(w, runtime_symbols.profile_close_signature);
        try w.writeAll("\n    %program_ok = arith.cmpi eq, %status32, %profile_zero : i32\n    %profile_result = arith.select %program_ok, %profile_status, %status32 : i32\n    func.return %profile_result : i32\n");
    } else if (runtime_profile) {
        try w.writeAll("    %runtime_status = func.call @linea_profile_finish_runtime(%status32)");
        try writeOwnedCallType(w, runtime_symbols.profile_finish_runtime_signature);
        try w.writeAll("\n    func.return %runtime_status : i32\n");
    } else {
        try w.print("    func.return %status32 : {s}\n", .{mlirType(entry.result)});
    }
    try w.writeAll("  }\n");
}

/// The width one exported parameter or answer crosses the boundary in.
///
/// The type a value crosses the C boundary as: `types.foreignScalar`'s answer,
/// which for an integer is the declared width rather than the width the body
/// computes in. That width is an implementation choice about where overflow is
/// caught, and publishing it would make this module's calling convention
/// something every caller has to match forever. The same answer is what
/// [T-ExternPrototype] holds a C prototype to.
///
/// Only an integer, a `Float64` or a newtype over one reaches here: the
/// checker refused every other type ([T-Extern], [T-Export]), so another
/// representation is a compiler defect rather than a signature to print.
fn foreignTypeOf(module: *const Module, ty: TypeId) []const u8 {
    // A callback crosses as the address of its C-callable entry.
    if (module.representationOf(ty).storage == .code_pointer) return "!llvm.ptr";
    const scalar = types_mod.foreignScalar(&module.types, ty) orelse
        std.debug.panic("compiler defect: a type the checker refused crosses the foreign boundary", .{});
    return switch (scalar) {
        .integer => |integer| switch (integer.bits) {
            8 => "i8",
            16 => "i16",
            32 => "i32",
            64 => "i64",
            else => std.debug.panic("compiler defect: a {d}-bit integer crosses the foreign boundary", .{integer.bits}),
        },
        .float64 => "f64",
    };
}

/// The extension a C caller or callee expects of an integer narrower than 32
/// bits, or null for a wider one.
///
/// Both supported C ABIs (AArch64 and x86-64 SysV) leave the register bits
/// above an `int8_t` or `int16_t` to whoever produces the value: the caller for
/// an argument, the callee for a result. Clang compiles C against that promise,
/// so C reads `(int)value` as the whole register. Marking the declaration makes
/// LLVM extend by the declared type's signedness on every call through it and
/// in every thunk that answers one.
fn foreignExtension(module: *const Module, ty: TypeId) ?[]const u8 {
    return switch (module.representationOf(ty).storage) {
        .integer => |integer| if (integer.bits >= 32)
            null
        else if (integer.signedness == .signed)
            "{llvm.signext}"
        else
            "{llvm.zeroext}",
        else => null,
    };
}

/// Whether a value's foreign type differs from the type the body computes it
/// in, so a boundary narrows it going out and widens it coming in. Only an
/// integer narrower than the computation width does.
fn adaptsAtBoundary(module: *const Module, ty: TypeId) bool {
    return !std.mem.eql(u8, foreignTypeOf(module, ty), computationType(module.representationOf(ty).computation));
}

/// How a narrow integer is widened to the computation width: by its declared
/// signedness, so an unsigned type widens with zeroes and a signed one with
/// its sign.
fn widening(module: *const Module, ty: TypeId) []const u8 {
    return switch (module.representationOf(ty).storage) {
        .integer => |integer| if (integer.signedness == .signed) "extsi" else "extui",
        else => std.debug.panic("compiler defect: a non-integer is widened at the foreign boundary", .{}),
    };
}

fn writeForeignExtension(w: *std.Io.Writer, module: *const Module, ty: TypeId) std.Io.Writer.Error!void {
    if (foreignExtension(module, ty)) |extension| try w.print(" {s}", .{extension});
}

/// Exact production symbols, keyed by MIR identity. The driver may use this
/// short-lived view after native optimization; it never changes emission.
pub const NativeSymbols = struct {
    primary: []?[]const u8,
    adapters: []Adapter,

    pub const Adapter = struct {
        function: FunctionId,
        name: []const u8,
        kind: enum { entry, exported, called_back, runtime_called_back },
    };

    pub fn deinit(self: NativeSymbols, gpa: std.mem.Allocator) void {
        for (self.primary) |name| if (name) |held| gpa.free(held);
        gpa.free(self.primary);
        for (self.adapters) |adapter| gpa.free(adapter.name);
        gpa.free(self.adapters);
    }
};

/// Shares the emitter's checked foreign-entry discovery and name components.
/// Work is linear in functions, instructions, C aliases and adapter plans,
/// with one primary binding slot per materialized function or declaration.
pub fn nativeSymbols(gpa: std.mem.Allocator, module: *const Module, sink: *Sink, foreign_symbols: []const ForeignSymbol) !?NativeSymbols {
    const linked = try linkSymbols(gpa, module, foreign_symbols);
    defer gpa.free(linked);
    const entries = (try foreignEntries(gpa, module, sink)) orelse return null;
    defer {
        for (entries) |one| one.body.deinit(gpa);
        gpa.free(entries);
    }
    const primary = try gpa.alloc(?[]const u8, module.functions.len);
    @memset(primary, null);
    errdefer {
        for (primary) |name| if (name) |held| gpa.free(held);
        gpa.free(primary);
    }
    for (primary, 0..) |*name, i| {
        const id = FunctionId.at(@intCast(i));
        if (module.isExternal(id)) {
            name.* = try gpa.dupe(u8, linked[i]);
            continue;
        }
        const parts = primarySymbol(module, id);
        name.* = try std.mem.concat(gpa, u8, &.{ parts.prefix, parts.name });
    }
    var adapters: std.ArrayList(NativeSymbols.Adapter) = .empty;
    errdefer {
        for (adapters.items) |adapter| gpa.free(adapter.name);
        adapters.deinit(gpa);
    }
    for (entries) |one| {
        const parts: SymbolParts = switch (one.entry) {
            .exported => |name| .{ .prefix = "", .name = name },
            .called_back => callbackSymbol(module, one.id, false),
            .runtime_called_back => callbackSymbol(module, one.id, true),
        };
        const name = try std.mem.concat(gpa, u8, &.{ parts.prefix, parts.name });
        errdefer gpa.free(name);
        try adapters.append(gpa, .{ .function = one.id, .name = name, .kind = switch (one.entry) {
            .exported => .exported,
            .called_back => .called_back,
            .runtime_called_back => .runtime_called_back,
        } });
    }
    if (module.entry != .none) {
        const name = try gpa.dupe(u8, runtime_symbols.entry_signature.symbol);
        errdefer gpa.free(name);
        try adapters.append(gpa, .{ .function = module.entry, .name = name, .kind = .entry });
    }
    return .{ .primary = primary, .adapters = try adapters.toOwnedSlice(gpa) };
}

const SymbolParts = struct { prefix: []const u8, name: []const u8 };

fn primarySymbol(module: *const Module, id: FunctionId) SymbolParts {
    return .{ .prefix = if (module.isExternal(id)) "" else symbol_names.defined_prefix, .name = module.nameOf(id) };
}

fn callbackSymbol(module: *const Module, id: FunctionId, trusted: bool) SymbolParts {
    return .{ .prefix = if (trusted) symbol_names.defined_prefix ++ "runtime_callback." else symbol_names.callback_prefix, .name = module.nameOf(id) };
}

/// Which C-callable entry to a body is being written: the symbol an export
/// publishes, or the private entry a callback passed to C is called through.
const ForeignEntry = union(enum) {
    exported: []const u8,
    called_back,
    runtime_called_back,
};

/// For each instruction of one function, whether it is a callback address
/// every use of which hands it to the runtime. Runtime entry and release
/// callbacks start a task without a user C frame; an address a user's C
/// function receives, even once, is called from one. The verifier confines
/// each callback address to direct extern arguments, so its uses are the
/// call arguments that name it.
///
/// Empty for a function that takes no callback address. The caller frees it.
///
/// **Bound:** one walk over the function's instructions and the arguments
/// of its calls, and one flag per instruction of that function.
fn runtimeCallbacks(gpa: std.mem.Allocator, module: *const Module, mir: *const Mir) std.mem.Allocator.Error![]bool {
    const takes_one = for (0..mir.insts.len) |i| {
        if (mir.tagOf(InstId.at(@intCast(i))) == .foreign_function_addr) break true;
    } else false;
    if (!takes_one) return &.{};

    // What each instruction's uses as a call argument say so far.
    const Use = enum(u8) { unused, runtime, user };
    const uses = try gpa.alloc(Use, mir.insts.len);
    defer gpa.free(uses);
    @memset(uses, .unused);
    for (0..mir.insts.len) |i| {
        const inst = InstId.at(@intCast(i));
        if (mir.tagOf(inst) != .call and mir.tagOf(inst) != .call_noreturn) continue;
        const call = mir.callOf(inst);
        const runtime = module.isExternal(call.func) and runtime_symbols.signatureOf(module.nameOf(call.func)) != null;
        for (call.args) |argument| {
            const at = &uses[argument.index()];
            if (!runtime) at.* = .user else if (at.* == .unused) at.* = .runtime;
        }
    }

    const answers = try gpa.alloc(bool, mir.insts.len);
    for (answers, uses) |*answer, use| answer.* = use == .runtime;
    return answers;
}

/// Whether the callback address `address` is one the runtime alone receives.
fn isRuntimeCallback(callbacks: []const bool, address: InstId) bool {
    return callbacks.len != 0 and callbacks[address.index()];
}

fn migratableTaskStart(module: *const Module, mir: *const Mir, call: InstId, callbacks: []const bool, options: Options) bool {
    if (!options.migratable_task_entries) return false;
    const target = mir.callOf(call);
    if (!module.isExternal(target.func) or
        !std.mem.eql(u8, module.nameOf(target.func), "linea_task_start") or
        target.args.len != runtime_symbols.task_start_signature.parameters.len) return false;
    for (options.foreign_symbols) |held| {
        if (!std.mem.eql(u8, held.name, "linea_task_start")) continue;
        if (!std.mem.eql(u8, held.symbol, held.name)) return false;
        break;
    }
    const body = target.args[1];
    return mir.tagOf(body) == .foreign_function_addr and
        !module.isExternal(mir.functionOf(body)) and isRuntimeCallback(callbacks, body);
}

fn moduleStartsMigratableTask(gpa: std.mem.Allocator, module: *const Module, options: Options) std.mem.Allocator.Error!bool {
    if (!options.migratable_task_entries) return false;
    for (module.functions, 0..) |*mir, i| {
        if (module.isExternal(FunctionId.at(@intCast(i)))) continue;
        const has_start = for (0..mir.insts.len) |at| {
            const inst = InstId.at(@intCast(at));
            if (mir.tagOf(inst) != .call and mir.tagOf(inst) != .call_noreturn) continue;
            const target = mir.callOf(inst).func;
            if (module.isExternal(target) and std.mem.eql(u8, module.nameOf(target), "linea_task_start")) break true;
        } else false;
        if (!has_start) continue;
        const callbacks = try runtimeCallbacks(gpa, module, mir);
        defer gpa.free(callbacks);
        for (0..mir.insts.len) |at| {
            const inst = InstId.at(@intCast(at));
            if (mir.tagOf(inst) != .call and mir.tagOf(inst) != .call_noreturn) continue;
            if (migratableTaskStart(module, mir, inst, callbacks, options)) return true;
        }
    }
    return false;
}

fn emitTaskStartFallback(w: *std.Io.Writer, sanitize: ?Sanitizer) std.Io.Writer.Error!void {
    const signature = runtime_symbols.task_start_migratable_signature;
    try w.print("  func.func @{s}(", .{signature.symbol});
    for (signature.parameters, 0..) |parameter, i| {
        if (i != 0) try w.writeAll(", ");
        try w.print("%a{d}: {s}", .{ i, mlirType(parameter.scalar) });
    }
    try w.print(") -> {s} attributes {{llvm.linkage = #llvm.linkage<weak>, passthrough = [\"noinline\"", .{mlirType(signature.result)});
    try writeSanitizeEntry(w, sanitize, true);
    try w.writeAll("]} {\n");
    // An older archive has no audited migratable-start implementation, even
    // when the current runtime's ordinary start is migration-neutral.
    try w.writeAll("    func.call @linea_fiber_restrict_current() : () -> ()\n");
    try w.print("    %result = func.call @{s}(", .{runtime_symbols.task_start_signature.symbol});
    for (signature.parameters, 0..) |_, i| {
        if (i != 0) try w.writeAll(", ");
        try w.print("%a{d}", .{i});
    }
    try w.writeAll(")");
    try writeOwnedCallType(w, signature);
    try w.print("\n    func.return %result : {s}\n  }}\n", .{mlirType(signature.result)});
}

fn writeForeignGuard(w: *std.Io.Writer, enter: bool) std.Io.Writer.Error!void {
    const signature = if (enter) runtime_symbols.foreign_enter_signature else runtime_symbols.foreign_leave_signature;
    try w.print("    func.call @{s}()", .{signature.symbol});
    try writeOwnedCallType(w, signature);
    try w.writeByte('\n');
}

fn needsMigrationGuard(signature: runtime_symbols.Signature) bool {
    return signature.migration_contract != .neutral and signature.migration_contract != .runtime_guarded;
}

fn writeMigrationGuard(w: *std.Io.Writer, signature: runtime_symbols.Signature) std.Io.Writer.Error!void {
    if (!needsMigrationGuard(signature)) return;
    const guard = runtime_symbols.fiber_restrict_signature;
    try w.print("    func.call @{s}()", .{guard.symbol});
    try writeOwnedCallType(w, guard);
    try w.writeByte('\n');
}

/// Writes the name of a callback's C-callable entry.
fn writeCalledBackName(w: *std.Io.Writer, module: *const Module, id: FunctionId, trusted: bool) std.Io.Writer.Error!void {
    try w.writeByte('@');
    const parts = callbackSymbol(module, id, trusted);
    try writeSymbolName(w, parts.name, parts.prefix);
}

fn writeDisplayedCalledBackName(w: *std.Io.Writer, module: *const Module, id: FunctionId, trusted: bool, display_names: ?[]const ?[]const u8) std.Io.Writer.Error!void {
    if (display_names) |names| if (names[id.index()]) |name| {
        try w.writeByte('@');
        return writeSymbolName(w, name, if (trusted) "native.runtime." else "native.foreign.");
    };
    return writeCalledBackName(w, module, id, trusted);
}

/// What a C-callable entry does to one parameter C hands over.
const ForeignParameter = struct {
    /// Whether the parameter arrives as an address, as an `inout` does.
    by_address: bool,
    /// Whether a by-value integer narrower than the computation width is
    /// widened before the body takes it.
    widened: bool,
    /// Where a float is made canonical before the body reads it.
    canonical: enum { none, value, at_address },

    fn of(module: *const Module, mir: *const Mir, index: usize) ForeignParameter {
        const ty = mir.locals[index];
        const by_address = module.arrivesByAddress(mir, index);
        const float = floatBitsOf(module.representationOf(ty).computation) != null;
        return .{
            .by_address = by_address,
            .widened = !by_address and adaptsAtBoundary(module, ty),
            .canonical = if (!float) .none else if (by_address) .at_address else .value,
        };
    }

    /// Which value of the parameter the entry hands the body.
    fn argument(self: ForeignParameter) ForeignArgument {
        return if (self.widened) .widened else if (self.canonical == .value) .canonical else .as_given;
    }
};

/// What a C-callable entry does around the body it calls. `emitForeignEntry`
/// writes from these answers and decides none of them at the line it writes,
/// so what an entry does is read, and tested, in one place.
const ForeignPlan = struct {
    /// Whether the entry enters foreign execution before the body, and
    /// whether it leaves it after.
    enters: bool,
    leaves: bool,
    /// Whether the body never returns, so nothing follows the call.
    never: bool,
    /// Whether the entry answers a value to C, and whether that value is
    /// narrowed from the body's convention to the declared width.
    answers: bool,
    narrows: bool,

    fn of(module: *const Module, mir: *const Mir, entry: ForeignEntry) ForeignPlan {
        const never = mir.return_type == .never;
        const answers = mir.return_type != .unit and !never;
        const enters = entry != .runtime_called_back;
        return .{
            .enters = enters,
            .leaves = enters and !never,
            .never = never,
            .answers = answers,
            .narrows = answers and adaptsAtBoundary(module, mir.return_type),
        };
    }
};

/// One step of a C-callable entry's body, in the order it runs.
const ForeignStep = union(enum) {
    /// Enters, or leaves, foreign execution.
    enter,
    leave,
    /// Widens parameter `n` from its declared width to the body's.
    widen: u32,
    /// Makes the float in parameter `n` canonical, in the value handed over
    /// or at the address handed over.
    canonical_value: u32,
    canonical_at: u32,
    /// Calls the body.
    call,
    /// Narrows the body's answer to the declared width.
    narrow,
    /// Ends the entry: after a body that never returns, with nothing, with
    /// the answer as the body gave it, or with the narrowed answer.
    unreachable_,
    return_nothing,
    return_answer,
    return_narrowed,

    fn ends(self: ForeignStep) bool {
        return switch (self) {
            .unreachable_, .return_nothing, .return_answer, .return_narrowed => true,
            else => false,
        };
    }
};

/// Which value of a parameter the entry hands the body.
const ForeignArgument = enum { as_given, widened, canonical };

/// The body of a C-callable entry as the steps it runs and the arguments it
/// passes, built from the plan and held to what the boundary requires before
/// any of it is written. An entry is generated code no pass over the
/// module's functions sees, so it is checked here, as what will be printed.
/// What the boundary requires of an entry and of each parameter is answered
/// once, by `ForeignPlan.of` and `ForeignParameter.of`: the builder writes
/// steps from those answers and the check holds the steps to them.
const ForeignBody = struct {
    steps: []const ForeignStep,
    arguments: []const ForeignArgument,

    fn of(gpa: std.mem.Allocator, module: *const Module, mir: *const Mir, entry: ForeignEntry) std.mem.Allocator.Error!ForeignBody {
        const plan = ForeignPlan.of(module, mir, entry);
        var steps: std.ArrayList(ForeignStep) = .empty;
        errdefer steps.deinit(gpa);
        const arguments = try gpa.alloc(ForeignArgument, mir.param_count);
        errdefer gpa.free(arguments);

        if (plan.enters) try steps.append(gpa, .enter);
        for (0..mir.param_count) |i| {
            if (ForeignParameter.of(module, mir, i).widened) try steps.append(gpa, .{ .widen = @intCast(i) });
        }
        for (arguments, 0..) |*argument, i| {
            const parameter = ForeignParameter.of(module, mir, i);
            switch (parameter.canonical) {
                .none => {},
                .value => try steps.append(gpa, .{ .canonical_value = @intCast(i) }),
                .at_address => try steps.append(gpa, .{ .canonical_at = @intCast(i) }),
            }
            argument.* = parameter.argument();
        }
        try steps.append(gpa, .call);
        if (plan.never) {
            try steps.append(gpa, .unreachable_);
        } else {
            if (plan.leaves) try steps.append(gpa, .leave);
            if (!plan.answers) {
                try steps.append(gpa, .return_nothing);
            } else if (plan.narrows) {
                try steps.append(gpa, .narrow);
                try steps.append(gpa, .return_narrowed);
            } else {
                try steps.append(gpa, .return_answer);
            }
        }
        return .{ .steps = try steps.toOwnedSlice(gpa), .arguments = arguments };
    }

    fn deinit(self: ForeignBody, gpa: std.mem.Allocator) void {
        gpa.free(self.steps);
        gpa.free(self.arguments);
    }

    /// The obligation of the boundary these steps break, or null. The steps
    /// are read as they stand, in the order they would be printed, and held
    /// to what `ForeignPlan.of` and `ForeignParameter.of` answer for this
    /// body: a step missing, doubled, misplaced or naming the wrong
    /// parameter is refused whichever routine built the list.
    ///
    /// **Bound:** the steps twice and the parameters once. A parameter's
    /// steps are found without a search because each kind is written in the
    /// parameters' order, which is itself held.
    fn broken(self: ForeignBody, module: *const Module, mir: *const Mir, entry: ForeignEntry) ?[]const u8 {
        if (self.arguments.len != mir.param_count) return "an entry passes its body another number of arguments than it takes";

        var call: ?usize = null;
        var enter: ?usize = null;
        var leave: ?usize = null;
        var narrow: ?usize = null;
        for (self.steps, 0..) |step, at| {
            if (step.ends() and at + 1 != self.steps.len) return "an entry runs on after it has ended";
            switch (step) {
                .call => {
                    if (call != null) return "an entry calls its body twice";
                    call = at;
                },
                .enter => {
                    if (enter != null) return "an entry enters foreign execution twice";
                    enter = at;
                },
                .leave => {
                    if (leave != null) return "an entry leaves foreign execution twice";
                    leave = at;
                },
                .narrow => {
                    if (narrow != null) return "an entry narrows its answer twice";
                    narrow = at;
                },
                else => {},
            }
        }
        const plan = ForeignPlan.of(module, mir, entry);
        const called = call orelse return "an entry never calls its body";
        if (self.steps.len == 0 or !self.steps[self.steps.len - 1].ends()) return "an entry does not end";
        const end = self.steps[self.steps.len - 1];

        // C reaching Linea code enters foreign execution before anything
        // else. The runtime's own callbacks start a task with no C frame
        // above them and enter nothing.
        if (!plan.enters) {
            if (enter != null or leave != null) return "an entry only the runtime calls enters or leaves foreign execution";
        } else {
            if (enter == null or enter.? != 0) return "an entry C calls does not enter foreign execution first";
        }

        // What is entered is left once, after the body and before the return
        // to C. A body that never returns has no such path.
        const never = plan.never;
        if (never != (end == .unreachable_)) return "an entry disagrees with its body about whether the body returns";
        if (never) {
            if (leave != null) return "an entry leaves foreign execution after a body that never returns";
        } else if (enter != null) {
            if (leave == null) return "an entry returns to C without leaving foreign execution";
            if (leave.? < called) return "an entry leaves foreign execution before its body runs";
        } else if (leave != null) return "an entry leaves foreign execution it did not enter";

        // The answer C is given has the declared type's width.
        if (!never) {
            const wanted: ForeignStep = if (!plan.answers) .return_nothing else if (plan.narrows) .return_narrowed else .return_answer;
            if (std.meta.activeTag(end) != std.meta.activeTag(wanted)) return "an entry answers C something other than its body's declared result";
            if (plan.narrows != (narrow != null)) return "an entry narrows an answer of the declared width, or does not narrow a wider one";
            if (narrow) |at| if (at < called) return "an entry narrows an answer its body has not given";
        } else if (narrow != null) return "an entry narrows the answer of a body that never returns";

        // A step names a parameter, and one the entry has.
        for (self.steps) |step| switch (step) {
            .widen, .canonical_value, .canonical_at => |n| if (n >= mir.param_count) return "an entry prepares a parameter its body does not take",
            else => {},
        };
        // The answer is narrowed after foreign execution is left, which is
        // the last thing the body's own code does.
        if (narrow != null and leave != null and narrow.? < leave.?) return "an entry narrows its answer before leaving foreign execution";

        // Each parameter reaches the body in the body's convention. A kind
        // of step is written once per parameter that needs it, in the
        // parameters' order, so a step out of order is a doubled or a
        // misplaced one, and a count short of the parameters that need the
        // step is a missing one.
        var last_widened: ?u32 = null;
        var last_canonical: ?u32 = null;
        var widened: usize = 0;
        var canonical: usize = 0;
        for (self.steps[0..called]) |step| switch (step) {
            .widen => |n| {
                if (last_widened) |before| if (n <= before) return "a parameter is widened twice, or out of the parameters' order";
                last_widened = n;
                widened += 1;
                if (!ForeignParameter.of(module, mir, n).widened) return "a parameter of the body's width, or one handed over by address, is widened";
            },
            .canonical_value, .canonical_at => |n| {
                if (last_canonical) |before| if (n <= before) return "a float is made canonical twice, or out of the parameters' order";
                last_canonical = n;
                canonical += 1;
                switch (ForeignParameter.of(module, mir, n).canonical) {
                    .none => return "a value that is no float is made canonical",
                    .value => if (step != .canonical_value) return "a float handed over as a value is made canonical at an address",
                    .at_address => if (step != .canonical_at) return "a float handed over by address is made canonical as a value",
                }
            },
            else => {},
        };
        for (self.arguments, 0..) |argument, index| {
            const parameter = ForeignParameter.of(module, mir, index);
            if (parameter.widened) {
                if (widened == 0) return "a parameter narrower than the body's convention is not widened";
                widened -= 1;
            }
            if (parameter.canonical != .none) {
                if (canonical == 0) return "a float is not made canonical before the body reads it";
                canonical -= 1;
            }
            if (argument != parameter.argument()) return "an entry passes its body another value of a parameter than the one it prepared";
        }
        for (self.steps[called..]) |step| switch (step) {
            .widen, .canonical_value, .canonical_at => return "an entry prepares a parameter after its body has run",
            else => {},
        };
        return null;
    }
};

/// One C-callable entry of a module and its checked body.
const CheckedForeignEntry = struct { id: FunctionId, entry: ForeignEntry, body: ForeignBody };

/// Every C-callable entry `module` needs, in the order they are written: one
/// per export in function order, then one per function passed to C as a
/// callback, found in one scan of the instructions. Null, with the defect
/// reported, where a body breaks an obligation. The caller frees each body
/// and the slice.
fn foreignEntries(gpa: std.mem.Allocator, module: *const Module, sink: *Sink) std.mem.Allocator.Error!?[]CheckedForeignEntry {
    var entries: std.ArrayList(CheckedForeignEntry) = .empty;
    errdefer {
        for (entries.items) |one| one.body.deinit(gpa);
        entries.deinit(gpa);
    }
    var sound = true;

    for (module.functions, 0..) |*f, i| {
        const id = FunctionId.at(@intCast(i));
        if (module.isExternal(id)) continue;
        const name = module.exportedNameOf(id) orelse continue;
        const body = try checkedForeignBody(gpa, module, f, id, .{ .exported = name }, sink) orelse {
            sound = false;
            continue;
        };
        errdefer body.deinit(gpa);
        try entries.append(gpa, .{ .id = id, .entry = .{ .exported = name }, .body = body });
    }

    const called_back = try gpa.alloc(u2, module.functions.len);
    defer gpa.free(called_back);
    @memset(called_back, 0);
    for (module.functions, 0..) |*f, i| {
        if (module.isExternal(FunctionId.at(@intCast(i)))) continue;
        const callbacks = try runtimeCallbacks(gpa, module, f);
        defer gpa.free(callbacks);
        if (callbacks.len == 0) continue;
        for (0..f.insts.len) |at| {
            const inst = InstId.at(@intCast(at));
            if (f.tagOf(inst) == .foreign_function_addr) {
                const mask: u2 = if (isRuntimeCallback(callbacks, inst)) 2 else 1;
                called_back[f.functionOf(inst).index()] |= mask;
            }
        }
    }
    for (module.functions, called_back, 0..) |*f, wanted, i| {
        const id = FunctionId.at(@intCast(i));
        for ([_]struct { bit: u2, entry: ForeignEntry }{ .{ .bit = 1, .entry = .called_back }, .{ .bit = 2, .entry = .runtime_called_back } }) |one| {
            if (wanted & one.bit == 0) continue;
            const body = try checkedForeignBody(gpa, module, f, id, one.entry, sink) orelse {
                sound = false;
                continue;
            };
            errdefer body.deinit(gpa);
            try entries.append(gpa, .{ .id = id, .entry = one.entry, .body = body });
        }
    }

    if (!sound) {
        for (entries.items) |one| one.body.deinit(gpa);
        entries.deinit(gpa);
        return null;
    }
    return try entries.toOwnedSlice(gpa);
}

/// Builds the body of the entry about to be written for `mir` and holds it
/// to what the boundary requires. Null, with the defect reported, where it
/// breaks an obligation. The caller frees the body.
fn checkedForeignBody(gpa: std.mem.Allocator, module: *const Module, mir: *const Mir, id: FunctionId, entry: ForeignEntry, sink: *Sink) std.mem.Allocator.Error!?ForeignBody {
    const body = try ForeignBody.of(gpa, module, mir, entry);
    const why = body.broken(module, mir, entry) orelse return body;
    body.deinit(gpa);
    try sink.add(.{
        .severity = .err,
        .message = try std.fmt.allocPrint(sink.arena, "compiler defect: the C-callable entry of `{s}` is malformed: {s}", .{ module.nameOf(id), why }),
        .notes = &.{"the program was accepted; what the compiler generated for the boundary with C is wrong"},
    });
    return null;
}

/// The function type of a body's C-callable entry, as `func.constant` names it.
fn writeForeignEntryType(w: *std.Io.Writer, module: *const Module, mir: *const Mir) std.Io.Writer.Error!void {
    try w.writeAll("(");
    for (0..mir.param_count) |i| {
        if (i > 0) try w.writeAll(", ");
        try w.writeAll(if (module.arrivesByAddress(mir, i)) "!llvm.ptr" else foreignTypeOf(module, mir.locals[i]));
    }
    try w.writeAll(") -> ");
    if (mir.return_type == .unit or mir.return_type == .never) try w.writeAll("()") else try w.writeAll(foreignTypeOf(module, mir.return_type));
}

/// A C-callable entry to a body: the symbol the outside world links against
/// for an export, and the private entry C calls a callback through.
///
/// It takes the declared types' widths, widens each to the convention the body
/// was compiled for, calls it, and narrows the answer back. The narrowing
/// drops nothing: the body has already trapped if its result lies outside the
/// type it answers, so every bit above that width is a copy of the sign.
///
/// Always emitted, including where the two widths coincide and the conversions
/// are empty. A thunk elided when they happen to match would make the
/// published ABI a function of whether an optimisation fired, and the outside
/// world would be linking against whichever body the module happened to lower.
///
/// The body stays internal behind it, so a library has the shape a program
/// already has: bodies with every caller in hand, and a wrapper that is the one
/// symbol anything outside names.
fn emitForeignEntry(
    w: *std.Io.Writer,
    module: *const Module,
    mir: *const Mir,
    id: FunctionId,
    entry: ForeignEntry,
    sanitize: ?Sanitizer,
    body: ForeignBody,
    options: Options,
) std.Io.Writer.Error!void {
    const plan = ForeignPlan.of(module, mir, entry);
    // What the thunk itself answers: the declared type, or nothing where that
    // is Unit, because a C function returning void sets no register.
    const answers = plan.answers;

    // What the *body* answers, which is a separate question and asked of the
    // one routine every other site asks. A function answering Unit still
    // answers the module's width, so a thunk that inferred the callee's result
    // from its own would call it with the wrong arity -- and the verifier, not
    // the compiler, would be the one to say so.
    const callee_answers = resultTypeOf(module, id, mir.return_type);

    switch (entry) {
        .exported => |name| try w.print("  func.func @{s}(", .{name}),
        .called_back, .runtime_called_back => {
            try w.writeAll("  func.func private ");
            try writeDisplayedCalledBackName(w, module, id, entry == .runtime_called_back, options.display_names);
            try w.writeAll("(");
        },
    }
    for (0..mir.param_count) |i| {
        if (i > 0) try w.writeAll(", ");
        const by_address = module.arrivesByAddress(mir, i);
        const ty = if (by_address) "!llvm.ptr" else foreignTypeOf(module, mir.locals[i]);
        try w.print("%p{d}: {s}", .{ i, ty });
        if (!by_address) try writeForeignExtension(w, module, mir.locals[i]);
    }
    try w.writeAll(")");
    if (answers) {
        if (foreignExtension(module, mir.return_type)) |extension| {
            try w.print(" -> ({s} {s})", .{ foreignTypeOf(module, mir.return_type), extension });
        } else {
            try w.print(" -> {s}", .{foreignTypeOf(module, mir.return_type)});
        }
    }
    // A callback's entry is reached only through the address the program
    // hands C, so the object publishes no symbol for it, as for a body.
    const internal_linkage = entry != .exported and !options.compact;
    if (internal_linkage or sanitize != null or plan.never) {
        try w.writeAll(" attributes {");
        if (internal_linkage) try w.writeAll("llvm.linkage = #llvm.linkage<internal>");
        if (sanitize != null or plan.never) {
            if (internal_linkage) try w.writeAll(", ");
            try w.writeAll("passthrough = [");
            if (plan.never) try w.writeAll("\"noreturn\"");
            try writeSanitizeEntry(w, sanitize, plan.never);
            try w.writeAll("]");
        }
        try w.writeAll("}");
    }
    try w.writeAll(" {\n");

    // Written from the checked steps, one line or group of lines each.
    for (body.steps) |step| switch (step) {
        .enter => try writeForeignGuard(w, true),
        .leave => try writeForeignGuard(w, false),
        // A value narrower than the convention arrives narrow and is widened
        // the way a load of one is: what the bits mean is the declared type's
        // signedness, so an unsigned type widens with zeroes and a signed one
        // with its sign.
        .widen => |i| {
            const ty = mir.locals[i];
            try w.print("    %w{d} = arith.{s} %p{d} : {s} to {s}\n", .{
                i, widening(module, ty), i, foreignTypeOf(module, ty), int_type,
            });
        },
        // A float C hands over is canonicalised where it arrives, by value or
        // at the address of an `inout` parameter.
        .canonical_at => |i| {
            var tag_buffer: [32]u8 = undefined;
            const tag = std.fmt.bufPrint(&tag_buffer, "c{d}", .{i}) catch unreachable;
            var address_buffer: [32]u8 = undefined;
            const address = std.fmt.bufPrint(&address_buffer, "%p{d}", .{i}) catch unreachable;
            try writeCanonicalNanAt(w, module, mir.locals[i], address, tag, null);
        },
        .canonical_value => |i| {
            var tag_buffer: [32]u8 = undefined;
            const tag = std.fmt.bufPrint(&tag_buffer, "c{d}", .{i}) catch unreachable;
            const bits = floatBitsOf(module.representationOf(mir.locals[i]).computation).?;
            var buffers: [4][32]u8 = undefined;
            try writeCanonicalNan(w, .{
                .result = std.fmt.bufPrint(&buffers[0], "{s}c", .{tag}) catch unreachable,
                .raw = std.fmt.bufPrint(&buffers[1], "p{d}", .{i}) catch unreachable,
                .unordered = std.fmt.bufPrint(&buffers[2], "{s}u", .{tag}) catch unreachable,
                .quiet = std.fmt.bufPrint(&buffers[3], "{s}q", .{tag}) catch unreachable,
            }, bits, null);
        },
        .call => {
            if (callee_answers != null) {
                try w.writeAll("    %answer = func.call @");
            } else {
                try w.writeAll("    func.call @");
            }
            try writeDisplayedSymbol(w, module, id, options.display_names);
            try w.writeAll("(");
            for (body.arguments, 0..) |argument, i| {
                if (i > 0) try w.writeAll(", ");
                switch (argument) {
                    .widened => try w.print("%w{d}", .{i}),
                    .canonical => try w.print("%c{d}c", .{i}),
                    .as_given => try w.print("%p{d}", .{i}),
                }
            }
            try w.writeAll(") : (");
            for (0..mir.param_count) |i| {
                if (i > 0) try w.writeAll(", ");
                try w.writeAll(paramTypeOf(module, id, mir, i));
            }
            try w.writeAll(") -> ");
            if (callee_answers) |t| try w.print("{s}\n", .{t}) else try w.writeAll("()\n");
        },
        .narrow => try w.print("    %narrow = arith.trunci %answer : {s} to {s}\n", .{ int_type, foreignTypeOf(module, mir.return_type) }),
        .unreachable_ => try w.writeAll("    llvm.unreachable\n  }\n"),
        // A body that answers a width the thunk does not is answering Unit:
        // the value is bound and left, because nothing crosses.
        .return_nothing => try w.writeAll("    func.return\n  }\n"),
        .return_answer => try w.print("    func.return %answer : {s}\n  }}\n", .{foreignTypeOf(module, mir.return_type)}),
        .return_narrowed => try w.print("    func.return %narrow : {s}\n  }}\n", .{foreignTypeOf(module, mir.return_type)}),
    };
}

/// Both ends of inspection's externalization use the ordinary internal
/// convention, including widened scalar parameters and indirect results.
fn writeInternalSignature(w: *std.Io.Writer, module: *const Module, mir: *const Mir, id: FunctionId, named: bool, display_names: ?[]const ?[]const u8) std.Io.Writer.Error!void {
    try writeInternalSignatureAs(w, module, mir, id, named, display_names, null);
}

fn writeInternalSignatureAs(w: *std.Io.Writer, module: *const Module, mir: *const Mir, id: FunctionId, named: bool, display_names: ?[]const ?[]const u8, helper: ?BulkHelper) std.Io.Writer.Error!void {
    const indirect = module.returnsIndirectly(id);
    try w.writeAll("  func.func private @");
    if (helper) |derived| try writeDerivedSymbol(w, module, id, .{ .display_names = display_names }, derived) else try writeDisplayedSymbol(w, module, id, display_names);
    try w.writeAll("(");
    if (indirect) try w.writeAll(if (named) "%sret: !llvm.ptr" else "!llvm.ptr");
    for (0..mir.param_count) |i| {
        if (i > 0 or indirect) try w.writeAll(", ");
        if (named) try w.print("%a{d}: ", .{i});
        try w.writeAll(paramTypeOf(module, id, mir, i));
    }
    try w.writeAll(")");
    if (resultTypeOf(module, id, mir.return_type)) |t| {
        try w.print(" -> {s}", .{t});
    }
}

const EmissionSources = struct {
    table: *const FileTable,
    symbols: []const ?u32,
};

fn retainEmissionFile(gpa: std.mem.Allocator, table: *const FileTable, sink: *Sink, file: FileId, symbols: []?u32, order: *std.ArrayList(FileId)) std.mem.Allocator.Error!bool {
    if (file.index() >= table.count()) {
        try sink.add(.{ .severity = .err, .message = try std.fmt.allocPrint(sink.arena, "compiler defect: source file {d} is absent from the {d} available source files", .{ file.index(), table.count() }) });
        return false;
    }
    if (symbols[file.index()] == null) {
        symbols[file.index()] = @intCast(order.items.len);
        try order.append(gpa, file);
    }
    return true;
}

const BulkHelper = enum { fallback, stages };

fn writeDerivedSymbol(w: *std.Io.Writer, module: *const Module, id: FunctionId, options: Options, helper: BulkHelper) std.Io.Writer.Error!void {
    try w.writeByte('"');
    const display = if (options.display_names) |names| names[id.index()] else null;
    if (display) |name| {
        try writeMlirString(w, name);
    } else {
        const parts = primarySymbol(module, id);
        try writeMlirString(w, parts.prefix);
        try writeMlirString(w, parts.name);
    }
    try w.writeAll(switch (helper) {
        .fallback => ".bulk_fallback",
        .stages => ".bulk_stages",
    });
    try w.writeByte('"');
}

/// One policy for source bodies and every derived helper, including the large
/// private snapshot reached from a small fiber stack.
const DefinitionLinkage = enum { internal, external };

fn writeDefinitionAttributes(w: *std.Io.Writer, result: TypeId, options: Options, linkage: DefinitionLinkage) std.Io.Writer.Error!void {
    if (options.compact and options.sanitize == null) {
        if (result == .never) try w.writeAll(" attributes {passthrough = [\"noreturn\"]}");
        try w.writeAll(" {\n");
    } else {
        try w.print(" attributes {{llvm.linkage = #llvm.linkage<{s}>, passthrough = [", .{@tagName(linkage)});
        if (result == .never) try w.writeAll("\"noreturn\", ");
        try w.writeAll(probe_stack);
        try writeSanitizeEntry(w, options.sanitize, true);
        try w.writeAll("]} {\n");
    }
}

fn emitBulkWrapper(w: *std.Io.Writer, module: *const Module, f: *const Mir, id: FunctionId, options: Options, plan: @import("bulk.zig").Plan) std.Io.Writer.Error!void {
    const element = computationType(module.representationOf(plan.shape.element).computation);
    if (options.references) |r| {
        r.functions[plan.target.index()] = true;
        r.functions[plan.chain.leaf.index()] = true;
    }
    try writeInternalSignature(w, module, f, id, true, options.display_names);
    try writeDefinitionAttributes(w, f.return_type, options, .internal);
    try w.writeAll("    %bulk_function = func.constant @");
    try writeDisplayedSymbol(w, module, plan.target, options.display_names);
    try w.print(" : ({s}) -> {s}\n", .{ element, element });
    try w.print("    %bulk_pointer = builtin.unrealized_conversion_cast %bulk_function : ({s}) -> {s} to !llvm.ptr\n", .{ element, element });
    try w.writeAll("    %bulk_known = llvm.icmp \"eq\" %a1, %bulk_pointer : !llvm.ptr\n    cf.cond_br %bulk_known, ^bulk_fast, ^bulk_original\n  ^bulk_fast:\n    func.call @");
    try writeDerivedSymbol(w, module, id, options, .stages);
    try w.writeAll("(%sret, %a0) : (!llvm.ptr, !llvm.ptr) -> ()\n    func.return\n  ^bulk_original:\n    func.call @");
    try writeDerivedSymbol(w, module, id, options, .fallback);
    try w.writeAll("(%sret, %a0, %a1) : (!llvm.ptr, !llvm.ptr, !llvm.ptr) -> ()\n    func.return\n  }\n");
}

fn emitBulkStages(w: *std.Io.Writer, module: *const Module, f: *const Mir, id: FunctionId, map: *const SourceMap, path: []const u8, file_symbol: u32, options: Options, link_symbols: []const []const u8, plan: @import("bulk.zig").Plan, sources: ?*const EmissionSources) std.Io.Writer.Error!void {
    const element = computationType(module.representationOf(plan.shape.element).computation);
    const layout = module.layoutOf(f.return_type);
    var e: FunctionEmitter = .{ .w = w, .mir = f, .map = map, .path = path, .file_symbol = file_symbol, .sources = sources, .module = module, .indirect = true, .link_symbols = link_symbols, .options = options, .profile_function = id };
    const span = e.sourceAt(plan.shape.invocation);
    try w.writeAll("  func.func private @");
    try writeDerivedSymbol(w, module, id, options, .stages);
    try w.writeAll("(%sret: !llvm.ptr, %input: !llvm.ptr)");
    try writeDefinitionAttributes(w, .unit, options, .internal);
    try w.print("    %bulk_bytes = arith.constant {d} : i64\n    %bulk_workspace = llvm.alloca %bulk_bytes x i8 {{alignment = {d} : i64}} : (i64) -> !llvm.ptr\n", .{ layout.size, layout.alignment });
    // Caller input and output may overlap arbitrarily. Nothing outward is
    // published until all scalar stages on the fresh snapshot have completed.
    try w.writeAll("    \"llvm.intr.memcpy\"(%bulk_workspace, %input, %bulk_bytes) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> ()\n");
    const Counted = @import("loops.zig").Counted;
    const stages: Counted = .{ .id = plan.shape.invocation, .region = .at(0), .count = plan.chain.repetitions };
    const lanes: Counted = .{ .id = plan.shape.invocation, .region = .at(1), .count = plan.shape.lanes };
    try stages.begin(w);
    try lanes.begin(w);
    try w.writeAll("      %bulk_index = arith.index_cast ");
    try lanes.index(w);
    try w.writeAll(" : index to i64\n");
    try w.print("      %bulk_address = llvm.getelementptr %bulk_workspace[%bulk_index] : (!llvm.ptr, i64) -> !llvm.ptr, {s}\n      %bulk_value = llvm.load %bulk_address : !llvm.ptr -> {s}\n      %bulk_next = func.call @", .{ element, element });
    try writeDisplayedSymbol(w, module, plan.chain.leaf, options.display_names);
    try w.writeAll("(%bulk_value)");
    try @import("loops.zig").writeOrdinaryInlining(w);
    try w.print(" : ({s}) -> {s}", .{ element, element });
    try e.here(span);
    try w.print("      llvm.store %bulk_next, %bulk_address : {s}, !llvm.ptr\n", .{element});
    try lanes.end(w);
    try stages.end(w);
    try w.writeAll("    \"llvm.intr.memcpy\"(%sret, %bulk_workspace, %bulk_bytes) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> ()\n    func.return\n  }\n");
}

fn emitFunction(
    gpa: std.mem.Allocator,
    w: *std.Io.Writer,
    module: *const Module,
    f: *const Mir,
    map: *const SourceMap,
    path: []const u8,
    id: FunctionId,
    file_symbol: u32,
    options: Options,
    link_symbols: []const []const u8,
    sources: ?*const EmissionSources,
) (std.mem.Allocator.Error || std.Io.Writer.Error)!void {
    if (@import("boolean_reduce.zig").analyze(module, id)) |reduction| {
        try writeInternalSignatureAs(w, module, f, id, true, options.display_names, null);
        try writeDefinitionAttributes(w, f.return_type, options, .internal);
        try @import("boolean_reduce.zig").emit(w, reduction);
        try w.writeAll("  }\n");
        return;
    }
    if (options.region_index) |index| {
        var selections = index.of(id);
        var any = false;
        while (selections.next()) |selection| {
            any = true;
            try @import("lane_region_vector.zig").emitClones(gpa, w, module, selection);
        }
        if (any) {
            try emitFunctionBody(gpa, w, module, f, map, path, id, file_symbol, options, link_symbols, null, sources);
            return;
        }
    }
    if (options.bulk_plans) |plans| if (module.returnsIndirectly(id)) if (plans.get(id)) |plan| {
        try emitBulkWrapper(w, module, f, id, options, plan);
        try emitFunctionBody(gpa, w, module, f, map, path, id, file_symbol, options, link_symbols, .fallback, sources);
        try emitBulkStages(w, module, f, id, map, path, file_symbol, options, link_symbols, plan, sources);
        return;
    };
    try emitFunctionBody(gpa, w, module, f, map, path, id, file_symbol, options, link_symbols, null, sources);
}

fn emitFunctionBody(
    gpa: std.mem.Allocator,
    w: *std.Io.Writer,
    module: *const Module,
    mir: *const Mir,
    map: *const SourceMap,
    path: []const u8,
    id: FunctionId,
    file_symbol: u32,
    options: Options,
    /// The symbol each function is linked under, from `linkSymbols`.
    link_symbols: []const []const u8,
    helper: ?BulkHelper,
    sources: ?*const EmissionSources,
) (std.mem.Allocator.Error || std.Io.Writer.Error)!void {
    // An answer too wide for a register is written into storage the caller
    // owns, handed in as a leading pointer. Asked of the module because the
    // call sites ask the same routine, so the two sides cannot disagree.
    const indirect = module.returnsIndirectly(id);
    const array_destination = if (indirect and helper == null)
        if (options.region_index) |index| index.returned_arrays.get(id) else null
    else
        null;
    const returned_array = if (array_destination) |array| array.slot else null;
    const dead_initializer = if (array_destination) |array| array.initializer else null;
    const aggregate_slots = if (helper == null and returned_array == null)
        try @import("aggregate_slots.zig").analyze(gpa, module, mir)
    else
        null;
    defer if (aggregate_slots) |plan| plan.deinit(gpa);
    const borrowed_copy = if (helper == null and options.region_index != null)
        try @import("lane_region_vector.zig").borrowedCopy(gpa, module, id, options.region_index.?)
    else
        null;
    var structured = if (borrowed_copy == null) try @import("structured.zig").Plan.of(gpa, mir) else null;
    defer if (structured) |*plan| plan.deinit(gpa);
    const runtime_callbacks = try runtimeCallbacks(gpa, module, mir);
    defer gpa.free(runtime_callbacks);
    const float_observations = try @import("float_observations.zig").analyzeLocal(gpa, mir);
    defer if (float_observations) |observations| gpa.free(observations);
    var requested_calls: std.AutoHashMapUnmanaged(InstId, void) = .empty;
    defer requested_calls.deinit(gpa);
    for (mir.loop_calls) |member| try requested_calls.put(gpa, member.call, {});
    var e: FunctionEmitter = .{
        .w = w,
        .mir = mir,
        .map = map,
        .path = path,
        .file_symbol = file_symbol,
        .sources = sources,
        .module = module,
        .indirect = indirect,
        .returned_array = returned_array,
        .link_symbols = link_symbols,
        .runtime_callbacks = runtime_callbacks,
        .float_observations = float_observations,
        .requested_calls = requested_calls,
        .options = options,
        .profile_function = id,
        .dynamic_plan = if (options.region_index != null and options.region_index.?.first.contains(id)) null else if (options.bulk_plans) |plans| plans.getDynamic(id) else null,
    };
    try writeInternalSignatureAs(w, module, mir, id, true, options.display_names, helper);
    // Internal to LLVM, not only private to MLIR: `private` hides the symbol
    // from other modules' lookups but translates to external linkage, under
    // which the optimiser must keep every out-of-line body and assume callers
    // it cannot see -- a two-instruction function survives as a real call.
    // Internal linkage says the module in hand holds every caller.
    //
    // True of every body here, a library's included: what something outside
    // reaches is the thunk, and the thunk is in this module and references the
    // body. So a library has the shape a program has, and neither has a body
    // the optimiser must keep on the chance of a caller it cannot see.
    //
    // Every body probes its stack: a frame larger than a page touches each
    // page in turn as it grows, so no frame steps over the guard pages below
    // a thread's stack into memory beyond them, and an overflow faults in the
    // guard, where the runtime reports it.
    try writeDefinitionAttributes(w, mir.return_type, options, .internal);

    // The entry block, always first, because a function is entered at the block
    // its text begins with while `Mir` says which block that is. Every slot is
    // allocated here, where control certainly passes: allocating at each store
    // would allocate twice for a value written from two arms. Nothing in this
    // preamble carries a location: a slot or a spill serves the whole function
    // and claims no line of it.
    //
    // A slot is `llvm.alloca` rather than `memref.alloca`. What MIR says about
    // a local is a size and an alignment, and `memref` carries a layout map --
    // strides and offsets over a shaped buffer -- that nothing here has to say.
    // A dialect emitted for information the module does not carry is a dialect
    // earning nothing.
    for (0..mir.locals.len) |i| {
        const local = mir_mod.LocalId.at(@intCast(i));
        if (aggregate_slots) |plan| if (plan.aliases[i] != null) continue;
        if (returned_array == local) {
            try w.print("    %z{d} = arith.constant 0 : i64\n", .{i});
            try w.print("    %s{d} = llvm.getelementptr %sret[%z{d}] : (!llvm.ptr, i64) -> !llvm.ptr, i8\n", .{ i, i });
            continue;
        }
        const representation = module.slotRepresentationOf(mir, local);
        const extent = module.slotExtentOf(mir, local);
        const alignment = module.slotAlignmentOf(mir, local);
        const count: u32 = switch (representation) {
            .managed_address => 1,
            .storage => |storage| switch (storage) {
                .bytes => extent,
                else => 1,
            },
        };
        const element = switch (representation) {
            .managed_address => "!llvm.ptr",
            .storage => |storage| switch (storage) {
                .bytes => "i8",
                else => storageType(storage),
            },
        };
        try w.print("    %z{d} = arith.constant {d} : i64\n", .{ i, count });
        try w.print(
            "    %s{d} = llvm.alloca %z{d} x {s} {{alignment = {d} : i64}} : (i64) -> !llvm.ptr\n",
            .{ i, i, element, alignment },
        );
    }
    if (aggregate_slots) |plan| for (plan.aliases, 0..) |destination, source| {
        if (destination) |target| {
            try w.print("    %z{d} = arith.constant 0 : i64\n", .{source});
            try w.print("    %s{d} = llvm.getelementptr %s{d}[%z{d}] : (!llvm.ptr, i64) -> !llvm.ptr, i8\n", .{ source, target.index(), source });
        }
    };
    // A parameter arrives in a register and is written to its slot, so the
    // body reads it exactly as it reads any other binding. One arriving as an
    // address stores the address itself -- writing back through it is what the
    // address is for.
    for (0..mir.param_count) |i| {
        if (!module.arrivesByAddress(mir, i)) {
            const access: ScalarAccess = .{ .w = w, .n = i, .temp = "pw", .address = .{ .slot = i } };
            try access.store(module.representationOf(mir.locals[i]).storage, .{ .parameter = i }, "a scalar parameter");
        } else if (mir.slotRoleOf(.at(@intCast(i))) == .managed_address) {
            try w.print("    llvm.store %a{d}, %s{d} : !llvm.ptr, !llvm.ptr\n", .{ i, i });
        } else {
            // A sink aggregate is copied into the callee's own slot, so what
            // the body does with it cannot be seen by the caller. Storing the
            // address instead would share one value between them.
            try w.print("    %pl{d} = arith.constant {d} : {s}\n", .{
                i, module.layoutOfStorage(mir.slotStorageOf(.at(@intCast(i)))).size, int_type,
            });
            try w.print(
                "    \"llvm.intr.memcpy\"(%s{d}, %a{d}, %pl{d}) <{{isVolatile = false}}> : (!llvm.ptr, !llvm.ptr, {s}) -> ()\n",
                .{ i, i, i, int_type },
            );
        }
    }
    // Reachability follows the emitted graph: a forwarded aggregate call ends
    // its block before MIR's return join. The verifier's MIR reachability answers
    // a different question. A block nothing reaches is not printed: MLIR's
    // conversion driver walks only blocks
    // reachable from the entry, and a dead block's operations survive it
    // unconverted inside a converted function -- refused by the verifier the
    // pass runs afterwards. Sized by the function, as every per-function table
    // is.
    const reachable = try gpa.alloc(bool, mir.blockCount());
    defer gpa.free(reachable);
    @memset(reachable, false);
    var worklist: std.ArrayList(BlockId) = .empty;
    defer worklist.deinit(gpa);
    try worklist.append(gpa, mir.entry);
    reachable[mir.entry.index()] = true;
    var wi: usize = 0;
    while (wi < worklist.items.len) : (wi += 1) {
        const block = worklist.items[wi];
        if (e.tailReturn(block) != null) continue;
        const t = mir.terminatorOf(block);
        for (mir.successorsOf(t)) |successor| {
            const target = successor orelse continue;
            if (!reachable[target.index()]) {
                reachable[target.index()] = true;
                try worklist.append(gpa, target);
            }
        }
    }

    // Caller-owned storage for every answer too wide for a register, allocated
    // here where control certainly passes -- at the call site a loop would
    // grow the frame by one temporary per iteration.
    for (0..mir.blockCount()) |bi| {
        if (!reachable[bi]) continue;
        const block = BlockId.at(@intCast(bi));
        const tail = e.tailReturn(block);
        for (mir.instsOf(block)) |iid| {
            if (tail) |returned| if (returned.call == iid) continue;
            if (e.initializedSlot(iid) != null) continue;
            switch (mir.tagOf(iid)) {
                .call => if (!module.returnsIndirectly(mir.callOf(iid).func)) continue,
                .call_indirect => if (!module.indirectReturnsByAddress(mir, iid)) continue,
                else => continue,
            }
            const l = module.layoutOfStorage(mir.storageOf(iid));
            try w.print("    %rz{d} = arith.constant {d} : i64\n", .{ iid.index(), l.size });
            try w.print(
                "    %rs{d} = llvm.alloca %rz{d} x i8 {{alignment = {d} : i64}} : (i64) -> !llvm.ptr\n",
                .{ iid.index(), iid.index(), l.alignment },
            );
        }
    }
    try w.print("    cf.br ^b{d}\n", .{mir.entry.index()});

    for (0..mir.blockCount()) |i| {
        if (!reachable[i]) continue;
        const b = BlockId.at(@intCast(i));
        if (structured) |plan| if (plan.hides(b)) continue;
        const tail = e.tailReturn(b);
        e.return_call = if (tail) |returned| returned.call else .none;
        try w.print("  ^b{d}:\n", .{i});
        if (e.dynamic_plan) |plan| if (b == plan.candidate.walk.normal_exit) try e.dynamicStages(plan);
        const lanes_at_entry = if (options.region_index) |index| index.at(id, b) else null;
        const overwritten = if (lanes_at_entry) |selection| @import("lane_region_vector.zig").overwrittenEntryStore(mir, selection, b) else null;
        const instructions = mir.instsOf(b);
        for (instructions, 0..) |inst_id, position| {
            if (borrowed_copy) |plan| if (plan.direct and inst_id == plan.producer) {
                e.call_destination = try @import("lane_region_vector.zig").emitBorrowedDestination(gpa, &e, plan);
                try e.call(inst_id, false);
                e.call_destination = null;
                try w.print("    cf.br ^b{d}\n  ^private_result:\n", .{plan.exit.index()});
            };
            if (dead_initializer) |initializer| if (inst_id == initializer.call or inst_id == initializer.transfer) continue;
            if (overwritten == inst_id or redundantScaledCheck(mir, instructions, position)) continue;
            if (aggregate_slots) |plan| if (plan.transfers[inst_id.index()]) continue;
            if (e.dynamic_plan) |plan| {
                if (inst_id == plan.candidate.walk.callback) {
                    try e.dynamicCallback(plan);
                    continue;
                }
            }
            if (scaledEndGuard(mir, instructions, position)) |guard| {
                const span = e.sourceAt(inst_id);
                if (guard.first == inst_id) {
                    if (guard.storage) |storage|
                        try e.checkScaledStorage(guard, storage, span)
                    else
                        try e.checkScaledEnd(guard.index, guard.maximum_index, span);
                }
                try e.checkedIdentity(inst_id, mir.checkOf(inst_id).value, span);
            } else try e.inst(inst_id);
            if (tail) |returned| if (returned.call == inst_id) break;
        }
        if (structured) |plan| {
            const loop = plan.at(b);
            if (loop != .none) {
                try e.countedRegion(b, mir.index_loops[loop.index()]);
                continue;
            }
        }
        if (tail) |returned| {
            try w.writeAll("    func.return");
            try e.here(e.sourceAt(returned.exit));
            continue;
        }
        if (e.dynamic_plan) |plan| if (b == plan.candidate.walk.entry_predecessor) try e.dynamicGuard(plan);
        if (borrowed_copy) |plan| if (plan.entry == b) {
            try @import("lane_region_vector.zig").emitBorrowedCopy(gpa, w, plan);
            continue;
        };
        if (lanes_at_entry) |selection| try @import("lane_region_vector.zig").emitEntry(gpa, &e, selection, b);
        // Every block has one: `Mir.Builder.finish` refuses to produce a
        // function where one does not.
        const terminator = mir.terminatorOf(b);
        if (@import("loops.zig").matrixContractionUnroll(mir, b)) {
            try w.print("    llvm.br ^b{d} {{loop_annotation = #llvm.loop_annotation<unroll = <count = 2 : i32>>}}", .{mir.targetOf(terminator).index()});
            try e.here(e.sourceAt(terminator));
        } else {
            try e.inst(terminator);
        }
    }

    try w.writeAll("  }\n");
}

/// The element index and the checked byte extent prove that the scaled
/// offset and its end fit: for i < n, i * stride + stride <= n * stride.
/// Keep the verifier's raw-access witnesses in MIR. In emission, omit the
/// three implied checks only within the canonical same-block sequence.
fn redundantScaledCheck(mir: *const Mir, instructions: []const InstId, position: usize) bool {
    const id = instructions[position];
    if (mir.tagOf(id) != .check) return false;
    const check = mir.checkOf(id);
    const at: usize = switch (check.kind) {
        .overflow => switch (mir.tagOf(check.value)) {
            .mul => 5,
            .add => 8,
            else => return false,
        },
        .index_out_of_bounds => 10,
        else => return false,
    };
    if (position < at or instructions.len - (position - at) < 11) return false;
    const run = instructions[position - at ..][0..11];
    const tags = [_]mir_mod.Inst.Tag{ .cmp_lt, .check, .mul, .check, .mul, .check, .constant, .add, .check, .cmp_le, .check };
    for (run, tags) |instruction, tag| if (mir.tagOf(instruction) != tag) return false;

    for ([_]usize{ 1, 3, 5, 8, 10 }, [_]mir_mod.TrapKind{
        .index_out_of_bounds, .overflow, .overflow, .overflow, .index_out_of_bounds,
    }) |guard, kind| {
        const witness = mir.checkOf(run[guard]);
        const ty: TypeId = if (kind == .overflow) .u64 else .bool_;
        if (witness.kind != kind or witness.value != run[guard - 1] or
            mir.typeOf(run[guard]) != ty or mir.typeOf(witness.value) != ty) return false;
    }
    const index = address_bounds.unsignedLessOperands(mir, run[0]) orelse return false;
    const extent = mir.binaryOf(run[2]);
    const offset = mir.binaryOf(run[4]);
    if (extent.lhs != index.rhs or offset.lhs != index.lhs or extent.rhs != offset.rhs or
        mir.tagOf(extent.rhs) != .constant or mir.typeOf(extent.rhs) != .u64 or mir.typeOf(run[6]) != .u64 or
        mir.constantOf(extent.rhs) != mir.constantOf(run[6])) return false;
    const end = mir.binaryOf(run[7]);
    const fits = mir.binaryOf(run[9]);
    return end.lhs == run[4] and end.rhs == run[6] and fits.lhs == run[7] and fits.rhs == run[2];
}

/// A checked unsigned index * stride + width fits exactly when the index
/// is at most (max - width) / stride. The two original traps can share that
/// test when they have the same location and only pure operations intervene.
const ScaledEndGuard = struct {
    first: InstId,
    index: InstId,
    maximum_index: u64,
    storage: ?Storage = null,

    const Storage = struct { length: InstId, shift: u6 };
};

fn scaledEndGuard(mir: *const Mir, instructions: []const InstId, position: usize) ?ScaledEndGuard {
    const id = instructions[position];
    if (mir.tagOf(id) != .check) return null;
    const check = mir.checkOf(id);
    const distance: usize = switch (check.kind) {
        .overflow => switch (mir.tagOf(check.value)) {
            .mul => 0,
            .add => 3,
            else => return null,
        },
        .index_out_of_bounds => 5,
        else => return null,
    };
    if (position < distance or instructions.len - (position - distance) < 4) return null;
    const run = instructions[position - distance ..];
    const first, const width, const end, const last = run[0..4].*;
    if (mir.tagOf(first) != .check or mir.typeOf(first) != .u64 or
        mir.tagOf(width) != .constant or mir.typeOf(width) != .u64 or
        mir.tagOf(end) != .add or mir.typeOf(end) != .u64 or
        mir.tagOf(last) != .check or mir.typeOf(last) != .u64) return null;
    const product = mir.checkOf(first);
    const end_check = mir.checkOf(last);
    if (product.kind != .overflow or mir.tagOf(product.value) != .mul or mir.typeOf(product.value) != .u64 or
        end_check.kind != .overflow or end_check.value != end) return null;
    const sum = mir.binaryOf(end);
    if ((sum.lhs != product.value and sum.lhs != first) or sum.rhs != width) return null;
    const scale = mir.binaryOf(product.value);
    if (mir.typeOf(scale.lhs) != .u64 or mir.tagOf(scale.rhs) != .constant or mir.typeOf(scale.rhs) != .u64) return null;
    const stride = std.math.cast(u64, mir.constantOf(scale.rhs)) orelse return null;
    const size = std.math.cast(u64, mir.constantOf(width)) orelse return null;
    if (stride == 0 or !std.meta.eql(mir.instructionLocation(first), mir.instructionLocation(last))) return null;
    const storage = if (size == stride and std.math.isPowerOfTwo(stride)) scaledStorageBound(mir, run, @intCast(@ctz(stride))) else null;
    if (distance == 5 and storage == null) return null;
    return .{ .first = first, .index = scale.lhs, .maximum_index = (std.math.maxInt(u64) - size) / stride, .storage = storage };
}

fn scaledStorageBound(mir: *const Mir, run: []const InstId, shift: u6) ?ScaledEndGuard.Storage {
    if (run.len < 6) return null;
    const fits, const bounds = run[4..6].*;
    if (mir.tagOf(fits) != .cmp_le or mir.typeOf(fits) != .bool_ or
        mir.tagOf(bounds) != .check or mir.typeOf(bounds) != .bool_) return null;
    const check = mir.checkOf(bounds);
    if (check.kind != .index_out_of_bounds or check.value != fits or
        !std.meta.eql(mir.instructionLocation(run[0]), mir.instructionLocation(bounds))) return null;
    const compare = mir.binaryOf(fits);
    if ((compare.lhs != run[2] and compare.lhs != run[3]) or mir.typeOf(compare.rhs) != .u64) return null;
    // The length must already be defined when the earlier check is emitted.
    // MIR verifies that all other operands of the comparison precede it.
    for (run[0..4]) |later| if (compare.rhs == later) return null;
    return .{ .length = compare.rhs, .shift = shift };
}

/// Per-function emission state, named for the function because a module holds
/// nothing while it walks its functions.
/// One scalar moved between memory, at the width its storage representation
/// states, and a register, at the width computation uses. Every scalar load
/// and store goes through here: a narrow integer is truncated to its storage
/// width when stored and extended back by its signedness when loaded, a
/// Boolean is widened to a byte when stored and read back as whether that
/// byte is nonzero, and every other scalar is stored as it is computed.
///
/// What differs between the accesses is only how they name things: the
/// address and the stored value, the temporaries' prefix, and whether the
/// lines carry a source location.
const ScalarAccess = struct {
    w: *std.Io.Writer,
    /// The emitter whose values and locations the access names, or null for
    /// a function's prologue, which names its incoming parameters and writes
    /// no location.
    emitter: ?*FunctionEmitter = null,
    span: Span = .empty,
    /// The number the access's result and temporaries carry.
    n: usize,
    /// The prefix of the narrowed or widened temporary.
    temp: []const u8,
    /// The prefix of the zero a Boolean load compares its byte against.
    zero: []const u8 = "",
    /// An SSA name supplied by an enclosing region, with its leading '%'.
    name: ?[]const u8 = null,
    address: Operand,

    const Operand = union(enum) {
        /// An instruction's value, spelled as the emitter spells it, so an
        /// observation stays the alias of the address it observes.
        inst: InstId,
        slot: usize,
        /// A parameter as it arrives, before the prologue stores it.
        parameter: usize,
        /// The checked pointer a raw access computed.
        raw: usize,
    };

    fn operand(self: ScalarAccess, o: Operand) std.Io.Writer.Error!void {
        switch (o) {
            .inst => |id| try self.emitter.?.writeValue(id),
            .slot => |i| try self.w.print("%s{d}", .{i}),
            .parameter => |i| try self.w.print("%a{d}", .{i}),
            .raw => |i| try self.w.print("%ip{d}", .{i}),
        }
    }

    fn end(self: ScalarAccess) std.Io.Writer.Error!void {
        if (self.emitter) |emitter| try emitter.here(self.span) else try self.w.writeAll("\n");
    }

    /// Stores `value` at the address. Truncating needs no guard: a value
    /// reaching storage of this type has already passed a range check against
    /// its bounds, so the bits a narrow store drops are bits the checker
    /// proved were not there.
    fn store(self: ScalarAccess, storage: mir_mod.StorageRepresentation, value: Operand, what: []const u8) std.Io.Writer.Error!void {
        switch (storage) {
            .integer => |integer| if (integer.bits < 64) {
                const t = storageType(storage);
                try self.w.print("    %{s}{d} = arith.trunci ", .{ self.temp, self.n });
                try self.operand(value);
                try self.w.print(" : {s} to {s}", .{ int_type, t });
                try self.end();
                try self.w.print("    llvm.store %{s}{d}, ", .{ self.temp, self.n });
                try self.operand(self.address);
                try self.w.print(" : {s}, !llvm.ptr", .{t});
                try self.end();
            } else {
                try self.w.writeAll("    llvm.store ");
                try self.operand(value);
                try self.w.writeAll(", ");
                try self.operand(self.address);
                try self.w.print(" : {s}, !llvm.ptr", .{int_type});
                try self.end();
            },
            .boolean => {
                try self.w.print("    %{s}{d} = arith.extui ", .{ self.temp, self.n });
                try self.operand(value);
                try self.w.writeAll(" : i1 to i8");
                try self.end();
                try self.w.print("    llvm.store %{s}{d}, ", .{ self.temp, self.n });
                try self.operand(self.address);
                try self.w.writeAll(" : i8, !llvm.ptr");
                try self.end();
            },
            .float, .enum_tag, .unit, .code_pointer, .data_pointer => {
                try self.w.writeAll("    llvm.store ");
                try self.operand(value);
                try self.w.writeAll(", ");
                try self.operand(self.address);
                try self.w.print(" : {s}, !llvm.ptr", .{storageType(storage)});
                try self.end();
            },
            .bytes, .no_value, .invalid => std.debug.panic("compiler defect: {s} has {s} storage", .{
                what, @tagName(std.meta.activeTag(storage)),
            }),
        }
    }

    fn loadResult(self: ScalarAccess) std.Io.Writer.Error!void {
        if (self.name) |name|
            try self.w.print("    {s}", .{name})
        else
            try self.w.print("    %v{d}", .{self.n});
    }

    /// Loads the value at the address into the selected SSA destination.
    fn load(self: ScalarAccess, storage: mir_mod.StorageRepresentation, what: []const u8) std.Io.Writer.Error!void {
        switch (storage) {
            .integer => |integer| if (integer.bits < 64) {
                const t = storageType(storage);
                try self.w.print("    %{s}{d} = llvm.load ", .{ self.temp, self.n });
                try self.operand(self.address);
                try self.w.print(" : !llvm.ptr -> {s}", .{t});
                try self.end();
                try self.loadResult();
                try self.w.print(" = arith.{s} %{s}{d} : {s} to {s}", .{
                    if (integer.signedness == .signed) "extsi" else "extui", self.temp, self.n, t, int_type,
                });
                try self.end();
            } else {
                try self.loadResult();
                try self.w.writeAll(" = llvm.load ");
                try self.operand(self.address);
                try self.w.print(" : !llvm.ptr -> {s}", .{int_type});
                try self.end();
            },
            .boolean => {
                try self.w.print("    %{s}{d} = llvm.load ", .{ self.temp, self.n });
                try self.operand(self.address);
                try self.w.writeAll(" : !llvm.ptr -> i8");
                try self.end();
                try self.w.print("    %{s}{d} = arith.constant 0 : i8", .{ self.zero, self.n });
                try self.end();
                try self.loadResult();
                try self.w.print(" = arith.cmpi ne, %{s}{d}, %{s}{d} : i8", .{ self.temp, self.n, self.zero, self.n });
                try self.end();
            },
            .float, .enum_tag, .unit, .code_pointer, .data_pointer => {
                try self.loadResult();
                try self.w.writeAll(" = llvm.load ");
                try self.operand(self.address);
                try self.w.print(" : !llvm.ptr -> {s}", .{storageType(storage)});
                try self.end();
            },
            .bytes, .no_value, .invalid => std.debug.panic("compiler defect: {s} has {s} storage", .{
                what, @tagName(std.meta.activeTag(storage)),
            }),
        }
    }
};

/// Counts only fragments printed by this renderer, without retaining text or
/// creating another size model. A fragment line is bounded in spelling; the
/// meter needs only its first 256 bytes to classify definitions/SCF regions.
const DynamicMeter = struct {
    writer: std.Io.Writer = .{ .vtable = &.{ .drain = drain }, .buffer = &.{} },
    line: [256]u8 = undefined,
    used: usize = 0,
    work: @import("bulk.zig").CodeWork.Scaffold = .{},

    fn byte(self: *DynamicMeter, value: u8) void {
        if (value != '\n') {
            if (self.used < self.line.len) self.line[self.used] = value;
            self.used += 1;
            return;
        }
        const text = std.mem.trim(u8, self.line[0..@min(self.used, self.line.len)], " ");
        if (text.len != 0 and text[0] != '}') {
            self.work.instructions += 1;
            if (std.mem.indexOf(u8, text, " = ") != null) self.work.locals += 1;
            if (std.mem.indexOf(u8, text, "scf.if ") != null or std.mem.indexOf(u8, text, "scf.for ") != null) self.work.blocks += 1;
        } else if (std.mem.startsWith(u8, text, "} else {")) self.work.blocks += 1;
        self.used = 0;
    }

    fn drain(w: *std.Io.Writer, data: []const []const u8, splat: usize) std.Io.Writer.Error!usize {
        const self: *DynamicMeter = @alignCast(@fieldParentPtr("writer", w));
        var written: usize = 0;
        for (data[0 .. data.len - 1]) |slice| {
            for (slice) |value| self.byte(value);
            written += slice.len;
        }
        for (0..splat) |_| {
            for (data[data.len - 1]) |value| self.byte(value);
            written += data[data.len - 1].len;
        }
        return written;
    }
};

pub const DynamicTest = if (@import("builtin").is_test) struct {
    pub const measure = measureDynamicScaffold;
} else struct {};

fn measureDynamicScaffold(module: *const Module, plan: @import("bulk.zig").DynamicPlan) std.Io.Writer.Error!@import("bulk.zig").CodeWork.Scaffold {
    var meter: DynamicMeter = .{};
    var emitter: FunctionEmitter = .{
        .w = &meter.writer,
        .mir = module.functionOf(plan.candidate.walk.function),
        .map = undefined, // Locations disabled: the meter never queries source.
        .path = "",
        .module = module,
        .indirect = true,
        .link_symbols = &.{},
        .metering = true,
        .options = .{ .locations = false },
    };
    try emitter.dynamicGuard(plan);
    try emitter.dynamicCallback(plan);
    try emitter.dynamicStages(plan);
    std.debug.assert(meter.used == 0);
    return meter.work;
}

const FunctionEmitter = struct {
    w: *std.Io.Writer,
    mir: *const Mir,
    map: *const SourceMap,
    /// The path of the file this function came from, spelled into every
    /// operation's location.
    path: []const u8,
    file_symbol: u32 = 0,
    sources: ?*const EmissionSources = null,
    active_source: FileId = .none,
    profile_function: FunctionId = .none,
    module: *const Module,
    /// Whether this function writes its answer through a caller-owned pointer
    /// rather than returning it.
    indirect: bool,
    /// The symbol each function it calls or takes the address of is linked
    /// under, by `FunctionId`, from `linkSymbols`.
    link_symbols: []const []const u8,
    /// Which of this function's callback addresses the runtime alone
    /// receives, from `runtimeCallbacks`.
    runtime_callbacks: []const bool = &.{},
    float_observations: ?[]const floating.Observation = null,
    /// Borrowed function-local index, allocated only for retained loop calls.
    /// Exact producer-selected unary value calls; never a callee attribute.
    requested_calls: std.AutoHashMapUnmanaged(InstId, void) = .empty,
    options: Options = .{},
    dynamic_plan: ?@import("bulk.zig").DynamicPlan = null,
    metering: bool = false,
    /// The terminal call writes directly to this function's caller-owned result.
    return_call: InstId = .none,
    returned_array: ?mir_mod.LocalId = null,
    call_destination: ?[]const u8 = null,
    /// Names the temporaries a check expands into, and the trap blocks it
    /// branches to. Per function, so two functions' checks cannot collide.
    next: u32 = 0,
    /// Expanded operations and trap arguments share their instruction's span.
    last_position: ?struct { offset: u32, at: source_mod.LineCol } = null,

    fn sourceFile(self: *const FunctionEmitter) FileId {
        return if (self.active_source == .none) self.mir.file else self.active_source;
    }

    /// Generic emission clients select the same authored instruction context
    /// before expanding it. All maps/file symbols were validated and prepared.
    pub fn sourceAt(self: *FunctionEmitter, instruction: InstId) Span {
        const at = self.mir.instructionLocation(instruction);
        if (at.file != self.sourceFile()) {
            const sources = self.sources orelse @panic("compiler defect: authored instruction has no emission source context");
            self.map = sources.table.mapOf(at.file);
            self.path = sources.table.get(at.file).path;
            self.file_symbol = sources.symbols[at.file.index()].?;
            self.active_source = at.file;
            self.last_position = null;
        }
        return at.span;
    }

    /// Keep authored and numerical-library boundaries. Scalar accessors,
    /// iterator steps and allocation helpers called inside a hot loop can
    /// otherwise crowd millions of trivial events ahead of actual GPU work.
    fn profileCallSite(self: *const FunctionEmitter, callee: FunctionId, external: bool) bool {
        // Explicit callee selection enables narrow library investigations
        // without tracing every scalar access in a numerical loop.
        const name = self.module.nameOf(callee);
        for (self.options.profile.?.include_calls) |filter| {
            if (std.mem.indexOf(u8, name, filter) != null) return true;
        }
        if (external) return std.mem.startsWith(u8, name, "linea_gpu_");
        const sources = self.sources orelse return false;
        const file = self.module.functions[callee.index()].file;
        if (file == .none) return false;
        const path = sources.table.get(file).path;
        const authored_caller = !std.mem.startsWith(u8, self.path, "std/");
        const authored_callee = !std.mem.startsWith(u8, path, "std/");
        const gpu_callee = std.mem.startsWith(u8, path, "std/gpu/");
        const tensor_callee = std.mem.startsWith(u8, path, "std/tensor/");
        const nn_callee = std.mem.startsWith(u8, path, "std/nn/");
        return (authored_caller and (authored_callee or gpu_callee or tensor_callee or nn_callee)) or
            (std.mem.startsWith(u8, self.path, "std/gpu/") and gpu_callee);
    }

    fn callsiteInlining(self: *const FunctionEmitter, id: InstId) std.Io.Writer.Error!void {
        if (self.requested_calls.contains(id)) try @import("loops.zig").writeOrdinaryInlining(self.w);
    }

    fn dynamicSymbol(self: *FunctionEmitter, id: FunctionId) std.Io.Writer.Error!void {
        if (self.metering) return self.w.writeAll("measured");
        if (self.options.references) |references| references.functions[id.index()] = true;
        try writeDisplayedCallee(self.w, self.module, self.link_symbols, id, self.options.display_names);
    }

    fn dynamicGuard(self: *FunctionEmitter, plan: @import("bulk.zig").DynamicPlan) std.Io.Writer.Error!void {
        const c = plan.candidate;
        const w = self.w;
        const fields = [_]struct { name: []const u8, local: mir_mod.LocalId, offset: u32 }{
            .{ .name = "input", .local = c.walk.cursor, .offset = c.cursor.base.byte_offset },
            .{ .name = "input_bytes", .local = c.walk.cursor, .offset = c.cursor.byte_extent.byte_offset },
            .{ .name = "current", .local = c.walk.cursor, .offset = c.cursor.current.byte_offset },
            .{ .name = "end", .local = c.walk.cursor, .offset = c.cursor.end.byte_offset },
            .{ .name = "output", .local = c.walk.result, .offset = c.append.base.byte_offset },
            .{ .name = "output_bytes", .local = c.walk.result, .offset = c.append.byte_extent.byte_offset },
            .{ .name = "prefix", .local = c.walk.result, .offset = c.append.prefix.byte_offset },
        };
        for (fields) |field| try w.print("    %db_{s}_at = llvm.getelementptr %s{d}[{d}] : (!llvm.ptr) -> !llvm.ptr, i8\n    %db_{s} = llvm.load %db_{s}_at : !llvm.ptr -> i64\n", .{ field.name, field.local.index(), field.offset, field.name, field.name });
        try w.writeAll("    %db_zero = arith.constant 0 : i64\n");
        try w.print("    %db_stride = arith.constant {d} : i64\n    %db_limit = arith.constant {d} : i64\n", .{ self.module.layoutOf(c.append.element).size, @as(u64, std.math.maxInt(i32)) / self.module.layoutOf(c.append.element).size });
        try w.writeAll("    %db_count = arith.addi ");
        try self.writeValue(c.walk.count);
        try w.writeAll(", %db_zero : i64\n    %db_bytes = arith.muli %db_count, %db_stride : i64\n    %db_input_end = arith.addi %db_input, %db_bytes : i64\n    %db_output_end = arith.addi %db_output, %db_bytes : i64\n");
        const comparisons = [_]struct { name: []const u8, predicate: []const u8, lhs: []const u8, rhs: []const u8 }{
            .{ .name = "nonempty", .predicate = "ugt", .lhs = "count", .rhs = "zero" },
            .{ .name = "portable", .predicate = "ule", .lhs = "count", .rhs = "limit" },
            .{ .name = "at_start", .predicate = "eq", .lhs = "current", .rhs = "zero" },
            .{ .name = "at_end", .predicate = "eq", .lhs = "end", .rhs = "count" },
            .{ .name = "uninitialized", .predicate = "eq", .lhs = "prefix", .rhs = "zero" },
            .{ .name = "input_fits", .predicate = "uge", .lhs = "input_bytes", .rhs = "bytes" },
            .{ .name = "output_fits", .predicate = "uge", .lhs = "output_bytes", .rhs = "bytes" },
            .{ .name = "input_present", .predicate = "ne", .lhs = "input", .rhs = "zero" },
            .{ .name = "output_present", .predicate = "ne", .lhs = "output", .rhs = "zero" },
            .{ .name = "input_nowrap", .predicate = "uge", .lhs = "input_end", .rhs = "input" },
            .{ .name = "output_nowrap", .predicate = "uge", .lhs = "output_end", .rhs = "output" },
        };
        for (comparisons) |condition| try w.print("    %db_{s} = arith.cmpi {s}, %db_{s}, %db_{s} : i64\n", .{ condition.name, condition.predicate, condition.lhs, condition.rhs });
        try w.writeAll("    %db_left = arith.cmpi ule, %db_input_end, %db_output : i64\n    %db_right = arith.cmpi ule, %db_output_end, %db_input : i64\n    %db_disjoint = arith.ori %db_left, %db_right : i1\n");
        if (self.mir.tagOf(c.walk.callback) == .call_indirect) {
            const element = computationType(self.module.representationOf(c.append.element).computation);
            try w.writeAll("    %db_function = func.constant @");
            try self.dynamicSymbol(c.target);
            try w.print(" : ({s}) -> {s}\n    %db_function_pointer = builtin.unrealized_conversion_cast %db_function : ({s}) -> {s} to !llvm.ptr\n    %db_known = llvm.icmp \"eq\" %a1, %db_function_pointer : !llvm.ptr\n", .{ element, element, element, element });
            try w.writeAll("    %db_join0 = arith.andi %db_known, %db_disjoint : i1\n");
        }
        // A direct canonical callee is already the certified target; its
        // identity needs no literal true or redundant conjunction. Both paths
        // retain every extent, initialization and disjointness predicate.
        for (comparisons, 0..) |condition, ordinal| {
            if (ordinal + 1 == comparisons.len)
                try w.writeAll("    %db_fast = arith.andi ")
            else
                try w.print("    %db_join{d} = arith.andi ", .{ordinal + 1});
            if (ordinal == 0 and self.mir.tagOf(c.walk.callback) == .call)
                try w.writeAll("%db_disjoint")
            else
                try w.print("%db_join{d}", .{ordinal});
            try w.print(", %db_{s} : i1\n", .{condition.name});
        }
    }

    fn dynamicCallback(self: *FunctionEmitter, plan: @import("bulk.zig").DynamicPlan) std.Io.Writer.Error!void {
        const c = plan.candidate;
        const element = computationType(self.module.representationOf(c.append.element).computation);
        try self.w.print("    %db_value = scf.if %db_fast -> ({s}) {{\n      scf.yield ", .{element});
        try self.writeValue(c.walk.callback_argument);
        try self.w.print(" : {s}\n    }} else {{\n      %db_original = ", .{element});
        if (self.mir.tagOf(c.walk.callback) == .call) {
            try self.w.writeAll("func.call @");
            try self.dynamicSymbol(c.target);
        } else {
            try self.w.writeAll("llvm.call ");
            try self.writeValue(self.mir.indirectCallOf(c.walk.callback).callee);
        }
        try self.w.writeByte('(');
        try self.writeValue(c.walk.callback_argument);
        try self.w.writeAll(")");
        try self.callsiteInlining(c.walk.callback);
        try self.w.writeAll(" : ");
        if (self.mir.tagOf(c.walk.callback) == .call_indirect) try self.w.writeAll("!llvm.ptr, ");
        try self.w.print("({s}) -> {s}", .{ element, element });
        try self.here(if (self.options.locations) self.sourceAt(c.walk.callback) else Span.empty);
        try self.w.print("      scf.yield %db_original : {s}\n    }}\n", .{element});
    }

    fn dynamicStages(self: *FunctionEmitter, plan: @import("bulk.zig").DynamicPlan) std.Io.Writer.Error!void {
        const c = plan.candidate;
        const element = computationType(self.module.representationOf(c.append.element).computation);
        const Counted = @import("loops.zig").Counted;
        const stages: Counted = .{ .id = c.walk.callback, .region = .at(2), .count = plan.chain.repetitions };
        const lanes: Counted = .{ .id = c.walk.callback, .region = .at(3), .count = 0, .runtime_count = "%db_count" };
        try self.w.writeAll("    scf.if %db_fast {\n    %db_output_pointer = llvm.inttoptr %db_output : i64 to !llvm.ptr\n");
        try stages.begin(self.w);
        try lanes.begin(self.w);
        try self.w.writeAll("      %db_index = arith.index_cast ");
        try lanes.index(self.w);
        try self.w.writeAll(" : index to i64\n");
        try self.w.print("      %db_address = llvm.getelementptr %db_output_pointer[%db_index] : (!llvm.ptr, i64) -> !llvm.ptr, {s}\n      %db_previous = llvm.load %db_address : !llvm.ptr -> {s}\n      %db_next = func.call @", .{ element, element });
        try self.dynamicSymbol(plan.chain.leaf);
        try self.w.writeAll("(%db_previous)");
        try @import("loops.zig").writeOrdinaryInlining(self.w);
        try self.w.print(" : ({s}) -> {s}", .{ element, element });
        try self.here(if (self.options.locations) self.sourceAt(c.walk.callback) else Span.empty);
        try self.w.print("      llvm.store %db_next, %db_address : {s}, !llvm.ptr\n", .{element});
        try lanes.end(self.w);
        try stages.end(self.w);
        // Spell the stage-if terminator explicitly so the same-renderer
        // accounting also charges the operation MLIR otherwise inserts.
        try self.w.writeAll("      scf.yield\n    }\n");
    }

    fn migrationGuard(self: *FunctionEmitter, signature: runtime_symbols.Signature) std.Io.Writer.Error!void {
        if (self.options.references) |r| if (needsMigrationGuard(signature)) {
            r.restrict = true;
        };
        try writeMigrationGuard(self.w, signature);
    }

    fn foreignGuard(self: *FunctionEmitter, enter: bool) std.Io.Writer.Error!void {
        if (self.options.references) |r| {
            if (enter) r.enter = true else r.leave = true;
        }
        try writeForeignGuard(self.w, enter);
    }

    const TailReturn = struct { call: InstId, exit: InstId };

    /// Lowering records this only for slots an initializer cannot name.
    /// The verifier checks the transfer. Keep separate result storage when
    /// the call uses a foreign convention.
    fn initializedSlot(self: *const FunctionEmitter, id: InstId) ?mir_mod.LocalId {
        const mir = self.mir;
        if (mir.tagOf(id) != .call) return null;
        const called = mir.callOf(id);
        if (called.initializes == .none or
            self.module.isExternal(called.func) or !self.module.returnsIndirectly(called.func)) return null;
        const ty = self.module.functionOf(called.func).return_type;
        if (mir.typeOf(id) != ty) return null;
        return mir.callInitializationSlot(id);
    }

    /// Only a final call, optionally copied into an owned slot before an empty
    /// return join, can share the return destination. The destination itself
    /// is never exposed to Linea code: ordinary callers allocate fresh result
    /// storage, and forwarding carries that same storage through terminal calls.
    /// No argument, mutation, disposal or later read is moved across the call.
    /// Inspecting at most two trailing instructions and one join is O(1).
    fn tailReturn(self: *const FunctionEmitter, block: BlockId) ?TailReturn {
        if (!self.indirect) return null;
        const mir = self.mir;
        const body = mir.instsOf(block);
        if (body.len == 0) return null;
        var exit = mir.terminatorOf(block);
        if (mir.tagOf(exit) == .jump) {
            const join = mir.targetOf(exit);
            const joined = mir.instsOf(join);
            if (joined.len > 1 or (joined.len == 1 and mir.tagOf(joined[0]) != .addr_of)) return null;
            exit = mir.terminatorOf(join);
        }
        if (mir.tagOf(exit) != .ret) return null;
        const returned = mir.unaryOf(exit);
        var answer = body[body.len - 1];
        if (mir.tagOf(answer) == .copy_value or mir.tagOf(answer) == .move_value) {
            if (body.len < 2 or mir.typeOf(answer) != mir.return_type) return null;
            const copy = mir.binaryOf(answer);
            answer = body[body.len - 2];
            if (copy.rhs != answer or mir.tagOf(copy.lhs) != .addr_of or mir.tagOf(returned) != .addr_of) return null;
            const local = mir.localOf(copy.lhs);
            if (mir.localOf(returned) != local or mir.slotRoleOf(local) != .value or mir.locals[local.index()] != mir.return_type) return null;
        } else if (returned != answer) return null;
        if (mir.tagOf(answer) != .call or mir.typeOf(answer) != mir.return_type) return null;
        const target = mir.callOf(answer).func;
        if (self.module.isExternal(target) or !self.module.returnsIndirectly(target)) return null;
        if (self.module.functionOf(target).return_type != mir.return_type) return null;
        return .{ .call = answer, .exit = exit };
    }

    fn position(self: *FunctionEmitter, span: Span) source_mod.LineCol {
        if (self.last_position) |last| if (last.offset == span.start) return last.at;
        const at = self.map.lineCol(span.start);
        self.last_position = .{ .offset = span.start, .at = at };
        return at;
    }

    fn fresh(self: *FunctionEmitter) u32 {
        self.next += 1;
        return self.next;
    }

    /// Ends an operation with the source location of the instruction it
    /// renders. What is threaded here is what MIR already holds -- a span per
    /// instruction -- and threading it while the emitter is written is the
    /// mechanism owed to debug information: a location added after the fact
    /// means revisiting every operation this file prints. An expansion's every
    /// operation carries its instruction's location, because the expansion is
    /// that instruction, spelled out.
    fn here(self: *FunctionEmitter, span: Span) std.Io.Writer.Error!void {
        if (!self.options.locations) return self.w.writeByte('\n');
        const at = self.position(span);
        try self.w.writeAll(" loc(\"");
        try writeMlirString(self.w, self.path);
        try self.w.print("\":{d}:{d})\n", .{ at.line, at.column });
    }

    /// The original witness proves a private counter initialized to zero and
    /// advanced by one. The structured plan separately proves a closed,
    /// single-block region and a portable index bound. Preserve every body
    /// operation and counter write; only the CFG's loop control is replaced.
    fn countedRegion(self: *FunctionEmitter, preheader: BlockId, loop: mir_mod.IndexLoop) std.Io.Writer.Error!void {
        const schedule: @import("loops.zig").Counted = .{
            .id = loop.position,
            .count = @intCast(self.mir.constantOf(loop.limit)),
        };
        try schedule.begin(self.w);
        try self.w.print("      %v{d} = arith.index_cast ", .{loop.position.index()});
        try schedule.index(self.w);
        try self.w.writeAll(" : index to i64");
        try self.here(self.sourceAt(loop.position));
        for ([_]BlockId{ loop.header, loop.body }, [_]usize{ 1, 0 }) |block, first| {
            const instructions = self.mir.instsOf(block)[first..];
            for (instructions, 0..) |id, ordinal| {
                if (!redundantScaledCheck(self.mir, instructions, ordinal)) try self.inst(id);
            }
        }
        try schedule.end(self.w);
        try self.w.print("    cf.br ^b{d}", .{loop.exit.index()});
        try self.here(self.sourceAt(self.mir.terminatorOf(preheader)));
    }

    pub fn loadLoopUniform(self: *FunctionEmitter, id: InstId, local: mir_mod.LocalId, name: []const u8) std.Io.Writer.Error!void {
        const storage = self.module.slotRepresentationOf(self.mir, local).storage;
        const access: ScalarAccess = .{ .w = self.w, .n = id.index(), .temp = "uniform_word", .zero = "uniform_zero", .name = name, .address = .{ .slot = local.index() } };
        try access.load(storage, "a uniform loop input");
    }

    /// The packet loop advances only the private UInt64 control slot. The
    /// original header and scalar body remain the exact remainder execution.
    pub fn storeLoopCounter(self: *FunctionEmitter, local: mir_mod.LocalId, value: []const u8) std.Io.Writer.Error!void {
        std.debug.assert(self.mir.locals[local.index()] == .u64 and self.mir.slotRoleOf(local) == .value);
        try self.w.print("    llvm.store {s}, %s{d} : i64, !llvm.ptr\n", .{ value, local.index() });
    }

    pub fn storeLoopState(self: *FunctionEmitter, state: @import("lane_induction.zig").State, header: mir_mod.BlockId, value: []const u8) std.Io.Writer.Error!void {
        const n = header.index();
        try self.w.print("    %resume{d}_offset = arith.constant {d} : i64\n", .{ n, state.offset });
        try self.w.print("    %resume{d}_pointer = llvm.getelementptr %s{d}[%resume{d}_offset] : (!llvm.ptr, i64) -> !llvm.ptr, i8\n", .{ n, state.local.index(), n });
        try self.w.print("    llvm.store {s}, %resume{d}_pointer {{alignment = 1 : i64}} : i64, !llvm.ptr\n", .{ value, n });
    }

    pub fn writeValue(self: *FunctionEmitter, id: InstId) std.Io.Writer.Error!void {
        if (self.dynamic_plan) |plan| if (id == plan.candidate.walk.callback) return self.w.writeAll("%db_value");
        switch (self.mir.tagOf(id)) {
            .borrow, .observe => return self.writeValue(self.mir.unaryOf(id)),
            else => {},
        }
        if (self.mir.resultRoleOf(id) == .managed_address) switch (self.mir.tagOf(id)) {
            .addr_of => return self.w.print("%s{d}", .{self.mir.localOf(id).index()}),
            .field_addr => if (self.zeroOffsetBase(id)) |base| return self.writeValue(base),
            .call => if (self.module.returnsIndirectly(self.mir.callOf(id).func)) {
                if (self.initializedSlot(id)) |slot| return self.w.print("%s{d}", .{slot.index()});
                return self.w.print("%rs{d}", .{id.index()});
            },
            .call_indirect => if (self.module.indirectReturnsByAddress(self.mir, id))
                return self.w.print("%rs{d}", .{id.index()}),
            .load_indirect => return self.writeValue(self.mir.unaryOf(id)),
            else => {},
        };
        try self.w.print("%v{d}", .{id.index()});
    }

    fn zeroOffsetBase(self: *const FunctionEmitter, id: InstId) ?InstId {
        const p = self.mir.binaryOf(id);
        if (self.mir.tagOf(p.rhs) != .constant or self.mir.constantOf(p.rhs) != 0) return null;
        return p.lhs;
    }

    fn inst(self: *FunctionEmitter, id: InstId) std.Io.Writer.Error!void {
        const mir = self.mir;
        const span = self.sourceAt(id);
        switch (mir.tagOf(id)) {
            .constant => {
                const computation = self.module.representationOf(mir.typeOf(id)).computation;
                if (floatBitsOf(computation)) |width| {
                    // Spelled as the bits rather than as a decimal, because the
                    // bits are exact and a decimal is a rounding of them.
                    const bits = floatConstantBits(mir.floatConstantOf(id), width);
                    try self.w.print("    %v{d} = arith.constant 0x{X} : {s}", .{ id.index(), bits, floatType(width) });
                    try self.here(span);
                } else {
                    // The word holding the same bits: a `UInt64` above the
                    // signed maximum is spelled as its signed reading, which
                    // is the one spelling of that bit pattern an `i64`
                    // constant accepts.
                    const word: i64 = @truncate(mir.constantOf(id));
                    try self.w.print("    %v{d} = arith.constant {d} : {s}", .{
                        id.index(), word, computationType(computation),
                    });
                    try self.here(span);
                }
            },

            .store => {
                const s = mir.storeOf(id);
                const access: ScalarAccess = .{ .w = self.w, .emitter = self, .span = span, .n = id.index(), .temp = "sw", .address = .{ .slot = s.local.index() } };
                try access.store(self.module.slotRepresentationOf(mir, s.local).storage, .{ .inst = s.value }, "a named store");
            },
            .load => {
                const local = mir.localOf(id);
                switch (self.module.slotRepresentationOf(mir, local)) {
                    .managed_address => {
                        try self.w.print("    %v{d} = llvm.load %s{d} : !llvm.ptr -> !llvm.ptr", .{ id.index(), local.index() });
                        try self.here(span);
                    },
                    .storage => |storage| {
                        const access: ScalarAccess = .{ .w = self.w, .emitter = self, .span = span, .n = id.index(), .temp = "lw", .zero = "lz", .address = .{ .slot = local.index() } };
                        try access.load(storage, "a named load");
                    },
                }
            },

            .bit_and => try self.binaryArith(id, "andi", ""),
            .bit_or => try self.binaryArith(id, "ori", ""),
            .bit_xor => try self.binaryArith(id, "xori", ""),
            .shift_left, .shift_right => {
                const pair = self.mir.binaryOf(id);
                const Value = @import("lane_vector.zig").Value;
                const ty = self.mir.typeOf(id);
                const result = Value.named("%v{d}", .{id.index()}, ty, .uniform);
                const left = Value.named("%v{d}", .{pair.lhs.index()}, ty, .uniform);
                const right = Value.named("%v{d}", .{pair.rhs.index()}, ty, .uniform);
                try @import("lane_vector.zig").writeShift(self.w, self.mir.tagOf(id), ty, .scalar, computationType(self.computationOf(id)), result.text(), left.text(), right.text());
            },
            .add => try self.binaryArith(id, "addi", "addf"),
            .sub => try self.binaryArith(id, "subi", "subf"),
            .mul => try self.multiply(id),
            .div, .rem => try self.division(id),
            .neg => {
                const n = id.index();
                const v = mir.unaryOf(id);
                switch (self.computationOf(id)) {
                    .float => |bits| {
                        try self.w.print("    %v{d} = arith.negf %v{d} : {s}", .{ n, v.index(), floatType(bits) });
                        try self.here(span);
                    },
                    .integer => {
                        // The dialect spells no integer negation, so it is
                        // written as the subtraction it is.
                        try self.w.print("    %nz{d} = arith.constant 0 : {s}", .{ n, int_type });
                        try self.here(span);
                        try self.w.print("    %v{d} = arith.subi %nz{d}, %v{d} : {s}", .{ n, n, v.index(), int_type });
                        try self.here(span);
                    },
                    else => |representation| std.debug.panic("compiler defect: cannot negate {s}", .{
                        @tagName(std.meta.activeTag(representation)),
                    }),
                }
            },

            .cmp_eq, .cmp_ne, .cmp_lt, .cmp_le, .cmp_gt, .cmp_ge => try self.comparison(id),

            .check => try self.check(id),

            .jump => {
                try self.w.print("    cf.br ^b{d}", .{mir.targetOf(id).index()});
                try self.here(span);
            },

            .branch => {
                const b = mir.branchOf(id);
                try self.w.print("    cf.cond_br %v{d}, ^b{d}, ^b{d}", .{
                    b.cond.index(), b.then_block.index(), b.else_block.index(),
                });
                try self.here(span);
            },

            .trap => {
                const n = self.fresh();
                const trap = mir.trapOf(id);
                if (trap.kind == .panic) {
                    try self.panicAndStop(n, trap.message, trap.location, span);
                } else {
                    try self.trapAndStop(n, trap.kind, span);
                }
            },

            // Restore the checked value's storage width at this conversion
            // boundary so the backend retains its integer range. Arithmetic
            // still uses widened values before its overflow checks.
            .int_to_float => {
                const v = mir.unaryOf(id);
                const storage = self.module.representationOf(mir.typeOf(v)).storage;
                const integer = switch (storage) {
                    .integer => |integer| integer,
                    else => std.debug.panic("compiler defect: a non-integer reaches integer-to-float conversion", .{}),
                };
                const from = storageType(storage);
                const to = computationType(self.computationOf(id));
                const operation = if (integer.signedness == .signed) "sitofp" else "uitofp";
                if (integer.bits < 64) {
                    try self.w.print("    %fw{d} = arith.trunci %v{d} : {s} to {s}", .{ id.index(), v.index(), int_type, from });
                    try self.here(span);
                    try self.w.print("    %v{d} = arith.{s} %fw{d} : {s} to {s}", .{ id.index(), operation, id.index(), from, to });
                } else {
                    try self.w.print("    %v{d} = arith.{s} %v{d} : {s} to {s}", .{ id.index(), operation, v.index(), from, to });
                }
                try self.here(span);
            },
            .float_to_int => try self.floatToInt(id),
            // Neither carries a fast-math flag: widening is exact, and
            // narrowing rounds to nearest with ties to even.
            .float_extend, .float_truncate => {
                const v = mir.unaryOf(id);
                const canonicalize = self.canonicalizesArithmetic(id);
                try self.w.print("    %{s}{d} = arith.{s} %v{d} : {s} to {s}", .{
                    if (canonicalize) "nr" else "v",
                    id.index(),
                    if (mir.tagOf(id) == .float_extend) "extf" else "truncf",
                    v.index(),
                    computationType(self.module.representationOf(mir.typeOf(v)).computation),
                    computationType(self.computationOf(id)),
                });
                try self.here(span);
                if (canonicalize) try self.canonicalNan(id, floatBitsOf(self.computationOf(id)).?, span);
            },
            // Every bit is kept: a bit cast is not arithmetic, so it neither
            // quiets nor canonicalises a NaN. An integer is computed in the
            // word, so a 32-bit one is narrowed to its width first or widened
            // after.
            .bit_cast => {
                const v = mir.unaryOf(id);
                const from = self.module.representationOf(mir.typeOf(v)).computation;
                if (floatBitsOf(from)) |bits| {
                    if (bits == 64) {
                        try self.w.print("    %v{d} = arith.bitcast %v{d} : f64 to {s}", .{ id.index(), v.index(), int_type });
                    } else {
                        try self.w.print("    %bc{d} = arith.bitcast %v{d} : f32 to i32", .{ id.index(), v.index() });
                        try self.here(span);
                        try self.w.print("    %v{d} = arith.extui %bc{d} : i32 to {s}", .{ id.index(), id.index(), int_type });
                    }
                } else {
                    const bits = floatBitsOf(self.computationOf(id)).?;
                    if (bits == 64) {
                        try self.w.print("    %v{d} = arith.bitcast %v{d} : {s} to f64", .{ id.index(), v.index(), int_type });
                    } else {
                        try self.w.print("    %bc{d} = arith.trunci %v{d} : {s} to i32", .{ id.index(), v.index(), int_type });
                        try self.here(span);
                        try self.w.print("    %v{d} = arith.bitcast %bc{d} : i32 to f32", .{ id.index(), id.index() });
                    }
                }
                try self.here(span);
            },
            .float_math => {
                const math = mir.floatMathOf(id);
                if (self.options.references) |r| r.math[@intFromEnum(math.operation)] = true;
                try self.migrationGuard(runtime_symbols.math_functions[@intFromEnum(math.operation)]);
                try self.w.print("    %nr{d} = func.call @{s}(%v{d}", .{ id.index(), math.operation.symbol(), math.lhs.index() });
                if (math.operation.arity() == 2) try self.w.print(", %v{d}", .{math.rhs.index()});
                try self.w.writeAll(")");
                try writeOwnedCallType(self.w, runtime_symbols.math_functions[@intFromEnum(math.operation)]);
                try self.here(span);
                try self.canonicalNan(id, 64, span);
            },

            .ret => {
                const v = mir.unaryOf(id);
                if (self.indirect) {
                    if (self.returned_array != null and mir.tagOf(v) == .addr_of and mir.localOf(v) == self.returned_array.?) {
                        try self.w.writeAll("    func.return");
                        try self.here(span);
                        return;
                    }
                    // The value lives at an address, and the caller's storage
                    // is where it must end up: returning the address of a slot
                    // in this frame would hand the caller storage that ends
                    // with the call.
                    const n = id.index();
                    try self.w.print("    %rl{d} = arith.constant {d} : {s}", .{
                        n, self.module.layoutOfStorage(mir.returnStorage()).size, int_type,
                    });
                    try self.here(span);
                    try self.w.writeAll("    \"llvm.intr.memcpy\"(%sret, ");
                    try self.writeValue(v);
                    try self.w.print(", %rl{d}) <{{isVolatile = false}}> : (!llvm.ptr, !llvm.ptr, {s}) -> ()", .{ n, int_type });
                    try self.here(span);
                    try self.w.writeAll("    func.return");
                    try self.here(span);
                } else {
                    try self.w.writeAll("    func.return ");
                    try self.writeValue(v);
                    try self.w.print(" : {s}", .{computationType(self.module.representationOf(mir.return_type).computation)});
                    try self.here(span);
                }
            },

            .addr_of, .borrow, .observe => {},

            .function_addr => {
                const n = id.index();
                const target = mir.functionOf(id);
                if (self.options.references) |r| r.functions[target.index()] = true;
                try self.w.print("    %fa{d} = func.constant @", .{n});
                try writeDisplayedCallee(self.w, self.module, self.link_symbols, target, self.options.display_names);
                try self.w.writeAll(" : ");
                try self.writeFunctionType(target);
                try self.here(span);
                try self.w.print("    %v{d} = builtin.unrealized_conversion_cast %fa{d} : ", .{ n, n });
                try self.writeFunctionType(target);
                try self.w.writeAll(" to !llvm.ptr");
                try self.here(span);
            },

            .foreign_function_addr => {
                const n = id.index();
                const target = mir.functionOf(id);
                const body = self.module.functionOf(target);
                if (self.options.references) |r| {
                    r.functions[target.index()] = true;
                    r.callbacks[target.index()] |= if (isRuntimeCallback(self.runtime_callbacks, id)) @as(u2, 2) else 1;
                }
                try self.w.print("    %fa{d} = func.constant ", .{n});
                try writeDisplayedCalledBackName(self.w, self.module, target, isRuntimeCallback(self.runtime_callbacks, id), self.options.display_names);
                try self.w.writeAll(" : ");
                try writeForeignEntryType(self.w, self.module, body);
                try self.here(span);
                try self.w.print("    %v{d} = builtin.unrealized_conversion_cast %fa{d} : ", .{ n, n });
                try writeForeignEntryType(self.w, self.module, body);
                try self.w.writeAll(" to !llvm.ptr");
                try self.here(span);
            },

            .benchmark_barrier => {
                try self.w.writeAll("    llvm.inline_asm has_side_effects \"\", \"r,~{memory}\" ");
                try self.writeValue(mir.unaryOf(id));
                try self.w.writeAll(" : (!llvm.ptr) -> ()");
                try self.here(span);
            },
            .address_bits => {
                try self.w.print("    %v{d} = llvm.ptrtoint ", .{id.index()});
                try self.writeValue(mir.unaryOf(id));
                try self.w.print(" : !llvm.ptr to {s}", .{int_type});
                try self.here(span);
            },

            .static_addr => {
                if (self.options.references) |r| r.statics[mir.staticOf(id)] = true;
                try self.w.print("    %v{d} = llvm.mlir.addressof @linea_static{d} : !llvm.ptr", .{
                    id.index(), mir.staticOf(id),
                });
                try self.here(span);
            },

            // The file's path is the one a trap names, held in the global
            // every function of the file reports through; the line and column
            // are the span's, counted as a trap counts them.
            //
            // Each part is first held under a site name and then widened to
            // the value, so the constant that is position and the value that
            // is code sit on separate lines.
            .source_site => switch (mir.siteOf(id)) {
                .file_address => {
                    if (self.options.references) |r| r.files[self.sourceFile().index()] = true;
                    const n = id.index();
                    try self.w.print("    %{s}{d} = llvm.mlir.addressof @linea_file{d} : !llvm.ptr", .{ site_file_name, n, self.file_symbol });
                    try self.here(span);
                    try self.w.print("    %v{d} = llvm.ptrtoint %{s}{d} : !llvm.ptr to {s}", .{ n, site_file_name, n, int_type });
                    try self.here(span);
                },
                .file_length, .line, .column => |part| {
                    const at = self.position(span);
                    const name, const value: usize = switch (part) {
                        .file_length => .{ site_file_name, self.path.len },
                        .line => .{ site_line_name, at.line },
                        .column => .{ site_col_name, at.column },
                        .file_address => unreachable,
                    };
                    try self.w.print("    %{s}{d} = arith.constant {d} : {s}", .{ name, id.index(), value, runtime_int });
                    try self.here(span);
                    try self.w.print("    %v{d} = arith.extui %{s}{d} : {s} to {s}", .{
                        id.index(), name, id.index(), runtime_int, computationType(self.module.representationOf(mir.typeOf(id)).computation),
                    });
                    try self.here(span);
                },
            },

            .bytes_addr => {
                if (self.options.references) |r| r.bytes[mir.bytesOf(id)] = true;
                const n = id.index();
                try self.w.print("    %ba{d} = llvm.mlir.addressof @linea_str{d} : !llvm.ptr", .{
                    n, mir.bytesOf(id),
                });
                try self.here(span);
                try self.w.print("    %v{d} = llvm.ptrtoint %ba{d} : !llvm.ptr to {s}", .{ n, n, int_type });
                try self.here(span);
            },

            // An offset within a value cannot leave it, so this is a plain
            // add: there is no range for it to escape and nothing to check.
            .field_addr => {
                if (self.zeroOffsetBase(id) != null) return;
                const p = mir.binaryOf(id);
                try self.w.print("    %v{d} = llvm.getelementptr ", .{id.index()});
                try self.writeValue(p.lhs);
                try self.w.writeAll("[");
                try self.writeValue(p.rhs);
                try self.w.writeAll("] : (!llvm.ptr, i64) -> !llvm.ptr, i8");
                try self.here(span);
            },

            .storage_addr => try self.rawPointer(id, "v"),
            .columnar_vec_range => try self.columnarVectorRange(id),
            .columnar_subspan => try self.columnarSubspan(id),
            .columnar_split => try self.columnarSplit(id),
            .columnar_slice, .columnar_view => try self.columnarProjection(id),
            .columnar_read, .columnar_write, .columnar_field_addr => try self.columnarTransfer(id),

            .load_indirect, .load_raw => try self.loadIndirect(id),
            .store_indirect, .store_raw => try self.storeIndirect(id),

            // The size comes from the layout table rather than from the type,
            // which is the whole of what this pass knows about types. The
            // intrinsic requires the two regions not overlap, and they cannot:
            // a copy's destination is storage the destination binding owns
            // exclusively -- a distinct slot, or heap the program was handed
            // once -- which is what a copy means in a language where nothing
            // is duplicated implicitly.
            .copy_value, .move_value => {
                const p = mir.binaryOf(id);
                if (mir.tagOf(p.rhs) == .call and mir.callOf(p.rhs).initializes == id and
                    self.initializedSlot(p.rhs) != null) return;
                const n = id.index();
                try self.w.print("    %cl{d} = arith.constant {d} : {s}", .{
                    n, self.module.layoutOfStorage(mir.transferStorageOf(id)).size, int_type,
                });
                try self.here(span);
                try self.w.writeAll("    \"llvm.intr.memcpy\"(");
                try self.writeValue(p.lhs);
                try self.w.writeAll(", ");
                try self.writeValue(p.rhs);
                try self.w.print(", %cl{d}) <{{isVolatile = false}}> : (!llvm.ptr, !llvm.ptr, {s}) -> ()", .{ n, int_type });
                try self.here(span);
            },

            .call => try self.call(id, false),
            .call_indirect => try self.callIndirect(id, false),
            .call_noreturn => try self.call(id, true),
            .call_indirect_noreturn => try self.callIndirect(id, true),
        }
    }

    fn rangeWordAddress(self: *FunctionEmitter, serial: usize, word: []const u8, base: InstId, offset: u32) std.Io.Writer.Error!void {
        return self.rangeWordAddressFrom(serial, word, .{ .value = base }, offset);
    }

    const RangeBase = union(enum) { value: InstId, text: []const u8 };

    fn rangeWordAddressFrom(self: *FunctionEmitter, serial: usize, word: []const u8, base: RangeBase, offset: u32) std.Io.Writer.Error!void {
        try self.w.print("    %vr{d}_{s}_at = llvm.getelementptr ", .{ serial, word });
        switch (base) {
            .value => |value| try self.writeValue(value),
            .text => |text| try self.w.writeAll(text),
        }
        try self.w.print("[{d}] : (!llvm.ptr) -> !llvm.ptr, i8\n", .{offset});
    }

    fn columnarVectorRange(self: *FunctionEmitter, id: InstId) std.Io.Writer.Error!void {
        const operands = self.mir.binaryOf(id);
        const types = &self.module.types;
        const layout = types.columnarRangeLayout();
        const n = id.index();
        try self.columnarVectorWords(n, operands.rhs);
        const fields: [4]types_mod.ColumnarRangeLayout.Field = .{ .base, .capacity, .start, .count };
        for (fields, [4][]const u8{ "base", "capacity", "zero", "length" }, [4][]const u8{ "base_result", "capacity_result", "start_result", "count_result" }) |field, value, word| {
            try self.rangeWordAddress(n, word, operands.lhs, layout.offset(field));
            try self.w.print("    llvm.store %vr{d}_{s}, %vr{d}_{s}_at : i64, !llvm.ptr\n", .{ n, value, n, word });
        }
    }

    fn columnarVectorWords(self: *FunctionEmitter, n: usize, owner: InstId) std.Io.Writer.Error!void {
        const header = self.module.types.columnarVectorHeader(self.mir.storageOf(owner)).?;
        try self.columnarVectorWordsFrom(n, header, .{ .value = owner });
    }

    fn columnarVectorWordsFrom(self: *FunctionEmitter, n: usize, header: types_mod.ColumnarVectorHeader, owner: RangeBase) std.Io.Writer.Error!void {
        for ([3][]const u8{ "length", "capacity", "tag" }, [3]u32{ header.length, header.capacity, header.buffer_tag }) |word, offset| {
            try self.rangeWordAddressFrom(n, word, owner, offset);
            try self.w.print("    %vr{d}_{s} = llvm.load %vr{d}_{s}_at : !llvm.ptr -> i64\n", .{ n, word, n, word });
        }
        try self.w.print("    %vr{d}_fits = arith.cmpi ule, %vr{d}_length, %vr{d}_capacity : i64\n", .{ n, n, n });
        try self.w.print("    cf.assert %vr{d}_fits, \"columnar vector length exceeds backing capacity\"\n", .{n});
        try self.w.print("    %vr{d}_zero = arith.constant 0 : i64\n", .{n});
        try self.w.print("    %vr{d}_some = arith.constant {d} : i64\n", .{ n, header.some });
        try self.w.print("    %vr{d}_has_buffer = arith.cmpi eq, %vr{d}_tag, %vr{d}_some : i64\n", .{ n, n, n });
        try self.w.print("    %vr{d}_base = scf.if %vr{d}_has_buffer -> (i64) {{\n", .{ n, n });
        try self.rangeWordAddressFrom(n, "buffer_base", owner, header.buffer_base);
        try self.w.print("      %vr{d}_buffer_base = llvm.load %vr{d}_buffer_base_at : !llvm.ptr -> i64\n", .{ n, n });
        try self.w.print("      scf.yield %vr{d}_buffer_base : i64\n    }} else {{\n", .{n});
        try self.w.print("      %vr{d}_none = arith.constant {d} : i64\n", .{ n, header.none });
        try self.w.print("      %vr{d}_absent = arith.cmpi eq, %vr{d}_tag, %vr{d}_none : i64\n", .{ n, n, n });
        try self.w.print("      cf.assert %vr{d}_absent, \"columnar vector has an invalid backing tag\"\n", .{n});
        if (!header.empty_row) {
            try self.w.print("      %vr{d}_empty = arith.cmpi eq, %vr{d}_capacity, %vr{d}_zero : i64\n", .{ n, n, n });
            try self.w.print("      cf.assert %vr{d}_empty, \"columnar vector capacity requires backing storage\"\n", .{n});
        }
        try self.w.print("      scf.yield %vr{d}_zero : i64\n    }}\n", .{n});
    }

    fn columnarRangeWords(self: *FunctionEmitter, n: usize, source: InstId) std.Io.Writer.Error!void {
        const layout = self.module.types.columnarRangeLayout();
        const fields: [4]types_mod.ColumnarRangeLayout.Field = .{ .base, .capacity, .start, .count };
        for (fields) |field| {
            const word = @tagName(field);
            try self.rangeWordAddress(n, word, source, layout.offset(field));
            try self.w.print("    %vr{d}_{s} = llvm.load %vr{d}_{s}_at : !llvm.ptr -> i64\n", .{ n, word, n, word });
        }
        try self.w.print("    %vr{d}_origin_fits = arith.cmpi ule, %vr{d}_start, %vr{d}_capacity : i64\n", .{ n, n, n });
        try self.w.print("    %vr{d}_available = arith.subi %vr{d}_capacity, %vr{d}_start : i64\n", .{ n, n, n });
        try self.w.print("    %vr{d}_extent_fits = arith.cmpi ule, %vr{d}_count, %vr{d}_available : i64\n", .{ n, n, n });
        try self.w.print("    %vr{d}_parent_fits = arith.andi %vr{d}_origin_fits, %vr{d}_extent_fits : i1\n", .{ n, n, n });
        try self.w.print("    cf.assert %vr{d}_parent_fits, \"columnar range exceeds backing capacity\"\n", .{n});
    }

    fn columnarSubspan(self: *FunctionEmitter, id: InstId) std.Io.Writer.Error!void {
        const part = self.mir.subspanOf(id);
        const types = &self.module.types;
        const sum = types.columnarSumLayout(self.mir.storageOf(part.destination)).?;
        const layout = types.columnarRangeLayout();
        const n = id.index();
        try self.columnarRangeWords(n, part.source);
        try self.w.print("    %vr{d}_start_fits = arith.cmpi ule, ", .{n});
        try self.writeValue(part.start);
        try self.w.print(", %vr{d}_count : i64\n", .{n});
        try self.w.print("    %vr{d}_remaining = arith.subi %vr{d}_count, ", .{ n, n });
        try self.writeValue(part.start);
        try self.w.writeAll(" : i64\n");
        try self.w.print("    %vr{d}_count_fits = arith.cmpi ule, ", .{n});
        try self.writeValue(part.count);
        try self.w.print(", %vr{d}_remaining : i64\n", .{n});
        try self.w.print("    %vr{d}_fits = arith.andi %vr{d}_start_fits, %vr{d}_count_fits : i1\n", .{ n, n, n });
        try self.w.print("    %vr{d}_some = arith.constant {d} : i64\n", .{ n, sum.variant });
        try self.w.print("    %vr{d}_none = arith.constant {d} : i64\n", .{ n, types.failureVariantOf(self.mir.typeOf(part.destination)).? });
        try self.w.print("    %vr{d}_tag = arith.select %vr{d}_fits, %vr{d}_some, %vr{d}_none : i64\n", .{ n, n, n, n });
        try self.rangeWordAddress(n, "tag", part.destination, 0);
        try self.w.print("    llvm.store %vr{d}_tag, %vr{d}_tag_at : i64, !llvm.ptr\n", .{ n, n });
        try self.w.print("    scf.if %vr{d}_fits {{\n", .{n});
        try self.w.print("      %vr{d}_narrowed_start = arith.addi %vr{d}_start, ", .{ n, n });
        try self.writeValue(part.start);
        try self.w.writeAll(" : i64\n");
        const targets = [4][]const u8{ "base_result", "capacity_result", "start_result", "count_result" };
        const fields: [4]types_mod.ColumnarRangeLayout.Field = .{ .base, .capacity, .start, .count };
        for (fields, targets, [4][]const u8{ "base", "capacity", "narrowed_start", "" }) |field, word, value| {
            try self.rangeWordAddress(n, word, part.destination, sum.offset + layout.offset(field));
            try self.w.writeAll("      llvm.store ");
            if (field == .count) try self.writeValue(part.count) else try self.w.print("%vr{d}_{s}", .{ n, value });
            try self.w.print(", %vr{d}_{s}_at : i64, !llvm.ptr\n", .{ n, word });
        }
        try self.w.writeAll("    }\n");
    }

    fn columnarSplit(self: *FunctionEmitter, id: InstId) std.Io.Writer.Error!void {
        const split = self.mir.columnarSplitOf(id);
        const layout = self.module.types.columnarRangeLayout();
        const n = id.index();
        const vector = self.mir.storageOf(split.owner).array == .columnar_vec;
        if (vector) try self.columnarVectorWords(n, split.owner) else try self.columnarRangeWords(n, split.owner);
        const start = if (vector) "zero" else "start";
        const length = if (vector) "length" else "count";
        try self.w.print("    %vr{d}_split_fits = arith.cmpi ule, ", .{n});
        try self.writeValue(split.index);
        try self.w.print(", %vr{d}_{s} : i64\n", .{ n, length });
        try self.w.print("    cf.assert %vr{d}_split_fits, \"split: split index out of bounds\"\n", .{n});
        try self.w.print("    %vr{d}_right_len = arith.subi %vr{d}_{s}, ", .{ n, n, length });
        try self.writeValue(split.index);
        try self.w.writeAll(" : i64\n");
        try self.w.print("    %vr{d}_right_start = arith.addi %vr{d}_{s}, ", .{ n, n, start });
        try self.writeValue(split.index);
        try self.w.writeAll(" : i64\n");
        const fields: [4]types_mod.ColumnarRangeLayout.Field = .{ .base, .capacity, .start, .count };
        const left_names = [4][]const u8{ "left_base", "left_cap", "left_origin", "left_len" };
        const right_names = [4][]const u8{ "right_base", "right_cap", "right_origin", "right_count" };
        for (fields, [4][]const u8{ "base", "capacity", start, "" }, left_names, [4][]const u8{ "base", "capacity", "right_start", "right_len" }, right_names) |field, left, left_at, right, right_at| {
            try self.rangeWordAddress(n, left_at, split.left, layout.offset(field));
            try self.w.writeAll("    llvm.store ");
            if (field == .count) try self.writeValue(split.index) else try self.w.print("%vr{d}_{s}", .{ n, left });
            try self.w.print(", %vr{d}_{s}_at : i64, !llvm.ptr\n", .{ n, left_at });
            try self.rangeWordAddress(n, right_at, split.right, layout.offset(field));
            try self.w.print("    llvm.store %vr{d}_{s}, %vr{d}_{s}_at : i64, !llvm.ptr\n", .{ n, right, n, right_at });
        }
    }

    /// Place a column from the previous column's end. The backing capacity
    /// has already been checked against the complete row layout.
    fn columnarOffset(self: *FunctionEmitter, n: usize, ordinal: usize, alignment: i64, stride: u64, advance: bool) std.Io.Writer.Error!void {
        try self.w.print("    %vr{d}_pad{d} = arith.constant {d} : i64\n", .{ n, ordinal, alignment - 1 });
        try self.w.print("    %vr{d}_mask{d} = arith.constant {d} : i64\n", .{ n, ordinal, -alignment });
        try self.w.print("    %vr{d}_padded{d} = arith.addi %vr{d}_end{d}, %vr{d}_pad{d} : i64\n", .{ n, ordinal, n, ordinal, n, ordinal });
        try self.w.print("    %vr{d}_offset{d} = arith.andi %vr{d}_padded{d}, %vr{d}_mask{d} : i64\n", .{ n, ordinal, n, ordinal, n, ordinal });
        try self.w.print("    %vr{d}_stride{d} = arith.constant {d} : i64\n", .{ n, ordinal, stride });
        if (advance) {
            try self.w.print("    %vr{d}_bytes{d} = arith.muli %vr{d}_capacity, %vr{d}_stride{d} : i64\n", .{ n, ordinal, n, n, ordinal });
            try self.w.print("    %vr{d}_end{d} = arith.addi %vr{d}_offset{d}, %vr{d}_bytes{d} : i64\n", .{ n, ordinal + 1, n, ordinal, n, ordinal });
        }
    }

    fn columnarCellOffset(self: *FunctionEmitter, n: usize, ordinal: usize, coordinate: []const u8) std.Io.Writer.Error!void {
        try self.w.print("    %vr{d}_delta{d} = arith.muli %vr{d}_{s}, %vr{d}_stride{d} : i64\n", .{ n, ordinal, n, coordinate, n, ordinal });
        try self.w.print("    %vr{d}_cell_offset{d} = arith.addi %vr{d}_offset{d}, %vr{d}_delta{d} : i64\n", .{ n, ordinal, n, ordinal, n, ordinal });
    }

    fn columnarPrefix(self: *FunctionEmitter, n: usize, row: TypeId, column: u32) std.Io.Writer.Error!void {
        var placement: @import("../support/column_layout.zig").Placement = .{ .count = 0, .limit = std.math.maxInt(u64) };
        try self.w.print("    %vr{d}_end0 = arith.constant 0 : i64\n", .{n});
        for (0..@as(usize, column) + 1) |ordinal| {
            const field = self.module.layoutOfStorage(self.module.types.fieldStorage(row, @intCast(ordinal)));
            const slot = placement.append(field.size, field.alignment).?;
            try self.columnarOffset(n, ordinal, field.alignment, slot.stride, ordinal < column);
        }
    }

    /// The verified range retains the allocation's checked capacity and its
    /// live origin. Use both before the packet loop computes relative rows.
    pub fn borrowedColumnWords(self: *FunctionEmitter, instruction: InstId, address: InstId, header: u32, descriptor: []const u8, base: []const u8, length: []const u8, column: u32) std.Io.Writer.Error!void {
        const part = self.mir.columnTransferOf(address);
        const types = &self.module.types;
        const storage = self.mir.storageOf(part.collection);
        const row = types.collectionOf(storage.ty).?.row;
        // Scalar cleanup emits the original instruction with its own names.
        const n = self.mir.insts.len + instruction.index();
        const vector = storage.array == .columnar_vec;
        if (vector) {
            try self.columnarVectorWordsFrom(n, types.columnarVectorHeader(storage).?, .{ .text = descriptor });
        } else {
            const layout = types.columnarRangeLayout();
            for ([_]types_mod.ColumnarRangeLayout.Field{ .base, .capacity, .start, .count }) |field| {
                const word = @tagName(field);
                try self.rangeWordAddressFrom(n, word, .{ .text = descriptor }, layout.offset(field));
                try self.w.print("    %vr{d}_{s} = llvm.load %vr{d}_{s}_at {{alignment = 1 : i64}} : !llvm.ptr -> i64\n", .{ n, word, n, word });
            }
        }
        try self.columnarPrefix(n, row, column);
        try self.columnarCellOffset(n, column, if (vector) "zero" else "start");
        try self.w.print("    {s} = arith.addi %vr{d}_base, %vr{d}_cell_offset{d} : i64\n", .{ base, n, n, column });
        try self.w.print("    {s} = arith.addi %vr{d}_{s}, %l{d}_zero : i64\n", .{ length, n, if (vector) "length" else "count", header });
    }

    fn columnarProjection(self: *FunctionEmitter, id: InstId) std.Io.Writer.Error!void {
        const column = self.mir.columnProjectionOf(id);
        const n = id.index();
        const types = &self.module.types;
        const row = types.collectionOf(self.mir.typeOf(column.owner)).?.row;
        const vector = self.mir.storageOf(column.owner).array == .columnar_vec;
        if (vector) try self.columnarVectorWords(n, column.owner) else try self.columnarRangeWords(n, column.owner);
        try self.columnarPrefix(n, row, column.ordinal);
        try self.columnarCellOffset(n, column.ordinal, if (vector) "zero" else "start");
        try self.w.print("    %vr{d}_slice_base = arith.addi %vr{d}_base, %vr{d}_cell_offset{d} : i64\n", .{ n, n, n, column.ordinal });
        const descriptor = self.mir.typeOf(column.destination);
        const fields = if (self.mir.tagOf(id) == .columnar_view) types.viewFields(descriptor).? else types.sliceFields(descriptor).?;
        try self.rangeWordAddress(n, "slice_address", column.destination, fields.at.offset);
        try self.rangeWordAddress(n, "slice_length", column.destination, fields.len.offset);
        try self.w.print("    llvm.store %vr{d}_slice_base, %vr{d}_slice_address_at : i64, !llvm.ptr\n", .{ n, n });
        try self.w.print("    llvm.store %vr{d}_{s}, %vr{d}_slice_length_at : i64, !llvm.ptr\n", .{ n, if (vector) "length" else "count", n });
    }

    fn columnarTransfer(self: *FunctionEmitter, id: InstId) std.Io.Writer.Error!void {
        const part = self.mir.columnTransferOf(id);
        const types = &self.module.types;
        const row = types.collectionOf(self.mir.typeOf(part.collection)).?.row;
        const address = self.mir.tagOf(id) == .columnar_field_addr;
        const width = self.module.layoutOfStorage(self.mir.storageOf(if (address) id else part.value)).size;
        const write = self.mir.tagOf(id) == .columnar_write;
        if (width == 0 and !address) return;
        const n = id.index();
        const vector = self.mir.storageOf(part.collection).array == .columnar_vec;
        if (vector) {
            try self.columnarVectorWords(n, part.collection);
        } else {
            const layout = types.columnarRangeLayout();
            for ([_]types_mod.ColumnarRangeLayout.Field{ .base, .capacity, .start }) |field| {
                const word = @tagName(field);
                try self.rangeWordAddress(n, word, part.collection, layout.offset(field));
                try self.w.print("    %vr{d}_{s} = llvm.load %vr{d}_{s}_at : !llvm.ptr -> i64\n", .{ n, word, n, word });
            }
        }
        try self.w.print("    %vr{d}_absolute = arith.addi %vr{d}_{s}, ", .{ n, n, if (vector) "zero" else "start" });
        try self.writeValue(part.row);
        try self.w.writeAll(" : i64\n");

        // Allocation already checked this capacity against the complete
        // layout. MIR proves the index is within the retained live window.
        // Place columns in declaration order once, reading the selected
        // column or gathering all fields into the ordinary record.
        const geometry = @import("../support/column_layout.zig");
        var placement: geometry.Placement = .{ .count = 0, .limit = std.math.maxInt(u64) };
        const columns = if (part.ordinal) |ordinal| ordinal + 1 else types.fieldCount(row);
        try self.w.print("    %vr{d}_backing = llvm.inttoptr %vr{d}_base : i64 to !llvm.ptr\n", .{ n, n });
        try self.w.print("    %vr{d}_end0 = arith.constant 0 : i64\n", .{n});
        for (0..columns) |ordinal| {
            const member: u32 = @intCast(ordinal);
            const storage = types.fieldStorage(row, member);
            const field = self.module.layoutOfStorage(storage);
            const slot = placement.append(field.size, field.alignment).?;
            try self.columnarOffset(n, ordinal, field.alignment, slot.stride, ordinal + 1 < columns);
            if ((field.size == 0 and !address) or (part.ordinal != null and part.ordinal.? != member)) continue;

            try self.columnarCellOffset(n, ordinal, "absolute");
            if (address) {
                try self.w.print("    %v{d} = llvm.getelementptr %vr{d}_backing[%vr{d}_cell_offset{d}] : (!llvm.ptr, i64) -> !llvm.ptr, i8\n", .{ n, n, n, ordinal });
                return;
            }
            try self.w.print("    %vr{d}_cell{d} = llvm.getelementptr %vr{d}_backing[%vr{d}_cell_offset{d}] : (!llvm.ptr, i64) -> !llvm.ptr, i8\n", .{ n, ordinal, n, n, ordinal });
            const target_offset = if (part.ordinal == null) types.fieldOffset(row, member) else 0;
            if (target_offset != 0) {
                try self.w.print("    %vr{d}_target{d} = llvm.getelementptr ", .{ n, ordinal });
                try self.writeValue(part.value);
                try self.w.print("[{d}] : (!llvm.ptr) -> !llvm.ptr, i8\n", .{target_offset});
            }
            try self.w.print("    %vr{d}_width{d} = arith.constant {d} : i64\n", .{ n, ordinal, field.size });
            try self.w.writeAll("    \"llvm.intr.memcpy\"(");
            if (write) try self.w.print("%vr{d}_cell{d}, ", .{ n, ordinal });
            if (target_offset == 0) try self.writeValue(part.value) else try self.w.print("%vr{d}_target{d}", .{ n, ordinal });
            if (!write) try self.w.print(", %vr{d}_cell{d}", .{ n, ordinal });
            try self.w.print(", %vr{d}_width{d}) <{{isVolatile = false}}> : (!llvm.ptr, !llvm.ptr, i64) -> ()\n", .{ n, ordinal });
        }
    }

    fn writeFunctionType(self: *FunctionEmitter, target: FunctionId) std.Io.Writer.Error!void {
        try writeOrdinaryFunctionType(self.w, self.module, target);
    }

    /// A call, in the callee's convention rather than a copy of it: whether an
    /// answer comes back in a register or through the caller's storage is the
    /// module's decision, read from the same routine the definition reads.
    fn call(self: *FunctionEmitter, id: InstId, is_noreturn: bool) std.Io.Writer.Error!void {
        const w = self.w;
        const mir = self.mir;
        const module = self.module;
        const c = mir.callOf(id);
        const callee = module.functionOf(c.func);
        const n = id.index();
        const span = mir.spanOf(id);
        const external = module.isExternal(c.func);
        const runtime_signature = if (external) runtime_symbols.signatureOf(module.nameOf(c.func)) else null;
        const foreign_frame = external and runtime_signature == null;
        if (self.options.profile == null) if (runtime_signature) |signature| {
            if (signature.profile_only) {
                std.debug.assert(!is_noreturn and signature.result == .u64 and mir.typeOf(id) == .u64);
                try w.print("    %v{d} = arith.constant 0 : i64", .{n});
                try self.here(span);
                return;
            }
        };
        // T-Extern admits this registry row only at the standard library's
        // certified declaration. A different archive cannot enable a device
        // when the compiler was built without device-image support.
        if (!@import("build_options").gpu) if (runtime_signature) |signature| {
            if (signature.opens_gpu) {
                std.debug.assert(!is_noreturn and c.args.len == signature.parameters.len and mir.typeOf(id) == .i64);
                try w.print("    %v{d} = arith.constant -19 : i64", .{n});
                try self.here(span);
                return;
            }
        };
        if (self.options.references) |r| r.functions[c.func.index()] = true;
        const indirect = module.returnsIndirectly(c.func);
        const ty = if (is_noreturn) TypeId.never else mir.typeOf(id);

        const widens = !is_noreturn and external and !indirect and ty != .unit and adaptsAtBoundary(module, ty);
        // A float C answers is canonicalised where it arrives, as a computed
        // one is where it is computed.
        const from_c: ?u8 = if (!is_noreturn and external and !indirect and ty != .unit)
            floatBitsOf(module.representationOf(ty).computation)
        else
            null;

        if (external) for (c.args, 0..) |a, i| {
            if (module.arrivesByAddress(callee, i)) continue;
            const parameter = callee.locals[i];
            if (!adaptsAtBoundary(module, parameter)) continue;
            try w.print("    %va{d}_{d} = arith.trunci %v{d} : {s} to {s}", .{
                n, i, a.index(), computationType(module.representationOf(parameter).computation), foreignTypeOf(module, parameter),
            });
            try self.here(span);
        };

        if (foreign_frame) try self.foreignGuard(true) else if (external) {
            try self.migrationGuard(runtime_symbols.signatureOf(module.nameOf(c.func)).?.*);
        }
        const profile_call = self.options.profile != null and self.profile_function != .none and !is_noreturn and
            self.profileCallSite(c.func, external);
        if (profile_call) {
            const at = self.position(self.sourceAt(id));
            try w.print("    %profile_file{d} = llvm.mlir.addressof @linea_file{d} : !llvm.ptr\n", .{ n, self.file_symbol });
            try w.print("    %profile_caller{d} = llvm.mlir.addressof @linea_profile_name{d} : !llvm.ptr\n", .{ n, self.profile_function.index() });
            try w.print("    %profile_callee{d} = llvm.mlir.addressof @linea_profile_name{d} : !llvm.ptr\n", .{ n, c.func.index() });
            try w.print("    %profile_line{d} = arith.constant {d} : i64\n    %profile_column{d} = arith.constant {d} : i64\n    %profile_site{d} = arith.constant {d} : i64\n", .{ n, at.line, n, at.column, n, n });
            try w.print("    %profile_start{0d} = func.call @linea_profile_begin(%profile_file{0d}, %profile_caller{0d}, %profile_callee{0d}, %profile_line{0d}, %profile_column{0d}, %profile_site{0d})", .{n});
            try writeOwnedCallType(w, runtime_symbols.profile_begin_signature);
            try self.here(span);
        }
        if (is_noreturn or indirect or (external and ty == .unit)) {
            try w.writeAll("    func.call @");
        } else if (widens) {
            try w.print("    %vr{d} = func.call @", .{n});
        } else if (from_c != null) {
            try w.print("    %nr{d} = func.call @", .{n});
        } else {
            try w.print("    %v{d} = func.call @", .{n});
        }
        if (migratableTaskStart(module, mir, id, self.runtime_callbacks, self.options)) {
            try w.writeAll(runtime_symbols.task_start_migratable_signature.symbol);
        } else try writeDisplayedCallee(w, module, self.link_symbols, c.func, self.options.display_names);
        try w.writeAll("(");
        if (indirect) {
            if (self.call_destination) |destination| {
                try w.writeAll(destination);
            } else if (id == self.return_call) try w.writeAll("%sret") else if (self.initializedSlot(id)) |slot| {
                try w.print("%s{d}", .{slot.index()});
            } else try w.print("%rs{d}", .{n});
        }
        for (c.args, 0..) |a, i| {
            if (i > 0 or indirect) try w.writeAll(", ");
            const adapted = external and !module.arrivesByAddress(callee, i) and adaptsAtBoundary(module, callee.locals[i]);
            if (adapted) try w.print("%va{d}_{d}", .{ n, i }) else try self.writeValue(a);
        }
        try w.writeAll(")");
        try self.callsiteInlining(id);
        try w.writeAll(" : (");
        if (indirect) try w.writeAll("!llvm.ptr");
        for (c.args, 0..) |_, i| {
            if (i > 0 or indirect) try w.writeAll(", ");
            try w.writeAll(paramTypeOf(module, c.func, callee, i));
        }
        try w.writeAll(") -> ");
        if (resultTypeOf(module, c.func, ty)) |t| {
            try w.print("{s}", .{t});
        } else {
            try w.writeAll("()");
        }
        try self.here(span);

        if (profile_call) {
            try w.print("    func.call @linea_profile_end(%profile_start{0d}, %profile_file{0d}, %profile_caller{0d}, %profile_callee{0d}, %profile_line{0d}, %profile_column{0d}, %profile_site{0d})", .{n});
            try writeOwnedCallType(w, runtime_symbols.profile_end_signature);
            try self.here(span);
        }
        if (foreign_frame and !is_noreturn) try self.foreignGuard(false);

        if (c.func == module.zeroed_allocator) try self.zeroedAllocation(id, c.args[0]);

        // C may have written any float through an `inout` parameter.
        if (external) for (c.args, 0..) |a, i| {
            if (!module.arrivesByAddress(callee, i)) continue;
            var address_buffer: [32]u8 = undefined;
            var address: std.Io.Writer = .fixed(&address_buffer);
            const saved = self.w;
            self.w = &address;
            try self.writeValue(a);
            self.w = saved;
            // Two letters, an underscore and two machine words in decimal:
            // at most 43 bytes.
            var tag_buffer: [48]u8 = undefined;
            const tag = std.fmt.bufPrint(&tag_buffer, "fc{d}_{d}", .{ n, i }) catch unreachable;
            try writeCanonicalNanAt(w, module, callee.locals[i], address.buffered(), tag, .{ .emitter = self, .span = span });
        };

        if (is_noreturn) {
            try w.writeAll("    llvm.unreachable");
            try self.here(span);
            return;
        }

        if (indirect) {
            // The result aliases the caller-owned return slot through
            // `writeValue`; no operation is needed.
        } else if (external and ty == .unit) {
            // The unit it stands for is read by a `ret`, so the value is
            // defined after the call instead of by it.
            try w.print("    %v{d} = arith.constant 0 : {s}", .{ n, int_type });
            try self.here(span);
        } else if (widens) {
            try w.print("    %v{d} = arith.{s} %vr{d} : {s} to {s}", .{
                n, widening(module, ty), n, foreignTypeOf(module, ty), computationType(module.representationOf(ty).computation),
            });
            try self.here(span);
        } else if (from_c) |bits| {
            try self.canonicalNan(id, bits, span);
        }
    }

    /// The allocator's ordinary call remains opaque. Only complete words in
    /// a small statically bounded allocation receive its genuine zero fact.
    /// Constant predicates can settle after inlining; otherwise these paths
    /// disappear before machine code, including at unoptimized call sites.
    fn zeroedAllocation(self: *FunctionEmitter, id: InstId, size: InstId) std.Io.Writer.Error!void {
        if (self.options.references) |r| r.assumptions = true;
        const w = self.w;
        const n = id.index();
        try w.print(
            \\    %az{0d}_limit = arith.constant 512 : i64
            \\    %az{0d}_zero = arith.constant 0 : i64
            \\    %az{0d}_small = arith.cmpi ule, %v{1d}, %az{0d}_limit : i64
            \\    %az{0d}_known = func.call @llvm.is.constant.i1(%az{0d}_small) : (i1) -> i1
            \\    %az{0d}_nonnull = arith.cmpi ne, %v{0d}, %az{0d}_zero : i64
            \\    %az{0d}_eligible = arith.andi %az{0d}_known, %az{0d}_small : i1
            \\    %az{0d}_guard = arith.andi %az{0d}_eligible, %az{0d}_nonnull : i1
            \\    cf.cond_br %az{0d}_guard, ^az{0d}_check0, ^az{0d}_done
            \\
        , .{ n, size.index() });
        for (0..8) |i| {
            try w.print(
                \\  ^az{0d}_check{1d}:
                \\    %az{0d}_end{1d} = arith.constant {2d} : i64
                \\    %az{0d}_has{1d} = arith.cmpi uge, %v{3d}, %az{0d}_end{1d} : i64
                \\    %az{0d}_known{1d} = func.call @llvm.is.constant.i1(%az{0d}_has{1d}) : (i1) -> i1
                \\    %az{0d}_safe{1d} = arith.andi %az{0d}_known{1d}, %az{0d}_has{1d} : i1
                \\    cf.cond_br %az{0d}_safe{1d}, ^az{0d}_word{1d}, ^az{0d}_done
                \\  ^az{0d}_word{1d}:
                \\    %az{0d}_base{1d} = llvm.inttoptr %v{0d} : i64 to !llvm.ptr
                \\    %az{0d}_ptr{1d} = llvm.getelementptr %az{0d}_base{1d}[{4d}] : (!llvm.ptr) -> !llvm.ptr, i8
                \\    %az{0d}_value{1d} = llvm.load %az{0d}_ptr{1d} {{alignment = 8 : i64}} : !llvm.ptr -> i64
                \\    %az{0d}_zero{1d} = arith.cmpi eq, %az{0d}_value{1d}, %az{0d}_zero : i64
                \\    func.call @llvm.assume(%az{0d}_zero{1d}) : (i1) -> ()
                \\
            , .{ n, i, (i + 1) * 8, size.index(), i * 8 });
            if (i + 1 < 8)
                try w.print("    cf.br ^az{d}_check{d}\n", .{ n, i + 1 })
            else
                try w.print("    cf.br ^az{d}_done\n", .{n});
        }
        try w.print("  ^az{d}_done:\n", .{n});
    }

    /// RawAccess verification establishes the base-plus-offset operation and
    /// every bounds witness before emission. A non-inbounds byte GEP retains
    /// the pointer relationship without introducing an arithmetic promise.
    fn rawPointer(self: *FunctionEmitter, id: InstId, prefix: []const u8) std.Io.Writer.Error!void {
        const address = self.mir.rawAddressOf(self.mir.rawAccessOf(id)).?;
        const n = id.index();
        const span = self.mir.spanOf(id);
        try self.w.print("    %ib{d} = llvm.inttoptr ", .{n});
        try self.writeValue(address.base);
        try self.w.writeAll(" : i64 to !llvm.ptr");
        try self.here(span);
        try self.w.print("    %{s}{d} = llvm.getelementptr %ib{d}[", .{ prefix, n, n });
        try self.writeValue(address.byte_offset);
        try self.w.writeAll("] : (!llvm.ptr, i64) -> !llvm.ptr, i8");
        try self.here(span);
    }

    fn callIndirect(self: *FunctionEmitter, id: InstId, is_noreturn: bool) std.Io.Writer.Error!void {
        const indirect_call = self.mir.indirectCallOf(id);
        const signature = self.module.indirectSignatureOf(self.mir, id);
        const params = self.module.types.callableParams(signature);
        const returns_by_address = self.module.indirectReturnsByAddress(self.mir, id);
        const n = id.index();
        const span = self.mir.spanOf(id);

        if (!returns_by_address and !is_noreturn) try self.w.print("    %v{d} = ", .{n}) else try self.w.writeAll("    ");
        try self.w.writeAll("llvm.call ");
        try self.writeValue(indirect_call.callee);
        try self.w.writeAll("(");
        if (returns_by_address) try self.w.print("%rs{d}", .{n});
        for (indirect_call.args, 0..) |arg, i| {
            if (i > 0 or returns_by_address) try self.w.writeAll(", ");
            try self.writeValue(arg);
        }
        try self.w.writeAll(")");
        try self.callsiteInlining(id);
        try self.w.writeAll(" : !llvm.ptr, (");
        if (returns_by_address) try self.w.writeAll("!llvm.ptr");
        for (params, 0..) |param, i| {
            if (i > 0 or returns_by_address) try self.w.writeAll(", ");
            try self.w.writeAll(callableParamType(self.module, param));
        }
        try self.w.writeAll(") -> ");
        if (returns_by_address or is_noreturn) {
            try self.w.writeAll("()");
        } else {
            try self.w.writeAll(computationType(self.module.representationOf(signature.result).computation));
        }
        try self.here(span);
        if (is_noreturn) {
            try self.w.writeAll("    llvm.unreachable");
            try self.here(span);
        }
    }

    /// A load through an address rather than from a named slot, at the width
    /// the layout table states -- an indirect access reaches into a value, and
    /// a part's width is the table's answer, not the register's.
    fn loadIndirect(self: *FunctionEmitter, id: InstId) std.Io.Writer.Error!void {
        const mir = self.mir;
        const n = id.index();
        const span = mir.spanOf(id);
        const ty = mir.typeOf(id);
        const address = if (mir.tagOf(id) == .load_raw) mir.rawAccessOf(id).address else mir.unaryOf(id);
        if (mir.resultRoleOf(id) == .managed_address) return;
        const raw = mir.tagOf(id) == .load_raw;
        if (raw) try self.rawPointer(id, "ip");
        const access: ScalarAccess = .{
            .w = self.w,
            .emitter = self,
            .span = span,
            .n = n,
            .temp = "iw",
            .zero = "iz",
            .address = if (raw) .{ .raw = n } else .{ .inst = address },
        };
        try access.load(self.module.representationOf(ty).storage, "an indirect load");
    }

    /// A store through an address, at the width the layout table states.
    fn storeIndirect(self: *FunctionEmitter, id: InstId) std.Io.Writer.Error!void {
        const mir = self.mir;
        const n = id.index();
        const span = mir.spanOf(id);
        const lhs, const rhs = if (mir.tagOf(id) == .store_raw) blk: {
            const raw = mir.rawAccessOf(id);
            break :blk .{ raw.address, raw.value };
        } else blk: {
            const p = mir.binaryOf(id);
            break :blk .{ p.lhs, p.rhs };
        };
        const ty = mir.typeOf(id);
        const raw = mir.tagOf(id) == .store_raw;
        if (raw) try self.rawPointer(id, "ip");
        const access: ScalarAccess = .{
            .w = self.w,
            .emitter = self,
            .span = span,
            .n = n,
            .temp = "iw",
            .address = if (raw) .{ .raw = n } else .{ .inst = lhs },
        };
        try access.store(self.module.representationOf(ty).storage, .{ .inst = rhs }, "an indirect store");
    }

    /// How wide a value of a type is. Read from the module's layout table,
    /// never computed: this pass cannot see the type pool, so there is no
    /// arrangement it could work out differently from the checker.
    fn sizeOf(self: *const FunctionEmitter, ty: TypeId) u32 {
        return self.module.layoutOf(ty).size;
    }

    fn computationOf(self: *const FunctionEmitter, id: InstId) mir_mod.ComputationRepresentation {
        return switch (self.module.resultRepresentationOf(self.mir, id)) {
            .computation => |computation| computation,
            else => |representation| std.debug.panic("compiler defect: result %{d} has {s} representation", .{
                id.index(), @tagName(representation),
            }),
        };
    }

    fn binaryArith(
        self: *FunctionEmitter,
        id: InstId,
        int_op: []const u8,
        float_op: []const u8,
    ) std.Io.Writer.Error!void {
        const p = self.mir.binaryOf(id);
        const computation = self.computationOf(id);
        const op = switch (computation) {
            .integer => int_op,
            .float => float_op,
            else => |representation| std.debug.panic("compiler defect: cannot apply arithmetic to {s}", .{
                @tagName(std.meta.activeTag(representation)),
            }),
        };
        const float = floatBitsOf(computation);
        const canonicalize = float != null and self.canonicalizesArithmetic(id);
        try self.w.print("    %{s}{d} = arith.{s} %v{d}, %v{d} : {s}", .{
            if (canonicalize) "nr" else "v",
            id.index(),
            op,
            p.lhs.index(),
            p.rhs.index(),
            computationType(computation),
        });
        try self.here(self.sourceAt(id));
        if (canonicalize) try self.canonicalNan(id, float.?, self.mir.spanOf(id));
    }

    pub fn canonicalizesArithmetic(self: *const FunctionEmitter, id: InstId) bool {
        if (!self.mir.typeOf(id).isFloat()) return true;
        const observations = self.float_observations orelse return true;
        return observations[id.index()] == .all;
    }

    /// Defines `%v{id}` from the float result `%nr{id}`, with every NaN made
    /// the positive quiet NaN.
    fn canonicalNan(self: *FunctionEmitter, id: InstId, bits: u8, span: Span) std.Io.Writer.Error!void {
        var buffers: [4][24]u8 = undefined;
        const n = id.index();
        try writeCanonicalNan(self.w, .{
            .result = std.fmt.bufPrint(&buffers[0], "v{d}", .{n}) catch unreachable,
            .raw = std.fmt.bufPrint(&buffers[1], "nr{d}", .{n}) catch unreachable,
            .unordered = std.fmt.bufPrint(&buffers[2], "nu{d}", .{n}) catch unreachable,
            .quiet = std.fmt.bufPrint(&buffers[3], "nq{d}", .{n}) catch unreachable,
        }, bits, .{ .emitter = self, .span = span });
    }

    /// Where a line an emitter writes came from.
    const Here = struct { emitter: *FunctionEmitter, span: Span };

    fn multiply(self: *FunctionEmitter, id: InstId) std.Io.Writer.Error!void {
        const storage = self.module.representationOf(self.mir.typeOf(id)).storage;
        const full_width = switch (storage) {
            .integer => |integer| if (integer.bits == 64) integer else null,
            else => null,
        };
        if (full_width) |info| {
            // The intrinsic returns a defined wrapped product and an overflow
            // flag. The MIR check consumes the flag at its own source span;
            // producing it here lets the value and check share one multiply.
            const p = self.mir.binaryOf(id);
            const n = id.index();
            const span = self.mir.spanOf(id);
            try self.w.print("    %m{d} = \"llvm.intr.{s}mul.with.overflow\"(%v{d}, %v{d}) : ({s}, {s}) -> !llvm.struct<({s}, i1)>", .{
                n, if (info.signedness == .signed) "s" else "u", p.lhs.index(), p.rhs.index(), int_type, int_type, int_type,
            });
            try self.here(span);
            try self.w.print("    %v{d} = llvm.extractvalue %m{d}[0] : !llvm.struct<({s}, i1)>", .{ n, n, int_type });
            try self.here(span);
            return;
        }
        try self.binaryArith(id, "muli", "mulf");
    }

    /// A division the machine itself would refuse is guarded before it runs,
    /// not checked afterwards. The pair that asks is the minimum divided by
    /// minus one, at every signed width. A narrower *quotient* overflows as an
    /// ordinary 64-bit value the range check rejects, but a narrower
    /// *remainder* of that pair computes zero -- in range, and still an
    /// overflow, because a quotient that does not exist leaves nothing over --
    /// so the remainder is guarded here at every signed width and the quotient
    /// only where the range check cannot see it.
    fn division(self: *FunctionEmitter, id: InstId) std.Io.Writer.Error!void {
        const mir = self.mir;
        const p = mir.binaryOf(id);
        const ty = mir.typeOf(id);
        const n = id.index();
        const span = mir.spanOf(id);
        const is_rem = mir.tagOf(id) == .rem;
        const computation = self.computationOf(id);

        if (floatBitsOf(computation)) |bits| {
            const canonicalize = self.canonicalizesArithmetic(id);
            try self.w.print("    %{s}{d} = arith.{s} %v{d}, %v{d} : {s}", .{
                if (canonicalize) "nr" else "v", n, if (is_rem) "remf" else "divf", p.lhs.index(), p.rhs.index(), floatType(bits),
            });
            try self.here(span);
            if (canonicalize) try self.canonicalNan(id, bits, span);
            return;
        }

        const signedness = switch (computation) {
            .integer => |signedness| signedness,
            else => |representation| std.debug.panic("compiler defect: cannot divide {s}", .{
                @tagName(std.meta.activeTag(representation)),
            }),
        };
        const integer = switch (self.module.representationOf(ty).storage) {
            .integer => |integer| integer,
            else => |representation| std.debug.panic("compiler defect: integer division has {s} storage", .{
                @tagName(std.meta.activeTag(representation)),
            }),
        };

        // An unsigned remainder by a constant power of two is the low bits.
        // Left as a division it is a hardware divide, on what includes every
        // checked buffer access's alignment test.
        if (is_rem and signedness == .unsigned) {
            if (mir.tagOf(p.rhs) == .constant) {
                const by = mir.constantOf(p.rhs);
                if (by > 0 and std.math.isPowerOfTwo(by)) {
                    try self.w.print("    %va{d} = arith.constant {d} : {s}", .{ n, by - 1, int_type });
                    try self.here(span);
                    try self.w.print("    %v{d} = arith.andi %v{d}, %va{d} : {s}", .{
                        n, p.lhs.index(), n, int_type,
                    });
                    try self.here(span);
                    return;
                }
            }
        }

        if (signedness == .signed and (integer.bits == 64 or is_rem)) {
            const t = self.fresh();
            const min: i64 = if (integer.bits == 64)
                std.math.minInt(i64)
            else
                -(@as(i64, 1) << @intCast(integer.bits - 1));
            try self.w.print("    %k{d}ca = arith.constant {d} : {s}", .{ t, min, int_type });
            try self.here(span);
            try self.w.print("    %k{d}a = arith.cmpi eq, %v{d}, %k{d}ca : {s}", .{ t, p.lhs.index(), t, int_type });
            try self.here(span);
            try self.w.print("    %k{d}cb = arith.constant -1 : {s}", .{ t, int_type });
            try self.here(span);
            try self.w.print("    %k{d}b = arith.cmpi eq, %v{d}, %k{d}cb : {s}", .{ t, p.rhs.index(), t, int_type });
            try self.here(span);
            try self.w.print("    %k{d} = arith.andi %k{d}a, %k{d}b : i1", .{ t, t, t });
            try self.here(span);
            try self.trapIf(t, .overflow, span);
        }

        // The signed operation serves every narrower unsigned type too: a
        // narrower unsigned value is held widened as a small positive number,
        // so only the full-width unsigned type needs the unsigned instruction.
        const op = if (signedness == .unsigned and integer.bits == 64)
            (if (is_rem) "remui" else "divui")
        else
            (if (is_rem) "remsi" else "divsi");
        try self.w.print("    %v{d} = arith.{s} %v{d}, %v{d} : {s}", .{
            n, op, p.lhs.index(), p.rhs.index(), int_type,
        });
        try self.here(span);
    }

    fn comparison(self: *FunctionEmitter, id: InstId) std.Io.Writer.Error!void {
        const mir = self.mir;
        const p = mir.binaryOf(id);
        const computation = self.computationOf(p.lhs);
        const signed = switch (computation) {
            .integer => |signedness| signedness == .signed,
            else => false,
        };
        const n = id.index();
        const span = mir.spanOf(id);

        // Every float form but `ne` is *ordered*, so a NaN operand yields
        // false; `ne` is the unordered form, so a NaN operand yields true.
        // That pair is IEEE 754 read straight off. Float comparison carries no
        // signedness: a sign is part of the value, not of the reading.
        if (floatBitsOf(computation)) |bits| {
            const pred = switch (mir.tagOf(id)) {
                .cmp_eq => "oeq",
                .cmp_ne => "une",
                .cmp_lt => "olt",
                .cmp_le => "ole",
                .cmp_gt => "ogt",
                .cmp_ge => "oge",
                else => |t| std.debug.panic("compiler defect: {s} is not a comparison", .{@tagName(t)}),
            };
            try self.w.print("    %v{d} = arith.cmpf {s}, %v{d}, %v{d} : {s}", .{
                n, pred, p.lhs.index(), p.rhs.index(), floatType(bits),
            });
            try self.here(span);
        } else {
            const operand_type = computationType(computation);
            const pred = switch (mir.tagOf(id)) {
                .cmp_eq => "eq",
                .cmp_ne => "ne",
                .cmp_lt => if (signed) "slt" else "ult",
                .cmp_le => if (signed) "sle" else "ule",
                .cmp_gt => if (signed) "sgt" else "ugt",
                .cmp_ge => if (signed) "sge" else "uge",
                else => |t| std.debug.panic("compiler defect: {s} is not a comparison", .{@tagName(t)}),
            };
            try self.w.print("    %v{d} = arith.cmpi {s}, %v{d}, %v{d} : {s}", .{
                n, pred, p.lhs.index(), p.rhs.index(), operand_type,
            });
            try self.here(span);
        }
    }

    fn check(self: *FunctionEmitter, id: InstId) std.Io.Writer.Error!void {
        const mir = self.mir;
        const c = mir.checkOf(id);
        const target = mir.typeOf(id);
        const span = mir.spanOf(id);

        switch (c.kind) {
            .division_by_zero => {
                const t = self.fresh();
                try self.w.print("    %k{d}z = arith.constant 0 : {s}", .{ t, int_type });
                try self.here(span);
                try self.w.print("    %k{d} = arith.cmpi eq, %v{d}, %k{d}z : {s}", .{
                    t, c.value.index(), t, int_type,
                });
                try self.here(span);
                try self.trapIf(t, .division_by_zero, span);
            },
            .overflow, .conversion_out_of_range => try self.range(id, c, target),

            // The value is the comparison lowering already emitted, so what is
            // left is to trap where it did not hold.
            .index_out_of_bounds, .misaligned_access, .precondition_failed => |k| {
                const t = self.fresh();
                try self.w.print("    %k{d}z = arith.constant true", .{t});
                try self.here(span);
                try self.w.print("    %k{d} = arith.xori %v{d}, %k{d}z : i1", .{
                    t, c.value.index(), t,
                });
                try self.here(span);
                try self.trapIf(t, k, span);
            },

            // Not verifications of a value. Lowering emits these as a trap
            // terminator, never as something to check.
            .unreachable_reached, .assertion_failed, .panic, .not_a_number => |k| std.debug.panic(
                "compiler defect: {s} is a trap, not a check",
                .{@tagName(k)},
            ),
        }

        try self.checkedIdentity(id, c.value, span);
    }

    fn checkScaledEnd(self: *FunctionEmitter, index: InstId, maximum_index: u64, span: Span) std.Io.Writer.Error!void {
        const t = self.fresh();
        try self.w.print("    %k{d}m = arith.constant {d} : {s}", .{ t, maximum_index, int_type });
        try self.here(span);
        try self.w.print("    %k{d} = arith.cmpi ugt, %v{d}, %k{d}m : {s}", .{ t, index.index(), t, int_type });
        try self.here(span);
        try self.trapIf(t, .overflow, span);
    }

    fn checkScaledStorage(self: *FunctionEmitter, guard: ScaledEndGuard, storage: ScaledEndGuard.Storage, span: Span) std.Io.Writer.Error!void {
        const t = self.fresh();
        try self.w.print("    %k{d}s = arith.constant {d} : {s}", .{ t, storage.shift, int_type });
        try self.here(span);
        try self.w.print("    %k{d}n = arith.shrui %v{d}, %k{d}s : {s}", .{ t, storage.length.index(), t, int_type });
        try self.here(span);
        try self.w.print("    %k{d} = arith.cmpi ult, %v{d}, %k{d}n : {s}", .{ t, guard.index.index(), t, int_type });
        try self.here(span);
        try self.w.print("    cf.cond_br %k{d}, ^c{d}, ^t{d}", .{ t, t, t });
        try self.here(span);
        try self.w.print("  ^t{d}:\n", .{t});
        try self.checkScaledEnd(guard.index, guard.maximum_index, span);
        try self.trapAndStop(t, .index_out_of_bounds, span);
        try self.w.print("  ^c{d}:\n", .{t});
    }

    fn checkedIdentity(self: *FunctionEmitter, id: InstId, value: InstId, span: Span) std.Io.Writer.Error!void {
        // The checked value carries on under this instruction's name, so
        // everything downstream refers to the check rather than to what
        // produced it. SSA spells no copy, so use the representation's identity.
        if (self.module.representationOf(self.mir.typeOf(id)).computation == .boolean) {
            try self.w.print("    %v{d} = arith.ori %v{d}, %v{d} : i1", .{
                id.index(), value.index(), value.index(),
            });
            try self.here(span);
        } else {
            try self.w.print("    %p{d} = arith.constant 0 : {s}", .{ id.index(), int_type });
            try self.here(span);
            try self.w.print("    %v{d} = arith.addi %v{d}, %p{d} : {s}", .{
                id.index(), value.index(), id.index(), int_type,
            });
            try self.here(span);
        }
    }

    /// Whether a full-width result still names a value of its type, tested
    /// against the type's own bounds. This is `[T-Overflow]`'s enforcement:
    /// arithmetic happens at full width, and whether the result survived is a
    /// question about the target's range, read through the source's
    /// signedness because a word carries no sign of its own.
    fn range(self: *FunctionEmitter, id: InstId, c: mir_mod.Inst.Check, target: TypeId) std.Io.Writer.Error!void {
        const mir = self.mir;
        // A poisoned region is never generated for, so there is nothing to
        // verify about it.
        const info = switch (self.module.representationOf(target).storage) {
            .integer => |integer| integer,
            else => return,
        };
        const span = mir.spanOf(id);
        const v = c.value.index();

        const source_storage = self.module.representationOf(mir.typeOf(c.value)).storage;
        const source_is_integer = switch (source_storage) {
            .integer => true,
            else => false,
        };
        const source_signed = switch (source_storage) {
            .integer => |integer| integer.signedness == .signed,
            else => false,
        };
        const source_bits = switch (source_storage) {
            .integer => |integer| integer.bits,
            else => 0,
        };

        // A value the machine holds as a word carries no sign of its own: what
        // the bits mean is the *source's* signedness, and an unsigned source at
        // the full width is where the readings disagree -- its large values are
        // negative words, and a signed comparison would call them small.
        const source_unsigned64 = source_is_integer and source_bits == 64 and !source_signed;
        const target_signed = info.signedness == .signed;

        if (info.bits < 64) {
            const limits = TypeId.boundsOf(target_signed, info.bits);
            if (source_unsigned64 or !target_signed) {
                // One unsigned comparison settles it: a result below zero has
                // wrapped to a large unsigned value and fails the same test
                // that catches one too high, and a signed target's negatives
                // are unreachable from an unsigned source.
                const t = self.fresh();
                try self.w.print("    %k{d}m = arith.constant {d} : {s}", .{ t, limits.max, int_type });
                try self.here(span);
                try self.w.print("    %k{d} = arith.cmpi ugt, %v{d}, %k{d}m : {s}", .{ t, v, t, int_type });
                try self.here(span);
                try self.trapIf(t, c.kind, span);
                return;
            }
            const hi = self.fresh();
            try self.w.print("    %k{d}m = arith.constant {d} : {s}", .{ hi, limits.max, int_type });
            try self.here(span);
            try self.w.print("    %k{d} = arith.cmpi sgt, %v{d}, %k{d}m : {s}", .{ hi, v, hi, int_type });
            try self.here(span);
            try self.trapIf(hi, c.kind, span);

            const lo = self.fresh();
            try self.w.print("    %k{d}m = arith.constant {d} : {s}", .{ lo, limits.min, int_type });
            try self.here(span);
            try self.w.print("    %k{d} = arith.cmpi slt, %v{d}, %k{d}m : {s}", .{ lo, v, lo, int_type });
            try self.here(span);
            try self.trapIf(lo, c.kind, span);
            return;
        }

        // Between the two full-width types, and from any narrower signed
        // source into the unsigned one, the bit patterns that do not survive
        // are exactly the negative ones.
        const crosses = (!target_signed and source_is_integer and source_signed) or
            (source_is_integer and source_bits == 64 and source_signed != target_signed);
        if (crosses) {
            const t = self.fresh();
            try self.w.print("    %k{d}z = arith.constant 0 : {s}", .{ t, int_type });
            try self.here(span);
            try self.w.print("    %k{d} = arith.cmpi slt, %v{d}, %k{d}z : {s}", .{ t, v, t, int_type });
            try self.here(span);
            try self.trapIf(t, c.kind, span);
            return;
        }

        // A 64-bit value has already wrapped by the time it is produced, so
        // what remains is decided by the operation that produced it.
        try self.overflow64(c.value, target_signed, c.kind, span);
    }

    fn overflow64(
        self: *FunctionEmitter,
        value: InstId,
        signed: bool,
        kind: TrapKind,
        span: Span,
    ) std.Io.Writer.Error!void {
        const w = self.w;
        const mir = self.mir;
        const v = value.index();

        switch (mir.tagOf(value)) {
            .add => {
                const p = mir.binaryOf(value);
                const t = self.fresh();
                if (!signed) {
                    // A sum that wrapped is smaller than either operand.
                    try w.print("    %k{d} = arith.cmpi ult, %v{d}, %v{d} : {s}", .{ t, v, p.lhs.index(), int_type });
                    try self.here(span);
                } else {
                    // The sign of the result disagrees with both operands only
                    // when the true sum left the range.
                    try w.print("    %k{d}a = arith.xori %v{d}, %v{d} : {s}", .{ t, p.lhs.index(), v, int_type });
                    try self.here(span);
                    try w.print("    %k{d}b = arith.xori %v{d}, %v{d} : {s}", .{ t, p.rhs.index(), v, int_type });
                    try self.here(span);
                    try w.print("    %k{d}c = arith.andi %k{d}a, %k{d}b : {s}", .{ t, t, t, int_type });
                    try self.here(span);
                    try w.print("    %k{d}z = arith.constant 0 : {s}", .{ t, int_type });
                    try self.here(span);
                    try w.print("    %k{d} = arith.cmpi slt, %k{d}c, %k{d}z : {s}", .{ t, t, t, int_type });
                    try self.here(span);
                }
                try self.trapIf(t, kind, span);
            },
            .sub => {
                const p = mir.binaryOf(value);
                const t = self.fresh();
                if (!signed) {
                    try w.print("    %k{d} = arith.cmpi ult, %v{d}, %v{d} : {s}", .{
                        t, p.lhs.index(), p.rhs.index(), int_type,
                    });
                    try self.here(span);
                } else {
                    try w.print("    %k{d}a = arith.xori %v{d}, %v{d} : {s}", .{
                        t, p.lhs.index(), p.rhs.index(), int_type,
                    });
                    try self.here(span);
                    try w.print("    %k{d}b = arith.xori %v{d}, %v{d} : {s}", .{ t, p.lhs.index(), v, int_type });
                    try self.here(span);
                    try w.print("    %k{d}c = arith.andi %k{d}a, %k{d}b : {s}", .{ t, t, t, int_type });
                    try self.here(span);
                    try w.print("    %k{d}z = arith.constant 0 : {s}", .{ t, int_type });
                    try self.here(span);
                    try w.print("    %k{d} = arith.cmpi slt, %k{d}c, %k{d}z : {s}", .{ t, t, t, int_type });
                    try self.here(span);
                }
                try self.trapIf(t, kind, span);
            },
            .mul => {
                const t = self.fresh();
                try w.print("    %k{d} = llvm.extractvalue %m{d}[1] : !llvm.struct<({s}, i1)>", .{ t, v, int_type });
                try self.here(span);
                try self.trapIf(t, kind, span);
            },
            .neg => {
                const operand = mir.unaryOf(value).index();
                const t = self.fresh();
                if (!signed) {
                    // Negating an unsigned value leaves the type unless it was
                    // zero.
                    try w.print("    %k{d}z = arith.constant 0 : {s}", .{ t, int_type });
                    try self.here(span);
                    try w.print("    %k{d} = arith.cmpi ne, %v{d}, %k{d}z : {s}", .{ t, operand, t, int_type });
                    try self.here(span);
                } else {
                    try w.print("    %k{d}z = arith.constant {d} : {s}", .{ t, std.math.minInt(i64), int_type });
                    try self.here(span);
                    try w.print("    %k{d} = arith.cmpi eq, %v{d}, %k{d}z : {s}", .{ t, operand, t, int_type });
                    try self.here(span);
                }
                try self.trapIf(t, kind, span);
            },
            // A division's failures are guarded where the division is emitted,
            // and a constant or a load of a value of the same type is already
            // in range.
            else => {},
        }
    }

    /// Convert a float to the integer type named by the instruction, trapping
    /// if the value is NaN or its truncation does not fit.
    ///
    /// The bounds are values of the source float type, tested exclusively --
    /// `v >= max + 1` and `v <= min - 1` -- so a fractional value whose
    /// *truncation* fits is admitted: `-0.5` becomes `0` in every integer
    /// type. `max + 1` is a power of two, exact in either float type. `min - 1`
    /// is not exact where the target is as wide as the source's significand or
    /// wider -- `Int64` from either float, `Int32` from `Float32` -- and there
    /// the test is `v < min` instead, which is the same set because no value of
    /// the source type lies between the two.
    fn floatToInt(self: *FunctionEmitter, id: InstId) std.Io.Writer.Error!void {
        const w = self.w;
        const mir = self.mir;
        const ty = mir.typeOf(id);
        // A poisoned region is never generated for.
        const info = switch (self.module.representationOf(ty).storage) {
            .integer => |integer| integer,
            else => return,
        };
        const span = mir.spanOf(id);
        const operand = mir.unaryOf(id);
        const v = operand.index();
        const width = floatBitsOf(self.module.representationOf(mir.typeOf(operand)).computation) orelse return;
        const float_type = floatType(width);
        const signed = info.signedness == .signed;
        const bounds = floating.FloatToIntBounds.of(signed, info.bits, width);

        const hi = self.fresh();
        try w.print("    %k{d}c = arith.constant 0x{X} : {s}", .{ hi, floatConstantBits(bounds.upper, width), float_type });
        try self.here(span);
        try w.print("    %k{d} = arith.cmpf olt, %v{d}, %k{d}c : {s}", .{ hi, v, hi, float_type });
        try self.here(span);

        const lo = self.fresh();
        try w.print("    %k{d}c = arith.constant 0x{X} : {s}", .{ lo, floatConstantBits(bounds.lower, width), float_type });
        try self.here(span);
        try w.print("    %k{d} = arith.cmpf {s}, %v{d}, %k{d}c : {s}", .{ lo, if (bounds.lower_inclusive) "oge" else "ogt", v, lo, float_type });
        try self.here(span);

        // An unordered operand fails the ordered range gate. Classify it only
        // on the failure path to preserve the NaN-specific diagnostic.
        const fits = self.fresh();
        try w.print("    %k{d} = arith.andi %k{d}, %k{d} : i1", .{ fits, lo, hi });
        try self.here(span);
        try w.print("    cf.cond_br %k{d}, ^c{d}, ^t{d}", .{ fits, fits, fits });
        try self.here(span);
        try w.print("  ^t{d}:\n", .{fits});
        const nan = self.fresh();
        try w.print("    %k{d} = arith.cmpf uno, %v{d}, %v{d} : {s}", .{ nan, v, v, float_type });
        try self.here(span);
        try self.trapIf(nan, .not_a_number, span);
        try self.trapAndStop(fits, .conversion_out_of_range, span);
        try w.print("  ^c{d}:\n", .{fits});

        try w.print("    %v{d} = arith.{s} %v{d} : {s} to {s}", .{
            id.index(), if (signed) "fptosi" else "fptoui", v, float_type, int_type,
        });
        try self.here(span);
    }

    /// Branches to a block that reports the failure and aborts. The block sits
    /// between the two halves of the test, which costs nothing: control flow is
    /// explicit, so the order blocks appear in the text does not matter.
    pub fn simdTrap(self: *FunctionEmitter, condition: []const u8, kind: TrapKind, span: Span) std.Io.Writer.Error!void {
        const n = self.fresh();
        try self.w.print("    %k{d} = arith.andi %{s}, %{s} : i1", .{ n, condition, condition });
        try self.here(span);
        try self.trapIf(n, kind, span);
    }

    fn trapIf(self: *FunctionEmitter, cond: u32, kind: TrapKind, span: Span) std.Io.Writer.Error!void {
        try self.w.print("    cf.cond_br %k{d}, ^t{d}, ^c{d}", .{ cond, cond, cond });
        try self.here(span);
        try self.w.print("  ^t{d}:\n", .{cond});
        try self.trapAndStop(cond, kind, span);
        try self.w.print("  ^c{d}:\n", .{cond});
    }

    /// Reports the failure to the runtime and ends the block it happened in.
    ///
    /// One operation rather than two, because a block that has called the trap
    /// is a block control never leaves, and every site that reports wants both.
    fn trapAndStop(self: *FunctionEmitter, n: u32, kind: TrapKind, span: Span) std.Io.Writer.Error!void {
        if (self.options.references) |r| {
            r.trap = true;
            r.files[self.sourceFile().index()] = true;
        }
        const at = self.position(span);
        try self.w.print("    %tk{d} = arith.constant {d} : {s}", .{ n, @intFromEnum(kind), runtime_int });
        try self.here(span);
        try self.w.print("    %{s}{d} = llvm.mlir.addressof @linea_file{d} : !llvm.ptr", .{
            trap_file_name, n, self.file_symbol,
        });
        try self.here(span);
        try self.w.print("    %{s}{d} = arith.constant {d} : {s}", .{ trap_line_name, n, at.line, runtime_int });
        try self.here(span);
        try self.w.print("    %{s}{d} = arith.constant {d} : {s}", .{ trap_col_name, n, at.column, runtime_int });
        try self.here(span);
        try self.migrationGuard(runtime_symbols.trap_signature);
        try self.w.print("    func.call @{s}(%tk{d}, %{s}{d}, %{s}{d}, %{s}{d})", .{
            runtime_symbols.trap, n, trap_file_name, n, trap_line_name, n, trap_col_name, n,
        });
        try writeOwnedCallType(self.w, runtime_symbols.trap_signature);
        try self.here(span);
        try self.w.writeAll("    llvm.unreachable");
        try self.here(span);
    }

    /// Reports a panic's message and where it happened: the trap's own span,
    /// or the `Location` at `location` where the panic names one. A
    /// `Location`'s file addresses the same NUL-terminated global a span's
    /// does, so the runtime reads either as a C string.
    fn panicAndStop(self: *FunctionEmitter, n: u32, message: InstId, location: InstId, span: Span) std.Io.Writer.Error!void {
        if (self.options.references) |r| {
            r.panic_ = true;
            if (location == .none) r.files[self.sourceFile().index()] = true;
        }
        const fields = self.module.types.textFields(self.module.panic_message_type).?;

        try self.panicField(n, "a", message, fields.at.offset, span);
        try self.panicField(n, "l", message, fields.len.offset, span);
        if (location == .none) {
            const at = self.position(span);
            try self.w.print("    %{s}{d} = llvm.mlir.addressof @linea_file{d} : !llvm.ptr", .{ panic_file_name, n, self.file_symbol });
            try self.here(span);
            try self.w.print("    %{s}{d} = arith.constant {d} : {s}", .{ trap_line_name, n, at.line, runtime_int });
            try self.here(span);
            try self.w.print("    %{s}{d} = arith.constant {d} : {s}", .{ trap_col_name, n, at.column, runtime_int });
            try self.here(span);
        } else {
            const types = self.module.types;
            const located = self.module.panic_location_type;
            const file = types.lookupField(located, "file").?;
            const file_text = types.textFields(file.ty).?;
            const line = types.lookupField(located, "line").?;
            const column = types.lookupField(located, "column").?;
            try self.panicField(n, "f", location, file.offset + file_text.at.offset, span);
            try self.w.print("    %{s}{d} = llvm.inttoptr %pvf{d} : {s} to !llvm.ptr", .{ panic_file_name, n, n, int_type });
            try self.here(span);
            try self.locationField(n, trap_line_name, location, line.offset, span);
            try self.locationField(n, trap_col_name, location, column.offset, span);
        }
        try self.migrationGuard(runtime_symbols.panic_signature);
        try self.w.print("    func.call @{s}(%pva{d}, %pvl{d}, %{s}{d}, %{s}{d}, %{s}{d})", .{
            runtime_symbols.panic, n, n, panic_file_name, n, trap_line_name, n, trap_col_name, n,
        });
        try writeOwnedCallType(self.w, runtime_symbols.panic_signature);
        try self.here(span);
        try self.w.writeAll("    llvm.unreachable");
        try self.here(span);
    }

    /// Loads a `UInt32` part of a `Location` as the runtime's `int`, under the
    /// name the runtime call reads it by.
    fn locationField(
        self: *FunctionEmitter,
        n: u32,
        comptime name: []const u8,
        location: InstId,
        offset: u32,
        span: Span,
    ) std.Io.Writer.Error!void {
        try self.w.print("    %po{s}{d} = arith.constant {d} : {s}", .{ name, n, offset, int_type });
        try self.here(span);
        try self.w.print("    %pp{s}{d} = llvm.getelementptr ", .{ name, n });
        try self.writeValue(location);
        try self.w.print("[%po{s}{d}] : (!llvm.ptr, i64) -> !llvm.ptr, i8", .{ name, n });
        try self.here(span);
        try self.w.print("    %{s}{d} = llvm.load %pp{s}{d} : !llvm.ptr -> {s}", .{ name, n, name, n, runtime_int });
        try self.here(span);
    }

    fn panicField(
        self: *FunctionEmitter,
        n: u32,
        comptime suffix: []const u8,
        message: InstId,
        offset: u32,
        span: Span,
    ) std.Io.Writer.Error!void {
        try self.w.print("    %po{s}{d} = arith.constant {d} : {s}", .{ suffix, n, offset, int_type });
        try self.here(span);
        try self.w.print("    %pp{s}{d} = llvm.getelementptr ", .{ suffix, n });
        try self.writeValue(message);
        try self.w.print("[%po{s}{d}] : (!llvm.ptr, i64) -> !llvm.ptr, i8", .{ suffix, n });
        try self.here(span);
        try self.w.print("    %pv{s}{d} = llvm.load %pp{s}{d} : !llvm.ptr -> {s}", .{ suffix, n, suffix, n, int_type });
        try self.here(span);
    }
};

test "trap file symbols ignore unreferenced source prefixes and distinguish equal paths" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    const source: source_mod.Source = .{ .path = "same.lin", .text =
        \\fn helper(value: UInt8) -> UInt8 { value + 1 }
        \\fn main() -> UInt8 { helper(1) + 1 }
    };
    var sink = Sink.init(gpa);
    var interner: @import("../support/interner.zig").Interner = .empty;
    const tokens = try @import("../lexer/lexer.zig").tokenize(gpa, &source, .from(0), &sink, &interner);
    var ast = try @import("../parser/parser.zig").parse(gpa, &source, .from(0), tokens, &sink);
    var resolved = try @import("../sema/resolve.zig").resolveTree(gpa, &ast, &sink);
    var typing = try @import("../sema/typecheck.zig").typecheckTree(gpa, &resolved, &sink);
    var disposals = try @import("../ownership/check.zig").check(gpa, gpa, &resolved.expanded, &resolved.resolution, &typing, &sink);
    var module = (try @import("../mir/lower.zig").lowerProgram(gpa, &resolved.expanded, &resolved.resolution, &typing, &disposals, &sink, .program)).?;
    try testing.expect(!sink.hasErrors());
    try testing.expectEqual(@as(usize, 2), module.functions.len);
    const functions = try gpa.dupe(Mir, module.functions);
    module.functions = functions;
    var expected: []const u8 = undefined;
    for ([_]usize{ 0, 3 }) |prefix| {
        var table: FileTable = .{};
        for (0..prefix) |_| _ = try table.add(gpa, .{ .path = "unreferenced.lin", .text = "" });
        _ = try table.add(gpa, source);
        _ = try table.add(gpa, source);
        // Reverse file-table order to exercise first use independently of IDs.
        functions[0].file = .from(prefix + 1);
        functions[1].file = .from(prefix);
        module.source_file_count = @intCast(table.count());
        var output: std.Io.Writer.Allocating = .init(gpa);
        try testing.expect(try emit(gpa, &output.writer, &module, &table, &sink, .{}));
        if (prefix == 0) {
            expected = try gpa.dupe(u8, output.written());
            try testing.expectEqual(@as(usize, 2), std.mem.count(u8, expected, "llvm.mlir.global internal constant @linea_file"));
            try testing.expect(std.mem.indexOf(u8, expected, "llvm.mlir.addressof @linea_file0") != null);
            try testing.expect(std.mem.indexOf(u8, expected, "llvm.mlir.addressof @linea_file1") != null);
        } else try testing.expectEqualStrings(expected, output.written());
    }
}

test "emitted locations follow repeated and reordered Unicode source spans" {
    const source: source_mod.Source = .{ .path = "t.lin", .text = "éx\nz" };
    var map = try SourceMap.init(testing.allocator, &source);
    defer map.deinit();
    var buffer: [256]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buffer);
    var emitter: FunctionEmitter = .{
        .link_symbols = &.{},
        .w = &writer,
        .mir = undefined,
        .module = undefined,
        .map = &map,
        .path = source.path,
        .indirect = false,
    };
    for ([_]u32{ 0, 0, 2, 4, 2 }) |offset| try emitter.here(.{ .start = offset, .end = offset });
    try testing.expectEqualStrings(
        " loc(\"t.lin\":1:1)\n" ++
            " loc(\"t.lin\":1:1)\n" ++
            " loc(\"t.lin\":1:2)\n" ++
            " loc(\"t.lin\":2:1)\n" ++
            " loc(\"t.lin\":1:2)\n",
        writer.buffered(),
    );
}

test "a float truncates into an integer between exact bounds" {
    const int32_from_float32 = floating.FloatToIntBounds.of(true, 32, 32);
    try std.testing.expectEqual(@as(f64, 2147483648.0), int32_from_float32.upper);
    try std.testing.expectEqual(@as(f64, -2147483648.0), int32_from_float32.lower);
    try std.testing.expect(int32_from_float32.lower_inclusive);
    const int32_from_float64 = floating.FloatToIntBounds.of(true, 32, 64);
    try std.testing.expectEqual(@as(f64, -2147483649.0), int32_from_float64.lower);
    try std.testing.expect(!int32_from_float64.lower_inclusive);
    try std.testing.expect(floating.FloatToIntBounds.of(true, 64, 64).lower_inclusive);
    const uint8 = floating.FloatToIntBounds.of(false, 8, 32);
    try std.testing.expectEqual(@as(f64, 256.0), uint8.upper);
    try std.testing.expectEqual(@as(f64, -1.0), uint8.lower);
    // Every bound is exact in the source width.
    for ([_]u8{ 32, 64 }) |float_bits| for ([_]u8{ 8, 16, 32, 64 }) |integer_bits| for ([_]bool{ false, true }) |signed| {
        const bounds = floating.FloatToIntBounds.of(signed, integer_bits, float_bits);
        if (float_bits == 32) {
            try std.testing.expectEqual(bounds.upper, @as(f64, @as(f32, @floatCast(bounds.upper))));
            try std.testing.expectEqual(bounds.lower, @as(f64, @as(f32, @floatCast(bounds.lower))));
        }
    };
}

fn computationType(representation: mir_mod.ComputationRepresentation) []const u8 {
    return switch (representation) {
        .integer, .enum_tag, .unit => int_type,
        .boolean => "i1",
        .float => |bits| floatType(bits),
        .code_pointer, .data_pointer => "!llvm.ptr",
        .indirect, .no_value, .invalid => std.debug.panic(
            "compiler defect: {s} is not a scalar computation",
            .{@tagName(std.meta.activeTag(representation))},
        ),
    };
}

fn storageType(representation: mir_mod.StorageRepresentation) []const u8 {
    return switch (representation) {
        .integer => |integer| switch (integer.bits) {
            8 => "i8",
            16 => "i16",
            32 => "i32",
            64 => int_type,
            else => std.debug.panic("compiler defect: integer storage is {d} bits wide", .{integer.bits}),
        },
        .boolean => "i8",
        .float => |bits| floatType(bits),
        .enum_tag, .unit => int_type,
        .code_pointer, .data_pointer => "!llvm.ptr",
        .bytes, .no_value, .invalid => std.debug.panic(
            "compiler defect: {s} is not scalar storage",
            .{@tagName(std.meta.activeTag(representation))},
        ),
    };
}

/// The elements of a static's packed structure, in order: a run of zero
/// bytes wherever the next part does not begin where the last one ended, each
/// part, and a run from the last part to the end of the static's type.
///
/// A packed structure places nothing of its own, so each part sits at the
/// offset its type's layout gives it. The type and the value of a static are
/// both written from this one walk, so their elements agree.
const StaticElements = struct {
    module: *const Module,
    entry: mir_mod.Static,
    at: u32 = 0,
    part: usize = 0,

    const Element = union(enum) { zeros: u32, part: mir_mod.StaticPart };

    fn next(self: *StaticElements) ?Element {
        if (self.part < self.entry.parts.len) {
            const part = self.entry.parts[self.part];
            if (part.offset > self.at) {
                defer self.at = part.offset;
                return .{ .zeros = part.offset - self.at };
            }
            self.part += 1;
            self.at = part.offset + self.module.layoutOf(part.ty).size;
            return .{ .part = part };
        }
        const size = self.module.layoutOf(self.entry.ty).size;
        if (size <= self.at) return null;
        defer self.at = size;
        return .{ .zeros = size - self.at };
    }
};

/// One static's type, named once as `!linea_static{i}` so every operation
/// building the static names it in a word rather than spelling all its parts.
/// A part is held in the storage type a store of it writes.
fn writeStaticType(w: *std.Io.Writer, module: *const Module, entry: mir_mod.Static, i: usize) std.Io.Writer.Error!void {
    try w.print("!linea_static{d} = !llvm.struct<packed (", .{i});
    var elements: StaticElements = .{ .module = module, .entry = entry };
    var first = true;
    while (elements.next()) |element| {
        if (!first) try w.writeAll(", ");
        first = false;
        switch (element) {
            .zeros => |count| try w.print("!llvm.array<{d} x i8>", .{count}),
            .part => |part| try w.writeAll(storageType(module.representationOf(part.ty).storage)),
        }
    }
    try w.writeAll(")>\n");
}

/// One static as a constant global of the type `writeStaticType` names,
/// aligned as the static's type is, so a load of any part is aligned.
///
/// A part is written as a store of its type would write it, and a blob's
/// address as the integer `bytes_addr` produces for it.
fn writeStatic(w: *std.Io.Writer, module: *const Module, entry: mir_mod.Static, i: usize) std.Io.Writer.Error!void {
    try w.print("  llvm.mlir.global internal constant @linea_static{d}() {{addr_space = 0 : i32, alignment = {d} : i64}} : !linea_static{d} {{\n", .{ i, module.layoutOf(entry.ty).alignment, i });
    try w.print("    %s0 = llvm.mlir.undef : !linea_static{d}\n", .{i});
    var elements: StaticElements = .{ .module = module, .entry = entry };
    var n: u32 = 0;
    while (elements.next()) |element| : (n += 1) {
        switch (element) {
            .zeros => |count| try w.print("    %e{d} = llvm.mlir.zero : !llvm.array<{d} x i8>\n", .{ n, count }),
            .part => |part| {
                const representation = module.representationOf(part.ty).storage;
                const t = storageType(representation);
                switch (part.value) {
                    .constant => |value| {
                        if (representation == .float) {
                            const widened: f64 = @bitCast(@as(u64, @intCast(value)));
                            const bits = floatConstantBits(widened, representation.float);
                            try w.print("    %e{d} = llvm.mlir.constant(0x{X} : {s}) : {s}\n", .{ n, bits, t, t });
                        } else {
                            // The part's bits read as a signed integer of its
                            // width: the one spelling of every bit pattern that
                            // width accepts.
                            const shift: u6 = @intCast(64 - module.layoutOf(part.ty).size * 8);
                            const word: u64 = @truncate(@as(u128, @bitCast(value)));
                            const signed: i64 = @as(i64, @bitCast(word << shift)) >> shift;
                            try w.print("    %e{d} = llvm.mlir.constant({d} : {s}) : {s}\n", .{ n, signed, t, t });
                        }
                    },
                    .bytes => |blob| {
                        try w.print("    %a{d} = llvm.mlir.addressof @linea_str{d} : !llvm.ptr\n", .{ n, blob });
                        try w.print("    %e{d} = llvm.ptrtoint %a{d} : !llvm.ptr to {s}\n", .{ n, n, int_type });
                    },
                }
            },
        }
        try w.print("    %s{d} = llvm.insertvalue %e{d}, %s{d}[{d}] : !linea_static{d}\n", .{ n + 1, n, n, n, i });
    }
    try w.print("    llvm.return %s{d} : !linea_static{d}\n", .{ n, i });
    try w.writeAll("  }\n");
}

test "a static is written as its parts with zero runs between them" {
    const gpa = testing.allocator;
    var representations = try mir_mod.TypeRepresentations.of(gpa, TypeId.builtins.len, .{ .computation = .invalid, .storage = .invalid });
    defer representations.deinit(gpa);
    representations.set(.u8, .{ .computation = .{ .integer = .unsigned }, .storage = .{ .integer = .{ .signedness = .unsigned, .bits = 8 } } });
    representations.set(.u64, .{ .computation = .{ .integer = .unsigned }, .storage = .{ .integer = .{ .signedness = .unsigned, .bits = 64 } } });
    const layouts = try gpa.alloc(types_mod.Layout, TypeId.builtins.len);
    defer gpa.free(layouts);
    @memset(layouts, .{ .size = 8, .alignment = 8 });
    layouts[@intFromEnum(TypeId.u8)] = .{ .size = 1, .alignment = 1 };
    // Read as a 24-byte record: a byte, a word naming a blob, and a tail.
    layouts[@intFromEnum(TypeId.i64)] = .{ .size = 24, .alignment = 8 };
    const module: Module = .{
        .functions = &.{},
        .external = &.{},
        .bytes = &.{"tea"},
        .names = &.{},
        .origins = &.{},
        .representations = representations,
        .layouts = layouts,
        .entry = .none,
    };
    const entry: mir_mod.Static = .{ .ty = .i64, .parts = &.{
        .{ .offset = 0, .ty = .u8, .value = .{ .constant = 255 } },
        .{ .offset = 8, .ty = .u64, .value = .{ .bytes = 0 } },
    } };
    var out: std.Io.Writer.Allocating = .init(gpa);
    defer out.deinit();
    try writeStaticType(&out.writer, &module, entry, 3);
    try writeStatic(&out.writer, &module, entry, 3);
    try testing.expectEqualStrings(
        \\!linea_static3 = !llvm.struct<packed (i8, !llvm.array<7 x i8>, i64, !llvm.array<8 x i8>)>
        \\  llvm.mlir.global internal constant @linea_static3() {addr_space = 0 : i32, alignment = 8 : i64} : !linea_static3 {
        \\    %s0 = llvm.mlir.undef : !linea_static3
        \\    %e0 = llvm.mlir.constant(-1 : i8) : i8
        \\    %s1 = llvm.insertvalue %e0, %s0[0] : !linea_static3
        \\    %e1 = llvm.mlir.zero : !llvm.array<7 x i8>
        \\    %s2 = llvm.insertvalue %e1, %s1[1] : !linea_static3
        \\    %a2 = llvm.mlir.addressof @linea_str0 : !llvm.ptr
        \\    %e2 = llvm.ptrtoint %a2 : !llvm.ptr to i64
        \\    %s3 = llvm.insertvalue %e2, %s2[2] : !linea_static3
        \\    %e3 = llvm.mlir.zero : !llvm.array<8 x i8>
        \\    %s4 = llvm.insertvalue %e3, %s3[3] : !linea_static3
        \\    llvm.return %s4 : !linea_static3
        \\  }
        \\
    , out.written());
}

/// Writes bytes as the contents of an MLIR string literal.
///
/// Everything outside printable ASCII, and the quote and the backslash, becomes
/// a two-digit hex escape -- the one escape form the format defines for
/// arbitrary bytes. The array type beside the literal counts decoded bytes, so
/// escaping changes nothing about the length written there.
const writeMlirString = @import("text.zig").writeString;

/// The printed type of one parameter position, read where the function is
/// defined, where an extern is declared, and where any call types its
/// arguments. One routine, because a convention spelled at three sites is
/// three spellings that can disagree, and the disagreement compiles.
fn paramTypeOf(module: *const Module, id: FunctionId, callee: *const Mir, i: usize) []const u8 {
    // A parameter arriving by address is a pointer whatever it holds.
    if (module.arrivesByAddress(callee, i)) return "!llvm.ptr";
    const ty = callee.locals[i];
    if (module.isExternal(id)) return foreignTypeOf(module, ty);
    return computationType(module.representationOf(ty).computation);
}

fn callableParamType(module: *const Module, param: types_mod.CallableParam) []const u8 {
    if (module.parameterByAddress(param)) return "!llvm.ptr";
    const slot_ty = mir_mod.parameterSlotType(module.types.erased(param.ty));
    return computationType(module.representationOf(slot_ty).computation);
}

/// What one function's printed signature answers, or null for nothing --
/// the other half of the convention, read at the same three sites.
///
/// An external answering unit answers nothing, because a C function that sets
/// no return register must not be read as though it had; an indirect answer
/// travels through the caller's storage, not the signature. The entry is not
/// special here: it answers the module's width like any function, because a
/// program may call it like any function, and the runtime's narrower status
/// is the wrapper's business.
fn resultTypeOf(module: *const Module, id: FunctionId, ret: TypeId) ?[]const u8 {
    if (module.returnsIndirectly(id)) return null;
    if (ret == .never) return null;
    if (module.isExternal(id) and ret == .unit) return null;
    if (module.isExternal(id)) return foreignTypeOf(module, ret);
    return computationType(module.representationOf(ret).computation);
}

/// The symbol each function is linked under, by `FunctionId`. An external's
/// is the one its C declaration gives it, where `foreign_symbols` names one,
/// and otherwise its name; every other function's is its name. Resolved once
/// per module, so a reference reads it by index.
fn linkSymbols(gpa: std.mem.Allocator, module: *const Module, foreign_symbols: []const ForeignSymbol) std.mem.Allocator.Error![]const []const u8 {
    var by_name: std.StringHashMapUnmanaged([]const u8) = .empty;
    defer by_name.deinit(gpa);
    for (foreign_symbols) |held| {
        const entry = try by_name.getOrPut(gpa, held.name);
        if (!entry.found_existing) entry.value_ptr.* = held.symbol;
    }
    const out = try gpa.alloc([]const u8, module.functions.len);
    for (out, 0..) |*symbol, i| {
        const id = FunctionId.at(@intCast(i));
        const name = module.nameOf(id);
        symbol.* = if (module.isExternal(id)) by_name.get(name) orelse name else name;
    }
    return out;
}

/// The name a function is emitted under. Read from the module rather than
/// rebuilt, because a name computed twice is a name that can differ, and every
/// reference to a declaration must spell it the way its definition does.
pub fn writeSymbol(w: *std.Io.Writer, module: *const Module, id: FunctionId) std.Io.Writer.Error!void {
    const parts = primarySymbol(module, id);
    std.debug.assert(symbol_names.holds(parts.name));
    if (!module.isExternal(id)) std.debug.assert(parts.name.len <= symbol_names.max_len);
    try writeSymbolName(w, parts.name, parts.prefix);
}

fn writeDisplayedSymbol(w: *std.Io.Writer, module: *const Module, id: FunctionId, display_names: ?[]const ?[]const u8) std.Io.Writer.Error!void {
    if (display_names) |names| if (names[id.index()]) |name| return writeSymbolName(w, name, "");
    return writeSymbol(w, module, id);
}

fn writeDisplayedCallee(w: *std.Io.Writer, module: *const Module, link_symbols: []const []const u8, id: FunctionId, display_names: ?[]const ?[]const u8) std.Io.Writer.Error!void {
    if (!module.isExternal(id)) return writeDisplayedSymbol(w, module, id, display_names);
    return writeCallee(w, module, link_symbols, id);
}

/// A function as its call, its address and an external's declaration name
/// it: an external by the symbol C's declaration links it under, which may be
/// another than its name, and every other function as `writeSymbol` spells it.
fn writeCallee(w: *std.Io.Writer, module: *const Module, link_symbols: []const []const u8, id: FunctionId) std.Io.Writer.Error!void {
    if (!module.isExternal(id)) return writeSymbol(w, module, id);
    std.debug.assert(symbol_names.holds(module.nameOf(id)));
    const symbol = link_symbols[id.index()];
    std.debug.assert(symbol_names.holds(symbol));
    try writeSymbolName(w, symbol, "");
}

/// A symbol reference, quoted where this dialect's bare form cannot spell it.
///
/// What a symbol may hold and what `@name` may hold are two different sets, and
/// the wider one is the object formats'. An instantiation carries brackets and
/// a comma, which every assembler and linker this compiler runs takes -- and
/// which the dialect's bare identifier stops at, reporting a parse error about
/// the character rather than about the name. `@"..."` is the dialect's own
/// answer for exactly that, so a name that needs it gets it.
///
/// Asked of the name rather than of what produced it, because the emitter is
/// handed names from several places and a rule about their origin would be a
/// second thing to keep true.
fn writeSymbolName(
    w: *std.Io.Writer,
    name: []const u8,
    prefix: []const u8,
) std.Io.Writer.Error!void {
    if (bareInDialect(name)) {
        try w.print("{s}{s}", .{ prefix, name });
        return;
    }
    try w.writeByte('"');
    try writeMlirString(w, prefix);
    try writeMlirString(w, name);
    try w.writeByte('"');
}

/// Whether every byte is one the dialect's unquoted `@name` accepts.
fn bareInDialect(name: []const u8) bool {
    for (name) |c| switch (c) {
        'A'...'Z', 'a'...'z', '0'...'9', '_', '.', '$', '-' => {},
        else => return false,
    };
    return true;
}

test "quoted symbol names retain quotes and backslashes as MLIR escapes" {
    var out: std.Io.Writer.Allocating = .init(testing.allocator);
    defer out.deinit();
    try writeSymbolName(&out.writer, "source.\"work\\load\"", "");
    try testing.expectEqualStrings("\"source.\\22work\\5Cload\\22\"", out.written());
    out.clearRetainingCapacity();
    try writeSymbolName(&out.writer, "helper", "lin.");
    try testing.expectEqualStrings("lin.helper", out.written());
}

test "a byte outside printable ascii is a hex escape" {
    var out: std.Io.Writer.Allocating = .init(testing.allocator);
    defer out.deinit();

    try writeMlirString(&out.writer, "a\"b\\c\nd");
    try testing.expectEqualStrings("a\\22b\\5Cc\\0Ad", out.written());
}

test "storage types follow recorded representations" {
    try testing.expectEqualStrings("i64", computationType(.{ .integer = .unsigned }));
    try testing.expectEqualStrings("i1", computationType(.boolean));
    try testing.expectEqualStrings("f64", computationType(.{ .float = 64 }));
    try testing.expectEqualStrings("f32", computationType(.{ .float = 32 }));
    try testing.expectEqualStrings("i8", storageType(.{ .integer = .{ .signedness = .unsigned, .bits = 8 } }));
    try testing.expectEqualStrings("i16", storageType(.{ .integer = .{ .signedness = .signed, .bits = 16 } }));
    try testing.expectEqualStrings("i8", storageType(.boolean));
    try testing.expectEqualStrings("f64", storageType(.{ .float = 64 }));
    try testing.expectEqualStrings("f32", storageType(.{ .float = 32 }));
}

test "an integer is computed wider than its type names" {
    // `[T-Overflow]` is a `check` instruction over a full-width result, so the
    // arithmetic before it is not where overflow is decided. A `UInt8` add
    // printed as `i8` would decide it there instead, and the two answers would
    // differ exactly on the program that overflows.
    try testing.expectEqualStrings(int_type, computationType(.{ .integer = .unsigned }));
    try testing.expectEqualStrings(int_type, computationType(.{ .integer = .signed }));
}

test "integer to float emission preserves the recorded source width" {
    const gpa = testing.allocator;
    const source: source_mod.Source = .{ .path = "conversion.lin", .text = "Float64(value)" };
    var map = try SourceMap.init(gpa, &source);
    defer map.deinit();
    const Case = struct { ty: TypeId, width: u8, signedness: mir_mod.Signedness };
    const cases = [_]Case{
        .{ .ty = .i8, .width = 8, .signedness = .signed },
        .{ .ty = .i16, .width = 16, .signedness = .signed },
        .{ .ty = .i32, .width = 32, .signedness = .signed },
        .{ .ty = .i64, .width = 64, .signedness = .signed },
        .{ .ty = .u8, .width = 8, .signedness = .unsigned },
        .{ .ty = .u16, .width = 16, .signedness = .unsigned },
        .{ .ty = .u32, .width = 32, .signedness = .unsigned },
        .{ .ty = .u64, .width = 64, .signedness = .unsigned },
    };
    for (cases) |case| {
        var builder = Mir.Builder.init(gpa);
        defer builder.deinit();
        const block = try builder.addBlock();
        const value = try builder.addInst(block, .{
            .tag = .constant,
            .ty = case.ty,
            .span = Span.empty,
            .data = .{ .constant = 1 },
        });
        const converted = try builder.addInst(block, .{
            .tag = .int_to_float,
            .ty = .f64,
            .span = Span.empty,
            .data = .{ .unary = value },
        });
        _ = try builder.setTerminator(block, .{
            .tag = .ret,
            .ty = .unit,
            .span = Span.empty,
            .data = .{ .unary = converted },
        });
        var mir = try builder.finish(block, .from(0));
        defer mir.deinit(gpa);
        var representations = try mir_mod.TypeRepresentations.of(gpa, TypeId.builtins.len, .{ .computation = .invalid, .storage = .invalid });
        defer representations.deinit(gpa);
        representations.set(case.ty, .{
            .computation = .{ .integer = case.signedness },
            .storage = .{ .integer = .{ .signedness = case.signedness, .bits = case.width } },
        });
        representations.set(.f64, .{ .computation = .{ .float = 64 }, .storage = .{ .float = 64 } });
        const module: Module = .{
            .functions = &.{},
            .external = &.{},
            .bytes = &.{},
            .names = &.{},
            .origins = &.{},
            .representations = representations,
            .layouts = &.{},
            .entry = .none,
        };
        var out: std.Io.Writer.Allocating = .init(gpa);
        defer out.deinit();
        var emitter: FunctionEmitter = .{
            .link_symbols = &.{},
            .w = &out.writer,
            .mir = &mir,
            .module = &module,
            .map = &map,
            .path = source.path,
            .indirect = false,
        };
        try emitter.inst(converted);
        const expected = try std.fmt.allocPrint(gpa, ": i{d} to f64", .{case.width});
        defer gpa.free(expected);
        try testing.expect(std.mem.indexOf(u8, out.written(), expected) != null);
        const operation = if (case.signedness == .signed) "arith.sitofp" else "arith.uitofp";
        try testing.expect(std.mem.indexOf(u8, out.written(), operation) != null);
        if (case.width == 64) try testing.expect(std.mem.indexOf(u8, out.written(), "arith.trunci") == null);
    }
}

test "borrow aliases survive named and payload pointer stores" {
    const gpa = testing.allocator;
    var types = try types_mod.Typing.Builder.init(gpa);
    defer types.deinit();
    const observed = try types.borrowOf(.u64);
    var builder = Mir.Builder.init(gpa);
    defer builder.deinit();
    const block = try builder.addBlock();
    const owner = try builder.addLocal(.u64, .value);
    const saved = try builder.addLocal(observed, .value);
    const address = try builder.addInst(block, .{
        .tag = .addr_of,
        .result_role = .managed_address,
        .ty = .u64,
        .span = Span.empty,
        .data = .{ .local = owner },
    });
    const view = try builder.addInst(block, .{
        .tag = .borrow,
        .ty = observed,
        .span = Span.empty,
        .data = .{ .unary = address },
    });
    const named = try builder.addInst(block, .{
        .tag = .store,
        .ty = observed,
        .span = Span.empty,
        .data = .{ .store = .{ .local = saved, .value = view } },
    });
    const destination = try builder.addInst(block, .{
        .tag = .addr_of,
        .result_role = .managed_address,
        .ty = observed,
        .span = Span.empty,
        .data = .{ .local = saved },
    });
    const payload = try builder.addInst(block, .{
        .tag = .store_indirect,
        .ty = observed,
        .span = Span.empty,
        .data = .{ .binary = .{ .lhs = destination, .rhs = view } },
    });
    _ = try builder.setTerminator(block, .{
        .tag = .ret,
        .ty = .unit,
        .span = Span.empty,
        .data = .{ .unary = view },
    });
    var mir = try builder.finish(block, .from(0));
    defer mir.deinit(gpa);
    const layouts = try gpa.alloc(types_mod.Layout, types.pool.items.len);
    defer gpa.free(layouts);
    @memset(layouts, .{ .size = 8, .alignment = 8 });
    var representations = try mir_mod.deriveRepresentations(gpa, &types.view(), layouts);
    defer representations.deinit(gpa);
    const module: Module = .{
        .functions = &.{},
        .external = &.{},
        .bytes = &.{},
        .names = &.{},
        .origins = &.{},
        .types = types.view(),
        .representations = representations,
        .layouts = layouts,
        .entry = .none,
    };
    const source: source_mod.Source = .{ .path = "borrow.lin", .text = "borrow owner" };
    var map = try SourceMap.init(gpa, &source);
    defer map.deinit();
    var output: std.Io.Writer.Allocating = .init(gpa);
    defer output.deinit();
    var emitter: FunctionEmitter = .{
        .link_symbols = &.{},
        .w = &output.writer,
        .mir = &mir,
        .module = &module,
        .map = &map,
        .path = source.path,
        .indirect = false,
    };
    try emitter.inst(named);
    try emitter.inst(payload);
    try testing.expectEqual(@as(usize, 2), std.mem.count(u8, output.written(), "llvm.store %s0, %s1 : !llvm.ptr, !llvm.ptr"));
}

test "checked wide multiplication does not introduce division" {
    const source: source_mod.Source = .{ .path = "multiply.lin", .text = "lhs * rhs" };
    var map = try SourceMap.init(testing.allocator, &source);
    defer map.deinit();
    const span: Span = .{ .start = 4, .end = 5 };

    for ([_]bool{ false, true }) |signed| {
        const ty: TypeId = if (signed) .i64 else .u64;
        var builder = Mir.Builder.init(testing.allocator);
        defer builder.deinit();
        const block = try builder.addBlock();
        const lhs = try builder.addInst(block, .{
            .tag = .constant,
            .ty = ty,
            .span = span,
            .data = .{ .constant = 3 },
        });
        const rhs = try builder.addInst(block, .{
            .tag = .constant,
            .ty = ty,
            .span = span,
            .data = .{ .constant = 4 },
        });
        const product = try builder.addInst(block, .{
            .tag = .mul,
            .ty = ty,
            .span = span,
            .data = .{ .binary = .{ .lhs = lhs, .rhs = rhs } },
        });
        _ = try builder.setTerminator(block, .{
            .tag = .ret,
            .ty = .unit,
            .span = span,
            .data = .{ .unary = product },
        });
        var mir = try builder.finish(block, .from(0));
        defer mir.deinit(testing.allocator);
        var out: std.Io.Writer.Allocating = .init(testing.allocator);
        defer out.deinit();
        var emitter: FunctionEmitter = .{
            .link_symbols = &.{},
            .w = &out.writer,
            .mir = &mir,
            .module = undefined,
            .map = &map,
            .path = source.path,
            .indirect = false,
        };
        try emitter.overflow64(product, signed, .overflow, span);
        try testing.expect(std.mem.indexOf(u8, out.written(), "arith.div") == null);
        try testing.expect(std.mem.indexOf(u8, out.written(), "cf.cond_br") != null);
        try testing.expect(std.mem.indexOf(u8, out.written(), "func.call @" ++ runtime_symbols.trap) != null);
        try testing.expect(std.mem.indexOf(u8, out.written(), "loc(\"multiply.lin\":1:5)") != null);
    }
}

test "aggregate tail calls use the final return destination only across an empty exit" {
    const gpa = testing.allocator;
    const Shape = enum { direct, copied_join, work_after_call, managed_destination };
    for (std.enums.values(Shape)) |shape| {
        var types = try types_mod.Typing.Builder.init(gpa);
        defer types.deinit();
        const aggregate = try types.arrayOf(.u64, 2);
        const signature = try types.internCallable(&.{.{
            .spelling = "input",
            .convention = .inout,
            .ty = aggregate,
            .default = .absent,
        }}, aggregate, &.{}, .read);
        var builder = Mir.Builder.init(gpa);
        defer builder.deinit();
        builder.return_type = aggregate;
        builder.signature = signature;
        const input = try builder.addLocal(aggregate, .managed_address);
        builder.param_count = 1;
        const result_slot = try builder.addLocal(aggregate, .value);
        const first = try builder.addBlock();
        const join = if (shape == .direct) first else try builder.addBlock();
        const argument = try builder.addInst(first, .{
            .tag = .load,
            .result_role = .managed_address,
            .ty = aggregate,
            .span = Span.empty,
            .data = .{ .local = input },
        });
        const destination = if (shape == .managed_destination) argument else try builder.addInst(first, .{
            .tag = .addr_of,
            .result_role = .managed_address,
            .ty = aggregate,
            .span = Span.empty,
            .data = .{ .local = result_slot },
        });
        const call = try builder.addCall(first, .managed_address, aggregate, Span.empty, .at(0), &.{argument});
        if (shape != .direct) {
            _ = try builder.addInst(first, .{
                .tag = .copy_value,
                .ty = aggregate,
                .span = Span.empty,
                .data = .{ .binary = .{ .lhs = destination, .rhs = call } },
            });
            if (shape == .work_after_call) {
                _ = try builder.addInst(first, .{
                    .tag = .copy_value,
                    .ty = aggregate,
                    .span = Span.empty,
                    .data = .{ .binary = .{ .lhs = argument, .rhs = destination } },
                });
            }
            _ = try builder.setTerminator(first, .{
                .tag = .jump,
                .ty = .unit,
                .span = Span.empty,
                .data = .{ .target = join },
            });
        }
        const returned = if (shape == .copied_join) try builder.addInst(join, .{
            .tag = .addr_of,
            .result_role = .managed_address,
            .ty = aggregate,
            .span = Span.empty,
            .data = .{ .local = result_slot },
        }) else if (shape == .direct) call else destination;
        _ = try builder.setTerminator(join, .{
            .tag = .ret,
            .ty = .unit,
            .span = Span.empty,
            .data = .{ .unary = returned },
        });
        var mir = try builder.finish(first, .from(0));
        defer mir.deinit(gpa);
        var functions = [_]Mir{mir};
        var names = [_][]const u8{"tail"};
        const layouts = try gpa.alloc(types_mod.Layout, types.pool.items.len);
        defer gpa.free(layouts);
        @memset(layouts, .{ .size = 8, .alignment = 8 });
        layouts[aggregate.index()] = .{ .size = 16, .alignment = 8, .indirect = true };
        var representations = try mir_mod.deriveRepresentations(gpa, &types.view(), layouts);
        defer representations.deinit(gpa);
        const module: Module = .{
            .functions = &functions,
            .external = &.{false},
            .bytes = &.{},
            .names = &names,
            .origins = &.{},
            .types = types.view(),
            .representations = representations,
            .layouts = layouts,
            .entry = .none,
        };
        const source: source_mod.Source = .{ .path = "tail.lin", .text = "tail(input)" };
        var map = try SourceMap.init(gpa, &source);
        defer map.deinit();
        var output: std.Io.Writer.Allocating = .init(gpa);
        defer output.deinit();
        const link_symbols = try linkSymbols(gpa, &module, &.{});
        defer gpa.free(link_symbols);
        try emitFunction(gpa, &output.writer, &module, &mir, &map, source.path, .at(0), 0, .{}, link_symbols, null);
        const forwards = shape == .direct or shape == .copied_join;
        try testing.expectEqual(forwards, std.mem.indexOf(u8, output.written(), "func.call @lin.tail(%sret,") != null);
        try testing.expectEqual(!forwards, std.mem.indexOf(u8, output.written(), "%rs") != null);
        if (forwards) try testing.expect(std.mem.indexOf(u8, output.written(), "llvm.intr.memcpy") == null);
    }
}

test "columnar transfers and the indirect call ABI use the physical extent" {
    const gpa = testing.allocator;
    var types = try types_mod.Typing.Builder.init(gpa);
    defer types.deinit();
    const row = try types.addStruct("Particle", .copyable, &.{
        .{ .name = "id", .ty = .u8 },
        .{ .name = "mass", .ty = .u64 },
        .{ .name = "kind", .ty = .u8 },
    });
    const array = try types.arrayOf(row, 2);
    const storage: types_mod.StorageType = .{ .ty = array, .array = .columnar };

    var builder = Mir.Builder.init(gpa);
    defer builder.deinit();
    builder.return_type = array;
    builder.return_array = .columnar;
    builder.signature = try types.internCallable(&.{.{
        .spelling = "input",
        .convention = .sink,
        .ty = array,
        .default = .absent,
    }}, array, &.{}, .read);
    builder.param_count = 1;
    const input = try builder.addStorageLocal(storage, .value);
    const result = try builder.addStorageLocal(storage, .value);
    const block = try builder.addBlock();
    const argument = try builder.addInst(block, .{
        .tag = .addr_of,
        .result_role = .managed_address,
        .ty = array,
        .array_storage = .columnar,
        .span = Span.empty,
        .data = .{ .local = input },
    });
    const destination = try builder.addInst(block, .{
        .tag = .addr_of,
        .result_role = .managed_address,
        .ty = array,
        .array_storage = .columnar,
        .span = Span.empty,
        .data = .{ .local = result },
    });
    const call = try builder.addCall(block, .managed_address, array, Span.empty, .at(0), &.{argument});
    builder.insts.items(.array_storage)[call.index()] = .columnar;
    const transfer = try builder.addInst(block, .{
        .tag = .copy_value,
        .ty = array,
        .span = Span.empty,
        .data = .{ .binary = .{ .lhs = destination, .rhs = call } },
    });
    // Keep work after the call so tail forwarding does not elide the
    // return buffer and the transfers this fixture needs to inspect.
    _ = try builder.addInst(block, .{
        .tag = .copy_value,
        .ty = array,
        .span = Span.empty,
        .data = .{ .binary = .{ .lhs = argument, .rhs = destination } },
    });
    const returned = try builder.setTerminator(block, .{
        .tag = .ret,
        .ty = .unit,
        .span = Span.empty,
        .data = .{ .unary = destination },
    });
    var mir = try builder.finish(block, .from(0));
    defer mir.deinit(gpa);
    var functions = [_]Mir{mir};
    var names = [_][]const u8{"columnar_transfer"};
    const typing = types.view();
    const layouts = try gpa.alloc(types_mod.Layout, typing.pool.len);
    defer gpa.free(layouts);
    for (layouts, 0..) |*layout, ordinal| layout.* = typing.layoutOf(@enumFromInt(ordinal));
    var columns = try mir_mod.ColumnLayouts.derive(gpa, &typing, &functions);
    defer columns.deinit(gpa);
    var representations = try mir_mod.deriveRepresentations(gpa, &typing, layouts);
    defer representations.deinit(gpa);
    const module: Module = .{
        .functions = &functions,
        .external = &.{false},
        .bytes = &.{},
        .names = &names,
        .origins = &.{},
        .types = typing,
        .representations = representations,
        .layouts = layouts,
        .column_layouts = columns,
        .entry = .none,
    };
    try testing.expectEqual(@as(u32, 48), module.layoutOf(array).size);
    try testing.expectEqual(@as(u32, 32), module.layoutOfStorage(storage).size);
    const source: source_mod.Source = .{ .path = "columnar.lin", .text = "copy(input)" };
    var map = try SourceMap.init(gpa, &source);
    defer map.deinit();
    var output: std.Io.Writer.Allocating = .init(gpa);
    defer output.deinit();
    const symbols = try linkSymbols(gpa, &module, &.{});
    defer gpa.free(symbols);
    try emitFunction(gpa, &output.writer, &module, &mir, &map, source.path, .at(0), 0, .{}, symbols, null);

    try testing.expect(std.mem.indexOf(u8, output.written(), "%pl0 = arith.constant 32 : i64") != null);
    for ([_][]const u8{ "rz", "cl", "rl" }, [_]InstId{ call, transfer, returned }) |prefix, instruction| {
        const expected = try std.fmt.allocPrint(gpa, "%{s}{d} = arith.constant 32 : i64", .{ prefix, instruction.index() });
        defer gpa.free(expected);
        try testing.expect(std.mem.indexOf(u8, output.written(), expected) != null);
    }
}

test "allocator zero facts require the exact library producer" {
    const program_mod = @import("../syntax/program.zig");
    // A declaration whose types or conventions are not the runtime's is
    // refused before anything is emitted ([T-ExternRuntime]).
    const raw_load = "extern fn linea_raw_load(at: UInt64, len: UInt64, i: UInt64) -> UInt64";
    const cases = [_]struct { module: []const u8 = "mem", declaration: []const u8, load: []const u8 = raw_load, facts: bool = false, refused: bool = false }{
        .{ .declaration = "extern fn linea_alloc(size: UInt64, align: UInt64) -> UInt64", .facts = true },
        // Only `mem` declares the allocator; another module's declaration is
        // refused before it could produce anything.
        .{ .module = "text", .declaration = "extern fn linea_alloc(size: UInt64, align: UInt64) -> UInt64", .refused = true },
        .{ .declaration = "fn linea_alloc(size: UInt64, align: UInt64) -> UInt64 { size + align }" },
        // A parameter's name is a label, so a renamed one is still the producer.
        .{ .declaration = "extern fn linea_alloc(bytes: UInt64, align: UInt64) -> UInt64", .facts = true },
        // So is a storage primitive: a renamed parameter still lowers every
        // call to a checked access, and another signature is refused.
        .{ .declaration = "extern fn linea_alloc(size: UInt64, align: UInt64) -> UInt64", .load = "extern fn linea_raw_load(address: UInt64, len: UInt64, i: UInt64) -> UInt64", .facts = true },
        .{ .declaration = "extern fn linea_alloc(size: UInt64, align: UInt64) -> UInt64", .load = "extern fn linea_raw_load(at: UInt64, len: UInt64, i: UInt64) -> UInt32", .facts = true, .refused = true },
        .{ .declaration = "extern fn linea_alloc(size: UInt32, align: UInt64) -> UInt64", .refused = true },
        .{ .declaration = "extern fn linea_alloc(sink size: UInt64, align: UInt64) -> UInt64", .refused = true },
        .{ .declaration = "extern fn linea_alloc(size: UInt64, align: UInt64 = 8) -> UInt64" },
        .{ .declaration = "extern fn linea_alloc(size: UInt64, align: UInt64) -> UInt32", .refused = true },
    };
    for (cases) |case| {
        var arena = std.heap.ArenaAllocator.init(testing.allocator);
        defer arena.deinit();
        const gpa = arena.allocator();
        const text = if (case.facts)
            try std.fmt.allocPrint(gpa, "{s}\n{s}\n" ++
                "fn main() -> UInt8 {{ let at = linea_alloc(64, 8); UInt8(linea_raw_load(at, 64, 8)) }}", .{ case.declaration, case.load })
        else
            try std.fmt.allocPrint(gpa, "{s}\nfn main() -> UInt8 {{ UInt8(linea_alloc(64, 8)) }}", .{case.declaration});
        const source: source_mod.Source = .{ .path = "allocator.lin", .text = text };
        var sink = Sink.init(gpa);
        var interner: @import("../support/interner.zig").Interner = .empty;
        const tokens = try @import("../lexer/lexer.zig").tokenize(gpa, &source, .from(0), &sink, &interner);
        const ast = try @import("../parser/parser.zig").parse(gpa, &source, .from(0), tokens, &sink);
        var modules = [_]program_mod.Module{.{
            .name = case.module,
            .dir = "std/mem",
            .files = &.{.from(0)},
            .decls = .{ .start = 0, .end = ast.declCount() },
            .imports = &.{},
            .library = true,
            .externs = true,
        }};
        const program: program_mod.Program = .{ .modules = &modules, .ast = ast };
        var resolved = try @import("../sema/resolve.zig").resolve(gpa, &program, &interner, &sink, .program);
        var typing = try @import("../sema/typecheck.zig").typecheck(gpa, &resolved.expanded, &resolved.resolution, &sink);
        // The fixture loads at a plain number where the library passes
        // `address.raw` of an address, and has no `address` module to make
        // one, so [T-RawAddress] refuses the load; the producer's facts are
        // asked of the other diagnostics.
        var others: std.ArrayList(@import("../diagnostics/diagnostic.zig").Diagnostic) = .empty;
        var refused_address = false;
        for (sink.list.items) |diagnostic| {
            if (diagnostic.code == .t_raw_address) refused_address = true else try others.append(gpa, diagnostic);
        }
        try testing.expectEqual(case.facts, refused_address);
        if (case.refused) {
            try testing.expectEqual(@as(usize, 1), others.items.len);
            try testing.expectEqual(@import("../diagnostics/diagnostic.zig").Code.t_extern_runtime, others.items[0].code);
            continue;
        }
        try testing.expectEqual(@as(usize, 0), others.items.len);
        sink = Sink.init(gpa);
        var disposals = try @import("../ownership/check.zig").check(gpa, gpa, &resolved.expanded, &resolved.resolution, &typing, &sink);
        try testing.expectEqual(@as(u32, 0), sink.error_count);
        const module = (try @import("../mir/lower.zig").lowerProgram(gpa, &resolved.expanded, &resolved.resolution, &typing, &disposals, &sink, .program)).?;
        var table: FileTable = .{};
        _ = try table.add(gpa, source);
        var out: std.Io.Writer.Allocating = .init(gpa);
        const emitted = try emit(gpa, &out.writer, &module, &table, &sink, .{});
        if (!emitted) {
            std.debug.print("\nallocator fixture: {s}\n", .{case.declaration});
            for (sink.list.items) |diagnostic| std.debug.print("{s}\n", .{diagnostic.message});
        }
        try testing.expect(emitted);
        try testing.expectEqual(@as(usize, if (case.facts) 8 else 0), std.mem.count(u8, out.written(), "func.call @llvm.assume("));
        try testing.expectEqual(@as(usize, if (case.facts) 9 else 0), std.mem.count(u8, out.written(), "func.call @llvm.is.constant.i1("));
        try testing.expect(std.mem.indexOf(u8, out.written(), "func.call @linea_alloc(") != null or !std.mem.startsWith(u8, case.declaration, "extern"));
        if (case.facts) {
            try testing.expectEqual(@as(usize, 1), std.mem.count(u8, out.written(), "= llvm.getelementptr %ib"));
            try testing.expect(std.mem.indexOf(u8, out.written(), "getelementptr inbounds") == null);
            for ([_]FunctionId{ .at(@intCast(module.functions.len)), module.entry }) |invalid| {
                var bad = module;
                bad.zeroed_allocator = invalid;
                var rejected = Sink.init(gpa);
                try testing.expect(!try verify(gpa, &bad, &rejected));
                try testing.expect(rejected.hasErrors());
            }
            var bad = module;
            bad.types.callable_params = try gpa.dupe(types_mod.CallableParam, module.types.callable_params);
            const signature = bad.types.get(module.functionOf(module.zeroed_allocator).signature).callable;
            @constCast(bad.types.callable_params)[signature.first_param].convention = .sink;
            var rejected = Sink.init(gpa);
            try testing.expect(!try verify(gpa, &bad, &rejected));
            try testing.expect(rejected.hasErrors());
        }
    }
}

test "compiled migration task starts retain a guarded weak pinned fallback" {
    var output: std.Io.Writer.Allocating = .init(testing.allocator);
    defer output.deinit();
    try emitTaskStartFallback(&output.writer, null);
    try testing.expect(std.mem.indexOf(u8, output.written(), "func.func @linea_task_start_migratable(") != null);
    try testing.expect(std.mem.indexOf(u8, output.written(), "llvm.linkage = #llvm.linkage<weak>") != null);
    try testing.expect(std.mem.indexOf(u8, output.written(), "\"noinline\"") != null);
    const guard = std.mem.indexOf(u8, output.written(), "func.call @linea_fiber_restrict_current()") orelse return error.TestExpectedGuard;
    const fallback = std.mem.indexOf(u8, output.written(), "func.call @linea_task_start(") orelse return error.TestExpectedFallback;
    try testing.expect(guard < fallback);
    try testing.expect(std.mem.indexOf(u8, output.written(), ": (i64, !llvm.ptr, !llvm.ptr, i64, i64, i64) -> i64") != null);
}

test "migration fallback carries the selected sanitizer instrumentation" {
    for ([_]Sanitizer{ .address, .thread }) |sanitize| {
        var output: std.Io.Writer.Allocating = .init(testing.allocator);
        defer output.deinit();
        try emitTaskStartFallback(&output.writer, sanitize);
        try testing.expect(std.mem.indexOf(u8, output.written(), sanitize.attribute()) != null);
        try testing.expect(std.mem.indexOf(u8, output.written(), "\"noinline\"") != null);
    }
}

test "task-body migration eligibility excludes releases, native targets and object emission" {
    const gpa = testing.allocator;
    var types = try types_mod.Typing.Builder.init(gpa);
    defer types.deinit();
    const layouts = try gpa.alloc(types_mod.Layout, types.pool.items.len);
    defer gpa.free(layouts);
    @memset(layouts, .{ .size = 8, .alignment = 8 });
    var representations = try mir_mod.deriveRepresentations(gpa, &types.view(), layouts);
    defer representations.deinit(gpa);
    const Case = struct {
        symbol: []const u8 = "linea_task_start",
        enabled: bool = true,
        external_start: bool = true,
        external_body: bool = false,
        runtime_only: bool = true,
        linked_symbol: ?[]const u8 = null,
        body_slot: usize = 1,
        expected: bool = false,
    };
    for ([_]Case{
        .{ .expected = true },
        .{ .enabled = false },
        .{ .external_body = true },
        .{ .body_slot = 2 },
        .{ .body_slot = 0 },
        .{ .symbol = "linea_owner_call" },
        .{ .symbol = "user_native_start" },
        .{ .external_start = false },
        .{ .runtime_only = false },
        .{ .linked_symbol = "other_start" },
        .{ .linked_symbol = "linea_task_start", .expected = true },
    }) |case| {
        var builder = Mir.Builder.init(gpa);
        defer builder.deinit();
        const block = try builder.addBlock();
        const zero = try builder.addInst(block, .{ .tag = .constant, .ty = .u64, .span = Span.empty, .data = .{ .constant = 0 } });
        const body = try builder.addForeignFunctionAddr(block, .unit, Span.empty, .at(1));
        var arguments = [_]InstId{ zero, zero, zero, zero, zero, zero };
        arguments[case.body_slot] = body;
        const call = try builder.addCall(block, .value, .unit, Span.empty, .at(0), &arguments);
        if (!case.runtime_only) _ = try builder.addCall(block, .value, .unit, Span.empty, .at(2), &.{body});
        _ = try builder.setTerminator(block, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = call } });
        var mir = try builder.finish(block, .from(0));
        defer mir.deinit(gpa);
        var functions = [_]Mir{ mir, mir, mir };
        var names = [_][]const u8{ case.symbol, "compiled_task_body", "user_observe" };
        const module: Module = .{
            .functions = &functions,
            .external = &.{ case.external_start, case.external_body, true },
            .bytes = &.{},
            .names = &names,
            .origins = &.{},
            .types = types.view(),
            .representations = representations,
            .layouts = layouts,
            .entry = .none,
        };
        const callbacks = try runtimeCallbacks(gpa, &module, &mir);
        defer gpa.free(callbacks);
        const aliases: []const ForeignSymbol = if (case.linked_symbol) |linked| &.{.{ .name = "linea_task_start", .symbol = linked }} else &.{};
        try testing.expectEqual(case.expected, migratableTaskStart(&module, &mir, call, callbacks, .{ .migratable_task_entries = case.enabled, .foreign_symbols = aliases }));
    }
}

test "native migration guards defer only to explicit neutral or runtime-guarded entries" {
    for (std.enums.values(runtime_symbols.MigrationContract)) |contract| {
        var output: std.Io.Writer.Allocating = .init(testing.allocator);
        defer output.deinit();
        var signature = runtime_symbols.fiber_restrict_signature;
        signature.migration_contract = contract;
        try writeMigrationGuard(&output.writer, signature);
        try testing.expectEqual(@as(usize, if (contract == .neutral or contract == .runtime_guarded) 0 else 1), std.mem.count(u8, output.written(), "func.call @linea_fiber_restrict_current()"));
    }
}

test "a parameter of a C-callable entry is widened or made canonical as its type requires, and not otherwise" {
    const gpa = testing.allocator;
    var types = try types_mod.Typing.Builder.init(gpa);
    defer types.deinit();
    const layouts = try gpa.alloc(types_mod.Layout, types.pool.items.len);
    defer gpa.free(layouts);
    @memset(layouts, .{ .size = 8, .alignment = 8 });
    var representations = try mir_mod.deriveRepresentations(gpa, &types.view(), layouts);
    defer representations.deinit(gpa);

    // A narrow integer, an integer of the body's own width and a float, each
    // by value.
    var builder = Mir.Builder.init(gpa);
    defer builder.deinit();
    for ([_]TypeId{ .u8, .u64, .f64 }) |ty| _ = try builder.addLocal(ty, .value);
    // And a float handed over by address, as an `inout` parameter is.
    _ = try builder.addLocal(.f64, .managed_address);
    builder.param_count = 4;
    const block = try builder.addBlock();
    _ = try builder.setTerminator(block, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = .none } });
    var mir = try builder.finish(block, .from(0));
    defer mir.deinit(gpa);
    var functions = [_]Mir{mir};
    var names = [_][]const u8{"target"};
    const module: Module = .{
        .functions = &functions,
        .external = &.{false},
        .bytes = &.{},
        .names = &names,
        .origins = &.{},
        .types = types.view(),
        .representations = representations,
        .layouts = layouts,
        .entry = .none,
    };

    const narrow = ForeignParameter.of(&module, &mir, 0);
    const wide = ForeignParameter.of(&module, &mir, 1);
    const float = ForeignParameter.of(&module, &mir, 2);
    try testing.expect(narrow.widened and narrow.canonical == .none);
    try testing.expect(!wide.widened and wide.canonical == .none);
    try testing.expect(!float.widened and float.canonical == .value);
    try testing.expect(!narrow.by_address and !wide.by_address and !float.by_address);

    const body = try ForeignBody.of(gpa, &module, &mir, .called_back);
    defer body.deinit(gpa);
    try testing.expectEqual(@as(?[]const u8, null), body.broken(&module, &mir, .called_back));
    try testing.expectEqualSlices(ForeignArgument, &.{ .widened, .as_given, .canonical, .as_given }, body.arguments);
    const lent = ForeignParameter.of(&module, &mir, 3);
    try testing.expect(lent.by_address and !lent.widened and lent.canonical == .at_address);

    // A step added before the call that the boundary does not ask for: one
    // naming no parameter, a by-address float made canonical as a value, and
    // a by-value float made canonical at an address.
    for ([_]ForeignStep{ .{ .widen = 4 }, .{ .widen = 9 }, .{ .canonical_at = 7 }, .{ .canonical_value = 3 }, .{ .canonical_at = 2 } }) |extra| {
        const more = try std.mem.concat(gpa, ForeignStep, &.{ &.{body.steps[0]}, &.{extra}, body.steps[1..] });
        defer gpa.free(more);
        const padded: ForeignBody = .{ .steps = more, .arguments = body.arguments };
        try testing.expect(padded.broken(&module, &mir, .called_back) != null);
    }
    // The by-address float's own step taken out is refused too.
    for (body.steps, 0..) |step, at| if (std.meta.activeTag(step) == .canonical_at) {
        const fewer = try std.mem.concat(gpa, ForeignStep, &.{ body.steps[0..at], body.steps[at + 1 ..] });
        defer gpa.free(fewer);
        const without: ForeignBody = .{ .steps = fewer, .arguments = body.arguments };
        try testing.expect(without.broken(&module, &mir, .called_back) != null);
    };
    // Passing the body what C handed over, in place of what the entry made
    // of it, is refused for the narrow integer and for the float.
    for ([_]usize{ 0, 2 }) |index| {
        const raw = try gpa.dupe(ForeignArgument, body.arguments);
        defer gpa.free(raw);
        raw[index] = .as_given;
        const damaged: ForeignBody = .{ .steps = body.steps, .arguments = raw };
        try testing.expect(damaged.broken(&module, &mir, .called_back) != null);
    }
    // So is preparing a parameter twice.
    for (body.steps, 0..) |step, at| switch (step) {
        .widen, .canonical_value => {
            const twice = try std.mem.concat(gpa, ForeignStep, &.{ body.steps[0 .. at + 1], body.steps[at..] });
            defer gpa.free(twice);
            const doubled: ForeignBody = .{ .steps = twice, .arguments = body.arguments };
            try testing.expect(doubled.broken(&module, &mir, .called_back) != null);
        },
        else => {},
    };
    // Widening the integer that already has the body's width is refused too.
    const widened = try std.mem.concat(gpa, ForeignStep, &.{ &.{body.steps[0]}, &.{ForeignStep{ .widen = 1 }}, body.steps[1..] });
    defer gpa.free(widened);
    const over: ForeignBody = .{ .steps = widened, .arguments = body.arguments };
    try testing.expect(over.broken(&module, &mir, .called_back) != null);
}

test "foreign frame guards balance calls and C entries while runtime callbacks stay switchable" {
    const gpa = testing.allocator;
    var types = try types_mod.Typing.Builder.init(gpa);
    defer types.deinit();
    const layouts = try gpa.alloc(types_mod.Layout, types.pool.items.len);
    defer gpa.free(layouts);
    @memset(layouts, .{ .size = 8, .alignment = 8 });
    var representations = try mir_mod.deriveRepresentations(gpa, &types.view(), layouts);
    defer representations.deinit(gpa);
    const source: source_mod.Source = .{ .path = "foreign.lin", .text = "foreign_call()" };
    var map = try SourceMap.init(gpa, &source);
    defer map.deinit();
    for ([_]TypeId{ .unit, .u8, .f64, .never }) |ty| {
        var builder = Mir.Builder.init(gpa);
        defer builder.deinit();
        builder.return_type = ty;
        const block = try builder.addBlock();
        const address = try builder.addForeignFunctionAddr(block, .unit, Span.empty, .at(1));
        const call = try builder.addCall(block, .value, ty, Span.empty, .at(0), &.{address});
        _ = try builder.setTerminator(block, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = call } });
        var mir = try builder.finish(block, .from(0));
        defer mir.deinit(gpa);
        // The call has no typed parameters; its callback argument is only read
        // by the boundary classifier below, then removed for call emission.
        var functions = [_]Mir{ mir, mir };
        var names = [_][]const u8{ "foreign_call", "target" };
        const module: Module = .{
            .functions = &functions,
            .external = &.{ true, false },
            .bytes = &.{},
            .names = &names,
            .origins = &.{},
            .types = types.view(),
            .representations = representations,
            .layouts = layouts,
            .entry = .none,
        };
        {
            const callbacks = try runtimeCallbacks(gpa, &module, &mir);
            defer gpa.free(callbacks);
            try testing.expect(!isRuntimeCallback(callbacks, address));
        }
        names[0] = "linea_task_start";
        {
            const callbacks = try runtimeCallbacks(gpa, &module, &mir);
            defer gpa.free(callbacks);
            try testing.expect(isRuntimeCallback(callbacks, address));
        }
        // The same target reached through another user extern requires a
        // distinct guarded thunk, even when the runtime also calls it.
        names[0] = "foreign_call";
        @constCast(mir.extra)[0] = .at(0);
        for ([_]struct { symbol: []const u8, trusted: bool, pins: bool }{
            .{ .symbol = "foreign_call", .trusted = false, .pins = false },
            .{ .symbol = "linea_errno", .trusted = true, .pins = true },
            .{ .symbol = "linea_available_parallelism", .trusted = true, .pins = false },
        }) |boundary| {
            const trusted = boundary.trusted;
            names[0] = boundary.symbol;
            var out: std.Io.Writer.Allocating = .init(gpa);
            defer out.deinit();
            var emitter: FunctionEmitter = .{
                .link_symbols = &names,
                .w = &out.writer,
                .mir = &mir,
                .module = &module,
                .map = &map,
                .path = source.path,
                .indirect = false,
            };
            try emitter.call(call, ty == .never);
            try testing.expectEqual(@as(usize, if (trusted) 0 else 1), std.mem.count(u8, out.written(), "func.call @linea_foreign_enter()"));
            try testing.expectEqual(@as(usize, if (trusted or ty == .never) 0 else 1), std.mem.count(u8, out.written(), "func.call @linea_foreign_leave()"));
            try testing.expectEqual(@as(usize, if (boundary.pins) 1 else 0), std.mem.count(u8, out.written(), "func.call @linea_fiber_restrict_current()"));
            if (boundary.pins) {
                const guard_at = std.mem.indexOf(u8, out.written(), "func.call @linea_fiber_restrict_current()").?;
                const native_at = std.mem.indexOf(u8, out.written(), "func.call @linea_errno(").?;
                try testing.expect(guard_at < native_at);
            }
            if (ty == .never) try testing.expect(std.mem.indexOf(u8, out.written(), "llvm.unreachable") != null);
        }
        for ([_]ForeignEntry{ .{ .exported = "published" }, .called_back, .runtime_called_back }) |entry| {
            var out: std.Io.Writer.Allocating = .init(gpa);
            defer out.deinit();
            const body = try ForeignBody.of(gpa, &module, &mir, entry);
            defer body.deinit(gpa);
            try emitForeignEntry(&out.writer, &module, &mir, .at(1), entry, null, body, .{});

            // The steps about to be written meet what the boundary requires,
            // and steps with one of them taken out, doubled or moved do not.
            try testing.expectEqual(@as(?[]const u8, null), body.broken(&module, &mir, entry));
            for (0..body.steps.len) |gone| {
                const fewer = try std.mem.concat(gpa, ForeignStep, &.{ body.steps[0..gone], body.steps[gone + 1 ..] });
                defer gpa.free(fewer);
                const damaged: ForeignBody = .{ .steps = fewer, .arguments = body.arguments };
                try testing.expect(damaged.broken(&module, &mir, entry) != null);

                const twice = try std.mem.concat(gpa, ForeignStep, &.{ body.steps[0 .. gone + 1], body.steps[gone..] });
                defer gpa.free(twice);
                const doubled: ForeignBody = .{ .steps = twice, .arguments = body.arguments };
                try testing.expect(doubled.broken(&module, &mir, entry) != null);
            }
            // Narrowing the answer before foreign execution is left is refused.
            for (body.steps, 0..) |step, at| if (step == .leave and at + 1 < body.steps.len and body.steps[at + 1] == .narrow) {
                const swapped = try gpa.dupe(ForeignStep, body.steps);
                defer gpa.free(swapped);
                std.mem.swap(ForeignStep, &swapped[at], &swapped[at + 1]);
                const early: ForeignBody = .{ .steps = swapped, .arguments = body.arguments };
                try testing.expect(early.broken(&module, &mir, entry) != null);
            };
            if (body.steps.len > 2) {
                const moved = try gpa.dupe(ForeignStep, body.steps);
                defer gpa.free(moved);
                std.mem.swap(ForeignStep, &moved[0], &moved[moved.len - 2]);
                const reordered: ForeignBody = .{ .steps = moved, .arguments = body.arguments };
                if (std.meta.activeTag(moved[0]) != std.meta.activeTag(body.steps[0])) {
                    try testing.expect(reordered.broken(&module, &mir, entry) != null);
                }
            }
            // What the plan answers for this entry and this body, and that
            // the entry written does exactly that.
            const plan = ForeignPlan.of(&module, &mir, entry);
            try testing.expectEqual(entry != .runtime_called_back, plan.enters);
            try testing.expectEqual(plan.enters and ty != .never, plan.leaves);
            try testing.expectEqual(ty == .never, plan.never);
            try testing.expectEqual(ty == .u8 or ty == .f64, plan.answers);
            try testing.expectEqual(ty == .u8, plan.narrows);
            try testing.expectEqual(@as(usize, @intFromBool(plan.enters)), std.mem.count(u8, out.written(), "func.call @linea_foreign_enter()"));
            try testing.expectEqual(@as(usize, @intFromBool(plan.leaves)), std.mem.count(u8, out.written(), "func.call @linea_foreign_leave()"));
            try testing.expectEqual(plan.narrows, std.mem.indexOf(u8, out.written(), "arith.trunci %answer") != null);
            if (ty == .never) {
                try testing.expect(std.mem.indexOf(u8, out.written(), "passthrough = [\"noreturn\"]") != null);
                try testing.expect(std.mem.indexOf(u8, out.written(), "llvm.unreachable") != null);
                try testing.expect(std.mem.indexOf(u8, out.written(), "func.return") == null);
            } else if (ty == .u8) {
                try testing.expect(std.mem.indexOf(u8, out.written(), "arith.trunci %answer") != null);
            }
        }
    }
}

/// The runtime identifies the exact bytes submitted to the device. Retain
/// the compiler's mapping for every variant so traces can distinguish
/// specializations and the arithmetic profile selected on the device.
fn writeProfileShaderManifest(gpa: std.mem.Allocator, w: *std.Io.Writer, module: *const Module, images: []const gpu.Image) !void {
    var manifest: std.Io.Writer.Allocating = .init(gpa);
    defer manifest.deinit();
    const out = &manifest.writer;
    try out.writeByte('[');
    var first = true;
    for (images) |image| {
        const parts = [_]?[]const u8{ image.bytes, image.guarded, image.preserve, image.guarded_fma, image.preserve_fma };
        const names = [_][]const u8{ "software", "guarded", "preserve", "guarded-fma", "preserve-fma" };
        for (parts, names) |part, variant| {
            const bytes = part orelse continue;
            try writeProfileShaderRecord(out, module, image, bytes, variant, null, &first);
        }
        if (image.metal_entries) |blob| {
            var entries: @import("gpu/metal_image.zig").Entries = .{ .remaining = blob };
            while (entries.next() catch return error.WriteFailed) |entry|
                try writeProfileShaderRecord(out, module, image, entry.source, "metal", entry.name, &first);
        }
    }
    try out.writeByte(']');
    const json = manifest.written();
    try w.writeAll("  llvm.mlir.global internal constant @linea_profile_images(\"");
    try writeMlirString(w, json);
    try w.print("\\00\") : !llvm.array<{d} x i8>\n", .{json.len + 1});
}

fn writeProfileShaderRecord(out: *std.Io.Writer, module: *const Module, image: gpu.Image, bytes: []const u8, variant: []const u8, entry: ?[]const u8, first: *bool) !void {
    if (!first.*) try out.writeByte(',');
    first.* = false;
    var hash: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(bytes, &hash, .{});
    const hex = std.fmt.bytesToHex(hash, .lower);
    var identity_bytes: [8]u8 = undefined;
    std.mem.writeInt(u64, &identity_bytes, std.hash.Fnv1a_64.hash(bytes), .big);
    const identity = std.fmt.bytesToHex(identity_bytes, .lower);
    try std.json.Stringify.value(.{
        .shader_hash = &identity,
        .sha256 = &hex,
        .function = module.nameOf(image.function),
        .function_id = image.function.index(),
        .other = if (image.other == .none) null else module.nameOf(image.other),
        .kind = @tagName(image.kind),
        .variant = variant,
        .entry = entry,
        .bytes = bytes.len,
    }, .{}, out);
}

fn writeGpuSelector(w: *std.Io.Writer, module: *const Module, images: []const gpu.Image, link_symbols: []const []const u8) !void {
    for (images) |image| {
        const n = image.function.index();
        var suffix: [32]u8 = undefined;
        const identity: gpu.ImageIdentity = .{ .function = image.function, .kind = image.kind, .other = image.other };
        const mode = identity.suffix(&suffix);
        const variants = image.guarded != null;
        std.debug.assert(variants == (image.preserve != null));
        const fma_variants = image.guarded_fma != null or image.preserve_fma != null;
        std.debug.assert(!fma_variants or variants);
        const parts = [_]?[]const u8{ image.bytes, image.guarded, image.preserve, image.guarded_fma, image.preserve_fma, image.metal_entries };
        const descriptor = if (image.metal_entries != null)
            "!llvm.struct<(ptr, i64, i64, ptr, i64, ptr, i64, ptr, i64, ptr, i64, ptr, i64)>"
        else if (fma_variants)
            "!llvm.struct<(ptr, i64, i64, ptr, i64, ptr, i64, ptr, i64, ptr, i64)>"
        else if (variants)
            "!llvm.struct<(ptr, i64, i64, ptr, i64, ptr, i64)>"
        else
            "!llvm.struct<(ptr, i64, i64)>";
        for (parts, 0..) |part, i| {
            const bytes = part orelse continue;
            try w.print("  llvm.mlir.global internal constant @linea_gpu_image{d}{s}_{d}(\"", .{ n, mode, i });
            try writeMlirString(w, bytes);
            try w.print("\") {{alignment = 4 : i64}} : !llvm.array<{d} x i8>\n", .{bytes.len});
        }
        try w.print("  llvm.mlir.global internal constant @linea_gpu_kernel{d}{s}() {{alignment = 8 : i64}} : {s} {{\n", .{ n, mode, descriptor });
        try w.print("    %empty = llvm.mlir.zero : {s}\n", .{descriptor});
        const matrix_tag = if (image.classifiedMatrix())
            32 | (@as(u64, @import("gpu/matmul.zig").classification_minimum) << 32)
        else
            0;
        const abi_kind = if (image.kind.isTyped()) image.kind.base() else image.kind;
        const workgroup_tag: u64 = if (image.kind.base() == .matmul or image.kind == .map_reduce_typed or image.kind == .scan_words) 0 else 1024;
        const tag = @as(u64, @intFromEnum(abi_kind)) | 16 | @as(u64, if (variants) 4 else 0) |
            @as(u64, if (fma_variants) 8 else 0) | matrix_tag | workgroup_tag | gpu.bindingTag(module, image) | @as(u64, if (image.metal_entries != null) 8192 else 0);
        try w.print("    %kind = llvm.mlir.constant({d} : i64) : i64\n    %field0 = llvm.insertvalue %kind, %empty[2] : {s}\n", .{ tag, descriptor });
        var last: usize = 0;
        for (parts, 0..) |part, i| {
            const bytes = part orelse continue;
            const slot = if (i == 0) 0 else 2 * i + 1;
            try w.print("    %image{d} = llvm.mlir.addressof @linea_gpu_image{d}{s}_{d} : !llvm.ptr\n", .{ i, n, mode, i });
            try w.print("    %size{d} = llvm.mlir.constant({d} : i64) : i64\n", .{ i, bytes.len });
            try w.print("    %field{d} = llvm.insertvalue %image{d}, %field{d}[{d}] : {s}\n", .{ last + 1, i, last, slot, descriptor });
            try w.print("    %field{d} = llvm.insertvalue %size{d}, %field{d}[{d}] : {s}\n", .{ last + 2, i, last + 1, slot + 1, descriptor });
            last += 2;
        }
        try w.print("    llvm.return %field{d} : {s}\n  }}\n", .{ last, descriptor });
    }
    for (std.enums.values(gpu.Kind)) |kind| {
        const selector = module.gpuSelector(kind);
        if (selector != .none) try writeGpuLookup(w, module, selector, kind, images, link_symbols);
    }
    for (0..module.functions.len) |i| {
        const id = FunctionId.at(@intCast(i));
        if (module.typedGpuSelector(id)) |kind| try writeGpuLookup(w, module, id, kind, images, link_symbols);
    }
}

// Emit the immutable descriptor once per admitted body and the lookup once
// per concrete width. The only value crossing into Linea is a checked word,
// never a pointer. A zero node count means the callable was not admitted.
fn writeScalarRecordingSelectors(gpa: std.mem.Allocator, w: *std.Io.Writer, module: *const Module, link_symbols: []const []const u8) (std.mem.Allocator.Error || std.Io.Writer.Error)!void {
    const programs = try @import("scalar_recording.zig").collect(gpa, module);
    defer {
        for (programs) |program| program.deinit(gpa);
        gpa.free(programs);
    }
    for (programs, 0..) |program, n| {
        try w.print("  llvm.mlir.global internal constant @linea_scalar_program{d}() {{alignment = 8 : i64}} : !llvm.array<{d} x i64> {{\n", .{ n, program.words.len });
        try w.print("    %a0 = llvm.mlir.zero : !llvm.array<{d} x i64>\n", .{program.words.len});
        for (program.words, 0..) |word, i| {
            try w.print("    %word{d} = llvm.mlir.constant({d} : i64) : i64\n", .{ i, @as(i64, @bitCast(word)) });
            try w.print("    %a{d} = llvm.insertvalue %word{d}, %a{d}[{d}] : !llvm.array<{d} x i64>\n", .{ i + 1, i, i, i, program.words.len });
        }
        try w.print("    llvm.return %a{d} : !llvm.array<{d} x i64>\n  }}\n", .{ program.words.len, program.words.len });
    }
    for (module.functions, 0..) |*selector, ordinal| {
        const selector_id = FunctionId.at(@intCast(ordinal));
        if (!module.scalarRecordingSelector(selector_id)) continue;
        const callable = module.types.get(selector.locals[0]).callable;
        try w.writeAll("  func.func private @");
        try writeCallee(w, module, link_symbols, selector_id);
        try w.writeAll("(%function: !llvm.ptr, %index: i64) -> i64 {\n");
        for (programs, 0..) |program, n| {
            if (module.functionOf(program.function).return_type != callable.result) continue;
            try w.print("    %function{d} = func.constant @", .{n});
            try writeCallee(w, module, link_symbols, program.function);
            try w.writeAll(" : ");
            try writeOrdinaryFunctionType(w, module, program.function);
            try w.print("\n    %pointer{d} = builtin.unrealized_conversion_cast %function{d} : ", .{ n, n });
            try writeOrdinaryFunctionType(w, module, program.function);
            try w.writeAll(" to !llvm.ptr\n");
            try w.print("    %matches{d} = llvm.icmp \"eq\" %function, %pointer{d} : !llvm.ptr\n", .{ n, n });
            try w.print("    cf.cond_br %matches{d}, ^found{d}, ^next{d}\n  ^found{d}:\n", .{ n, n, n, n });
            try w.print("    %length{d} = arith.constant {d} : i64\n", .{ n, program.words.len });
            try w.print("    %fits{d} = arith.cmpi ult, %index, %length{d} : i64\n", .{ n, n });
            try w.print("    cf.cond_br %fits{d}, ^read{d}, ^unavailable\n  ^read{d}:\n", .{ n, n, n });
            try w.print("    %base{d} = llvm.mlir.addressof @linea_scalar_program{d} : !llvm.ptr\n", .{ n, n });
            try w.print("    %at{d} = llvm.getelementptr %base{d}[%index] : (!llvm.ptr, i64) -> !llvm.ptr, i64\n", .{ n, n });
            try w.print("    %word{d} = llvm.load %at{d} : !llvm.ptr -> i64\n    func.return %word{d} : i64\n  ^next{d}:\n", .{ n, n, n, n });
        }
        try w.writeAll("    cf.br ^unavailable\n  ^unavailable:\n    %unavailable = arith.constant 0 : i64\n    func.return %unavailable : i64\n  }\n");
    }
}

test "scalar recording selector emits immutable words and checked host lookup" {
    const gpa = testing.allocator;
    var types = try types_mod.Typing.Builder.init(gpa);
    defer types.deinit();
    const callback = try types.internCallable(&.{.{ .spelling = "value", .convention = .read, .ty = .f32, .default = .absent }}, .f32, &.{}, .read);
    const signature = try types.internCallable(&.{
        .{ .spelling = "body", .convention = .read, .ty = callback, .default = .absent },
        .{ .spelling = "word", .convention = .read, .ty = .u64, .default = .absent },
    }, .u64, &.{}, .read);
    try testing.expect(types.view().validScalarRecordingSelector(types.view().get(signature).callable, null));
    const wrong = try types.internCallable(&.{
        .{ .spelling = "body", .convention = .read, .ty = callback, .default = .absent },
        .{ .spelling = "word", .convention = .read, .ty = .u32, .default = .absent },
    }, .u64, &.{}, .read);
    try testing.expect(!types.view().validScalarRecordingSelector(types.view().get(wrong).callable, null));

    const layouts = try gpa.alloc(types_mod.Layout, types.pool.items.len);
    defer gpa.free(layouts);
    @memset(layouts, .{ .size = 8, .alignment = 8 });
    var representations = try mir_mod.deriveRepresentations(gpa, &types.view(), layouts);
    defer representations.deinit(gpa);

    var square = Mir.Builder.init(gpa);
    defer square.deinit();
    const input = try square.addLocal(.f32, .value);
    square.param_count = 1;
    square.return_type = .f32;
    square.signature = callback;
    const entry = try square.addBlock();
    const value = try square.addInst(entry, .{ .tag = .load, .ty = .f32, .span = .empty, .data = .{ .local = input } });
    const product = try square.addInst(entry, .{ .tag = .mul, .ty = .f32, .span = .empty, .data = .{ .binary = .{ .lhs = value, .rhs = value } } });
    _ = try square.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = .empty, .data = .{ .unary = product } });
    var body = try square.finish(entry, .from(0));
    defer body.deinit(gpa);

    var caller = Mir.Builder.init(gpa);
    defer caller.deinit();
    const caller_entry = try caller.addBlock();
    _ = try caller.addFunctionAddr(caller_entry, callback, .empty, .at(0));
    const unit = try caller.addInst(caller_entry, .{ .tag = .constant, .ty = .unit, .span = .empty, .data = .{ .constant = 0 } });
    _ = try caller.setTerminator(caller_entry, .{ .tag = .ret, .ty = .unit, .span = .empty, .data = .{ .unary = unit } });
    var call_body = try caller.finish(caller_entry, .from(0));
    defer call_body.deinit(gpa);

    var selector = Mir.Builder.init(gpa);
    defer selector.deinit();
    _ = try selector.addLocal(callback, .value);
    _ = try selector.addLocal(.u64, .value);
    selector.param_count = 2;
    selector.return_type = .u64;
    selector.signature = signature;
    const selected_entry = try selector.addBlock();
    const dummy = try selector.addInst(selected_entry, .{ .tag = .constant, .ty = .u64, .span = .empty, .data = .{ .constant = 0 } });
    _ = try selector.setTerminator(selected_entry, .{ .tag = .ret, .ty = .unit, .span = .empty, .data = .{ .unary = dummy } });
    var selector_body = try selector.finish(selected_entry, .from(0));
    defer selector_body.deinit(gpa);

    var functions = [_]Mir{ body, call_body, selector_body };
    var names = [_][]const u8{ ";square", ";caller", "linea_scalar_recording.2" };
    const module: Module = .{
        .functions = &functions,
        .external = &.{ false, false, true },
        .scalar_recording_decl = .at(1),
        .bytes = &.{},
        .names = &names,
        .origins = &.{ .{ .decl = .none }, .{ .decl = .none }, .{ .decl = .at(1) } },
        .types = types.view(),
        .representations = representations,
        .layouts = layouts,
        .entry = .none,
    };
    var out: std.Io.Writer.Allocating = .init(gpa);
    defer out.deinit();
    try writeScalarRecordingSelectors(gpa, &out.writer, &module, &names);
    try testing.expect(std.mem.indexOf(u8, out.written(), "@linea_scalar_program0") != null);
    try testing.expect(std.mem.indexOf(u8, out.written(), "arith.cmpi ult, %index, %length0") != null);
    try testing.expect(std.mem.indexOf(u8, out.written(), "llvm.load %at0") != null);
    try testing.expect(std.mem.indexOf(u8, out.written(), "func.constant @") != null);
    try testing.expect(std.mem.indexOf(u8, out.written(), "func.call") == null);
}

fn gpuSelector(module: *const Module, id: FunctionId) bool {
    if (module.typedGpuSelector(id) != null) return true;
    for (std.enums.values(gpu.Kind)) |kind| {
        if (id == module.gpuSelector(kind)) return true;
    }
    return false;
}

fn writeGpuLookup(w: *std.Io.Writer, module: *const Module, selector: FunctionId, kind: gpu.Kind, images: []const gpu.Image, link_symbols: []const []const u8) !void {
    try w.writeAll("  func.func private @");
    try writeCallee(w, module, link_symbols, selector);
    const matrix = kind.arity() == null;
    const pair = kind.isPair();
    try w.writeAll(if (matrix) "() -> i64 {\n" else if (pair) "(%function: !llvm.ptr, %combine: !llvm.ptr) -> i64 {\n" else "(%function: !llvm.ptr) -> i64 {\n");
    for (images, 0..) |image, i| {
        if (kind.isTyped()) {
            if (!kind.acceptsImageOf(image.kind) or
                !gpu.typedSelectorMatches(module, selector, image.function, 0)) continue;
            if (pair and !gpu.typedSelectorMatches(module, selector, image.other, 1)) continue;
        } else if (image.kind != kind) continue;
        if (!matrix) {
            try w.print("    %function{d} = func.constant @", .{i});
            try writeCallee(w, module, link_symbols, image.function);
            try w.writeAll(" : ");
            try writeOrdinaryFunctionType(w, module, image.function);
            try w.print("\n    %pointer{d} = builtin.unrealized_conversion_cast %function{d} : ", .{ i, i });
            try writeOrdinaryFunctionType(w, module, image.function);
            try w.writeAll(" to !llvm.ptr\n");
            try w.print("    %matches{d} = llvm.icmp \"eq\" %function, %pointer{d} : !llvm.ptr\n", .{ i, i });
            if (pair) {
                try w.print("    %combiner{d} = func.constant @", .{i});
                try writeCallee(w, module, link_symbols, image.other);
                try w.writeAll(" : ");
                try writeOrdinaryFunctionType(w, module, image.other);
                try w.print("\n    %combine_pointer{d} = builtin.unrealized_conversion_cast %combiner{d} : ", .{ i, i });
                try writeOrdinaryFunctionType(w, module, image.other);
                try w.writeAll(" to !llvm.ptr\n");
                try w.print("    %combine_matches{d} = llvm.icmp \"eq\" %combine, %combine_pointer{d} : !llvm.ptr\n", .{ i, i });
                try w.print("    %pair_matches{d} = arith.andi %matches{d}, %combine_matches{d} : i1\n", .{ i, i, i });
            }
            try w.print("    cf.cond_br %{s}{d}, ^found{d}, ^next{d}\n  ^found{d}:\n", .{ if (pair) "pair_matches" else "matches", i, i, i, i });
        }
        var suffix: [32]u8 = undefined;
        const identity: gpu.ImageIdentity = .{ .function = image.function, .kind = image.kind, .other = image.other };
        try w.print("    %kernel{d} = llvm.mlir.addressof @linea_gpu_kernel{d}{s} : !llvm.ptr\n", .{ i, image.function.index(), identity.suffix(&suffix) });
        try w.print("    %handle{d} = llvm.ptrtoint %kernel{d} : !llvm.ptr to i64\n", .{ i, i });
        try w.print("    func.return %handle{d} : i64\n", .{i});
        if (matrix) {
            try w.writeAll("  }\n");
            return;
        }
        try w.print("  ^next{d}:\n", .{i});
    }
    try w.writeAll("    %unavailable = arith.constant 0 : i64\n    func.return %unavailable : i64\n  }\n");
}

test "CPU-only compiler gates only certified device acquisition" {
    const gpa = testing.allocator;
    var types = try types_mod.Typing.Builder.init(gpa);
    defer types.deinit();
    const layouts = try gpa.alloc(types_mod.Layout, types.pool.items.len);
    defer gpa.free(layouts);
    @memset(layouts, .{ .size = 8, .alignment = 8 });
    var representations = try mir_mod.deriveRepresentations(gpa, &types.view(), layouts);
    defer representations.deinit(gpa);
    const source: source_mod.Source = .{ .path = "mode.lin", .text = "GpuDevice.open()" };
    var map = try SourceMap.init(gpa, &source);
    defer map.deinit();
    for ([_]struct { symbol: []const u8, external: bool, parameter: bool = false, acquisition: bool = false }{
        .{ .symbol = "linea_gpu_open", .external = true, .acquisition = true },
        .{ .symbol = "linea_gpu_wait", .external = true, .parameter = true },
        .{ .symbol = "linea_gpu_open", .external = false },
    }) |boundary| {
        var builder = Mir.Builder.init(gpa);
        defer builder.deinit();
        builder.return_type = .i64;
        builder.param_count = if (boundary.parameter) 1 else 0;
        if (boundary.parameter) _ = try builder.addLocal(.u64, .value);
        const block = try builder.addBlock();
        const zero = try builder.addInst(block, .{ .tag = .constant, .ty = .u64, .span = Span.empty, .data = .{ .constant = 0 } });
        const call = try builder.addCall(block, .value, .i64, Span.empty, .at(0), if (boundary.parameter) &.{zero} else &.{});
        _ = try builder.setTerminator(block, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = call } });
        var mir = try builder.finish(block, .from(0));
        defer mir.deinit(gpa);
        var functions = [_]Mir{mir};
        var names = [_][]const u8{boundary.symbol};
        const module: Module = .{
            .functions = &functions,
            .external = &.{boundary.external},
            .bytes = &.{},
            .names = &names,
            .origins = &.{},
            .types = types.view(),
            .representations = representations,
            .layouts = layouts,
            .entry = .none,
        };
        var out: std.Io.Writer.Allocating = .init(gpa);
        defer out.deinit();
        var emitter: FunctionEmitter = .{
            .link_symbols = &names,
            .w = &out.writer,
            .mir = &mir,
            .module = &module,
            .map = &map,
            .path = source.path,
            .indirect = false,
        };
        try emitter.call(call, false);
        const unavailable = !@import("build_options").gpu and boundary.acquisition;
        try testing.expectEqual(@as(usize, if (unavailable) 1 else 0), std.mem.count(u8, out.written(), "arith.constant -19 : i64"));
        const invocation = try std.fmt.allocPrint(gpa, "func.call @{s}{s}(", .{ if (boundary.external) "" else symbol_names.defined_prefix, boundary.symbol });
        defer gpa.free(invocation);
        try testing.expectEqual(!unavailable, std.mem.indexOf(u8, out.written(), invocation) != null);
    }
}

test "native symbol bindings reuse canonical C aliases for extern declarations" {
    const gpa = testing.allocator;
    // This view consumes identity tables only; no external MIR body is read.
    var functions: [2]Mir = undefined;
    var names = [_][]const u8{ "first", "alias" };
    const module: Module = .{
        .functions = &functions,
        .external = &.{ true, true },
        .bytes = &.{},
        .names = &names,
        .origins = &.{},
        .layouts = &.{},
        .entry = .none,
    };
    var sink = Sink.init(gpa);
    defer sink.list.deinit(gpa);
    const symbols = (try nativeSymbols(gpa, &module, &sink, &.{.{ .name = "alias", .symbol = "first" }})).?;
    defer symbols.deinit(gpa);
    try testing.expect(symbols.primary[0] != null);
    try testing.expect(symbols.primary[1] != null);
    try testing.expectEqualStrings("first", symbols.primary[0].?);
    try testing.expectEqualStrings("first", symbols.primary[1].?);
    try testing.expectEqual(@as(usize, 0), symbols.adapters.len);
}

test "checked storage pointers retain byte offsets and canonical operand aliases" {
    const gpa = testing.allocator;
    const source: source_mod.Source = .{ .path = "storage.lin", .text = "storage" };
    var map = try SourceMap.init(gpa, &source);
    defer map.deinit();
    for ([_]bool{ false, true }) |aliases| {
        var builder = Mir.Builder.init(gpa);
        defer builder.deinit();
        const block = try builder.addBlock();
        const base = try builder.addInst(block, .{ .tag = .constant, .ty = .u64, .span = Span.empty, .data = .{ .constant = 1024 } });
        const offset = try builder.addInst(block, .{ .tag = .constant, .ty = .u64, .span = Span.empty, .data = .{ .constant = 4 } });
        const extent = try builder.addInst(block, .{ .tag = .constant, .ty = .u64, .span = Span.empty, .data = .{ .constant = 8 } });
        // This is a rendering test of writeValue's existing transparent aliases;
        // checkedRawAccess separately verifies the complete bounds witnesses.
        const base_value = if (aliases) try builder.addInst(block, .{ .tag = .observe, .ty = .u64, .span = Span.empty, .data = .{ .unary = base } }) else base;
        const offset_value = if (aliases) try builder.addInst(block, .{ .tag = .observe, .ty = .u64, .span = Span.empty, .data = .{ .unary = offset } }) else offset;
        const address = try builder.addInst(block, .{ .tag = .add, .ty = .u64, .span = Span.empty, .data = .{ .binary = .{ .lhs = base_value, .rhs = offset_value } } });
        const storage = try builder.addRawAccess(block, .storage_addr, .u8, Span.empty, .{ .address = address, .length = extent });
        const loaded = try builder.addRawAccess(block, .load_raw, .u8, Span.empty, .{ .address = address, .length = extent });
        _ = try builder.setTerminator(block, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = loaded } });
        var mir = try builder.finish(block, .from(0));
        defer mir.deinit(gpa);
        var representations = try mir_mod.TypeRepresentations.of(gpa, TypeId.builtins.len, .{ .computation = .invalid, .storage = .invalid });
        defer representations.deinit(gpa);
        representations.set(.u8, .{ .computation = .{ .integer = .unsigned }, .storage = .{ .integer = .{ .signedness = .unsigned, .bits = 8 } } });
        const module: Module = .{ .functions = &.{}, .external = &.{}, .bytes = &.{}, .names = &.{}, .origins = &.{}, .representations = representations, .layouts = &.{}, .entry = .none };
        var out: std.Io.Writer.Allocating = .init(gpa);
        defer out.deinit();
        var emitter: FunctionEmitter = .{ .link_symbols = &.{}, .w = &out.writer, .mir = &mir, .module = &module, .map = &map, .path = source.path, .indirect = false };
        try emitter.inst(storage);
        try emitter.inst(loaded);
        const expected_storage = try std.fmt.allocPrint(gpa, "= llvm.getelementptr %ib{d}[%v{d}]", .{ storage.index(), offset.index() });
        defer gpa.free(expected_storage);
        try testing.expect(std.mem.indexOf(u8, out.written(), expected_storage) != null);
        const expected_raw = try std.fmt.allocPrint(gpa, "= llvm.getelementptr %ib{d}[%v{d}]", .{ loaded.index(), offset.index() });
        defer gpa.free(expected_raw);
        try testing.expect(std.mem.indexOf(u8, out.written(), expected_raw) != null);
        const expected_base = try std.fmt.allocPrint(gpa, "= llvm.inttoptr %v{d} : i64", .{base.index()});
        defer gpa.free(expected_base);
        try testing.expectEqual(@as(usize, 2), std.mem.count(u8, out.written(), expected_base));
        const storage_name = try std.fmt.allocPrint(gpa, "%v{d} = llvm.getelementptr", .{storage.index()});
        defer gpa.free(storage_name);
        const raw_name = try std.fmt.allocPrint(gpa, "%ip{d} = llvm.getelementptr", .{loaded.index()});
        defer gpa.free(raw_name);
        try testing.expect(std.mem.indexOf(u8, out.written(), storage_name) != null);
        try testing.expect(std.mem.indexOf(u8, out.written(), raw_name) != null);
        try testing.expect(std.mem.indexOf(u8, out.written(), "getelementptr inbounds") == null);
    }
}

/// Test-only ABI bridges call the exact generated and original bodies. Their
/// names do not participate in production selection or optimization.
pub const BulkTest = if (@import("builtin").is_test) struct {
    pub fn entries(w: *std.Io.Writer, module: *const Module, id: FunctionId, plan: @import("bulk.zig").Plan) std.Io.Writer.Error!void {
        const options: Options = .{};
        const element = computationType(module.representationOf(plan.shape.element).computation);
        try w.writeAll("  func.func @bulk_fast(%out: !llvm.ptr, %input: !llvm.ptr)");
        try writeDefinitionAttributes(w, .unit, options, .external);
        try w.writeAll("    func.call @");
        try writeDerivedSymbol(w, module, id, options, .stages);
        try w.writeAll("(%out, %input) : (!llvm.ptr, !llvm.ptr) -> ()\n    func.return\n  }\n");
        try w.writeAll("  func.func @bulk_original(%out: !llvm.ptr, %input: !llvm.ptr)");
        try writeDefinitionAttributes(w, .unit, options, .external);
        try w.writeAll("    %function = func.constant @");
        try writeDisplayedSymbol(w, module, plan.target, null);
        try w.print(" : ({s}) -> {s}\n    %pointer = builtin.unrealized_conversion_cast %function : ({s}) -> {s} to !llvm.ptr\n    func.call @", .{ element, element, element, element });
        try writeDerivedSymbol(w, module, id, options, .fallback);
        try w.writeAll("(%out, %input, %pointer) : (!llvm.ptr, !llvm.ptr, !llvm.ptr) -> ()\n    func.return\n  }\n");
        try w.writeAll("  func.func @bulk_guarded(%out: !llvm.ptr, %input: !llvm.ptr, %callback: !llvm.ptr)");
        try writeDefinitionAttributes(w, .unit, options, .external);
        try w.writeAll("    func.call @");
        try writeDisplayedSymbol(w, module, id, null);
        try w.writeAll("(%out, %input, %callback) : (!llvm.ptr, !llvm.ptr, !llvm.ptr) -> ()\n    func.return\n  }\n");
    }
} else void;

/// Test-only module; every retained buffer belongs to the caller's arena.
fn instructionSourceModule(gpa: std.mem.Allocator) !Module {
    var types = try types_mod.Typing.Builder.init(gpa);
    defer types.deinit();
    const signature = try types.internCallable(&.{}, .u8, &.{}, .read);
    const layouts = try gpa.alloc(types_mod.Layout, types.pool.items.len);
    for (layouts, 0..) |*layout, index| layout.* = types.layoutOf(TypeId.at(@intCast(index)));
    const typed = try types.finish(.empty);
    var builder = Mir.Builder.init(gpa);
    defer builder.deinit();
    builder.signature = signature;
    builder.return_type = .u8;
    const block = try builder.addBlock();
    const zero = try builder.addInst(block, .{ .tag = .constant, .ty = .u64, .span = Span.empty, .data = .{ .constant = 0 } });
    builder.source_file_override = .from(1);
    for ([_]mir_mod.Inst.SitePart{ .file_address, .file_length, .line, .column }) |part| {
        _ = try builder.addInst(block, .{ .tag = .source_site, .ty = .u64, .span = .{ .start = 3, .end = 4 }, .data = .{ .site = part } });
    }
    _ = try builder.addInst(block, .{ .tag = .check, .ty = .u64, .span = .{ .start = 3, .end = 4 }, .data = .{ .check = .{ .value = zero, .kind = .division_by_zero } } });
    builder.source_file_override = null;
    const result = try builder.addInst(block, .{ .tag = .constant, .ty = .u8, .span = .{ .start = 3, .end = 4 }, .data = .{ .constant = 0 } });
    _ = try builder.setTerminator(block, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = result } });
    const functions = try gpa.alloc(Mir, 1);
    functions[0] = try builder.finish(block, .from(0));
    const names = try gpa.alloc([]const u8, 1);
    names[0] = "source_entry";
    return .{
        .source_file_count = 2,
        .functions = functions,
        .external = &.{false},
        .bytes = &.{},
        .names = names,
        .origins = &.{},
        .types = typed,
        .representations = try mir_mod.deriveRepresentations(gpa, &typed, layouts),
        .layouts = layouts,
        .entry = .none,
    };
}

test "instruction source emission retains imported file closure sites and debug locations" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var module = try instructionSourceModule(gpa);
    var table: FileTable = .empty;
    _ = try table.add(gpa, .{ .path = "entry.lin", .text = "0123456789" });
    _ = try table.add(gpa, .{ .path = "imported.lin", .text = "\n\nabc" });
    for ([_]bool{ false, true }) |selected| {
        var sink = Sink.init(gpa);
        var output: std.Io.Writer.Allocating = .init(gpa);
        try testing.expect(try emit(gpa, &output.writer, &module, &table, &sink, .{ .locations = true, .definitions = if (selected) &.{true} else null }));
        try testing.expect(std.mem.indexOf(u8, output.written(), "imported.lin") != null);
        try testing.expect(std.mem.indexOf(u8, output.written(), "loc(\"imported.lin\":3:2)") != null);
        try testing.expect(std.mem.indexOf(u8, output.written(), "loc(\"entry.lin\":1:4)") != null);
        try testing.expect(std.mem.indexOf(u8, output.written(), "llvm.mlir.addressof @linea_file1") != null);
        try testing.expect(std.mem.indexOf(u8, output.written(), "arith.constant 12 : i32") != null);
        try testing.expect(!sink.hasErrors());
    }
}

test "instruction source emission refuses missing text and out of range spans" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    for ([_]bool{ false, true }) |bad_span| {
        var module = try instructionSourceModule(gpa);
        var table: FileTable = .empty;
        _ = try table.add(gpa, .{ .path = "entry.lin", .text = "0123456789" });
        _ = try table.add(gpa, .{ .path = "imported.lin", .text = "\n\nabc" });
        const instruction = module.functions[0].instruction_sources[0].instruction;
        if (bad_span) {
            module.functions[0].insts.items(.span)[instruction.index()] = .{ .start = 999, .end = 1000 };
        } else {
            @constCast(module.functions[0].instruction_sources)[0].file = .from(2);
            module.source_file_count = 3;
        }
        var sink = Sink.init(gpa);
        var output: std.Io.Writer.Allocating = .init(gpa);
        try testing.expect(!try emit(gpa, &output.writer, &module, &table, &sink, .{}));
        try testing.expect(sink.hasErrors());
    }
}
