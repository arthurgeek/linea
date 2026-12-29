const std = @import("std");
const column_layout = @import("../support/column_layout.zig");
const tracy = @import("../support/tracy.zig");
const testing = std.testing;

const Span = @import("../support/span.zig").Span;
const diagnostic = @import("../diagnostics/diagnostic.zig");
const Label = diagnostic.Label;
const Sink = @import("../diagnostics/sink.zig").Sink;
const types_mod = @import("../sema/types.zig");
const TypeId = types_mod.TypeId;
const Layout = types_mod.Layout;

// Reached by the fuzz target at the end of this file and by nothing else, which
// is why they sit apart from what the pass consumes: the property is about what
// lowering hands this pass, so it has to run the passes that produce one.
const Source = @import("../support/source.zig").Source;
const Interner = @import("../support/interner.zig").Interner;
const tokenize = @import("../lexer/lexer.zig").tokenize;
const parse = @import("../parser/parser.zig").parse;
const resolveTree = @import("../sema/resolve.zig").resolveTree;
const typecheckTree = @import("../sema/typecheck.zig").typecheckTree;
const checkOwnershipTree = @import("../ownership/check.zig").checkTree;
const lowerTree = @import("lower.zig").lowerTree;
const generate = @import("../conformance/generate.zig");

const mir_mod = @import("mir.zig");
const Mir = mir_mod.Mir;
const Module = mir_mod.Module;
const InstId = mir_mod.InstId;
const BlockId = mir_mod.BlockId;
const LocalId = mir_mod.LocalId;
const FunctionId = mir_mod.FunctionId;
const storage_mod = @import("storage.zig");
const node = @import("../syntax/node.zig");

/// What every violation says about itself, once rather than at each site.
///
/// A user cannot provoke one of these: everything reaching here has already
/// been accepted by every rule the language states, so the program in front of
/// the reader is not what is wrong.
const defect_note = "report this as a compiler bug: the program is well formed and no code was generated";

/// Whether a module is what emitting it assumes, reporting whatever it is not.
///
/// The checks are all relative to the layout table and the type pool the module
/// carries. Nothing here works out how wide a slot is or where a field begins:
/// those are answered once, above, and restating either would make this a
/// second copy of the emitter that drifts from it silently -- the failure this
/// pass exists to prevent, one level down.
///
/// Allocates from the allocator it is handed, holds nothing between calls and
/// frees everything on the way out.
pub fn verify(
    gpa: std.mem.Allocator,
    module: *const Module,
    sink: *Sink,
) std.mem.Allocator.Error!bool {
    const zone = tracy.beginZone(@src(), "verify");
    defer zone.end();

    // Before any function is walked, because naming one in a message reads its
    // symbol: a table shorter than the function list would be a read past the
    // end from inside the pass that exists to catch reads past the end.
    if (module.names.len < module.functions.len) {
        try sink.add(.{
            .severity = .err,
            .message = try std.fmt.allocPrint(
                sink.arena,
                "compiler defect: the module holds {d} function(s) and {d} symbol(s)",
                .{ module.functions.len, module.names.len },
            ),
            .notes = &.{defect_note},
        });
        return false;
    }

    // Establish complete coverage before any function reads its definition flag.
    if (module.external.len != module.functions.len) {
        try sink.add(.{
            .severity = .err,
            .message = try std.fmt.allocPrint(
                sink.arena,
                "compiler defect: the module holds {d} function(s) and says where {d} of them are defined",
                .{ module.functions.len, module.external.len },
            ),
            .notes = &.{defect_note},
        });
        return false;
    }

    // O(type_count) once per module. Every later representation read is keyed
    // by a type handle, so exact coverage and exact derivation are established
    // before any function can index the table.
    const type_count = module.types.pool.len;
    if (module.layouts.len != type_count or module.representations.len() != type_count) {
        try sink.add(.{
            .severity = .err,
            .message = try std.fmt.allocPrint(
                sink.arena,
                "compiler defect: the module holds {d} type(s), {d} layout(s), and {d} representation(s) for them",
                .{ type_count, module.layouts.len, module.representations.len() },
            ),
            .notes = &.{defect_note},
        });
        return false;
    }

    var expected_representations = try mir_mod.deriveRepresentations(gpa, &module.types, module.layouts);
    defer expected_representations.deinit(gpa);
    var representations = module.representations.pairs();
    while (representations.next()) |row| {
        const want = expected_representations.get(row.id);
        if (std.meta.eql(row.value, want)) continue;
        try sink.add(.{
            .severity = .err,
            .message = try std.fmt.allocPrint(
                sink.arena,
                "compiler defect: type {d} has a representation that does not match its type and layout",
                .{row.id.index()},
            ),
            .notes = &.{defect_note},
        });
        return false;
    }

    // One symbol names one function. Emitting is what pairs the two, and
    // nothing between the checker and the assembler looked: two functions
    // under one name is a well-formed module by every other rule here, so the
    // program reached `cc` and died there -- reported as an I/O failure,
    // because a tool the compiler shells out to failing is the only thing that
    // status can mean. A module the backend must not emit has a status of its
    // own, and this is one.
    //
    // The list is the instantiations rather than the functions anyone wrote,
    // so its length is whatever monomorphisation produced and a generic module
    // reaches tens of thousands of them. A map keyed by the symbol answers in
    // one pass, and it is not a second answer to anything: whether two symbols
    // are equal is still `std.mem.eql`, asked once per name rather than once
    // per pair.
    //
    // The first `functions.len` entries and no further: the check above admits
    // a longer table, and an entry past the last function names nothing.
    const z_symbols = tracy.beginZone(@src(), "verify.symbols");
    const symbols = module.names[0..module.functions.len];

    var first: std.StringHashMapUnmanaged(usize) = .empty;
    defer first.deinit(gpa);
    try first.ensureTotalCapacity(gpa, @intCast(symbols.len));

    // The pair an all-pairs walk would have reached: least index, and least
    // partner for that index. A duplicate found late can still name an earlier
    // function, so the whole list is read before one is reported.
    var clash: ?struct { first: usize, again: usize } = null;
    for (symbols, 0..) |name, j| {
        const seen = first.getOrPutAssumeCapacity(name);
        if (!seen.found_existing) {
            seen.value_ptr.* = j;
            continue;
        }
        const i = seen.value_ptr.*;
        if (clash == null or i < clash.?.first) clash = .{ .first = i, .again = j };
    }

    if (clash) |at| {
        try sink.add(.{
            .severity = .err,
            .message = try std.fmt.allocPrint(
                sink.arena,
                "compiler defect: function {d} and function {d} are both named `{s}`",
                .{ at.first, at.again, symbols[at.first] },
            ),
            .notes = &.{defect_note},
        });
        return false;
    }

    var ok = true;
    z_symbols.end();

    const z_fns = tracy.beginZone(@src(), "verify.functions");
    defer z_fns.end();
    var enum_parts: Members.EnumParts = .{ .gpa = gpa };
    defer enum_parts.deinit();
    var qualified_records: std.DynamicBitSetUnmanaged = .{};
    defer qualified_records.deinit(gpa);
    // Body-local verifier data must not accumulate in an arena-backed caller.
    // The enum index above owns its persistent parts through its own allocator;
    // diagnostics own their text and labels in sink.arena.
    var scratch = std.heap.ArenaAllocator.init(gpa);
    defer scratch.deinit();
    // Every function's own description first, all of them before any body is
    // walked: a call reads its callee's signature, slots and roles, and a
    // callee later in the list, or one already refused, would otherwise be
    // read before anything established them.
    for (module.functions, 0..) |*f, i| {
        // Failed retention only loses preheating; reset still releases all
        // temporary values, including on a refused body or allocation failure.
        defer _ = scratch.reset(.retain_capacity);
        var v: Function = .{
            .gpa = scratch.allocator(),
            .module = module,
            .sink = sink,
            .mir = f,
            .id = FunctionId.at(@intCast(i)),
            .enum_parts = &enum_parts,
            .qualified_records = &qualified_records,
        };
        if (!try v.describes()) ok = false;
    }
    if (!ok or !try verifyColumnLayouts(gpa, module, sink)) return false;
    if (!try verifyStatics(module, sink)) return false;
    // Index the authored storage contracts once per module. Removing a
    // projection's ordinal must not turn it into an ordinary byte offset
    // into a record whose fields can have distinct physical layouts.
    const field_layouts = module.types.fields.items(.layout);
    if (!std.mem.allEqual(types_mod.ArrayStorage, field_layouts, .ordinary)) {
        qualified_records = try .initEmpty(gpa, type_count);
        for (module.types.pool, 0..) |ty, index| {
            if (ty != .struct_) continue;
            const first_field = ty.struct_.first_field;
            if (!std.mem.allEqual(types_mod.ArrayStorage, field_layouts[first_field..][0..ty.struct_.field_count], .ordinary))
                qualified_records.set(index);
        }
    }
    for (module.functions, 0..) |*f, i| {
        // Failed retention only loses preheating; reset still releases all
        // temporary values, including on a refused body or allocation failure.
        defer _ = scratch.reset(.retain_capacity);
        var v: Function = .{
            .gpa = scratch.allocator(),
            .module = module,
            .sink = sink,
            .mir = f,
            .id = FunctionId.at(@intCast(i)),
            .enum_parts = &enum_parts,
            .qualified_records = &qualified_records,
        };
        const columnar = f.return_array == .columnar or
            std.mem.indexOfScalar(types_mod.ArrayStorage, f.slot_arrays, .columnar) != null or
            std.mem.indexOfScalar(types_mod.ArrayStorage, f.insts.items(.array_storage), .columnar) != null;
        if (!try v.verify(columnar)) {
            ok = false;
        }
    }
    if (!ok) return false;
    for (module.functions, 0..) |*function, i| {
        const id = FunctionId.at(@intCast(i));
        if (function.boolean_reduction) |reduction| {
            if (module.isExternal(id) or @import("boolean_reduction.zig").prove(&module.types, function) != reduction) {
                try sink.add(.{
                    .severity = .err,
                    .message = "compiler defect: Boolean reduction metadata does not describe the verified body",
                    .notes = &.{defect_note},
                });
                return false;
            }
        }
        if (module.scalarRecordingSelector(id)) {
            const signature = module.types.get(function.signature).callable;
            if (!module.isExternal(id) or !module.types.validScalarRecordingSelector(signature, null)) {
                try sink.add(.{
                    .severity = .err,
                    .message = "compiler defect: scalar recording metadata does not name an external selector of the required shape",
                    .notes = &.{defect_note},
                });
                return false;
            }
        }
        const kind = module.typedGpuSelector(id) orelse continue;
        const signature = module.types.get(function.signature).callable;
        const valid = module.types.validTypedSelector(signature, kind, null);
        if (!module.isExternal(id) or !valid) {
            try sink.add(.{
                .severity = .err,
                .message = "compiler defect: typed GPU selector metadata does not name an external selector of the required shape",
                .notes = &.{defect_note},
            });
            return false;
        }
    }
    for (std.enums.values(@import("../sema/types.zig").GpuSelectorKind)) |kind| {
        const selector = module.gpuSelector(kind);
        if (selector == .none) continue;
        const valid = valid: {
            if (selector.index() >= module.functions.len or !module.isExternal(selector)) break :valid false;
            const signature = module.types.get(module.functionOf(selector).signature).callable;
            break :valid module.types.validGpuSelectorSignature(signature, kind);
        };
        if (!valid) {
            try sink.add(.{
                .severity = .err,
                .message = "compiler defect: GPU selector metadata does not name an external selector of the required shape",
                .notes = &.{defect_note},
            });
            return false;
        }
    }
    if (module.gpu_gelu_pair != .none) {
        const id = module.gpu_gelu_pair;
        const valid = valid: {
            if (id.index() >= module.functions.len or module.isExternal(id)) break :valid false;
            const function = module.functionOf(id);
            const signature = module.types.get(function.signature).callable;
            if (signature.param_count != 1 or module.types.callableParams(signature)[0].ty != .f32) break :valid false;
            const result = module.types.get(signature.result);
            if (result != .array or result.array.element != .f32) break :valid false;
            const length = module.types.get(result.array.length);
            break :valid length == .length and length.length.value == 2;
        };
        if (!valid) {
            try sink.add(.{
                .severity = .err,
                .message = "compiler defect: semantic GPU GELU metadata does not identify a Float32 value and slope body",
                .notes = &.{defect_note},
            });
            return false;
        }
    }
    for ([_]struct { id: FunctionId, parameters: u32, message: []const u8 }{
        .{ .id = module.gpu_layer_norm_inverse, .parameters = 3, .message = "compiler defect: semantic GPU layer normalization metadata does not identify a Float32 inverse callback" },
        .{ .id = module.gpu_softmax_adjoint, .parameters = 3, .message = "compiler defect: semantic GPU softmax adjoint metadata does not identify a Float32 element callback" },
        .{ .id = module.gpu_softmax_forward, .parameters = 3, .message = "compiler defect: semantic GPU softmax forward metadata does not identify a Float32 element callback" },
        .{ .id = module.gpu_add_elements, .parameters = 2, .message = "compiler defect: semantic GPU sum metadata does not identify a Float32 addition callback" },
    }) |callback| {
        const id = callback.id;
        if (id == .none) continue;
        const valid = valid: {
            if (id.index() >= module.functions.len or module.isExternal(id)) break :valid false;
            const signature = module.types.get(module.functionOf(id).signature).callable;
            if (signature.param_count != callback.parameters or signature.result != .f32) break :valid false;
            for (module.types.callableParams(signature)) |parameter|
                if (parameter.ty != .f32) break :valid false;
            break :valid true;
        };
        if (!valid) {
            try sink.add(.{
                .severity = .err,
                .message = callback.message,
                .notes = &.{defect_note},
            });
            return false;
        }
    }
    if (module.zeroed_allocator == .none) return true;
    const allocator = module.zeroed_allocator;
    const valid = valid: {
        if (allocator.index() >= module.functions.len or !module.isExternal(allocator)) break :valid false;
        const function = module.functionOf(allocator);
        const signature = module.types.get(function.signature).callable;
        if (signature.result != .u64 or signature.param_count != 2) break :valid false;
        for (module.types.callableParams(signature)) |param| {
            if (param.ty != .u64 or param.convention != .read or param.default != .absent) break :valid false;
        }
        break :valid true;
    };
    if (!valid) {
        try sink.add(.{
            .severity = .err,
            .message = "compiler defect: zeroed allocator metadata does not name an external two-word allocator",
            .notes = &.{defect_note},
        });
        return false;
    }
    return true;
}

/// Whether every static is data the backend can write as its type lays it out.
///
/// Each part is a scalar placed where a store of its type could be placed, so
/// a load or a borrow through the static reads what its type says is there.
/// Parts follow one another without overlapping, which is what lets the
/// backend write the zero bytes between them.
///
/// Coverage is not checked: bytes no part names are zero by design, which is
/// what padding, a part of no width and the payload bytes another variant
/// would use all are. So a layout that dropped a part, an enum's tag
/// included, reads as zero rather than being reported here; the corpus cases
/// that read every part of a constant back are what hold the layout walk to
/// writing each one.
///
/// **Bound:** one pass over each static's parts, and one member lookup per part.
fn verifyColumnLayouts(gpa: std.mem.Allocator, module: *const Module, sink: *Sink) std.mem.Allocator.Error!bool {
    var ground: types_mod.Groundness = .{};
    defer ground.deinit(gpa);
    for (module.types.fields.items(.layout), module.types.fields.items(.ty)) |mode, ty| {
        if (!mode.isGrowableColumnar()) continue;
        if (ty.index() >= module.types.pool.len) return columnLayoutDefect(sink);
        if (module.types.columnarCollectionStorageLayout(.{ .ty = ty, .array = mode }) != null) continue;
        // A generic declaration has no physical storage of its own. Every
        // ground instantiation must satisfy the checked descriptor layout.
        if (try ground.check(gpa, &module.types, ty)) return columnLayoutDefect(sink);
    }
    var expected = mir_mod.ColumnLayouts.derive(gpa, &module.types, module.functions) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.InvalidColumnarType => return columnLayoutDefect(sink),
    };
    defer expected.deinit(gpa);
    expected.collectStatics(gpa, &module.types, module.statics) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.InvalidColumnarType => return columnLayoutDefect(sink),
    };
    if (expected.entries.count() != module.column_layouts.entries.count()) return columnLayoutDefect(sink);
    var entries = expected.entries.iterator();
    while (entries.next()) |entry| {
        const want = entry.value_ptr.*;
        const got = module.column_layouts.entries.get(entry.key_ptr.*) orelse return columnLayoutDefect(sink);
        if (!std.meta.eql(want.storage, got.storage) or want.columns.len != got.columns.len) return columnLayoutDefect(sink);
        for (want.columns, got.columns) |a, b| {
            if (!std.meta.eql(a, b)) return columnLayoutDefect(sink);
        }
    }
    return true;
}

fn columnLayoutDefect(sink: *Sink) std.mem.Allocator.Error!bool {
    try sink.add(.{
        .severity = .err,
        .message = "compiler defect: the module does not carry the checked layouts of its columnar storage",
        .notes = &.{defect_note},
    });
    return false;
}

fn verifyStatics(module: *const Module, sink: *Sink) std.mem.Allocator.Error!bool {
    const members: Members = .{ .module = module };
    for (module.statics, 0..) |entry, i| {
        if (!coversType(module, entry.ty)) return staticDefect(sink, "static {d} names type {d}, which the module does not describe", .{ i, entry.ty.index() });
        const size = module.layoutOf(entry.ty).size;
        var end: u64 = 0;
        for (entry.parts, 0..) |part, j| {
            if (!coversType(module, part.ty)) return staticDefect(sink, "static {d} part {d} names type {d}, which the module does not describe", .{ i, j, part.ty.index() });
            const width = module.layoutOf(part.ty).size;
            if (part.offset < end or @as(u64, part.offset) + width > size) {
                return staticDefect(sink, "static {d} part {d} covers {d} byte(s) at offset {d}, after byte {d} of {d}", .{ i, j, width, part.offset, end, size });
            }
            end = @as(u64, part.offset) + width;
            if (!try members.isMember(entry.ty, part.offset, width)) {
                return staticDefect(sink, "static {d} part {d} at offset {d} is no part of `{s}`", .{ i, j, part.offset, module.types.nameOf(entry.ty) });
            }
            const fits = switch (module.representationOf(part.ty).storage) {
                .integer => |integer| switch (part.value) {
                    .constant => |value| fitsStorage(value, integer.signedness, integer.bits),
                    .bytes => |blob| integer.bits == 64 and blob < module.bytes.len,
                },
                .float => |bits| part.value == .constant and fitsFloatStorage(part.value.constant, bits),
                .boolean => part.value == .constant and (part.value.constant == 0 or part.value.constant == 1),
                .enum_tag => part.value == .constant and part.value.constant >= 0 and part.value.constant <= std.math.maxInt(u32),
                else => false,
            };
            if (!fits) return staticDefect(sink, "static {d} part {d} holds a value `{s}` cannot store", .{ i, j, module.types.nameOf(part.ty) });
        }
    }
    return true;
}

fn fitsStorage(value: i128, signedness: mir_mod.Signedness, bits: u8) bool {
    const width: u7 = @intCast(bits);
    return switch (signedness) {
        .unsigned => value >= 0 and value < (@as(i128, 1) << width),
        .signed => value >= -(@as(i128, 1) << (width - 1)) and value < (@as(i128, 1) << (width - 1)),
    };
}

fn fitsFloatStorage(value: i128, bits: u8) bool {
    if (!fitsStorage(value, .unsigned, 64)) return false;
    const raw: u64 = @intCast(value);
    const widened: f64 = @bitCast(raw);
    if (!std.math.isFinite(widened)) return false;
    return switch (bits) {
        32 => @as(u64, @bitCast(@as(f64, @as(f32, @floatCast(widened))))) == raw,
        64 => true,
        else => false,
    };
}

fn staticDefect(sink: *Sink, comptime fmt: []const u8, args: anytype) std.mem.Allocator.Error!bool {
    try sink.add(.{
        .severity = .err,
        .message = try std.fmt.allocPrint(sink.arena, "compiler defect: " ++ fmt, args),
        .notes = &.{defect_note},
    });
    return false;
}

/// Where an address came from, and how far into that object it points.
///
/// MIR admits exactly five provenances, so this is an exact domain rather than
/// an approximation of one: the language has no arrays and lowering emits every
/// field offset as a constant, so every address is the address of one object
/// plus a number known here.
///
/// It is a domain over *values*, never over syntax. A field at offset zero is
/// the address it is reached from and the emitter writes nothing for it, so a
/// place is what an instruction produces rather than what an instruction is.
const Place = union(enum) {
    /// Not an address, or one this pass cannot attribute.
    none,
    /// A slot in this frame.
    slot: At,
    /// An object reached through an indirect parameter, which belongs to a
    /// caller.
    lent: At,
    /// The aggregate a callee returned.
    returned: TypedAt,
    /// One concrete element in checked heap storage.
    heap: TypedAt,
    /// Read-only data the module carries. Nothing may write here.
    static: TypedAt,

    const At = struct { local: LocalId, off: u32 };
    const TypedAt = struct { ty: TypeId, off: u32, array: types_mod.ArrayStorage = .ordinary, readonly: bool = false };

    /// The same object, further in. Saturating, because a constant this pass
    /// found out of range is already reported and must not wrap into one that
    /// looks in bounds.
    fn shifted(self: Place, by: u32) Place {
        return switch (self) {
            .none => .none,
            .slot => |p| .{ .slot = .{ .local = p.local, .off = p.off +| by } },
            .lent => |p| .{ .lent = .{ .local = p.local, .off = p.off +| by } },
            .returned => |p| .{ .returned = .{ .ty = p.ty, .off = p.off +| by, .array = p.array } },
            .heap => |p| .{ .heap = .{ .ty = p.ty, .off = p.off +| by, .array = p.array, .readonly = p.readonly } },
            .static => |p| .{ .static = .{ .ty = p.ty, .off = p.off +| by, .array = p.array } },
        };
    }

    fn offset(self: Place) u32 {
        return switch (self) {
            .none => 0,
            .slot, .lent => |p| p.off,
            .returned, .heap, .static => |p| p.off,
        };
    }

    fn isStatic(self: Place) bool {
        return switch (self) {
            .static => true,
            else => false,
        };
    }

    fn isSlot(self: Place) bool {
        return switch (self) {
            .slot => true,
            else => false,
        };
    }

    fn describe(self: Place) []const u8 {
        return switch (self) {
            .none => "an address of unknown provenance",
            .slot => "a slot in this frame",
            .lent => "an object a caller lent",
            .returned => "an aggregate a callee returned",
            .heap => |p| if (p.readonly) "read-only borrowed storage" else "a checked heap element",
            .static => "read-only data the module carries",
        };
    }
};

fn writableColumnarOwner(module: *const Module, mir: *const Mir, owner: InstId, place: Place) bool {
    const storage = mir.storageOf(owner);
    switch (storage.array) {
        .columnar_vec => {},
        .columnar_range => {
            const collection = module.types.collectionOf(storage.ty) orelse return false;
            if (collection.kind != .view) return false;
        },
        else => return false,
    }
    return switch (place) {
        .slot, .returned => true,
        .heap => |p| !p.readonly,
        .lent => |p| writable: {
            const signature = module.types.get(mir.signature).callable;
            const parameters = module.types.callableParams(signature);
            const parameter = p.local.index();
            break :writable parameter < parameters.len and parameters[parameter].convention == .inout;
        },
        .none, .static => false,
    };
}

/// How many computed index steps in a row an address records.
pub const max_computed_steps = 3;

/// One computed index step: the array it indexed sits `at` bytes into the
/// element the step before it chose (into `origin` for the first step),
/// holds `extent` bytes, and each of its elements is `elem` bytes.
pub const Step = struct { at: u32 = 0, extent: u32 = 0, elem: u32 = 0 };

/// What an address instruction was formed from, as one walk answers it for
/// every phase: the place its constant steps reach, how far a computed step
/// may have moved it inside that place, and the value a read through it reads
/// the dependencies of.
pub const Address = struct {
    /// The place the constant steps reach; `.none` where the address is not
    /// attributed.
    origin: Place = .none,
    /// The computed steps that moved the address, outermost first, and how
    /// many there are. Then `origin` stays at the array the first step
    /// indexed and the address is one of the set `origin + k0 * elem0 + at1 +
    /// k1 * elem1 + ... + inner`, which is not exact. A step past
    /// `max_computed_steps` is taken at element zero, which covers fewer
    /// bytes than ownership counts and so refuses nothing it does not.
    steps: [max_computed_steps]Step = [_]Step{.{}} ** max_computed_steps,
    depth: u8 = 0,
    /// The offset the constant steps after the last computed one reached
    /// inside its element.
    inner: u32 = 0,
    /// The slot or value whose dependencies a read through the address uses.
    carrier: Carrier = .none,
    /// A constant step that does not fit an offset, which the access rules
    /// report.
    malformed: bool = false,

    pub const Carrier = union(enum) { none, slot: LocalId, inst: InstId };

    /// Whether a computed step moved the address.
    pub fn computed(self: Address) bool {
        return self.depth != 0;
    }

    /// The exact place, which a computed address does not have.
    pub fn place(self: Address) Place {
        return if (self.computed()) .none else self.origin;
    }
};

/// The attribution of every value, in one forward pass: an operand is created
/// before the instruction that reads it, so a value's own handle is greater
/// than every handle it was computed from. A slot holding an address yields
/// that address rather than what is in it, which is how an indirect parameter
/// is read; a value too wide for a register comes back as the address of
/// storage the caller owns; the checked value carries on under the check's
/// own name; a computed step keeps the constant prefix and lands somewhere
/// inside the aggregate the base addresses.
pub fn attribute(module: *const Module, mir: *const Mir, out: []Address) void {
    @memset(out, .{});
    for (0..mir.insts.len) |i| {
        const id = InstId.at(@intCast(i));
        out[i] = switch (mir.tagOf(id)) {
            .addr_of => .{ .origin = .{ .slot = .{ .local = mir.localOf(id), .off = 0 } }, .carrier = .{ .slot = mir.localOf(id) } },
            .observe => observation: {
                const pointer = mir.unaryOf(id);
                const mode = mir.storageOf(id).array;
                const source = if (mir.tagOf(pointer) == .borrow) out[mir.unaryOf(pointer).index()].origin else .none;
                const readonly = mode.isGrowableColumnar() or (source == .heap and source.heap.readonly);
                break :observation .{
                    .origin = .{ .heap = .{ .ty = mir.typeOf(id), .off = 0, .array = mode, .readonly = readonly } },
                    .carrier = .{ .inst = pointer },
                };
            },
            .storage_addr => .{ .origin = .{ .heap = .{ .ty = mir.typeOf(id), .off = 0, .array = mir.storageOf(id).array } }, .carrier = .{ .inst = id } },
            .columnar_field_addr => field: {
                const owner = mir.columnTransferOf(id).collection;
                const readonly = !writableColumnarOwner(module, mir, owner, out[owner.index()].origin);
                break :field .{
                    .origin = .{ .heap = .{ .ty = mir.typeOf(id), .off = 0, .array = mir.storageOf(id).array, .readonly = readonly } },
                    .carrier = .{ .inst = id },
                };
            },
            .static_addr => .{ .origin = .{ .static = .{ .ty = mir.typeOf(id), .off = 0 } }, .carrier = .{ .inst = id } },
            .load => blk: {
                const l = mir.localOf(id);
                if (mir.slotRoleOf(l) == .managed_address) break :blk .{ .origin = .{ .lent = .{ .local = l, .off = 0 } }, .carrier = .{ .slot = l } };
                break :blk .{ .carrier = .{ .inst = id } };
            },
            .field_addr => blk: {
                const p = mir.binaryOf(id);
                const base = out[p.lhs.index()];
                if (mir.tagOf(p.rhs) != .constant) {
                    const within = mir.typeOf(p.lhs);
                    if (!coversType(module, within) or !coversType(module, mir.typeOf(id))) break :blk .{ .carrier = base.carrier };
                    const step: Step = .{
                        .at = base.inner,
                        .extent = module.layoutOfStorage(mir.storageOf(p.lhs)).size,
                        .elem = module.layoutOfStorage(mir.storageOf(id)).size,
                    };
                    var stepped = base;
                    if (base.depth == 0) {
                        stepped.steps[0] = .{ .extent = step.extent, .elem = step.elem };
                        stepped.depth = 1;
                    } else if (base.depth < max_computed_steps and step.elem != 0 and step.extent != 0) {
                        stepped.steps[base.depth] = step;
                        stepped.depth += 1;
                        stepped.inner = 0;
                    }
                    break :blk stepped;
                }
                const written = mir.constantOf(p.rhs);
                if (written < 0 or written > std.math.maxInt(u32)) break :blk .{ .carrier = base.carrier, .malformed = true };
                if (base.computed()) {
                    var stepped = base;
                    stepped.inner +|= @intCast(written);
                    break :blk stepped;
                }
                break :blk .{ .origin = base.origin.shifted(@intCast(written)), .carrier = base.carrier };
            },
            .call => blk: {
                const c = mir.callOf(id);
                // The module's answer, for the reason `escapes` takes it: a
                // check that computes the convention itself is a second
                // opinion about the one thing it is not entitled to have one
                // about.
                if (!coversType(module, module.functionOf(c.func).return_type)) break :blk .{ .carrier = .{ .inst = id } };
                if (!module.returnsIndirectly(c.func)) break :blk .{ .carrier = .{ .inst = id } };
                const result = module.functionOf(c.func).returnStorage();
                break :blk .{ .origin = .{ .returned = .{ .ty = result.ty, .off = 0, .array = result.array } }, .carrier = .{ .inst = id } };
            },
            .call_indirect => blk: {
                if (!module.indirectReturnsByAddress(mir, id)) break :blk .{ .carrier = .{ .inst = id } };
                const result = module.indirectSignatureOf(mir, id).physicalResult(&module.types);
                break :blk .{ .origin = .{ .returned = .{ .ty = result.ty, .off = 0, .array = result.array } }, .carrier = .{ .inst = id } };
            },
            .check => out[mir.checkOf(id).value.index()],
            else => .{ .carrier = .{ .inst = id } },
        };
    }
}

/// Whether every table a type handle indexes holds an entry for it.
fn coversType(module: *const Module, t: TypeId) bool {
    const at = @intFromEnum(t);
    return at < module.layouts.len and
        at < module.representations.len() and
        at < module.types.pool.len;
}

/// Which offsets of a type are parts of it, read from the module's own type
/// table. Shared by the per-function access checks and the check of each
/// static's parts, so one answer says what a part is.
const Members = struct {
    module: *const Module,
    /// Each enum's variant parts, sorted by where they begin, built the first
    /// time an access into the enum is asked about. Null where the caller
    /// asks too few questions to be worth an index, and then every variant is
    /// searched.
    enums: ?*EnumParts = null,

    /// The distinct parts every variant of one enum places, by offset, with
    /// the furthest end of any part up to each: an access is held by a part
    /// beginning at or before it, and the furthest end says when no earlier
    /// part can reach it.
    const EnumParts = struct {
        gpa: std.mem.Allocator,
        by_type: std.AutoHashMapUnmanaged(TypeId, Index) = .empty,

        const Part = struct { start: u32, ty: TypeId };
        const Index = struct { parts: []const Part, reach: []const u32 };

        fn deinit(self: *EnumParts) void {
            var it = self.by_type.valueIterator();
            while (it.next()) |index| {
                self.gpa.free(index.parts);
                self.gpa.free(index.reach);
            }
            self.by_type.deinit(self.gpa);
        }
    };

    /// Whether a run of bytes is a part of a type, or the whole of it.
    ///
    /// Reads the module's own pool for which parts exist and where, so the
    /// number compared against is the one the constant in the instruction was
    /// supposed to have been taken from.
    fn isStorageMember(self: Members, storage: types_mod.StorageType, off: u32, width: u32) std.mem.Allocator.Error!bool {
        if (storage.array == .ordinary) return self.isMember(storage.ty, off, width);
        const types = &self.module.types;
        if (storage.array.isGrowableColumnar()) {
            if (types.columnarSumLayout(storage)) |sum| {
                if (off == 0) return width == sum.layout.size or width == Layout.tag_width;
                const payload = self.module.layoutOfStorage(sum.payload);
                if (off == sum.offset and width == payload.size) return true;
                // The ordinary alternative keeps its enum geometry. The
                // projection verifier checks which variant it names.
                return self.isMember(storage.ty, off, width);
            }
            const layout = types.columnarCollectionStorageLayout(storage) orelse return false;
            if (off == 0 and width == layout.size) return true;
            if (types.columnarVectorSlots(storage)) |slots| {
                if (off == slots.offset and width == self.module.layoutOf(slots.ty).size) return true;
            }
            const length = types.columnarCollectionLength(storage) orelse return false;
            return width == self.module.layoutOf(.u64).size and off == length.offset;
        }
        const layout = self.module.column_layouts.entries.get(storage.ty) orelse return false;
        if (off == 0 and width == layout.storage.size) return true;
        const array = types.get(storage.ty).array;
        const count = types.concreteCount(array.length);
        if (types.get(array.element) == .array) {
            const element: types_mod.StorageType = .{ .ty = array.element, .array = .columnar };
            const inner = self.module.column_layouts.entries.get(element.ty) orelse return false;
            const stride = Layout.alignUp(inner.storage.size, inner.storage.alignment);
            return self.arrayHolds(element, count, stride, off, width);
        }

        // Columns are placed at non-decreasing offsets. Only the last column
        // starting at or before the access can contain nonempty bytes.
        var lo: usize = 0;
        var hi = layout.columns.len;
        while (lo < hi) {
            const mid = lo + (hi - lo) / 2;
            if (layout.columns[mid].offset <= off) lo = mid + 1 else hi = mid;
        }
        while (lo > 0) {
            lo -= 1;
            const column = layout.columns[lo];
            const within = off - column.offset;
            const extent = @as(u64, column.stride) * count;
            if (within == 0 and width == extent) return true;
            if (try self.arrayHolds(column.element, count, column.stride, within, width))
                return true;
            if (within != 0) break;
        }
        return false;
    }

    fn isMember(self: Members, declared: TypeId, off: u32, width: u32) std.mem.Allocator.Error!bool {
        // A newtype has the same parts and offsets as its base.
        const container = self.module.types.erased(declared);
        const whole = self.module.layoutOf(container);
        if (off == 0 and width == whole.size) return true;

        // Not an aggregate: it has no parts, so the whole of it is the only
        // access there is.
        if (!whole.isAggregate()) return false;

        const types = &self.module.types;
        return switch (types.get(container)) {
            .struct_, .closure => blk: {
                // A run is placed at non-decreasing offsets, so the field that
                // could hold this access is the last one starting at or before
                // it -- found rather than walked, because this is asked once
                // per indirect access and a type may have as many fields as
                // someone writes.
                const count = types.fieldCount(container);
                var lo: u32 = 0;
                var hi: u32 = count;
                while (lo < hi) {
                    const mid = lo + (hi - lo) / 2;
                    if (types.fieldOffset(container, mid) <= off) lo = mid + 1 else hi = mid;
                }
                // Backwards over the ones sharing that offset: a part of no
                // width takes none, so several may begin where one does.
                var at = lo;
                while (at > 0) {
                    at -= 1;
                    const start = types.fieldOffset(container, at);
                    if (try self.partHoldsStorage(types.fieldStorage(container, at), start, off, width)) {
                        break :blk true;
                    }
                    if (start != off) break;
                }
                break :blk false;
            },
            // Every element is the same shape at the same spacing, so an offset
            // is part of one exactly when it lands inside a stride and the
            // stride it lands in is one an element occupies.
            //
            // A run of whole elements is a part of an array as well, because a
            // range names one: `a[1..3]` is a single place of two elements, and
            // the copy or the write reaching it moves both at once. Admitted by
            // its shape rather than by a mark on the instruction, which widens
            // what this accepts by exactly the accesses that begin at an
            // element and end at one.
            //
            // What that costs, stated rather than left to be discovered. Where
            // the stride is one -- every `[UInt8; N]`, which is what the text
            // and rendering paths move -- both tests are vacuous and this
            // arrives at the extent check alone: any offset, any width, in
            // bounds, passes. An access of no width at an element boundary
            // passes too. So over a byte array this says the access is inside
            // the object and nothing further, and the sharpness is bought back
            // only by marking the access in MIR, which is the same trade the
            // three exemptions above are held to.
            .array => |a| try self.arrayHolds(.{ .ty = a.element, .array = .ordinary }, types.concreteCount(a.length), types.strideOf(a.element), off, width),
            .enum_ => blk: {
                // The tag occupies a full word at the front, and every variant
                // is overlaid behind it.
                if (off == 0 and width == Layout.tag_width) break :blk true;
                if (self.enums) |enums| break :blk try self.enumHolds(enums, container, off, width);
                // Without an index each variant's payload is searched: one
                // binary search per variant, for the few accesses a static's
                // parts make.
                for (0..types.variantCount(container)) |variant| {
                    const v: u32 = @intCast(variant);
                    const count = types.variantFieldCount(container, v);
                    var lo: u32 = 0;
                    var hi = count;
                    while (lo < hi) {
                        const mid = lo + (hi - lo) / 2;
                        if (types.variantFieldOffset(container, v, mid) <= off) lo = mid + 1 else hi = mid;
                    }
                    var field = lo;
                    while (field > 0) {
                        field -= 1;
                        const start = types.variantFieldOffset(container, v, field);
                        if (try self.partHolds(
                            types.variantFieldType(container, v, field),
                            start,
                            off,
                            width,
                        )) break :blk true;
                        if (start != off) break;
                    }
                }
                break :blk false;
            },
            else => false,
        };
    }

    fn arrayHolds(self: Members, element: types_mod.StorageType, count: u32, stride: u64, off: u32, width: u32) std.mem.Allocator.Error!bool {
        if (stride == 0 or count == 0) return false;
        const which = off / stride;
        if (which >= count) return false;
        if (try self.partHoldsStorage(element, @intCast(which * stride), off, width)) return true;
        return off % stride == 0 and width % stride == 0 and @as(u64, off) + width <= count * stride;
    }

    /// Whether an offset names this exact type, rather than only a part with
    /// the same width. Code-pointer field addresses need the stronger answer:
    /// every structural signature occupies one word, as do unrelated scalars.
    fn hasMemberOfType(self: Members, declared: TypeId, off: u32, want: TypeId) bool {
        const container = self.module.types.erased(declared);
        if (off == 0 and container == want) return true;
        if (off == 0) switch (self.module.types.get(container)) {
            .closure => |closure| if (closure.environment == want) return true,
            else => {},
        };
        if (!self.module.layoutOf(container).isAggregate()) return false;

        const types = &self.module.types;
        return switch (types.get(container)) {
            .struct_, .closure => blk: {
                const count = types.fieldCount(container);
                var lo: u32 = 0;
                var hi: u32 = count;
                while (lo < hi) {
                    const mid = lo + (hi - lo) / 2;
                    if (types.fieldOffset(container, mid) <= off) lo = mid + 1 else hi = mid;
                }
                var at = lo;
                while (at > 0) {
                    at -= 1;
                    const start = types.fieldOffset(container, at);
                    if (self.hasMemberOfType(types.fieldType(container, at), off - start, want)) break :blk true;
                    if (start != off) break;
                }
                break :blk false;
            },
            .array => |array| blk: {
                const stride = types.strideOf(array.element);
                const count = types.concreteCount(array.length);
                if (stride == 0 or count == 0) break :blk false;
                const which = off / stride;
                if (which >= count) break :blk false;
                break :blk self.hasMemberOfType(array.element, off - @as(u32, @intCast(which * stride)), want);
            },
            .enum_ => blk: {
                // Each variant's trusted placement is non-decreasing and its
                // nonempty fields do not overlap. A code pointer occupies a
                // word, so only the last field starting at or before `off`
                // can contain it. Equal-offset empty fields precede a nonempty
                // field at that offset; trailing empty fields contain no word.
                // One binary search and recursive candidate per variant.
                for (0..types.variantCount(container)) |variant| {
                    const v: u32 = @intCast(variant);
                    var lo: u32 = 0;
                    var hi = types.variantFieldCount(container, v);
                    while (lo < hi) {
                        const mid = lo + (hi - lo) / 2;
                        if (types.variantFieldOffset(container, v, mid) <= off) lo = mid + 1 else hi = mid;
                    }
                    if (lo == 0) continue;
                    const field = lo - 1;
                    const start = types.variantFieldOffset(container, v, field);
                    if (self.hasMemberOfType(types.variantFieldType(container, v, field), off - start, want)) break :blk true;
                }
                break :blk false;
            },
            else => false,
        };
    }

    /// Whether one part accounts for an access: it is that part exactly, or it
    /// lies inside a part that has parts of its own.
    /// Whether some variant's part holds an access into the enum, read from
    /// the enum's index. **Bound:** building the index sorts every variant's
    /// parts once per verification; an access then costs a binary search and
    /// one check per distinct part reaching it -- not the enum's variant
    /// count, which an access was otherwise asked against every time.
    fn enumHolds(self: Members, enums: *EnumParts, container: TypeId, off: u32, width: u32) std.mem.Allocator.Error!bool {
        const index = enums.by_type.get(container) orelse try self.indexEnum(enums, container);
        // The last part beginning at or before the access.
        var lo: usize = 0;
        var hi: usize = index.parts.len;
        while (lo < hi) {
            const mid = lo + (hi - lo) / 2;
            if (index.parts[mid].start <= off) lo = mid + 1 else hi = mid;
        }
        var at = lo;
        while (at > 0) {
            at -= 1;
            // No part up to here reaches the access. A part ending where an
            // access of no width begins still holds it: a field of no width
            // may close that part.
            const reach = index.reach[at];
            const short = reach < off or (reach == off and width != 0);
            if (short and index.parts[at].start != off) break;
            const part = index.parts[at];
            if (try self.partHolds(part.ty, part.start, off, width)) return true;
        }
        return false;
    }

    fn indexEnum(self: Members, enums: *EnumParts, container: TypeId) std.mem.Allocator.Error!EnumParts.Index {
        const types = &self.module.types;
        var parts: std.ArrayList(EnumParts.Part) = .empty;
        errdefer parts.deinit(enums.gpa);
        for (0..types.variantCount(container)) |variant| {
            const v: u32 = @intCast(variant);
            for (0..types.variantFieldCount(container, v)) |field| {
                try parts.append(enums.gpa, .{
                    .start = types.variantFieldOffset(container, v, @intCast(field)),
                    .ty = types.variantFieldType(container, v, @intCast(field)),
                });
            }
        }
        std.mem.sort(EnumParts.Part, parts.items, {}, struct {
            fn less(_: void, a: EnumParts.Part, b: EnumParts.Part) bool {
                if (a.start != b.start) return a.start < b.start;
                return @intFromEnum(a.ty) < @intFromEnum(b.ty);
            }
        }.less);
        // One entry per place and type: a hundred variants carrying the same
        // part at the same offset are one candidate.
        var kept: usize = 0;
        for (parts.items) |part| {
            if (kept > 0 and parts.items[kept - 1].start == part.start and parts.items[kept - 1].ty == part.ty) continue;
            parts.items[kept] = part;
            kept += 1;
        }
        parts.shrinkRetainingCapacity(kept);
        const owned = try parts.toOwnedSlice(enums.gpa);
        errdefer enums.gpa.free(owned);
        const reach = try enums.gpa.alloc(u32, owned.len);
        errdefer enums.gpa.free(reach);
        var furthest: u32 = 0;
        for (owned, reach) |part, *r| {
            furthest = @max(furthest, part.start + self.module.layoutOf(part.ty).size);
            r.* = furthest;
        }
        const index: EnumParts.Index = .{ .parts = owned, .reach = reach };
        try enums.by_type.put(enums.gpa, container, index);
        return index;
    }

    fn partHolds(
        self: Members,
        part: TypeId,
        at: u32,
        off: u32,
        width: u32,
    ) std.mem.Allocator.Error!bool {
        return self.partHoldsStorage(.{ .ty = part, .array = .ordinary }, at, off, width);
    }

    fn partHoldsStorage(self: Members, part: types_mod.StorageType, at: u32, off: u32, width: u32) std.mem.Allocator.Error!bool {
        if (!coversType(self.module, part.ty)) return false;
        if (part.array == .columnar and !self.module.column_layouts.entries.contains(part.ty)) return false;
        const l = self.module.layoutOfStorage(part);
        if (off == at and width == l.size) return true;
        if (off < at or off - at > l.size) return false;
        // An access of no width at the part's end is held only by a field of
        // no width that closes the part.
        if (off - at == l.size and width != 0) return false;
        return self.isStorageMember(part, off - at, width);
    }
};

/// One function's worth of checking. Per function rather than per module
/// because every table a check reads is the function's own.
const Function = struct {
    gpa: std.mem.Allocator,
    module: *const Module,
    sink: *Sink,
    mir: *const Mir,
    id: FunctionId,
    ok: bool = true,
    locations: []const Location = &.{},
    /// The variant parts of each enum an access reached, indexed once for
    /// the whole module.
    enum_parts: *Members.EnumParts,
    qualified_records: *const std.DynamicBitSetUnmanaged,

    const Location = @import("index_loops.zig").Position;

    /// What other functions read of this one: the types it names, its slot
    /// tables and its signature. Asked of every function before any body is
    /// walked, since a call reads its callee's.
    fn instructionSources(self: *Function) std.mem.Allocator.Error!bool {
        const extent = self.module.source_file_count orelse {
            if (self.mir.instruction_sources.len == 0) return true;
            try self.reportFunction("instruction source files have no retained FileId extent", .{});
            return false;
        };
        if (self.mir.file.index() >= extent) {
            try self.reportFunction("function source file {d} is outside the retained FileId extent {d}", .{ self.mir.file.index(), extent });
            return false;
        }
        var previous: ?InstId = null;
        for (self.mir.instruction_sources) |source| {
            if (source.instruction.index() >= self.mir.insts.len) {
                try self.reportFunction("instruction source names %{d} outside {d} instructions", .{ source.instruction.index(), self.mir.insts.len });
                return false;
            }
            if (previous) |before| if (before.index() >= source.instruction.index()) {
                try self.reportFunction("instruction source rows are not strictly ordered", .{});
                return false;
            };
            if (source.file.index() >= extent) {
                try self.reportFunction("instruction source file {d} is outside the retained FileId extent {d}", .{ source.file.index(), extent });
                return false;
            }
            previous = source.instruction;
        }
        return true;
    }

    fn describes(self: *Function) std.mem.Allocator.Error!bool {
        // In this order, and each one gates the next. Type coverage is safe to
        // enumerate without following an operand, and it must precede the
        // representation comparisons made after it. Nothing below may index a
        // table with a handle no earlier phase established: a verifier that
        // reads past an array is a defect in the pass that reports defects.
        if (!try self.instructionSources()) return false;
        if (!try self.cover()) return false;
        if (!try self.slots()) return false;
        return self.verifySignature();
    }

    fn verify(self: *Function, columnar: bool) std.mem.Allocator.Error!bool {
        if (!try self.references()) return false;
        if (!try self.loopRequests()) return false;
        if (!try self.foreignEntriesReachOnlyC()) return false;

        const locations = try @import("index_loops.zig").indexInstructions(self.gpa, self.mir);
        defer self.gpa.free(locations);
        self.locations = locations;
        defer self.locations = &.{};

        if (!try self.roles()) return false;
        if (columnar and !try self.columnProjections()) return false;
        if (self.mir.index_loops.len == 0) {
            if (@import("index_loops.zig").scopeError(self.mir)) |reason| {
                try self.report(Span.empty, "invalid counted index loop: {s}", .{reason});
                return false;
            }
        } else switch (try @import("index_loops.zig").analyzeUsingPositions(self.gpa, self.mir, locations)) {
            .invalid => |reason| {
                try self.report(Span.empty, "invalid counted index loop: {s}", .{reason});
                return false;
            },
            .valid => |proof| {
                var facts = proof;
                facts.deinit(self.gpa);
            },
        }

        const addresses = try self.gpa.alloc(Address, self.mir.insts.len);
        defer self.gpa.free(addresses);
        const places = try self.gpa.alloc(Place, self.mir.insts.len);
        defer self.gpa.free(places);
        try self.provenance(addresses, places);
        try self.accesses(places);
        if (self.ok and !try self.scopedColumnLoans(places)) return false;
        try self.escapes(places);
        // An external function's body is a declaration-only stub and is never
        // emitted. Its poison result says no implementation exists here; the
        // callable signature carries the foreign declaration's result type.
        if (!self.module.isExternal(self.id)) {
            try self.liveValues();
            // Last, because it indexes what every phase above established:
            // every handle lands, every slot has a role, every call names a
            // function whose signature the module describes.
            if (self.ok and !try storage_mod.Phase.run(self.gpa, self.module, self.mir, self.id, addresses, self.sink)) self.ok = false;
        }
        return self.ok;
    }

    fn loopRequests(self: *Function) !bool {
        var calls: std.AutoHashMapUnmanaged(InstId, void) = .empty;
        defer calls.deinit(self.gpa);
        var latches: std.AutoHashMapUnmanaged(BlockId, void) = .empty;
        defer latches.deinit(self.gpa);
        for (self.mir.loop_requests) |request| {
            if (request.header.index() >= self.mir.blocks.len or request.latch.index() >= self.mir.blocks.len) {
                try self.report(Span.empty, "loop request names a missing header or latch", .{});
                return false;
            }
            const term = self.mir.blocks[request.latch.index()].terminator;
            if (self.mir.tagOf(term) != .jump or self.mir.targetOf(term) != request.header) {
                try self.reportInstruction(term, "loop request latch does not jump to its header", .{});
                return false;
            }
            if ((try latches.getOrPut(self.gpa, request.latch)).found_existing) {
                try self.reportInstruction(term, "loop request repeats a latch", .{});
                return false;
            }
        }
        for (self.mir.loop_calls) |member| {
            if (member.header.index() >= self.mir.blocks.len or member.latch.index() >= self.mir.blocks.len or member.call.index() >= self.mir.insts.len) {
                try self.report(Span.empty, "loop call names a missing header, latch or invocation", .{});
                return false;
            }
            const term = self.mir.blocks[member.latch.index()].terminator;
            if (self.mir.tagOf(term) != .jump or self.mir.targetOf(term) != member.header) {
                try self.reportInstruction(term, "loop call latch does not jump to its header", .{});
                return false;
            }
            const tag = self.mir.tagOf(member.call);
            const ty = self.mir.typeOf(member.call);
            if ((tag != .call and tag != .call_indirect) or self.mir.resultRoleOf(member.call) != .value or
                (ty.integerInfo() == null and !ty.isFloat()))
            {
                try self.reportInstruction(member.call, "loop call does not name a numeric value invocation", .{});
                return false;
            }
            if ((try calls.getOrPut(self.gpa, member.call)).found_existing) {
                try self.reportInstruction(member.call, "loop call repeats an invocation", .{});
                return false;
            }
        }
        return true;
    }

    fn name(self: *const Function) []const u8 {
        return self.module.nameOf(self.id);
    }

    /// A violation, named where it is and pointed at where it came from.
    ///
    /// Without a rule code: every code is an index into the semantics
    /// document, a test refuses one the document does not define, and no
    /// program can provoke what is reported here. What identifies the failure
    /// is the function and the instruction, and what a reader needs is to be
    /// told plainly whose fault it is.
    fn report(self: *Function, span: Span, comptime fmt: []const u8, args: anytype) std.mem.Allocator.Error!void {
        try self.reportAt(.{ .file = self.mir.file, .span = span }, fmt, args);
    }

    fn reportInstruction(self: *Function, instruction: InstId, comptime fmt: []const u8, args: anytype) std.mem.Allocator.Error!void {
        try self.reportAt(self.mir.instructionLocation(instruction), fmt, args);
    }

    fn reportAt(self: *Function, at: @import("../support/span.zig").Loc, comptime fmt: []const u8, args: anytype) std.mem.Allocator.Error!void {
        const labels = try self.sink.arena.alloc(Label, 1);
        labels[0] = .{
            .file = at.file,
            .span = at.span,
            .message = "the code generated from here would not be what this says",
            .style = .primary,
        };
        try self.said(labels, fmt, args);
    }

    /// Where a violation with no instruction behind it is reported: the
    /// function's own shape, which has no span of its own to point at.
    fn reportFunction(
        self: *Function,
        comptime fmt: []const u8,
        args: anytype,
    ) std.mem.Allocator.Error!void {
        try self.said(&.{}, fmt, args);
    }

    fn said(
        self: *Function,
        labels: []const Label,
        comptime fmt: []const u8,
        args: anytype,
    ) std.mem.Allocator.Error!void {
        self.ok = false;
        const arena = self.sink.arena;
        const what = try std.fmt.allocPrint(arena, fmt, args);
        try self.sink.add(.{
            .severity = .err,
            .message = try std.fmt.allocPrint(
                arena,
                "compiler defect: in `{s}`, {s}",
                .{ self.name(), what },
            ),
            .labels = labels,
            .notes = &.{defect_note},
        });
    }

    // -- Phase one: every reference lands somewhere, and every block ends. --

    fn instInRange(self: *const Function, i: InstId) bool {
        return i != InstId.none and i.index() < self.mir.insts.len;
    }

    /// Checks that every handle a function holds names something, and that
    /// every block ends in exactly one terminator with none in the middle.
    ///
    /// This is what replaces the assertions the distributed build deletes.
    /// With them gone the emitter indexes an instruction array at the sentinel
    /// and prints whatever it finds.
    /// Whether the slot tables agree with each other and hold the parameters.
    fn slots(self: *Function) std.mem.Allocator.Error!bool {
        const mir = self.mir;
        if (mir.param_count > mir.locals.len) {
            try self.reportFunction(
                "there are {d} parameter(s) and {d} slot(s) to hold them",
                .{ mir.param_count, mir.locals.len },
            );
            return false;
        }

        if (mir.slot_roles.len != mir.locals.len) {
            try self.reportFunction(
                "there are {d} slot(s) and {d} slot role(s)",
                .{ mir.locals.len, mir.slot_roles.len },
            );
            return false;
        }
        if (mir.slot_arrays.len != mir.locals.len) {
            try self.reportFunction("there are {d} slot(s) and {d} storage layout(s)", .{ mir.locals.len, mir.slot_arrays.len });
            return false;
        }
        return true;
    }

    fn references(self: *Function) std.mem.Allocator.Error!bool {
        const mir = self.mir;

        if (mir.entry.index() >= mir.blocks.len) {
            try self.reportFunction(
                "control enters at block {d}, and the function has {d}",
                .{ mir.entry.index(), mir.blocks.len },
            );
            return false;
        }

        for (mir.blocks, 0..) |blk, i| {
            if (blk.start > blk.end or blk.end > mir.block_insts.len) {
                try self.reportFunction(
                    "block {d} spans {d}..{d} of {d} instruction slot(s)",
                    .{ i, blk.start, blk.end, mir.block_insts.len },
                );
                return false;
            }

            if (!self.instInRange(blk.terminator)) {
                try self.reportFunction("block {d} does not end", .{i});
                return false;
            }
            if (!mir.tagOf(blk.terminator).isTerminator()) {
                try self.reportFunction(
                    "block {d} ends in {s}, which does not end a block",
                    .{ i, @tagName(mir.tagOf(blk.terminator)) },
                );
                return false;
            }

            for (mir.block_insts[blk.start..blk.end]) |id| {
                if (!self.instInRange(id)) {
                    try self.reportFunction(
                        "block {d} holds instruction {d}, and the function has {d}",
                        .{ i, id.index(), mir.insts.len },
                    );
                    return false;
                }
                if (mir.tagOf(id).isTerminator()) {
                    try self.reportFunction(
                        "block {d} holds {s} before its end",
                        .{ i, @tagName(mir.tagOf(id)) },
                    );
                    return false;
                }
            }
        }

        for (0..mir.insts.len) |i| {
            if (!try self.operands(InstId.at(@intCast(i)))) return false;
        }
        return true;
    }

    fn operands(self: *Function, id: InstId) std.mem.Allocator.Error!bool {
        const mir = self.mir;

        switch (mir.tagOf(id).payload()) {
            .constant => {},
            .trap => {
                const trap = mir.trapOf(id);
                if (trap.message != .none and !try self.operandInRange(id, trap.message)) return false;
                if (trap.location != .none and !try self.operandInRange(id, trap.location)) return false;
            },
            // A part of a position is a number, or the address of a path,
            // which travels as an integer like every other address.
            .site => if (self.module.representationOf(mir.typeOf(id)).computation != .integer) {
                try self.reportInstruction(id, "%{d} source_site produces no integer", .{id.index()});
                return false;
            },
            .bytes => if (!try self.bytesInRange(id, mir.bytesOf(id))) return false,
            .static => if (!try self.staticNamed(id, mir.staticOf(id))) return false,
            .local => if (!try self.localInRange(id, mir.localOf(id))) return false,
            .store => {
                const s = mir.storeOf(id);
                if (!try self.localInRange(id, s.local)) return false;
                if (!try self.operandInRange(id, s.value)) return false;
            },
            .unary => {
                const operand = mir.unaryOf(id);
                if (!try self.operandInRange(id, operand)) return false;
                switch (mir.tagOf(id)) {
                    .benchmark_barrier => {
                        if (mir.typeOf(id) != .unit or mir.resultRoleOf(operand) != .managed_address) {
                            try self.reportInstruction(id, "%{d} benchmark barrier requires a managed storage address and Unit", .{id.index()});
                            return false;
                        }
                    },
                    .address_bits => {
                        if (mir.typeOf(id) != .u64 or mir.resultRoleOf(id) != .value or mir.resultRoleOf(operand) != .managed_address) {
                            try self.reportInstruction(id, "%{d} requires a managed storage address and a UInt64 result", .{id.index()});
                            return false;
                        }
                        if (mir.storageOf(operand).array != .ordinary) {
                            try self.reportInstruction(id, "%{d} cannot erase a columnar array address", .{id.index()});
                            return false;
                        }
                    },
                    .borrow, .observe => |tag| {
                        const pointer = if (tag == .borrow) id else operand;
                        const address = if (tag == .borrow) operand else id;
                        const pointer_ty = self.module.types.get(mir.typeOf(pointer));
                        // A newtype is represented by its base, so the address
                        // a borrow of one observes is typed by that base.
                        if (pointer_ty != .borrow or self.module.types.erased(pointer_ty.borrow.referent) != mir.typeOf(address) or
                            mir.resultRoleOf(pointer) != .value or mir.resultRoleOf(address) != .managed_address)
                        {
                            try self.reportInstruction(id, "%{d} has an invalid observation projection", .{id.index()});
                            return false;
                        }
                        if (mir.storageOf(pointer).array != mir.storageOf(address).array) {
                            try self.reportInstruction(id, "%{d} changes physical layout through an observation", .{id.index()});
                            return false;
                        }
                    },
                    .neg => if (!try self.sameComputation(id, operand)) return false,
                    .int_to_float => {
                        if (!isFloat(self.module.resultRepresentationOf(mir, id)) or
                            !isInteger(self.module.resultRepresentationOf(mir, operand)))
                        {
                            try self.reportInstruction(id, "%{d} converts something other than an integer to a float", .{id.index()});
                            return false;
                        }
                    },
                    .float_to_int => {
                        if (!isInteger(self.module.resultRepresentationOf(mir, id)) or
                            !isFloat(self.module.resultRepresentationOf(mir, operand)))
                        {
                            try self.reportInstruction(id, "%{d} converts something other than a float to an integer", .{id.index()});
                            return false;
                        }
                    },
                    .float_extend => {
                        if (floatBits(self.module.resultRepresentationOf(mir, id)) != 64 or
                            floatBits(self.module.resultRepresentationOf(mir, operand)) != 32)
                        {
                            try self.reportInstruction(id, "%{d} widens something other than a Float32 to a Float64", .{id.index()});
                            return false;
                        }
                    },
                    .bit_cast => {
                        const from = self.module.resultRepresentationOf(mir, operand);
                        const to = self.module.resultRepresentationOf(mir, id);
                        const ok = if (floatBits(from)) |bits|
                            unsignedBits(self.module, mir.typeOf(id)) == bits and isInteger(to)
                        else if (floatBits(to)) |bits|
                            unsignedBits(self.module, mir.typeOf(operand)) == bits and isInteger(from)
                        else
                            false;
                        if (!ok) {
                            try self.reportInstruction(id, "%{d} reinterprets something other than a float and the unsigned integer of its width", .{id.index()});
                            return false;
                        }
                    },
                    .float_truncate => {
                        if (floatBits(self.module.resultRepresentationOf(mir, id)) != 32 or
                            floatBits(self.module.resultRepresentationOf(mir, operand)) != 64)
                        {
                            try self.reportInstruction(id, "%{d} narrows something other than a Float64 to a Float32", .{id.index()});
                            return false;
                        }
                    },
                    else => {},
                }
            },
            .float_math => {
                const math = mir.floatMathOf(id);
                if (!try self.operandInRange(id, math.lhs)) return false;
                if (mir.typeOf(id) != .f64 or mir.typeOf(math.lhs) != .f64 or
                    mir.resultRoleOf(id) != .value or mir.resultRoleOf(math.lhs) != .value)
                {
                    try self.reportInstruction(id, "%{d} requires Float64 math operands and result values", .{id.index()});
                    return false;
                }
                if (math.operation.arity() == 1) {
                    if (math.rhs != .none) {
                        try self.reportInstruction(id, "%{d} gives a unary math operation a second operand", .{id.index()});
                        return false;
                    }
                } else {
                    if (!try self.operandInRange(id, math.rhs)) return false;
                    if (mir.typeOf(math.rhs) != .f64 or mir.resultRoleOf(math.rhs) != .value) {
                        try self.reportInstruction(id, "%{d} requires a Float64 exponent value", .{id.index()});
                        return false;
                    }
                }
            },
            .subspan => {
                const part = mir.subspanOf(id);
                for ([_]InstId{ part.destination, part.source, part.start, part.count }) |operand| {
                    if (!try self.operandInRange(id, operand)) return false;
                }
                if (!self.columnarSubspan(id, part)) {
                    try self.reportInstruction(id, "%{d} requires a columnar slice receiver and compatible Option payload", .{id.index()});
                    return false;
                }
            },
            .columnar_split => {
                const split = mir.columnarSplitOf(id);
                for ([_]InstId{ split.owner, split.index, split.left, split.right }) |operand| {
                    if (!try self.operandInRange(id, operand)) return false;
                }
            },
            .column_projection => {
                const column = mir.columnProjectionOf(id);
                if (!try self.operandInRange(id, column.destination) or !try self.operandInRange(id, column.owner)) return false;
                if (!self.columnarProjectionIsVerified(id, column)) {
                    try self.reportInstruction(id, "%{d} requires a canonical ordinary descriptor for the matching live column", .{id.index()});
                    return false;
                }
            },
            .column_transfer => {
                if (mir.columnTransferOperands(id) == null) {
                    try self.reportInstruction(id, "%{d} column transfer operands are out of range", .{id.index()});
                    return false;
                }
                const field = mir.columnTransferOf(id);
                for ([_]InstId{ field.collection, field.row, field.bounds }) |operand| {
                    if (!try self.operandInRange(id, operand)) return false;
                }
                if (mir.tagOf(id) != .columnar_field_addr and !try self.operandInRange(id, field.value)) return false;
            },
            .binary, .field => {
                const p = mir.binaryOf(id);
                if (!try self.operandInRange(id, p.lhs)) return false;
                if (!try self.operandInRange(id, p.rhs)) return false;
                if (mir.tagOf(id) == .field_addr and !try self.variantPayload(id)) return false;

                // Arithmetic and comparison take operands with matching
                // recorded result representations. A mismatched pair is
                // refused here while the report can name the instruction.
                switch (mir.tagOf(id)) {
                    .columnar_vec_range => {
                        if (!self.columnarVectorRange(id, p.lhs, p.rhs)) {
                            try self.reportInstruction(id, "%{d} requires a borrowed range of the canonical columnar vector receiver", .{id.index()});
                            return false;
                        }
                    },
                    .bit_and, .bit_xor, .bit_or, .shift_left, .shift_right => {
                        const ty = mir.typeOf(id);
                        const want = self.module.resultRepresentationOf(mir, id);
                        if (!ty.isUnsignedInteger() or !isInteger(want) or mir.typeOf(p.lhs) != ty or mir.typeOf(p.rhs) != ty or
                            !sameResultType(self.module.resultRepresentationOf(mir, p.lhs), want) or
                            !sameResultType(self.module.resultRepresentationOf(mir, p.rhs), want))
                        {
                            try self.reportInstruction(id, "%{d} requires identical unsigned integer types", .{id.index()});
                            return false;
                        }
                    },
                    .add, .sub, .mul, .div, .rem => {
                        const want = self.module.resultRepresentationOf(mir, id);
                        if (!sameResultType(self.module.resultRepresentationOf(mir, p.lhs), want) or
                            !sameResultType(self.module.resultRepresentationOf(mir, p.rhs), want))
                        {
                            try self.reportInstruction(id, "%{d} mixes computation representations", .{id.index()});
                            return false;
                        }
                    },
                    .cmp_eq, .cmp_ne, .cmp_lt, .cmp_le, .cmp_gt, .cmp_ge => {
                        if (!sameResultType(
                            self.module.resultRepresentationOf(mir, p.lhs),
                            self.module.resultRepresentationOf(mir, p.rhs),
                        )) {
                            try self.reportInstruction(id, "%{d} compares across computation representations", .{id.index()});
                            return false;
                        }
                        if (!isBoolean(self.module.resultRepresentationOf(mir, id))) {
                            try self.reportInstruction(id, "%{d} comparison does not produce Boolean computation", .{id.index()});
                            return false;
                        }
                    },
                    else => {},
                }
            },
            .raw_access => {
                if (!mir.rawAccessDataInRange(id)) {
                    try self.reportInstruction(id, "%{d} raw access metadata is out of range", .{id.index()});
                    return false;
                }
                const raw = mir.rawAccessOf(id);
                if (!try self.operandInRange(id, raw.address)) return false;
                if (raw.length != .none and !try self.operandInRange(id, raw.length)) return false;
                if (mir.tagOf(id) == .store_raw and !try self.operandInRange(id, raw.value)) return false;
                if (raw.overflow_check != .none and !try self.operandInRange(id, raw.overflow_check)) return false;
                if (raw.bounds_check != .none and !try self.operandInRange(id, raw.bounds_check)) return false;
                if (raw.alignment_check != .none and !try self.operandInRange(id, raw.alignment_check)) return false;
            },
            .check => {
                const c = mir.checkOf(id);
                if (!try self.operandInRange(id, c.value)) return false;
                const computation = self.module.resultRepresentationOf(mir, id);
                const operand = self.module.resultRepresentationOf(mir, c.value);
                const allowed = switch (c.kind) {
                    .division_by_zero, .overflow, .conversion_out_of_range => isInteger(computation) and isInteger(operand),
                    .index_out_of_bounds, .misaligned_access, .precondition_failed => isBoolean(computation) and isBoolean(operand),
                    .unreachable_reached, .assertion_failed, .panic, .not_a_number => false,
                };
                if (!allowed) {
                    try self.reportInstruction(id, "%{d} checks a non-integer value for {s}", .{ id.index(), @tagName(c.kind) });
                    return false;
                }
            },
            .call => {
                const c = mir.insts.items(.data)[id.index()].call;
                const at = c.args.index();
                if (at >= mir.extra.len) {
                    try self.reportInstruction(id, "%{d} keeps its arguments at {d} of {d}", .{
                        id.index(), at, mir.extra.len,
                    });
                    return false;
                }
                const n = mir.extra[at].index();
                if (at + 1 + n > mir.extra.len) {
                    try self.reportInstruction(id, "%{d} passes {d} argument(s), and {d} follow", .{
                        id.index(), n, mir.extra.len - at - 1,
                    });
                    return false;
                }
                if (c.func.index() >= self.module.functions.len) {
                    try self.reportInstruction(id, "%{d} calls function {d}, and the module has {d}", .{
                        id.index(), c.func.index(), self.module.functions.len,
                    });
                    return false;
                }
                for (mir.extra[at + 1 ..][0..n]) |a| {
                    if (!try self.operandInRange(id, a)) return false;
                }
            },
            .function => {
                const function = mir.functionOf(id);
                if (function.index() >= self.module.functions.len) {
                    try self.reportInstruction(id, "%{d} names function {d}, and the module has {d}", .{
                        id.index(), function.index(), self.module.functions.len,
                    });
                    return false;
                }
                if (self.module.representationOf(mir.typeOf(id)).computation != .code_pointer) {
                    try self.reportInstruction(id, "%{d} does not produce a code pointer", .{id.index()});
                    return false;
                }
                if (mir.tagOf(id) == .function_addr and self.module.isExternal(function)) {
                    try self.reportInstruction(id, "%{d} ordinary callable names an external function {d}", .{ id.index(), function.index() });
                    return false;
                }
                if (self.isRowRelocationRuntime(function)) {
                    try self.reportInstruction(id, "%{d} code pointer cannot erase typed row relocation", .{id.index()});
                    return false;
                }
                if (self.isPreparedColumnarConstructor(function)) {
                    try self.reportInstruction(id, "%{d} code pointer cannot erase columnar vector formation", .{id.index()});
                    return false;
                }
                const body = self.module.functionOf(function);
                if (!self.codePointerStorageMatches(body, mir.typeOf(id), self.module.isExternal(function))) {
                    try self.reportInstruction(id, "%{d} code pointer cannot erase a columnar function ABI", .{id.index()});
                    return false;
                }
                const target = body.signature;
                const fits = self.module.types.callableConverts(target, mir.typeOf(id)) or
                    (mir.tagOf(id) == .foreign_function_addr and sameForeignEntry(&self.module.types, target, mir.typeOf(id)));
                if (!fits) {
                    try self.reportInstruction(id, "%{d} signature differs from function {d}", .{ id.index(), function.index() });
                    return false;
                }
            },
            .indirect_call => {
                if (!mir.indirectCallDataInRange(id)) {
                    try self.reportInstruction(id, "%{d} indirect call metadata is out of range", .{id.index()});
                    return false;
                }
                const call = mir.indirectCallOf(id);
                if (!try self.operandInRange(id, call.callee)) return false;
                if (!std.meta.eql(
                    self.module.resultRepresentationOf(mir, call.callee),
                    mir_mod.ResultRepresentation{ .computation = .code_pointer },
                )) {
                    try self.reportInstruction(id, "%{d} callee is not a code pointer", .{id.index()});
                    return false;
                }
                const signature = switch (self.module.types.get(mir.typeOf(call.callee))) {
                    .callable => |signature| signature,
                    else => {
                        try self.reportInstruction(id, "%{d} callee type is not a structural callable", .{id.index()});
                        return false;
                    },
                };
                if (!try self.indirectSignatureDataInRange(id, signature, call.args.len)) return false;
                for (call.args) |arg| {
                    if (!try self.operandInRange(id, arg)) return false;
                }
            },
            .target => if (!try self.blockInRange(id, mir.targetOf(id))) return false,
            .branch => {
                const br = mir.branchOf(id);
                if (!try self.operandInRange(id, br.cond)) return false;
                if (!try self.blockInRange(id, br.then_block)) return false;
                if (!try self.blockInRange(id, br.else_block)) return false;
            },
        }
        return try self.codePointers(id) and try self.dataPointers(id);
    }

    /// Code pointers enter MIR through `function_addr`; loads, calls, stores,
    /// arguments and returns only transport one already produced. Numeric and
    /// comparison operations cannot construct or inspect one as a number.
    fn codePointers(self: *Function, id: InstId) std.mem.Allocator.Error!bool {
        const mir = self.mir;
        const tag = mir.tagOf(id);
        const pointer_type = self.isCodePointerType(mir.typeOf(id));
        const produces_pointer = std.meta.eql(
            self.module.resultRepresentationOf(mir, id),
            mir_mod.ResultRepresentation{ .computation = .code_pointer },
        );
        switch (tag) {
            .constant, .bytes_addr, .source_site => if (produces_pointer) {
                try self.reportInstruction(id, "%{d} {s} cannot produce a code pointer", .{ id.index(), @tagName(tag) });
                return false;
            },
            .bit_and, .bit_xor, .bit_or, .shift_left, .shift_right, .add, .sub, .mul, .div, .rem, .neg => if (produces_pointer) {
                try self.reportInstruction(id, "%{d} cannot apply arithmetic to a code pointer", .{id.index()});
                return false;
            },
            .cmp_eq, .cmp_ne, .cmp_lt, .cmp_le, .cmp_gt, .cmp_ge => {
                const pair = mir.binaryOf(id);
                if (self.isCodePointerValue(pair.lhs) or self.isCodePointerValue(pair.rhs)) {
                    try self.reportInstruction(id, "%{d} cannot compare code pointers", .{id.index()});
                    return false;
                }
            },
            .call => if (produces_pointer) {
                const result = self.module.functionOf(mir.callOf(id).func).return_type;
                if (mir.typeOf(id) != result) {
                    if (self.module.representationOf(result).computation == .code_pointer) {
                        try self.reportInstruction(id, "%{d} call cannot change its code pointer signature", .{id.index()});
                    } else {
                        try self.reportInstruction(id, "%{d} call cannot produce a code pointer from its result", .{id.index()});
                    }
                    return false;
                }
            },
            .addr_of => if (pointer_type and mir.typeOf(id) != mir.locals[mir.localOf(id).index()]) {
                try self.reportInstruction(id, "%{d} takes a code pointer address of a different slot type", .{id.index()});
                return false;
            },
            .field_addr => if (pointer_type) {
                const pair = mir.binaryOf(id);
                if (mir.resultRoleOf(pair.lhs) != .managed_address) {
                    try self.reportInstruction(id, "%{d} takes a code pointer field address through a non-address value", .{id.index()});
                    return false;
                }
                const offset = if (mir.tagOf(pair.rhs) == .constant)
                    mir.constantOf(pair.rhs)
                else
                    -1;
                const reaches = if (offset < 0)
                    self.indexesElementOfType(mir, mir.typeOf(pair.lhs), pair.rhs, mir.typeOf(id))
                else
                    offset <= std.math.maxInt(u32) and self.members().hasMemberOfType(mir.typeOf(pair.lhs), @intCast(offset), mir.typeOf(id));
                if (!reaches) {
                    try self.reportInstruction(id, "%{d} takes a code pointer address of a different field type", .{id.index()});
                    return false;
                }
            },
            .load_indirect => if (produces_pointer) {
                const address = mir.unaryOf(id);
                if (mir.resultRoleOf(address) == .managed_address and mir.typeOf(address) != mir.typeOf(id)) {
                    try self.reportInstruction(id, "%{d} loads a code pointer through an address of a different type", .{id.index()});
                    return false;
                }
            },
            .store_indirect => if (pointer_type) {
                const address = mir.binaryOf(id).lhs;
                if (mir.resultRoleOf(address) == .managed_address and mir.typeOf(address) != mir.typeOf(id)) {
                    try self.reportInstruction(id, "%{d} stores a code pointer through an address of a different type", .{id.index()});
                    return false;
                }
            },
            .copy_value, .move_value => if (pointer_type) {
                const pair = mir.binaryOf(id);
                if (mir.resultRoleOf(pair.rhs) != .managed_address) {
                    try self.reportInstruction(id, "%{d} copies a code pointer from a non-address value", .{id.index()});
                    return false;
                }
                if (mir.resultRoleOf(pair.lhs) != .managed_address) {
                    try self.reportInstruction(id, "%{d} copies a code pointer into a non-address value", .{id.index()});
                    return false;
                }
                if (mir.typeOf(pair.rhs) != mir.typeOf(id)) {
                    try self.reportInstruction(id, "%{d} copies a code pointer from an address of a different type", .{id.index()});
                    return false;
                }
                if (mir.typeOf(pair.lhs) != mir.typeOf(id)) {
                    try self.reportInstruction(id, "%{d} copies a code pointer into an address of a different type", .{id.index()});
                    return false;
                }
            },

            // These either transport values, produce managed addresses or no
            // value, or enforce their own non-pointer computation class above.
            .load,
            .store,
            .load_raw,
            .store_raw,
            .storage_addr,
            .columnar_vec_range,
            .columnar_subspan,
            .columnar_split,
            .columnar_slice,
            .columnar_view,
            .columnar_read,
            .columnar_write,
            .columnar_field_addr,
            .static_addr,
            .benchmark_barrier,
            .address_bits,
            .borrow,
            .observe,
            .int_to_float,
            .float_to_int,
            .float_extend,
            .float_truncate,
            .bit_cast,
            .float_math,
            .check,
            .function_addr,
            .foreign_function_addr,
            .call_indirect,
            .call_noreturn,
            .call_indirect_noreturn,
            .ret,
            .jump,
            .branch,
            .trap,
            => {},
        }
        return true;
    }

    /// A C-callable entry follows C's convention, so only C may call it: every
    /// use of a `foreign_function_addr` is an argument of a direct call to an
    /// `extern`. One pass over the function's instructions, reading each
    /// operand once.
    fn foreignEntriesReachOnlyC(self: *Function) std.mem.Allocator.Error!bool {
        const mir = self.mir;
        for (0..mir.insts.len) |i| {
            const user = InstId.at(@intCast(i));
            if (mir.tagOf(user).payload() == .call and self.module.isExternal(mir.callOf(user).func)) continue;
            var scratch: [6]InstId = undefined;
            const payload_refs = mir.operandRefs(user, &scratch);
            for (payload_refs.fixed) |operand| if (try self.refuseForeignEntry(user, operand)) return false;
            for (payload_refs.args) |operand| if (try self.refuseForeignEntry(user, operand)) return false;
        }
        return true;
    }

    /// Reports `operand` where it is a C-callable entry used by `user`, which
    /// is not a direct call to an `extern`.
    fn refuseForeignEntry(self: *Function, user: InstId, operand: InstId) std.mem.Allocator.Error!bool {
        if (operand == .none or operand.index() >= self.mir.insts.len) return false;
        if (self.mir.tagOf(operand) != .foreign_function_addr) return false;
        try self.reportInstruction(user, "%{d} uses C-callable entry %{d} as something other than an argument of an extern call", .{ user.index(), operand.index() });
        return true;
    }

    /// Observation values are typed pointers. Only checked borrowing creates
    /// them; transport cannot change the observed type or inspect the address.
    fn dataPointers(self: *Function, id: InstId) std.mem.Allocator.Error!bool {
        const mir = self.mir;
        const tag = mir.tagOf(id);
        const is_pointer = self.module.representationOf(mir.typeOf(id)).computation == .data_pointer;
        if (is_pointer and mir.resultRoleOf(id) == .value) switch (tag) {
            .borrow, .load, .load_indirect, .load_raw, .call, .call_indirect => {},
            else => {
                try self.reportInstruction(id, "%{d} cannot manufacture an observation pointer", .{id.index()});
                return false;
            },
        };
        switch (tag) {
            .load_indirect => if (is_pointer and mir.typeOf(mir.unaryOf(id)) != mir.typeOf(id)) {
                try self.reportInstruction(id, "%{d} loads an observation through a different type", .{id.index()});
                return false;
            },
            .cmp_eq, .cmp_ne, .cmp_lt, .cmp_le, .cmp_gt, .cmp_ge => {
                const pair = mir.binaryOf(id);
                if (self.module.representationOf(mir.typeOf(pair.lhs)).computation == .data_pointer or
                    self.module.representationOf(mir.typeOf(pair.rhs)).computation == .data_pointer)
                {
                    try self.reportInstruction(id, "%{d} cannot compare observation addresses", .{id.index()});
                    return false;
                }
            },
            else => {},
        }
        return true;
    }

    /// What a typed pointer of type `wants` loses by being carried as a value
    /// of type `got`, or null where nothing is lost. Two code pointers share a
    /// representation and differ in the signature they are called through;
    /// two observations share one and differ in the referent they read. So a
    /// pointer passed or returned keeps its exact type, while every other
    /// value is held only to its computation representation.
    fn pointerTransportLoss(self: *const Function, wants: TypeId, got: TypeId) ?PointerLoss {
        if (got == wants) return null;
        return switch (self.module.representationOf(wants).computation) {
            .code_pointer => .{ .pointer = "code pointer", .a_pointer = "a code pointer", .identity = "signature" },
            .data_pointer => .{ .pointer = "observation", .a_pointer = "an observation", .identity = "referent" },
            else => null,
        };
    }

    const PointerLoss = struct { pointer: []const u8, a_pointer: []const u8, identity: []const u8 };

    fn isCodePointerValue(self: *const Function, id: InstId) bool {
        return std.meta.eql(
            self.module.resultRepresentationOf(self.mir, id),
            mir_mod.ResultRepresentation{ .computation = .code_pointer },
        );
    }

    fn isCodePointerType(self: *const Function, ty: TypeId) bool {
        return self.module.representationOf(ty).computation == .code_pointer;
    }

    fn codePointerStorageMatches(self: *const Function, body: *const Mir, signature_type: TypeId, external: bool) bool {
        const types = &self.module.types;
        const signature = switch (types.get(signature_type)) {
            .callable => |signature| signature,
            else => return false,
        };
        if (signature.first_param > types.callable_params.len or
            signature.param_count > types.callable_params.len - signature.first_param) return false;
        if (external) {
            if (signature.result_storage != .ordinary or !body.hasOrdinaryCallableLayout()) return false;
            for (types.callableParams(signature)) |param| if (param.storage != .ordinary) return false;
            return true;
        }
        if (body.return_array != signature.result_storage or
            body.param_count != signature.param_count or
            body.param_count > body.slot_arrays.len) return false;
        for (body.slot_arrays[0..body.param_count], types.callableParams(signature)) |mode, param| {
            if (mode != param.storage) return false;
        }
        return true;
    }

    fn indirectSignatureDataInRange(
        self: *Function,
        id: InstId,
        signature: types_mod.CallableSignature,
        argument_count: usize,
    ) std.mem.Allocator.Error!bool {
        const params_len = self.module.types.callable_params.len;
        if (signature.first_param > params_len or signature.param_count > params_len - signature.first_param) {
            try self.reportInstruction(id, "%{d} indirect call signature metadata is out of range", .{id.index()});
            return false;
        }
        if (!self.covers(signature.result)) {
            try self.reportInstruction(id, "%{d} indirect call signature result is out of range", .{id.index()});
            return false;
        }
        const types = &self.module.types;
        if (self.module.findStorageLayout(signature.physicalResult(types)) == null) {
            try self.reportInstruction(id, "%{d} indirect call signature result has no physical layout", .{id.index()});
            return false;
        }
        if (argument_count != signature.param_count) {
            try self.reportInstruction(id, "%{d} passes {d} argument(s) through a pointer taking {d}", .{
                id.index(), argument_count, signature.param_count,
            });
            return false;
        }
        for (self.module.types.callableParams(signature)) |param| {
            if (!self.covers(param.ty)) {
                try self.reportInstruction(id, "%{d} indirect call signature parameter type is out of range", .{id.index()});
                return false;
            }
            if (self.module.findStorageLayout(param.physicalStorage(types)) == null) {
                try self.reportInstruction(id, "%{d} indirect call signature parameter has no physical layout", .{id.index()});
                return false;
            }
        }
        return true;
    }

    /// A field address naming a variant names one its base's enum declares,
    /// a position in that variant's payload, and the offset the position
    /// sits at. The storage phase reads the variant to tell a read of one
    /// payload from a read of another, which share their bytes, so a wrong
    /// variant would hide a use of storage that changed. The address is
    /// of the payload's own type, as a field address names its field's.
    fn variantPayload(self: *Function, id: InstId) std.mem.Allocator.Error!bool {
        const mir = self.mir;
        const f = mir.fieldAddrOf(id);
        if (f.variant == .none) return true;
        const types = &self.module.types;
        const base = mir.storageOf(f.base);
        const placement = types.variantPlacement(base, f.variant.index(), @intFromEnum(f.part));
        const named = self.covers(mir.typeOf(f.base)) and self.covers(mir.typeOf(id)) and
            f.part != .none and placement != null and mir.tagOf(f.offset) == .constant and
            mir.constantOf(f.offset) == placement.?.offset and
            mir.storageOf(id).array == placement.?.storage.array and
            types.erased(mir.typeOf(id)) == types.erased(placement.?.storage.ty) and
            (!base.array.isGrowableColumnar() or mir.typeOf(f.offset) == .u64);
        if (named) return true;
        if (base.array.isGrowableColumnar()) {
            try self.reportInstruction(id, "%{d} does not match its columnar sum payload", .{id.index()});
            return false;
        }
        try self.reportInstruction(id, "%{d} names a variant payload the enum at its base does not hold there", .{id.index()});
        return false;
    }

    const ColumnBound = struct { index: InstId, limit: u32, comparison: mir_mod.Inst.Tag };
    const ColumnBounds = std.AutoHashMapUnmanaged(ColumnBound, InstId);

    /// Follow each block in execution order. A forward index must be smaller
    /// than the column's length. A from-end distance must be in 1..=length
    /// before subtracting it from that length. Facts expire at block end.
    fn columnProjections(self: *Function) std.mem.Allocator.Error!bool {
        const mir = self.mir;
        var bounds: ColumnBounds = .empty;
        defer bounds.deinit(self.gpa);

        for (0..mir.blockCount()) |block| {
            bounds.clearRetainingCapacity();
            for (mir.instsOf(BlockId.at(@intCast(block)))) |id| {
                switch (mir.tagOf(id)) {
                    .check => if (self.columnBound(id)) |bound| {
                        const first = try bounds.getOrPut(self.gpa, bound);
                        if (!first.found_existing) first.value_ptr.* = id;
                    },
                    .field_addr => if (!try self.columnProjection(id, &bounds)) return false,
                    else => {},
                }
            }
        }
        return true;
    }

    fn columnBound(self: *const Function, id: InstId) ?ColumnBound {
        const mir = self.mir;
        const check = mir.checkOf(id);
        if (check.kind != .index_out_of_bounds) return null;
        const comparison = mir.tagOf(check.value);
        switch (comparison) {
            .cmp_lt, .cmp_le, .cmp_ge => {},
            else => return null,
        }
        const values = mir.binaryOf(check.value);
        const info = mir.typeOf(values.lhs).integerInfo() orelse return null;
        if (info.signed or mir.tagOf(values.rhs) != .constant or mir.typeOf(values.rhs) != .u64) return null;
        const limit = std.math.cast(u32, mir.constantOf(values.rhs)) orelse return null;
        return .{ .index = values.lhs, .limit = limit, .comparison = comparison };
    }

    fn checkedColumnIndex(self: *const Function, index: InstId, offset: InstId, count: u32, bounds: *const ColumnBounds) bool {
        if (bounds.get(.{ .index = index, .limit = count, .comparison = .cmp_lt })) |check| {
            if (self.precedes(check, offset)) return true;
        }
        const mir = self.mir;
        if (mir.tagOf(index) != .sub or mir.typeOf(index) != .u64) return false;
        const distance = mir.binaryOf(index);
        const lower = bounds.get(.{ .index = distance.rhs, .limit = 1, .comparison = .cmp_ge }) orelse return false;
        const upper = bounds.get(.{ .index = distance.rhs, .limit = count, .comparison = .cmp_le }) orelse return false;
        return mir.tagOf(distance.lhs) == .constant and mir.typeOf(distance.lhs) == .u64 and
            mir.constantOf(distance.lhs) == count and mir.typeOf(distance.rhs) == .u64 and
            self.precedes(lower, index) and self.precedes(upper, index) and self.precedes(index, offset);
    }

    fn columnProjection(self: *Function, id: InstId, bounds: *const ColumnBounds) std.mem.Allocator.Error!bool {
        const mir = self.mir;
        const field = mir.fieldAddrOf(id);
        const types = &self.module.types;
        const of = mir.typeOf(field.base);
        if (!self.covers(of)) return false;
        const mode = mir.storageOf(field.base).array;
        const source = types.get(of);
        if (mode == .columnar) {
            if (source != .array or !self.covers(source.array.element)) return false;
            if (types.get(source.array.element) != .array) return self.columnAddress(id, field);
        } else {
            // A projection directly from an ordinary column is still held
            // to that column's named element or checked index, not just its extent.
            if (mir.tagOf(field.base) != .field_addr) return true;
            const column = mir.fieldAddrOf(field.base);
            if (!self.instInRange(column.base) or mir.storageOf(column.base).array != .columnar) return true;
        }
        const array = switch (source) {
            .array => |a| a,
            else => return true, // The column's own verifier diagnoses this base.
        };
        const count = types.arrayCount(array.length);
        const result = types.get(mir.typeOf(id));
        if (mode == .ordinary and count != null and mir.typeOf(id) != array.element and result == .array) {
            if (self.checkedColumnRange(id, array.element, count.?)) return true;
            try self.reportInstruction(id, "%{d} does not select an aligned, in-bounds range of its column", .{id.index()});
            return false;
        }
        if (field.variant != .none or mir.typeOf(id) != array.element or
            mir.storageOf(id).array != mode or count == null or
            (field.part != .none and @intFromEnum(field.part) >= count.?))
        {
            try self.reportInstruction(id, "%{d} has no verified column element selection", .{id.index()});
            return false;
        }
        const stride = switch (mode) {
            .ordinary => types.strideOf(array.element),
            .columnar => blk: {
                const element = self.module.column_layouts.entries.get(array.element) orelse return false;
                break :blk Layout.alignUp(element.storage.size, element.storage.alignment);
            },
            .columnar_range, .columnar_vec => return false,
        };
        if (field.part != .none) {
            const ordinal = @intFromEnum(field.part);
            if (mir.tagOf(field.offset) == .constant and mir.typeOf(field.offset) == .u64 and
                mir.constantOf(field.offset) == @as(u64, ordinal) * stride)
            {
                return true;
            }
        } else if (mir.tagOf(field.offset) == .mul and mir.typeOf(field.offset) == .u64) {
            const scale = mir.binaryOf(field.offset);
            if (mir.tagOf(scale.rhs) == .constant and mir.typeOf(scale.rhs) == .u64 and
                mir.constantOf(scale.rhs) == stride)
            {
                if (self.checkedColumnIndex(scale.lhs, field.offset, count.?, bounds)) return true;
                try self.reportInstruction(id, "%{d} has no preceding check for this column index", .{id.index()});
                return false;
            }
        }
        try self.reportInstruction(id, "%{d} uses a different column element stride from its layout", .{id.index()});
        return false;
    }

    /// Fixed ranges lower to an unnamed displacement and an array result
    /// whose element count certifies the extent of the selected place.
    fn checkedColumnRange(self: *const Function, id: InstId, element: TypeId, count: u32) bool {
        const mir = self.mir;
        const field = mir.fieldAddrOf(id);
        if (field.part != .none or field.variant != .none or mir.storageOf(id).array != .ordinary or
            mir.tagOf(field.offset) != .constant or mir.typeOf(field.offset) != .u64) return false;

        const types = &self.module.types;
        const result = types.get(mir.typeOf(id)).array;
        const length = types.arrayCount(result.length) orelse return false;
        if (result.element != element or length == 0) return false;

        const offset = std.math.cast(u64, mir.constantOf(field.offset)) orelse return false;
        const stride = types.strideOf(element);
        const start = if (offset == 0) 0 else blk: {
            if (stride == 0 or offset % stride != 0) return false;
            break :blk offset / stride;
        };
        const rows = column_layout.RowRange.fromLive(count, count, start, length) orelse return false;
        const column: column_layout.Column = .{ .offset = 0, .stride = stride };
        const backing = self.module.layoutOfStorage(mir.storageOf(field.base));
        const projected = column.window(count, rows, backing.size) orelse return false;
        return projected.offset == offset and projected.size == self.module.layoutOfStorage(mir.storageOf(id)).size;
    }

    fn columnAddress(self: *Function, id: InstId, field: mir_mod.Inst.FieldAddr) std.mem.Allocator.Error!bool {
        const mir = self.mir;
        const types = &self.module.types;
        const of = mir.typeOf(field.base);
        const column_ty = mir.typeOf(id);
        if (!self.covers(of) or !self.covers(column_ty)) return false;
        const wanted = @intFromEnum(field.part);
        const checked = checked: {
            if (field.part == .none or field.variant != .none) break :checked null;
            const array = switch (types.get(of)) {
                .array => |a| a,
                else => break :checked null,
            };
            const result = switch (types.get(column_ty)) {
                .array => |a| a,
                else => break :checked null,
            };
            if (!self.covers(array.element) or wanted >= types.fieldCount(array.element) or array.length != result.length)
                break :checked null;
            const storage = types.fieldStorage(array.element, wanted);
            if (storage.ty != result.element or storage.array != mir.storageOf(id).array) break :checked null;

            const layout = self.module.column_layouts.entries.get(of) orelse break :checked null;
            if (wanted >= layout.columns.len) break :checked null;
            break :checked layout.columns[wanted];
        };
        const geometry = checked orelse {
            try self.reportInstruction(id, "%{d} does not name a contiguous column of its base", .{id.index()});
            return false;
        };
        if (mir.tagOf(field.offset) == .constant and mir.typeOf(field.offset) == .u64 and
            mir.constantOf(field.offset) == geometry.offset)
        {
            return true;
        }
        try self.reportInstruction(id, "%{d} uses a different column offset from its layout", .{id.index()});
        return false;
    }

    fn operandInRange(self: *Function, id: InstId, operand: InstId) std.mem.Allocator.Error!bool {
        const mir = self.mir;
        if (!self.instInRange(operand)) {
            try self.reportInstruction(id, "%{d} reads %{d}, and the function has {d} instruction(s)", .{
                id.index(), operand.index(), mir.insts.len,
            });
            return false;
        }
        if (mir.tagOf(operand) != .field_addr) return true;
        const field = mir.fieldAddrOf(operand);
        if (!self.instInRange(field.base) or field.variant != .none or !mir.storageOf(field.base).array.isGrowableColumnar()) return true;
        // The validated header field supplies a value, never a borrow or
        // a writable place that could change the collection's live extent.
        if (mir.tagOf(id) == .load_indirect and mir.typeOf(id) == .u64) return true;
        if (self.columnarBackingRoutine()) |allowed| {
            const raw = self.module.types.raw_accesses;
            if (mir.tagOf(id) == .store_indirect and mir.typeOf(operand) == .u64 and
                (allowed == raw.storage_push_columns or allowed == raw.storage_take_columns or
                    allowed == raw.storage_remove_columns or allowed == raw.storage_release_columns)) return true;
            if ((allowed == raw.storage_finish_columns or allowed == raw.storage_dispose) and
                self.movesColumnarBackingToLocal(id, operand)) return true;
            if (mir.tagOf(id) == .call) {
                const call = mir.callOf(id);
                if (call.func.index() < self.module.origins.len and call.args.len != 0 and call.args[0] == operand) {
                    const body = self.module.originOf(call.func).body;
                    if (body == .declaration and body.declaration == allowed) return true;
                }
            }
        }
        if (self.consumesColumnarBacking(field.base) and self.movesColumnarBackingToLocal(id, operand)) return true;
        try self.reportInstruction(id, "%{d} uses a columnar collection header address outside a length read", .{id.index()});
        return false;
    }

    fn consumesColumnarBacking(self: *const Function, base: InstId) bool {
        const mir = self.mir;
        if (self.id.index() >= self.module.origins.len or mir.param_count != 1 or
            mir.slotStorageOf(.at(0)).array != .columnar_vec or
            (mir.tagOf(base) != .addr_of and mir.tagOf(base) != .load) or mir.localOf(base) != LocalId.at(0)) return false;
        const body = self.module.originOf(self.id).body;
        if (body != .declaration or body.declaration == .none) return false;
        const raw = self.module.types.raw_accesses;
        return body.declaration == raw.vec_to_rows or body.declaration == raw.vec_into_columnar_allocation;
    }

    // Settlement and consuming relayout take ownership of the header in a
    // local. A lend, copy, or replacement of the vector's header is refused.
    fn movesColumnarBackingToLocal(self: *const Function, id: InstId, operand: InstId) bool {
        const mir = self.mir;
        if (mir.tagOf(id) != .move_value) return false;
        const transfer = mir.binaryOf(id);
        const destination = transfer.lhs;
        return transfer.rhs == operand and self.instInRange(destination) and
            mir.tagOf(destination) == .addr_of and
            mir.localOf(destination).index() >= mir.param_count and
            mir.storageOf(destination).compatible(mir.storageOf(operand)) and
            mir.typeOf(id) == mir.typeOf(operand);
    }

    fn columnarBackingRoutine(self: *const Function) ?@import("../syntax/node.zig").DeclId {
        if (self.id.index() >= self.module.origins.len or self.mir.param_count == 0 or
            self.mir.slotStorageOf(.at(0)).array != .columnar_vec) return null;
        const body = self.module.originOf(self.id).body;
        return if (body == .declaration) self.module.types.raw_accesses.columnarVectorBacking(body.declaration) else null;
    }

    fn columnarVectorRange(self: *const Function, id: InstId, destination: InstId, owner: InstId) bool {
        const mir = self.mir;
        const types = &self.module.types;
        if (self.id.index() >= self.module.origins.len) return false;
        const origin = self.module.originOf(self.id).body;
        if (origin != .declaration or !types.raw_accesses.columnarVectorSlice(origin.declaration) or
            mir.param_count != 1 or mir.typeOf(id) != .unit or
            mir.tagOf(owner) != .load or mir.localOf(owner) != LocalId.at(0) or
            mir.tagOf(destination) != .addr_of or mir.localOf(destination) == LocalId.at(0) or
            mir.resultRoleOf(owner) != .managed_address or mir.resultRoleOf(destination) != .managed_address) return false;
        const vector = mir.storageOf(owner);
        const range = mir.storageOf(destination);
        if (types.columnarVectorHeader(vector) == null or range.array != .columnar_range or
            range.ty != mir.return_type or mir.return_array != .columnar_range) return false;
        const collection = types.collectionOf(vector.ty) orelse return false;
        const borrowed = types.collectionOf(range.ty) orelse return false;
        return borrowed.kind == .slice and borrowed.row == collection.row;
    }

    fn columnarSplit(self: *const Function, id: InstId) bool {
        const mir = self.mir;
        const types = &self.module.types;
        if (self.id.index() >= self.module.origins.len) return false;
        const origin = self.module.originOf(self.id).body;
        if (origin != .declaration or mir.param_count != 3 or mir.typeOf(id) != .unit) return false;
        const block = self.locations[id.index()].block orelse return false;
        if (mir.tagOf(mir.blocks[block.index()].terminator) != .ret) return false;
        const split = mir.columnarSplitOf(id);
        if (mir.tagOf(split.owner) != .load or mir.localOf(split.owner) != LocalId.at(0) or
            mir.tagOf(split.index) != .load or mir.localOf(split.index) != LocalId.at(1) or mir.typeOf(split.index) != .u64) return false;
        const owner = mir.storageOf(split.owner);
        const collection = types.collectionOf(owner.ty) orelse return false;
        if (types.raw_accesses.columnarSplitSource(origin.declaration) != owner.array or split.left == split.right) return false;
        switch (collection.kind) {
            .vec => if (types.columnarVectorHeader(owner) == null) return false,
            .view => if (owner.array != .columnar_range or types.columnarCollectionLength(owner) == null) return false,
            .slice => return false,
        }
        const signature = types.get(mir.signature).callable;
        if (types.callableParams(signature)[0].convention != .inout) return false;
        for ([_]InstId{ split.left, split.right }) |destination| {
            if (mir.tagOf(destination) != .addr_of or mir.localOf(destination).index() < mir.param_count) return false;
            const storage = mir.storageOf(destination);
            const view = types.collectionOf(storage.ty) orelse return false;
            if (storage.array != .columnar_range or view.kind != .view or view.row != collection.row) return false;
        }
        if (mir.localOf(split.left) == mir.localOf(split.right)) return false;
        const body_type = types.get(mir.locals[2]);
        if (body_type != .closure) return false;
        const closure = body_type.closure;
        var invoked = false;
        // This scoped formation can only hand each descriptor once to the
        // resolved callback. Neither half can escape or be lent twice here.
        for (mir.insts.items(.tag), 0..) |tag, at| {
            const operation: InstId = .at(@intCast(at));
            if (self.locations[at].block != block) {
                if (tag == .columnar_split) return false;
                continue;
            }
            switch (tag) {
                .load, .constant, .field_addr, .ret => {},
                .addr_of => if (operation != split.left and operation != split.right) return false,
                .columnar_split => if (operation != id) return false,
                .call => {
                    const call = mir.callOf(operation);
                    const argc: usize = if (closure.environment == .unit) 2 else 3;
                    if (invoked or !self.precedes(id, operation) or call.args.len != argc or
                        call.args[0] != split.left or call.args[1] != split.right or call.func.index() >= self.module.origins.len) return false;
                    const target = self.module.originOf(call.func).body;
                    if (target != .closure or target.closure != closure.closure) return false;
                    if (argc == 3) {
                        const context = call.args[2];
                        if (!self.instInRange(context) or mir.tagOf(context) != .field_addr or mir.typeOf(context) != closure.environment) return false;
                        const field = mir.fieldAddrOf(context);
                        if (!self.instInRange(field.base) or mir.tagOf(field.base) != .load or mir.localOf(field.base) != LocalId.at(2) or
                            !self.instInRange(field.offset) or mir.tagOf(field.offset) != .constant or mir.constantOf(field.offset) != 0) return false;
                    }
                    invoked = true;
                },
                else => return false,
            }
        }
        return invoked;
    }

    fn columnarSubspan(self: *const Function, id: InstId, part: mir_mod.Inst.Subspan) bool {
        const mir = self.mir;
        const types = &self.module.types;
        if (self.id.index() >= self.module.origins.len) return false;
        const origin = self.module.originOf(self.id).body;
        if (origin != .declaration or !types.raw_accesses.columnarSliceSubspan(origin.declaration) or
            mir.param_count != 3 or mir.typeOf(id) != .unit or
            mir.tagOf(part.destination) != .addr_of or mir.localOf(part.destination).index() < mir.param_count or
            mir.resultRoleOf(part.destination) != .managed_address) return false;
        for ([_]InstId{ part.source, part.start, part.count }, 0..) |operand, parameter| {
            if (mir.tagOf(operand) != .load or mir.localOf(operand).index() != parameter) return false;
        }
        if (mir.resultRoleOf(part.source) != .managed_address or
            mir.typeOf(part.start) != .u64 or mir.typeOf(part.count) != .u64 or
            mir.resultRoleOf(part.start) != .value or mir.resultRoleOf(part.count) != .value) return false;
        const source = mir.storageOf(part.source);
        const output = mir.storageOf(part.destination);
        if (!output.compatible(.{ .ty = mir.return_type, .array = mir.return_array }) or
            output.array != .columnar_range or types.declOfType(output.ty) != types.sum_declarations.option) return false;
        const optional = types.columnarSumLayout(output) orelse return false;
        const collection = types.collectionOf(source.ty) orelse return false;
        return collection.kind == .slice and source.compatible(optional.payload);
    }

    fn columnarProjectionIsVerified(self: *const Function, id: InstId, column: mir_mod.Inst.ColumnProjection) bool {
        const mir = self.mir;
        const types = &self.module.types;
        const owner = mir.storageOf(column.owner);
        const destination = mir.storageOf(column.destination);
        const collection = types.collectionOf(owner.ty) orelse return false;
        const projected = types.collectionOf(destination.ty) orelse return false;
        const write = mir.tagOf(id) == .columnar_view;
        if (mir.typeOf(id) != .unit or
            mir.resultRoleOf(column.owner) != .managed_address or
            mir.resultRoleOf(column.destination) != .managed_address or
            mir.tagOf(column.destination) != .addr_of or mir.localOf(column.destination).index() < mir.param_count or
            destination.array != .ordinary or
            (if (write) projected.kind != .view or collection.kind == .slice else projected.kind != .slice) or
            types.columnarCollectionStorageLayout(owner) == null or
            (collection.kind == .vec and types.columnarVectorHeader(owner) == null) or
            column.ordinal >= types.fieldCount(collection.row)) return false;
        const member = types.fieldStorage(collection.row, column.ordinal);
        const fields = if (write) types.viewFields(destination.ty) else types.sliceFields(destination.ty);
        return member.array == .ordinary and member.ty == projected.row and fields != null;
    }

    fn columnarTransferIsVerified(self: *const Function, id: InstId, field: mir_mod.Inst.ColumnTransfer) bool {
        const mir = self.mir;
        const types = &self.module.types;
        const source = mir.storageOf(field.collection);
        const write = mir.tagOf(id) == .columnar_write;
        const address = mir.tagOf(id) == .columnar_field_addr;
        const collection = types.collectionOf(source.ty) orelse return false;
        const length = types.columnarCollectionLength(source) orelse return false;
        const represented = switch (collection.kind) {
            .vec => source.array == .columnar_vec and types.columnarVectorHeader(source) != null,
            .slice => !write and source.array == .columnar_range,
            .view => source.array == .columnar_range,
        };
        if (!represented or mir.resultRoleOf(field.collection) != .managed_address or
            mir.typeOf(field.row) != .u64 or mir.resultRoleOf(field.row) != .value) return false;
        if (address) {
            if (field.value != .none or field.ordinal == null) return false;
        } else {
            if (mir.typeOf(id) != .unit or mir.resultRoleOf(field.value) != .managed_address) return false;
            if (!write and (mir.tagOf(field.value) != .addr_of or mir.localOf(field.value).index() < mir.param_count)) return false;
        }
        const destination = if (field.ordinal) |ordinal| destination: {
            if (ordinal >= types.fieldCount(collection.row)) return false;
            break :destination types.fieldStorage(collection.row, ordinal);
        } else types_mod.StorageType{ .ty = collection.row, .array = .ordinary };
        if (!mir.storageOf(if (address) id else field.value).compatible(destination)) return false;
        if (!self.precedes(field.bounds, id) or mir.tagOf(field.bounds) != .check or mir.typeOf(field.bounds) != .bool_) return false;
        const bounds = mir.checkOf(field.bounds);
        if (bounds.kind != .index_out_of_bounds or !self.precedes(bounds.value, field.bounds) or mir.tagOf(bounds.value) != .cmp_lt) return false;
        const compare = mir.binaryOf(bounds.value);
        if (compare.lhs != field.row or !self.precedes(compare.rhs, bounds.value) or
            mir.tagOf(compare.rhs) != .load_indirect or mir.typeOf(compare.rhs) != .u64) return false;
        const count_at = mir.unaryOf(compare.rhs);
        if (!self.precedes(count_at, compare.rhs) or mir.tagOf(count_at) != .field_addr) return false;
        const count_field = mir.fieldAddrOf(count_at);
        return count_field.base == field.collection and @intFromEnum(count_field.part) == length.ordinal;
    }

    fn localInRange(self: *Function, id: InstId, local: LocalId) std.mem.Allocator.Error!bool {
        if (local.index() < self.mir.locals.len) return true;
        try self.reportInstruction(id, "%{d} names slot ${d}, and the function has {d}", .{
            id.index(), local.index(), self.mir.locals.len,
        });
        return false;
    }

    fn isValueFor(self: *const Function, id: InstId, ty: TypeId) bool {
        const got = self.module.resultRepresentationOf(self.mir, id);
        const want: mir_mod.ResultRepresentation = .{
            .computation = self.module.representationOf(ty).computation,
        };
        return std.meta.eql(got, want);
    }

    fn sameComputation(self: *Function, id: InstId, operand: InstId) std.mem.Allocator.Error!bool {
        if (sameResultType(
            self.module.resultRepresentationOf(self.mir, id),
            self.module.resultRepresentationOf(self.mir, operand),
        )) return true;
        try self.reportInstruction(id, "%{d} changes computation representation without a conversion", .{id.index()});
        return false;
    }

    fn indirectAddress(
        self: *Function,
        id: InstId,
        address: InstId,
        checked_raw: bool,
        how: []const u8,
    ) std.mem.Allocator.Error!bool {
        const mir = self.mir;
        const got = self.module.resultRepresentationOf(mir, address);
        if (checked_raw) {
            if (mir.resultRoleOf(address) == .value and mir.typeOf(address) == .u64) return true;
            try self.reportInstruction(id, "%{d} {s} through a raw address that is not UInt64", .{ id.index(), how });
            return false;
        }
        if (got == .managed_address) return true;
        if (mir.resultRoleOf(address) == .value and mir.typeOf(address) == .u64) {
            try self.reportInstruction(id, "%{d} {s} through an unchecked raw address", .{ id.index(), how });
        } else {
            try self.reportInstruction(id, "%{d} {s} through a non-address value", .{ id.index(), how });
        }
        return false;
    }

    fn precedes(self: *const Function, before: InstId, after: InstId) bool {
        if (!self.instInRange(before) or !self.instInRange(after)) return false;
        const a = self.locations[before.index()];
        const b = self.locations[after.index()];
        return a.block != null and a.block == b.block and a.order < b.order;
    }

    fn checkedRawAccess(self: *Function, id: InstId) std.mem.Allocator.Error!bool {
        const mir = self.mir;
        const raw = mir.rawAccessOf(id);
        const is_load = mir.tagOf(id) != .store_raw;
        const typed = mir.tagOf(id) == .storage_addr;
        const storage = mir.storageOf(id);
        if (storage.array.isGrowableColumnar() or (!typed and storage.array != .ordinary)) return self.badRawAccess(id);
        const layout = self.module.layoutOfStorage(storage);
        const width: i128 = if (typed) layout.size else switch (mir.typeOf(id)) {
            .u64 => 8,
            .u8 => 1,
            else => return self.badRawAccess(id),
        };
        const alignment_bytes: i128 = if (typed) layout.alignment else width;
        if ((is_load and raw.value != .none) or
            (!is_load and !self.precedes(raw.value, id)) or
            !self.precedes(raw.address, id) or
            !self.precedes(raw.overflow_check, raw.bounds_check) or
            !self.precedes(raw.bounds_check, id) or
            (alignment_bytes > 1 and (!self.precedes(raw.bounds_check, raw.alignment_check) or
                !self.precedes(raw.alignment_check, id))) or
            (alignment_bytes == 1 and raw.alignment_check != .none))
        {
            return self.badRawAccess(id);
        }

        const address = mir.rawAddressOf(raw) orelse return self.badRawAccess(id);
        if (!self.precedes(address.base, raw.address) or !self.precedes(address.byte_offset, raw.address)) return self.badRawAccess(id);

        if (mir.tagOf(raw.overflow_check) != .check or mir.typeOf(raw.overflow_check) != .u64) return self.badRawAccess(id);
        const overflow = mir.checkOf(raw.overflow_check);
        if (overflow.kind != .overflow or mir.tagOf(overflow.value) != .add or
            !self.precedes(overflow.value, raw.overflow_check)) return self.badRawAccess(id);
        const end = mir.binaryOf(overflow.value);
        if (end.lhs != address.byte_offset or mir.tagOf(end.rhs) != .constant or
            mir.typeOf(end.rhs) != .u64 or mir.constantOf(end.rhs) != width or
            !self.precedes(end.lhs, overflow.value) or !self.precedes(end.rhs, overflow.value))
        {
            return self.badRawAccess(id);
        }

        if (mir.tagOf(raw.bounds_check) != .check or mir.typeOf(raw.bounds_check) != .bool_) return self.badRawAccess(id);
        const bounds = mir.checkOf(raw.bounds_check);
        if (bounds.kind != .index_out_of_bounds or mir.tagOf(bounds.value) != .cmp_le or
            !self.precedes(bounds.value, raw.bounds_check)) return self.badRawAccess(id);
        const fits = mir.binaryOf(bounds.value);
        if (fits.lhs != overflow.value or fits.rhs != address.byte_extent or
            !self.precedes(fits.lhs, bounds.value) or !self.precedes(fits.rhs, bounds.value)) return self.badRawAccess(id);

        if (alignment_bytes > 1) {
            if (mir.tagOf(raw.alignment_check) != .check or mir.typeOf(raw.alignment_check) != .bool_) return self.badRawAccess(id);
            const alignment = mir.checkOf(raw.alignment_check);
            if (alignment.kind != .misaligned_access or mir.tagOf(alignment.value) != .cmp_eq or
                !self.precedes(alignment.value, raw.alignment_check)) return self.badRawAccess(id);
            const aligned = mir.binaryOf(alignment.value);
            if (mir.tagOf(aligned.lhs) != .rem or mir.tagOf(aligned.rhs) != .constant or
                mir.typeOf(aligned.rhs) != .u64 or mir.constantOf(aligned.rhs) != 0 or
                !self.precedes(aligned.lhs, alignment.value) or !self.precedes(aligned.rhs, alignment.value))
            {
                return self.badRawAccess(id);
            }
            const remainder = mir.binaryOf(aligned.lhs);
            if (remainder.lhs != address.byte_offset or mir.tagOf(remainder.rhs) != .constant or
                mir.typeOf(remainder.rhs) != .u64 or mir.constantOf(remainder.rhs) != alignment_bytes or
                !self.precedes(remainder.lhs, aligned.lhs) or !self.precedes(remainder.rhs, aligned.lhs)) return self.badRawAccess(id);
        }

        if (!try self.indirectAddress(id, raw.address, true, if (mir.tagOf(id) == .load_raw) "reads" else "writes")) return false;
        return true;
    }

    fn badRawAccess(self: *Function, id: InstId) std.mem.Allocator.Error!bool {
        try self.reportInstruction(id, "%{d} raw access does not carry its checks", .{id.index()});
        return false;
    }

    fn sameResultType(lhs: mir_mod.ResultRepresentation, rhs: mir_mod.ResultRepresentation) bool {
        return std.meta.eql(lhs, rhs);
    }

    fn isInteger(representation: mir_mod.ResultRepresentation) bool {
        return switch (representation) {
            .computation => |computation| switch (computation) {
                .integer => true,
                else => false,
            },
            else => false,
        };
    }

    fn isBoolean(representation: mir_mod.ResultRepresentation) bool {
        return switch (representation) {
            .computation => |computation| computation == .boolean,
            else => false,
        };
    }

    fn isFloat(representation: mir_mod.ResultRepresentation) bool {
        return floatBits(representation) != null;
    }

    fn unsignedBits(module: *const mir_mod.Module, ty: TypeId) ?u8 {
        return switch (module.representationOf(ty).storage) {
            .integer => |integer| if (integer.signedness == .unsigned) integer.bits else null,
            else => null,
        };
    }

    fn floatBits(representation: mir_mod.ResultRepresentation) ?u8 {
        return switch (representation) {
            .computation => |computation| switch (computation) {
                .float => |bits| bits,
                else => null,
            },
            else => null,
        };
    }

    /// A blob index the module does not hold would emit a reference to a
    /// symbol nothing defines, which the linker refuses -- but only after the
    /// backend has already written a module it had said was well formed.
    fn bytesInRange(self: *Function, id: InstId, at: u32) std.mem.Allocator.Error!bool {
        if (at < self.module.bytes.len) return true;
        try self.reportInstruction(id, "%{d} names blob {d}, and the module has {d}", .{
            id.index(), at, self.module.bytes.len,
        });
        return false;
    }

    /// A static the module does not hold would emit a reference to a symbol
    /// nothing defines. One of another type would let a load or a borrow read
    /// its bytes as a type they were not laid out for.
    fn staticNamed(self: *Function, id: InstId, at: u32) std.mem.Allocator.Error!bool {
        if (at >= self.module.statics.len) {
            try self.reportInstruction(id, "%{d} names static {d}, and the module has {d}", .{
                id.index(), at, self.module.statics.len,
            });
            return false;
        }
        if (self.module.statics[at].ty != self.mir.typeOf(id)) {
            try self.reportInstruction(id, "%{d} addresses static {d} as `{s}`, and it holds `{s}`", .{
                id.index(), at, self.module.types.nameOf(self.mir.typeOf(id)), self.module.types.nameOf(self.module.statics[at].ty),
            });
            return false;
        }
        return true;
    }

    fn blockInRange(self: *Function, id: InstId, b: BlockId) std.mem.Allocator.Error!bool {
        if (b.index() < self.mir.blocks.len) return true;
        try self.reportInstruction(id, "%{d} jumps to block {d}, and the function has {d}", .{
            id.index(), b.index(), self.mir.blocks.len,
        });
        return false;
    }

    // -- Phase two: the module describes every type its code reaches. --

    /// Checks that every handle reaching the backend names a type the module
    /// describes, in both tables that describe one.
    ///
    /// Complete today by ordering rather than by construction -- lowering
    /// allocates the layout table once the last instantiation has been interned
    /// -- and the ordering is a property of one loop in one file that no reader
    /// of a module can see. A pass interning a type after that line is the
    /// natural next change, and it would leave a handle past the end that
    /// nothing about the types involved would say anything about.
    fn cover(self: *Function) std.mem.Allocator.Error!bool {
        // The same enumeration the emitter marks from, so a position one of
        // them reaches is a position the other reaches. What differs is the
        // message, which is what the position is carried for.
        var named = self.mir.namedTypes();
        while (named.next()) |n| {
            const ok = switch (n.at) {
                .returned => try self.described(n.ty, "what it returns"),
                .slot => |k| try self.describedSlot(n.ty, k),
                .inst => |i| try self.describedInst(n.ty, i),
            };
            if (!ok) return false;
        }
        return true;
    }

    fn covers(self: *const Function, t: TypeId) bool {
        return coversType(self.module, t);
    }

    fn members(self: *const Function) Members {
        return .{ .module = self.module, .enums = self.enum_parts };
    }

    fn described(self: *Function, t: TypeId, what: []const u8) std.mem.Allocator.Error!bool {
        if (self.covers(t)) return true;
        try self.reportFunction(
            "{s} is type {d}, and the module describes {d}",
            .{ what, @intFromEnum(t), self.module.layouts.len },
        );
        return false;
    }

    fn describedSlot(self: *Function, t: TypeId, i: u32) std.mem.Allocator.Error!bool {
        if (!self.covers(t)) {
            try self.reportFunction(
                "slot ${d} holds type {d}, and the module describes {d}",
                .{ i, @intFromEnum(t), self.module.layouts.len },
            );
            return false;
        }
        if (self.module.representationOf(t).storage != .invalid) return true;
        try self.reportFunction("slot ${d} has an invalid storage representation", .{i});
        return false;
    }

    fn describedInst(self: *Function, t: TypeId, id: InstId) std.mem.Allocator.Error!bool {
        if (self.covers(t)) return true;
        try self.reportInstruction(
            id,
            "%{d} produces type {d}, and the module describes {d}",
            .{ id.index(), @intFromEnum(t), self.module.layouts.len },
        );
        return false;
    }

    fn hasExternalAbi(self: *const Function) bool {
        return self.id == self.module.entry or self.module.isExternal(self.id) or
            self.module.exportedNameOf(self.id) != null;
    }

    fn verifySignature(self: *Function) std.mem.Allocator.Error!bool {
        const signature_type = self.mir.signature;
        if (!self.covers(signature_type)) {
            try self.reportFunction("signature names type {d}, and the module describes {d}", .{
                signature_type.index(), self.module.types.pool.len,
            });
            return false;
        }
        const signature = switch (self.module.types.get(signature_type)) {
            .callable => |signature| signature,
            else => {
                try self.reportFunction("signature type {d} is not callable", .{signature_type.index()});
                return false;
            },
        };
        const first = signature.first_param;
        const count = signature.param_count;
        if (first > self.module.types.callable_params.len or count > self.module.types.callable_params.len - first) {
            try self.reportFunction("signature parameter run {d}..{d} exceeds {d}", .{
                first, first +| count, self.module.types.callable_params.len,
            });
            return false;
        }
        if (count != self.mir.param_count) {
            try self.reportFunction("signature declares {d} parameter(s), but its body has {d}", .{
                count, self.mir.param_count,
            });
            return false;
        }
        if (!self.covers(signature.result)) {
            try self.reportFunction("signature result type {d} is not described", .{signature.result.index()});
            return false;
        }
        if (!self.module.isExternal(self.id) and self.id != self.module.entry and
            self.module.types.erased(signature.result) != self.mir.return_type)
        {
            try self.reportFunction("signature result type differs from its body", .{});
            return false;
        }
        if (self.mir.returnStorage().array.isGrowableColumnar() and self.hasExternalAbi()) {
            try self.reportFunction("signature result exposes a growable columnar layout at an external boundary", .{});
            return false;
        }
        const params = self.module.types.callable_params[first..][0..count];
        for (params, 0..) |param, i| {
            if (!self.covers(param.ty)) {
                try self.reportFunction("signature parameter {d} type {d} is not described", .{ i, param.ty.index() });
                return false;
            }
            const local = LocalId.at(@intCast(i));
            if (self.mir.slotStorageOf(local).array.isGrowableColumnar() and self.hasExternalAbi()) {
                try self.reportFunction("signature parameter {d} exposes a growable columnar layout at an external boundary", .{i});
                return false;
            }
            const slot_ty = mir_mod.parameterSlotType(self.module.types.erased(param.ty));
            if (slot_ty != self.mir.locals[i]) {
                try self.reportFunction("signature parameter {d} type differs from its slot", .{i});
                return false;
            }
            const role = self.module.parameterSlotRoleOf(param, self.mir.slotStorageOf(local)) orelse {
                try self.reportFunction("signature parameter {d} has no physical storage layout", .{i});
                return false;
            };
            const wants_address = role == .managed_address;
            if ((self.mir.slotRoleOf(local) == .managed_address) != wants_address) {
                try self.reportFunction("signature parameter {d} convention differs from its slot", .{i});
                return false;
            }
            if (!wants_address and !std.meta.eql(
                self.module.representationOf(slot_ty).computation,
                self.module.representationOf(self.mir.locals[i]).computation,
            )) {
                try self.reportFunction("signature parameter {d} representation differs from its slot", .{i});
                return false;
            }
        }
        return true;
    }

    /// An enclosing field is a storage boundary. Compare the field's logical
    /// identity, physical layout and exact displacement independently of
    /// whether the function carries any other columnar places.
    fn qualifiedFieldProjection(self: *Function, id: InstId) !bool {
        const mir = self.mir;
        const types = &self.module.types;
        const field = mir.fieldAddrOf(id);
        const base_storage = mir.storageOf(field.base).array;
        // Column projections have their own offset and element-stride proof.
        if (base_storage == .columnar) return true;
        if (base_storage.isGrowableColumnar()) {
            // Named payloads have already been checked against the sum's layout.
            if (field.variant != .none) return true;
            const base = mir.storageOf(field.base);
            if (types.columnarCollectionLength(base)) |length| {
                if (@intFromEnum(field.part) == length.ordinal and mir.typeOf(id) == .u64 and
                    mir.storageOf(id).array == .ordinary and mir.tagOf(field.offset) == .constant and
                    mir.typeOf(field.offset) == .u64 and mir.constantOf(field.offset) == length.offset) return true;
            }
            if (self.columnarBackingRoutine() != null or self.consumesColumnarBacking(field.base)) {
                if (types.columnarVectorSlots(base)) |member| {
                    if (@intFromEnum(field.part) == member.ordinal and mir.typeOf(id) == member.ty and
                        mir.storageOf(id).array == .ordinary and mir.tagOf(field.offset) == .constant and
                        mir.typeOf(field.offset) == .u64 and mir.constantOf(field.offset) == member.offset) return true;
                }
            }
            try self.reportInstruction(id, "%{d} requires a verified growable columnar projection", .{id.index()});
            return false;
        }
        const base = mir.typeOf(field.base);
        const result = mir.storageOf(id);
        const ordinal = @intFromEnum(field.part);
        const qualified = base.index() < self.qualified_records.capacity() and self.qualified_records.isSet(base.index());
        if (qualified and field.variant == .none and ordinal < types.fieldCount(base)) {
            const wanted = types.fieldStorage(base, ordinal);
            if (result.compatible(wanted) and
                mir.tagOf(field.offset) == .constant and mir.typeOf(field.offset) == .u64 and
                mir.constantOf(field.offset) == types.fieldOffset(base, ordinal)) return true;
        } else if (!qualified and result.array == .ordinary) return true;

        try self.reportInstruction(id, "%{d} projection does not match its qualified record field", .{id.index()});
        return false;
    }

    // -- Phase three: every instruction records the physical role it produces. --

    fn roles(self: *Function) std.mem.Allocator.Error!bool {
        const mir = self.mir;
        for (mir.slot_roles[mir.param_count..], mir.param_count..) |role, i| {
            if (role != .managed_address) continue;
            try self.reportFunction("managed address slot ${d} is not a parameter", .{i});
            return false;
        }
        for (0..mir.insts.len) |i| {
            const id = InstId.at(@intCast(i));
            const tag = mir.tagOf(id);
            if (tag == .call) {
                const transfer = mir.callOf(id).initializes;
                if (transfer != .none) {
                    const from = self.locations[i];
                    if (mir.callInitializationSlot(id) == null or from.block == null or
                        self.locations[transfer.index()].block != from.block or
                        self.locations[transfer.index()].order != from.order + 1)
                    {
                        try self.reportInstruction(id, "%{d} names a call initializer without its immediate transfer", .{i});
                        return false;
                    }
                }
            }
            const want: mir_mod.ResultRole = switch (tag) {
                .addr_of, .field_addr, .storage_addr, .observe, .static_addr, .columnar_field_addr => .managed_address,
                .load => if (mir.slotRoleOf(mir.localOf(id)) == .managed_address) .managed_address else .value,
                .load_indirect => if (self.module.representationOf(mir.typeOf(id)).computation == .indirect)
                    .managed_address
                else
                    .value,
                .load_raw => .value,
                .call => if (self.module.returnsIndirectly(mir.callOf(id).func)) .managed_address else .value,
                .call_indirect => if (self.module.indirectReturnsByAddress(self.mir, id)) .managed_address else .value,
                .store,
                .store_indirect,
                .store_raw,
                .copy_value,
                .move_value,
                .columnar_vec_range,
                .columnar_subspan,
                .columnar_split,
                .columnar_slice,
                .columnar_view,
                .columnar_read,
                .columnar_write,
                .benchmark_barrier,
                .call_noreturn,
                .call_indirect_noreturn,
                .ret,
                .jump,
                .branch,
                .trap,
                => .none,
                .constant,
                .bytes_addr,
                .source_site,
                .address_bits,
                .borrow,
                .bit_and,
                .bit_xor,
                .bit_or,
                .shift_left,
                .shift_right,
                .add,
                .sub,
                .mul,
                .div,
                .rem,
                .neg,
                .cmp_eq,
                .cmp_ne,
                .cmp_lt,
                .cmp_le,
                .cmp_gt,
                .cmp_ge,
                .int_to_float,
                .float_to_int,
                .float_extend,
                .float_truncate,
                .bit_cast,
                .float_math,
                .check,
                .function_addr,
                .foreign_function_addr,
                => .value,
            };
            const got = mir.resultRoleOf(id);
            if (got == want) {
                if ((tag == .copy_value or tag == .move_value) and self.module.layoutOf(mir.typeOf(id)).isAggregate()) {
                    const pair = mir.binaryOf(id);
                    if (mir.resultRoleOf(pair.lhs) != .managed_address or mir.resultRoleOf(pair.rhs) != .managed_address) {
                        try self.reportInstruction(id, "%{d} copies an aggregate through a non-address value", .{id.index()});
                        return false;
                    }
                }
                if (tag == .trap and !try self.trapMessage(id)) return false;
                if (tag == .field_addr and !try self.qualifiedFieldProjection(id)) return false;
                if (tag == .columnar_split and !self.columnarSplit(id)) {
                    try self.reportInstruction(id, "%{d} does not form two disjoint scoped columnar views", .{id.index()});
                    return false;
                }
                if ((tag == .load_raw or tag == .store_raw or tag == .storage_addr) and !try self.checkedRawAccess(id)) return false;
                if (tag.payload() == .column_transfer and !self.columnarTransferIsVerified(id, mir.columnTransferOf(id))) {
                    try self.reportInstruction(id, "%{d} requires a matching column and a bounds check against its live row range", .{id.index()});
                    return false;
                }
                if (got != .none and self.module.representationOf(mir.typeOf(id)).computation == .no_value) {
                    try self.reportInstruction(id, "%{d} produces a value of type Never", .{id.index()});
                }
                if (got == .value and self.module.representationOf(mir.typeOf(id)).computation == .indirect) {
                    try self.reportInstruction(id, "%{d} has an indirect computation representation", .{id.index()});
                    return false;
                }
                continue;
            }

            if (tag == .call_noreturn or tag == .call_indirect_noreturn) {
                try self.reportInstruction(id, "%{d} noreturn call produces none but is marked as {s}", .{
                    id.index(), @tagName(got),
                });
            } else if (tag == .call or tag == .call_indirect) {
                if (tag == .call_indirect) {
                    try self.reportInstruction(id, "%{d} indirect call result does not follow its signature", .{id.index()});
                } else {
                    try self.reportInstruction(id, "%{d} call result does not follow its return convention", .{id.index()});
                }
            } else if (want == .managed_address) {
                try self.reportInstruction(id, "%{d} produces an address but is marked as a {s}", .{
                    id.index(), @tagName(got),
                });
            } else if (got == .managed_address) {
                try self.reportInstruction(id, "%{d} produces a value but is marked as an address", .{id.index()});
            } else {
                try self.reportInstruction(id, "%{d} produces {s} but is marked as {s}", .{
                    id.index(), @tagName(want), @tagName(got),
                });
            }
            return false;
        }
        return true;
    }

    fn trapMessage(self: *Function, id: InstId) std.mem.Allocator.Error!bool {
        const trap = self.mir.trapOf(id);
        if (trap.kind != .panic) {
            if (trap.message == .none and trap.location == .none) return true;
            try self.reportInstruction(id, "%{d} non-panic trap carries a message or a location", .{id.index()});
            return false;
        }
        if (trap.message == .none) {
            try self.reportInstruction(id, "%{d} panic trap carries no message", .{id.index()});
            return false;
        }
        if (!self.precedes(trap.message, id)) {
            try self.reportInstruction(id, "%{d} panic message does not dominate its trap", .{id.index()});
            return false;
        }
        if (self.mir.typeOf(trap.message) != self.module.panic_message_type or
            self.mir.resultRoleOf(trap.message) == .none)
        {
            try self.reportInstruction(id, "%{d} panic message is not the module's canonical Str value", .{id.index()});
            return false;
        }
        if (trap.location == .none) return true;
        if (!self.precedes(trap.location, id)) {
            try self.reportInstruction(id, "%{d} panic location does not dominate its trap", .{id.index()});
            return false;
        }
        if (self.mir.typeOf(trap.location) != self.module.panic_location_type or
            self.mir.resultRoleOf(trap.location) != .managed_address)
        {
            try self.reportInstruction(id, "%{d} panic location is not the module's canonical Location value", .{id.index()});
            return false;
        }
        return true;
    }

    // -- Phase four: where every address came from. --

    fn layoutOf(self: *const Function, t: TypeId) Layout {
        return self.module.layoutOf(t);
    }

    /// The exact place of every value, from the one attribution walk, and the
    /// report for a constant step that fits no offset.
    fn provenance(self: *Function, addresses: []Address, places: []Place) std.mem.Allocator.Error!void {
        attribute(self.module, self.mir, addresses);
        for (addresses, places, 0..) |a, *place, i| {
            place.* = a.place();
            if (a.malformed) {
                const id = InstId.at(@intCast(i));
                try self.reportInstruction(id, "%{d} reaches a part at offset {d}", .{
                    id.index(), self.mir.constantOf(self.mir.binaryOf(id).rhs),
                });
            }
        }
    }

    /// The type of the object a place points into, and how many bytes it has.
    ///
    /// A slot's extent is the slot rule's own answer, asked of `mir` rather
    /// than restated here: the bound an access is checked against and the width
    /// a slot is allocated with are one sentence, and two statements of it are
    /// two numbers someone has to keep equal.
    const Object = struct { storage: types_mod.StorageType, extent: u32 };

    fn objectOf(self: *const Function, place: Place) ?Object {
        return switch (place) {
            .none => null,
            .slot => |p| blk: {
                break :blk Object{
                    .storage = self.mir.slotStorageOf(p.local),
                    .extent = self.module.slotExtentOf(self.mir, p.local),
                };
            },
            // What the address points at, not the slot holding the address:
            // the callee's own type for the parameter says what is there.
            .lent => |p| blk: {
                const storage = self.mir.slotStorageOf(p.local);
                break :blk Object{ .storage = storage, .extent = self.module.layoutOfStorage(storage).size };
            },
            .returned, .heap, .static => |p| blk: {
                const t = p.ty;
                if (!self.covers(t)) break :blk null;
                const storage: types_mod.StorageType = .{ .ty = t, .array = p.array };
                break :blk Object{ .storage = storage, .extent = self.module.layoutOfStorage(storage).size };
            },
        };
    }

    // -- Phase four: every access lands inside the object it names. --

    fn accesses(self: *Function, places: []const Place) std.mem.Allocator.Error!void {
        const mir = self.mir;

        for (0..mir.insts.len) |i| {
            const id = InstId.at(@intCast(i));

            switch (mir.tagOf(id)) {
                // Scalar and address slots are accessed through their recorded
                // storage representation. Aggregate bytes have no scalar named
                // access; lowering reaches them through managed addresses.
                .load => {
                    try self.namedSlot(id, mir.localOf(id), "read");
                },
                .store => {
                    try self.namedSlot(id, mir.storeOf(id).local, "written");
                },

                .borrow, .address_bits, .benchmark_barrier => {
                    const address = mir.unaryOf(id);
                    try self.through(id, places[address.index()], self.module.layoutOfStorage(mir.storageOf(address)).size, "observes");
                },
                .load_indirect => {
                    try self.moves(id, mir.typeOf(id), "reads");
                    const address = mir.unaryOf(id);
                    try self.through(id, places[address.index()], self.layoutOf(mir.typeOf(id)).size, "reads");
                },
                .store_indirect => {
                    const p = mir.binaryOf(id);
                    try self.moves(id, mir.typeOf(id), "writes");
                    try self.writable(id, places[p.lhs.index()], "writes");
                    try self.through(id, places[p.lhs.index()], self.layoutOf(mir.typeOf(id)).size, "writes");
                },
                .load_raw => try self.moves(id, mir.typeOf(id), "reads"),
                .store_raw => try self.moves(id, mir.typeOf(id), "writes"),
                .columnar_vec_range => {
                    const p = mir.binaryOf(id);
                    const output = places[p.lhs.index()];
                    try self.writable(id, output, "initializes");
                    try self.through(id, output, self.module.layoutOfStorage(mir.storageOf(p.lhs)).size, "initializes");
                    try self.through(id, places[p.rhs.index()], self.module.layoutOfStorage(mir.storageOf(p.rhs)).size, "borrows from");
                },
                .columnar_subspan => {
                    const part = mir.subspanOf(id);
                    const output = places[part.destination.index()];
                    try self.writable(id, output, "initializes");
                    try self.through(id, output, self.module.layoutOfStorage(mir.storageOf(part.destination)).size, "initializes");
                    try self.through(id, places[part.source.index()], self.module.layoutOfStorage(mir.storageOf(part.source)).size, "narrows");
                },
                .columnar_split => {
                    const split = mir.columnarSplitOf(id);
                    const owner = places[split.owner.index()];
                    try self.through(id, owner, self.module.layoutOfStorage(mir.storageOf(split.owner)).size, "borrows from");
                    for ([_]InstId{ split.left, split.right }) |half| {
                        const output = places[half.index()];
                        try self.writable(id, output, "initializes");
                        try self.through(id, output, self.module.layoutOfStorage(mir.storageOf(half)).size, "initializes");
                    }
                },
                .columnar_slice, .columnar_view => {
                    const column = mir.columnProjectionOf(id);
                    const output = places[column.destination.index()];
                    if (mir.tagOf(id) == .columnar_view and !writableColumnarOwner(self.module, mir, column.owner, places[column.owner.index()]))
                        try self.reportInstruction(id, "%{d} lends a column without writable row storage", .{id.index()});
                    try self.writable(id, output, "initializes");
                    try self.through(id, output, self.module.layoutOfStorage(mir.storageOf(column.destination)).size, "initializes");
                    try self.through(id, places[column.owner.index()], self.module.layoutOfStorage(mir.storageOf(column.owner)).size, "borrows from");
                },
                .columnar_read, .columnar_write => {
                    const field = mir.columnTransferOf(id);
                    const value = places[field.value.index()];
                    const collection = places[field.collection.index()];
                    const write = mir.tagOf(id) == .columnar_write;
                    if (write) {
                        if (!writableColumnarOwner(self.module, mir, field.collection, collection))
                            try self.reportInstruction(id, "%{d} writes through a columnar collection without exclusive access", .{id.index()});
                    } else try self.writable(id, value, "initializes");
                    try self.through(id, value, self.module.layoutOfStorage(mir.storageOf(field.value)).size, if (write) "reads from" else "initializes");
                    try self.through(id, collection, self.module.layoutOfStorage(mir.storageOf(field.collection)).size, if (write) "writes to" else "reads from");
                },
                .columnar_field_addr => {
                    const source = mir.columnTransferOf(id).collection;
                    try self.through(id, places[source.index()], self.module.layoutOfStorage(mir.storageOf(source)).size, "borrows from");
                },
                .copy_value, .move_value => {
                    const p = mir.binaryOf(id);
                    const destination = mir.storageOf(p.lhs);
                    const source = mir.storageOf(p.rhs);
                    const ty = mir.typeOf(id);
                    if (destination.array != source.array or
                        (destination.array != .ordinary and (destination.ty != ty or source.ty != ty)))
                    {
                        try self.reportInstruction(id, "%{d} copies between incompatible physical layouts", .{id.index()});
                        continue;
                    }
                    const width = self.module.layoutOfStorage(mir.transferStorageOf(id)).size;
                    try self.writable(id, places[p.lhs.index()], "copies into");
                    try self.through(id, places[p.lhs.index()], width, "copies into");
                    try self.through(id, places[p.rhs.index()], width, "copies from");
                },

                // Every argument reaching an indirect parameter must name at
                // least as many bytes as the callee will reach through it.
                // Decidable because the module carries every callee.
                .call => try self.arguments(id, places),
                .call_indirect => try self.indirectArguments(id, places),
                .call_noreturn => try self.arguments(id, places),
                .call_indirect_noreturn => try self.indirectArguments(id, places),

                else => {},
            }

            // A slot aligned past every ceiling the pipeline states is refused: the
            // packing rules produce nothing above 16, the runtime allocator hands out
            // 8, and a demand exceeding what anything grants is caught here, where
            // the demand is, rather than quietly under-aligned downstream. Allocated at the greatest
            // alignment it does have, which puts every part of the value at an
            // address the layout table never named.
            if (mir.tagOf(id) == .addr_of) {
                const t = mir.locals[mir.localOf(id).index()];
                const l = self.layoutOf(t);
                if (l.isAggregate() and l.alignment > 16) {
                    try self.reportInstruction(id, "%{d} names a slot wanting {d}-byte alignment", .{
                        id.index(), l.alignment,
                    });
                }
            }
        }
    }

    fn namedSlot(
        self: *Function,
        id: InstId,
        local: LocalId,
        how: []const u8,
    ) std.mem.Allocator.Error!void {
        switch (self.module.slotRepresentationOf(self.mir, local)) {
            .managed_address => return,
            .storage => |storage| switch (storage) {
                .integer, .boolean, .float, .enum_tag, .unit, .code_pointer, .data_pointer => return,
                .bytes => try self.reportInstruction(id, "%{d} has aggregate slot ${d} {s} through a named access, and it holds {d} byte(s)", .{
                    id.index(), local.index(), how, self.module.slotExtentOf(self.mir, local),
                }),
                .no_value => try self.reportInstruction(id, "%{d} has Never slot ${d} {s} through a named access", .{
                    id.index(), local.index(), how,
                }),
                // `slotExtentOf` reports this compiler defect before this
                // representation can reach the verifier's access rules.
                .invalid => unreachable,
            },
        }
    }

    fn loadedValue(self: *Function, id: InstId) std.mem.Allocator.Error!void {
        const local = self.mir.localOf(id);
        const result = self.mir.storageOf(id);
        const slot = self.mir.slotStorageOf(local);
        if (result.ty != slot.ty) {
            try self.reportInstruction(id, "%{d} loads a value of a different type from slot ${d}", .{ id.index(), local.index() });
        } else if (!result.compatible(slot)) {
            try self.reportInstruction(id, "%{d} loads a slot with a different physical layout", .{id.index()});
        }
    }

    /// Checks that an instruction whose whole content is moving bytes moves
    /// some.
    ///
    /// The machine has no zero-width load and no zero-width store, so a part
    /// occupying no storage is reached by no instruction at all -- which is
    /// lowering's rule, and the one place a width of nothing can appear. An
    /// instruction that asks for one is answered by whatever the backend does
    /// with a size it has no instruction for, and for a part at the end of its
    /// container that lands past the end of it.
    ///
    /// A blit is not this: copying no bytes is a copy of no bytes, which the
    /// machine does by doing nothing, and an aggregate with no parts is a value
    /// the language has.
    fn moves(
        self: *Function,
        id: InstId,
        ty: TypeId,
        how: []const u8,
    ) std.mem.Allocator.Error!void {
        if (self.layoutOf(ty).size != 0) return;
        try self.reportInstruction(id, "%{d} {s} a value of `{s}`, which occupies no storage", .{
            id.index(), how, self.module.types.nameOf(ty),
        });
    }

    /// Refuses a write into read-only data. The backend emits a static as a
    /// constant global, so a write there faults at run time rather than
    /// changing a value no rule lets a program change.
    fn writable(self: *Function, id: InstId, place: Place, how: []const u8) std.mem.Allocator.Error!void {
        if (!place.isStatic() and (place != .heap or !place.heap.readonly)) return;
        try self.reportInstruction(id, "%{d} {s} {s}", .{ id.index(), how, place.describe() });
    }

    fn through(
        self: *Function,
        id: InstId,
        place: Place,
        width: u32,
        how: []const u8,
    ) std.mem.Allocator.Error!void {
        // An address this pass cannot attribute is not checked and not
        // reported: what is unknown is where it came from, not that it is
        // wrong. Lowering produces three such shapes -- an index computed at
        // run time, the checked heap access, and rendering's writes through an
        // address a value carries -- and each carries its own guard, dynamic
        // or by construction. They are indistinguishable here, so holding them
        // to their guards means either marking the access in MIR or following
        // an address through memory; that is the widening this exemption
        // trades away, and it should be paid deliberately, not guessed at.
        const object = self.objectOf(place) orelse return;
        const off = place.offset();

        if (@as(u64, off) + width > object.extent) {
            try self.reportInstruction(id, "%{d} {s} {d} byte(s) at offset {d} of {s}, which has {d}", .{
                id.index(), how, width, off, place.describe(), object.extent,
            });
            return;
        }

        // An offset within an object is a part's offset or the whole of it.
        // Which part is what MIR discards and should keep discarding: a field
        // index would let this recompute the same number from the same table
        // with the same function and compare it to itself.
        //
        // This is also the whole of what alignment needs here. A part's offset
        // is where the layout table placed it, and the table places every part
        // at its own alignment -- so an offset that is a member offset is an
        // aligned one, and a second test of it would be this pass asking the
        // table a question it just answered.
        if (!try self.members().isStorageMember(object.storage, off, width)) {
            try self.reportInstruction(id, "%{d} {s} {d} byte(s) at offset {d}, which is no part of `{s}`", .{
                id.index(), how, width, off, self.module.types.nameOf(object.storage.ty),
            });
        }
    }

    /// Whether a computed offset selects a whole element of an array whose
    /// element holds a code pointer of the wanted type at its start. The
    /// offset must be an index scaled by the element's stride, which is the
    /// only computed offset lowering produces; the index itself was checked
    /// against the array's length before the address was formed.
    fn indexesElementOfType(self: *const Function, mir: *const Mir, declared: TypeId, offset: InstId, want: TypeId) bool {
        const types = &self.module.types;
        const container = types.erased(declared);
        const array = switch (types.get(container)) {
            .array => |array| array,
            else => return false,
        };
        if (mir.tagOf(offset) != .mul) return false;
        const scale = mir.binaryOf(offset).rhs;
        if (mir.tagOf(scale) != .constant or mir.constantOf(scale) != types.strideOf(array.element)) return false;
        return self.members().hasMemberOfType(array.element, 0, want);
    }

    fn arguments(
        self: *Function,
        id: InstId,
        places: []const Place,
    ) std.mem.Allocator.Error!void {
        const c = self.mir.callOf(id);
        const callee = self.module.functionOf(c.func);

        if (c.args.len != callee.param_count) {
            try self.reportInstruction(id, "%{d} passes {d} argument(s) to a function taking {d}", .{
                id.index(), c.args.len, callee.param_count,
            });
            return;
        }

        const signature: ?types_mod.CallableSignature = switch (self.module.types.get(callee.signature)) {
            .callable => |signature| signature,
            else => null,
        };
        for (c.args, 0..) |a, i| {
            if (signature) |known| {
                const params = self.module.types.callableParams(known);
                if (i < params.len and params[i].convention == .inout) try self.writable(id, places[a.index()], "lends for writing");
            }
            if (!self.module.arrivesByAddress(callee, i)) continue;

            const wants = callee.locals[i];
            if (!self.covers(wants)) continue;
            const needed = self.module.layoutOfStorage(callee.slotStorageOf(.at(@intCast(i)))).size;

            const place = places[a.index()];
            const object = self.objectOf(place) orelse continue;
            const off = place.offset();
            if (@as(u64, off) + needed <= object.extent) continue;

            try self.reportInstruction(id, "%{d} lends {d} byte(s) at offset {d} of {s}, which has {d}", .{
                id.index(), needed, off, place.describe(), object.extent,
            });
        }
    }

    fn indirectArguments(
        self: *Function,
        id: InstId,
        places: []const Place,
    ) std.mem.Allocator.Error!void {
        const call = self.mir.indirectCallOf(id);
        const params = self.module.types.callableParams(self.module.indirectSignatureOf(self.mir, id));
        if (call.args.len != params.len) return;
        for (call.args, params) |arg, param| {
            if (param.convention == .inout) try self.writable(id, places[arg.index()], "lends for writing");
            const arrives_by_address = self.module.parameterByAddress(param);
            if (!arrives_by_address) continue;
            const needed = self.module.layoutOfStorage(param.physicalStorage(&self.module.types)).size;
            const place = places[arg.index()];
            const object = self.objectOf(place) orelse continue;
            const off = place.offset();
            if (@as(u64, off) + needed <= object.extent) continue;
            try self.reportInstruction(id, "%{d} lends {d} byte(s) at offset {d} of {s}, which has {d}", .{
                id.index(), needed, off, place.describe(), object.extent,
            });
        }
    }

    /// A writable column descriptor is only materialized for an inout call.
    /// Check its uses once and compare columns of each known owner at that
    /// call, even though the ordinary View arguments occupy different slots.
    fn scopedColumnLoans(self: *Function, places: []const Place) std.mem.Allocator.Error!bool {
        const mir = self.mir;
        const Loan = struct { formed: InstId, column: mir_mod.Inst.ColumnProjection, used: bool = false };
        var loans: std.AutoHashMapUnmanaged(LocalId, Loan) = .empty;
        defer loans.deinit(self.gpa);
        for (mir.insts.items(.tag), 0..) |tag, index| {
            if (tag != .columnar_view) continue;
            const id = InstId.at(@intCast(index));
            const column = mir.columnProjectionOf(id);
            const entry = try loans.getOrPut(self.gpa, mir.localOf(column.destination));
            if (entry.found_existing) {
                try self.reportInstruction(id, "%{d} initializes a writable column slot twice", .{index});
                return false;
            }
            entry.value_ptr.* = .{ .formed = id, .column = column };
        }
        if (loans.count() == 0) return true;

        const Owner = union(enum) { local: Place.At, lent: Place.At, value: InstId };
        const Column = struct { owner: Owner, ordinal: u32 };
        var lent: std.AutoHashMapUnmanaged(Column, void) = .empty;
        defer lent.deinit(self.gpa);
        for (mir.insts.items(.tag), 0..) |tag, index| {
            const id = InstId.at(@intCast(index));
            switch (tag) {
                .load, .store, .addr_of => {
                    const local = if (tag == .store) mir.storeOf(id).local else mir.localOf(id);
                    if (loans.get(local)) |loan| {
                        if (id != loan.column.destination) {
                            try self.reportInstruction(id, "%{d} accesses a writable column outside its scoped lend", .{index});
                            return false;
                        }
                    }
                },
                else => {},
            }
            var scratch: [6]InstId = undefined;
            const refs = mir.operandRefs(id, &scratch);
            for (refs.fixed) |operand| {
                if (operand == .none or mir.tagOf(operand) != .addr_of) continue;
                if (loans.get(mir.localOf(operand))) |loan| {
                    if (id != loan.formed) {
                        try self.reportInstruction(id, "%{d} uses a writable column outside an inout argument", .{index});
                        return false;
                    }
                }
            }
            if (refs.args.len == 0) continue;
            lent.clearRetainingCapacity();
            const signature = switch (tag) {
                .call, .call_noreturn => self.module.types.get(self.module.functions[mir.callOf(id).func.index()].signature).callable,
                .call_indirect, .call_indirect_noreturn => self.module.indirectSignatureOf(mir, id),
                else => unreachable,
            };
            const params = self.module.types.callableParams(signature);
            for (refs.args, params) |arg, param| {
                if (mir.tagOf(arg) != .addr_of) continue;
                const loan = loans.getPtr(mir.localOf(arg)) orelse continue;
                if (loan.used or param.convention != .inout) {
                    try self.reportInstruction(id, "%{d} can lend each writable column only once and only inout", .{index});
                    return false;
                }
                loan.used = true;
                const owner: Owner = switch (places[loan.column.owner.index()]) {
                    .slot => |place| .{ .local = place },
                    .lent => |place| .{ .lent = place },
                    else => .{ .value = loan.column.owner },
                };
                if ((try lent.getOrPut(self.gpa, .{ .owner = owner, .ordinal = loan.column.ordinal })).found_existing) {
                    try self.reportInstruction(id, "%{d} lends the same writable column twice", .{index});
                    return false;
                }
            }
        }
        return true;
    }

    // -- Phase five: no address of this frame outlives it. --

    /// Checks that a frame's own storage does not leave with a value.
    ///
    /// A function whose result is too wide for a register is handed the
    /// address of storage the *caller* owns and the backend copies the value out, so
    /// returning a slot's address is what a wide return type means. Returning
    /// one from a function that returns a register hands the caller the address
    /// of a frame that has ended -- which is not a crash but a wrong answer,
    /// read out of whatever the next call wrote there.
    ///
    /// The convention is asked of the module rather than read off the return
    /// type, because the emitter does not always take it from there. This
    /// pass exists to hold the emitter to what it will really do, and a check
    /// that computes the convention itself is a second opinion about the one
    /// thing it is not entitled to have one about. Reading `return_type`
    /// directly switched the check off for the entry point -- whose signature
    /// the emitter writes as a register whatever the type says -- so the one
    /// function where the two disagreed was the one function not checked.
    fn escapes(self: *Function, places: []const Place) std.mem.Allocator.Error!void {
        const mir = self.mir;
        const returns_indirectly = self.module.returnsIndirectly(self.id);

        for (0..mir.insts.len) |i| {
            const id = InstId.at(@intCast(i));
            switch (mir.tagOf(id)) {
                .ret => {
                    if (returns_indirectly) continue;
                    if (!places[mir.unaryOf(id).index()].isSlot()) continue;
                    try self.reportInstruction(
                        id,
                        "%{d} returns the address of a slot in this frame, and the function returns `{s}`, which is held in a register",
                        .{ id.index(), self.module.types.nameOf(mir.return_type) },
                    );
                },
                .store_indirect, .store_raw => {
                    const value = if (mir.tagOf(id) == .store_raw) mir.rawAccessOf(id).value else mir.binaryOf(id).rhs;
                    if (!places[value.index()].isSlot()) continue;
                    try self.reportInstruction(
                        id,
                        "%{d} writes the address of a slot in this frame through a pointer",
                        .{id.index()},
                    );
                },
                else => {},
            }
        }
    }

    // -- Phase six: every value control can reach has a physical representation. --

    /// Checks every instruction control can enter has a usable computation
    /// representation, then checks the consumers whose expected representation
    /// comes from another part of the module.
    ///
    /// Poison is laid out as a word, so a value carrying it fits every register
    /// the machine has and reads as whatever the parameter is -- an integer
    /// where the callee dereferences an address, or a number wider than the
    /// type receiving it. Nothing below here can tell the difference, and the
    /// program was accepted, so this is the last place a value the checker
    /// never typed can be stopped.
    ///
    /// Lowering may retain poison placeholders in disconnected blocks after a
    /// transfer, but those blocks are not emitted and are deliberately outside
    /// this walk. A reachable value with no bytes is represented as Unit or a
    /// managed aggregate address rather than poison.
    ///
    /// **Bound:** one walk of this function's blocks to find which control
    /// enters, and one of the instructions in those.
    fn liveValues(self: *Function) std.mem.Allocator.Error!void {
        const mir = self.mir;

        const entered = try self.gpa.alloc(bool, mir.blocks.len);
        defer self.gpa.free(entered);
        @memset(entered, false);

        // Every handle here was established by phase one, so a target names a
        // block and a terminator ends every one of them.
        var pending: std.ArrayList(BlockId) = .empty;
        defer pending.deinit(self.gpa);
        entered[mir.entry.index()] = true;
        try pending.append(self.gpa, mir.entry);
        while (pending.pop()) |b| {
            const t = mir.terminatorOf(b);
            for (mir.successorsOf(t)) |successor| {
                const target = successor orelse continue;
                try self.enters(entered, &pending, target);
            }
        }

        for (entered, 0..) |reached, i| {
            if (!reached) continue;
            const block = BlockId.at(@intCast(i));
            for (mir.instsOf(block)) |id| {
                if (mir.resultRoleOf(id) == .value and
                    self.module.representationOf(mir.typeOf(id)).computation == .invalid)
                {
                    try self.reportInstruction(id, "%{d} has an invalid computation representation", .{id.index()});
                }
                switch (mir.tagOf(id)) {
                    .call => try self.typedArguments(id),
                    .call_indirect => try self.typedIndirectArguments(id),
                    .load => try self.loadedValue(id),
                    .addr_of => {
                        if (mir.storageOf(id).array != mir.slotStorageOf(mir.localOf(id)).array) {
                            try self.reportInstruction(id, "%{d} addresses a slot with a different physical layout", .{id.index()});
                        }
                    },
                    .load_indirect => {
                        const address = mir.unaryOf(id);
                        _ = try self.indirectAddress(id, address, false, "reads");
                        if (self.indirectStorageMode(address, mir.typeOf(id)) != mir.storageOf(id).array) {
                            try self.reportInstruction(id, "%{d} reads through an address with a different physical layout", .{id.index()});
                        }
                    },
                    .load_raw => {
                        _ = try self.indirectAddress(id, mir.rawAccessOf(id).address, true, "reads");
                        if (mir.storageOf(id).array != .ordinary)
                            try self.reportInstruction(id, "%{d} reads a layout-qualified observation through a raw address", .{id.index()});
                    },
                    .store => try self.storedValue(id),
                    .store_indirect => {
                        _ = try self.indirectAddress(id, mir.binaryOf(id).lhs, false, "writes");
                        try self.indirectStoredValue(id);
                    },
                    .store_raw => {
                        _ = try self.indirectAddress(id, mir.rawAccessOf(id).address, true, "writes");
                        try self.indirectStoredValue(id);
                    },
                    else => {},
                }
            }
            const terminator = mir.terminatorOf(block);
            switch (mir.tagOf(terminator)) {
                .branch => try self.branchCondition(terminator),
                .ret => try self.returnValue(terminator),
                .call_noreturn => try self.typedArguments(terminator),
                .call_indirect_noreturn => try self.typedIndirectArguments(terminator),
                else => {},
            }
        }
    }

    fn storedValue(self: *Function, id: InstId) std.mem.Allocator.Error!void {
        const s = self.mir.storeOf(id);
        if (self.mir.slotRoleOf(s.local) != .value) {
            try self.reportInstruction(id, "%{d} stores a value into managed address slot ${d}", .{
                id.index(), s.local.index(),
            });
        } else if (self.mir.resultRoleOf(s.value) != .value or
            self.mir.typeOf(s.value) != self.mir.locals[s.local.index()])
        {
            try self.reportInstruction(id, "%{d} stores a value of a different type into slot ${d}", .{
                id.index(), s.local.index(),
            });
        } else if (!self.mir.storageOf(s.value).compatible(self.mir.slotStorageOf(s.local))) {
            try self.reportInstruction(id, "%{d} stores a value into a slot with a different physical layout", .{id.index()});
        }
    }

    fn indirectStoredValue(self: *Function, id: InstId) std.mem.Allocator.Error!void {
        const value = if (self.mir.tagOf(id) == .store_raw) self.mir.rawAccessOf(id).value else self.mir.binaryOf(id).rhs;
        if (self.mir.resultRoleOf(value) != .value or self.mir.typeOf(value) != self.mir.typeOf(id)) {
            try self.reportInstruction(id, "%{d} stores a value of a different type through an address", .{id.index()});
            return;
        }
        const mode = if (self.mir.tagOf(id) == .store_raw) .ordinary else self.indirectStorageMode(self.mir.binaryOf(id).lhs, self.mir.typeOf(id));
        if (self.mir.storageOf(value).array != mode)
            try self.reportInstruction(id, "%{d} stores a value through an address with a different physical layout", .{id.index()});
    }

    fn indirectStorageMode(self: *const Function, address: InstId, access: TypeId) types_mod.ArrayStorage {
        const storage = self.mir.storageOf(address);
        if (access == Layout.tag_type and self.module.types.columnarSumLayout(storage) != null) return .ordinary;
        return storage.array;
    }

    fn branchCondition(self: *Function, id: InstId) std.mem.Allocator.Error!void {
        if (!self.isValueFor(self.mir.branchOf(id).cond, .bool_)) {
            try self.reportInstruction(id, "%{d} branches on a non-Boolean value", .{id.index()});
        }
    }

    fn returnValue(self: *Function, id: InstId) std.mem.Allocator.Error!void {
        if (self.mir.return_type == .never) {
            try self.reportInstruction(id, "%{d} Never-returning function returns normally", .{id.index()});
            return;
        }
        const value = self.mir.unaryOf(id);
        if (self.module.returnsIndirectly(self.id)) {
            if (self.mir.resultRoleOf(value) != .managed_address) {
                try self.reportInstruction(id, "%{d} returns a value through an indirect return", .{id.index()});
            } else if (self.mir.typeOf(value) != self.mir.return_type) {
                try self.reportInstruction(id, "%{d} returns an address of the wrong type", .{id.index()});
            } else if (!self.mir.storageOf(value).compatible(self.mir.returnStorage())) {
                try self.reportInstruction(id, "%{d} returns an address with a different physical layout", .{id.index()});
            }
            return;
        }

        if (self.mir.return_type == .unit and
            self.mir.resultRoleOf(value) == .value and
            self.mir.typeOf(value) == .unit) return;
        if (self.pointerTransportLoss(self.mir.return_type, self.mir.typeOf(value))) |loss| {
            try self.reportInstruction(id, "%{d} returns {s} with a different {s}", .{ id.index(), loss.a_pointer, loss.identity });
            return;
        }
        if (!self.isValueFor(value, self.mir.return_type)) {
            try self.reportInstruction(id, "%{d} returns a value with the wrong computation representation", .{id.index()});
        } else if (self.mir.storageOf(value).array != self.mir.return_array) {
            try self.reportInstruction(id, "%{d} returns a value with a different physical layout", .{id.index()});
        }
    }

    fn enters(
        self: *Function,
        entered: []bool,
        pending: *std.ArrayList(BlockId),
        b: BlockId,
    ) std.mem.Allocator.Error!void {
        if (entered[b.index()]) return;
        entered[b.index()] = true;
        try pending.append(self.gpa, b);
    }

    fn isPreparedColumnarConstructor(self: *const Function, target: FunctionId) bool {
        const constructor = self.module.types.raw_accesses.vec_from_columns;
        if (constructor == .none or target.index() >= self.module.origins.len) return false;
        const body = self.module.originOf(target).body;
        return body == .declaration and body.declaration == constructor;
    }

    fn formsColumnarVec(self: *const Function, id: InstId, target: FunctionId, callee: *const Mir) bool {
        const module = self.module;
        const storage = self.mir.storageOf(id);
        if (storage.array != .columnar_vec or callee.return_array != .ordinary or
            target.index() >= module.origins.len or module.isExternal(target) or !module.returnsIndirectly(target)) return false;

        const body = module.origins[target.index()].body;
        const raw_accesses = module.types.raw_accesses;
        if (body != .declaration or !raw_accesses.contextualVectorConstructor(.{ .declared = body.declaration })) return false;

        const collection = module.types.collectionOf(storage.ty) orelse return false;
        const allocator = collection.allocator orelse return false;
        if (body.declaration == raw_accesses.vec_from_columns) {
            if (callee.param_count != 1 or callee.locals.len == 0 or raw_accesses.columnar_allocation == .none) return false;
            const input = callee.slotStorageOf(.at(0));
            if (input.array != .ordinary or module.types.declOfType(input.ty) != raw_accesses.columnar_allocation or
                !std.mem.eql(TypeId, module.types.appliedTo(input.ty), &.{ collection.row, allocator })) return false;
        } else {
            const parameters: []const TypeId = if (body.declaration == raw_accesses.vec_new) &.{} else &.{allocator};
            if (callee.param_count != parameters.len or callee.locals.len < parameters.len or
                !std.mem.eql(TypeId, callee.locals[0..parameters.len], parameters)) return false;
        }

        const physical = module.types.columnarCollectionStorageLayout(storage) orelse return false;
        return std.meta.eql(physical, module.layoutOf(storage.ty));
    }

    /// A relocation runtime call has no source-call form. Its two address
    /// and extent pairs must be the exact fields of independently named
    /// ordinary typed storage places, and its final scalar the same element's
    /// settled byte size. The runtime verifies all actual ranges before copying.
    fn relocationStorage(self: *const Function, call: InstId, at: InstId, extent: InstId) ?InstId {
        const mir = self.mir;
        const types = &self.module.types;
        const fields = @import("../sema/intrinsics.zig").RawAccesses.StorageField;
        if (!self.precedes(at, call) or !self.precedes(extent, call) or
            mir.tagOf(at) != .load_indirect or mir.tagOf(extent) != .load_indirect) return null;
        const address_field = mir.unaryOf(at);
        const extent_field = mir.unaryOf(extent);
        if (!self.precedes(address_field, at) or !self.precedes(extent_field, extent) or
            mir.tagOf(address_field) != .field_addr or mir.tagOf(extent_field) != .field_addr) return null;
        const address = mir.fieldAddrOf(address_field);
        const length = mir.fieldAddrOf(extent_field);
        const owner = address.base;
        if (owner != length.base or !self.instInRange(owner) or
            mir.resultRoleOf(owner) != .managed_address or mir.storageOf(owner).array != .ordinary) return null;
        const storage = mir.typeOf(owner);
        if (types.declOfType(storage) != types.raw_accesses.storage or types.fieldCount(storage) != 4 or
            address.part != mir_mod.Inst.Part.at(fields.at.index()) or length.part != mir_mod.Inst.Part.at(fields.len.index()) or
            address.variant != .none or length.variant != .none) return null;
        const address_ty = types.fieldType(storage, fields.at.index());
        const element = types.appliedTo(storage);
        if (element.len != 2 or types.raw_accesses.addressElement(types, address_ty) != element[0] or
            types.erased(address_ty) != .u64 or types.fieldType(storage, fields.len.index()) != .u64) return null;
        // The settled field keeps its logical Address[T] identity in the
        // type table; scalar instructions use its erased UInt64 type.
        if (mir.typeOf(at) != .u64 or mir.typeOf(address_field) != .u64 or
            mir.typeOf(extent) != .u64 or mir.typeOf(extent_field) != .u64) return null;
        if (!self.precedes(address.offset, address_field) or !self.precedes(length.offset, extent_field) or
            mir.tagOf(address.offset) != .constant or mir.tagOf(length.offset) != .constant or
            mir.constantOf(address.offset) != types.fieldOffset(storage, fields.at.index()) or
            mir.constantOf(length.offset) != types.fieldOffset(storage, fields.len.index())) return null;
        return owner;
    }

    /// The checked growth member may reach only its own exclusive Vec
    /// parameter's named storage and length fields. This is a typed
    /// projection of that incoming owner, not an arbitrary lending address.
    fn relocationVectorField(self: *const Function, field: InstId, ordinal: u32, before: InstId) bool {
        const mir = self.mir;
        const types = &self.module.types;
        if (mir.param_count != 2 or mir.slotRoleOf(.at(0)) != .managed_address or
            !self.precedes(field, before) or mir.tagOf(field) != .field_addr or mir.storageOf(field).array != .ordinary) return false;
        const signature = types.get(mir.signature).callable;
        const parameters = types.callableParams(signature);
        if (parameters.len != 2 or parameters[0].convention != .inout or parameters[1].ty != .u64) return false;
        const projection = mir.fieldAddrOf(field);
        if (projection.part != mir_mod.Inst.Part.at(ordinal) or projection.variant != .none or
            !self.precedes(projection.base, field) or mir.tagOf(projection.base) != .load or
            mir.localOf(projection.base) != mir_mod.LocalId.at(0) or mir.resultRoleOf(projection.base) != .managed_address) return false;
        const owner = mir.slotStorageOf(.at(0));
        if (!std.meta.eql(owner, mir.storageOf(projection.base)) or owner.array != .ordinary or
            types.declOfType(owner.ty) != types.raw_accesses.vec or types.fieldCount(owner.ty) != 2 or
            types.fieldType(owner.ty, ordinal) != mir.typeOf(field) or
            !self.precedes(projection.offset, field) or mir.tagOf(projection.offset) != .constant or
            mir.typeOf(projection.offset) != .u64 or mir.constantOf(projection.offset) != types.fieldOffset(owner.ty, ordinal)) return false;
        return true;
    }

    /// The private growth member constructs its fresh Storage immediately
    /// before reading the scalar relocation arguments. Walk only that
    /// uninterrupted read sequence: the first effect must be the constructor's
    /// certified initializer move into this exact owned local.
    fn relocationDestinationInitialized(self: *const Function, id: InstId, local: LocalId, args: []const InstId) bool {
        const mir = self.mir;
        const constructor = self.module.types.raw_accesses.storage_from_buffer;
        if (constructor == .none) return false;
        const position = self.locations[id.index()];
        const block = position.block orelse return false;
        const instructions = mir.instsOf(block);
        var order: usize = position.order;
        if (order > instructions.len) return false;
        while (order > 0) {
            order -= 1;
            const instruction = instructions[order];
            switch (mir.tagOf(instruction)) {
                .constant, .load, .addr_of, .field_addr, .load_indirect, .borrow, .observe => continue,
                .move_value => {
                    const source = mir.binaryOf(instruction).rhs;
                    if (!self.precedes(source, instruction) or mir.tagOf(source) != .call) return false;
                    const call = mir.callOf(source);
                    const origin = self.module.originOf(call.func).body;
                    if (origin != .declaration or origin.declaration != constructor or self.module.isExternal(call.func) or
                        call.initializes != instruction or mir.callInitializationSlot(source) != local) return false;
                    // Header snapshots or a live count taken before the
                    // initializer cannot be substituted for the later reads.
                    for (args) |argument| if (!self.precedes(instruction, argument)) return false;
                    return true;
                },
                else => return false,
            }
        }
        return false;
    }

    fn validRowRelocation(self: *const Function, id: InstId, call: anytype) bool {
        const mir = self.mir;
        const types = &self.module.types;
        const body = self.module.originOf(self.id).body;
        if (body != .declaration or body.declaration != types.raw_accesses.vec_reserve_growing or
            !self.module.isExternal(call.func) or call.args.len != 6) return false;
        const destination = self.relocationStorage(id, call.args[0], call.args[1]) orelse return false;
        const source = self.relocationStorage(id, call.args[2], call.args[3]) orelse return false;
        // A freshly allocated owned local is disjoint from the caller's
        // exclusive Vec parameter. Its actual ordinary slot must agree with
        // the projected source's settled Storage[T,A] type.
        if (mir.tagOf(destination) != .addr_of or mir.typeOf(destination) != mir.typeOf(source)) return false;
        const local = mir.localOf(destination);
        if (local.index() < mir.param_count or local.index() >= mir.locals.len or
            mir.slotRoleOf(local) != .value or !std.meta.eql(mir.slotStorageOf(local), mir.storageOf(destination))) return false;
        if (!self.relocationDestinationInitialized(id, local, call.args)) return false;
        if (!self.relocationVectorField(source, 0, id)) return false;
        const owner = mir.slotStorageOf(.at(0));
        const elements = types.appliedTo(mir.typeOf(source));
        if (elements.len != 2 or !std.mem.eql(TypeId, elements, types.appliedTo(owner.ty))) return false;
        // The live element count is that same exclusive Vec's length, not
        // an arbitrarily supplied extent or a count from another owner.
        const live = call.args[4];
        if (!self.precedes(live, id) or mir.tagOf(live) != .load_indirect or mir.typeOf(live) != .u64 or
            !self.relocationVectorField(mir.unaryOf(live), 1, live)) return false;
        const size = call.args[5];
        return self.precedes(size, id) and mir.tagOf(size) == .constant and
            mir.typeOf(size) == .u64 and mir.constantOf(size) == types.layoutOf(elements[0]).size;
    }

    fn isRowRelocationRuntime(self: *const Function, target: FunctionId) bool {
        const relocation = self.module.types.raw_accesses.row_relocate_runtime;
        // Synthetic modules without the runtime certificate have no source
        // origin table. No relocation call can be present in those modules.
        if (relocation == .none) return false;
        const origin = self.module.originOf(target).body;
        return origin == .declaration and origin.declaration == relocation;
    }

    fn typedArguments(self: *Function, id: InstId) std.mem.Allocator.Error!void {
        const c = self.mir.callOf(id);
        const callee = self.module.functionOf(c.func);
        const result_type = self.directResultType(c.func);
        if (self.isRowRelocationRuntime(c.func) and !self.validRowRelocation(id, c)) {
            try self.reportInstruction(id, "%{d} row relocation lacks two certified storage headers and the settled element size", .{id.index()});
        }
        const is_noreturn = self.mir.tagOf(id) == .call_noreturn;
        if (is_noreturn and result_type != .never) {
            try self.reportInstruction(id, "%{d} noreturn call targets a function returning {s}", .{
                id.index(), self.module.types.nameOf(result_type),
            });
        } else if (!is_noreturn and result_type == .never) {
            try self.reportInstruction(id, "%{d} ordinary call targets a Never-returning function", .{id.index()});
        } else if (!is_noreturn and self.mir.typeOf(id) != result_type) {
            try self.reportInstruction(id, "%{d} call result type differs from its target", .{id.index()});
        } else if (c.forms_columnar_vec) {
            if (!self.formsColumnarVec(id, c.func, callee))
                try self.reportInstruction(id, "%{d} does not form a verified columnar vector", .{id.index()});
        } else if (self.isPreparedColumnarConstructor(c.func)) {
            try self.reportInstruction(id, "%{d} must form a verified columnar vector from prepared storage", .{id.index()});
        } else if (!is_noreturn and self.mir.storageOf(id).array != callee.return_array) {
            try self.reportInstruction(id, "%{d} call result uses a different physical layout from its target", .{id.index()});
        }
        // A call passing the wrong number of them is `arguments`' to report,
        // and nothing here would add to it.
        if (c.args.len != callee.param_count) return;

        for (c.args, 0..) |a, i| {
            const wants = callee.locals[i];
            if (!self.covers(wants)) continue;
            const wants_address = self.module.arrivesByAddress(callee, i);
            const got = self.mir.resultRoleOf(a);
            if (got == .managed_address and !wants_address) {
                try self.reportInstruction(
                    id,
                    "%{d} passes a managed address to value argument {d}",
                    .{ id.index(), i },
                );
                continue;
            }
            if (got != .managed_address and wants_address) {
                try self.reportInstruction(
                    id,
                    "%{d} passes a value to managed address argument {d}",
                    .{ id.index(), i },
                );
                continue;
            }
            if (wants_address and self.mir.typeOf(a) != wants) {
                try self.reportInstruction(
                    id,
                    "%{d} passes managed address argument {d} with the wrong type",
                    .{ id.index(), i },
                );
                continue;
            }
            const expected = callee.slotStorageOf(.at(@intCast(i)));
            if (self.mir.storageOf(a).array != expected.array) {
                const kind = if (wants_address) "managed address" else "value";
                try self.reportInstruction(id, "%{d} passes {s} argument {d} with a different physical layout", .{ id.index(), kind, i });
                continue;
            }
            const loss = if (wants_address) null else self.pointerTransportLoss(wants, self.mir.typeOf(a));
            if (loss) |lost| {
                try self.reportInstruction(
                    id,
                    "%{d} passes {s} argument {d} with a different {s}",
                    .{ id.index(), lost.pointer, i, lost.identity },
                );
                continue;
            }
            if (!wants_address and !self.isValueFor(a, wants)) {
                try self.reportInstruction(
                    id,
                    "%{d} passes argument {d} with the wrong computation representation",
                    .{ id.index(), i },
                );
                continue;
            }
        }
    }

    fn typedIndirectArguments(self: *Function, id: InstId) std.mem.Allocator.Error!void {
        const call = self.mir.indirectCallOf(id);
        const signature = self.module.indirectSignatureOf(self.mir, id);
        const params = self.module.types.callableParams(signature);
        std.debug.assert(call.args.len == params.len);
        for (call.args, params, 0..) |arg, param, i| {
            const wants_address = self.module.parameterByAddress(param);
            const got_address = self.mir.resultRoleOf(arg) == .managed_address;
            if (wants_address != got_address) {
                if (param.convention == .inout) {
                    try self.reportInstruction(id, "%{d} passes a value to inout argument {d}", .{ id.index(), i });
                } else {
                    try self.reportInstruction(id, "%{d} passes an address to value argument {d}", .{ id.index(), i });
                }
                continue;
            }
            const loss = if (wants_address) null else self.pointerTransportLoss(param.ty, self.mir.typeOf(arg));
            if (wants_address and self.mir.typeOf(arg) != self.module.types.erased(param.ty)) {
                try self.reportInstruction(id, "%{d} managed argument {d} has the wrong type", .{ id.index(), i });
            } else if (self.mir.storageOf(arg).array != param.storage) {
                const kind = if (wants_address) "managed" else "value";
                const layout = if (param.storage == .ordinary) "ordinary" else @tagName(param.storage);
                try self.reportInstruction(id, "%{d} {s} argument {d} does not have {s} callable layout", .{ id.index(), kind, i, layout });
            } else if (loss) |lost| {
                try self.reportInstruction(id, "%{d} passes {s} argument {d} with a different {s}", .{
                    id.index(), lost.pointer, i, lost.identity,
                });
            } else if (!wants_address and !self.isValueFor(arg, param.ty)) {
                try self.reportInstruction(id, "%{d} argument {d} has the wrong computation representation", .{
                    id.index(), i,
                });
            }
        }

        const result_type = self.module.types.erased(signature.result);
        const is_noreturn = self.mir.tagOf(id) == .call_indirect_noreturn;
        if (is_noreturn and result_type != .never) {
            try self.reportInstruction(id, "%{d} indirect noreturn call targets a signature returning {s}", .{
                id.index(), self.module.types.nameOf(result_type),
            });
        } else if (!is_noreturn and result_type == .never) {
            try self.reportInstruction(id, "%{d} ordinary indirect call targets a Never-returning signature", .{id.index()});
        } else if (!is_noreturn) {
            const wants_role: mir_mod.ResultRole = if (self.module.indirectReturnsByAddress(self.mir, id)) .managed_address else .value;
            if (self.mir.resultRoleOf(id) != wants_role) {
                try self.reportInstruction(id, "%{d} indirect call result does not follow its signature", .{id.index()});
            } else if (self.mir.typeOf(id) != result_type) {
                try self.reportInstruction(id, "%{d} indirect call result has the wrong representation", .{id.index()});
            } else if (self.mir.storageOf(id).array != signature.result_storage) {
                const layout = if (signature.result_storage == .ordinary) "ordinary" else @tagName(signature.result_storage);
                try self.reportInstruction(id, "%{d} indirect result does not have {s} callable layout", .{ id.index(), layout });
            }
        }
    }

    fn directResultType(self: *const Function, id: FunctionId) TypeId {
        const callee = self.module.functionOf(id);
        if (!self.module.isExternal(id)) return callee.return_type;
        return self.module.types.erased(self.module.types.get(callee.signature).callable.result);
    }
};

// -- Tests --
//
// Every violation is provoked from a hand-built `Mir`, because none of them is
// reachable from source: everything arriving at this pass has been accepted by
// every rule the language states. A verifier that has only ever passed is not
// evidence that it can fail.

const Builder = Mir.Builder;

/// A module of hand-built functions, carrying the checker's own answer for the
/// builtin types and whatever aggregate a case needs.
pub const Harness = struct {
    gpa: std.mem.Allocator,
    module: Module,
    arena: std.heap.ArenaAllocator,
    sink: Sink,

    /// Three declared types, and each is a shape a check needs.
    ///
    /// `Big` is wider than a register with a part at a non-zero offset;
    /// `Pair` is a narrow aggregate used to prove named scalar access is refused
    /// regardless of whether its byte extent could hold that access;
    /// `Maybe` carries a part with no bytes, which is where a width picked
    /// outside one, two, four and eight lands past the object.
    const all_fields = [_]types_mod.Field{
        .{ .name = "a", .ty = .i64 },
        .{ .name = "b", .ty = .i64 },
        .{ .name = "c", .ty = .i64 },
        .{ .name = "x", .ty = .u8 },
        .{ .name = "y", .ty = .u8 },
        .{ .name = "it", .ty = .unit },
        .{ .name = "first", .ty = nullary_callable },
        .{ .name = "second", .ty = other_callable },
        .{ .name = "before", .ty = empty },
        .{ .name = "first", .ty = nullary_callable },
        .{ .name = "between", .ty = empty },
        .{ .name = "second", .ty = callable },
        .{ .name = "after", .ty = empty },
        .{ .name = "pair", .ty = callback_pair },
        .{ .name = "pairs", .ty = callback_array },
        .{ .name = "tail", .ty = empty },
        .{ .name = "scalar", .ty = .u64 },
        .{ .name = "word", .ty = .u64 },
        .{ .name = "other", .ty = .u64 },
        .{ .name = "first", .ty = .u64 },
        .{ .name = "plain", .ty = plain },
        .{ .name = "left", .ty = token },
        .{ .name = "right", .ty = token },
        .{ .name = "0", .ty = big },
        .{ .name = "0", .ty = big },
        .{ .name = "id", .ty = .u8 },
        .{ .name = "mass", .ty = .u64 },
        .{ .name = "tag", .ty = .u8 },
    };

    const all_variants = [_]types_mod.Variant{
        .{ .name = "Nothing" },
        .{ .name = "Just", .first_field = 5, .field_count = 1 },
        .{ .name = "Flat", .first_field = 8, .field_count = 5 },
        .{ .name = "Nested", .first_field = 13, .field_count = 1 },
        .{ .name = "Array", .first_field = 14, .field_count = 2 },
        .{ .name = "Scalar", .first_field = 16, .field_count = 1 },
        .{ .name = "Empty" },
        .{ .name = "Left", .first_field = 23, .field_count = 1 },
        .{ .name = "Right", .first_field = 24, .field_count = 1 },
    };

    pub const big: TypeId = @enumFromInt(TypeId.builtins.len);
    const pair: TypeId = @enumFromInt(TypeId.builtins.len + 1);
    const maybe: TypeId = @enumFromInt(TypeId.builtins.len + 2);
    /// An aggregate occupying no storage, which a generic instantiated at the
    /// unit type produces and which the corpus holds a case for.
    pub const empty: TypeId = @enumFromInt(TypeId.builtins.len + 3);
    const callable: TypeId = @enumFromInt(TypeId.builtins.len + 4);
    const other_callable: TypeId = @enumFromInt(TypeId.builtins.len + 5);
    const inout_callable: TypeId = @enumFromInt(TypeId.builtins.len + 6);
    const nullary_callable: TypeId = @enumFromInt(TypeId.builtins.len + 7);
    const callable_alias: TypeId = @enumFromInt(TypeId.builtins.len + 8);
    const takes_callable: TypeId = @enumFromInt(TypeId.builtins.len + 9);
    const returns_callable: TypeId = @enumFromInt(TypeId.builtins.len + 10);
    const never_callable: TypeId = @enumFromInt(TypeId.builtins.len + 11);
    const callback_pair: TypeId = @enumFromInt(TypeId.builtins.len + 12);
    const callback_array: TypeId = @enumFromInt(TypeId.builtins.len + 13);
    const callback_enum: TypeId = @enumFromInt(TypeId.builtins.len + 14);
    const callable_array: TypeId = @enumFromInt(TypeId.builtins.len + 15);
    /// A borrow of `Big`, the type of a pointer value observing a `Big`.
    pub const big_borrow: TypeId = @enumFromInt(TypeId.builtins.len + 16);
    /// `Plain` is two words and holds no observation, as a value of an enum
    /// of scalars does; `Holder` is a word and then a `Plain`, and may hold
    /// one.
    pub const plain: TypeId = @enumFromInt(TypeId.builtins.len + 17);
    pub const holder: TypeId = @enumFromInt(TypeId.builtins.len + 18);
    /// A borrow of `Pair`: the same pointer representation as `borrow Big`,
    /// observing a different referent.
    pub const pair_borrow: TypeId = @enumFromInt(TypeId.builtins.len + 19);
    /// A linear structure of no fields: zero-sized, and owing its settlement.
    pub const token: TypeId = @enumFromInt(TypeId.builtins.len + 20);
    /// Two `Token`s, zero-sized and sharing their offset: only which field
    /// an address names tells them apart.
    pub const tokens: TypeId = @enumFromInt(TypeId.builtins.len + 21);
    /// Two `Token`s as an array: zero-sized elements at one offset.
    pub const token_array: TypeId = @enumFromInt(TypeId.builtins.len + 22);
    /// `Left(Big)` or `Right(Big)`: two payloads sharing their bytes, which
    /// only the variant an address names tells apart.
    pub const either: TypeId = @enumFromInt(TypeId.builtins.len + 23);
    /// The length both arrays above have.
    const two: TypeId = @enumFromInt(TypeId.builtins.len + 24);

    /// Numerical device fixtures use these arrays as independent storage origins.
    pub const float_pair: TypeId = @enumFromInt(TypeId.builtins.len + 25);
    pub const float_pairs: TypeId = @enumFromInt(TypeId.builtins.len + 26);

    const zero: TypeId = @enumFromInt(TypeId.builtins.len + 27);
    pub const empty_floats: TypeId = @enumFromInt(TypeId.builtins.len + 28);
    const plain_array: TypeId = @enumFromInt(TypeId.builtins.len + 29);
    const word_array: TypeId = @enumFromInt(TypeId.builtins.len + 30);
    const tokens_array: TypeId = @enumFromInt(TypeId.builtins.len + 31);
    const particle: TypeId = @enumFromInt(TypeId.builtins.len + 32);
    const particles: TypeId = @enumFromInt(TypeId.builtins.len + 33);
    const one: TypeId = @enumFromInt(TypeId.builtins.len + 34);
    const word_range: TypeId = @enumFromInt(TypeId.builtins.len + 35);

    /// What a synthesised signature says beyond what its slots imply: each
    /// parameter's convention, where the slot role's guess is not the one a
    /// case is about, and the clauses the storage phase reads.
    pub const Shape = struct {
        conventions: []const node.Convention = &.{},
        contracts: []const types_mod.CallableContract = &.{},
    };

    fn init(gpa: std.mem.Allocator, functions: []Mir) !Harness {
        return initShaped(gpa, functions, &.{});
    }

    /// As `init`, with a shape per leading function; functions past the end
    /// of `shapes` take the guessed one.
    pub fn initShaped(gpa: std.mem.Allocator, functions: []Mir, shapes: []const Shape) !Harness {
        var typing: types_mod.Typing = blk: {
            var missing_signatures: usize = 0;
            var missing_params: usize = 0;
            for (functions) |function| {
                if (function.signature != .poison) continue;
                missing_signatures += 1;
                missing_params += function.param_count;
            }

            const fixed_type_count = TypeId.builtins.len + 36;
            const pool = try gpa.alloc(types_mod.Type, fixed_type_count + missing_signatures);
            errdefer gpa.free(pool);
            @memcpy(pool[0..TypeId.builtins.len], &TypeId.builtins);
            pool[@intFromEnum(big)] = .{ .struct_ = .{ .name = "Big", .first_field = 0, .field_count = 3 } };
            pool[@intFromEnum(pair)] = .{ .struct_ = .{ .name = "Pair", .first_field = 3, .field_count = 2 } };
            pool[@intFromEnum(maybe)] = .{ .enum_ = .{ .name = "Maybe", .first_variant = 0, .variant_count = 2 } };
            pool[@intFromEnum(empty)] = .{ .struct_ = .{ .name = "Empty", .first_field = 0, .field_count = 0 } };
            pool[@intFromEnum(callable)] = .{ .callable = .{ .first_param = 0, .param_count = 1, .result = .u8, .name = "fn(read value: UInt8) -> UInt8" } };
            pool[@intFromEnum(other_callable)] = .{ .callable = .{ .first_param = 1, .param_count = 1, .result = .u8, .name = "fn(read value: UInt16) -> UInt8" } };
            pool[@intFromEnum(inout_callable)] = .{ .callable = .{ .first_param = 2, .param_count = 1, .result = .u8, .name = "fn(inout value: UInt8) -> UInt8" } };
            pool[@intFromEnum(nullary_callable)] = .{ .callable = .{ .first_param = 3, .param_count = 0, .result = .u8, .name = "fn() -> UInt8" } };
            pool[@intFromEnum(callable_alias)] = .{ .newtype = .{ .name = "CallableAlias", .base = nullary_callable } };
            pool[@intFromEnum(takes_callable)] = .{ .callable = .{ .first_param = 3, .param_count = 1, .result = .u8, .name = "fn(read f: fn(read value: UInt8) -> UInt8) -> UInt8" } };
            pool[@intFromEnum(returns_callable)] = .{ .callable = .{ .first_param = 4, .param_count = 0, .result = callable, .name = "fn() -> fn(read value: UInt8) -> UInt8" } };
            pool[@intFromEnum(never_callable)] = .{ .callable = .{ .first_param = 4, .param_count = 0, .result = .never, .name = "fn() -> Never" } };
            pool[@intFromEnum(callback_pair)] = .{ .struct_ = .{ .name = "CallbackPair", .first_field = 6, .field_count = 2 } };
            pool[@intFromEnum(callback_array)] = .{ .array = .{ .name = "[CallbackPair; 2]", .element = callback_pair, .length = two } };
            pool[@intFromEnum(callable_array)] = .{ .array = .{ .name = "[fn() -> UInt8; 2]", .element = nullary_callable, .length = two } };
            pool[@intFromEnum(float_pair)] = .{ .array = .{ .name = "[Float32; 2]", .element = .f32, .length = two } };
            pool[@intFromEnum(float_pairs)] = .{ .array = .{ .name = "[[Float32; 2]; 2]", .element = float_pair, .length = two } };
            pool[@intFromEnum(zero)] = .{ .length = .{ .value = 0, .name = "0" } };
            pool[@intFromEnum(empty_floats)] = .{ .array = .{ .name = "[Float32; 0]", .element = .f32, .length = zero } };
            pool[@intFromEnum(two)] = .{ .length = .{ .value = 2, .name = "2" } };
            pool[@intFromEnum(plain_array)] = .{ .array = .{ .name = "[Plain; 2]", .element = plain, .length = two } };
            pool[@intFromEnum(word_array)] = .{ .array = .{ .name = "[UInt64; 2]", .element = .u64, .length = two } };
            pool[@intFromEnum(one)] = .{ .length = .{ .value = 1, .name = "1" } };
            pool[@intFromEnum(word_range)] = .{ .array = .{ .name = "[UInt64; 1]", .element = .u64, .length = one } };
            pool[@intFromEnum(tokens_array)] = .{ .array = .{ .name = "[Tokens; 2]", .element = tokens, .length = two } };
            pool[@intFromEnum(particle)] = .{ .struct_ = .{ .name = "Particle", .first_field = all_fields.len - 3, .field_count = 3, .ownership_policy = .copyable } };
            pool[@intFromEnum(particles)] = .{ .array = .{ .name = "[Particle; 2]", .element = particle, .length = two } };
            pool[@intFromEnum(big_borrow)] = .{ .borrow = .{ .referent = big, .name = "borrow Big" } };
            pool[@intFromEnum(pair_borrow)] = .{ .borrow = .{ .referent = pair, .name = "borrow Pair" } };
            pool[@intFromEnum(token)] = .{ .struct_ = .{ .name = "Token", .first_field = 0, .field_count = 0, .ownership_policy = .linear } };
            pool[@intFromEnum(plain)] = .{ .struct_ = .{ .name = "Plain", .first_field = 17, .field_count = 2 } };
            pool[@intFromEnum(holder)] = .{ .struct_ = .{ .name = "Holder", .first_field = 19, .field_count = 2 } };
            pool[@intFromEnum(tokens)] = .{ .struct_ = .{ .name = "Tokens", .first_field = 21, .field_count = 2, .ownership_policy = .linear } };
            pool[@intFromEnum(token_array)] = .{ .array = .{ .name = "[Token; 2]", .element = token, .length = two } };
            pool[@intFromEnum(callback_enum)] = .{ .enum_ = .{ .name = "Callbacks", .first_variant = 2, .variant_count = 5 } };
            pool[@intFromEnum(either)] = .{ .enum_ = .{ .name = "Either", .first_variant = 7, .variant_count = 2 } };
            const callable_params = [_]types_mod.CallableParam{
                .{ .spelling = "value", .convention = .read, .ty = .u8, .default = .absent },
                .{ .spelling = "value", .convention = .read, .ty = .u16, .default = .absent },
                .{ .spelling = "value", .convention = .inout, .ty = .u8, .default = .absent },
                .{ .spelling = "f", .convention = .read, .ty = callable, .default = .absent },
            };
            const all_callable_params = try gpa.alloc(types_mod.CallableParam, callable_params.len + missing_params);
            errdefer gpa.free(all_callable_params);
            @memcpy(all_callable_params[0..callable_params.len], &callable_params);
            var next_type = fixed_type_count;
            var next_param = callable_params.len;
            for (functions, 0..) |*function, index| {
                if (function.signature != .poison) continue;
                const shape: Shape = if (index < shapes.len) shapes[index] else .{};
                const signature: TypeId = @enumFromInt(@as(u32, @intCast(next_type)));
                pool[next_type] = .{ .callable = .{
                    .first_param = @intCast(next_param),
                    .param_count = function.param_count,
                    .result = function.return_type,
                    .name = "test signature",
                    .contracts = shape.contracts,
                } };
                for (0..function.param_count) |i| {
                    const local = LocalId.at(@intCast(i));
                    const guessed: node.Convention = if (function.slotRoleOf(local) == .managed_address) .inout else .read;
                    all_callable_params[next_param] = .{
                        .spelling = "parameter",
                        .convention = if (i < shape.conventions.len) shape.conventions[i] else guessed,
                        .ty = function.locals[i],
                        .default = .absent,
                    };
                    next_param += 1;
                }
                function.signature = signature;
                next_type += 1;
            }

            var variants: types_mod.VariantList = .empty;
            errdefer variants.deinit(gpa);
            try variants.ensureTotalCapacity(gpa, all_variants.len);
            for (all_variants) |variant| variants.appendAssumeCapacity(variant);

            var fields: types_mod.FieldList = .empty;
            errdefer fields.deinit(gpa);
            try fields.ensureTotalCapacity(gpa, all_fields.len);
            for (all_fields) |field| fields.appendAssumeCapacity(field);

            const expr_types = try gpa.alloc(TypeId, 0);
            errdefer gpa.free(expr_types);
            // Every fixture type but `Plain` may carry a dependency: the
            // table covers the whole pool, as a finished one does.
            const dependency_containment = try gpa.alloc(bool, pool.len);
            errdefer gpa.free(dependency_containment);
            @memset(dependency_containment, true);
            dependency_containment[@intFromEnum(plain)] = false;
            // Every fixture type may be dropped but `Token`, as a finished
            // typing's capability table covers the whole pool.
            const capabilities = try gpa.alloc(types_mod.Capability, pool.len);
            errdefer gpa.free(capabilities);
            @memset(capabilities, .affine);
            capabilities[@intFromEnum(token)] = .linear;
            capabilities[@intFromEnum(tokens)] = .linear;
            capabilities[@intFromEnum(token_array)] = .linear;
            break :blk .{
                .binding_types = .empty,
                .decl_returns = .empty,
                .dependency_containment = dependency_containment,
                .capabilities = capabilities,
                .pool = pool,
                .variants = .fromSlice(variants.toOwnedSlice()),
                .fields = .fromSlice(fields.toOwnedSlice()),
                .callable_params = all_callable_params,
                .expr_types = expr_types,
            };
        };
        errdefer typing.deinit(gpa);

        const layouts = try gpa.alloc(Layout, typing.pool.len);
        for (layouts, 0..) |*l, i| l.* = typing.layoutOf(@enumFromInt(@as(u32, @intCast(i))));
        const representations = try mir_mod.deriveRepresentations(gpa, &typing, layouts);
        var column_layouts = try mir_mod.ColumnLayouts.derive(gpa, &typing, functions);
        errdefer column_layouts.deinit(gpa);

        const names = try gpa.alloc([]const u8, functions.len);
        for (names, 0..) |*n, i| n.* = try std.fmt.allocPrint(gpa, "f{d}", .{i});
        const external = try gpa.alloc(bool, functions.len);
        errdefer gpa.free(external);
        @memset(external, false);

        return .{
            .gpa = gpa,
            .arena = std.heap.ArenaAllocator.init(gpa),
            .sink = undefined,
            .module = .{
                .functions = functions,
                .bytes = &.{},
                .external = external,
                .names = names,
                .origins = try gpa.alloc(mir_mod.Origin, 0),
                .types = typing,
                .layouts = layouts,
                .column_layouts = column_layouts,
                .representations = representations,
                .panic_message_type = big,
                .panic_location_type = big,
                .entry = FunctionId.at(0),
            },
        };
    }

    pub fn deinit(self: *Harness) void {
        self.module.deinit(self.gpa);
        self.arena.deinit();
    }

    /// Whether the module verifies, and what it said if it did not.
    pub fn run(self: *Harness) !struct { ok: bool, said: []const Diagnostic } {
        self.sink = Sink.init(self.arena.allocator());
        const ok = try verify(self.gpa, &self.module, &self.sink);
        return .{ .ok = ok, .said = self.sink.items() };
    }

    const Diagnostic = diagnostic.Diagnostic;
};

/// Whether C calls a body of signature `target` through the same entry as one
/// of `declared`: the same parameters and result, but that a parameter the
/// body takes as a `mem.address.Address` is the `UInt64` the declaration
/// passes. A runtime callback takes the address it was given that way, and
/// an address is its number.
fn sameForeignEntry(types: *const types_mod.Typing, target: TypeId, declared: TypeId) bool {
    const a = switch (types.get(target)) {
        .callable => |a| a,
        else => return false,
    };
    const b = switch (types.get(declared)) {
        .callable => |b| b,
        else => return false,
    };
    const a_params = types.callableParams(a);
    const b_params = types.callableParams(b);
    if (a_params.len != b_params.len or a.result != b.result) return false;
    const address = types.raw_accesses.address;
    for (a_params, b_params) |x, y| {
        if (x.convention != y.convention) return false;
        if (x.ty == y.ty) continue;
        if (address == .none or y.ty != .u64 or types.declOfType(x.ty) != address) return false;
    }
    return true;
}

test "GPU selector metadata names an external selector of the required shape" {
    const gpa = testing.allocator;
    inline for (.{ "gpu_function", "gpu_scan_words", "gpu_reduce_function", "gpu_zip_uniform_function", "gpu_zip_uniform_pair_function", "gpu_zip_uniform_triple_function", "gpu_matmul_function", "gpu_function_f64", "gpu_reduce_function_f64", "gpu_matmul_function_f64" }) |field| {
        for (0..3) |kind| {
            const functions = try gpa.dupe(Mir, &.{try pointerTarget(gpa, Harness.nullary_callable, null)});
            var h = try Harness.init(gpa, functions);
            defer h.deinit();
            @field(h.module, field) = FunctionId.at(if (kind == 0) 9 else 0);
            if (kind == 2) @constCast(h.module.external)[0] = true;
            const got = try h.run();
            try testing.expect(!got.ok);
            try expectSaid(got.said, "GPU selector metadata");
        }
    }
}

test "emission requires external flags for every function" {
    const gpa = testing.allocator;
    const functions = try gpa.dupe(Mir, &.{try pointerTarget(gpa, Harness.nullary_callable, null)});
    var h = try Harness.init(gpa, functions);
    defer h.deinit();

    const external = h.module.external;
    defer h.module.external = external;
    h.module.external = &.{};
    const checked = try h.run();
    try testing.expect(!checked.ok);
    try expectSaid(checked.said, "says where 0 of them are defined");
}

fn pointerTarget(gpa: std.mem.Allocator, signature: TypeId, parameter: ?struct { ty: TypeId, role: mir_mod.SlotRole }) !Mir {
    var b = Builder.init(gpa);
    defer b.deinit();
    b.signature = signature;
    b.return_type = .u8;
    if (parameter) |p| {
        _ = try b.addLocal(p.ty, p.role);
        b.param_count = 1;
    }
    const entry = try b.addBlock();
    const result = try b.addInst(entry, .{ .tag = .constant, .ty = .u8, .span = Span.empty, .data = .{ .constant = 0 } });
    _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = result } });
    return b.finish(entry, .from(0));
}

fn indirectCaller(
    gpa: std.mem.Allocator,
    pointer_ty: TypeId,
    target: FunctionId,
    args: []const InstId,
    result_ty: TypeId,
    result_role: mir_mod.ResultRole,
) !Mir {
    var b = Builder.init(gpa);
    defer b.deinit();
    b.signature = Harness.nullary_callable;
    b.return_type = .u8;
    const entry = try b.addBlock();
    const callee = try b.addFunctionAddr(entry, pointer_ty, Span.empty, target);
    const result = try b.addIndirectCall(entry, result_role, result_ty, Span.empty, callee, args);
    const returned = if (result_ty == .u8 and result_role == .value)
        result
    else
        try b.addInst(entry, .{ .tag = .constant, .ty = .u8, .span = Span.empty, .data = .{ .constant = 0 } });
    _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = returned } });
    return b.finish(entry, .from(0));
}

/// A function calling through the code pointer it is given, so the pointer's
/// type is no function's signature and a test may corrupt it alone.
fn indirectThroughParameter(gpa: std.mem.Allocator, pointer_ty: TypeId, args: []const InstId) !Mir {
    var b = Builder.init(gpa);
    defer b.deinit();
    b.return_type = .u8;
    b.param_count = 1;
    const pointer = try b.addLocal(pointer_ty, .value);
    const entry = try b.addBlock();
    const callee = try b.addInst(entry, .{ .tag = .load, .ty = pointer_ty, .span = Span.empty, .data = .{ .local = pointer } });
    const result = try b.addIndirectCall(entry, .value, .u8, Span.empty, callee, args);
    _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = result } });
    return b.finish(entry, .from(0));
}

fn neverTarget(gpa: std.mem.Allocator) !Mir {
    var b = Builder.init(gpa);
    defer b.deinit();
    b.signature = Harness.never_callable;
    b.return_type = .never;
    const entry = try b.addBlock();
    _ = try b.setTerminator(entry, .{ .tag = .trap, .ty = .unit, .span = Span.empty, .data = .{ .trap = .{ .kind = .unreachable_reached } } });
    return b.finish(entry, .from(0));
}

fn noreturnCaller(gpa: std.mem.Allocator, indirect: bool, target: FunctionId, signature: TypeId) !Mir {
    var b = Builder.init(gpa);
    defer b.deinit();
    b.signature = Harness.nullary_callable;
    b.return_type = .u8;
    const entry = try b.addBlock();
    if (indirect) {
        const callee = try b.addFunctionAddr(entry, signature, Span.empty, target);
        _ = try b.setIndirectCallNoreturn(entry, Span.empty, callee, &.{});
    } else {
        _ = try b.setCallNoreturn(entry, Span.empty, target, &.{});
    }
    return b.finish(entry, .from(0));
}

test "an ordinary direct call cannot target Never" {
    const gpa = testing.allocator;
    var b = Builder.init(gpa);
    defer b.deinit();
    b.signature = Harness.nullary_callable;
    b.return_type = .u8;
    const entry = try b.addBlock();
    _ = try b.addCall(entry, .value, .never, Span.empty, FunctionId.at(1), &.{});
    const result = try b.addInst(entry, .{ .tag = .constant, .ty = .u8, .span = Span.empty, .data = .{ .constant = 0 } });
    _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = result } });
    const functions = try gpa.dupe(Mir, &.{ try b.finish(entry, .from(0)), try neverTarget(gpa) });
    var h = try Harness.init(gpa, functions);
    defer h.deinit();

    const checked = try h.run();
    try testing.expect(!checked.ok);
    try expectSaid(checked.said, "ordinary call targets a Never-returning function");
}

test "an external call follows its declared result type" {
    const gpa = testing.allocator;
    var b = Builder.init(gpa);
    defer b.deinit();
    b.signature = Harness.nullary_callable;
    b.return_type = .u8;
    const entry = try b.addBlock();
    _ = try b.addCall(entry, .value, .u16, Span.empty, FunctionId.at(1), &.{});
    const result = try b.addInst(entry, .{ .tag = .constant, .ty = .u8, .span = Span.empty, .data = .{ .constant = 0 } });
    _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = result } });
    var target = try pointerTarget(gpa, Harness.nullary_callable, null);
    target.return_type = .poison;
    const functions = try gpa.dupe(Mir, &.{ try b.finish(entry, .from(0)), target });
    var h = try Harness.init(gpa, functions);
    defer h.deinit();
    @constCast(h.module.external)[1] = true;

    const checked = try h.run();
    try testing.expect(!checked.ok);
    try expectSaid(checked.said, "call result type differs from its target");
}

test "an ordinary indirect call cannot target Never" {
    const gpa = testing.allocator;
    var b = Builder.init(gpa);
    defer b.deinit();
    b.signature = Harness.nullary_callable;
    b.return_type = .u8;
    const entry = try b.addBlock();
    const callee = try b.addFunctionAddr(entry, Harness.never_callable, Span.empty, FunctionId.at(1));
    _ = try b.addIndirectCall(entry, .value, .never, Span.empty, callee, &.{});
    const result = try b.addInst(entry, .{ .tag = .constant, .ty = .u8, .span = Span.empty, .data = .{ .constant = 0 } });
    _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = result } });
    const functions = try gpa.dupe(Mir, &.{ try b.finish(entry, .from(0)), try neverTarget(gpa) });
    var h = try Harness.init(gpa, functions);
    defer h.deinit();

    const checked = try h.run();
    try testing.expect(!checked.ok);
    try expectSaid(checked.said, "ordinary indirect call targets a Never-returning signature");
}

test "a direct noreturn call must target Never" {
    const gpa = testing.allocator;
    const functions = try gpa.dupe(Mir, &.{
        try noreturnCaller(gpa, false, FunctionId.at(1), Harness.nullary_callable),
        try pointerTarget(gpa, Harness.nullary_callable, null),
    });
    var h = try Harness.init(gpa, functions);
    defer h.deinit();

    const checked = try h.run();
    try testing.expect(!checked.ok);
    try expectSaid(checked.said, "noreturn call targets a function returning UInt8");
}

test "an indirect noreturn call must target Never" {
    const gpa = testing.allocator;
    const functions = try gpa.dupe(Mir, &.{
        try noreturnCaller(gpa, true, FunctionId.at(1), Harness.nullary_callable),
        try pointerTarget(gpa, Harness.nullary_callable, null),
    });
    var h = try Harness.init(gpa, functions);
    defer h.deinit();

    const checked = try h.run();
    try testing.expect(!checked.ok);
    try expectSaid(checked.said, "indirect noreturn call targets a signature returning UInt8");
}

test "a Never-returning function cannot return normally" {
    const gpa = testing.allocator;
    var b = Builder.init(gpa);
    defer b.deinit();
    b.signature = Harness.never_callable;
    b.return_type = .never;
    const entry = try b.addBlock();
    const result = try b.addInst(entry, .{ .tag = .constant, .ty = .u8, .span = Span.empty, .data = .{ .constant = 0 } });
    _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = result } });
    var h = try Harness.init(gpa, try oneFunction(gpa, try b.finish(entry, .from(0))));
    defer h.deinit();

    const checked = try h.run();
    try testing.expect(!checked.ok);
    try expectSaid(checked.said, "Never-returning function returns normally");
}

test "noreturn calls carry no result role" {
    const gpa = testing.allocator;
    for ([_]bool{ false, true }) |indirect| {
        var caller = try noreturnCaller(gpa, indirect, FunctionId.at(1), Harness.never_callable);
        const terminator = caller.terminatorOf(caller.entry);
        caller.insts.items(.result_role)[terminator.index()] = .value;
        const functions = try gpa.dupe(Mir, &.{ caller, try neverTarget(gpa) });
        var h = try Harness.init(gpa, functions);
        defer h.deinit();

        const checked = try h.run();
        try testing.expect(!checked.ok);
        try expectSaid(checked.said, "noreturn call produces none but is marked as value");
    }
}

fn trapFunction(gpa: std.mem.Allocator, kind: mir_mod.TrapKind, message_type: ?TypeId, message_elsewhere: bool) !Mir {
    var b = Builder.init(gpa);
    defer b.deinit();
    b.signature = Harness.nullary_callable;
    b.return_type = .u8;
    const entry = try b.addBlock();
    const message_block = if (message_elsewhere) try b.addBlock() else entry;
    const message = if (message_type) |ty| blk: {
        if (ty == Harness.big) {
            const local = try b.addLocal(ty, .value);
            break :blk try b.addInst(message_block, .{
                .tag = .addr_of,
                .result_role = .managed_address,
                .ty = ty,
                .span = Span.empty,
                .data = .{ .local = local },
            });
        }
        break :blk try b.addInst(message_block, .{
            .tag = .constant,
            .ty = ty,
            .span = Span.empty,
            .data = .{ .constant = 0 },
        });
    } else InstId.none;
    if (message_elsewhere) {
        _ = try b.setTerminator(message_block, .{
            .tag = .trap,
            .ty = .unit,
            .span = Span.empty,
            .data = .{ .trap = .{ .kind = .overflow } },
        });
    }
    _ = try b.setTerminator(entry, .{
        .tag = .trap,
        .ty = .unit,
        .span = Span.empty,
        .data = .{ .trap = .{ .kind = kind, .message = message } },
    });
    return b.finish(entry, .from(0));
}

test "a panic trap requires a message" {
    const gpa = testing.allocator;
    var h = try Harness.init(gpa, try oneFunction(gpa, try trapFunction(gpa, .panic, null, false)));
    defer h.deinit();

    const checked = try h.run();
    try testing.expect(!checked.ok);
    try expectSaid(checked.said, "panic trap carries no message");
}

test "a panic trap requires the canonical Str message type" {
    const gpa = testing.allocator;
    var h = try Harness.init(gpa, try oneFunction(gpa, try trapFunction(gpa, .panic, .u8, false)));
    defer h.deinit();

    const checked = try h.run();
    try testing.expect(!checked.ok);
    try expectSaid(checked.said, "panic message is not the module's canonical Str value");
}

test "a panic message must dominate its trap" {
    const gpa = testing.allocator;
    var h = try Harness.init(gpa, try oneFunction(gpa, try trapFunction(gpa, .panic, Harness.big, true)));
    defer h.deinit();

    const checked = try h.run();
    try testing.expect(!checked.ok);
    try expectSaid(checked.said, "panic message does not dominate its trap");
}

test "a non-panic trap cannot carry a message" {
    const gpa = testing.allocator;
    var h = try Harness.init(gpa, try oneFunction(gpa, try trapFunction(gpa, .overflow, .u8, false)));
    defer h.deinit();

    const checked = try h.run();
    try testing.expect(!checked.ok);
    try expectSaid(checked.said, "non-panic trap carries a message");
}

/// A panic carrying a valid message and a location of `location_type`, held
/// in a slot; `location_elsewhere` takes the location's address in a block
/// that does not reach the trap.
fn locatedTrapFunction(gpa: std.mem.Allocator, kind: mir_mod.TrapKind, location_type: TypeId, location_elsewhere: bool) !Mir {
    var b = Builder.init(gpa);
    defer b.deinit();
    b.signature = Harness.nullary_callable;
    b.return_type = .u8;
    const entry = try b.addBlock();
    const location_block = if (location_elsewhere) try b.addBlock() else entry;
    const message = if (kind == .panic) try b.addInst(entry, .{
        .tag = .addr_of,
        .result_role = .managed_address,
        .ty = Harness.big,
        .span = Span.empty,
        .data = .{ .local = try b.addLocal(Harness.big, .value) },
    }) else InstId.none;
    const location = try b.addInst(location_block, .{
        .tag = .addr_of,
        .result_role = .managed_address,
        .ty = location_type,
        .span = Span.empty,
        .data = .{ .local = try b.addLocal(location_type, .value) },
    });
    if (location_elsewhere) {
        _ = try b.setTerminator(location_block, .{
            .tag = .trap,
            .ty = .unit,
            .span = Span.empty,
            .data = .{ .trap = .{ .kind = .overflow } },
        });
    }
    _ = try b.setTerminator(entry, .{
        .tag = .trap,
        .ty = .unit,
        .span = Span.empty,
        .data = .{ .trap = .{ .kind = kind, .message = message, .location = location } },
    });
    return b.finish(entry, .from(0));
}

test "a panic trap may carry the module's canonical Location" {
    const gpa = testing.allocator;
    var h = try Harness.init(gpa, try oneFunction(gpa, try locatedTrapFunction(gpa, .panic, Harness.big, false)));
    defer h.deinit();

    const checked = try h.run();
    try testing.expect(checked.ok);
}

test "a panic location must be the module's canonical Location value" {
    const gpa = testing.allocator;
    var h = try Harness.init(gpa, try oneFunction(gpa, try locatedTrapFunction(gpa, .panic, .u64, false)));
    defer h.deinit();

    const checked = try h.run();
    try testing.expect(!checked.ok);
    try expectSaid(checked.said, "panic location is not the module's canonical Location value");
}

test "a panic location must dominate its trap" {
    const gpa = testing.allocator;
    var h = try Harness.init(gpa, try oneFunction(gpa, try locatedTrapFunction(gpa, .panic, Harness.big, true)));
    defer h.deinit();

    const checked = try h.run();
    try testing.expect(!checked.ok);
    try expectSaid(checked.said, "panic location does not dominate its trap");
}

test "a non-panic trap cannot carry a location" {
    const gpa = testing.allocator;
    var h = try Harness.init(gpa, try oneFunction(gpa, try locatedTrapFunction(gpa, .overflow, Harness.big, false)));
    defer h.deinit();

    const checked = try h.run();
    try testing.expect(!checked.ok);
    try expectSaid(checked.said, "non-panic trap carries a message");
}

test "a source site produces an integer" {
    const gpa = testing.allocator;
    var b = Builder.init(gpa);
    defer b.deinit();
    b.signature = Harness.nullary_callable;
    b.return_type = .u8;
    const entry = try b.addBlock();
    _ = try b.addInst(entry, .{ .tag = .source_site, .ty = .bool_, .span = Span.empty, .data = .{ .site = .line } });
    _ = try b.setTerminator(entry, .{ .tag = .trap, .ty = .unit, .span = Span.empty, .data = .{ .trap = .{ .kind = .overflow } } });
    var h = try Harness.init(gpa, try oneFunction(gpa, try b.finish(entry, .from(0))));
    defer h.deinit();

    const checked = try h.run();
    try testing.expect(!checked.ok);
    try expectSaid(checked.said, "source_site produces no integer");
}

fn pointerOperationCaller(gpa: std.mem.Allocator, tag: mir_mod.Inst.Tag) !Mir {
    var b = Builder.init(gpa);
    defer b.deinit();
    b.signature = Harness.nullary_callable;
    b.return_type = .u8;
    const entry = try b.addBlock();
    const pointer = try b.addFunctionAddr(entry, Harness.nullary_callable, Span.empty, FunctionId.at(1));
    const operated = switch (tag.payload()) {
        .unary => try b.addInst(entry, .{
            .tag = tag,
            .ty = Harness.nullary_callable,
            .span = Span.empty,
            .data = .{ .unary = pointer },
        }),
        .binary => try b.addInst(entry, .{
            .tag = tag,
            .ty = switch (tag) {
                .cmp_eq, .cmp_ne, .cmp_lt, .cmp_le, .cmp_gt, .cmp_ge => .bool_,
                else => Harness.nullary_callable,
            },
            .span = Span.empty,
            .data = .{ .binary = .{ .lhs = pointer, .rhs = pointer } },
        }),
        else => unreachable,
    };
    const result = switch (tag) {
        .cmp_eq, .cmp_ne, .cmp_lt, .cmp_le, .cmp_gt, .cmp_ge => try b.addInst(entry, .{
            .tag = .constant,
            .ty = .u8,
            .span = Span.empty,
            .data = .{ .constant = 0 },
        }),
        else => try b.addIndirectCall(entry, .value, .u8, Span.empty, operated, &.{}),
    };
    _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = result } });
    return b.finish(entry, .from(0));
}

fn expectPointerOperationsRejected(tags: []const mir_mod.Inst.Tag, message: []const u8) !void {
    const gpa = testing.allocator;
    for (tags) |tag| {
        const functions = try gpa.dupe(Mir, &.{
            try pointerOperationCaller(gpa, tag),
            try pointerTarget(gpa, Harness.nullary_callable, null),
        });
        var h = try Harness.init(gpa, functions);
        defer h.deinit();

        const result = try h.run();
        try testing.expect(!result.ok);
        try expectSaid(result.said, message);
    }
}

fn expectSaid(said: []const Harness.Diagnostic, needle: []const u8) !void {
    for (said) |d| {
        if (std.mem.indexOf(u8, d.message, needle) != null) return;
    }
    for (said) |d| std.debug.print("said: {s}\n", .{d.message});
    return error.NotReported;
}

fn checkedRawLoad(gpa: std.mem.Allocator, late_end: bool, load_value: bool, wrong_length: bool) !Mir {
    var b = Builder.init(gpa);
    defer b.deinit();
    b.return_type = .u8;
    const entry = try b.addBlock();
    const base = try b.addInst(entry, .{ .tag = .constant, .ty = .u64, .span = Span.empty, .data = .{ .constant = 1024 } });
    const offset = try b.addInst(entry, .{ .tag = .constant, .ty = .u64, .span = Span.empty, .data = .{ .constant = 0 } });
    const width = try b.addInst(entry, .{ .tag = .constant, .ty = .u64, .span = Span.empty, .data = .{ .constant = 1 } });
    const end = try b.addInst(entry, .{ .tag = .add, .ty = .u64, .span = Span.empty, .data = .{ .binary = .{ .lhs = offset, .rhs = width } } });
    const overflow = try b.addInst(entry, .{ .tag = .check, .ty = .u64, .span = Span.empty, .data = .{ .check = .{ .value = end, .kind = .overflow } } });
    const len = try b.addInst(entry, .{ .tag = .constant, .ty = .u64, .span = Span.empty, .data = .{ .constant = 8 } });
    const other_len = if (wrong_length)
        try b.addInst(entry, .{ .tag = .constant, .ty = .u64, .span = Span.empty, .data = .{ .constant = 16 } })
    else
        len;
    const fits = try b.addInst(entry, .{ .tag = .cmp_le, .ty = .bool_, .span = Span.empty, .data = .{ .binary = .{ .lhs = end, .rhs = other_len } } });
    const bounds = try b.addInst(entry, .{ .tag = .check, .ty = .bool_, .span = Span.empty, .data = .{ .check = .{ .value = fits, .kind = .index_out_of_bounds } } });
    const address = try b.addInst(entry, .{ .tag = .add, .ty = .u64, .span = Span.empty, .data = .{ .binary = .{ .lhs = base, .rhs = offset } } });
    const load = try b.addRawAccess(entry, .load_raw, .u8, Span.empty, .{
        .address = address,
        .length = len,
        .value = if (load_value) base else .none,
        .overflow_check = overflow,
        .bounds_check = bounds,
    });
    _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = load } });

    const function = try b.finish(entry, .from(0));
    if (late_end) std.mem.swap(InstId, &@constCast(function.block_insts)[end.index()], &@constCast(function.block_insts)[overflow.index()]);
    return function;
}

test "a well formed function verifies" {
    const gpa = testing.allocator;

    var b = Builder.init(gpa);
    defer b.deinit();
    b.return_type = .u8;
    const slot = try b.addLocal(.u8, .value);
    const entry = try b.addBlock();
    const k = try b.addInst(entry, .{ .tag = .constant, .ty = .u8, .span = Span.empty, .data = .{ .constant = 3 } });
    _ = try b.addInst(entry, .{ .tag = .store, .ty = .u8, .span = Span.empty, .data = .{ .store = .{ .local = slot, .value = k } } });
    const v = try b.addInst(entry, .{ .tag = .load, .ty = .u8, .span = Span.empty, .data = .{ .local = slot } });
    _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = v } });

    const functions = try gpa.alloc(Mir, 1);
    functions[0] = try b.finish(entry, .from(0));
    var h = try Harness.init(gpa, functions);
    defer h.deinit();

    const got = try h.run();
    try testing.expect(got.ok);
    try testing.expectEqual(@as(usize, 0), got.said.len);
}

test "a function address names an existing function" {
    const gpa = testing.allocator;
    const caller = try indirectCaller(gpa, Harness.callable, FunctionId.at(9), &.{}, .u8, .value);
    var h = try Harness.init(gpa, try oneFunction(gpa, caller));
    defer h.deinit();

    const result = try h.run();
    try testing.expect(!result.ok);
    try expectSaid(result.said, "names function 9");
}

test "a function address produces a code pointer" {
    const gpa = testing.allocator;
    var b = Builder.init(gpa);
    defer b.deinit();
    b.signature = Harness.nullary_callable;
    b.return_type = .u8;
    const entry = try b.addBlock();
    _ = try b.addFunctionAddr(entry, .u8, Span.empty, FunctionId.at(1));
    const result = try b.addInst(entry, .{ .tag = .constant, .ty = .u8, .span = Span.empty, .data = .{ .constant = 0 } });
    _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = result } });
    const functions = try gpa.dupe(Mir, &.{ try b.finish(entry, .from(0)), try pointerTarget(gpa, Harness.callable, .{ .ty = .u8, .role = .value }) });
    var h = try Harness.init(gpa, functions);
    defer h.deinit();

    const checked = try h.run();
    try testing.expect(!checked.ok);
    try expectSaid(checked.said, "does not produce a code pointer");
}

test "an ordinary callable cannot point directly at a native entry" {
    const gpa = testing.allocator;
    const functions = try gpa.dupe(Mir, &.{
        try indirectCaller(gpa, Harness.nullary_callable, FunctionId.at(1), &.{}, .u8, .value),
        try pointerTarget(gpa, Harness.nullary_callable, null),
    });
    var h = try Harness.init(gpa, functions);
    defer h.deinit();
    @constCast(h.module.external)[1] = true;
    const checked = try h.run();
    try testing.expect(!checked.ok);
    try expectSaid(checked.said, "ordinary callable names an external function");
}

test "a function address has the target signature" {
    const gpa = testing.allocator;
    const functions = try gpa.dupe(Mir, &.{
        try indirectCaller(gpa, Harness.callable, FunctionId.at(1), &.{}, .u8, .value),
        try pointerTarget(gpa, Harness.other_callable, .{ .ty = .u16, .role = .value }),
    });
    var h = try Harness.init(gpa, functions);
    defer h.deinit();

    const result = try h.run();
    try testing.expect(!result.ok);
    try expectSaid(result.said, "signature differs from function 1");
}

test "a function address accepts contextual callable labels" {
    const gpa = testing.allocator;
    var builder = Builder.init(gpa);
    defer builder.deinit();
    builder.signature = Harness.nullary_callable;
    builder.return_type = .u8;
    const entry = try builder.addBlock();
    _ = try builder.addFunctionAddr(entry, Harness.callable, Span.empty, FunctionId.at(1));
    const result = try builder.addInst(entry, .{ .tag = .constant, .ty = .u8, .span = Span.empty, .data = .{ .constant = 0 } });
    _ = try builder.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = result } });
    const functions = try gpa.dupe(Mir, &.{
        try builder.finish(entry, .from(0)),
        try pointerTarget(gpa, .poison, .{ .ty = .u8, .role = .value }),
    });
    var harness = try Harness.init(gpa, functions);
    defer harness.deinit();
    try testing.expect(Harness.callable != harness.module.functions[1].signature);
    const checked = try harness.run();
    try testing.expect(checked.ok);
}

test "a code pointer can be stored loaded and called" {
    const gpa = testing.allocator;
    var b = Builder.init(gpa);
    defer b.deinit();
    b.signature = Harness.nullary_callable;
    b.return_type = .u8;
    const source = try b.addLocal(Harness.nullary_callable, .value);
    const destination = try b.addLocal(Harness.nullary_callable, .value);
    const entry = try b.addBlock();
    const pointer = try b.addFunctionAddr(entry, Harness.nullary_callable, Span.empty, FunctionId.at(1));
    _ = try b.addInst(entry, .{
        .tag = .store,
        .ty = Harness.nullary_callable,
        .span = Span.empty,
        .data = .{ .store = .{ .local = source, .value = pointer } },
    });
    const source_address = try b.addInst(entry, .{
        .tag = .addr_of,
        .result_role = .managed_address,
        .ty = Harness.nullary_callable,
        .span = Span.empty,
        .data = .{ .local = source },
    });
    const destination_address = try b.addInst(entry, .{
        .tag = .addr_of,
        .result_role = .managed_address,
        .ty = Harness.nullary_callable,
        .span = Span.empty,
        .data = .{ .local = destination },
    });
    _ = try b.addInst(entry, .{
        .tag = .copy_value,
        .result_role = .none,
        .ty = Harness.nullary_callable,
        .span = Span.empty,
        .data = .{ .binary = .{ .lhs = destination_address, .rhs = source_address } },
    });
    const loaded = try b.addInst(entry, .{
        .tag = .load,
        .ty = Harness.nullary_callable,
        .span = Span.empty,
        .data = .{ .local = destination },
    });
    const result = try b.addIndirectCall(entry, .value, .u8, Span.empty, loaded, &.{});
    _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = result } });
    const functions = try gpa.dupe(Mir, &.{
        try b.finish(entry, .from(0)),
        try pointerTarget(gpa, Harness.nullary_callable, null),
    });
    var h = try Harness.init(gpa, functions);
    defer h.deinit();

    const checked = try h.run();
    try testing.expect(checked.ok);
    try testing.expectEqual(@as(usize, 0), checked.said.len);
}

test "a C-callable entry is passed to an extern and never called from Linea" {
    const gpa = testing.allocator;
    var b = Builder.init(gpa);
    defer b.deinit();
    b.signature = Harness.nullary_callable;
    b.return_type = .u8;
    const entry = try b.addBlock();
    const pointer = try b.addForeignFunctionAddr(entry, Harness.nullary_callable, Span.empty, FunctionId.at(1));
    const result = try b.addIndirectCall(entry, .value, .u8, Span.empty, pointer, &.{});
    _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = result } });
    const functions = try gpa.dupe(Mir, &.{
        try b.finish(entry, .from(0)),
        try pointerTarget(gpa, Harness.nullary_callable, null),
    });
    var h = try Harness.init(gpa, functions);
    defer h.deinit();

    const checked = try h.run();
    try testing.expect(!checked.ok);
    try expectSaid(checked.said, "as something other than an argument of an extern call");
}

test "a code pointer cannot be forged by a constant" {
    const gpa = testing.allocator;
    var b = Builder.init(gpa);
    defer b.deinit();
    b.signature = Harness.nullary_callable;
    b.return_type = .u8;
    const entry = try b.addBlock();
    const pointer = try b.addInst(entry, .{
        .tag = .constant,
        .ty = Harness.nullary_callable,
        .span = Span.empty,
        .data = .{ .constant = 0 },
    });
    const result = try b.addIndirectCall(entry, .value, .u8, Span.empty, pointer, &.{});
    _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = result } });
    var h = try Harness.init(gpa, try oneFunction(gpa, try b.finish(entry, .from(0))));
    defer h.deinit();

    const checked = try h.run();
    try testing.expect(!checked.ok);
    try expectSaid(checked.said, "constant cannot produce a code pointer");
}

test "a code pointer cannot be forged by a byte address" {
    const gpa = testing.allocator;
    var b = Builder.init(gpa);
    defer b.deinit();
    b.signature = Harness.nullary_callable;
    b.return_type = .u8;
    const entry = try b.addBlock();
    const pointer = try b.addInst(entry, .{
        .tag = .bytes_addr,
        .ty = Harness.nullary_callable,
        .span = Span.empty,
        .data = .{ .bytes = 0 },
    });
    const result = try b.addIndirectCall(entry, .value, .u8, Span.empty, pointer, &.{});
    _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = result } });
    var h = try Harness.init(gpa, try oneFunction(gpa, try b.finish(entry, .from(0))));
    defer h.deinit();
    const bytes = try gpa.alloc([]const u8, 1);
    bytes[0] = try gpa.dupe(u8, "bytes");
    h.module.bytes = bytes;

    const checked = try h.run();
    try testing.expect(!checked.ok);
    try expectSaid(checked.said, "bytes_addr cannot produce a code pointer");
}

test "a direct call cannot forge a code pointer result" {
    const gpa = testing.allocator;
    var b = Builder.init(gpa);
    defer b.deinit();
    b.signature = Harness.nullary_callable;
    b.return_type = .u8;
    const entry = try b.addBlock();
    const pointer = try b.addCall(
        entry,
        .value,
        Harness.nullary_callable,
        Span.empty,
        FunctionId.at(1),
        &.{},
    );
    const result = try b.addIndirectCall(entry, .value, .u8, Span.empty, pointer, &.{});
    _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = result } });
    const functions = try gpa.dupe(Mir, &.{
        try b.finish(entry, .from(0)),
        try pointerTarget(gpa, Harness.nullary_callable, null),
    });
    var h = try Harness.init(gpa, functions);
    defer h.deinit();

    const checked = try h.run();
    try testing.expect(!checked.ok);
    try expectSaid(checked.said, "call cannot produce a code pointer from its result");
}

test "a callee whose result type is out of range is refused before its call is checked" {
    const gpa = testing.allocator;
    var b = Builder.init(gpa);
    defer b.deinit();
    b.signature = Harness.nullary_callable;
    b.return_type = .u8;
    const entry = try b.addBlock();
    const result = try b.addCall(
        entry,
        .value,
        Harness.nullary_callable,
        Span.empty,
        FunctionId.at(1),
        &.{},
    );
    _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = result } });
    var target = try pointerTarget(gpa, Harness.nullary_callable, null);
    target.return_type = @enumFromInt(std.math.maxInt(u32));
    const functions = try gpa.dupe(Mir, &.{ try b.finish(entry, .from(0)), target });
    var h = try Harness.init(gpa, functions);
    defer h.deinit();

    const checked = try h.run();
    try testing.expect(!checked.ok);
    try expectSaid(checked.said, "what it returns is type");
}

test "a call reads its callee only once every function's slots are established" {
    // The caller comes first and passes an argument to a callee that claims a
    // parameter it has no slot for. The caller's argument checks read the
    // callee's slots, so the callee is refused before any body is walked.
    const gpa = testing.allocator;
    var b = Builder.init(gpa);
    defer b.deinit();
    b.signature = Harness.nullary_callable;
    b.return_type = .u8;
    const entry = try b.addBlock();
    const argument = try b.addInst(entry, .{ .tag = .constant, .ty = .u8, .span = Span.empty, .data = .{ .constant = 1 } });
    const result = try b.addCall(entry, .value, .u8, Span.empty, FunctionId.at(1), &.{argument});
    _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = result } });
    var target = try pointerTarget(gpa, Harness.callable, null);
    target.param_count = 1;
    const functions = try gpa.dupe(Mir, &.{ try b.finish(entry, .from(0)), target });
    var h = try Harness.init(gpa, functions);
    defer h.deinit();

    const checked = try h.run();
    try testing.expect(!checked.ok);
    try expectSaid(checked.said, "there are 1 parameter(s) and 0 slot(s)");
}

/// A function lending the `Big` it is given to function 1 as an observation,
/// or returning that observation where `returns` is set.
fn observesBig(gpa: std.mem.Allocator, returns: ?TypeId) !Mir {
    var b = Builder.init(gpa);
    defer b.deinit();
    b.return_type = returns orelse .u8;
    b.param_count = 1;
    const param = try b.addLocal(Harness.big, .managed_address);
    const entry = try b.addBlock();
    const a = try b.addInst(entry, .{ .tag = .load, .result_role = .managed_address, .ty = Harness.big, .span = Span.empty, .data = .{ .local = param } });
    const pointer = try b.addInst(entry, .{ .tag = .borrow, .ty = Harness.big_borrow, .span = Span.empty, .data = .{ .unary = a } });
    const result = if (returns != null) pointer else try b.addCall(entry, .value, .u8, Span.empty, FunctionId.at(1), &.{pointer});
    _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = result } });
    return b.finish(entry, .from(0));
}

test "a direct call cannot pass an observation of a different referent" {
    const gpa = testing.allocator;
    const functions = try gpa.dupe(Mir, &.{
        try observesBig(gpa, null),
        try pointerTarget(gpa, .poison, .{ .ty = Harness.pair_borrow, .role = .value }),
    });
    var h = try Harness.init(gpa, functions);
    defer h.deinit();

    const checked = try h.run();
    try testing.expect(!checked.ok);
    try expectSaid(checked.said, "passes observation argument 0 with a different referent");
}

test "a direct call passes an observation of its own referent" {
    const gpa = testing.allocator;
    const functions = try gpa.dupe(Mir, &.{
        try observesBig(gpa, null),
        try pointerTarget(gpa, .poison, .{ .ty = Harness.big_borrow, .role = .value }),
    });
    var h = try Harness.init(gpa, functions);
    defer h.deinit();

    const checked = try h.run();
    try testing.expect(checked.ok);
}

test "a return cannot change an observation's referent" {
    const gpa = testing.allocator;
    var h = try Harness.init(gpa, try oneFunction(gpa, try observesBig(gpa, Harness.pair_borrow)));
    defer h.deinit();

    const checked = try h.run();
    try testing.expect(!checked.ok);
    try expectSaid(checked.said, "returns an observation with a different referent");
}

test "a direct call result is its callee result type" {
    const gpa = testing.allocator;
    var b = Builder.init(gpa);
    defer b.deinit();
    b.signature = Harness.nullary_callable;
    b.return_type = .u8;
    const entry = try b.addBlock();
    _ = try b.addCall(entry, .value, .i64, Span.empty, FunctionId.at(1), &.{});
    const result = try b.addInst(entry, .{ .tag = .constant, .ty = .u8, .span = Span.empty, .data = .{ .constant = 0 } });
    _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = result } });
    const functions = try gpa.dupe(Mir, &.{
        try b.finish(entry, .from(0)),
        try pointerTarget(gpa, Harness.nullary_callable, null),
    });
    var h = try Harness.init(gpa, functions);
    defer h.deinit();

    const checked = try h.run();
    try testing.expect(!checked.ok);
    try expectSaid(checked.said, "call result type differs from its target");
}

test "a direct call preserves the exact code pointer signature" {
    const gpa = testing.allocator;
    var b = Builder.init(gpa);
    defer b.deinit();
    b.signature = Harness.nullary_callable;
    b.return_type = .u8;
    const entry = try b.addBlock();
    const pointer = try b.addCall(
        entry,
        .value,
        Harness.nullary_callable,
        Span.empty,
        FunctionId.at(1),
        &.{},
    );
    const result = try b.addIndirectCall(entry, .value, .u8, Span.empty, pointer, &.{});
    _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = result } });
    var target = try pointerTarget(gpa, Harness.returns_callable, null);
    target.return_type = Harness.callable;
    const functions = try gpa.dupe(Mir, &.{ try b.finish(entry, .from(0)), target });
    var h = try Harness.init(gpa, functions);
    defer h.deinit();

    const checked = try h.run();
    try testing.expect(!checked.ok);
    try expectSaid(checked.said, "call cannot change its code pointer signature");
}

test "an address of cannot relabel storage as a code pointer" {
    const gpa = testing.allocator;
    var b = Builder.init(gpa);
    defer b.deinit();
    b.signature = Harness.nullary_callable;
    b.return_type = .u8;
    const slot = try b.addLocal(.u64, .value);
    const entry = try b.addBlock();
    const address = try b.addInst(entry, .{
        .tag = .addr_of,
        .result_role = .managed_address,
        .ty = Harness.nullary_callable,
        .span = Span.empty,
        .data = .{ .local = slot },
    });
    const pointer = try b.addInst(entry, .{
        .tag = .load_indirect,
        .ty = Harness.nullary_callable,
        .span = Span.empty,
        .data = .{ .unary = address },
    });
    const result = try b.addIndirectCall(entry, .value, .u8, Span.empty, pointer, &.{});
    _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = result } });
    const functions = try gpa.dupe(Mir, &.{
        try b.finish(entry, .from(0)),
        try pointerTarget(gpa, Harness.nullary_callable, null),
    });
    var h = try Harness.init(gpa, functions);
    defer h.deinit();

    const checked = try h.run();
    try testing.expect(!checked.ok);
    try expectSaid(checked.said, "takes a code pointer address of a different slot type");
}

test "a field address cannot relabel a field as a code pointer" {
    const gpa = testing.allocator;
    var b = Builder.init(gpa);
    defer b.deinit();
    b.signature = Harness.nullary_callable;
    b.return_type = .u8;
    const slot = try b.addLocal(Harness.big, .value);
    const entry = try b.addBlock();
    const base = try b.addInst(entry, .{
        .tag = .addr_of,
        .result_role = .managed_address,
        .ty = Harness.big,
        .span = Span.empty,
        .data = .{ .local = slot },
    });
    const offset = try b.addInst(entry, .{ .tag = .constant, .ty = .u64, .span = Span.empty, .data = .{ .constant = 0 } });
    const address = try b.addInst(entry, .{
        .tag = .field_addr,
        .result_role = .managed_address,
        .ty = Harness.nullary_callable,
        .span = Span.empty,
        .data = .{ .field = .{ .base = base, .offset = offset } },
    });
    const pointer = try b.addInst(entry, .{
        .tag = .load_indirect,
        .ty = Harness.nullary_callable,
        .span = Span.empty,
        .data = .{ .unary = address },
    });
    const result = try b.addIndirectCall(entry, .value, .u8, Span.empty, pointer, &.{});
    _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = result } });
    const functions = try gpa.dupe(Mir, &.{
        try b.finish(entry, .from(0)),
        try pointerTarget(gpa, Harness.nullary_callable, null),
    });
    var h = try Harness.init(gpa, functions);
    defer h.deinit();

    const checked = try h.run();
    try testing.expect(!checked.ok);
    try expectSaid(checked.said, "takes a code pointer address of a different field type");
}

test "an indexed element address holds a code pointer only when scaled by the element's stride" {
    const cases = [_]struct { stride: i128, ty: TypeId, accepted: bool }{
        .{ .stride = 8, .ty = Harness.nullary_callable, .accepted = true },
        .{ .stride = 4, .ty = Harness.nullary_callable, .accepted = false },
        .{ .stride = 8, .ty = Harness.callable, .accepted = false },
    };
    for (cases) |case| {
        const gpa = testing.allocator;
        var b = Builder.init(gpa);
        defer b.deinit();
        b.signature = Harness.nullary_callable;
        b.return_type = .u8;
        const slot = try b.addLocal(Harness.callable_array, .value);
        const entry = try b.addBlock();
        const base = try b.addInst(entry, .{
            .tag = .addr_of,
            .result_role = .managed_address,
            .ty = Harness.callable_array,
            .span = Span.empty,
            .data = .{ .local = slot },
        });
        const index = try b.addInst(entry, .{ .tag = .constant, .ty = .u64, .span = Span.empty, .data = .{ .constant = 1 } });
        const stride = try b.addInst(entry, .{ .tag = .constant, .ty = .u64, .span = Span.empty, .data = .{ .constant = case.stride } });
        const offset = try b.addInst(entry, .{ .tag = .mul, .ty = .u64, .span = Span.empty, .data = .{ .binary = .{ .lhs = index, .rhs = stride } } });
        _ = try b.addInst(entry, .{
            .tag = .field_addr,
            .result_role = .managed_address,
            .ty = case.ty,
            .span = Span.empty,
            .data = .{ .field = .{ .base = base, .offset = offset } },
        });
        const result = try b.addInst(entry, .{ .tag = .constant, .ty = .u8, .span = Span.empty, .data = .{ .constant = 0 } });
        _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = result } });
        var h = try Harness.init(gpa, try oneFunction(gpa, try b.finish(entry, .from(0))));
        defer h.deinit();

        const checked = try h.run();
        try testing.expectEqual(case.accepted, checked.ok);
        if (!case.accepted) try expectSaid(checked.said, "takes a code pointer address of a different field type");
    }
}

test "enum field addresses preserve exact code pointer types across overlapping payloads" {
    const cases = [_]struct { offset: u32, ty: TypeId, accepted: bool }{
        .{ .offset = 8, .ty = Harness.nullary_callable, .accepted = true },
        .{ .offset = 16, .ty = Harness.callable, .accepted = true },
        .{ .offset = 16, .ty = Harness.other_callable, .accepted = true },
        .{ .offset = 24, .ty = Harness.nullary_callable, .accepted = true },
        .{ .offset = 32, .ty = Harness.other_callable, .accepted = true },
        .{ .offset = 16, .ty = Harness.nullary_callable, .accepted = false },
        .{ .offset = 8, .ty = Harness.inout_callable, .accepted = false },
        .{ .offset = 8, .ty = Harness.other_callable, .accepted = false },
        .{ .offset = 8, .ty = Harness.callable_alias, .accepted = false },
        .{ .offset = 0, .ty = Harness.nullary_callable, .accepted = false },
        .{ .offset = 9, .ty = Harness.nullary_callable, .accepted = false },
        .{ .offset = 40, .ty = Harness.nullary_callable, .accepted = false },
    };
    for (cases) |case| {
        const gpa = testing.allocator;
        var b = Builder.init(gpa);
        defer b.deinit();
        b.signature = Harness.nullary_callable;
        b.return_type = .u8;
        const slot = try b.addLocal(Harness.callback_enum, .value);
        const entry = try b.addBlock();
        const base = try b.addInst(entry, .{
            .tag = .addr_of,
            .result_role = .managed_address,
            .ty = Harness.callback_enum,
            .span = Span.empty,
            .data = .{ .local = slot },
        });
        const offset = try b.addInst(entry, .{ .tag = .constant, .ty = .u64, .span = Span.empty, .data = .{ .constant = case.offset } });
        _ = try b.addInst(entry, .{
            .tag = .field_addr,
            .result_role = .managed_address,
            .ty = case.ty,
            .span = Span.empty,
            .data = .{ .field = .{ .base = base, .offset = offset } },
        });
        const result = try b.addInst(entry, .{ .tag = .constant, .ty = .u8, .span = Span.empty, .data = .{ .constant = 0 } });
        _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = result } });
        var h = try Harness.init(gpa, try oneFunction(gpa, try b.finish(entry, .from(0))));
        defer h.deinit();

        const checked = try h.run();
        try testing.expectEqual(case.accepted, checked.ok);
        if (!case.accepted) try expectSaid(checked.said, "takes a code pointer address of a different field type");
    }
}

test "a field address cannot use a code pointer value as storage" {
    const gpa = testing.allocator;
    var b = Builder.init(gpa);
    defer b.deinit();
    b.signature = Harness.nullary_callable;
    b.return_type = .u8;
    const entry = try b.addBlock();
    const base = try b.addFunctionAddr(entry, Harness.nullary_callable, Span.empty, FunctionId.at(1));
    const offset = try b.addInst(entry, .{ .tag = .constant, .ty = .u64, .span = Span.empty, .data = .{ .constant = 0 } });
    const address = try b.addInst(entry, .{
        .tag = .field_addr,
        .result_role = .managed_address,
        .ty = Harness.nullary_callable,
        .span = Span.empty,
        .data = .{ .field = .{ .base = base, .offset = offset } },
    });
    const pointer = try b.addInst(entry, .{
        .tag = .load_indirect,
        .ty = Harness.nullary_callable,
        .span = Span.empty,
        .data = .{ .unary = address },
    });
    const result = try b.addIndirectCall(entry, .value, .u8, Span.empty, pointer, &.{});
    _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = result } });
    const functions = try gpa.dupe(Mir, &.{
        try b.finish(entry, .from(0)),
        try pointerTarget(gpa, Harness.nullary_callable, null),
    });
    var h = try Harness.init(gpa, functions);
    defer h.deinit();

    const checked = try h.run();
    try testing.expect(!checked.ok);
    try expectSaid(checked.said, "takes a code pointer field address through a non-address value");
}

test "an indirect store cannot write a code pointer through another type" {
    const gpa = testing.allocator;
    var b = Builder.init(gpa);
    defer b.deinit();
    b.signature = Harness.nullary_callable;
    b.return_type = .u8;
    const slot = try b.addLocal(.u64, .value);
    const entry = try b.addBlock();
    const address = try b.addInst(entry, .{
        .tag = .addr_of,
        .result_role = .managed_address,
        .ty = .u64,
        .span = Span.empty,
        .data = .{ .local = slot },
    });
    const pointer = try b.addFunctionAddr(entry, Harness.nullary_callable, Span.empty, FunctionId.at(1));
    _ = try b.addInst(entry, .{
        .tag = .store_indirect,
        .result_role = .none,
        .ty = Harness.nullary_callable,
        .span = Span.empty,
        .data = .{ .binary = .{ .lhs = address, .rhs = pointer } },
    });
    const result = try b.addInst(entry, .{ .tag = .constant, .ty = .u8, .span = Span.empty, .data = .{ .constant = 0 } });
    _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = result } });
    const functions = try gpa.dupe(Mir, &.{
        try b.finish(entry, .from(0)),
        try pointerTarget(gpa, Harness.nullary_callable, null),
    });
    var h = try Harness.init(gpa, functions);
    defer h.deinit();

    const checked = try h.run();
    try testing.expect(!checked.ok);
    try expectSaid(checked.said, "stores a code pointer through an address of a different type");
}

test "a memory copy cannot forge a code pointer from another type" {
    const gpa = testing.allocator;
    var b = Builder.init(gpa);
    defer b.deinit();
    b.signature = Harness.nullary_callable;
    b.return_type = .u8;
    const source = try b.addLocal(.u64, .value);
    const destination = try b.addLocal(Harness.nullary_callable, .value);
    const entry = try b.addBlock();
    const source_address = try b.addInst(entry, .{
        .tag = .addr_of,
        .result_role = .managed_address,
        .ty = .u64,
        .span = Span.empty,
        .data = .{ .local = source },
    });
    const destination_address = try b.addInst(entry, .{
        .tag = .addr_of,
        .result_role = .managed_address,
        .ty = Harness.nullary_callable,
        .span = Span.empty,
        .data = .{ .local = destination },
    });
    _ = try b.addInst(entry, .{
        .tag = .copy_value,
        .result_role = .none,
        .ty = Harness.nullary_callable,
        .span = Span.empty,
        .data = .{ .binary = .{ .lhs = destination_address, .rhs = source_address } },
    });
    const pointer = try b.addInst(entry, .{
        .tag = .load,
        .ty = Harness.nullary_callable,
        .span = Span.empty,
        .data = .{ .local = destination },
    });
    const result = try b.addIndirectCall(entry, .value, .u8, Span.empty, pointer, &.{});
    _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = result } });
    const functions = try gpa.dupe(Mir, &.{
        try b.finish(entry, .from(0)),
        try pointerTarget(gpa, Harness.nullary_callable, null),
    });
    var h = try Harness.init(gpa, functions);
    defer h.deinit();

    const checked = try h.run();
    try testing.expect(!checked.ok);
    try expectSaid(checked.said, "copies a code pointer from an address of a different type");
}

test "a memory copy reads a code pointer from storage rather than a value" {
    const gpa = testing.allocator;
    var b = Builder.init(gpa);
    defer b.deinit();
    b.signature = Harness.nullary_callable;
    b.return_type = .u8;
    const destination = try b.addLocal(Harness.nullary_callable, .value);
    const entry = try b.addBlock();
    const source = try b.addFunctionAddr(entry, Harness.nullary_callable, Span.empty, FunctionId.at(1));
    const destination_address = try b.addInst(entry, .{
        .tag = .addr_of,
        .result_role = .managed_address,
        .ty = Harness.nullary_callable,
        .span = Span.empty,
        .data = .{ .local = destination },
    });
    _ = try b.addInst(entry, .{
        .tag = .copy_value,
        .result_role = .none,
        .ty = Harness.nullary_callable,
        .span = Span.empty,
        .data = .{ .binary = .{ .lhs = destination_address, .rhs = source } },
    });
    const pointer = try b.addInst(entry, .{
        .tag = .load,
        .ty = Harness.nullary_callable,
        .span = Span.empty,
        .data = .{ .local = destination },
    });
    const result = try b.addIndirectCall(entry, .value, .u8, Span.empty, pointer, &.{});
    _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = result } });
    const functions = try gpa.dupe(Mir, &.{
        try b.finish(entry, .from(0)),
        try pointerTarget(gpa, Harness.nullary_callable, null),
    });
    var h = try Harness.init(gpa, functions);
    defer h.deinit();

    const checked = try h.run();
    try testing.expect(!checked.ok);
    try expectSaid(checked.said, "copies a code pointer from a non-address value");
}

test "a direct call cannot pass a different code pointer signature" {
    const gpa = testing.allocator;
    var b = Builder.init(gpa);
    defer b.deinit();
    b.signature = Harness.nullary_callable;
    b.return_type = .u8;
    const entry = try b.addBlock();
    const pointer = try b.addFunctionAddr(entry, Harness.nullary_callable, Span.empty, FunctionId.at(2));
    const result = try b.addCall(entry, .value, .u8, Span.empty, FunctionId.at(1), &.{pointer});
    _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = result } });
    const functions = try gpa.dupe(Mir, &.{
        try b.finish(entry, .from(0)),
        try pointerTarget(gpa, Harness.takes_callable, .{ .ty = Harness.callable, .role = .value }),
        try pointerTarget(gpa, Harness.nullary_callable, null),
    });
    var h = try Harness.init(gpa, functions);
    defer h.deinit();

    const checked = try h.run();
    try testing.expect(!checked.ok);
    try expectSaid(checked.said, "passes code pointer argument 0 with a different signature");
}

test "an indirect call cannot pass a different code pointer signature" {
    const gpa = testing.allocator;
    var b = Builder.init(gpa);
    defer b.deinit();
    b.signature = Harness.nullary_callable;
    b.return_type = .u8;
    const entry = try b.addBlock();
    const callee = try b.addFunctionAddr(entry, Harness.takes_callable, Span.empty, FunctionId.at(1));
    const pointer = try b.addFunctionAddr(entry, Harness.nullary_callable, Span.empty, FunctionId.at(2));
    const result = try b.addIndirectCall(entry, .value, .u8, Span.empty, callee, &.{pointer});
    _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = result } });
    const functions = try gpa.dupe(Mir, &.{
        try b.finish(entry, .from(0)),
        try pointerTarget(gpa, Harness.takes_callable, .{ .ty = Harness.callable, .role = .value }),
        try pointerTarget(gpa, Harness.nullary_callable, null),
    });
    var h = try Harness.init(gpa, functions);
    defer h.deinit();

    const checked = try h.run();
    try testing.expect(!checked.ok);
    try expectSaid(checked.said, "passes code pointer argument 0 with a different signature");
}

test "a return cannot change a code pointer signature" {
    const gpa = testing.allocator;
    var b = Builder.init(gpa);
    defer b.deinit();
    b.signature = Harness.returns_callable;
    b.return_type = Harness.callable;
    const entry = try b.addBlock();
    const pointer = try b.addFunctionAddr(entry, Harness.nullary_callable, Span.empty, FunctionId.at(1));
    _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = pointer } });
    const functions = try gpa.dupe(Mir, &.{
        try b.finish(entry, .from(0)),
        try pointerTarget(gpa, Harness.nullary_callable, null),
    });
    var h = try Harness.init(gpa, functions);
    defer h.deinit();

    const checked = try h.run();
    try testing.expect(!checked.ok);
    try expectSaid(checked.said, "returns a code pointer with a different signature");
}

test "binary arithmetic cannot operate on code pointers" {
    try expectPointerOperationsRejected(&.{ .add, .sub, .mul }, "cannot apply arithmetic to a code pointer");
}

test "division and remainder cannot operate on code pointers" {
    try expectPointerOperationsRejected(&.{ .div, .rem }, "cannot apply arithmetic to a code pointer");
}

test "negation cannot operate on a code pointer" {
    try expectPointerOperationsRejected(&.{.neg}, "cannot apply arithmetic to a code pointer");
}

test "callable equality is not a code pointer operation" {
    try expectPointerOperationsRejected(&.{ .cmp_eq, .cmp_ne }, "cannot compare code pointers");
}

test "code pointers cannot be ordered" {
    try expectPointerOperationsRejected(&.{ .cmp_lt, .cmp_le, .cmp_gt, .cmp_ge }, "cannot compare code pointers");
}

test "a function signature cannot outrun its parameter slots" {
    const gpa = testing.allocator;
    var function = try pointerTarget(gpa, Harness.callable, null);
    function.param_count = 1;
    var h = try Harness.init(gpa, try oneFunction(gpa, function));
    defer h.deinit();

    const result = try h.run();
    try testing.expect(!result.ok);
    try expectSaid(result.said, "there are 1 parameter(s) and 0 slot(s)");
}

test "a function signature result is the body result type" {
    const gpa = testing.allocator;
    var function = try pointerTarget(gpa, Harness.nullary_callable, null);
    function.return_type = .u16;
    const functions = try gpa.dupe(Mir, &.{
        try pointerTarget(gpa, Harness.nullary_callable, null),
        function,
    });
    var h = try Harness.init(gpa, functions);
    defer h.deinit();

    const result = try h.run();
    try testing.expect(!result.ok);
    try expectSaid(result.said, "signature result type differs from its body");
}

test "a function signature managed parameter is the body parameter type" {
    const gpa = testing.allocator;
    const function = try pointerTarget(gpa, Harness.inout_callable, .{ .ty = .u16, .role = .managed_address });
    var h = try Harness.init(gpa, try oneFunction(gpa, function));
    defer h.deinit();

    const result = try h.run();
    try testing.expect(!result.ok);
    try expectSaid(result.said, "signature parameter 0 type differs from its slot");
}

test "an indirect call requires a code pointer callee" {
    const gpa = testing.allocator;
    var b = Builder.init(gpa);
    defer b.deinit();
    b.signature = Harness.nullary_callable;
    b.return_type = .u8;
    const entry = try b.addBlock();
    const callee = try b.addInst(entry, .{ .tag = .constant, .ty = .u8, .span = Span.empty, .data = .{ .constant = 0 } });
    const call = try b.addIndirectCall(entry, .value, .u8, Span.empty, callee, &.{});
    _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = call } });
    var h = try Harness.init(gpa, try oneFunction(gpa, try b.finish(entry, .from(0))));
    defer h.deinit();

    const result = try h.run();
    try testing.expect(!result.ok);
    try expectSaid(result.said, "callee is not a code pointer");
}

test "an indirect call requires a structural callable type" {
    const gpa = testing.allocator;
    var b = Builder.init(gpa);
    defer b.deinit();
    b.signature = Harness.nullary_callable;
    b.return_type = .u8;
    const slot = try b.addLocal(Harness.callable_alias, .value);
    const entry = try b.addBlock();
    const callee = try b.addInst(entry, .{ .tag = .load, .ty = Harness.callable_alias, .span = Span.empty, .data = .{ .local = slot } });
    _ = try b.addIndirectCall(entry, .value, .u8, Span.empty, callee, &.{});
    const returned = try b.addInst(entry, .{ .tag = .constant, .ty = .u8, .span = Span.empty, .data = .{ .constant = 0 } });
    _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = returned } });
    var h = try Harness.init(gpa, try oneFunction(gpa, try b.finish(entry, .from(0))));
    defer h.deinit();

    const result = try h.run();
    try testing.expect(!result.ok);
    try expectSaid(result.said, "callee type is not a structural callable");
}

test "an indirect call passes the signature argument count" {
    const gpa = testing.allocator;
    const functions = try gpa.dupe(Mir, &.{
        try indirectCaller(gpa, Harness.callable, FunctionId.at(1), &.{}, .u8, .value),
        try pointerTarget(gpa, Harness.callable, .{ .ty = .u8, .role = .value }),
    });
    var h = try Harness.init(gpa, functions);
    defer h.deinit();

    const result = try h.run();
    try testing.expect(!result.ok);
    try expectSaid(result.said, "passes 0 argument(s) through a pointer taking 1");
}

test "an indirect call keeps its argument metadata in range" {
    const gpa = testing.allocator;
    const caller = try indirectCaller(gpa, Harness.nullary_callable, FunctionId.at(1), &.{}, .u8, .value);
    @constCast(caller.extra)[0] = InstId.at(1);
    const functions = try gpa.dupe(Mir, &.{
        caller,
        try pointerTarget(gpa, Harness.nullary_callable, null),
    });
    var h = try Harness.init(gpa, functions);
    defer h.deinit();

    const result = try h.run();
    try testing.expect(!result.ok);
    try expectSaid(result.said, "indirect call metadata is out of range");
}

test "an indirect call keeps its signature parameter extent in range" {
    const gpa = testing.allocator;
    const functions = try gpa.dupe(Mir, &.{
        try pointerTarget(gpa, Harness.nullary_callable, null),
        try indirectThroughParameter(gpa, Harness.callable, &.{}),
    });
    var h = try Harness.init(gpa, functions);
    defer h.deinit();
    @constCast(h.module.types.pool)[Harness.callable.index()].callable.first_param = std.math.maxInt(u32);

    const result = try h.run();
    try testing.expect(!result.ok);
    try expectSaid(result.said, "indirect call signature metadata is out of range");
}

test "an indirect call keeps its signature result type in range" {
    const gpa = testing.allocator;
    const functions = try gpa.dupe(Mir, &.{
        try pointerTarget(gpa, Harness.nullary_callable, null),
        try indirectThroughParameter(gpa, Harness.callable, &.{}),
    });
    var h = try Harness.init(gpa, functions);
    defer h.deinit();
    @constCast(h.module.types.pool)[Harness.callable.index()].callable.result = @enumFromInt(std.math.maxInt(u32));

    const result = try h.run();
    try testing.expect(!result.ok);
    try expectSaid(result.said, "indirect call signature result is out of range");
}

test "an indirect call keeps its signature parameter type in range" {
    const gpa = testing.allocator;
    const functions = try gpa.dupe(Mir, &.{
        try pointerTarget(gpa, Harness.nullary_callable, null),
        try indirectThroughParameter(gpa, Harness.callable, &.{InstId.at(0)}),
    });
    var h = try Harness.init(gpa, functions);
    defer h.deinit();
    @constCast(h.module.types.callable_params)[0].ty = @enumFromInt(std.math.maxInt(u32));

    const result = try h.run();
    try testing.expect(!result.ok);
    try expectSaid(result.said, "indirect call signature parameter type is out of range");
}

test "an indirect call with the wrong arity does not traverse parameter types" {
    const gpa = testing.allocator;
    const functions = try gpa.dupe(Mir, &.{
        try pointerTarget(gpa, Harness.nullary_callable, null),
        try indirectThroughParameter(gpa, Harness.callable, &.{}),
    });
    var h = try Harness.init(gpa, functions);
    defer h.deinit();
    @constCast(h.module.types.callable_params)[0].ty = @enumFromInt(std.math.maxInt(u32));

    const result = try h.run();
    try testing.expect(!result.ok);
    try expectSaid(result.said, "passes 0 argument(s) through a pointer taking 1");
}

test "an indirect call follows the parameter convention" {
    const gpa = testing.allocator;
    var caller = Builder.init(gpa);
    defer caller.deinit();
    caller.signature = Harness.nullary_callable;
    caller.return_type = .u8;
    const entry = try caller.addBlock();
    const callee = try caller.addFunctionAddr(entry, Harness.inout_callable, Span.empty, FunctionId.at(1));
    const value = try caller.addInst(entry, .{ .tag = .constant, .ty = .u8, .span = Span.empty, .data = .{ .constant = 1 } });
    const call = try caller.addIndirectCall(entry, .value, .u8, Span.empty, callee, &.{value});
    _ = try caller.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = call } });
    const functions = try gpa.dupe(Mir, &.{
        try caller.finish(entry, .from(0)),
        try pointerTarget(gpa, Harness.inout_callable, .{ .ty = .u8, .role = .managed_address }),
    });
    var h = try Harness.init(gpa, functions);
    defer h.deinit();

    const result = try h.run();
    try testing.expect(!result.ok);
    try expectSaid(result.said, "passes a value to inout argument 0");
}

test "an indirect call follows the parameter representation" {
    const gpa = testing.allocator;
    var caller = Builder.init(gpa);
    defer caller.deinit();
    caller.signature = Harness.nullary_callable;
    caller.return_type = .u8;
    const entry = try caller.addBlock();
    const callee = try caller.addFunctionAddr(entry, Harness.callable, Span.empty, FunctionId.at(1));
    const value = try caller.addInst(entry, .{ .tag = .constant, .ty = .f64, .span = Span.empty, .data = .{ .constant = 0 } });
    const call = try caller.addIndirectCall(entry, .value, .u8, Span.empty, callee, &.{value});
    _ = try caller.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = call } });
    const functions = try gpa.dupe(Mir, &.{
        try caller.finish(entry, .from(0)),
        try pointerTarget(gpa, Harness.callable, .{ .ty = .u8, .role = .value }),
    });
    var h = try Harness.init(gpa, functions);
    defer h.deinit();

    const result = try h.run();
    try testing.expect(!result.ok);
    try expectSaid(result.said, "argument 0 has the wrong computation representation");
}

test "an indirect call follows a managed parameter type" {
    const gpa = testing.allocator;
    var caller = Builder.init(gpa);
    defer caller.deinit();
    caller.signature = Harness.nullary_callable;
    caller.return_type = .u8;
    _ = try caller.addLocal(.u16, .value);
    const entry = try caller.addBlock();
    const callee = try caller.addFunctionAddr(entry, Harness.inout_callable, Span.empty, FunctionId.at(1));
    const address = try caller.addInst(entry, .{
        .tag = .addr_of,
        .result_role = .managed_address,
        .ty = .u16,
        .span = Span.empty,
        .data = .{ .local = .at(0) },
    });
    const call = try caller.addIndirectCall(entry, .value, .u8, Span.empty, callee, &.{address});
    _ = try caller.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = call } });
    const functions = try gpa.dupe(Mir, &.{
        try caller.finish(entry, .from(0)),
        try pointerTarget(gpa, Harness.inout_callable, .{ .ty = .u8, .role = .managed_address }),
    });
    var h = try Harness.init(gpa, functions);
    defer h.deinit();

    const result = try h.run();
    try testing.expect(!result.ok);
    try expectSaid(result.said, "managed argument 0 has the wrong type");
}

test "an indirect call follows the result role" {
    const gpa = testing.allocator;
    const functions = try gpa.dupe(Mir, &.{
        try indirectCaller(gpa, Harness.callable, FunctionId.at(1), &.{InstId.at(0)}, .u8, .managed_address),
        try pointerTarget(gpa, Harness.callable, .{ .ty = .u8, .role = .value }),
    });
    var h = try Harness.init(gpa, functions);
    defer h.deinit();

    const result = try h.run();
    try testing.expect(!result.ok);
    try expectSaid(result.said, "indirect call result does not follow its signature");
}

test "an indirect call follows the result representation" {
    const gpa = testing.allocator;
    var caller = Builder.init(gpa);
    defer caller.deinit();
    caller.signature = Harness.nullary_callable;
    caller.return_type = .u8;
    const entry = try caller.addBlock();
    const callee = try caller.addFunctionAddr(entry, Harness.callable, Span.empty, FunctionId.at(1));
    const value = try caller.addInst(entry, .{ .tag = .constant, .ty = .u8, .span = Span.empty, .data = .{ .constant = 1 } });
    _ = try caller.addIndirectCall(entry, .value, .f64, Span.empty, callee, &.{value});
    const returned = try caller.addInst(entry, .{ .tag = .constant, .ty = .u8, .span = Span.empty, .data = .{ .constant = 0 } });
    _ = try caller.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = returned } });
    const functions = try gpa.dupe(Mir, &.{
        try caller.finish(entry, .from(0)),
        try pointerTarget(gpa, Harness.callable, .{ .ty = .u8, .role = .value }),
    });
    var h = try Harness.init(gpa, functions);
    defer h.deinit();

    const result = try h.run();
    try testing.expect(!result.ok);
    try expectSaid(result.said, "indirect call result has the wrong representation");
}

test "an indirect call preserves the exact code pointer result type" {
    const gpa = testing.allocator;
    var caller = Builder.init(gpa);
    defer caller.deinit();
    caller.signature = Harness.nullary_callable;
    caller.return_type = .u8;
    const caller_entry = try caller.addBlock();
    const producer_addr = try caller.addFunctionAddr(caller_entry, Harness.returns_callable, Span.empty, FunctionId.at(1));
    const relabelled = try caller.addIndirectCall(caller_entry, .value, Harness.other_callable, Span.empty, producer_addr, &.{});
    const arg = try caller.addInst(caller_entry, .{ .tag = .constant, .ty = .u16, .span = Span.empty, .data = .{ .constant = 0 } });
    const call = try caller.addIndirectCall(caller_entry, .value, .u8, Span.empty, relabelled, &.{arg});
    _ = try caller.setTerminator(caller_entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = call } });

    var producer = Builder.init(gpa);
    defer producer.deinit();
    producer.signature = Harness.returns_callable;
    producer.return_type = Harness.callable;
    const producer_entry = try producer.addBlock();
    const produced = try producer.addFunctionAddr(producer_entry, Harness.callable, Span.empty, FunctionId.at(2));
    _ = try producer.setTerminator(producer_entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = produced } });

    const functions = try gpa.dupe(Mir, &.{
        try caller.finish(caller_entry, .from(0)),
        try producer.finish(producer_entry, .from(1)),
        try pointerTarget(gpa, Harness.callable, .{ .ty = .u8, .role = .value }),
    });
    var h = try Harness.init(gpa, functions);
    defer h.deinit();

    const result = try h.run();
    try testing.expect(!result.ok);
    try expectSaid(result.said, "indirect call result has the wrong representation");
}

test "a non-capturing generated body has no environment parameter" {
    const gpa = testing.allocator;
    var function = try pointerTarget(gpa, Harness.nullary_callable, .{ .ty = .u8, .role = .value });
    function.param_count = 1;
    var h = try Harness.init(gpa, try oneFunction(gpa, function));
    defer h.deinit();

    const result = try h.run();
    try testing.expect(!result.ok);
    try expectSaid(result.said, "signature declares 0 parameter(s), but its body has 1");
}

test "a value result cannot carry an indirect computation representation" {
    const gpa = testing.allocator;

    var b = Builder.init(gpa);
    defer b.deinit();
    b.return_type = .u8;
    const entry = try b.addBlock();
    _ = try b.addInst(entry, .{ .tag = .constant, .ty = Harness.big, .span = Span.empty, .data = .{ .constant = 0 } });
    const zero = try b.addInst(entry, .{ .tag = .constant, .ty = .u8, .span = Span.empty, .data = .{ .constant = 0 } });
    _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = zero } });

    var h = try Harness.init(gpa, try oneFunction(gpa, try b.finish(entry, .from(0))));
    defer h.deinit();

    const got = try h.run();
    try testing.expect(!got.ok);
    try expectSaid(got.said, "has an indirect computation representation");
}

test "a check accepts only the computation its trap kind handles" {
    const gpa = testing.allocator;

    var b = Builder.init(gpa);
    defer b.deinit();
    b.return_type = .u8;
    const entry = try b.addBlock();
    const float = try b.addInst(entry, .{ .tag = .constant, .ty = .f64, .span = Span.empty, .data = .{ .constant = 0 } });
    _ = try b.addInst(entry, .{
        .tag = .check,
        .ty = .f64,
        .span = Span.empty,
        .data = .{ .check = .{ .value = float, .kind = .overflow } },
    });
    const zero = try b.addInst(entry, .{ .tag = .constant, .ty = .u8, .span = Span.empty, .data = .{ .constant = 0 } });
    _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = zero } });

    var h = try Harness.init(gpa, try oneFunction(gpa, try b.finish(entry, .from(0))));
    defer h.deinit();

    const got = try h.run();
    try testing.expect(!got.ok);
    try expectSaid(got.said, "checks a non-integer value for overflow");
}

test "an uncovered arithmetic type is reported before representation lookup" {
    const gpa = testing.allocator;

    var b = Builder.init(gpa);
    defer b.deinit();
    b.return_type = .u8;
    const entry = try b.addBlock();
    const lhs = try b.addInst(entry, .{ .tag = .constant, .ty = .u8, .span = Span.empty, .data = .{ .constant = 1 } });
    const rhs = try b.addInst(entry, .{ .tag = .constant, .ty = .u8, .span = Span.empty, .data = .{ .constant = 2 } });
    _ = try b.addInst(entry, .{
        .tag = .add,
        .ty = TypeId.at(TypeId.builtins.len + 40),
        .span = Span.empty,
        .data = .{ .binary = .{ .lhs = lhs, .rhs = rhs } },
    });
    const zero = try b.addInst(entry, .{ .tag = .constant, .ty = .u8, .span = Span.empty, .data = .{ .constant = 0 } });
    _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = zero } });

    var h = try Harness.init(gpa, try oneFunction(gpa, try b.finish(entry, .from(0))));
    defer h.deinit();

    const got = try h.run();
    try testing.expect(!got.ok);
    try expectSaid(got.said, "produces type");
}

test "a comparison result must have Boolean computation representation" {
    const gpa = testing.allocator;

    var b = Builder.init(gpa);
    defer b.deinit();
    b.return_type = .u8;
    const entry = try b.addBlock();
    const lhs = try b.addInst(entry, .{ .tag = .constant, .ty = .u8, .span = Span.empty, .data = .{ .constant = 1 } });
    const rhs = try b.addInst(entry, .{ .tag = .constant, .ty = .u8, .span = Span.empty, .data = .{ .constant = 2 } });
    const comparison = try b.addInst(entry, .{
        .tag = .cmp_lt,
        .ty = .u8,
        .span = Span.empty,
        .data = .{ .binary = .{ .lhs = lhs, .rhs = rhs } },
    });
    _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = comparison } });

    var h = try Harness.init(gpa, try oneFunction(gpa, try b.finish(entry, .from(0))));
    defer h.deinit();

    const got = try h.run();
    try testing.expect(!got.ok);
    try expectSaid(got.said, "comparison does not produce Boolean computation");
}

test "integer arithmetic operands retain exact signedness" {
    const gpa = testing.allocator;

    var b = Builder.init(gpa);
    defer b.deinit();
    b.return_type = .i8;
    const entry = try b.addBlock();
    const lhs = try b.addInst(entry, .{ .tag = .constant, .ty = .i8, .span = Span.empty, .data = .{ .constant = 1 } });
    const rhs = try b.addInst(entry, .{ .tag = .constant, .ty = .u8, .span = Span.empty, .data = .{ .constant = 2 } });
    const sum = try b.addInst(entry, .{ .tag = .add, .ty = .i8, .span = Span.empty, .data = .{ .binary = .{ .lhs = lhs, .rhs = rhs } } });
    _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = sum } });

    var h = try Harness.init(gpa, try oneFunction(gpa, try b.finish(entry, .from(0))));
    defer h.deinit();

    const got = try h.run();
    try testing.expect(!got.ok);
    try expectSaid(got.said, "mixes computation representations");
}

test "comparison operands retain exact signedness" {
    const gpa = testing.allocator;

    var b = Builder.init(gpa);
    defer b.deinit();
    b.return_type = .bool_;
    const entry = try b.addBlock();
    const lhs = try b.addInst(entry, .{ .tag = .constant, .ty = .i8, .span = Span.empty, .data = .{ .constant = 1 } });
    const rhs = try b.addInst(entry, .{ .tag = .constant, .ty = .u8, .span = Span.empty, .data = .{ .constant = 2 } });
    const comparison = try b.addInst(entry, .{ .tag = .cmp_lt, .ty = .bool_, .span = Span.empty, .data = .{ .binary = .{ .lhs = lhs, .rhs = rhs } } });
    _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = comparison } });

    var h = try Harness.init(gpa, try oneFunction(gpa, try b.finish(entry, .from(0))));
    defer h.deinit();

    const got = try h.run();
    try testing.expect(!got.ok);
    try expectSaid(got.said, "compares across computation representations");
}

test "an indirect return address denotes the declared return type" {
    const gpa = testing.allocator;

    var b = Builder.init(gpa);
    defer b.deinit();
    b.return_type = Harness.big;
    const slot = try b.addLocal(.u8, .value);
    const entry = try b.addBlock();
    const address = try b.addInst(entry, .{ .tag = .addr_of, .result_role = .managed_address, .ty = .u8, .span = Span.empty, .data = .{ .local = slot } });
    _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = address } });

    var h = try Harness.init(gpa, try behindTheEntry(gpa, try b.finish(entry, .from(0))));
    defer h.deinit();

    const got = try h.run();
    try testing.expect(!got.ok);
    try expectSaid(got.said, "returns an address of the wrong type");
}

test "a managed argument address denotes the parameter type" {
    const gpa = testing.allocator;

    var callee = Builder.init(gpa);
    defer callee.deinit();
    callee.return_type = .u8;
    callee.param_count = 1;
    _ = try callee.addLocal(.u8, .managed_address);
    const cb = try callee.addBlock();
    const zero = try callee.addInst(cb, .{ .tag = .constant, .ty = .u8, .span = Span.empty, .data = .{ .constant = 0 } });
    _ = try callee.setTerminator(cb, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = zero } });

    var caller = Builder.init(gpa);
    defer caller.deinit();
    caller.return_type = .u8;
    const slot = try caller.addLocal(.u64, .value);
    const eb = try caller.addBlock();
    const address = try caller.addInst(eb, .{ .tag = .addr_of, .result_role = .managed_address, .ty = .u64, .span = Span.empty, .data = .{ .local = slot } });
    _ = try caller.addCall(eb, .value, .u8, Span.empty, FunctionId.at(1), &.{address});
    const answer = try caller.addInst(eb, .{ .tag = .constant, .ty = .u8, .span = Span.empty, .data = .{ .constant = 0 } });
    _ = try caller.setTerminator(eb, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = answer } });

    const functions = try gpa.alloc(Mir, 2);
    functions[0] = try caller.finish(eb, .from(0));
    functions[1] = try callee.finish(cb, .from(0));
    var h = try Harness.init(gpa, functions);
    defer h.deinit();

    const got = try h.run();
    try testing.expect(!got.ok);
    try expectSaid(got.said, "passes managed address argument 0 with the wrong type");
}

test "a managed address local must arrive as a parameter" {
    const gpa = testing.allocator;

    var b = Builder.init(gpa);
    defer b.deinit();
    b.return_type = .u8;
    _ = try b.addLocal(.u8, .managed_address);
    const entry = try b.addBlock();
    _ = try b.addInst(entry, .{ .tag = .load, .result_role = .managed_address, .ty = .u8, .span = Span.empty, .data = .{ .local = LocalId.at(0) } });
    const zero = try b.addInst(entry, .{ .tag = .constant, .ty = .u8, .span = Span.empty, .data = .{ .constant = 0 } });
    _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = zero } });

    var h = try Harness.init(gpa, try oneFunction(gpa, try b.finish(entry, .from(0))));
    defer h.deinit();

    const got = try h.run();
    try testing.expect(!got.ok);
    try expectSaid(got.said, "managed address slot $0 is not a parameter");
}

test "an indirect load rejects a non-address value" {
    const gpa = testing.allocator;

    var b = Builder.init(gpa);
    defer b.deinit();
    b.return_type = .u8;
    const entry = try b.addBlock();
    const boolean = try b.addInst(entry, .{ .tag = .constant, .ty = .bool_, .span = Span.empty, .data = .{ .constant = 1 } });
    _ = try b.addInst(entry, .{ .tag = .load_indirect, .ty = .u8, .span = Span.empty, .data = .{ .unary = boolean } });
    const zero = try b.addInst(entry, .{ .tag = .constant, .ty = .u8, .span = Span.empty, .data = .{ .constant = 0 } });
    _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = zero } });

    var h = try Harness.init(gpa, try oneFunction(gpa, try b.finish(entry, .from(0))));
    defer h.deinit();

    const got = try h.run();
    try testing.expect(!got.ok);
    try expectSaid(got.said, "reads through a non-address value");
}

test "an indirect load rejects an unchecked raw address" {
    const gpa = testing.allocator;

    var b = Builder.init(gpa);
    defer b.deinit();
    b.return_type = .u8;
    const entry = try b.addBlock();
    const raw = try b.addInst(entry, .{ .tag = .constant, .ty = .u64, .span = Span.empty, .data = .{ .constant = 1 } });
    _ = try b.addInst(entry, .{ .tag = .load_indirect, .ty = .u8, .span = Span.empty, .data = .{ .unary = raw } });
    const zero = try b.addInst(entry, .{ .tag = .constant, .ty = .u8, .span = Span.empty, .data = .{ .constant = 0 } });
    _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = zero } });

    var h = try Harness.init(gpa, try oneFunction(gpa, try b.finish(entry, .from(0))));
    defer h.deinit();

    const got = try h.run();
    try testing.expect(!got.ok);
    try expectSaid(got.said, "reads through an unchecked raw address");
}

test "a raw access metadata run is bounded by the function" {
    const gpa = testing.allocator;

    var b = Builder.init(gpa);
    defer b.deinit();
    b.return_type = .u8;
    const entry = try b.addBlock();
    _ = try b.addInst(entry, .{
        .tag = .load_raw,
        .ty = .u8,
        .span = Span.empty,
        .data = .{ .raw_access = mir_mod.ExtraIndex.at(std.math.maxInt(u32)) },
    });
    const zero = try b.addInst(entry, .{ .tag = .constant, .ty = .u8, .span = Span.empty, .data = .{ .constant = 0 } });
    _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = zero } });

    var h = try Harness.init(gpa, try oneFunction(gpa, try b.finish(entry, .from(0))));
    defer h.deinit();

    const got = try h.run();
    try testing.expect(!got.ok);
    try expectSaid(got.said, "raw access metadata is out of range");
}

test "a raw load records its checked access shape" {
    const gpa = testing.allocator;

    var b = Builder.init(gpa);
    defer b.deinit();
    b.return_type = .u8;
    const entry = try b.addBlock();
    const raw = try b.addInst(entry, .{ .tag = .constant, .ty = .u64, .span = Span.empty, .data = .{ .constant = 1 } });
    _ = try b.addRawAccess(entry, .load_raw, .u8, Span.empty, .{ .address = raw });
    const zero = try b.addInst(entry, .{ .tag = .constant, .ty = .u8, .span = Span.empty, .data = .{ .constant = 0 } });
    _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = zero } });

    var h = try Harness.init(gpa, try oneFunction(gpa, try b.finish(entry, .from(0))));
    defer h.deinit();

    const got = try h.run();
    try testing.expect(!got.ok);
    try expectSaid(got.said, "raw access does not carry its checks");
}

test "a raw load's checks are defined before they are used" {
    const gpa = testing.allocator;
    var h = try Harness.init(gpa, try oneFunction(gpa, try checkedRawLoad(gpa, true, false, false)));
    defer h.deinit();

    const got = try h.run();
    try testing.expect(!got.ok);
    try expectSaid(got.said, "raw access does not carry its checks");
}

test "a raw load records the length its bounds check uses" {
    const gpa = testing.allocator;
    var h = try Harness.init(gpa, try oneFunction(gpa, try checkedRawLoad(gpa, false, false, true)));
    defer h.deinit();

    const got = try h.run();
    try testing.expect(!got.ok);
    try expectSaid(got.said, "raw access does not carry its checks");
}

test "a raw load carries no stored value" {
    const gpa = testing.allocator;
    var h = try Harness.init(gpa, try oneFunction(gpa, try checkedRawLoad(gpa, false, true, false)));
    defer h.deinit();

    const got = try h.run();
    try testing.expect(!got.ok);
    try expectSaid(got.said, "raw access does not carry its checks");
}

test "the MIR builder preserves the result role its producer supplied" {
    const gpa = testing.allocator;

    var b = Builder.init(gpa);
    defer b.deinit();
    const slot = try b.addLocal(.u8, .value);
    const entry = try b.addBlock();
    const address = try b.addInst(entry, .{
        .tag = .addr_of,
        .result_role = .value,
        .ty = .u8,
        .span = Span.empty,
        .data = .{ .local = slot },
    });
    const zero = try b.addInst(entry, .{ .tag = .constant, .ty = .u8, .span = Span.empty, .data = .{ .constant = 0 } });
    _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = zero } });

    var mir = try b.finish(entry, .from(0));
    defer mir.deinit(gpa);
    try testing.expectEqual(mir_mod.ResultRole.value, mir.resultRoleOf(address));
}

fn simpleFunction(gpa: std.mem.Allocator) !Mir {
    var b = Builder.init(gpa);
    defer b.deinit();
    b.return_type = .u8;
    const entry = try b.addBlock();
    const value = try b.addInst(entry, .{ .tag = .constant, .ty = .u8, .span = Span.empty, .data = .{ .constant = 0 } });
    _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = value } });
    return b.finish(entry, .from(0));
}

test "an incomplete representation table is reported" {
    const gpa = testing.allocator;
    var h = try Harness.init(gpa, try oneFunction(gpa, try simpleFunction(gpa)));
    defer h.deinit();

    const old = h.module.representations.entries;
    h.module.representations.entries = try gpa.dupe(mir_mod.TypeRepresentation, old[0 .. old.len - 1]);
    gpa.free(old);

    const got = try h.run();
    try testing.expect(!got.ok);
    try expectSaid(got.said, "representation(s) for");
}

test "an extra representation entry is reported" {
    const gpa = testing.allocator;
    var h = try Harness.init(gpa, try oneFunction(gpa, try simpleFunction(gpa)));
    defer h.deinit();

    const old = h.module.representations.entries;
    const extra = try gpa.alloc(mir_mod.TypeRepresentation, old.len + 1);
    @memcpy(extra[0..old.len], old);
    extra[old.len] = old[0];
    h.module.representations.entries = extra;
    gpa.free(old);

    const got = try h.run();
    try testing.expect(!got.ok);
    try expectSaid(got.said, "representation(s) for");
}

test "a managed address cannot fill a value argument" {
    const gpa = testing.allocator;

    var callee = Builder.init(gpa);
    defer callee.deinit();
    callee.return_type = .u64;
    callee.param_count = 1;
    _ = try callee.addLocal(.u64, .value);
    const cb = try callee.addBlock();
    const p = try callee.addInst(cb, .{ .tag = .load, .ty = .u64, .span = Span.empty, .data = .{ .local = LocalId.at(0) } });
    _ = try callee.setTerminator(cb, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = p } });

    var caller = Builder.init(gpa);
    defer caller.deinit();
    caller.return_type = .u8;
    const slot = try caller.addLocal(.u64, .value);
    const eb = try caller.addBlock();
    const address = try caller.addInst(eb, .{ .tag = .addr_of, .result_role = .managed_address, .ty = .u64, .span = Span.empty, .data = .{ .local = slot } });
    caller.source_file_override = .from(1);
    _ = try caller.addCall(eb, .value, .u64, .{ .start = 3, .end = 9 }, FunctionId.at(1), &.{address});
    caller.source_file_override = null;
    const zero = try caller.addInst(eb, .{ .tag = .constant, .ty = .u8, .span = Span.empty, .data = .{ .constant = 0 } });
    _ = try caller.setTerminator(eb, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = zero } });

    const functions = try gpa.alloc(Mir, 2);
    functions[0] = try caller.finish(eb, .from(0));
    functions[1] = try callee.finish(cb, .from(0));
    var h = try Harness.init(gpa, functions);
    defer h.deinit();

    h.module.source_file_count = 2;
    const got = try h.run();
    try testing.expect(!got.ok);
    try expectSaid(got.said, "passes a managed address to value argument 0");
    var located = false;
    for (got.said) |report| {
        if (std.mem.indexOf(u8, report.message, "passes a managed address to value argument 0") == null) continue;
        try testing.expectEqual(@import("../support/source.zig").FileId.from(1), report.labels[0].file);
        try testing.expectEqualDeep(Span{ .start = 3, .end = 9 }, report.labels[0].span);
        located = true;
    }
    try testing.expect(located);
}

test "a raw integer cannot fill a managed address argument" {
    const gpa = testing.allocator;

    var callee = Builder.init(gpa);
    defer callee.deinit();
    callee.return_type = .u64;
    callee.param_count = 1;
    _ = try callee.addLocal(.u64, .managed_address);
    const cb = try callee.addBlock();
    const p = try callee.addInst(cb, .{ .tag = .load, .result_role = .managed_address, .ty = .u64, .span = Span.empty, .data = .{ .local = LocalId.at(0) } });
    _ = try callee.setTerminator(cb, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = p } });

    var caller = Builder.init(gpa);
    defer caller.deinit();
    caller.return_type = .u8;
    const eb = try caller.addBlock();
    const raw = try caller.addInst(eb, .{ .tag = .constant, .ty = .u64, .span = Span.empty, .data = .{ .constant = 1 } });
    _ = try caller.addCall(eb, .value, .u64, Span.empty, FunctionId.at(1), &.{raw});
    const zero = try caller.addInst(eb, .{ .tag = .constant, .ty = .u8, .span = Span.empty, .data = .{ .constant = 0 } });
    _ = try caller.setTerminator(eb, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = zero } });

    const functions = try gpa.alloc(Mir, 2);
    functions[0] = try caller.finish(eb, .from(0));
    functions[1] = try callee.finish(cb, .from(0));
    var h = try Harness.init(gpa, functions);
    defer h.deinit();

    const got = try h.run();
    try testing.expect(!got.ok);
    try expectSaid(got.said, "passes a value to managed address argument 0");
}

test "a branch condition uses boolean computation representation" {
    const gpa = testing.allocator;
    var b = Builder.init(gpa);
    defer b.deinit();
    b.return_type = .u8;
    const entry = try b.addBlock();
    const yes = try b.addBlock();
    const no = try b.addBlock();
    const condition = try b.addInst(entry, .{ .tag = .constant, .ty = .u8, .span = Span.empty, .data = .{ .constant = 1 } });
    _ = try b.setTerminator(entry, .{ .tag = .branch, .ty = .unit, .span = Span.empty, .data = .{ .branch = .{ .cond = condition, .then_block = yes, .else_block = no } } });
    const zero = try b.addInst(yes, .{ .tag = .constant, .ty = .u8, .span = Span.empty, .data = .{ .constant = 0 } });
    _ = try b.setTerminator(yes, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = zero } });
    _ = try b.setTerminator(no, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = zero } });

    var h = try Harness.init(gpa, try oneFunction(gpa, try b.finish(entry, .from(0))));
    defer h.deinit();
    const got = try h.run();
    try testing.expect(!got.ok);
    try expectSaid(got.said, "branches on a non-Boolean value");
}

test "a store agrees with its slot storage representation" {
    const gpa = testing.allocator;
    var b = Builder.init(gpa);
    defer b.deinit();
    b.return_type = .u8;
    const slot = try b.addLocal(.u8, .value);
    const entry = try b.addBlock();
    const wide = try b.addInst(entry, .{ .tag = .constant, .ty = .u64, .span = Span.empty, .data = .{ .constant = 1 } });
    _ = try b.addInst(entry, .{ .tag = .store, .ty = .u8, .span = Span.empty, .data = .{ .store = .{ .local = slot, .value = wide } } });
    const zero = try b.addInst(entry, .{ .tag = .constant, .ty = .u8, .span = Span.empty, .data = .{ .constant = 0 } });
    _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = zero } });

    var h = try Harness.init(gpa, try oneFunction(gpa, try b.finish(entry, .from(0))));
    defer h.deinit();
    const got = try h.run();
    try testing.expect(!got.ok);
    try expectSaid(got.said, "stores a value of a different type into slot $0");
}

test "a load agrees with its slot storage representation" {
    const gpa = testing.allocator;
    var b = Builder.init(gpa);
    defer b.deinit();
    b.return_type = .u8;
    const slot = try b.addLocal(.u8, .value);
    const entry = try b.addBlock();
    _ = try b.addInst(entry, .{ .tag = .load, .ty = .bool_, .span = Span.empty, .data = .{ .local = slot } });
    const zero = try b.addInst(entry, .{ .tag = .constant, .ty = .u8, .span = Span.empty, .data = .{ .constant = 0 } });
    _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = zero } });

    var h = try Harness.init(gpa, try oneFunction(gpa, try b.finish(entry, .from(0))));
    defer h.deinit();
    const got = try h.run();
    try testing.expect(!got.ok);
    try expectSaid(got.said, "loads a value of a different type from slot $0");
}

test "an indirect store agrees with its value type" {
    const gpa = testing.allocator;
    var b = Builder.init(gpa);
    defer b.deinit();
    b.return_type = .u8;
    const slot = try b.addLocal(.u8, .value);
    const entry = try b.addBlock();
    const address = try b.addInst(entry, .{ .tag = .addr_of, .result_role = .managed_address, .ty = .u8, .span = Span.empty, .data = .{ .local = slot } });
    const boolean = try b.addInst(entry, .{ .tag = .constant, .ty = .bool_, .span = Span.empty, .data = .{ .constant = 1 } });
    _ = try b.addInst(entry, .{ .tag = .store_indirect, .ty = .u8, .span = Span.empty, .data = .{ .binary = .{ .lhs = address, .rhs = boolean } } });
    const zero = try b.addInst(entry, .{ .tag = .constant, .ty = .u8, .span = Span.empty, .data = .{ .constant = 0 } });
    _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = zero } });

    var h = try Harness.init(gpa, try oneFunction(gpa, try b.finish(entry, .from(0))));
    defer h.deinit();
    const got = try h.run();
    try testing.expect(!got.ok);
    try expectSaid(got.said, "stores a value of a different type through an address");
}

test "a field address names a variant its base's enum declares, where its payload sits, as its type" {
    const gpa = testing.allocator;

    const cases = [_]struct { variant: u32, offset: i128, ty: TypeId = Harness.big }{
        .{ .variant = 2, .offset = 8 },
        .{ .variant = 1, .offset = 0 },
        .{ .variant = 1, .offset = 8, .ty = .i64 },
    };
    for (cases) |case| {
        var b = Builder.init(gpa);
        defer b.deinit();
        b.return_type = .u8;
        const slot = try b.addLocal(Harness.either, .value);
        const entry = try b.addBlock();
        const base = try b.addInst(entry, .{ .tag = .addr_of, .result_role = .managed_address, .ty = Harness.either, .span = Span.empty, .data = .{ .local = slot } });
        const off = try b.addInst(entry, .{ .tag = .constant, .ty = .u64, .span = Span.empty, .data = .{ .constant = case.offset } });
        _ = try b.addInst(entry, .{ .tag = .field_addr, .result_role = .managed_address, .ty = case.ty, .span = Span.empty, .data = .{ .field = .{ .base = base, .offset = off, .part = .at(0), .variant = .at(case.variant) } } });
        const value = try b.addInst(entry, .{ .tag = .constant, .ty = .u8, .span = Span.empty, .data = .{ .constant = 0 } });
        _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = value } });

        var h = try Harness.init(gpa, try oneFunction(gpa, try b.finish(entry, .from(0))));
        defer h.deinit();
        const got = try h.run();
        try testing.expect(!got.ok);
        try expectSaid(got.said, "names a variant payload the enum at its base does not hold there");
    }
}

test "an indirect return is a managed address" {
    const gpa = testing.allocator;

    var callee = Builder.init(gpa);
    defer callee.deinit();
    callee.return_type = Harness.big;
    const cb = try callee.addBlock();
    const value = try callee.addInst(cb, .{ .tag = .constant, .ty = .u8, .span = Span.empty, .data = .{ .constant = 0 } });
    _ = try callee.setTerminator(cb, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = value } });

    const functions = try behindTheEntry(gpa, try callee.finish(cb, .from(0)));
    var h = try Harness.init(gpa, functions);
    defer h.deinit();
    const got = try h.run();
    try testing.expect(!got.ok);
    try expectSaid(got.said, "returns a value through an indirect return");
}

test "an address producer marked as a value is reported" {
    const gpa = testing.allocator;

    var b = Builder.init(gpa);
    defer b.deinit();
    b.return_type = .u8;
    const slot = try b.addLocal(.u8, .value);
    const entry = try b.addBlock();
    const address = try b.addInst(entry, .{ .tag = .addr_of, .result_role = .managed_address, .ty = .u8, .span = Span.empty, .data = .{ .local = slot } });
    const value = try b.addInst(entry, .{ .tag = .constant, .ty = .u8, .span = Span.empty, .data = .{ .constant = 0 } });
    _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = value } });

    var mir = try b.finish(entry, .from(0));
    mir.insts.items(.result_role)[address.index()] = .value;
    var h = try Harness.init(gpa, try oneFunction(gpa, mir));
    defer h.deinit();

    const got = try h.run();
    try testing.expect(!got.ok);
    try expectSaid(got.said, "produces an address but is marked as a value");
}

test "a value producer marked as an address is reported" {
    const gpa = testing.allocator;

    var b = Builder.init(gpa);
    defer b.deinit();
    b.return_type = .u8;
    const entry = try b.addBlock();
    const value = try b.addInst(entry, .{ .tag = .constant, .ty = .u8, .span = Span.empty, .data = .{ .constant = 0 } });
    _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = value } });

    var mir = try b.finish(entry, .from(0));
    mir.insts.items(.result_role)[value.index()] = .managed_address;
    var h = try Harness.init(gpa, try oneFunction(gpa, mir));
    defer h.deinit();

    const got = try h.run();
    try testing.expect(!got.ok);
    try expectSaid(got.said, "produces a value but is marked as an address");
}

test "a call passing an argument with the wrong computation representation is reported" {
    const gpa = testing.allocator;

    // The callee takes a word.
    var callee = Builder.init(gpa);
    defer callee.deinit();
    callee.return_type = .i64;
    callee.param_count = 1;
    _ = try callee.addLocal(.i64, .value);
    const cb = try callee.addBlock();
    const p = try callee.addInst(cb, .{ .tag = .load, .ty = .i64, .span = Span.empty, .data = .{ .local = LocalId.at(0) } });
    _ = try callee.setTerminator(cb, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = p } });

    // The caller hands it a double.
    var caller = Builder.init(gpa);
    defer caller.deinit();
    caller.return_type = .u8;
    const eb = try caller.addBlock();
    const d = try caller.addInst(eb, .{ .tag = .constant, .ty = .f64, .span = Span.empty, .data = .{ .constant = 0 } });
    const call = try caller.addCall(eb, .value, .i64, Span.empty, FunctionId.at(1), &.{d});
    const zero = try caller.addInst(eb, .{ .tag = .constant, .ty = .u8, .span = Span.empty, .data = .{ .constant = 0 } });
    _ = call;
    _ = try caller.setTerminator(eb, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = zero } });

    const functions = try gpa.alloc(Mir, 2);
    functions[0] = try caller.finish(eb, .from(0));
    functions[1] = try callee.finish(cb, .from(0));

    var h = try Harness.init(gpa, functions);
    defer h.deinit();

    const got = try h.run();
    try testing.expect(!got.ok);
    try expectSaid(got.said, "passes argument 0 with the wrong computation representation");
}

test "a return with the wrong computation representation is reported" {
    const gpa = testing.allocator;

    var b = Builder.init(gpa);
    defer b.deinit();
    b.return_type = .f64;
    const entry = try b.addBlock();
    const k = try b.addInst(entry, .{ .tag = .constant, .ty = .i64, .span = Span.empty, .data = .{ .constant = 0 } });
    _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = k } });

    var h = try Harness.init(gpa, try behindTheEntry(gpa, try b.finish(entry, .from(0))));
    defer h.deinit();

    const got = try h.run();
    try testing.expect(!got.ok);
    try expectSaid(got.said, "returns a value with the wrong computation representation");
}

/// A function building a `Big` in a slot and returning its address, which is
/// the shape every aggregate case starts from.
fn aggregateInASlot(b: *Builder, returns: TypeId, offset: i128, width: TypeId) !BlockId {
    b.return_type = returns;
    const slot = try b.addLocal(Harness.big, .value);
    const entry = try b.addBlock();
    const base = try b.addInst(entry, .{ .tag = .addr_of, .result_role = .managed_address, .ty = Harness.big, .span = Span.empty, .data = .{ .local = slot } });
    const off = try b.addInst(entry, .{ .tag = .constant, .ty = .u64, .span = Span.empty, .data = .{ .constant = offset } });
    const at = try b.addInst(entry, .{ .tag = .field_addr, .result_role = .managed_address, .ty = Harness.big, .span = Span.empty, .data = .{ .field = .{ .base = base, .offset = off } } });
    const value = try b.addInst(entry, .{ .tag = .constant, .ty = width, .span = Span.empty, .data = .{ .constant = 1 } });
    _ = try b.addInst(entry, .{ .tag = .store_indirect, .ty = width, .span = Span.empty, .data = .{ .binary = .{ .lhs = at, .rhs = value } } });
    _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = base } });
    return entry;
}

test "a call result role follows its return convention" {
    const gpa = testing.allocator;

    var callee = Builder.init(gpa);
    defer callee.deinit();
    const callee_entry = try aggregateInASlot(&callee, Harness.big, 0, .i64);

    var caller = Builder.init(gpa);
    defer caller.deinit();
    caller.return_type = .u8;
    const caller_entry = try caller.addBlock();
    const call = try caller.addCall(caller_entry, .value, Harness.big, Span.empty, FunctionId.at(1), &.{});
    const value = try caller.addInst(caller_entry, .{ .tag = .constant, .ty = .u8, .span = Span.empty, .data = .{ .constant = 0 } });
    _ = try caller.setTerminator(caller_entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = value } });

    const functions = try gpa.alloc(Mir, 2);
    functions[0] = try caller.finish(caller_entry, .from(0));
    functions[1] = try callee.finish(callee_entry, .from(0));
    functions[0].insts.items(.result_role)[call.index()] = .value;

    var h = try Harness.init(gpa, functions);
    defer h.deinit();

    const got = try h.run();
    try testing.expect(!got.ok);
    try expectSaid(got.said, "call result does not follow its return convention");
}

/// A function that loads a `UInt64` through the address of static zero and
/// returns it narrowed to a byte, and a module holding `statics`.
fn readsStatic(gpa: std.mem.Allocator, address_ty: TypeId, statics: []const mir_mod.Static) !Harness {
    var b = Builder.init(gpa);
    defer b.deinit();
    b.return_type = .u64;
    const entry = try b.addBlock();
    const at = try b.addInst(entry, .{ .tag = .static_addr, .result_role = .managed_address, .ty = address_ty, .span = Span.empty, .data = .{ .static = 0 } });
    const value = try b.addInst(entry, .{ .tag = .load_indirect, .ty = .u64, .span = Span.empty, .data = .{ .unary = at } });
    _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = value } });
    var h = try Harness.init(gpa, try oneFunction(gpa, try b.finish(entry, .from(0))));
    errdefer h.deinit();
    const owned = try gpa.alloc(mir_mod.Static, statics.len);
    for (owned, statics) |*to, from| to.* = .{ .ty = from.ty, .parts = try gpa.dupe(mir_mod.StaticPart, from.parts) };
    h.module.statics = owned;
    return h;
}

test "a load through a static's address verifies" {
    var h = try readsStatic(testing.allocator, .u64, &.{.{ .ty = .u64, .parts = &.{.{ .offset = 0, .ty = .u64, .value = .{ .constant = 7 } }} }});
    defer h.deinit();
    const got = try h.run();
    try testing.expect(got.ok);
}

test "a static address names a static the module holds" {
    var h = try readsStatic(testing.allocator, .u64, &.{});
    defer h.deinit();
    const got = try h.run();
    try testing.expect(!got.ok);
    try expectSaid(got.said, "names static 0, and the module has 0");
}

test "a static address has the static's own type" {
    var h = try readsStatic(testing.allocator, .u64, &.{.{ .ty = Harness.big, .parts = &.{} }});
    defer h.deinit();
    const got = try h.run();
    try testing.expect(!got.ok);
    try expectSaid(got.said, "addresses static 0 as `UInt64`, and it holds `Big`");
}

test "a static's parts follow one another inside it" {
    var h = try readsStatic(testing.allocator, .u64, &.{
        .{ .ty = .u64, .parts = &.{} },
        .{ .ty = Harness.big, .parts = &.{
            .{ .offset = 8, .ty = .i64, .value = .{ .constant = 1 } },
            .{ .offset = 0, .ty = .i64, .value = .{ .constant = 2 } },
        } },
    });
    defer h.deinit();
    const got = try h.run();
    try testing.expect(!got.ok);
    try expectSaid(got.said, "static 1 part 1 covers 8 byte(s) at offset 0, after byte 16 of 24");
}

test "a static's part sits where a part of its type sits" {
    var h = try readsStatic(testing.allocator, .u64, &.{
        .{ .ty = .u64, .parts = &.{} },
        .{ .ty = Harness.big, .parts = &.{.{ .offset = 8, .ty = .u16, .value = .{ .constant = 1 } }} },
    });
    defer h.deinit();
    const got = try h.run();
    try testing.expect(!got.ok);
    try expectSaid(got.said, "static 1 part 0 at offset 8 is no part of `Big`");
}

test "a static's part holds a value its type stores" {
    var h = try readsStatic(testing.allocator, .u64, &.{.{ .ty = Harness.pair, .parts = &.{
        .{ .offset = 0, .ty = .u8, .value = .{ .constant = 256 } },
        .{ .offset = 1, .ty = .u8, .value = .{ .bytes = 0 } },
    } }});
    defer h.deinit();
    const got = try h.run();
    try testing.expect(!got.ok);
    try expectSaid(got.said, "static 0 part 0 holds a value `UInt8` cannot store");
}

test "a store cannot write into a static" {
    const gpa = testing.allocator;
    var b = Builder.init(gpa);
    defer b.deinit();
    b.return_type = .u8;
    const entry = try b.addBlock();
    const at = try b.addInst(entry, .{ .tag = .static_addr, .result_role = .managed_address, .ty = .u8, .span = Span.empty, .data = .{ .static = 0 } });
    const value = try b.addInst(entry, .{ .tag = .constant, .ty = .u8, .span = Span.empty, .data = .{ .constant = 9 } });
    _ = try b.addInst(entry, .{ .tag = .store_indirect, .ty = .u8, .span = Span.empty, .data = .{ .binary = .{ .lhs = at, .rhs = value } } });
    _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = value } });
    var h = try Harness.init(gpa, try oneFunction(gpa, try b.finish(entry, .from(0))));
    defer h.deinit();
    const statics = try gpa.alloc(mir_mod.Static, 1);
    statics[0] = .{ .ty = .u8, .parts = try gpa.dupe(mir_mod.StaticPart, &.{.{ .offset = 0, .ty = .u8, .value = .{ .constant = 1 } }}) };
    h.module.statics = statics;

    const got = try h.run();
    try testing.expect(!got.ok);
    try expectSaid(got.said, "writes read-only data the module carries");
}

test "a static cannot be lent to a parameter written through" {
    const gpa = testing.allocator;

    var callee = Builder.init(gpa);
    defer callee.deinit();
    callee.return_type = .u8;
    callee.param_count = 1;
    _ = try callee.addLocal(.u8, .managed_address);
    const cb = try callee.addBlock();
    const zero = try callee.addInst(cb, .{ .tag = .constant, .ty = .u8, .span = Span.empty, .data = .{ .constant = 0 } });
    _ = try callee.setTerminator(cb, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = zero } });

    var caller = Builder.init(gpa);
    defer caller.deinit();
    caller.return_type = .u8;
    const eb = try caller.addBlock();
    const at = try caller.addInst(eb, .{ .tag = .static_addr, .result_role = .managed_address, .ty = .u8, .span = Span.empty, .data = .{ .static = 0 } });
    const answer = try caller.addCall(eb, .value, .u8, Span.empty, FunctionId.at(1), &.{at});
    _ = try caller.setTerminator(eb, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = answer } });

    const functions = try gpa.alloc(Mir, 2);
    functions[0] = try caller.finish(eb, .from(0));
    functions[1] = try callee.finish(cb, .from(0));
    var h = try Harness.init(gpa, functions);
    defer h.deinit();
    const statics = try gpa.alloc(mir_mod.Static, 1);
    statics[0] = .{ .ty = .u8, .parts = try gpa.dupe(mir_mod.StaticPart, &.{.{ .offset = 0, .ty = .u8, .value = .{ .constant = 1 } }}) };
    h.module.statics = statics;

    const got = try h.run();
    try testing.expect(!got.ok);
    try expectSaid(got.said, "lends for writing read-only data the module carries");
}

fn oneFunction(gpa: std.mem.Allocator, mir: Mir) ![]Mir {
    const functions = try gpa.alloc(Mir, 1);
    functions[0] = mir;
    return functions;
}

/// A module whose subject is an ordinary function rather than the entry point.
///
/// Function zero is the one the runtime calls, and the entry point's return
/// convention is not its return type's -- so a case about what a wide return
/// type means has to be about a function that is not it, or it is a case about
/// the exception instead.
fn behindTheEntry(gpa: std.mem.Allocator, mir: Mir) ![]Mir {
    var b = Builder.init(gpa);
    defer b.deinit();
    b.return_type = .u8;
    const entry = try b.addBlock();
    const k = try b.addInst(entry, .{ .tag = .constant, .ty = .u8, .span = Span.empty, .data = .{ .constant = 0 } });
    _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = k } });

    const functions = try gpa.alloc(Mir, 2);
    functions[0] = try b.finish(entry, .from(0));
    functions[1] = mir;
    return functions;
}

test "a store past the end of an aggregate is reported" {
    const gpa = testing.allocator;

    var b = Builder.init(gpa);
    defer b.deinit();
    // The last field begins at 16 and the structure is 24 bytes, so a store at
    // 24 lands one field past the end.
    const entry = try aggregateInASlot(&b, Harness.big, 24, .i64);

    var h = try Harness.init(gpa, try oneFunction(gpa, try b.finish(entry, .from(0))));
    defer h.deinit();

    const got = try h.run();
    try testing.expect(!got.ok);
    try expectSaid(got.said, "8 byte(s) at offset 24 of a slot in this frame, which has 24");
}

test "a store at an offset no part begins at is reported" {
    const gpa = testing.allocator;

    var b = Builder.init(gpa);
    defer b.deinit();
    // In bounds and still wrong: the fields begin at 0, 8 and 16, so four
    // bytes into the second one is not a part of anything.
    const entry = try aggregateInASlot(&b, Harness.big, 12, .u32);

    var h = try Harness.init(gpa, try oneFunction(gpa, try b.finish(entry, .from(0))));
    defer h.deinit();

    const got = try h.run();
    try testing.expect(!got.ok);
    try expectSaid(got.said, "no part of `Big`");
}

test "a store of the wrong width at a real part is reported" {
    const gpa = testing.allocator;

    var b = Builder.init(gpa);
    defer b.deinit();
    // The offset is a field's, and the width is not that field's.
    const entry = try aggregateInASlot(&b, Harness.big, 8, .u32);

    var h = try Harness.init(gpa, try oneFunction(gpa, try b.finish(entry, .from(0))));
    defer h.deinit();

    const got = try h.run();
    try testing.expect(!got.ok);
    try expectSaid(got.said, "no part of `Big`");
}

test "an access part way into a part is reported" {
    const gpa = testing.allocator;

    var b = Builder.init(gpa);
    defer b.deinit();
    // In bounds, and neither the start of a part nor the whole of one: four
    // bytes into the first field, which is also where an eight-byte value
    // would be misaligned.
    const entry = try aggregateInASlot(&b, Harness.big, 4, .i64);

    var h = try Harness.init(gpa, try oneFunction(gpa, try b.finish(entry, .from(0))));
    defer h.deinit();

    const got = try h.run();
    try testing.expect(!got.ok);
    try expectSaid(got.said, "no part of `Big`");
}

test "a slot wanting an alignment the machine has no directive for is reported" {
    const gpa = testing.allocator;

    var b = Builder.init(gpa);
    defer b.deinit();
    const entry = try aggregateInASlot(&b, Harness.big, 8, .i64);

    var h = try Harness.init(gpa, try oneFunction(gpa, try b.finish(entry, .from(0))));
    defer h.deinit();

    // Injected into the table the whole pass reads, because no type the
    // language can declare wants more than a word: four, eight and sixteen are
    // the whole vocabulary, and below a rounded-down directive every part of
    // the value sits at an address the table never named.
    @constCast(h.module.layouts)[@intFromEnum(Harness.big)].alignment = 32;

    const got = try h.run();
    try testing.expect(!got.ok);
    try expectSaid(got.said, "names a slot wanting 32-byte alignment");
}

test "returning a slot from a function that returns a register is reported" {
    const gpa = testing.allocator;

    var b = Builder.init(gpa);
    defer b.deinit();
    // The shape B.3 produced: the body writes an aggregate into a slot and
    // returns its address, while the signature says a machine word.
    const entry = try aggregateInASlot(&b, .u8, 8, .i64);

    var h = try Harness.init(gpa, try oneFunction(gpa, try b.finish(entry, .from(0))));
    defer h.deinit();

    const got = try h.run();
    try testing.expect(!got.ok);
    try expectSaid(got.said, "returns the address of a slot in this frame");
}

test "returning a slot from a function that returns an aggregate is what a wide return means" {
    const gpa = testing.allocator;

    var b = Builder.init(gpa);
    defer b.deinit();
    const entry = try aggregateInASlot(&b, Harness.big, 8, .i64);

    var h = try Harness.init(gpa, try behindTheEntry(gpa, try b.finish(entry, .from(0))));
    defer h.deinit();

    const got = try h.run();
    try testing.expect(got.ok);
}

test "the entry point returns a register, so a slot escaping it is reported" {
    const gpa = testing.allocator;

    var b = Builder.init(gpa);
    defer b.deinit();
    // The body of the case above, unchanged, in the one position where the
    // emitter overrides the return type: the entry point is written `export
    // function w` whatever it says it returns, so the address of this frame is
    // narrowed to a word and handed to the runtime as an exit status.
    //
    // Nothing in the source language reaches this now that the entry point's
    // signature is checked. It is verified anyway, because a check that holds
    // only because another pass rejects the input is a check resting on
    // something it cannot see -- and this pass exists to hold the emitter to
    // what it will really do.
    const entry = try aggregateInASlot(&b, Harness.big, 8, .i64);

    var h = try Harness.init(gpa, try oneFunction(gpa, try b.finish(entry, .from(0))));
    defer h.deinit();

    const got = try h.run();
    try testing.expect(!got.ok);
    try expectSaid(got.said, "returns the address of a slot in this frame");
}

test "columnar local slots use their physical extent" {
    const gpa = testing.allocator;
    var b = Builder.init(gpa);
    defer b.deinit();
    const array = Harness.particles;
    const ordinary = try b.addLocal(array, .value);
    const columns = try b.addStorageLocal(.{ .ty = array, .array = .columnar }, .value);
    const entry = try b.addBlock();
    const unit = try b.addInst(entry, .{ .tag = .constant, .ty = .unit, .span = Span.empty, .data = .{ .constant = 0 } });
    _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = unit } });

    var h = try Harness.init(gpa, try oneFunction(gpa, try b.finish(entry, .from(0))));
    defer h.deinit();
    const function = &h.module.functions[0];
    try testing.expectEqual(@as(u32, 48), h.module.slotExtentOf(function, ordinary));
    try testing.expectEqual(@as(u32, 32), h.module.slotExtentOf(function, columns));
    try testing.expectEqual(@as(u32, 8), h.module.slotAlignmentOf(function, columns));

    const saved = h.module.column_layouts.entries.getPtr(array).?;
    saved.storage.size = 48;
    const altered = try h.run();
    try testing.expect(!altered.ok);
    try expectSaid(altered.said, "does not carry the checked layouts of its columnar storage");
}

test "columnar projections reject wrong column offsets, element strides and ranges" {
    const gpa = testing.allocator;
    var b = Builder.init(gpa);
    defer b.deinit();
    const rows = Harness.plain_array;
    const slot = try b.addStorageLocal(.{ .ty = rows, .array = .columnar }, .value);
    const entry = try b.addBlock();
    const base = try b.addInst(entry, .{ .tag = .addr_of, .result_role = .managed_address, .ty = rows, .array_storage = .columnar, .span = Span.empty, .data = .{ .local = slot } });
    const column_offset = try b.addInst(entry, .{ .tag = .constant, .ty = .u64, .span = Span.empty, .data = .{ .constant = 0 } });
    const column = try b.addInst(entry, .{ .tag = .field_addr, .result_role = .managed_address, .ty = Harness.word_array, .span = Span.empty, .data = .{ .field = .{ .base = base, .offset = column_offset, .part = .at(0) } } });
    const row_offset = try b.addInst(entry, .{ .tag = .constant, .ty = .u64, .span = Span.empty, .data = .{ .constant = 8 } });
    _ = try b.addInst(entry, .{ .tag = .field_addr, .result_role = .managed_address, .ty = .u64, .span = Span.empty, .data = .{ .field = .{ .base = column, .offset = row_offset, .part = .at(1) } } });
    const range_offset = try b.addInst(entry, .{ .tag = .constant, .ty = .u64, .span = Span.empty, .data = .{ .constant = 8 } });
    _ = try b.addInst(entry, .{ .tag = .field_addr, .result_role = .managed_address, .ty = Harness.word_range, .span = Span.empty, .data = .{ .field = .{ .base = column, .offset = range_offset } } });
    const unit = try b.addInst(entry, .{ .tag = .constant, .ty = .unit, .span = Span.empty, .data = .{ .constant = 0 } });
    _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = unit } });

    var h = try Harness.init(gpa, try oneFunction(gpa, try b.finish(entry, .from(0))));
    defer h.deinit();
    const baseline = try h.run();
    try testing.expect(baseline.ok);

    const data = h.module.functions[0].insts.items(.data);
    data[column_offset.index()].constant = 8;
    const relocated = try h.run();
    try testing.expect(!relocated.ok);
    try expectSaid(relocated.said, "uses a different column offset");

    data[column_offset.index()].constant = 0;
    data[row_offset.index()].constant = 4;
    const wrong_stride = try h.run();
    try testing.expect(!wrong_stride.ok);
    try expectSaid(wrong_stride.said, "uses a different column element stride");

    data[row_offset.index()].constant = 8;
    for ([_]i128{ 1, 16 }) |offset| {
        data[range_offset.index()].constant = offset;
        const wrong_range = try h.run();
        try testing.expect(!wrong_range.ok);
        try expectSaid(wrong_range.said, "does not select an aligned, in-bounds range of its column");
    }
}

test "columnar projections reject a mutated dynamic stride or bounds check" {
    const gpa = testing.allocator;
    var b = Builder.init(gpa);
    defer b.deinit();
    const rows = Harness.plain_array;
    const slot = try b.addStorageLocal(.{ .ty = rows, .array = .columnar }, .value);
    const entry = try b.addBlock();
    const base = try b.addInst(entry, .{ .tag = .addr_of, .result_role = .managed_address, .ty = rows, .array_storage = .columnar, .span = Span.empty, .data = .{ .local = slot } });
    const zero = try b.addInst(entry, .{ .tag = .constant, .ty = .u64, .span = Span.empty, .data = .{ .constant = 0 } });
    const column = try b.addInst(entry, .{ .tag = .field_addr, .result_role = .managed_address, .ty = Harness.word_array, .span = Span.empty, .data = .{ .field = .{ .base = base, .offset = zero, .part = .at(0) } } });
    const index = try b.addInst(entry, .{ .tag = .constant, .ty = .u64, .span = Span.empty, .data = .{ .constant = 1 } });
    const length = try b.addInst(entry, .{ .tag = .constant, .ty = .u64, .span = Span.empty, .data = .{ .constant = 2 } });
    const within = try b.addInst(entry, .{ .tag = .cmp_lt, .ty = .bool_, .span = Span.empty, .data = .{ .binary = .{ .lhs = index, .rhs = length } } });
    const check = try b.addInst(entry, .{ .tag = .check, .ty = .bool_, .span = Span.empty, .data = .{ .check = .{ .value = within, .kind = .index_out_of_bounds } } });
    const stride = try b.addInst(entry, .{ .tag = .constant, .ty = .u64, .span = Span.empty, .data = .{ .constant = 8 } });
    const offset = try b.addInst(entry, .{ .tag = .mul, .ty = .u64, .span = Span.empty, .data = .{ .binary = .{ .lhs = index, .rhs = stride } } });
    const row = try b.addInst(entry, .{ .tag = .field_addr, .result_role = .managed_address, .ty = .u64, .span = Span.empty, .data = .{ .field = .{ .base = column, .offset = offset } } });
    const unit = try b.addInst(entry, .{ .tag = .constant, .ty = .unit, .span = Span.empty, .data = .{ .constant = 0 } });
    _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = unit } });

    var h = try Harness.init(gpa, try oneFunction(gpa, try b.finish(entry, .from(0))));
    defer h.deinit();
    const baseline = try h.run();
    try testing.expect(baseline.ok);

    const data = h.module.functions[0].insts.items(.data);
    data[stride.index()].constant = 4;
    const bad_stride = try h.run();
    try testing.expect(!bad_stride.ok);
    try expectSaid(bad_stride.said, "uses a different column element stride");

    data[stride.index()].constant = 8;
    data[length.index()].constant = 3;
    const bad_bounds = try h.run();
    try testing.expect(!bad_bounds.ok);
    try expectSaid(bad_bounds.said, "has no preceding check for this column index");

    data[length.index()].constant = 2;
    const instructions = @constCast(h.module.functions[0].instsOf(entry));
    const check_position = std.mem.indexOfScalar(InstId, instructions, check).?;
    const row_position = std.mem.indexOfScalar(InstId, instructions, row).?;
    std.mem.rotate(InstId, instructions[check_position .. row_position + 1], 1);
    const late_check = try h.run();
    try testing.expect(!late_check.ok);
    try expectSaid(late_check.said, "has no preceding check for this column index");
}

test "columnar projections require both from-end index bounds" {
    const gpa = testing.allocator;
    var b = Builder.init(gpa);
    defer b.deinit();
    const rows = Harness.plain_array;
    const slot = try b.addStorageLocal(.{ .ty = rows, .array = .columnar }, .value);
    const entry = try b.addBlock();
    const base = try b.addInst(entry, .{ .tag = .addr_of, .result_role = .managed_address, .ty = rows, .array_storage = .columnar, .span = Span.empty, .data = .{ .local = slot } });
    const zero = try b.addInst(entry, .{ .tag = .constant, .ty = .u64, .span = Span.empty, .data = .{ .constant = 0 } });
    const column = try b.addInst(entry, .{ .tag = .field_addr, .result_role = .managed_address, .ty = Harness.word_array, .span = Span.empty, .data = .{ .field = .{ .base = base, .offset = zero, .part = .at(0) } } });
    const back = try b.addInst(entry, .{ .tag = .constant, .ty = .u64, .span = Span.empty, .data = .{ .constant = 1 } });
    const one = try b.addInst(entry, .{ .tag = .constant, .ty = .u64, .span = Span.empty, .data = .{ .constant = 1 } });
    const length = try b.addInst(entry, .{ .tag = .constant, .ty = .u64, .span = Span.empty, .data = .{ .constant = 2 } });
    const lower = try b.addInst(entry, .{ .tag = .cmp_ge, .ty = .bool_, .span = Span.empty, .data = .{ .binary = .{ .lhs = back, .rhs = one } } });
    const upper = try b.addInst(entry, .{ .tag = .cmp_le, .ty = .bool_, .span = Span.empty, .data = .{ .binary = .{ .lhs = back, .rhs = length } } });
    var checks: [2]InstId = undefined;
    for ([_]InstId{ lower, upper }, &checks) |condition, *check| {
        check.* = try b.addInst(entry, .{ .tag = .check, .ty = .bool_, .span = Span.empty, .data = .{ .check = .{ .value = condition, .kind = .index_out_of_bounds } } });
    }
    const index = try b.addInst(entry, .{ .tag = .sub, .ty = .u64, .span = Span.empty, .data = .{ .binary = .{ .lhs = length, .rhs = back } } });
    const stride = try b.addInst(entry, .{ .tag = .constant, .ty = .u64, .span = Span.empty, .data = .{ .constant = 8 } });
    const offset = try b.addInst(entry, .{ .tag = .mul, .ty = .u64, .span = Span.empty, .data = .{ .binary = .{ .lhs = index, .rhs = stride } } });
    _ = try b.addInst(entry, .{ .tag = .field_addr, .result_role = .managed_address, .ty = .u64, .span = Span.empty, .data = .{ .field = .{ .base = column, .offset = offset } } });
    const unit = try b.addInst(entry, .{ .tag = .constant, .ty = .unit, .span = Span.empty, .data = .{ .constant = 0 } });
    _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = unit } });

    var h = try Harness.init(gpa, try oneFunction(gpa, try b.finish(entry, .from(0))));
    defer h.deinit();
    const baseline = try h.run();
    try testing.expect(baseline.ok);

    const data = h.module.functions[0].insts.items(.data);
    data[one.index()].constant = 0;
    const bad_lower = try h.run();
    try testing.expect(!bad_lower.ok);
    try expectSaid(bad_lower.said, "has no preceding check for this column index");

    data[one.index()].constant = 1;
    data[upper.index()].binary.rhs = back;
    const bad_upper = try h.run();
    try testing.expect(!bad_upper.ok);
    try expectSaid(bad_upper.said, "has no preceding check for this column index");

    data[upper.index()].binary.rhs = length;
    const instructions = @constCast(h.module.functions[0].instsOf(entry));
    const check_position = std.mem.indexOfScalar(InstId, instructions, checks[1]).?;
    const subtract_position = std.mem.indexOfScalar(InstId, instructions, index).?;
    std.mem.swap(InstId, &instructions[check_position], &instructions[subtract_position]);
    const late_upper = try h.run();
    try testing.expect(!late_upper.ok);
    try expectSaid(late_upper.said, "has no preceding check for this column index");
}

test "zero-byte columnar projections still require a field and an in-bounds row" {
    const gpa = testing.allocator;
    var b = Builder.init(gpa);
    defer b.deinit();
    const rows = Harness.tokens_array;
    const slot = try b.addStorageLocal(.{ .ty = rows, .array = .columnar }, .value);
    const entry = try b.addBlock();
    const base = try b.addInst(entry, .{ .tag = .addr_of, .result_role = .managed_address, .ty = rows, .array_storage = .columnar, .span = Span.empty, .data = .{ .local = slot } });
    const zero = try b.addInst(entry, .{ .tag = .constant, .ty = .u64, .span = Span.empty, .data = .{ .constant = 0 } });
    const column = try b.addInst(entry, .{ .tag = .field_addr, .result_role = .managed_address, .ty = Harness.token_array, .span = Span.empty, .data = .{ .field = .{ .base = base, .offset = zero, .part = .at(1) } } });
    const row = try b.addInst(entry, .{ .tag = .field_addr, .result_role = .managed_address, .ty = Harness.token, .span = Span.empty, .data = .{ .field = .{ .base = column, .offset = zero, .part = .at(1) } } });
    const unit = try b.addInst(entry, .{ .tag = .constant, .ty = .unit, .span = Span.empty, .data = .{ .constant = 0 } });
    _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = unit } });

    var h = try Harness.init(gpa, try oneFunction(gpa, try b.finish(entry, .from(0))));
    defer h.deinit();
    const baseline = try h.run();
    try testing.expect(baseline.ok);

    const data = h.module.functions[0].insts.items(.data);
    data[column.index()].field.part = .at(2);
    const bad_column = try h.run();
    try testing.expect(!bad_column.ok);
    try expectSaid(bad_column.said, "does not name a contiguous column");

    data[column.index()].field.part = .at(1);
    data[row.index()].field.part = .at(2);
    const bad_row = try h.run();
    try testing.expect(!bad_row.ok);
    try expectSaid(bad_row.said, "has no verified column element selection");
}

test "a byte copy refuses unequal layouts for the same array type and size" {
    const gpa = testing.allocator;
    var b = Builder.init(gpa);
    defer b.deinit();
    const array = Harness.callback_array;
    const source = try b.addLocal(array, .value);
    const destination = try b.addLocal(array, .value);
    const entry = try b.addBlock();
    const src = try b.addInst(entry, .{ .tag = .addr_of, .result_role = .managed_address, .ty = array, .span = Span.empty, .data = .{ .local = source } });
    const dst = try b.addInst(entry, .{ .tag = .addr_of, .result_role = .managed_address, .ty = array, .span = Span.empty, .data = .{ .local = destination } });
    _ = try b.addInst(entry, .{ .tag = .copy_value, .ty = array, .span = Span.empty, .data = .{ .binary = .{ .lhs = dst, .rhs = src } } });
    const unit = try b.addInst(entry, .{ .tag = .constant, .ty = .unit, .span = Span.empty, .data = .{ .constant = 0 } });
    _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = unit } });

    var h = try Harness.init(gpa, try oneFunction(gpa, try b.finish(entry, .from(0))));
    defer h.deinit();
    const a: types_mod.StorageType = .{ .ty = array, .array = .ordinary };
    const c: types_mod.StorageType = .{ .ty = array, .array = .columnar };
    try testing.expectEqual(h.module.types.storageLayout(a).?, h.module.types.storageLayout(c).?);
    try testing.expect((try h.run()).ok);

    @constCast(h.module.functions[0].slot_arrays)[destination.index()] = .columnar;
    h.module.functions[0].insts.items(.array_storage)[dst.index()] = .columnar;
    h.module.column_layouts = try mir_mod.ColumnLayouts.derive(gpa, &h.module.types, h.module.functions);
    const mutated = try h.run();
    try testing.expect(!mutated.ok);
    try expectSaid(mutated.said, "copies between incompatible physical layouts");
}

fn nameColumnarCollection(types: *types_mod.Typing, gpa: std.mem.Allocator, descriptor: TypeId, mode: types_mod.ArrayStorage) !void {
    const declaration: node.DeclId = .at(0);
    const instance_of = try gpa.alloc(u32, types.pool.len);
    @memset(instance_of, types_mod.Typing.not_an_instance);
    instance_of[descriptor.index()] = 0;
    types.instance_of = instance_of;
    const arguments: []const TypeId = if (mode == .columnar_vec) &.{ Harness.particle, .u8 } else &.{Harness.particle};
    types.instances = try gpa.dupe(types_mod.Instance, &.{.{ .decl = declaration, .first_arg = 0, .arg_count = @intCast(arguments.len), .ty = descriptor, .template = descriptor }});
    types.instance_args = try gpa.dupe(TypeId, arguments);
    switch (mode) {
        .columnar_range => types.raw_accesses.view = declaration,
        .columnar_vec => types.raw_accesses.vec = declaration,
        else => unreachable,
    }
    @constCast(types.capabilities)[Harness.particle.index()] = .copyable;
    @constCast(types.dependency_containment)[Harness.particle.index()] = false;
}

test "columnar descriptor transport verifies an exact direct call layout" {
    try checkColumnarDescriptorCall(.columnar_range);
}

test "columnar borrowed range length reads the physical count without lending it" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    const descriptor = Harness.big;
    var b = Builder.init(gpa);
    defer b.deinit();
    b.param_count = 1;
    b.return_type = .u64;
    const slot = try b.addLocal(descriptor, .managed_address);
    const entry = try b.addBlock();
    const base = try b.addInst(entry, .{ .tag = .load, .result_role = .managed_address, .ty = descriptor, .span = Span.empty, .data = .{ .local = slot } });
    const offset = try b.addInst(entry, .{ .tag = .constant, .ty = .u64, .span = Span.empty, .data = .{ .constant = Layout.word * 3 } });
    const address = try b.addInst(entry, .{ .tag = .field_addr, .result_role = .managed_address, .ty = .u64, .span = Span.empty, .data = .{ .field = .{ .base = base, .offset = offset, .part = .at(1) } } });
    const length = try b.addInst(entry, .{ .tag = .load_indirect, .ty = .u64, .span = Span.empty, .data = .{ .unary = address } });
    _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = length } });

    var h = try Harness.init(gpa, try behindTheEntry(gpa, try b.finish(entry, .from(0))));
    defer h.deinit();
    const types = &h.module.types;
    try nameColumnarCollection(types, gpa, descriptor, .columnar_range);
    const member = types.get(descriptor).struct_.first_field + 1;
    @constCast(types.fields.items(.name))[member] = "len";
    @constCast(types.fields.items(.ty))[member] = .u64;
    const function = &h.module.functions[1];
    @constCast(function.slot_arrays)[slot.index()] = .columnar_range;
    function.insts.items(.array_storage)[base.index()] = .columnar_range;
    const accepted = try h.run();
    if (!accepted.ok) for (accepted.said) |item| std.debug.print("{s}\n", .{item.message});
    try testing.expect(accepted.ok);

    const data = function.insts.items(.data);
    data[offset.index()].constant = types.fieldOffset(descriptor, 1);
    const ordinary_offset = try h.run();
    try testing.expect(!ordinary_offset.ok);
    try expectSaid(ordinary_offset.said, "requires a verified growable columnar projection");

    data[offset.index()].constant = Layout.word * 3;
    function.insts.items(.tag)[length.index()] = .address_bits;
    const exposed_address = try h.run();
    try testing.expect(!exposed_address.ok);
    try expectSaid(exposed_address.said, "outside a length read");
}

test "columnar vector descriptor transport verifies an exact direct call layout" {
    try checkColumnarDescriptorCall(.columnar_vec);
}

test "columnar view field stores require an exclusive row-range ABI" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    const descriptor = Harness.big;
    var b = Builder.init(gpa);
    defer b.deinit();
    b.param_count = 1;
    const slot = try b.addLocal(descriptor, .managed_address);
    const entry = try b.addBlock();
    const owner = try b.addInst(entry, .{ .tag = .load, .result_role = .managed_address, .ty = descriptor, .span = Span.empty, .data = .{ .local = slot } });
    const offset = try b.addInst(entry, .{ .tag = .constant, .ty = .u64, .span = Span.empty, .data = .{ .constant = Layout.word * 3 } });
    const count = try b.addInst(entry, .{ .tag = .field_addr, .result_role = .managed_address, .ty = .u64, .span = Span.empty, .data = .{ .field = .{ .base = owner, .offset = offset, .part = .at(1) } } });
    const length = try b.addInst(entry, .{ .tag = .load_indirect, .ty = .u64, .span = Span.empty, .data = .{ .unary = count } });
    const row = try b.addInst(entry, .{ .tag = .constant, .ty = .u64, .span = Span.empty, .data = .{ .constant = 1 } });
    const fits = try b.addInst(entry, .{ .tag = .cmp_lt, .ty = .bool_, .span = Span.empty, .data = .{ .binary = .{ .lhs = row, .rhs = length } } });
    const bounds = try b.addInst(entry, .{ .tag = .check, .ty = .bool_, .span = Span.empty, .data = .{ .check = .{ .value = fits, .kind = .index_out_of_bounds } } });
    const field = try b.addColumnTransfer(entry, .columnar_field_addr, .u8, Span.empty, .{ .value = .none, .collection = owner, .row = row, .bounds = bounds, .ordinal = 0 });
    const value = try b.addInst(entry, .{ .tag = .constant, .ty = .u8, .span = Span.empty, .data = .{ .constant = 42 } });
    _ = try b.addInst(entry, .{ .tag = .store_indirect, .ty = .u8, .span = Span.empty, .data = .{ .binary = .{ .lhs = field, .rhs = value } } });
    const unit = try b.addInst(entry, .{ .tag = .constant, .ty = .unit, .span = Span.empty, .data = .{ .constant = 0 } });
    _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = unit } });

    var h = try Harness.init(gpa, try behindTheEntry(gpa, try b.finish(entry, .from(0))));
    defer h.deinit();
    const types = &h.module.types;
    try nameColumnarCollection(types, gpa, descriptor, .columnar_range);
    const member = types.get(descriptor).struct_.first_field + 1;
    @constCast(types.fields.items(.name))[member] = "len";
    @constCast(types.fields.items(.ty))[member] = .u64;
    const function = &h.module.functions[1];
    @constCast(function.slot_arrays)[slot.index()] = .columnar_range;
    function.insts.items(.array_storage)[owner.index()] = .columnar_range;
    const accepted = try h.run();
    if (!accepted.ok) for (accepted.said) |item| std.debug.print("{s}\n", .{item.message});
    try testing.expect(accepted.ok);

    const encoded = &function.insts.items(.data)[field.index()].column_transfer;
    const operands = encoded.operands;
    encoded.operands = .at(@intCast(function.extra.len));
    const missing_operands = try h.run();
    try testing.expect(!missing_operands.ok);
    try expectSaid(missing_operands.said, "column transfer operands are out of range");
    encoded.operands = operands;

    const parameter = &@constCast(types.callable_params)[types.get(function.signature).callable.first_param];
    parameter.convention = .read;
    const shared = try h.run();
    try testing.expect(!shared.ok);
    try expectSaid(shared.said, "writes read-only borrowed storage");

    parameter.convention = .inout;
    types.raw_accesses.slice = types.raw_accesses.view;
    types.raw_accesses.view = .none;
    const slice = try h.run();
    try testing.expect(!slice.ok);
    try expectSaid(slice.said, "writes read-only borrowed storage");
}

test "columnar vector formation requires the canonical empty constructor" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    const descriptor = Harness.big;

    var caller = Builder.init(gpa);
    defer caller.deinit();
    caller.return_type = descriptor;
    const entry = try caller.addBlock();
    const call = try caller.addCall(entry, .managed_address, descriptor, Span.empty, .at(2), &.{});
    _ = try caller.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = call } });

    var callee = Builder.init(gpa);
    defer callee.deinit();
    callee.return_type = descriptor;
    const slot = try callee.addLocal(descriptor, .value);
    const body = try callee.addBlock();
    const returned = try callee.addInst(body, .{ .tag = .addr_of, .result_role = .managed_address, .ty = descriptor, .span = Span.empty, .data = .{ .local = slot } });
    _ = try callee.setTerminator(body, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = returned } });

    const functions = try gpa.realloc(try behindTheEntry(gpa, try caller.finish(entry, .from(0))), 3);
    functions[2] = try callee.finish(body, .from(0));
    var h = try Harness.init(gpa, functions);
    defer h.deinit();
    try nameColumnarCollection(&h.module.types, gpa, descriptor, .columnar_vec);
    const constructor: node.DeclId = .at(9);
    h.module.types.raw_accesses.vec_new = constructor;
    const origins = try gpa.alloc(mir_mod.Origin, functions.len);
    @memset(origins, .{ .decl = .none });
    origins[2] = .{ .decl = constructor, .body = .{ .declaration = constructor } };
    h.module.origins = origins;
    functions[1].return_array = .columnar_vec;
    functions[1].insts.items(.array_storage)[call.index()] = .columnar_vec;

    const unmarked = try h.run();
    try testing.expect(!unmarked.ok);
    try expectSaid(unmarked.said, "call result uses a different physical layout from its target");

    functions[1].insts.items(.data)[call.index()].call.forms_columnar_vec = true;
    try testing.expect((try h.run()).ok);

    origins[2].body = .{ .declaration = .at(10) };
    const ordinary_maker = try h.run();
    try testing.expect(!ordinary_maker.ok);
    try expectSaid(ordinary_maker.said, "does not form a verified columnar vector");

    origins[2].body = .{ .declaration = constructor };
    functions[1].return_array = .ordinary;
    functions[1].insts.items(.array_storage)[call.index()] = .ordinary;
    const erased_layout = try h.run();
    try testing.expect(!erased_layout.ok);
    try expectSaid(erased_layout.said, "does not form a verified columnar vector");

    h.module.types.raw_accesses.vec_new = .none;
    h.module.types.raw_accesses.vec_from_columns = constructor;
    functions[1].insts.items(.data)[call.index()].call.forms_columnar_vec = false;
    const erased_prepared_layout = try h.run();
    try testing.expect(!erased_prepared_layout.ok);
    try expectSaid(erased_prepared_layout.said, "must form a verified columnar vector from prepared storage");

    functions[1].return_array = .columnar_vec;
    functions[1].insts.items(.array_storage)[call.index()] = .columnar_vec;
    functions[1].insts.items(.data)[call.index()].call.forms_columnar_vec = true;
    const missing_prepared_input = try h.run();
    try testing.expect(!missing_prepared_input.ok);
    try expectSaid(missing_prepared_input.said, "does not form a verified columnar vector");
}

test "columnar collection fields verify the enclosing record's physical offsets" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var b = Builder.init(gpa);
    defer b.deinit();
    b.param_count = 1;
    const slot = try b.addLocal(Harness.holder, .managed_address);
    const entry = try b.addBlock();
    const base = try b.addInst(entry, .{ .tag = .load, .result_role = .managed_address, .ty = Harness.holder, .span = Span.empty, .data = .{ .local = slot } });
    const first_offset = try b.addInst(entry, .{ .tag = .constant, .ty = .u64, .span = Span.empty, .data = .{ .constant = 0 } });
    const first = try b.addInst(entry, .{ .tag = .field_addr, .result_role = .managed_address, .ty = Harness.big, .span = Span.empty, .data = .{ .field = .{ .base = base, .offset = first_offset, .part = .at(0) } } });
    const second_offset = try b.addInst(entry, .{ .tag = .constant, .ty = .u64, .span = Span.empty, .data = .{ .constant = 24 } });
    _ = try b.addInst(entry, .{ .tag = .field_addr, .result_role = .managed_address, .ty = Harness.plain, .span = Span.empty, .data = .{ .field = .{ .base = base, .offset = second_offset, .part = .at(1) } } });
    const unit = try b.addInst(entry, .{ .tag = .constant, .ty = .unit, .span = Span.empty, .data = .{ .constant = 0 } });
    _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = unit } });

    const functions = try behindTheEntry(gpa, try b.finish(entry, .from(0)));
    var h = try Harness.init(gpa, functions);
    defer h.deinit();
    const types = &h.module.types;
    const field = types.get(Harness.holder).struct_.first_field;
    @constCast(types.fields.items(.ty))[field] = Harness.big;
    @constCast(h.module.layouts)[Harness.holder.index()] = types.layoutOf(Harness.holder);
    try testing.expectEqual(@as(u32, 24), types.fieldOffset(Harness.holder, 1));
    try testing.expect((try h.run()).ok);

    try nameColumnarCollection(types, gpa, Harness.big, .columnar_range);
    @constCast(types.fields.items(.layout))[field] = .columnar_range;
    @constCast(h.module.layouts)[Harness.holder.index()] = types.layoutOf(Harness.holder);
    try testing.expectEqual(@as(u32, 32), types.fieldOffset(Harness.holder, 1));
    const function = &functions[1];
    function.insts.items(.array_storage)[first.index()] = .columnar_range;
    function.insts.items(.data)[second_offset.index()].constant = 32;
    const accepted = try h.run();
    if (!accepted.ok) for (accepted.said) |said| std.debug.print("{s}\n", .{said.message});
    try testing.expect(accepted.ok);

    function.insts.items(.data)[second_offset.index()].constant = 24;
    const displaced = try h.run();
    try testing.expect(!displaced.ok);
    try expectSaid(displaced.said, "projection does not match its qualified record field");
    function.insts.items(.data)[second_offset.index()].constant = 32;

    function.insts.items(.data)[first.index()].field.part = .none;
    function.insts.items(.array_storage)[first.index()] = .ordinary;
    const hidden = try h.run();
    try testing.expect(!hidden.ok);
    try expectSaid(hidden.said, "projection does not match its qualified record field");

    @constCast(types.fields.items(.layout))[field] = .columnar_vec;
    const incompatible_field = try h.run();
    try testing.expect(!incompatible_field.ok);
    try expectSaid(incompatible_field.said, "does not carry the checked layouts of its columnar storage");
}

test "columnar Result payload projections verify their representation and placement" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var b = Builder.init(gpa);
    defer b.deinit();
    b.param_count = 1;
    const slot = try b.addLocal(Harness.either, .managed_address);
    const entry = try b.addBlock();
    const base = try b.addInst(entry, .{ .tag = .load, .result_role = .managed_address, .ty = Harness.either, .span = Span.empty, .data = .{ .local = slot } });
    const offset = try b.addInst(entry, .{ .tag = .constant, .ty = .u64, .span = Span.empty, .data = .{ .constant = 8 } });
    const projection = try b.addInst(entry, .{ .tag = .field_addr, .result_role = .managed_address, .ty = Harness.big, .span = Span.empty, .data = .{ .field = .{ .base = base, .offset = offset, .part = .at(0), .variant = .at(0) } } });
    const unit = try b.addInst(entry, .{ .tag = .constant, .ty = .unit, .span = Span.empty, .data = .{ .constant = 0 } });
    _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = unit } });

    const functions = try behindTheEntry(gpa, try b.finish(entry, .from(0)));
    var h = try Harness.init(gpa, functions);
    defer h.deinit();
    try testing.expect((try h.run()).ok);

    try nameColumnarResult(&h.module.types, gpa);

    @constCast(functions[1].slot_arrays)[slot.index()] = .columnar_range;
    functions[1].insts.items(.array_storage)[base.index()] = .columnar_range;
    functions[1].insts.items(.array_storage)[projection.index()] = .columnar_range;
    try testing.expect((try h.run()).ok);

    functions[1].insts.items(.array_storage)[projection.index()] = .ordinary;
    const ordinary = try h.run();
    try testing.expect(!ordinary.ok);
    try expectSaid(ordinary.said, "does not match its columnar sum payload");

    functions[1].insts.items(.array_storage)[projection.index()] = .columnar_range;
    functions[1].insts.items(.data)[offset.index()].constant = 0;
    const displaced = try h.run();
    try testing.expect(!displaced.ok);
    try expectSaid(displaced.said, "does not match its columnar sum payload");

    const data = functions[1].insts.items(.data);
    data[offset.index()].constant = 8;
    data[projection.index()].field.variant = .at(1);
    const wrong_variant = try h.run();
    try testing.expect(!wrong_variant.ok);
    try expectSaid(wrong_variant.said, "does not match its columnar sum payload");
    functions[1].insts.items(.array_storage)[projection.index()] = .ordinary;
    try testing.expect((try h.run()).ok);

    data[projection.index()].field.variant = .none;
    const unnamed = try h.run();
    try testing.expect(!unnamed.ok);
    try expectSaid(unnamed.said, "requires a verified growable columnar projection");
}

fn nameColumnarResult(types: *types_mod.Typing, gpa: std.mem.Allocator) !void {
    try nameColumnarCollection(types, gpa, Harness.big, .columnar_range);
    const declaration: node.DeclId = .at(1);
    const first_argument: u32 = @intCast(types.instance_args.len);
    const instances = try gpa.realloc(@constCast(types.instances), 2);
    instances[1] = .{ .decl = declaration, .first_arg = first_argument, .arg_count = 2, .ty = Harness.either, .template = Harness.either };
    types.instances = instances;
    types.instance_args = try std.mem.concat(gpa, TypeId, &.{ types.instance_args, &.{ Harness.big, Harness.big } });
    @constCast(types.instance_of)[Harness.either.index()] = 1;
    types.sum_declarations.result = declaration;
    const first_variant = types.get(Harness.either).enum_.first_variant;
    @constCast(types.variants.items(.name))[first_variant..][0..2].* = .{ "Ok", "Err" };
}

test "columnar Result formation and direct call preserve a checked payload" {
    try checkColumnarResultReturn(.at(0), .columnar_range);
}

test "columnar Result Err keeps ordinary payload storage across a direct call" {
    try checkColumnarResultReturn(.at(1), .ordinary);
}

fn checkColumnarResultReturn(variant: mir_mod.Inst.Variant, payload_storage: types_mod.ArrayStorage) !void {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var b = Builder.init(gpa);
    defer b.deinit();
    b.param_count = 1;
    b.return_type = Harness.either;
    const parameter = try b.addLocal(Harness.big, .managed_address);
    const slot = try b.addLocal(Harness.either, .value);
    const entry = try b.addBlock();
    const source = try b.addInst(entry, .{ .tag = .load, .result_role = .managed_address, .ty = Harness.big, .span = Span.empty, .data = .{ .local = parameter } });
    const base = try b.addInst(entry, .{ .tag = .addr_of, .result_role = .managed_address, .ty = Harness.either, .span = Span.empty, .data = .{ .local = slot } });
    const tag = try b.addInst(entry, .{ .tag = .constant, .ty = Layout.tag_type, .span = Span.empty, .data = .{ .constant = variant.index() } });
    _ = try b.addInst(entry, .{ .tag = .store_indirect, .ty = Layout.tag_type, .span = Span.empty, .data = .{ .binary = .{ .lhs = base, .rhs = tag } } });
    const offset = try b.addInst(entry, .{ .tag = .constant, .ty = .u64, .span = Span.empty, .data = .{ .constant = 8 } });
    const payload = try b.addInst(entry, .{ .tag = .field_addr, .result_role = .managed_address, .ty = Harness.big, .span = Span.empty, .data = .{ .field = .{ .base = base, .offset = offset, .part = .at(0), .variant = variant } } });
    _ = try b.addInst(entry, .{ .tag = .copy_value, .ty = Harness.big, .span = Span.empty, .data = .{ .binary = .{ .lhs = payload, .rhs = source } } });
    _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = base } });

    var relay = Builder.init(gpa);
    defer relay.deinit();
    relay.param_count = 1;
    relay.return_type = Harness.either;
    const relay_parameter = try relay.addLocal(Harness.big, .managed_address);
    const relay_entry = try relay.addBlock();
    const relay_input = try relay.addInst(relay_entry, .{ .tag = .load, .result_role = .managed_address, .ty = Harness.big, .span = Span.empty, .data = .{ .local = relay_parameter } });
    const call = try relay.addCall(relay_entry, .managed_address, Harness.either, Span.empty, .at(1), &.{relay_input});
    const forwarded = try relay.addCall(relay_entry, .managed_address, Harness.either, Span.empty, .at(3), &.{call});
    _ = try relay.setTerminator(relay_entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = forwarded } });

    var identity = Builder.init(gpa);
    defer identity.deinit();
    identity.param_count = 1;
    identity.return_type = Harness.either;
    const identity_parameter = try identity.addLocal(Harness.either, .managed_address);
    const identity_entry = try identity.addBlock();
    const identity_input = try identity.addInst(identity_entry, .{ .tag = .load, .result_role = .managed_address, .ty = Harness.either, .span = Span.empty, .data = .{ .local = identity_parameter } });
    _ = try identity.setTerminator(identity_entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = identity_input } });

    const functions = try gpa.realloc(try behindTheEntry(gpa, try b.finish(entry, .from(0))), 4);
    functions[2] = try relay.finish(relay_entry, .from(0));
    functions[3] = try identity.finish(identity_entry, .from(0));
    var h = try Harness.init(gpa, functions);
    defer h.deinit();
    try testing.expect((try h.run()).ok);
    try nameColumnarResult(&h.module.types, gpa);
    const function = &functions[1];
    function.return_array = .columnar_range;
    @constCast(function.slot_arrays)[slot.index()] = .columnar_range;
    function.insts.items(.array_storage)[base.index()] = .columnar_range;
    @constCast(function.slot_arrays)[parameter.index()] = payload_storage;
    for ([_]InstId{ source, payload }) |inst| function.insts.items(.array_storage)[inst.index()] = payload_storage;
    functions[2].return_array = .columnar_range;
    @constCast(functions[2].slot_arrays)[relay_parameter.index()] = payload_storage;
    functions[2].insts.items(.array_storage)[relay_input.index()] = payload_storage;
    for ([_]InstId{ call, forwarded }) |result| functions[2].insts.items(.array_storage)[result.index()] = .columnar_range;
    functions[3].return_array = .columnar_range;
    @constCast(functions[3].slot_arrays)[identity_parameter.index()] = .columnar_range;
    functions[3].insts.items(.array_storage)[identity_input.index()] = .columnar_range;
    const accepted = try h.run();
    if (!accepted.ok) for (accepted.said) |said| std.debug.print("{s}\n", .{said.message});
    try testing.expect(accepted.ok);

    functions[2].insts.items(.array_storage)[call.index()] = .ordinary;
    const lost_result = try h.run();
    try testing.expect(!lost_result.ok);
    try expectSaid(lost_result.said, "call result uses a different physical layout from its target");
    functions[2].insts.items(.array_storage)[call.index()] = .columnar_range;

    @constCast(functions[3].slot_arrays)[identity_parameter.index()] = .ordinary;
    functions[3].insts.items(.array_storage)[identity_input.index()] = .ordinary;
    const lost_argument = try h.run();
    try testing.expect(!lost_argument.ok);
    try expectSaid(lost_argument.said, "passes managed address argument 0 with a different physical layout");
    @constCast(functions[3].slot_arrays)[identity_parameter.index()] = .columnar_range;
    functions[3].insts.items(.array_storage)[identity_input.index()] = .columnar_range;

    const wrong_storage: types_mod.ArrayStorage = if (payload_storage == .ordinary) .columnar_range else .ordinary;
    @constCast(function.slot_arrays)[parameter.index()] = wrong_storage;
    function.insts.items(.array_storage)[source.index()] = wrong_storage;
    const incompatible = try h.run();
    try testing.expect(!incompatible.ok);
    try expectSaid(incompatible.said, "copies between incompatible physical layouts");
}

test "columnar Option None returns through the qualified result buffer" {
    try checkColumnarOptionReturn(false);
}

test "columnar Option Some returns its checked columnar descriptor" {
    try checkColumnarOptionReturn(true);
}

fn checkColumnarOptionReturn(some: bool) !void {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var b = Builder.init(gpa);
    defer b.deinit();
    b.return_type = Harness.either;
    b.param_count = @intFromBool(some);
    const parameter = if (some) try b.addLocal(Harness.big, .managed_address) else null;
    const slot = try b.addLocal(Harness.either, .value);
    const entry = try b.addBlock();
    const base = try b.addInst(entry, .{ .tag = .addr_of, .result_role = .managed_address, .ty = Harness.either, .span = Span.empty, .data = .{ .local = slot } });
    const tag = try b.addInst(entry, .{ .tag = .constant, .ty = Layout.tag_type, .span = Span.empty, .data = .{ .constant = @intFromBool(some) } });
    _ = try b.addInst(entry, .{ .tag = .store_indirect, .ty = Layout.tag_type, .span = Span.empty, .data = .{ .binary = .{ .lhs = base, .rhs = tag } } });
    const payload = if (some) blk: {
        const source = try b.addInst(entry, .{ .tag = .load, .result_role = .managed_address, .ty = Harness.big, .span = Span.empty, .data = .{ .local = parameter.? } });
        const offset = try b.addInst(entry, .{ .tag = .constant, .ty = .u64, .span = Span.empty, .data = .{ .constant = 8 } });
        const destination = try b.addInst(entry, .{ .tag = .field_addr, .result_role = .managed_address, .ty = Harness.big, .span = Span.empty, .data = .{ .field = .{ .base = base, .offset = offset, .part = .at(0), .variant = .at(1) } } });
        _ = try b.addInst(entry, .{ .tag = .copy_value, .ty = Harness.big, .span = Span.empty, .data = .{ .binary = .{ .lhs = destination, .rhs = source } } });
        break :blk .{ .source = source, .destination = destination };
    } else null;
    _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = base } });

    const functions = try behindTheEntry(gpa, try b.finish(entry, .from(0)));
    var h = try Harness.init(gpa, functions);
    defer h.deinit();
    const types = &h.module.types;
    try nameColumnarResult(types, gpa);
    types.sum_declarations = .{ .option = types.sum_declarations.result };
    @constCast(types.instances)[1].arg_count = 1;
    const first_variant = types.get(Harness.either).enum_.first_variant;
    @constCast(types.variants.items(.name))[first_variant..][0..2].* = .{ "None", "Some" };
    @constCast(types.variants.items(.field_count))[first_variant] = 0;

    const function = &functions[1];
    function.return_array = .columnar_range;
    @constCast(function.slot_arrays)[slot.index()] = .columnar_range;
    function.insts.items(.array_storage)[base.index()] = .columnar_range;
    if (payload) |copy| {
        @constCast(function.slot_arrays)[parameter.?.index()] = .columnar_range;
        function.insts.items(.array_storage)[copy.source.index()] = .columnar_range;
        function.insts.items(.array_storage)[copy.destination.index()] = .columnar_range;
    }
    const accepted = try h.run();
    if (!accepted.ok) for (accepted.said) |said| std.debug.print("{s}\n", .{said.message});
    try testing.expect(accepted.ok);
    const layout = types.columnarSumLayout(function.returnStorage()).?;
    try testing.expect(layout.layout.size > h.module.layoutOf(function.return_type).size);
    try testing.expectEqual(@as(u32, 1), layout.variant);
    if (payload) |copy| {
        @constCast(function.slot_arrays)[parameter.?.index()] = .ordinary;
        function.insts.items(.array_storage)[copy.source.index()] = .ordinary;
        const incompatible = try h.run();
        try testing.expect(!incompatible.ok);
        try expectSaid(incompatible.said, "copies between incompatible physical layouts");
    }
}

fn checkColumnarDescriptorCall(mode: types_mod.ArrayStorage) !void {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    const descriptor = Harness.big;

    var caller = Builder.init(gpa);
    defer caller.deinit();
    caller.param_count = 1;
    caller.return_type = descriptor;
    const slot = try caller.addLocal(descriptor, .value);
    const local = try caller.addLocal(descriptor, .value);
    const entry = try caller.addBlock();
    const input = try caller.addInst(entry, .{ .tag = .addr_of, .result_role = .managed_address, .ty = descriptor, .span = Span.empty, .data = .{ .local = slot } });
    const destination = try caller.addInst(entry, .{ .tag = .addr_of, .result_role = .managed_address, .ty = descriptor, .span = Span.empty, .data = .{ .local = local } });
    _ = try caller.addInst(entry, .{ .tag = .move_value, .ty = descriptor, .span = Span.empty, .data = .{ .binary = .{ .lhs = destination, .rhs = input } } });
    const call = try caller.addCall(entry, .managed_address, descriptor, Span.empty, .at(2), &.{destination});
    _ = try caller.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = call } });

    var callee = Builder.init(gpa);
    defer callee.deinit();
    callee.param_count = 1;
    callee.return_type = descriptor;
    const parameter = try callee.addLocal(descriptor, .value);
    const body = try callee.addBlock();
    const returned = try callee.addInst(body, .{ .tag = .addr_of, .result_role = .managed_address, .ty = descriptor, .span = Span.empty, .data = .{ .local = parameter } });
    _ = try callee.setTerminator(body, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = returned } });

    const functions = try gpa.realloc(try behindTheEntry(gpa, try caller.finish(entry, .from(0))), 3);
    functions[2] = try callee.finish(body, .from(0));
    const sink_argument: Harness.Shape = .{ .conventions = &.{.sink} };
    var h = try Harness.initShaped(gpa, functions, &.{ .{}, sink_argument, sink_argument });
    defer h.deinit();
    try testing.expect((try h.run()).ok);

    try nameColumnarCollection(&h.module.types, gpa, descriptor, mode);
    try testing.expect(h.module.types.storageLayout(.{ .ty = descriptor, .array = mode }) != null);

    @constCast(functions[1].slot_arrays)[slot.index()] = mode;
    @constCast(functions[1].slot_arrays)[local.index()] = mode;
    functions[1].insts.items(.array_storage)[input.index()] = mode;
    functions[1].insts.items(.array_storage)[destination.index()] = mode;
    functions[1].insts.items(.array_storage)[call.index()] = mode;
    functions[1].return_array = mode;
    @constCast(functions[2].slot_arrays)[parameter.index()] = mode;
    functions[2].insts.items(.array_storage)[returned.index()] = mode;
    functions[2].return_array = mode;
    const accepted = try h.run();
    if (!accepted.ok) for (accepted.said) |said| std.debug.print("{s}\n", .{said.message});
    try testing.expect(accepted.ok);

    var output: std.Io.Writer.Allocating = .init(gpa);
    defer output.deinit();
    try @import("dump.zig").dumpMir(&output.writer, &h.module, &functions[1]);
    const name = h.module.types.nameOf(descriptor);
    for ([_][]const u8{ "result", "local $0", "move_value", "call" }) |operation| {
        const qualified = try std.fmt.allocPrint(gpa, "{s} @soa {s}", .{ operation, name });
        try testing.expect(std.mem.indexOf(u8, output.written(), qualified) != null);
    }

    @constCast(functions[1].slot_arrays)[local.index()] = .ordinary;
    functions[1].insts.items(.array_storage)[destination.index()] = .ordinary;
    const incompatible_local = try h.run();
    try testing.expect(!incompatible_local.ok);
    try expectSaid(incompatible_local.said, "copies between incompatible physical layouts");
    @constCast(functions[1].slot_arrays)[local.index()] = mode;
    functions[1].insts.items(.array_storage)[destination.index()] = mode;

    @constCast(functions[2].slot_arrays)[parameter.index()] = .ordinary;
    functions[2].insts.items(.array_storage)[returned.index()] = .ordinary;
    const mismatch = try h.run();
    try testing.expect(!mismatch.ok);
    try expectSaid(mismatch.said, "passes managed address argument 0 with a different physical layout");

    @constCast(functions[2].slot_arrays)[parameter.index()] = mode;
    functions[2].insts.items(.array_storage)[returned.index()] = mode;
    functions[1].insts.items(.array_storage)[call.index()] = .ordinary;
    const incompatible_result = try h.run();
    try testing.expect(!incompatible_result.ok);
    try expectSaid(incompatible_result.said, "call result uses a different physical layout from its target");

    functions[1].insts.items(.array_storage)[call.index()] = mode;
    h.module.exported_as = try gpa.dupe([]const u8, &.{ "", "", try gpa.dupe(u8, "expose_range") });
    const exported = try h.run();
    try testing.expect(!exported.ok);
    try expectSaid(exported.said, "exposes a growable columnar layout at an external boundary");
}

test "columnar descriptor results preserve the layout of an incoming observation" {
    try checkColumnarDescriptorObservation(.columnar_range, false);
}

test "columnar vector descriptor results preserve the layout of an incoming observation" {
    try checkColumnarDescriptorObservation(.columnar_vec, false);
}

test "columnar Result observation preserves the referent layout across direct calls" {
    try checkColumnarDescriptorObservation(.columnar_range, true);
}

fn checkColumnarDescriptorObservation(mode: types_mod.ArrayStorage, sum: bool) !void {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    const observation = Harness.big_borrow;

    var caller = Builder.init(gpa);
    defer caller.deinit();
    caller.return_type = observation;
    caller.param_count = 1;
    const caller_slot = try caller.addLocal(observation, .value);
    const entry = try caller.addBlock();
    const input = try caller.addInst(entry, .{ .tag = .load, .ty = observation, .span = Span.empty, .data = .{ .local = caller_slot } });
    const observed_sum = if (sum) try caller.addInst(entry, .{ .tag = .observe, .result_role = .managed_address, .ty = Harness.either, .span = Span.empty, .data = .{ .unary = input } }) else null;
    const forwarded = if (observed_sum) |address| blk: {
        _ = try caller.addInst(entry, .{ .tag = .load_indirect, .ty = Layout.tag_type, .span = Span.empty, .data = .{ .unary = address } });
        break :blk try caller.addInst(entry, .{ .tag = .borrow, .ty = observation, .span = Span.empty, .data = .{ .unary = address } });
    } else input;
    const call = try caller.addCall(entry, .value, observation, Span.empty, .at(2), &.{forwarded});
    _ = try caller.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = call } });

    var callee = Builder.init(gpa);
    defer callee.deinit();
    callee.return_type = observation;
    callee.param_count = 1;
    const callee_slot = try callee.addLocal(observation, .value);
    const body = try callee.addBlock();
    const result = try callee.addInst(body, .{ .tag = .load, .ty = observation, .span = Span.empty, .data = .{ .local = callee_slot } });
    _ = try callee.setTerminator(body, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = result } });

    const functions = try gpa.realloc(try behindTheEntry(gpa, try caller.finish(entry, .from(0))), 3);
    functions[2] = try callee.finish(body, .from(0));
    var h = try Harness.init(gpa, functions);
    defer h.deinit();
    if (sum) @constCast(h.module.types.pool)[observation.index()].borrow.referent = Harness.either;
    try testing.expect((try h.run()).ok);

    if (sum) {
        try nameColumnarResult(&h.module.types, gpa);
    } else {
        try nameColumnarCollection(&h.module.types, gpa, Harness.big, mode);
    }
    try testing.expect(h.module.types.storageLayout(.{ .ty = observation, .array = mode }) != null);
    for (functions[1..3]) |*function| {
        @constCast(function.slot_arrays)[0] = mode;
        function.return_array = mode;
    }
    for ([_]InstId{ input, forwarded, call }) |id| functions[1].insts.items(.array_storage)[id.index()] = mode;
    if (observed_sum) |address| functions[1].insts.items(.array_storage)[address.index()] = mode;
    functions[2].insts.items(.array_storage)[result.index()] = mode;
    const accepted = try h.run();
    if (!accepted.ok) for (accepted.said) |said| std.debug.print("{s}\n", .{said.message});
    try testing.expect(accepted.ok);

    if (observed_sum) |address| {
        functions[1].insts.items(.array_storage)[address.index()] = .ordinary;
        const erased_observation = try h.run();
        try testing.expect(!erased_observation.ok);
        try expectSaid(erased_observation.said, "changes physical layout through an observation");
        functions[1].insts.items(.array_storage)[address.index()] = mode;

        functions[1].insts.items(.array_storage)[forwarded.index()] = .ordinary;
        const erased_reborrow = try h.run();
        try testing.expect(!erased_reborrow.ok);
        try expectSaid(erased_reborrow.said, "changes physical layout through an observation");
        functions[1].insts.items(.array_storage)[forwarded.index()] = mode;
    }

    functions[1].insts.items(.array_storage)[call.index()] = .ordinary;
    const mismatch = try h.run();
    try testing.expect(!mismatch.ok);
    try expectSaid(mismatch.said, "call result uses a different physical layout from its target");

    functions[1].insts.items(.array_storage)[call.index()] = mode;
    functions[2].insts.items(.array_storage)[result.index()] = .ordinary;
    const erased_return = try h.run();
    try testing.expect(!erased_return.ok);
    try expectSaid(erased_return.said, "returns a value with a different physical layout");

    functions[2].insts.items(.array_storage)[result.index()] = mode;
    h.module.exported_as = try gpa.dupe([]const u8, &.{ "", "", try gpa.dupe(u8, "expose_range_result") });
    const exported = try h.run();
    try testing.expect(!exported.ok);
    try expectSaid(exported.said, "signature result exposes a growable columnar layout at an external boundary");
}

test "growable columnar storage cannot pass the fixed column verifier" {
    const gpa = testing.allocator;
    var b = Builder.init(gpa);
    defer b.deinit();
    const slot = try b.addLocal(Harness.callback_array, .value);
    const entry = try b.addBlock();
    const unit = try b.addInst(entry, .{ .tag = .constant, .ty = .unit, .span = Span.empty, .data = .{ .constant = 0 } });
    _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = unit } });
    var h = try Harness.init(gpa, try oneFunction(gpa, try b.finish(entry, .from(0))));
    defer h.deinit();
    try testing.expect((try h.run()).ok);

    for ([_]types_mod.ArrayStorage{ .columnar_range, .columnar_vec }) |mode| {
        @constCast(h.module.functions[0].slot_arrays)[slot.index()] = mode;
        const mutated = try h.run();
        try testing.expect(!mutated.ok);
        try expectSaid(mutated.said, "does not carry the checked layouts of its columnar storage");
    }
}

test "a direct call requires the callee's physical array layout" {
    const gpa = testing.allocator;
    const array = Harness.callback_array;
    var caller = Builder.init(gpa);
    defer caller.deinit();
    const entry = try caller.addBlock();
    const slot = try caller.addStorageLocal(.{ .ty = array, .array = .columnar }, .value);
    const input = try caller.addInst(entry, .{ .tag = .addr_of, .result_role = .managed_address, .ty = array, .array_storage = .columnar, .span = Span.empty, .data = .{ .local = slot } });
    const call = try caller.addCall(entry, .value, .unit, Span.empty, FunctionId.at(1), &.{input});
    _ = try caller.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = call } });

    var callee = Builder.init(gpa);
    defer callee.deinit();
    const body = try callee.addBlock();
    callee.param_count = 1;
    _ = try callee.addLocal(array, .managed_address);
    const unit = try callee.addInst(body, .{ .tag = .constant, .ty = .unit, .span = Span.empty, .data = .{ .constant = 0 } });
    _ = try callee.setTerminator(body, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = unit } });

    const functions = try gpa.alloc(Mir, 2);
    functions[0] = try caller.finish(entry, .from(0));
    functions[1] = try callee.finish(body, .from(0));
    var h = try Harness.init(gpa, functions);
    defer h.deinit();
    const result = try h.run();
    try testing.expect(!result.ok);
    try expectSaid(result.said, "passes managed address argument 0 with a different physical layout");
}

test "columnar direct ABI reads the physical parameter and return layouts" {
    const gpa = testing.allocator;
    const array = Harness.callback_array;
    var b = Builder.init(gpa);
    defer b.deinit();
    const layout: types_mod.StorageType = .{ .ty = array, .array = .columnar };
    b.return_type = array;
    b.return_array = .columnar;
    b.param_count = 1;
    const slot = try b.addStorageLocal(layout, .value);
    const entry = try b.addBlock();
    const address = try b.addInst(entry, .{ .tag = .addr_of, .result_role = .managed_address, .ty = array, .array_storage = .columnar, .span = Span.empty, .data = .{ .local = slot } });
    _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = address } });
    var h = try Harness.init(gpa, try behindTheEntry(gpa, try b.finish(entry, .from(0))));
    defer h.deinit();
    const function: FunctionId = .at(1);

    // Isolate which table the ABI consults. The physical array still has
    // aggregate storage when the ordinary layout lookup says scalar.
    @constCast(h.module.layouts)[array.index()] = Layout.scalar;
    try testing.expect(!h.module.returnsByAddress(array));
    try testing.expect(h.module.returnsIndirectly(function));
    try testing.expect(h.module.arrivesByAddress(h.module.functionOf(function), 0));
}

test "columnar modes are not ordinary callable layouts" {
    const gpa = testing.allocator;
    var b = Builder.init(gpa);
    defer b.deinit();
    b.param_count = 1;
    const parameter = try b.addLocal(Harness.callback_array, .managed_address);
    const local = try b.addLocal(Harness.callback_array, .value);
    const entry = try b.addBlock();
    const unit = try b.addInst(entry, .{ .tag = .constant, .ty = .unit, .span = Span.empty, .data = .{ .constant = 0 } });
    _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = unit } });
    var body = try b.finish(entry, .from(0));
    defer body.deinit(gpa);
    const slots = @constCast(body.slot_arrays);
    try testing.expect(body.hasOrdinaryCallableLayout());
    for ([_]types_mod.ArrayStorage{ .columnar, .columnar_range, .columnar_vec }) |mode| {
        slots[local.index()] = mode;
        try testing.expect(body.hasOrdinaryCallableLayout());
        slots[parameter.index()] = mode;
        try testing.expect(!body.hasOrdinaryCallableLayout());
        slots[parameter.index()] = .ordinary;
        body.return_array = mode;
        try testing.expect(!body.hasOrdinaryCallableLayout());
        body.return_array = .ordinary;
    }
}

test "an indirect return requires the declared physical array layout" {
    const gpa = testing.allocator;
    const array = Harness.callback_array;
    var b = Builder.init(gpa);
    defer b.deinit();
    b.return_type = array;
    b.return_array = .columnar;
    const entry = try b.addBlock();
    const slot = try b.addLocal(array, .value);
    const addr = try b.addInst(entry, .{ .tag = .addr_of, .result_role = .managed_address, .ty = array, .span = Span.empty, .data = .{ .local = slot } });
    _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = addr } });

    var h = try Harness.init(gpa, try behindTheEntry(gpa, try b.finish(entry, .from(0))));
    defer h.deinit();
    const result = try h.run();
    try testing.expect(!result.ok);
    try expectSaid(result.said, "returns an address with a different physical layout");
}

test "a copy sized from the wrong end is reported at the narrow end" {
    const gpa = testing.allocator;

    var b = Builder.init(gpa);
    defer b.deinit();
    b.return_type = .u8;
    // Two slots, one of them a scalar, and a copy of the whole structure into
    // it. This is the assignment whose width came from the right-hand side:
    // the destination is eight bytes and twenty-four are written.
    const wide = try b.addLocal(Harness.big, .value);
    const narrow = try b.addLocal(.u64, .value);
    const entry = try b.addBlock();
    const src = try b.addInst(entry, .{ .tag = .addr_of, .result_role = .managed_address, .ty = Harness.big, .span = Span.empty, .data = .{ .local = wide } });
    const dst = try b.addInst(entry, .{ .tag = .addr_of, .result_role = .managed_address, .ty = .u64, .span = Span.empty, .data = .{ .local = narrow } });
    _ = try b.addInst(entry, .{ .tag = .copy_value, .ty = Harness.big, .span = Span.empty, .data = .{ .binary = .{ .lhs = dst, .rhs = src } } });
    const v = try b.addInst(entry, .{ .tag = .load, .ty = .u64, .span = Span.empty, .data = .{ .local = narrow } });
    _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = v } });

    var h = try Harness.init(gpa, try oneFunction(gpa, try b.finish(entry, .from(0))));
    defer h.deinit();

    const got = try h.run();
    try testing.expect(!got.ok);
    try expectSaid(got.said, "copies into 24 byte(s) at offset 0");
}

test "a call lending less than the callee reaches is reported" {
    const gpa = testing.allocator;

    // The callee takes an aggregate by address and reads its last field.
    var callee = Builder.init(gpa);
    defer callee.deinit();
    callee.return_type = .i64;
    callee.param_count = 1;
    _ = try callee.addLocal(Harness.big, .managed_address);
    const cb = try callee.addBlock();
    const p = try callee.addInst(cb, .{ .tag = .load, .result_role = .managed_address, .ty = Harness.big, .span = Span.empty, .data = .{ .local = LocalId.at(0) } });
    _ = try callee.setTerminator(cb, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = p } });

    // The caller lends a UInt64 scalar slot, whose storage extent is eight.
    var caller = Builder.init(gpa);
    defer caller.deinit();
    caller.return_type = .u8;
    const slot = try caller.addLocal(.u64, .value);
    const eb = try caller.addBlock();
    const at = try caller.addInst(eb, .{ .tag = .addr_of, .result_role = .managed_address, .ty = .u64, .span = Span.empty, .data = .{ .local = slot } });
    const call = try caller.addCall(eb, .value, .i64, Span.empty, FunctionId.at(1), &.{at});
    _ = try caller.setTerminator(eb, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = call } });

    const functions = try gpa.alloc(Mir, 2);
    functions[0] = try caller.finish(eb, .from(0));
    functions[1] = try callee.finish(cb, .from(0));

    var h = try Harness.init(gpa, functions);
    defer h.deinit();

    const got = try h.run();
    try testing.expect(!got.ok);
    try expectSaid(got.said, "lends 24 byte(s) at offset 0 of a slot in this frame, which has 8");
}

test "an indirect call lending a read parameter kept in place less than it reaches is reported" {
    const gpa = testing.allocator;
    var caller = Builder.init(gpa);
    defer caller.deinit();
    caller.signature = Harness.nullary_callable;
    caller.return_type = .u8;
    _ = try caller.addLocal(.u8, .value);
    const entry = try caller.addBlock();
    const callee = try caller.addFunctionAddr(entry, Harness.callable, Span.empty, FunctionId.at(1));
    const slot = try caller.addInst(entry, .{ .tag = .addr_of, .result_role = .managed_address, .ty = .u8, .span = Span.empty, .data = .{ .local = .at(0) } });
    // One byte past the slot's single byte: the parameter reaches a byte the
    // slot does not have.
    const past = try caller.addInst(entry, .{ .tag = .constant, .ty = .u64, .span = Span.empty, .data = .{ .constant = 1 } });
    const lent = try caller.addInst(entry, .{ .tag = .field_addr, .result_role = .managed_address, .ty = .u8, .span = Span.empty, .data = .{ .field = .{ .base = slot, .offset = past } } });
    const call = try caller.addIndirectCall(entry, .value, .u8, Span.empty, callee, &.{lent});
    _ = try caller.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = call } });
    const functions = try gpa.dupe(Mir, &.{
        try caller.finish(entry, .from(0)),
        try pointerTarget(gpa, Harness.callable, .{ .ty = .u8, .role = .managed_address }),
    });
    var h = try Harness.init(gpa, functions);
    defer h.deinit();
    // The callable's `read` parameter is kept in place, so it arrives by
    // address although a byte is not an aggregate.
    @constCast(h.module.types.callable_params)[0].stable_address = true;

    const result = try h.run();
    try testing.expect(!result.ok);
    try expectSaid(result.said, "lends 1 byte(s) at offset 1");
}

test "an access through a lent address is bounded by what the parameter names" {
    const gpa = testing.allocator;

    var b = Builder.init(gpa);
    defer b.deinit();
    b.return_type = .i64;
    b.param_count = 1;
    _ = try b.addLocal(Harness.big, .managed_address);
    const entry = try b.addBlock();
    const at = try b.addInst(entry, .{ .tag = .load, .result_role = .managed_address, .ty = Harness.big, .span = Span.empty, .data = .{ .local = LocalId.at(0) } });
    const off = try b.addInst(entry, .{ .tag = .constant, .ty = .u64, .span = Span.empty, .data = .{ .constant = 24 } });
    const part = try b.addInst(entry, .{ .tag = .field_addr, .result_role = .managed_address, .ty = Harness.big, .span = Span.empty, .data = .{ .field = .{ .base = at, .offset = off } } });
    const v = try b.addInst(entry, .{ .tag = .load_indirect, .ty = .i64, .span = Span.empty, .data = .{ .unary = part } });
    _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = v } });

    var h = try Harness.init(gpa, try oneFunction(gpa, try b.finish(entry, .from(0))));
    defer h.deinit();

    const got = try h.run();
    try testing.expect(!got.ok);
    try expectSaid(got.said, "reads 8 byte(s) at offset 24 of an object a caller lent, which has 24");
}

test "a type with no layout entry is reported rather than treated as a register" {
    const gpa = testing.allocator;

    var b = Builder.init(gpa);
    defer b.deinit();
    b.return_type = .u8;
    const entry = try b.addBlock();
    // A handle past everything the module describes, which is what a pass
    // interning a type after the table was built would leave behind.
    const v = try b.addInst(entry, .{
        .tag = .constant,
        .ty = @enumFromInt(TypeId.builtins.len + 40),
        .span = Span.empty,
        .data = .{ .constant = 0 },
    });
    _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = v } });

    var h = try Harness.init(gpa, try oneFunction(gpa, try b.finish(entry, .from(0))));
    defer h.deinit();

    const got = try h.run();
    try testing.expect(!got.ok);
    try expectSaid(got.said, "and the module describes");
}

test "an aggregate slot is not accessed by name" {
    const gpa = testing.allocator;

    var b = Builder.init(gpa);
    defer b.deinit();
    b.return_type = .u8;
    // Aggregate storage is canonical bytes reached through an address. Even
    // though this structure has a non-zero extent, no scalar named `store` may
    // reinterpret those bytes as one computation value.
    const slot = try b.addLocal(Harness.pair, .value);
    const entry = try b.addBlock();
    const k = try b.addInst(entry, .{ .tag = .constant, .ty = .u8, .span = Span.empty, .data = .{ .constant = 0 } });
    _ = try b.addInst(entry, .{ .tag = .store, .ty = Harness.pair, .span = Span.empty, .data = .{ .store = .{ .local = slot, .value = k } } });
    _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = k } });

    var h = try Harness.init(gpa, try oneFunction(gpa, try b.finish(entry, .from(0))));
    defer h.deinit();

    const got = try h.run();
    try testing.expect(!got.ok);
    try expectSaid(got.said, "aggregate slot $0 written through a named access, and it holds 2 byte(s)");
}

test "a call passing a value of no type where bytes are read is reported" {
    const gpa = testing.allocator;

    // What a default the checker never typed lowers to: a constant carrying
    // poison, handed to a parameter the callee reads through.
    var callee = Builder.init(gpa);
    defer callee.deinit();
    callee.return_type = .i64;
    callee.param_count = 1;
    _ = try callee.addLocal(Harness.big, .managed_address);
    const cb = try callee.addBlock();
    const p = try callee.addInst(cb, .{ .tag = .load, .result_role = .managed_address, .ty = Harness.big, .span = Span.empty, .data = .{ .local = LocalId.at(0) } });
    _ = try callee.setTerminator(cb, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = p } });

    var caller = Builder.init(gpa);
    defer caller.deinit();
    caller.return_type = .u8;
    const eb = try caller.addBlock();
    const v = try caller.addInst(eb, .{ .tag = .constant, .ty = .poison, .span = Span.empty, .data = .{ .constant = 1 } });
    const call = try caller.addCall(eb, .value, .i64, Span.empty, FunctionId.at(1), &.{v});
    _ = try caller.setTerminator(eb, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = call } });

    const functions = try gpa.alloc(Mir, 2);
    functions[0] = try caller.finish(eb, .from(0));
    functions[1] = try callee.finish(cb, .from(0));

    var h = try Harness.init(gpa, functions);
    defer h.deinit();

    const got = try h.run();
    try testing.expect(!got.ok);
    try expectSaid(got.said, "has an invalid computation representation");
}

test "a reachable value of no type is rejected even where a parameter holds none" {
    const gpa = testing.allocator;

    // What lowering does emit, and what the check above must not report: a
    // value with no bytes is produced rather than read, and the parameter it
    // fills has none for the callee to reach.
    var callee = Builder.init(gpa);
    defer callee.deinit();
    callee.return_type = .u8;
    callee.param_count = 1;
    _ = try callee.addLocal(Harness.empty, .value);
    const cb = try callee.addBlock();
    const k = try callee.addInst(cb, .{ .tag = .constant, .ty = .u8, .span = Span.empty, .data = .{ .constant = 0 } });
    _ = try callee.setTerminator(cb, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = k } });

    var caller = Builder.init(gpa);
    defer caller.deinit();
    caller.return_type = .u8;
    const eb = try caller.addBlock();
    const v = try caller.addInst(eb, .{ .tag = .constant, .ty = .poison, .span = Span.empty, .data = .{ .constant = 0 } });
    const call = try caller.addCall(eb, .value, .u8, Span.empty, FunctionId.at(1), &.{v});
    _ = try caller.setTerminator(eb, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = call } });

    const functions = try gpa.alloc(Mir, 2);
    functions[0] = try caller.finish(eb, .from(0));
    functions[1] = try callee.finish(cb, .from(0));

    // Taken by `sink`, so the slot holding nothing is a value slot.
    var h = try Harness.initShaped(gpa, functions, &.{ .{}, .{ .conventions = &.{.sink} } });
    defer h.deinit();

    const got = try h.run();
    try testing.expect(!got.ok);
    try expectSaid(got.said, "has an invalid computation representation");
}

test "a call in a block control never enters is not asked what it passes" {
    const gpa = testing.allocator;

    // What an argument that leaves the function lowers to: the call is emitted
    // after the `ret`, into a block nothing jumps to, and its arguments are the
    // placeholders lowering had for values that were never produced.
    var callee = Builder.init(gpa);
    defer callee.deinit();
    callee.return_type = .i64;
    callee.param_count = 1;
    _ = try callee.addLocal(Harness.big, .managed_address);
    const cb = try callee.addBlock();
    const p = try callee.addInst(cb, .{ .tag = .constant, .ty = .i64, .span = Span.empty, .data = .{ .constant = 0 } });
    _ = try callee.setTerminator(cb, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = p } });

    var caller = Builder.init(gpa);
    defer caller.deinit();
    caller.return_type = .u8;
    const eb = try caller.addBlock();
    const k = try caller.addInst(eb, .{ .tag = .constant, .ty = .u8, .span = Span.empty, .data = .{ .constant = 0 } });
    _ = try caller.setTerminator(eb, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = k } });

    const dead = try caller.addBlock();
    const v = try caller.addInst(dead, .{ .tag = .constant, .ty = .poison, .span = Span.empty, .data = .{ .constant = 1 } });
    const call = try caller.addCall(dead, .value, .i64, Span.empty, FunctionId.at(1), &.{v});
    _ = try caller.setTerminator(dead, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = call } });

    const functions = try gpa.alloc(Mir, 2);
    functions[0] = try caller.finish(eb, .from(0));
    functions[1] = try callee.finish(cb, .from(0));

    var h = try Harness.init(gpa, functions);
    defer h.deinit();

    try testing.expect((try h.run()).ok);
}

test "an invalid local representation is rejected" {
    const gpa = testing.allocator;
    var b = Builder.init(gpa);
    defer b.deinit();
    b.return_type = .u8;
    _ = try b.addLocal(.poison, .value);
    const entry = try b.addBlock();
    const zero = try b.addInst(entry, .{ .tag = .constant, .ty = .u8, .span = Span.empty, .data = .{ .constant = 0 } });
    _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = zero } });

    var h = try Harness.init(gpa, try oneFunction(gpa, try b.finish(entry, .from(0))));
    defer h.deinit();
    const got = try h.run();
    try testing.expect(!got.ok);
    try expectSaid(got.said, "slot $0 has an invalid storage representation");
}

test "a part with no bytes is not stored at a nonzero width" {
    const gpa = testing.allocator;

    var b = Builder.init(gpa);
    defer b.deinit();
    b.return_type = .u8;
    // The defect a `Maybe[()]` produced. The payload carries nothing and sits
    // at offset eight of an eight-byte object, so a store of any width at all
    // is past the end. The malformed instruction writes a UInt64's eight-byte
    // storage width there.
    const slot = try b.addLocal(Harness.maybe, .value);
    const entry = try b.addBlock();
    const base = try b.addInst(entry, .{ .tag = .addr_of, .result_role = .managed_address, .ty = Harness.maybe, .span = Span.empty, .data = .{ .local = slot } });
    const off = try b.addInst(entry, .{ .tag = .constant, .ty = .u64, .span = Span.empty, .data = .{ .constant = 8 } });
    const at = try b.addInst(entry, .{ .tag = .field_addr, .result_role = .managed_address, .ty = Harness.maybe, .span = Span.empty, .data = .{ .field = .{ .base = base, .offset = off } } });
    const k = try b.addInst(entry, .{ .tag = .constant, .ty = .u8, .span = Span.empty, .data = .{ .constant = 0 } });
    _ = try b.addInst(entry, .{ .tag = .store_indirect, .ty = .u64, .span = Span.empty, .data = .{ .binary = .{ .lhs = at, .rhs = k } } });
    _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = k } });

    var h = try Harness.init(gpa, try oneFunction(gpa, try b.finish(entry, .from(0))));
    defer h.deinit();

    const got = try h.run();
    try testing.expect(!got.ok);
    try expectSaid(got.said, "writes 8 byte(s) at offset 8 of a slot in this frame, which has 8");
}

test "an aggregate occupying no storage is copied by a blit of no bytes" {
    const gpa = testing.allocator;

    var b = Builder.init(gpa);
    defer b.deinit();
    b.return_type = .u8;
    // What lowering does emit for a value with no bytes, and what the check
    // above must not report. Copying none of them is a copy the machine makes
    // by doing nothing, where a load or a store of none is an instruction that
    // does not exist -- so the two are not the same question, and a check that
    // conflated them would report every empty aggregate the corpus holds.
    const slot = try b.addLocal(Harness.empty, .value);
    const other = try b.addLocal(Harness.empty, .value);
    const entry = try b.addBlock();
    const dst = try b.addInst(entry, .{ .tag = .addr_of, .result_role = .managed_address, .ty = Harness.empty, .span = Span.empty, .data = .{ .local = slot } });
    const src = try b.addInst(entry, .{ .tag = .addr_of, .result_role = .managed_address, .ty = Harness.empty, .span = Span.empty, .data = .{ .local = other } });
    _ = try b.addInst(entry, .{ .tag = .copy_value, .ty = Harness.empty, .span = Span.empty, .data = .{ .binary = .{ .lhs = dst, .rhs = src } } });
    const k = try b.addInst(entry, .{ .tag = .constant, .ty = .u8, .span = Span.empty, .data = .{ .constant = 0 } });
    _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = k } });

    var h = try Harness.init(gpa, try oneFunction(gpa, try b.finish(entry, .from(0))));
    defer h.deinit();

    const got = try h.run();
    try testing.expect(got.ok);
}

test "a block ending in something that is not a terminator is reported" {
    const gpa = testing.allocator;

    var b = Builder.init(gpa);
    defer b.deinit();
    b.return_type = .u8;
    const entry = try b.addBlock();
    const k = try b.addInst(entry, .{ .tag = .constant, .ty = .u8, .span = Span.empty, .data = .{ .constant = 0 } });
    _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = k } });

    const mir = try b.finish(entry, .from(0));
    // What `finish` refuses to build and what a later pass could still write:
    // the block's end is an ordinary instruction.
    const blocks = @constCast(mir.blocks);
    blocks[0].terminator = k;

    var h = try Harness.init(gpa, try oneFunction(gpa, mir));
    defer h.deinit();

    const got = try h.run();
    try testing.expect(!got.ok);
    try expectSaid(got.said, "which does not end a block");
}

test "a jump to a block that does not exist is reported" {
    const gpa = testing.allocator;

    var b = Builder.init(gpa);
    defer b.deinit();
    b.return_type = .u8;
    const entry = try b.addBlock();
    _ = try b.setTerminator(entry, .{ .tag = .jump, .ty = .unit, .span = Span.empty, .data = .{ .target = BlockId.at(7) } });

    var h = try Harness.init(gpa, try oneFunction(gpa, try b.finish(entry, .from(0))));
    defer h.deinit();

    const got = try h.run();
    try testing.expect(!got.ok);
    try expectSaid(got.said, "jumps to block 7");
}

test "an instruction reading one that does not exist is reported" {
    const gpa = testing.allocator;

    var b = Builder.init(gpa);
    defer b.deinit();
    b.return_type = .u8;
    const entry = try b.addBlock();
    _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = InstId.at(9) } });

    var h = try Harness.init(gpa, try oneFunction(gpa, try b.finish(entry, .from(0))));
    defer h.deinit();

    const got = try h.run();
    try testing.expect(!got.ok);
    try expectSaid(got.said, "reads %9");
}

test "two functions under one symbol are refused before they are emitted" {
    const gpa = testing.allocator;

    // Two functions that are each fine. What is wrong is the pair, which is
    // why no per-function check could see it.
    const functions = try gpa.alloc(Mir, 2);
    for (functions) |*f| {
        var b = Builder.init(gpa);
        defer b.deinit();
        b.return_type = .u8;
        const entry = try b.addBlock();
        const v = try b.addInst(entry, .{ .tag = .constant, .ty = .u8, .span = Span.empty, .data = .{ .constant = 1 } });
        _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = v } });
        f.* = try b.finish(entry, .from(0));
    }

    var h = try Harness.init(gpa, functions);
    defer h.deinit();
    // The harness numbers symbols apart, which is what a module the compiler
    // built looks like. This is the module it must not build. Two equal
    // strings rather than one shared pointer, because that is what lowering
    // produces: each symbol is spelled on its own and two can come out alike.
    gpa.free(h.module.names[1]);
    h.module.names[1] = try gpa.dupe(u8, h.module.names[0]);

    const got = try h.run();
    try testing.expect(!got.ok);
    try expectSaid(got.said, "are both named");
}

test "a slot named by no local is reported" {
    const gpa = testing.allocator;

    var b = Builder.init(gpa);
    defer b.deinit();
    b.return_type = .u8;
    const entry = try b.addBlock();
    const v = try b.addInst(entry, .{ .tag = .load, .ty = .u8, .span = Span.empty, .data = .{ .local = LocalId.at(4) } });
    _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = v } });

    var h = try Harness.init(gpa, try oneFunction(gpa, try b.finish(entry, .from(0))));
    defer h.deinit();

    const got = try h.run();
    try testing.expect(!got.ok);
    try expectSaid(got.said, "names slot $4");
}

test "a place reached through a field address carries the offset it was given" {
    const gpa = testing.allocator;

    var b = Builder.init(gpa);
    defer b.deinit();
    b.return_type = .u8;
    const slot = try b.addLocal(Harness.big, .value);
    const entry = try b.addBlock();
    const base = try b.addInst(entry, .{ .tag = .addr_of, .result_role = .managed_address, .ty = Harness.big, .span = Span.empty, .data = .{ .local = slot } });
    const o1 = try b.addInst(entry, .{ .tag = .constant, .ty = .u64, .span = Span.empty, .data = .{ .constant = 8 } });
    const a1 = try b.addInst(entry, .{ .tag = .field_addr, .result_role = .managed_address, .ty = Harness.big, .span = Span.empty, .data = .{ .field = .{ .base = base, .offset = o1 } } });
    // Twice, so the domain has to add rather than replace: 8 and 16 together
    // are past the end, and either alone is not.
    const o2 = try b.addInst(entry, .{ .tag = .constant, .ty = .u64, .span = Span.empty, .data = .{ .constant = 16 } });
    const a2 = try b.addInst(entry, .{ .tag = .field_addr, .result_role = .managed_address, .ty = Harness.big, .span = Span.empty, .data = .{ .field = .{ .base = a1, .offset = o2 } } });
    const v = try b.addInst(entry, .{ .tag = .load_indirect, .ty = .i64, .span = Span.empty, .data = .{ .unary = a2 } });
    _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = v } });

    var h = try Harness.init(gpa, try oneFunction(gpa, try b.finish(entry, .from(0))));
    defer h.deinit();

    const got = try h.run();
    try testing.expect(!got.ok);
    try expectSaid(got.said, "at offset 24 of a slot in this frame, which has 24");
}

/// Property: every module the compiler produces from a program it accepted
/// satisfies what emitting it assumes.
///
/// A false positive is the worst answer this pass can give. A violation is
/// reported without a rule code and under an exit status of its own, so a
/// legal program that trips one does not merely fail to compile -- it is told
/// it met a compiler defect, and no source-level rule names anything to fix.
/// The whole corpus is a standing check of this, but only over programs
/// somebody wrote, and the shapes nobody writes are where the arithmetic here
/// is least exercised.
///
/// The oracle costs nothing: the checker has already decided whether the
/// program is legal, so the only judgement in the loop is one the compiler
/// makes twice and must make the same way both times.
///
/// **The bytes are the generator's choice stream rather than source text.**
/// That is what the stream is for -- it is read one byte per decision so a
/// fuzzer can steer it, and every stream is a well-typed program by
/// construction, so every input reaches this pass. Random *source* does not:
/// the frontend refuses it, lowering never runs, and a target fed that way
/// would assert nothing while looking like it asserted something.
fn fuzzVerified(_: void, smith: *std.testing.Smith) anyerror!void {
    var buf: [64]u8 = undefined;
    const len = smith.slice(&buf);

    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    // Without tuples: this target checks the text on its own, with no library
    // beside it, and a tuple's type is the library's, so every program holding
    // one would be refused before anything is verified.
    const text = try generate.generate(gpa, buf[0..len], .{ .max_tuples = 0 });
    const source: Source = .{ .path = "generated.lin", .text = text };

    var sink = Sink.init(gpa);
    var interner: Interner = .empty;
    const tokens = try tokenize(gpa, &source, .from(0), &sink, &interner);
    var ast = try parse(gpa, &source, .from(0), tokens, &sink);
    var res = try resolveTree(gpa, &ast, &sink);
    var typing = try typecheckTree(gpa, &res, &sink);
    var cancelled = try checkOwnershipTree(gpa, &res, &typing, &sink);
    defer cancelled.deinit(gpa);

    // Whether the generator and the compiler agree about the language is the
    // conformance runner's question and it fails the run there. Here a program
    // the compiler refused has no code to verify, and asking about it would be
    // this target failing for somebody else's defect.
    if (sink.hasErrors()) return;

    const module = (try lowerTree(gpa, &res, &typing, &cancelled, &sink, .program)) orelse return error.SourceRejected;

    // Lowering is where monomorphisation happens, so it reports rules of its
    // own -- a width settled only once an instantiation exists. Same reason.
    if (sink.hasErrors()) return;

    if (try verify(gpa, &module, &sink)) return;

    std.debug.print("{s}\n", .{text});
    for (sink.items()) |d| std.debug.print("{s}\n", .{d.message});
    return error.AWellFormedModuleWasRefused;
}

test "fuzz: a module lowered from a program the compiler accepted verifies" {
    // Every input this property has ever failed on, replayed before any new one
    // is tried, so a defect the fuzzer found once cannot come back unnoticed.
    try std.testing.fuzz({}, fuzzVerified, .{ .corpus = @import("fuzz_corpus").verify });
}

test "every input the fuzzer found for the verifier still passes" {
    // Replayed here as well as handed to the fuzzer, because the two run at
    // different times: a search runs nightly and on a push, and this runs
    // whenever anyone builds.
    for (@import("fuzz_corpus").verify) |input| {
        var smith: std.testing.Smith = .{ .in = input };
        try fuzzVerified({}, &smith);
    }
}

test "typed storage address requires bounds for its concrete element" {
    const gpa = testing.allocator;
    const tag = mir_mod.Inst.Tag.storage_addr;
    for ([_]TypeId{ .u8, .unit, Harness.empty, .u64 }) |element| {
        var function = try checkedRawLoad(gpa, false, false, false);
        function.return_type = .u64;
        const terminator = function.blocks[0].terminator;
        const access = function.unaryOf(terminator);
        function.insts.items(.tag)[access.index()] = tag;
        function.insts.items(.result_role)[access.index()] = .managed_address;
        function.insts.items(.ty)[access.index()] = element;
        function.insts.items(.data)[terminator.index()].unary = InstId.at(0);
        var h = try Harness.init(gpa, try oneFunction(gpa, function));
        defer h.deinit();
        const got = try h.run();
        try testing.expectEqual(element == .u8, got.ok);
        if (element != .u8) try expectSaid(got.said, "raw access does not carry its checks");
    }
}

test "typed storage address separates element extent from alignment" {
    const gpa = testing.allocator;
    for ([_]u32{ 8, 24 }) |alignment_bytes| {
        var b = Builder.init(gpa);
        defer b.deinit();
        b.return_type = .u64;
        const entry = try b.addBlock();
        const base = try b.addInst(entry, .{ .tag = .constant, .ty = .u64, .span = Span.empty, .data = .{ .constant = 1024 } });
        const offset = try b.addInst(entry, .{ .tag = .constant, .ty = .u64, .span = Span.empty, .data = .{ .constant = 0 } });
        const width = try b.addInst(entry, .{ .tag = .constant, .ty = .u64, .span = Span.empty, .data = .{ .constant = 24 } });
        const end = try b.addInst(entry, .{ .tag = .add, .ty = .u64, .span = Span.empty, .data = .{ .binary = .{ .lhs = offset, .rhs = width } } });
        const overflow = try b.addInst(entry, .{ .tag = .check, .ty = .u64, .span = Span.empty, .data = .{ .check = .{ .value = end, .kind = .overflow } } });
        const fits = try b.addInst(entry, .{ .tag = .cmp_le, .ty = .bool_, .span = Span.empty, .data = .{ .binary = .{ .lhs = end, .rhs = width } } });
        const bounds = try b.addInst(entry, .{ .tag = .check, .ty = .bool_, .span = Span.empty, .data = .{ .check = .{ .value = fits, .kind = .index_out_of_bounds } } });
        const align_value = try b.addInst(entry, .{ .tag = .constant, .ty = .u64, .span = Span.empty, .data = .{ .constant = alignment_bytes } });
        const rem = try b.addInst(entry, .{ .tag = .rem, .ty = .u64, .span = Span.empty, .data = .{ .binary = .{ .lhs = offset, .rhs = align_value } } });
        const aligned = try b.addInst(entry, .{ .tag = .cmp_eq, .ty = .bool_, .span = Span.empty, .data = .{ .binary = .{ .lhs = rem, .rhs = offset } } });
        const alignment = try b.addInst(entry, .{ .tag = .check, .ty = .bool_, .span = Span.empty, .data = .{ .check = .{ .value = aligned, .kind = .misaligned_access } } });
        const address = try b.addInst(entry, .{ .tag = .add, .ty = .u64, .span = Span.empty, .data = .{ .binary = .{ .lhs = base, .rhs = offset } } });
        const storage = try b.addRawAccess(entry, .storage_addr, Harness.big, Span.empty, .{
            .address = address,
            .length = width,
            .overflow_check = overflow,
            .bounds_check = bounds,
            .alignment_check = alignment,
        });
        const destination = try b.addLocal(Harness.big, .value);
        const destination_address = try b.addInst(entry, .{ .tag = .addr_of, .result_role = .managed_address, .ty = Harness.big, .span = Span.empty, .data = .{ .local = destination } });
        _ = try b.addInst(entry, .{ .tag = .copy_value, .ty = Harness.big, .span = Span.empty, .data = .{ .binary = .{ .lhs = destination_address, .rhs = storage } } });
        _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = offset } });
        var h = try Harness.init(gpa, try oneFunction(gpa, try b.finish(entry, .from(0))));
        defer h.deinit();
        const got = try h.run();
        try testing.expectEqual(alignment_bytes == 8, got.ok);
        if (alignment_bytes != 8) try expectSaid(got.said, "raw access does not carry its checks");
    }
}

test "aggregate copies reject scalar operands" {
    const gpa = testing.allocator;
    for ([_]bool{ false, true }) |scalar_source| {
        var b = Builder.init(gpa);
        defer b.deinit();
        b.return_type = .u8;
        const slot = try b.addLocal(Harness.big, .value);
        const entry = try b.addBlock();
        const address = try b.addInst(entry, .{ .tag = .addr_of, .result_role = .managed_address, .ty = Harness.big, .span = Span.empty, .data = .{ .local = slot } });
        const scalar = try b.addInst(entry, .{ .tag = .constant, .ty = .unit, .span = Span.empty, .data = .{ .constant = 0 } });
        _ = try b.addInst(entry, .{ .tag = .copy_value, .ty = Harness.big, .span = Span.empty, .data = .{ .binary = .{
            .lhs = if (scalar_source) address else scalar,
            .rhs = if (scalar_source) scalar else address,
        } } });
        const status = try b.addInst(entry, .{ .tag = .constant, .ty = .u8, .span = Span.empty, .data = .{ .constant = 0 } });
        _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = status } });
        var h = try Harness.init(gpa, try oneFunction(gpa, try b.finish(entry, .from(0))));
        defer h.deinit();
        const got = try h.run();
        try testing.expect(!got.ok);
        try expectSaid(got.said, "copies an aggregate through a non-address value");
    }
}

test "array view address bits require a managed source and UInt64 result" {
    const gpa = testing.allocator;
    for ([_]bool{ false, true }) |managed| {
        for ([_]TypeId{ .u8, .u64 }) |result| {
            var b = Builder.init(gpa);
            defer b.deinit();
            b.return_type = result;
            const block = try b.addBlock();
            const slot = try b.addLocal(.u64, .value);
            const initial = try b.addInst(block, .{ .tag = .constant, .ty = .u64, .span = Span.empty, .data = .{ .constant = 0 } });
            _ = try b.addInst(block, .{ .tag = .store, .ty = .u64, .span = Span.empty, .data = .{ .store = .{ .local = slot, .value = initial } } });
            const address = if (managed) try b.addInst(block, .{ .tag = .addr_of, .ty = .u64, .result_role = .managed_address, .span = Span.empty, .data = .{ .local = slot } }) else initial;
            const bits = try b.addInst(block, .{ .tag = .address_bits, .ty = result, .span = Span.empty, .data = .{ .unary = address } });
            _ = try b.setTerminator(block, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = bits } });
            var h = try Harness.init(gpa, try oneFunction(gpa, try b.finish(block, .from(0))));
            defer h.deinit();
            const got = try h.run();
            try testing.expectEqual(managed and result == .u64, got.ok);
            if (!got.ok) try expectSaid(got.said, "requires a managed storage address and a UInt64 result");
        }
    }
}

test "columnar array addresses cannot be erased into ordinary slice addresses" {
    const gpa = testing.allocator;
    for ([_]types_mod.ArrayStorage{ .ordinary, .columnar }) |layout| {
        var b = Builder.init(gpa);
        defer b.deinit();
        b.return_type = .u64;
        b.param_count = 1;
        const array = Harness.plain_array;
        const slot = try b.addStorageLocal(.{ .ty = array, .array = layout }, .managed_address);
        const entry = try b.addBlock();
        const address = try b.addInst(entry, .{ .tag = .load, .result_role = .managed_address, .ty = array, .array_storage = layout, .span = Span.empty, .data = .{ .local = slot } });
        const bits = try b.addInst(entry, .{ .tag = .address_bits, .ty = .u64, .span = Span.empty, .data = .{ .unary = address } });
        _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = bits } });

        var harness = try Harness.init(gpa, try oneFunction(gpa, try b.finish(entry, .from(0))));
        defer harness.deinit();
        const checked = try harness.run();
        try testing.expectEqual(layout == .ordinary, checked.ok);
        if (!checked.ok) try expectSaid(checked.said, "cannot erase a columnar array address");
    }
}

test "float math verifies complete operand and result shapes" {
    const Operation = @import("../support/float_math.zig").Operation;
    const cases = [_]struct {
        operation: Operation = .sqrt,
        lhs: TypeId = .f64,
        rhs: ?TypeId = null,
        result: TypeId = .f64,
        invalid_lhs: bool = false,
        valid: bool = false,
    }{
        .{ .valid = true },
        .{ .operation = .pow, .rhs = .f64, .valid = true },
        .{ .lhs = .u64 },
        .{ .result = .u64 },
        .{ .rhs = .f64 },
        .{ .operation = .pow },
        .{ .operation = .pow, .rhs = .u64 },
        .{ .invalid_lhs = true },
    };
    for (cases) |case| {
        const gpa = testing.allocator;
        var b = Builder.init(gpa);
        defer b.deinit();
        b.return_type = .u8;
        const entry = try b.addBlock();
        const lhs = try b.addInst(entry, .{ .tag = .constant, .ty = case.lhs, .span = Span.empty, .data = .{ .constant = 0 } });
        const rhs = if (case.rhs) |ty| try b.addInst(entry, .{ .tag = .constant, .ty = ty, .span = Span.empty, .data = .{ .constant = 0 } }) else .none;
        _ = try b.addInst(entry, .{ .tag = .float_math, .ty = case.result, .span = Span.empty, .data = .{ .float_math = .{
            .operation = case.operation,
            .lhs = if (case.invalid_lhs) InstId.at(100) else lhs,
            .rhs = rhs,
        } } });
        const zero = try b.addInst(entry, .{ .tag = .constant, .ty = .u8, .span = Span.empty, .data = .{ .constant = 0 } });
        _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = zero } });
        var h = try Harness.init(gpa, try oneFunction(gpa, try b.finish(entry, .from(0))));
        defer h.deinit();
        const got = try h.run();
        try testing.expectEqual(case.valid, got.ok);
    }
}

test "counted index loop scopes cannot invent a loop" {
    const gpa = testing.allocator;
    var function = try simpleFunction(gpa);
    const scopes = try gpa.alloc(mir_mod.IndexLoopId, function.blocks.len);
    @memset(scopes, .none);
    scopes[function.entry.index()] = .at(0);
    function.block_index_loops = scopes;
    const functions = try gpa.dupe(Mir, &.{function});
    var h = try Harness.init(gpa, functions);
    defer h.deinit();
    const checked = try h.run();
    try testing.expect(!checked.ok);
    try expectSaid(checked.said, "index loop");
}

test "benchmark barrier requires a managed source and returns no value" {
    const gpa = testing.allocator;
    for ([_]bool{ false, true }) |managed| {
        for ([_]TypeId{ .u64, .unit }) |result| {
            var b = Builder.init(gpa);
            defer b.deinit();
            b.return_type = .u8;
            const block = try b.addBlock();
            const slot = try b.addLocal(.u8, .value);
            const initial = try b.addInst(block, .{ .tag = .constant, .ty = .u8, .span = Span.empty, .data = .{ .constant = 7 } });
            _ = try b.addInst(block, .{ .tag = .store, .ty = .u8, .span = Span.empty, .data = .{ .store = .{ .local = slot, .value = initial } } });
            const address = if (managed) try b.addInst(block, .{ .tag = .addr_of, .ty = .u8, .result_role = .managed_address, .span = Span.empty, .data = .{ .local = slot } }) else initial;
            _ = try b.addInst(block, .{ .tag = .benchmark_barrier, .ty = result, .span = Span.empty, .data = .{ .unary = address } });
            _ = try b.setTerminator(block, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = initial } });
            var h = try Harness.init(gpa, try oneFunction(gpa, try b.finish(block, .from(0))));
            defer h.deinit();
            const got = try h.run();
            try testing.expectEqual(managed and result == .unit, got.ok);
            if (!got.ok) try expectSaid(got.said, "benchmark barrier requires a managed storage address and Unit");
        }
    }
}

test "simd source loop request metadata rejects malformed backedges" {
    const gpa = testing.allocator;
    const Case = enum { valid, missing_header, missing_latch, returned, wrong_target, preheader, duplicate };
    for (std.enums.values(Case)) |case| {
        var b = Builder.init(gpa);
        defer b.deinit();
        b.return_type = .u8;
        const entry = try b.addBlock();
        const header = try b.addBlock();
        const body = try b.addBlock();
        const exit = try b.addBlock();
        _ = try b.setTerminator(entry, .{ .tag = .jump, .ty = .unit, .span = Span.empty, .data = .{ .target = header } });
        const condition = try b.addInst(header, .{ .tag = .constant, .ty = .bool_, .span = Span.empty, .data = .{ .constant = 0 } });
        _ = try b.setTerminator(header, .{ .tag = .branch, .ty = .unit, .span = Span.empty, .data = .{ .branch = .{ .cond = condition, .then_block = body, .else_block = exit } } });
        _ = try b.setTerminator(body, .{ .tag = .jump, .ty = .unit, .span = Span.empty, .data = .{ .target = header } });
        const zero = try b.addInst(exit, .{ .tag = .constant, .ty = .u8, .span = Span.empty, .data = .{ .constant = 0 } });
        _ = try b.setTerminator(exit, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = zero } });
        try b.loop_requests.append(gpa, .{
            .header = switch (case) {
                .missing_header => .at(100),
                .wrong_target => exit,
                else => header,
            },
            .latch = switch (case) {
                .missing_latch => .at(100),
                .returned => exit,
                .preheader => entry,
                else => body,
            },
        });
        if (case == .duplicate) try b.loop_requests.append(gpa, .{ .header = header, .latch = body });
        var h = try Harness.init(gpa, try oneFunction(gpa, try b.finish(entry, .from(0))));
        defer h.deinit();
        const result = try h.run();
        try testing.expectEqual(case == .valid, result.ok);
        if (case != .valid) try expectSaid(result.said, "loop request");
    }
}

test "ordinary loop calls validate backedges roles and invocation membership" {
    const gpa = testing.allocator;
    const Case = enum { valid, missing_header, missing_latch, wrong_target, entry_latch, missing_call, non_call, non_numeric, managed_result, unrequested, preheader, duplicate };
    for (std.enums.values(Case)) |case| {
        var b = Builder.init(gpa);
        defer b.deinit();
        b.return_type = .u8;
        const entry = try b.addBlock();
        const header = try b.addBlock();
        const body = try b.addBlock();
        const exit = try b.addBlock();
        _ = try b.setTerminator(entry, .{ .tag = .jump, .ty = .unit, .span = Span.empty, .data = .{ .target = header } });
        const condition = try b.addInst(header, .{ .tag = .constant, .ty = .bool_, .span = Span.empty, .data = .{ .constant = 0 } });
        _ = try b.setTerminator(header, .{ .tag = .branch, .ty = .unit, .span = Span.empty, .data = .{ .branch = .{ .cond = condition, .then_block = body, .else_block = exit } } });
        _ = try b.setTerminator(body, .{ .tag = .jump, .ty = .unit, .span = Span.empty, .data = .{ .target = header } });
        const zero = try b.addInst(exit, .{ .tag = .constant, .ty = .u8, .span = Span.empty, .data = .{ .constant = 0 } });
        _ = try b.setTerminator(exit, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = zero } });
        const call = try b.addCall(if (case == .preheader) entry else body, if (case == .managed_result) .managed_address else .value, if (case == .non_numeric) .bool_ else .u8, Span.empty, .at(0), &.{});
        if (case != .unrequested) try b.loop_requests.append(gpa, .{ .header = header, .latch = body });
        const member: mir_mod.LoopCall = .{
            .header = if (case == .missing_header) .at(100) else header,
            .latch = switch (case) {
                .missing_latch => .at(100),
                .wrong_target => exit,
                .entry_latch => entry,
                else => body,
            },
            .call = switch (case) {
                .missing_call => .at(1000),
                .non_call => condition,
                else => call,
            },
        };
        try b.loop_calls.append(gpa, member);
        if (case == .duplicate) try b.loop_calls.append(gpa, member);
        var h = try Harness.init(gpa, try oneFunction(gpa, try b.finish(entry, .from(0))));
        defer h.deinit();
        const result = try h.run();
        try testing.expectEqual(case == .valid or case == .unrequested, result.ok);
        if (case != .valid and case != .unrequested) try expectSaid(result.said, "loop call");
    }
}

test "instruction source metadata validates references order and retained domain" {
    const cases = [_]struct { rows: []const Mir.InstructionSource, extent: ?u32 = 2, accepted: bool = false }{
        .{ .rows = &.{.{ .instruction = .at(0), .file = .from(1) }}, .accepted = true },
        .{ .rows = &.{.{ .instruction = .at(999), .file = .from(1) }} },
        .{ .rows = &.{.{ .instruction = .at(0), .file = .from(2) }} },
        .{ .rows = &.{ .{ .instruction = .at(0), .file = .from(1) }, .{ .instruction = .at(0), .file = .from(1) } } },
        .{ .rows = &.{ .{ .instruction = .at(1), .file = .from(1) }, .{ .instruction = .at(0), .file = .from(1) } } },
        .{ .rows = &.{.{ .instruction = .at(0), .file = .from(1) }}, .extent = null },
        .{ .rows = &.{}, .extent = 0 },
    };
    for (cases) |case| {
        const gpa = testing.allocator;
        var function = try simpleFunction(gpa);
        function.instruction_sources = try gpa.dupe(Mir.InstructionSource, case.rows);
        var harness = try Harness.init(gpa, try oneFunction(gpa, function));
        defer harness.deinit();
        harness.module.source_file_count = case.extent;
        const checked = try harness.run();
        try testing.expectEqual(case.accepted, checked.ok);
    }
}

test "instruction source diagnostics retain the offending instruction identity" {
    const gpa = testing.allocator;
    var builder = Builder.init(gpa);
    defer builder.deinit();
    builder.return_type = .u8;
    const block = try builder.addBlock();
    const value = try builder.addInst(block, .{ .tag = .constant, .ty = .u8, .span = Span.empty, .data = .{ .constant = 0 } });
    builder.source_file_override = .from(1);
    _ = try builder.addInst(block, .{ .tag = .check, .ty = .bool_, .span = .{ .start = 3, .end = 4 }, .data = .{ .check = .{ .value = value, .kind = .index_out_of_bounds } } });
    builder.source_file_override = null;
    _ = try builder.setTerminator(block, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = value } });
    var harness = try Harness.init(gpa, try oneFunction(gpa, try builder.finish(block, .from(0))));
    defer harness.deinit();
    harness.module.source_file_count = 2;
    const checked = try harness.run();
    try testing.expect(!checked.ok);
    try testing.expectEqual(@import("../support/source.zig").FileId.from(1), checked.said[0].labels[0].file);
    try testing.expectEqualDeep(Span{ .start = 3, .end = 4 }, checked.said[0].labels[0].span);
}

// Keep the module-sized signature/name tables identical in each comparison.
// The first body is the largest in both; subsequent bodies must reuse its
// temporary capacity instead of retaining another body's storage matrices.
fn verifierRetainedCapacity(function_count: usize, all_large: bool) !usize {
    const gpa = testing.allocator;
    const functions = try gpa.alloc(Mir, function_count);
    var made: usize = 0;
    var owns_functions = true;
    errdefer if (owns_functions) {
        for (functions[0..made]) |*function| function.deinit(gpa);
        gpa.free(functions);
    };
    for (functions, 0..) |*function, i| {
        var builder = Builder.init(gpa);
        defer builder.deinit();
        builder.signature = Harness.nullary_callable;
        builder.return_type = .u8;
        const entry = try builder.addBlock();
        const count: usize = if (i == 0 or all_large) 128 else 1;
        var result: InstId = .none;
        for (0..count) |_| {
            const slot = try builder.addLocal(.u8, .value);
            const value = try builder.addInst(entry, .{ .tag = .constant, .ty = .u8, .span = Span.empty, .data = .{ .constant = 3 } });
            _ = try builder.addInst(entry, .{ .tag = .store, .ty = .u8, .span = Span.empty, .data = .{ .store = .{ .local = slot, .value = value } } });
            result = try builder.addInst(entry, .{ .tag = .load, .ty = .u8, .span = Span.empty, .data = .{ .local = slot } });
        }
        _ = try builder.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = result } });
        function.* = try builder.finish(entry, .from(0));
        made += 1;
    }
    var harness = try Harness.init(gpa, functions);
    owns_functions = false;
    defer harness.deinit();
    var caller = std.heap.ArenaAllocator.init(gpa);
    defer caller.deinit();
    harness.sink = Sink.init(harness.arena.allocator());
    try testing.expect(try verify(caller.allocator(), &harness.module, &harness.sink));
    try testing.expectEqual(@as(usize, 0), harness.sink.items().len);
    return caller.queryCapacity();
}

test "verifier arena scratch capacity follows the largest body" {
    for ([_]usize{ 8, 16, 32 }) |count| {
        const one_large = try verifierRetainedCapacity(count, false);
        const all_large = try verifierRetainedCapacity(count, true);
        std.debug.print("verifier retained {d} bodies: one large {d}, all large {d} bytes\n", .{ count, one_large, all_large });
        try testing.expectEqual(one_large, all_large);
    }
}

fn verifierScratchDiagnosticBody(gpa: std.mem.Allocator) !Mir {
    var builder = Builder.init(gpa);
    defer builder.deinit();
    builder.signature = Harness.nullary_callable;
    builder.return_type = .u8;
    const slot = try builder.addLocal(.u8, .value);
    const entry = try builder.addBlock();
    _ = try builder.addInst(entry, .{ .tag = .load, .ty = .u16, .span = Span.empty, .data = .{ .local = slot } });
    const value = try builder.addInst(entry, .{ .tag = .constant, .ty = .u8, .span = Span.empty, .data = .{ .constant = 0 } });
    _ = try builder.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = value } });
    return builder.finish(entry, .from(0));
}

// An untagged numeric access into an enum exercises the shared parts index.
// Nothing reads the partially initialized enum, so this is valid MIR.
fn verifierScratchEnumBody(gpa: std.mem.Allocator) !Mir {
    var builder = Builder.init(gpa);
    defer builder.deinit();
    builder.signature = Harness.nullary_callable;
    builder.return_type = .u8;
    const slot = try builder.addLocal(Harness.callback_enum, .value);
    const entry = try builder.addBlock();
    const base = try builder.addInst(entry, .{ .tag = .addr_of, .result_role = .managed_address, .ty = Harness.callback_enum, .span = Span.empty, .data = .{ .local = slot } });
    const offset = try builder.addInst(entry, .{ .tag = .constant, .ty = .u64, .span = Span.empty, .data = .{ .constant = 8 } });
    const address = try builder.addInst(entry, .{ .tag = .field_addr, .result_role = .managed_address, .ty = Harness.callback_enum, .span = Span.empty, .data = .{ .field = .{ .base = base, .offset = offset } } });
    const value = try builder.addInst(entry, .{ .tag = .constant, .ty = .u64, .span = Span.empty, .data = .{ .constant = 3 } });
    _ = try builder.addInst(entry, .{ .tag = .store_indirect, .ty = .u64, .span = Span.empty, .data = .{ .binary = .{ .lhs = address, .rhs = value } } });
    const result = try builder.addInst(entry, .{ .tag = .constant, .ty = .u8, .span = Span.empty, .data = .{ .constant = 0 } });
    _ = try builder.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = result } });
    return builder.finish(entry, .from(0));
}

test "verifier arena scratch diagnostics outlive body reuse and caller teardown" {
    const gpa = testing.allocator;
    const functions = try gpa.dupe(Mir, &.{
        try verifierScratchDiagnosticBody(gpa),
        try verifierScratchEnumBody(gpa),
        try verifierScratchEnumBody(gpa),
    });
    var harness = try Harness.init(gpa, functions);
    defer harness.deinit();
    harness.sink = Sink.init(harness.arena.allocator());
    {
        var caller = std.heap.ArenaAllocator.init(gpa);
        defer caller.deinit();
        try testing.expect(!try verify(caller.allocator(), &harness.module, &harness.sink));
    }
    // The first body's strings/labels must not borrow the reset body arena,
    // the subsequent enum index, or the now-destroyed caller arena.
    const said = harness.sink.items();
    try testing.expectEqual(@as(usize, 1), said.len);
    try testing.expectEqualStrings("compiler defect: in `f0`, %0 loads a value of a different type from slot $0", said[0].message);
    try testing.expectEqual(@as(usize, 1), said[0].labels.len);
    try testing.expectEqualStrings("the code generated from here would not be what this says", said[0].labels[0].message);
    try testing.expectEqualStrings(defect_note, said[0].notes[0]);
}

fn verifierScratchAllocationAttempt(gpa: std.mem.Allocator, module: *const Module, arena_backed: bool, expected: bool) !void {
    var caller = std.heap.ArenaAllocator.init(gpa);
    defer caller.deinit();
    var diagnostics = std.heap.ArenaAllocator.init(gpa);
    defer diagnostics.deinit();
    var sink = Sink.init(diagnostics.allocator());
    try testing.expectEqual(expected, try verify(if (arena_backed) caller.allocator() else gpa, module, &sink));
    try testing.expectEqual(@as(usize, if (expected) 0 else 1), sink.items().len);
    if (!expected) try testing.expect(std.mem.indexOf(u8, sink.items()[0].message, "loads a value of a different type from slot $0") != null);
}

test "verifier arena scratch allocation failures release temporary cache and diagnostics" {
    const gpa = testing.allocator;
    for ([_]bool{ false, true }) |expected| {
        const functions = try gpa.dupe(Mir, &.{
            if (expected) try verifierScratchEnumBody(gpa) else try verifierScratchDiagnosticBody(gpa),
            try verifierScratchEnumBody(gpa),
        });
        var harness = try Harness.init(gpa, functions);
        defer harness.deinit();
        // First establish the unchanged full-MIR result outside fault injection.
        try verifierScratchAllocationAttempt(gpa, &harness.module, false, expected);
        for ([_]bool{ false, true }) |arena_backed| {
            var failure: usize = 0;
            var recovered: usize = 0;
            while (true) : (failure += 1) {
                var failing = testing.FailingAllocator.init(gpa, .{ .fail_index = failure });
                verifierScratchAllocationAttempt(failing.allocator(), &harness.module, arena_backed, expected) catch |err| {
                    try testing.expectEqual(error.OutOfMemory, err);
                    try testing.expect(failing.has_induced_failure);
                    try testing.expectEqual(failing.allocated_bytes, failing.freed_bytes);
                    continue;
                };
                try testing.expectEqual(failing.allocated_bytes, failing.freed_bytes);
                if (!failing.has_induced_failure) break;
                // Arena preheating may fail while reset remains semantically
                // successful. That recovery must preserve the complete result.
                recovered += 1;
            }
            std.debug.print("verifier fault positions: accepted={any}, arena={any}, positions={d}, recovered={d}\n", .{ expected, arena_backed, failure, recovered });
        }
    }
}
