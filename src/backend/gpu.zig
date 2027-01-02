//! Device code from checked MIR. Storage carries Float32 bits across every arithmetic profile.
const std = @import("std");
const mir_mod = @import("../mir/mir.zig");
const Module = mir_mod.Module;
const Mir = mir_mod.Mir;
const FunctionId = mir_mod.FunctionId;
const InstId = mir_mod.InstId;
const BlockId = mir_mod.BlockId;
const LocalId = mir_mod.LocalId;
const gpu_ranges = @import("gpu_ranges.zig");
const Ranges = gpu_ranges.Ranges;
const count_ranges = @import("gpu/count_ranges.zig");
const TypeId = @import("../sema/types.zig").TypeId;

const Sink = @import("../diagnostics/sink.zig").Sink;
const verify = @import("../mir/verify.zig").verify;
const control_flow = @import("../mir/control_flow.zig");
const replay_facts = @import("gpu/replay_facts.zig");
const replay_induction = @import("gpu/replay_induction.zig");
const float_observations = @import("float_observations.zig");
const entry_ranges = @import("gpu/entry_ranges.zig");
const writeString = @import("text.zig").writeString;

pub const Kind = @import("../sema/types.zig").GpuSelectorKind;
pub const Format = enum { spirv, staging };
const arithmetic = @import("gpu/arithmetic.zig");
const matmul = @import("gpu/matmul.zig");
const reduction = @import("gpu/reduce.zig");
const pairs = @import("gpu_pairs.zig");
const Word = @import("gpu/templates.zig").Word;
const Bindings = @import("gpu/templates.zig").Bindings;
const address_bounds = @import("address_bounds.zig");
pub const Profile = arithmetic.Profile;
pub const ImageIdentity = struct {
    function: FunctionId,
    kind: Kind,
    other: FunctionId = .none,

    pub fn suffix(self: ImageIdentity, buffer: *[32]u8) []const u8 {
        const operation = self.kind.imageSuffix();
        if (self.other == .none) return operation;
        @memcpy(buffer[0..operation.len], operation);
        buffer[operation.len] = '_';
        const digits = buffer[operation.len + 1 ..][0..8];
        for (digits, 0..) |*digit, position| {
            const shift: u5 = @intCast((digits.len - 1 - position) * 4);
            const nibble: u4 = @truncate(self.other.index() >> shift);
            digit.* = "0123456789abcdef"[nibble];
        }
        return buffer[0 .. operation.len + 1 + digits.len];
    }
};
pub const Source = struct {
    profile: Profile = .software,
    function: FunctionId,
    mlir: []const u8,
    kind: Kind = .map,
    format: Format = .spirv,
    other: FunctionId = .none,
    strict_f64: bool = false,
    mixed_conversion: bool = false,
    int64_storage: bool = false,
};
pub const Image = struct {
    function: FunctionId,
    bytes: []const u8,
    other: FunctionId = .none,
    kind: Kind = .map,
    strict_f64: bool = false,
    mixed_conversion: bool = false,
    int64_storage: bool = false,
    guarded: ?[]const u8 = null,
    preserve: ?[]const u8 = null,
    guarded_fma: ?[]const u8 = null,
    preserve_fma: ?[]const u8 = null,
    metal_entries: ?[]const u8 = null,

    pub fn classifiedMatrix(self: Image) bool {
        return self.kind.base() == .matmul and !self.strict_f64 and self.guarded != null;
    }
};

/// Inspection changes symbol presentation and which implementations are
/// externalized; production calls the same producer without this projection.
pub const Projection = struct {
    definitions: []const bool,
    display_names: ?[]const ?[]const u8 = null,
    software_bodies: bool = false,
    launch_support: bool = true,
    compact: bool = true,
};

const Helper = enum {
    add,
    sub,
    mul,
    div,
    eq,
    ne,
    lt,
    le,
    gt,
    ge,

    fn result(self: Helper) []const u8 {
        return switch (self) {
            .add, .sub, .mul, .div => "i32",
            else => "i1",
        };
    }

    fn arithmetic(tag: mir_mod.Inst.Tag) Helper {
        return switch (tag) {
            .add => .add,
            .sub => .sub,
            .mul => .mul,
            .div => .div,
            else => unreachable,
        };
    }

    fn comparison(tag: mir_mod.Inst.Tag) Helper {
        return switch (tag) {
            .cmp_eq => .eq,
            .cmp_ne => .ne,
            .cmp_lt => .lt,
            .cmp_le => .le,
            .cmp_gt => .gt,
            .cmp_ge => .ge,
            else => unreachable,
        };
    }
};

const DeviceUsage = struct {
    helpers: std.EnumSet(Helper) = .initEmpty(),
    unobserved: std.EnumSet(Helper) = .initEmpty(),
    mul_observes_zero_sign: bool = false,
    signed_products: std.EnumArray(arithmetic.ProductSign, std.EnumSet(arithmetic.Observation)) = .initFill(.initEmpty()),
    calls: std.AutoHashMapUnmanaged(FunctionId, void) = .empty,
    statics: std.AutoArrayHashMapUnmanaged(u32, void) = .empty,

    fn deinit(self: *DeviceUsage, gpa: std.mem.Allocator) void {
        self.calls.deinit(gpa);
        self.statics.deinit(gpa);
    }
};

fn writeDeviceName(w: *std.Io.Writer, id: FunctionId, projection: ?Projection) !void {
    if (projection) |view| {
        if (view.display_names) |names| {
            if (names[id.index()]) |name| {
                try w.writeAll("@\"");
                try writeString(w, name);
                try w.writeByte('"');
                return;
            }
        }
    }
    try w.print("@linea_dev{d}", .{id.index()});
}

fn writeExactBits(w: *std.Io.Writer, inst: InstId, exact: replay_facts.ExactBits, profile: Profile, observed: arithmetic.Observation) !void {
    const n = inst.index();
    var bits = if (profile == .software) exact.operand.index() else n;
    var input: []const u8 = if (profile == .software) "v" else "exact_input";
    if (profile != .software)
        try w.print("      %exact_input{d} = arith.bitcast %v{d} : f32 to i32\n", .{ n, exact.operand.index() });
    const fix_zero = exact.positive_zero and (profile == .software or observed != .none);
    if (exact.negate or fix_zero)
        try w.print("      %exact_sign{d} = arith.constant -2147483648 : i32\n", .{n});
    if (exact.negate) {
        try w.print("      %exact_flipped{d} = arith.xori %{s}{d}, %exact_sign{d} : i32\n", .{ n, input, bits, n });
        input = "exact_flipped";
        bits = n;
    }
    if (fix_zero) {
        try w.print("      %exact_neg_zero{d} = arith.cmpi eq, %{s}{d}, %exact_sign{d} : i32\n", .{ n, input, bits, n });
        try w.print("      %exact_zero{d} = arith.constant 0 : i32\n", .{n});
        try w.print("      %exact_signed{d} = arith.select %exact_neg_zero{d}, %exact_zero{d}, %{s}{d} : i32\n", .{ n, n, n, input, bits });
        input = "exact_signed";
        bits = n;
    }
    if (profile == .software or observed == .all) {
        try w.print("      %exact_mask{d} = arith.constant 2147483647 : i32\n", .{n});
        try w.print("      %exact_abs{d} = arith.andi %{s}{d}, %exact_mask{d} : i32\n", .{ n, input, bits, n });
        try w.print("      %exact_inf{d} = arith.constant 2139095040 : i32\n", .{n});
        try w.print("      %exact_nan{d} = arith.cmpi ugt, %exact_abs{d}, %exact_inf{d} : i32\n", .{ n, n, n });
        try w.print("      %exact_canonical{d} = arith.constant 2143289344 : i32\n", .{n});
        try w.print("      %{s}{d} = arith.select %exact_nan{d}, %exact_canonical{d}, %{s}{d} : i32\n", .{
            if (profile == .software) "v" else "exact_result", n, n, n, input, bits,
        });
        if (profile != .software)
            try w.print("      %v{d} = arith.bitcast %exact_result{d} : i32 to f32\n", .{ n, n });
    } else try w.print("      %v{d} = arith.bitcast %{s}{d} : i32 to f32\n", .{ n, input, bits });
}

fn writeGuardedScale(w: *std.Io.Writer, n: u32, replay: bool, suffix: []const u8, other: InstId, literal: []const u8, literal_index: u32, threshold: u32) !void {
    try w.print("      %threshold{d} = arith.constant {d} : i32\n", .{ n, threshold });
    try w.print("      %v{d} = spirv.FunctionCall @linea_{s}f32_mul_scale{s}(%v{d}, %{s}{d}, %threshold{d}) : (f32, f32, i32) -> f32\n", .{
        n, if (replay) "replay_" else "", suffix, other.index(), literal, literal_index, n,
    });
}

fn writeHelperCall(w: *std.Io.Writer, usage: *DeviceUsage, f: *const Mir, inst: InstId, helper: Helper, profile: Profile, replay: bool, observed: arithmetic.Observation, checked_operands: replay_facts.CheckedOperands, known_sign: arithmetic.ProductSign) !void {
    if (helper == .add or helper == .sub or helper == .mul) {
        if (replay_facts.exactBitsOf(f, inst)) |exact| return writeExactBits(w, inst, exact, profile, observed);
    }
    const pair = f.binaryOf(inst);
    const n = inst.index();
    if (helper == .div) {
        if (replay_facts.exactDivisionReciprocal(f, pair.rhs)) |bits| {
            usage.helpers.insert(.mul);
            if (profile == .software) {
                try w.print("      %reciprocal{d} = arith.constant {d} : i32\n", .{ n, @as(i32, @bitCast(bits)) });
                try w.print("      %v{d} = spirv.FunctionCall @linea_f32_mul(%v{d}, %reciprocal{d}) : (i32, i32) -> i32\n", .{ n, pair.lhs.index(), n });
                return;
            }
            try w.print("      %reciprocal{d} = arith.constant 0x{X:0>8} : f32\n", .{ n, bits });
            if (profile == .guarded)
                return writeGuardedScale(w, n, replay, "", pair.lhs, "reciprocal", n, arithmetic.scaleThreshold(bits).?);
            try w.print("      %v{d} = spirv.FunctionCall @linea_native_f32_mul(%v{d}, %reciprocal{d}) : (f32, f32) -> f32\n", .{ n, pair.lhs.index(), n });
            return;
        }
    }
    usage.helpers.insert(helper);
    const observation: arithmetic.Observation = if (profile == .software or helper == .div or observed == .all)
        .all
    else if (helper == .mul and observed == .zero_sign)
        .zero_sign
    else
        .none;
    const product_sign = if (observation != .none) known_sign else .unknown;
    if (product_sign != .unknown) {
        usage.signed_products.getPtr(product_sign).insert(observation);
    } else switch (observation) {
        .none => usage.unobserved.insert(helper),
        .zero_sign => usage.mul_observes_zero_sign = true,
        .all => {},
    }
    const suffix = product_sign.suffix(observation);
    const name = @tagName(helper);
    if (profile == .software) {
        try w.print("      %v{d} = spirv.FunctionCall @linea_f32_{s}(%v{d}, %v{d}) : (i32, i32) -> {s}\n", .{
            n, name, pair.lhs.index(), pair.rhs.index(), helper.result(),
        });
        return;
    }
    if (helper == .div) {
        try w.print("      %left_bits{d} = arith.bitcast %v{d} : f32 to i32\n", .{ n, pair.lhs.index() });
        try w.print("      %right_bits{d} = arith.bitcast %v{d} : f32 to i32\n", .{ n, pair.rhs.index() });
        try w.print("      %result_bits{d} = spirv.FunctionCall @linea_f32_div(%left_bits{d}, %right_bits{d}) : (i32, i32) -> i32\n", .{ n, n, n });
        try w.print("      %v{d} = arith.bitcast %result_bits{d} : i32 to f32\n", .{ n, n });
        return;
    }
    if (profile == .guarded and helper == .mul and checked_operands != .both) {
        const scale = replay_facts.scaleOf(f, inst);
        const known = if (scale) |s| s.literal else switch (checked_operands) {
            .left => pair.lhs,
            .right => pair.rhs,
            else => InstId.none,
        };
        if (known != .none) {
            const other = if (known == pair.lhs) pair.rhs else pair.lhs;
            const threshold = if (scale) |s| s.threshold else arithmetic.multiplication_operand_minimum;
            return writeGuardedScale(w, n, replay, suffix, other, "v", known.index(), threshold);
        }
    }
    const proven = nativeOperands(f, inst, helper, profile, checked_operands);
    const variant = if (proven) "native" else if (replay) "replay" else "guarded";
    try w.print("      %v{d} = spirv.FunctionCall @linea_{s}_f32_{s}{s}(%v{d}, %v{d}) : (f32, f32) -> {s}\n", .{
        n, variant, name, suffix, pair.lhs.index(), pair.rhs.index(), gpuType(f.typeOf(inst), profile),
    });
}

fn nativeOperands(f: *const Mir, inst: InstId, helper: Helper, profile: Profile, checked: replay_facts.CheckedOperands) bool {
    if (checked == .both or profile == .preserve) return true;
    const pair = f.binaryOf(inst);
    for ([_]InstId{ pair.lhs, pair.rhs }) |value| {
        if (f.tagOf(value) != .constant) continue;
        const bits: u32 = @bitCast(@as(f32, @floatCast(f.floatConstantOf(value))));
        if (arithmetic.canUseNativeWithOperand(profile, @tagName(helper), bits)) return true;
    }
    return false;
}

fn checkedOperands(f: *const Mir, inst: InstId, checks: []const replay_facts.Proof, addends: []const bool) replay_facts.CheckedOperands {
    const tag = f.tagOf(inst);
    if ((tag == .add or tag == .sub) and replay_facts.addendParam(f, inst, addends) != null) return .both;
    return if (checks.len != 0) checks[inst.index()].operands else .none;
}

fn writeHelperImports(w: *std.Io.Writer, helpers: std.EnumSet(Helper)) !void {
    var selected = helpers.iterator();
    while (selected.next()) |helper| {
        const name = @tagName(helper);
        try w.print("    spirv.func @linea_f32_{s}(i32, i32) -> {s} \"None\" attributes {{linkage_attributes = #spirv.linkage_attributes<linkage_name = \"linea_f32_{s}\", linkage_type = <Import>>, sym_visibility = \"private\"}}\n", .{ name, helper.result(), name });
    }
}

test "device arithmetic import signatures match the production helpers" {
    const source = @embedFile("gpu/float32.mlir");
    var signature: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer signature.deinit();
    for (std.meta.tags(Helper)) |helper| {
        signature.clearRetainingCapacity();
        try signature.writer.print("spirv.func @linea_f32_{s}(%a: i32, %b: i32) -> {s} \"None\"", .{ @tagName(helper), helper.result() });
        try std.testing.expectEqual(@as(usize, 1), std.mem.count(u8, source, signature.written()));
    }
}

const Candidate = struct {
    function: FunctionId,
    kind: Kind,
    typed_fallback: ?Kind = null,
    other: FunctionId = .none,
};

const ElementwiseSignature = struct {
    left: TypeId,
    right: TypeId,
    result: TypeId,
    uniform_count: u8 = 0,

    fn ofFunction(function: *const Mir) ElementwiseSignature {
        return .{ .left = function.locals[0], .right = if (function.param_count >= 2) function.locals[1] else .unit, .result = function.return_type, .uniform_count = @intCast(function.param_count -| 2) };
    }

    fn ofSelector(module: *const Module, selector: FunctionId, position: usize) ElementwiseSignature {
        const signature = module.types.get(module.functionOf(selector).signature).callable;
        const body = module.types.get(module.types.callableParams(signature)[position].ty).callable;
        const params = module.types.callableParams(body);
        return .{ .left = params[0].ty, .right = if (params.len == 2) params[1].ty else .unit, .result = body.result };
    }

    fn word(ty: TypeId, int64_storage: bool) Word {
        if (wideInteger(ty)) return .wide;
        return if (ty != .f64) .narrow else if (int64_storage) .wide else .float64;
    }

    fn hasBoolean(self: ElementwiseSignature) bool {
        return self.left == .bool_ or self.right == .bool_ or self.result == .bool_;
    }

    fn bindings(self: ElementwiseSignature, int64_storage: bool) Bindings {
        const input = word(self.left, int64_storage);
        return .{
            .input = input,
            .right = if (self.right == .unit) input else word(self.right, int64_storage),
            .output = word(self.result, int64_storage),
        };
    }
};

pub fn bindingTag(module: *const Module, image: Image) u64 {
    const native_f64: u64 = if (image.strict_f64 and !image.int64_storage) 2048 else 0;
    const capability: u64 = if (image.strict_f64) 64 else if (image.int64_storage) 128 else 0;
    if (!image.kind.isTyped()) return native_f64;
    // Classified Float32 products use the four-byte default for every
    // binding, leaving the descriptor payload for the classifier bound.
    if (image.classifiedMatrix()) return 0;
    var signature = ElementwiseSignature.ofFunction(module.functionOf(image.function));
    if (image.kind.isPointwiseChain()) signature.result = module.functionOf(image.other).return_type;
    const bindings = signature.bindings(image.int64_storage);
    return 256 | (@as(u64, bindings.input.bytes()) << 32) |
        (@as(u64, bindings.right.bytes()) << 40) | (@as(u64, bindings.output.bytes()) << 48) |
        capability | (if (image.mixed_conversion) @as(u64, 512) else 0) |
        native_f64;
}

pub fn typedSelectorMatches(module: *const Module, selector: FunctionId, function: FunctionId, position: usize) bool {
    const body = module.functionOf(function);
    return (body.param_count == 1 or body.param_count == 2) and
        std.meta.eql(ElementwiseSignature.ofSelector(module, selector, position), ElementwiseSignature.ofFunction(body));
}

fn candidates(gpa: std.mem.Allocator, module: *const Module) ![]Candidate {
    var typed: std.AutoHashMapUnmanaged(ElementwiseSignature, Kind) = .empty;
    defer typed.deinit(gpa);
    var epilogues: std.AutoHashMapUnmanaged(ElementwiseSignature, void) = .empty;
    defer epilogues.deinit(gpa);
    for (0..module.functions.len) |i| {
        const id = FunctionId.at(@intCast(i));
        const kind = module.typedGpuSelector(id) orelse continue;
        if (kind.isPair()) continue;
        const signature = ElementwiseSignature.ofSelector(module, id, 0);
        if (kind == .matmul_map_typed) {
            if (signature.left == .f32 or signature.left == .f64) try epilogues.put(gpa, signature, {});
        } else try typed.put(gpa, signature, kind);
    }
    const roots = try module.addressTakenFunctions(gpa);
    defer gpa.free(roots);
    var ordered: std.ArrayList(Candidate) = .empty;
    errdefer ordered.deinit(gpa);
    for (roots) |target| {
        const body = module.functionOf(target);
        if (module.isExternal(target) or body.param_count == 0 or body.param_count > Kind.map_indexed_words.arity().?) continue;
        const signature = ElementwiseSignature.ofFunction(body);
        if (epilogues.contains(signature))
            try ordered.append(gpa, .{ .function = target, .kind = .matmul_map_typed });
        var typed_kind = typed.get(signature);
        for (std.enums.values(Kind)) |kind| {
            const arity = kind.arity() orelse continue;
            if (module.gpuSelector(kind) == .none or body.param_count != arity or body.return_type != kind.bodyResult()) continue;
            if (!std.mem.allEqual(TypeId, body.locals[0..arity], kind.inputType())) continue;
            // Compatible narrow images can share code. Wide typed images
            // have their own binding representation and capabilities.
            const fallback = if (typed_kind != null and typed_kind.?.acceptsImageOf(kind)) typed_kind else null;
            if (fallback != null) typed_kind = null;
            try ordered.append(gpa, .{ .function = target, .kind = kind, .typed_fallback = fallback });
        }
        if (typed_kind) |kind| try ordered.append(gpa, .{ .function = target, .kind = kind });
    }
    return ordered.toOwnedSlice(gpa);
}

const Visit = enum { visiting, accepted };
const Buffer = union(enum) {
    local: LocalId,
    returned: InstId,
    argument: struct { call: InstId, index: u32 },
    static: u32,
    output,

    fn ty(self: Buffer, module: *const Module, f: *const Mir) TypeId {
        return switch (self) {
            .local => |local| f.locals[local.index()],
            .returned => |call| f.typeOf(call),
            .argument => |arg| f.typeOf(f.callOf(arg.call).args[arg.index]),
            .static => |index| module.statics[index].ty,
            .output => f.return_type,
        };
    }

    fn write(self: Buffer, w: *std.Io.Writer) !void {
        switch (self) {
            .local => |local| try w.print("%s{d}", .{local.index()}),
            .returned => |call| try w.print("%r{d}", .{call.index()}),
            .argument => |arg| try w.print("%arg{d}_{d}", .{ arg.call.index(), arg.index }),
            .static => unreachable,
            .output => try w.writeAll("%result"),
        }
    }
};
const Address = struct {
    buffer: Buffer,
    offset: gpu_ranges.Interval = gpu_ranges.Interval.constant(0),

    fn fits(self: Address, module: *const Module, f: *const Mir, ty: TypeId) bool {
        const element = numericElement(module, ty) orelse return false;
        const storage = self.buffer.ty(module, f);
        if (element != numericElement(module, storage)) return false;
        const capacity = module.layoutOf(storage).size;
        const alignment: u2 = if (element == .f64) 3 else 2;
        return !self.offset.empty and self.offset.alignment >= alignment and
            address_bounds.fitsByteInterval(self.offset.max, module.layoutOf(ty).size, capacity);
    }

    fn canCopy(source: Address, destination: Address, module: *const Module, f: *const Mir, ty: TypeId) bool {
        if (destination.buffer == .static or !source.fits(module, f, ty) or !destination.fits(module, f, ty)) return false;
        const bytes = module.layoutOf(ty).size;
        if (bytes == 0 or !std.meta.eql(source.buffer, destination.buffer)) return true;
        const a = source.offset;
        const b = destination.offset;
        return (a.min == a.max and b.min == b.max and a.min == b.min) or
            @as(u64, a.max) + bytes <= b.min or @as(u64, b.max) + bytes <= a.min;
    }
};
const ReplayLoop = struct {
    header: BlockId,
    continue_when: bool,
    count: ?replay_induction.Count,
    qualified_addends: []const bool,
    qualified_checks: []const replay_facts.Proof,
    poll_on_entry: bool = false,
};

const Body = struct {
    native_integers: bool = false,
    blocks: []BlockId,
    calls: []FunctionId,
    indices: Ranges,
    addresses: []?Address,
    replay_loop: ?ReplayLoop = null,
    replay_checks: ?[]const replay_facts.Proof = null,
    replay_mask_unchanged: bool = false,
    state: Visit = .visiting,

    fn deinit(self: *Body, gpa: std.mem.Allocator) void {
        gpa.free(self.blocks);
        gpa.free(self.calls);
        gpa.free(self.addresses);
        if (self.replay_loop) |loop| {
            gpa.free(loop.qualified_addends);
            gpa.free(loop.qualified_checks);
        }
        if (self.replay_checks) |checks| gpa.free(checks);
        self.indices.deinit(gpa);
    }
};

fn numericElement(module: *const Module, ty: TypeId) ?TypeId {
    if (module.types.matrixInfo(ty)) |matrix| {
        return if (matrix.element.isFloat()) matrix.element else null;
    }
    var element = ty;
    while (module.types.get(element) == .array) element = module.types.get(element).array.element;
    // Homogeneous scalar records (including tuples) have the same private
    // word representation as fixed arrays. Reject mixed fields, padding and
    // storage that would require a different device representation.
    if (module.types.get(element) == .struct_) {
        const count = module.types.fieldCount(element);
        if (count == 0) return null;
        const word = module.types.fieldType(element, 0);
        if (!(word.isFloat() or word == .u32 or word == .i32)) return null;
        const stride: u32 = if (word == .f64) 8 else 4;
        const layout = module.layoutOf(element);
        if (layout.too_wide or @as(u64, count) * stride != layout.size) return null;
        for (0..count) |i| {
            if (module.types.fieldType(element, @intCast(i)) != word) return null;
        }
        return word;
    }
    return if (element.isFloat() or element == .u32 or element == .i32) element else null;
}

fn numericWords(module: *const Module, ty: TypeId) ?u32 {
    const element = numericElement(module, ty) orelse return null;
    const stride: u32 = if (element == .f64) 8 else 4;
    const layout = module.layoutOf(ty);
    if (layout.too_wide or layout.size % stride != 0) return null;
    return layout.size / stride;
}

fn aggregate(module: *const Module, ty: TypeId) bool {
    return !scalar(ty) and numericWords(module, ty) != null;
}

fn writeBufferType(w: *std.Io.Writer, module: *const Module, ty: TypeId, profile: Profile, native_integers: bool) !void {
    const element = numericElement(module, ty) orelse ty;
    const scalar_type = if (native_integers and wideInteger(element)) "i64" else storageScalarType(element, profile);
    try w.print("memref<{d}x{s}, #spirv.storage_class<Function>>", .{ slotWords(module, ty), scalar_type });
}

fn writeAbiType(w: *std.Io.Writer, module: *const Module, ty: TypeId, profile: Profile, native_integers: bool) !void {
    if (aggregate(module, ty))
        try writeBufferType(w, module, ty, profile, native_integers)
    else
        try w.writeAll(registerType(ty, profile, native_integers));
}

fn slotWords(module: *const Module, ty: TypeId) u32 {
    return @max(numericWords(module, ty) orelse 1, 1);
}

/// Addresses retain their allocation origin and a checked byte interval.
/// Integer narrowing alone cannot establish that an access stays in storage.
fn addressFacts(gpa: std.mem.Allocator, module: *const Module, f: *const Mir, ranges: *const Ranges) ![]?Address {
    const addresses = try gpa.alloc(?Address, f.insts.len);
    @memset(addresses, null);
    for (addresses, 0..) |*address, i| {
        const inst = InstId.at(@intCast(i));
        if (f.resultRoleOf(inst) != .managed_address) continue;
        switch (f.tagOf(inst)) {
            .addr_of => {
                const local = f.localOf(inst);
                if (f.slotRoleOf(local) == .value and numericWords(module, f.locals[local.index()]) != null)
                    address.* = .{ .buffer = .{ .local = local } };
            },
            .load => {
                const local = f.localOf(inst);
                if (f.resultRoleOf(inst) == .managed_address and aggregate(module, f.typeOf(inst)) and local.index() < f.param_count)
                    address.* = .{ .buffer = .{ .local = local } };
            },
            .call => if (aggregate(module, f.typeOf(inst))) {
                address.* = .{ .buffer = .{ .returned = inst } };
            },
            .static_addr => {
                const object = address_bounds.staticObject(module, f, inst) orelse continue;
                if (aggregate(module, object.ty) and numericElement(module, object.ty) == .u32)
                    address.* = .{ .buffer = .{ .static = object.index } };
            },
            .field_addr => {
                const field = f.fieldAddrOf(inst);
                const base = addresses[field.base.index()] orelse continue;
                if (!valueOfType(f, field.offset, .u64)) continue;
                const offset = ranges.at(field.offset, inst) orelse continue;
                const at: Address = .{ .buffer = base.buffer, .offset = gpu_ranges.operation(.add, base.offset, offset) orelse continue };
                if (at.fits(module, f, f.typeOf(inst))) address.* = at;
            },
            else => {},
        }
    }
    return addresses;
}

fn scalar(ty: TypeId) bool {
    return ty.isFloat() or ty == .u32 or ty == .i32 or ty == .bool_;
}

fn wideInteger(ty: TypeId) bool {
    return ty == .i64 or ty == .u64;
}

fn signedInteger(ty: TypeId) bool {
    return ty == .i32 or ty == .i64;
}

fn hasIntegerProof(indices: *const Ranges, inst: InstId, ty: TypeId, native_integers: bool) bool {
    if (native_integers and ty != .bool_) return indices.nativeAt(inst, inst) != null;
    return if (ty == .i32) indices.signedAt(inst) != null else indices.at(inst, inst) != null;
}

fn valueOfType(f: *const Mir, inst: InstId, ty: TypeId) bool {
    return f.resultRoleOf(inst) == .value and f.typeOf(inst) == ty;
}

/// Scalar ABI arguments and results use registers. Aggregate values are copied
/// into the exact argument or output buffer that the emitter allocates.
fn abiOperand(module: *const Module, f: *const Mir, addresses: []const ?Address, inst: InstId, ty: TypeId, destination: Buffer, native_integers: bool) bool {
    if (scalar(ty) or (native_integers and wideInteger(ty))) return valueOfType(f, inst, ty);
    if (f.typeOf(inst) != ty or !aggregate(module, ty)) return false;
    const source = addresses[inst.index()] orelse return false;
    return source.canCopy(.{ .buffer = destination }, module, f, ty);
}

fn gpuType(ty: TypeId, profile: Profile) []const u8 {
    return if (ty == .bool_) "i1" else storageScalarType(ty, profile);
}

fn registerType(ty: TypeId, profile: Profile, native_integers: bool) []const u8 {
    return if (native_integers and wideInteger(ty)) "i64" else gpuType(ty, profile);
}

fn storageScalarType(ty: TypeId, profile: Profile) []const u8 {
    if (ty == .f64) return "f64";
    return if (ty == .f32 and profile != .software) "f32" else "i32";
}

const Plan = struct {
    gpa: std.mem.Allocator,
    module: *const Module,
    counts: count_ranges.Counts,
    input_type: TypeId = .f32,
    typed: bool = false,
    strict_f64: bool = false,
    mixed_conversion: bool = false,
    int64_storage: bool = false,
    native_integers: bool = false,
    integer_to_f32: bool = false,
    wide_integer_to_f32: bool = false,
    functions: std.AutoHashMapUnmanaged(FunctionId, Body) = .empty,
    bodies: std.ArrayList(FunctionId) = .empty,
    checked_statics: std.AutoHashMapUnmanaged(u32, void) = .empty,

    fn forSelector(gpa: std.mem.Allocator, module: *const Module, kind: Kind) Plan {
        return .{
            .gpa = gpa,
            .module = module,
            // A word generator may construct Float32 values and return their
            // bit patterns. The bindings remain single words throughout.
            .input_type = if (kind == .generate_words or kind == .map_indexed_words) .f32 else kind.inputType(),
            .typed = kind.isTyped(),
            .strict_f64 = kind.inputType() == .f64,
            .counts = .{ .gpa = gpa, .module = module },
        };
    }

    fn deinit(self: *Plan) void {
        var bodies = self.functions.valueIterator();
        while (bodies.next()) |body| {
            body.deinit(self.gpa);
        }
        self.functions.deinit(self.gpa);
        self.bodies.deinit(self.gpa);
        self.checked_statics.deinit(self.gpa);
        self.counts.deinit();
    }

    fn observe(self: *Plan, arena: std.mem.Allocator, roots: []const FunctionId, external: bool) !float_observations.Results {
        const functions = try arena.alloc(float_observations.Function, self.bodies.items.len);
        for (self.bodies.items, functions) |id, *function| {
            function.* = .{ .id = id, .body = self.module.functionOf(id), .blocks = self.functions.get(id).?.blocks };
        }
        return float_observations.analyzeRoots(arena, functions, roots, external);
    }

    fn admits(self: *Plan, root: FunctionId) std.mem.Allocator.Error!bool {
        if (self.functions.get(root)) |known| return known.state == .accepted;
        const Frame = struct { id: FunctionId, next: usize = 0 };
        var stack: std.ArrayList(Frame) = .empty;
        defer stack.deinit(self.gpa);
        const root_body = (try self.prepare(root)) orelse return false;
        try self.keep(root, root_body);
        try stack.append(self.gpa, .{ .id = root });
        while (stack.items.len != 0) {
            const frame = &stack.items[stack.items.len - 1];
            const id = frame.id;
            const body = self.functions.get(id).?;
            if (frame.next == body.calls.len) {
                self.functions.getPtr(id).?.state = .accepted;
                try self.bodies.append(self.gpa, id);
                _ = stack.pop();
                continue;
            }
            const target = body.calls[frame.next];
            frame.next += 1;
            if (self.functions.get(target)) |known| {
                if (known.state != .accepted) return false;
            } else {
                const called = (try self.prepare(target)) orelse return false;
                try self.keep(target, called);
                try stack.append(self.gpa, .{ .id = target });
            }
        }
        return true;
    }

    fn keep(self: *Plan, id: FunctionId, body: Body) !void {
        var owned = body;
        errdefer owned.deinit(self.gpa);
        try self.functions.put(self.gpa, id, body);
    }

    fn admitsStatic(self: *Plan, index: u32) !bool {
        if (self.checked_statics.contains(index)) return true;
        const data = self.module.statics[index];
        const words = numericWords(self.module, data.ty) orelse return false;
        if (words == 0 or data.parts.len != words) return false;
        for (data.parts, 0..) |part, word| {
            if (part.offset != word * 4 or part.ty != .u32 or part.value != .constant) return false;
        }
        try self.checked_statics.put(self.gpa, index, {});
        return true;
    }

    fn supportsFloat(self: *Plan, ty: TypeId) bool {
        const element = numericElement(self.module, ty) orelse return true;
        if (!element.isFloat()) return true;
        if (!self.typed and element != self.input_type) return false;
        self.strict_f64 = self.strict_f64 or element == .f64;
        return true;
    }

    fn admitsScalar(self: *const Plan, ty: TypeId) bool {
        return scalar(ty) or (self.native_integers and wideInteger(ty));
    }

    fn needsInt64(self: *const Plan) bool {
        return self.int64_storage or self.native_integers;
    }

    fn admitsCandidate(self: *Plan, root: Candidate) !bool {
        return try self.admits(root.function) and (root.other == .none or try self.admits(root.other));
    }

    fn prepare(self: *Plan, id: FunctionId) std.mem.Allocator.Error!?Body {
        if (self.module.isExternal(id)) return null;
        const f = self.module.functionOf(id);
        const native = self.native_integers;
        if (!self.admitsScalar(f.return_type) and !aggregate(self.module, f.return_type)) return null;
        if (!self.supportsFloat(f.return_type)) return null;
        var indices = (try Ranges.init(self.gpa, f, .{ .counts = &self.counts, .function = id }, native)) orelse return null;
        var retained = false;
        defer if (!retained) indices.deinit(self.gpa);
        const params = self.module.types.callableParams(self.module.types.get(f.signature).callable);
        for (f.locals, f.slot_roles, 0..) |ty, role, i| {
            if (!self.supportsFloat(ty)) return null;
            if (i < f.param_count) {
                const param = params[i];
                if (param.convention == .inout or param.stable_address) return null;
                if (aggregate(self.module, ty)) continue;
            }
            if (role != .value) return null;
            if (self.admitsScalar(ty)) continue;
            if (i < f.param_count) return null;
            if (ty == .u64 and indices.loops.local_loops[i] != .none) continue;
            if (numericWords(self.module, ty) == null) return null;
        }
        const addresses = try addressFacts(self.gpa, self.module, f, &indices);
        defer if (!retained) self.gpa.free(addresses);
        var blocks: std.ArrayList(BlockId) = .empty;
        defer blocks.deinit(self.gpa);
        var calls: std.ArrayList(FunctionId) = .empty;
        defer calls.deinit(self.gpa);
        const seen = try self.gpa.alloc(bool, f.blocks.len);
        defer self.gpa.free(seen);
        @memset(seen, false);
        try blocks.append(self.gpa, f.entry);
        seen[f.entry.index()] = true;
        var cursor: usize = 0;
        while (cursor < blocks.items.len) : (cursor += 1) {
            const block = blocks.items[cursor];
            for (f.instsOf(block)) |inst| {
                if (!self.supportsFloat(f.typeOf(inst))) return null;
                switch (f.tagOf(inst)) {
                    .constant => {
                        const ty = f.typeOf(inst);
                        if (!self.admitsScalar(ty) and ty != .unit and
                            indices.at(inst, inst) == null and gpu_ranges.literalWord(f, inst) == null) return null;
                    },
                    .load => {
                        const ty = f.typeOf(inst);
                        if (aggregate(self.module, ty)) {
                            if (addresses[inst.index()] == null) return null;
                        } else if (!valueOfType(f, inst, f.locals[f.localOf(inst).index()]) or
                            (!self.admitsScalar(ty) and indices.at(inst, inst) == null)) return null;
                    },
                    .neg => {
                        const ty = f.typeOf(inst);
                        if (!valueOfType(f, inst, ty) or !valueOfType(f, f.unaryOf(inst), ty)) return null;
                        if (!ty.isFloat() and (!(ty == .i32 or (native and ty == .i64)) or !hasIntegerProof(&indices, inst, ty, native))) return null;
                        self.int64_storage = self.int64_storage or ty == .f64;
                    },
                    .float_extend, .float_truncate => {
                        const from: TypeId, const to: TypeId = if (f.tagOf(inst) == .float_extend) .{ .f32, .f64 } else .{ .f64, .f32 };
                        if (!self.typed or !valueOfType(f, inst, to) or !valueOfType(f, f.unaryOf(inst), from)) return null;
                        self.mixed_conversion = true;
                    },
                    .int_to_float => {
                        const input = f.unaryOf(inst);
                        const from = f.typeOf(input);
                        const to = f.typeOf(inst);
                        const native_operand = native and wideInteger(from);
                        if (!valueOfType(f, input, from) or !valueOfType(f, inst, to) or !to.isFloat() or
                            (from != .i32 and from != .u32 and !native_operand and
                                (from != .u64 or indices.at(input, inst) == null))) return null;
                        self.integer_to_f32 = self.integer_to_f32 or to == .f32;
                        self.wide_integer_to_f32 = self.wide_integer_to_f32 or (to == .f32 and native_operand);
                    },
                    .bit_cast => {
                        const input = f.unaryOf(inst);
                        const source = f.typeOf(input);
                        const result = f.typeOf(inst);
                        if (!((source == .f32 and result == .u32) or (source == .u32 and result == .f32)) or
                            !valueOfType(f, input, source)) return null;
                    },
                    .bit_and, .bit_or, .bit_xor => {
                        const ty = f.typeOf(inst);
                        const operands = f.binaryOf(inst);
                        if (ty != .u32 or !valueOfType(f, operands.lhs, ty) or !valueOfType(f, operands.rhs, ty)) return null;
                    },
                    .add, .sub, .mul, .div, .rem => {
                        const ty = f.typeOf(inst);
                        const operands = f.binaryOf(inst);
                        if (!valueOfType(f, operands.lhs, ty) or !valueOfType(f, operands.rhs, ty)) return null;
                        if (ty.isFloat()) {
                            if (f.tagOf(inst) == .rem) return null;
                            self.int64_storage = self.int64_storage or (ty == .f64 and f.tagOf(inst) == .div);
                        } else if ((ty != .u64 and ty != .u32 and ty != .i32 and !(native and ty == .i64)) or !hasIntegerProof(&indices, inst, ty, native)) return null;
                    },
                    .cmp_eq, .cmp_ne, .cmp_lt, .cmp_le, .cmp_gt, .cmp_ge => {
                        const operands = f.binaryOf(inst);
                        const ty = f.typeOf(operands.lhs);
                        if (!valueOfType(f, operands.lhs, ty) or !valueOfType(f, operands.rhs, ty)) return null;
                        if (!self.admitsScalar(ty) and (ty != .u64 or indices.at(operands.lhs, inst) == null or indices.at(operands.rhs, inst) == null)) return null;
                    },
                    .addr_of, .field_addr => if (addresses[inst.index()] == null) return null,
                    .static_addr => if (addresses[inst.index()] == null or !try self.admitsStatic(f.staticOf(inst))) return null,
                    .load_indirect => {
                        const address = addresses[f.unaryOf(inst).index()] orelse return null;
                        const ty = f.typeOf(inst);
                        if (!scalar(ty) or !address.fits(self.module, f, ty)) return null;
                    },
                    .store_indirect => {
                        const pair = f.binaryOf(inst);
                        const address = addresses[pair.lhs.index()] orelse return null;
                        const ty = f.typeOf(inst);
                        if (address.buffer == .static or !scalar(ty) or !valueOfType(f, pair.rhs, ty) or !address.fits(self.module, f, ty)) return null;
                    },
                    .copy_value, .move_value => {
                        const pair = f.binaryOf(inst);
                        const destination = addresses[pair.lhs.index()] orelse return null;
                        const source = addresses[pair.rhs.index()] orelse return null;
                        if (!source.canCopy(destination, self.module, f, f.typeOf(inst))) return null;
                    },
                    .check => if (!hasIntegerProof(&indices, inst, f.typeOf(inst), native)) return null,
                    .float_to_int => if (f.typeOf(f.unaryOf(inst)) != .f32 or indices.at(inst, inst) == null) return null,
                    .call => {
                        const call = f.callOf(inst);
                        const callee = self.module.functionOf(call.func);
                        if (call.args.len != callee.param_count or callee.return_type != f.typeOf(inst)) return null;
                        if (self.admitsScalar(f.typeOf(inst))) {
                            if (f.resultRoleOf(inst) != .value) return null;
                        } else if (addresses[inst.index()] == null) return null;
                        for (call.args, 0..) |arg, i| {
                            const destination: Buffer = .{ .argument = .{ .call = inst, .index = @intCast(i) } };
                            if (!abiOperand(self.module, f, addresses, arg, callee.locals[i], destination, native)) return null;
                        }
                        try calls.append(self.gpa, call.func);
                    },
                    .store => {
                        const stored = f.storeOf(inst);
                        const ty = f.locals[stored.local.index()];
                        if (!valueOfType(f, stored.value, ty) or (!self.admitsScalar(ty) and (ty != .u64 or indices.at(stored.value, inst) == null))) return null;
                    },
                    else => return null,
                }
            }
            const term = f.terminatorOf(block);
            switch (f.tagOf(term)) {
                .ret => if (!abiOperand(self.module, f, addresses, f.unaryOf(term), f.return_type, .output, native)) return null,
                .jump => try appendBlock(self.gpa, &blocks, seen, f.targetOf(term)),
                .branch => {
                    const branch = f.branchOf(term);
                    if (!valueOfType(f, branch.cond, .bool_)) return null;
                    if (indices.knownBranch(term)) |target| {
                        try appendBlock(self.gpa, &blocks, seen, target);
                    } else {
                        try appendBlock(self.gpa, &blocks, seen, branch.then_block);
                        try appendBlock(self.gpa, &blocks, seen, branch.else_block);
                    }
                },
                else => return null,
            }
        }
        const kept_blocks = try blocks.toOwnedSlice(self.gpa);
        errdefer self.gpa.free(kept_blocks);
        const kept_calls = try calls.toOwnedSlice(self.gpa);
        retained = true;
        return .{ .native_integers = native, .blocks = kept_blocks, .calls = kept_calls, .indices = indices, .addresses = addresses };
    }
};

fn appendBlock(gpa: std.mem.Allocator, blocks: *std.ArrayList(BlockId), seen: []bool, id: BlockId) !void {
    if (seen[id.index()]) return;
    seen[id.index()] = true;
    try blocks.append(gpa, id);
}

/// The body's scalar lowering may poll the mask, but cannot set it.
fn replayMaskUnchanged(plan: *const Plan, f: *const Mir, blocks: []const BlockId, checks: []const replay_facts.Proof, addends: []const bool, count: ?replay_induction.Count) bool {
    for (blocks) |block| for (f.instsOf(block)) |inst| {
        if (count) |counter| {
            if (inst == counter.condition or inst == counter.update) continue;
        }
        const tag = f.tagOf(inst);
        switch (tag) {
            .constant, .load, .store, .neg, .bit_cast, .bit_and, .bit_or, .bit_xor, .rem, .float_to_int, .check, .static_addr, .field_addr, .load_indirect => {},
            .call => if (!plan.functions.get(f.callOf(inst).func).?.replay_mask_unchanged) return false,
            .div => if (f.typeOf(inst) == .f32 and
                replay_facts.exactDivisionReciprocal(f, f.binaryOf(inst).rhs) != null) return false,
            .add, .sub, .mul => {
                if (f.typeOf(inst) != .f32 or replay_facts.exactBitsOf(f, inst) != null) continue;
                if (!nativeOperands(f, inst, Helper.arithmetic(tag), .guarded, checkedOperands(f, inst, checks, addends))) return false;
            },
            .cmp_eq, .cmp_ne, .cmp_lt, .cmp_le, .cmp_gt, .cmp_ge => {
                if (f.typeOf(f.binaryOf(inst).lhs) != .f32) continue;
                if (!nativeOperands(f, inst, Helper.comparison(tag), .guarded, checks[inst.index()].operands)) return false;
            },
            else => return false,
        }
    };
    return true;
}

fn replaySafeStorage(f: *const Mir, body: Body) bool {
    for (f.locals) |ty| if (!scalar(ty)) return false;
    for (body.blocks) |block| {
        for (f.instsOf(block)) |inst| switch (f.tagOf(inst)) {
            .addr_of, .store_indirect, .copy_value, .move_value => return false,
            .field_addr => if (body.addresses[inst.index()].?.buffer != .static) return false,
            .load_indirect => if (body.addresses[f.unaryOf(inst).index()].?.buffer != .static) return false,
            else => {},
        };
    }
    return true;
}

// Speculative comparisons can select a different path. Integer proofs
// cover every path, and a conversion reached after a replay failure uses a
// count from its certified interval. Only private scalar slots and bounded
// reads of immutable tables are permitted.
fn prepareReplay(plan: *Plan) !bool {
    var loop = false;
    for (plan.bodies.items) |id| {
        const f = plan.module.functionOf(id);
        const body = plan.functions.getPtr(id).?;
        if (!scalar(f.return_type) or !replaySafeStorage(f, body.*)) return false;
        var flow = try control_flow.analyze(plan.gpa, f);
        defer flow.deinit(plan.gpa);
        if (flow.cycle_edge == null) continue;
        const header = replay_induction.guardedHeader(f, flow) orelse return false;
        const term = f.terminatorOf(header);
        if (body.indices.knownBranch(term) != null) return false;
        const inside = try plan.gpa.alloc(bool, f.blocks.len);
        defer plan.gpa.free(inside);
        if (try flow.markNaturalLoop(plan.gpa, header, inside) != null) return false;
        const branch = f.branchOf(term);
        const continue_when = inside[branch.then_block.index()];
        if (continue_when == inside[branch.else_block.index()]) return false;
        const count = replay_induction.prove(plan.module, f, flow, header, inside);
        // A short loop cannot amortize another shader copy and branch.
        const addends = if (count != null and count.?.limit -| count.?.initial > 4)
            try replay_facts.invariantAddends(plan.gpa, f, body.blocks, inside)
        else
            &.{};
        const checks = replay_facts.qualifyLoop(plan.gpa, f, body.blocks, inside, addends) catch |err| {
            plan.gpa.free(addends);
            return err;
        };
        body.replay_loop = .{
            .header = header,
            .continue_when = continue_when,
            .count = count,
            .qualified_addends = addends,
            .qualified_checks = checks,
        };
        loop = true;
    }
    if (!loop) return false;
    // Admission records callees before callers. A qualified loop can move
    // the poll into its dispatch when no instruction or callee can change
    // the mask. Generic replay loops remain conservative call effects.
    for (plan.bodies.items) |id| {
        const f = plan.module.functionOf(id);
        const body = plan.functions.getPtr(id).?;
        if (body.replay_loop) |*recurrence| {
            if (recurrence.qualified_checks.len != 0)
                recurrence.poll_on_entry = replayMaskUnchanged(plan, f, body.blocks, recurrence.qualified_checks, recurrence.qualified_addends, recurrence.count);
        } else {
            const checks = try replay_facts.analyze(plan.gpa, f, body.blocks, &.{});
            body.replay_checks = checks;
            body.replay_mask_unchanged = replayMaskUnchanged(plan, f, body.blocks, checks, &.{}, null);
        }
    }
    return true;
}

fn writeEntryResult(w: *std.Io.Writer, result: TypeId, value: []const u8, bits: []const u8) !void {
    if (result == .f32) {
        try w.print("      %{s} = arith.bitcast %{s} : f32 to i32\n", .{ bits, value });
    } else if (result == .bool_) {
        try w.print("      %{s} = arith.extui %{s} : i1 to i32\n", .{ bits, value });
    }
    try w.print("      return %{s} : i32\n", .{if (result == .f32 or result == .bool_) bits else value});
}

fn writeReplayWrapper(w: *std.Io.Writer, root: FunctionId, signature: ElementwiseSignature, entry_qualified: bool) !void {
    const binary = signature.right != .unit;
    const result = signature.result;
    const result_type = gpuType(result, .guarded);
    const second_argument = if (binary) ", %y" else "";
    const second_type = if (binary) ", f32" else "";
    try w.print("    func.func @linea_replayed_kernel(%a: i32{s}) -> i32 {{\n", .{if (binary) ", %b: i32" else ""});
    if (!entry_qualified) try w.writeAll("      spirv.FunctionCall @linea_replay_begin() : () -> ()\n");
    try w.writeAll("      %x = arith.bitcast %a : i32 to f32\n");
    if (binary) try w.writeAll("      %y = arith.bitcast %b : i32 to f32\n");
    if (entry_qualified) {
        try w.print("      %mask = arith.constant 2147483647 : i32\n      %minimum = arith.constant {d} : i32\n      %zero = arith.constant 0 : i32\n", .{entry_ranges.entry_minimum});
        const inputs: []const []const u8 = if (binary) &.{ "a", "b" } else &.{"a"};
        for (inputs) |input| try w.print(
            \\      %abs_{0s} = arith.andi %{0s}, %mask : i32
            \\      %zero_{0s} = arith.cmpi eq, %abs_{0s}, %zero : i32
            \\      %large_{0s} = arith.cmpi uge, %abs_{0s}, %minimum : i32
            \\      %safe_{0s} = arith.ori %zero_{0s}, %large_{0s} : i1
            \\
        , .{input});
        if (binary) try w.writeAll("      %both_safe = arith.andi %safe_a, %safe_b : i1\n");
        try w.print("      cf.cond_br %{s}, ^entry_qualified, ^replay\n    ^entry_qualified:\n", .{if (binary) "both_safe" else "safe_a"});
        try w.print("      %qualified_value = func.call @linea_range_dev{d}(%x{s}) : (f32{s}) -> {s}\n", .{ root.index(), second_argument, second_type, result_type });
        try writeEntryResult(w, result, "qualified_value", "qualified_bits");
        try w.writeAll("    ^replay:\n");
        try w.writeAll("      spirv.FunctionCall @linea_replay_begin() : () -> ()\n");
    }
    try w.print(
        \\      %candidate = func.call @linea_replay_dev{d}(%x{s}) : (f32{s}) -> {s}
        \\      %exact = spirv.FunctionCall @linea_replay_can_continue() : () -> i1
        \\      cf.cond_br %exact, ^valid, ^fallback
        \\    ^valid:
        \\
    , .{ root.index(), second_argument, second_type, result_type });
    try writeEntryResult(w, result, "candidate", "candidate_bits");
    try w.print("    ^fallback:\n      %result = func.call @linea_dev{d}(%x{s}) : (f32{s}) -> {s}\n", .{
        root.index(), second_argument, second_type, result_type,
    });
    try writeEntryResult(w, result, "result", "result_bits");
    try w.writeAll("    }\n");
}

const elementwise_widths = [_]struct { width: []const u8, suffix: []const u8 }{
    .{ .width = "64", .suffix = "" },
    .{ .width = "32", .suffix = "_32" },
    .{ .width = "128", .suffix = "_128" },
};

fn writeBoundEntry(gpa: std.mem.Allocator, w: *std.Io.Writer, template: []const u8, name: []const u8, symbol: []const u8, bindings: Bindings) !void {
    const calls = try std.mem.replaceOwned(u8, gpa, template, "spirv.FunctionCall @ROOT", "func.call @ROOT");
    defer gpa.free(calls);
    const body = try std.mem.replaceOwned(u8, gpa, calls, "@ROOT", name);
    defer gpa.free(body);
    for (elementwise_widths) |variant| {
        const entry_name = try std.fmt.allocPrint(gpa, "@{s}{s}", .{ symbol, variant.suffix });
        defer gpa.free(entry_name);
        try bindings.writeEntry(gpa, w, body, entry_name, variant.width);
    }
}

fn writeIndexedWords(gpa: std.mem.Allocator, w: *std.Io.Writer, entry: []const u8, indexed: bool) !void {
    const load =
        \\      %in = spirv.mlir.addressof @input : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>
        \\      %at = spirv.AccessChain %in[%idx0, %i] : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>, i32, i32 -> !spirv.ptr<i32, StorageBuffer>
        \\      %word = spirv.Load "StorageBuffer" %at : i32
    ;
    const source = try std.mem.replaceOwned(u8, gpa, @embedFile("gpu/generate.mlir"), "      // LOAD_WORD", if (indexed) load else "");
    defer gpa.free(source);
    const args = try std.mem.replaceOwned(u8, gpa, source, "@WORD_ARG", if (indexed) "%word, " else "");
    defer gpa.free(args);
    const body = try std.mem.replaceOwned(u8, gpa, args, "@WORD_TYPE", if (indexed) "i32, " else "");
    defer gpa.free(body);
    try writeBoundEntry(gpa, w, body, entry, "linea_generate_words", Bindings.homogeneous(.narrow));
}

fn writeOuterEntry(gpa: std.mem.Allocator, w: *std.Io.Writer, body: []const u8, symbol: []const u8, indices: []const u8, bindings: Bindings) !void {
    const indexed = try std.mem.replaceOwned(u8, gpa, @embedFile("gpu/outer.mlir"), "    // LOAD_INDICES", indices);
    defer gpa.free(indexed);
    try writeBoundEntry(gpa, w, indexed, body, symbol, bindings);
}

/// An unavailable device profile writes nothing. Its caller can preserve a
/// host function without pretending that function has a device implementation.
fn emit(plan: *Plan, w: *std.Io.Writer, root: FunctionId, kind: Kind, projection: ?Projection, profile: Profile, usage: *DeviceUsage) !bool {
    if (kind == .map_split_typed) {
        const signature = ElementwiseSignature.ofFunction(plan.module.functionOf(root));
        const result = numericElement(plan.module, signature.result) orelse return false;
        // The two storage bindings hold independent 32-bit words.
        if (plan.strict_f64 or plan.native_integers or ElementwiseSignature.word(signature.left, false) != .narrow or
            ElementwiseSignature.word(result, false) != .narrow) return false;
    }
    if (plan.strict_f64 or plan.native_integers) return emitWide(plan, w, root, kind, projection, profile, usage);
    const module = plan.module;
    const gpa = plan.gpa;
    if (projection) |view| {
        var any = kind == .matmul and view.launch_support;
        for (plan.bodies.items) |id| any = any or view.definitions[id.index()];
        if (!any) return false;
    }
    const staged = kind != .matmul;
    const matrix = kind.base() == .matmul;
    const launch = if (projection) |view| view.launch_support else true;
    const software = if (projection) |view| view.software_bodies else true;
    const signature = if (staged) ElementwiseSignature.ofFunction(module.functionOf(root)) else undefined;
    // The invocation-wide replay wrapper currently requires Float32 inputs.
    // The invocation replay adapter has at most two arguments. Uniform
    // zips use the ordinary per-operation guards on guarded devices.
    const replay = projection == null and profile == .guarded and staged and !matrix and kind != .map_split_typed and signature.uniform_count == 0 and signature.left == .f32 and
        (signature.right == .unit or signature.right == .f32) and try prepareReplay(plan);
    var entry_arena = std.heap.ArenaAllocator.init(gpa);
    defer entry_arena.deinit();
    const entry_qualification = if (replay) blk: {
        const loop = plan.functions.get(root).?.replay_loop orelse break :blk null;
        const count = loop.count orelse break :blk null;
        break :blk try entry_ranges.prove(entry_arena.allocator(), module, plan.bodies.items, root, loop.header, count);
    } else null;
    var observation_arena = std.heap.ArenaAllocator.init(gpa);
    defer observation_arena.deinit();
    const observed_bits: float_observations.Results = if (staged and profile != .software)
        try plan.observe(observation_arena.allocator(), &.{root}, projection != null)
    else
        .empty;
    if (staged and projection != null) {
        try w.print("module {{\n  gpu.module @linea_device{d} attributes {{sym_visibility = \"private\", spirv.target_env = #spirv.target_env<#spirv.vce<v1.3, [Shader], []>, #spirv.resource_limits<>>}} {{\n", .{root.index()});
    } else {
        const vce = arithmetic.capabilities(profile);
        if (staged) {
            try w.print("module {{\n  gpu.module @linea_device attributes {{sym_visibility = \"private\", spirv.target_env = #spirv.target_env<{s}, #spirv.resource_limits<>>}} {{\n", .{vce});
        } else try w.print("spirv.module Logical GLSL450 requires {s} {{\n", .{vce});
    }
    // The production order remains exact. Inspection emits source bodies before
    // support, collecting references in the same instruction writer.
    if (projection == null) {
        try writeGlobals(w, kind);
        try arithmetic.writeHelpers(w, profile);
    }
    try writeIntegerConversionSupport(w, plan, profile);
    for (plan.bodies.items) |id| {
        if (projection) |view| {
            if (!view.definitions[id.index()]) continue;
        }
        const f = module.functionOf(id);
        for (plan.functions.get(id).?.blocks) |block| for (f.instsOf(block)) |inst| {
            if (f.tagOf(inst) == .static_addr) try usage.statics.put(gpa, f.staticOf(inst), {});
        };
    }
    for (usage.statics.keys()) |index| try writeStaticTable(w, module, index);
    for (plan.bodies.items) |id| {
        if (projection) |view| {
            if (!view.definitions[id.index()]) continue;
        }
        try writeFunction(gpa, w, module, id, plan.functions.get(id).?, projection, usage, profile, .ordinary, observed_bits.get(id) orelse &.{}, &.{});
    }
    if (replay) {
        try arithmetic.writeReplayHelpers(w);
        for (plan.bodies.items) |id| {
            const body = plan.functions.get(id).?;
            const observed = observed_bits.get(id).?;
            if (body.replay_loop != null and body.replay_loop.?.qualified_addends.len != 0) {
                try writeFunction(gpa, w, module, id, body, null, usage, profile, .generic, observed, &.{});
                try writeFunction(gpa, w, module, id, body, null, usage, profile, .qualified, observed, &.{});
                try writeReplayDispatch(w, module.functionOf(id), id, body.replay_loop.?);
            } else {
                try writeFunction(gpa, w, module, id, body, null, usage, profile, .replay, observed, &.{});
            }
        }
        if (entry_qualification) |qualification| for (plan.bodies.items) |id| {
            const body = plan.functions.get(id).?;
            try writeFunction(gpa, w, module, id, body, null, usage, profile, .entry_qualified, observed_bits.get(id).?, qualification.nanResults(id));
        };
        try writeReplayWrapper(w, root, signature, entry_qualification != null);
    }
    if (profile != .software) {
        if (matrix and launch) {
            // The ordered sum exposes only the final canonical NaN
            // and cannot distinguish either sign of a zero product.
            usage.unobserved.insert(.add);
            usage.unobserved.insert(.mul);
        }
        try writeUsedNumericSpecializations(w, profile, usage, replay);
    }
    if (projection) |view| {
        if (launch and kind != .matmul) try usage.calls.put(gpa, root, {});
        for (plan.bodies.items) |id| {
            if (!view.definitions[id.index()] and usage.calls.contains(id)) try writeDeclaration(w, module, id, projection, false);
        }
        if (software) {
            try arithmetic.writeHelpers(w, profile);
        } else {
            if (matrix and launch) {
                usage.helpers.insert(.mul);
                usage.helpers.insert(.add);
            }
            try writeHelperImports(w, usage.helpers);
        }
        if (launch) try writeGlobals(w, kind);
    }
    if (launch and kind == .matmul) {
        try matmul.write(w, profile);
        try matmul.writeBatched(w, profile, .narrow);
        try matmul.writeSeededBatched(w, profile);
        if (profile == .guarded) try matmul.writeClassified(w, null);
        try matmul.writeTransposed(w, profile);
    }
    if (launch and staged) {
        var name: std.Io.Writer.Allocating = .init(gpa);
        defer name.deinit();
        try writeDeviceName(&name.writer, root, projection);
        const native_entry = profile != .software;
        const split = kind == .map_split_typed;
        const adapter = kind != .generate_words and kind != .map_indexed_words and (native_entry or signature.hasBoolean());
        const entry = if (split) "@linea_split_entry" else if (adapter) "@linea_native_entry" else name.written();
        if (split) {
            try writeSplitEntry(w, module, root, projection, signature, profile, entry);
        } else if (adapter) try writeNamedMixedEntry(w, root, projection, signature, Bindings.homogeneous(.narrow), profile, false, entry);
        const map_entry = if (replay) "@linea_replayed_kernel" else entry;
        if (kind == .scan_words) {
            const scan = try std.mem.replaceOwned(u8, gpa, @embedFile("gpu/scan_words.mlir"), "@COMBINE", entry);
            defer gpa.free(scan);
            try w.writeAll(scan);
        }
        if (kind == .reduce) {
            try reduction.write(w, entry, if (native_entry) .staged_prefetch else .staged);
            const axis_fold = try std.mem.replaceOwned(u8, gpa, @embedFile("gpu/axis_reduce.mlir"), "@COMBINE", entry);
            defer gpa.free(axis_fold);
            try w.writeAll(axis_fold);
            try writeAxisFold(w, entry, false);
            try writeAxisFold(w, entry, true);
            try arithmetic.writeModes(w, profile, "linea_axis_reduce");
            try arithmetic.writeModes(w, profile, "linea_axis_reduce_regular");
            try arithmetic.writeModes(w, profile, "linea_axis_scan");
            try writeBoundEntry(gpa, w, @embedFile("gpu/uniform_map.mlir"), map_entry, "linea_uniform", Bindings.homogeneous(.narrow));
        }
        switch (kind.base()) {
            .map => try writeBoundEntry(gpa, w, @embedFile("gpu/map.mlir"), map_entry, "linea_map", Bindings.homogeneous(.narrow)),
            .map_split_typed => try writeBoundEntry(gpa, w, @embedFile("gpu/map_split.mlir"), entry, "linea_map_split", Bindings.homogeneous(.narrow)),
            .scan_words => {},
            .generate_words, .map_indexed_words => try writeIndexedWords(gpa, w, entry, kind == .map_indexed_words),
            .reduce, .zip_words => try writeBinaryEntries(gpa, w, map_entry, Bindings.homogeneous(.narrow)),
            .zip_uniform, .zip_uniform_pair, .zip_uniform_triple => {
                const bindings: Bindings = .{
                    .input = .narrow,
                    .right = .narrow,
                    .output = .narrow,
                    .zip = uniformZipLayout(kind),
                };
                try writeBoundEntry(gpa, w, @embedFile("gpu/zip.mlir"), map_entry, "linea_zip", bindings);
                if (kind == .zip_uniform)
                    try writeBoundEntry(gpa, w, @embedFile("gpu/uniform_map.mlir"), map_entry, "linea_uniform", bindings);
            },
            .matmul => {
                try matmul.writeEpilogue(w, profile, Bindings.homogeneous(.narrow), entry);
                if (profile == .guarded) try matmul.writeClassified(w, entry);
            },
            else => unreachable,
        }
    }
    if (launch) {
        const entries: []const []const u8 = switch (kind.base()) {
            .map => &.{"linea_map"},
            .map_split_typed => &.{"linea_map_split"},
            .scan_words => &.{},
            .generate_words, .map_indexed_words => &.{"linea_generate_words"},
            .zip_words => &.{ "linea_zip", "linea_zip_rows", "linea_zip_columns", "linea_outer_words", "linea_outer_words_flat" },
            .zip_uniform => &.{ "linea_zip", "linea_uniform" },
            .zip_uniform_pair, .zip_uniform_triple => &.{"linea_zip"},
            .reduce => &.{ "linea_reduce", "linea_uniform", "linea_zip", "linea_zip_rows", "linea_zip_columns", "linea_outer_words", "linea_outer_words_flat" },
            .matmul => &.{"linea_matmul"},
            else => unreachable,
        };
        for (entries) |symbol| {
            if (std.mem.eql(u8, symbol, "linea_reduce") or std.mem.eql(u8, symbol, "linea_matmul")) {
                try arithmetic.writeModes(w, profile, symbol);
            } else {
                try writeElementwiseModes(gpa, w, symbol, profile);
            }
        }
        if (kind == .matmul) try arithmetic.writeModes(w, profile, "linea_batched_matmul");
    }
    try w.writeAll(if (staged) "  }\n}\n" else "}\n");
    return true;
}

// Both geometries execute the same ordered fold and compensation. The
// regular entry receives a stride in place of the rank and reads no metadata.
fn writeAxisFold(w: *std.Io.Writer, combine: []const u8, regular: bool) !void {
    const Field = enum { entry, base, local, combine };
    var parts = std.mem.splitScalar(u8, @embedFile("gpu/axis_fold.mlir"), '$');
    try w.writeAll(parts.first());
    while (parts.next()) |field| {
        switch (std.meta.stringToEnum(Field, field).?) {
            .entry => try w.writeAll(if (regular) "linea_axis_reduce_regular" else "linea_axis_reduce"),
            .combine => try w.writeAll(combine),
            .base => if (regular) try w.writeAll(
                \\        %outer = spirv.UDiv %index, %geometry : i32
                \\        %inner = spirv.UMod %index, %geometry : i32
                \\        %block = spirv.IMul %group_count, %geometry : i32
                \\        %start = spirv.IMul %outer, %block : i32
                \\        %base = spirv.IAdd %start, %inner : i32
                \\
            ) else try w.writeAll("        %base = spirv.FunctionCall @linea_axis_offset(%index, %geometry, %one) : (i32, i32, i32) -> i32\n"),
            .local => if (regular)
                try w.writeAll("          %local = spirv.IMul %at, %geometry : i32\n")
            else
                try w.writeAll("          %local = spirv.FunctionCall @linea_axis_offset(%at, %geometry, %two) : (i32, i32, i32) -> i32\n"),
        }
        try w.writeAll(parts.next().?);
    }
}

fn writeBinaryEntries(gpa: std.mem.Allocator, w: *std.Io.Writer, entry: []const u8, bindings: Bindings) !void {
    try writeBoundEntry(gpa, w, @embedFile("gpu/zip.mlir"), entry, "linea_zip", bindings);
    var rows = bindings;
    rows.zip = .rows;
    try writeBoundEntry(gpa, w, @embedFile("gpu/zip.mlir"), entry, "linea_zip_rows", rows);
    var columns = bindings;
    columns.zip = .columns;
    try writeBoundEntry(gpa, w, @embedFile("gpu/zip.mlir"), entry, "linea_zip_columns", columns);
    try writeOuterEntry(gpa, w, entry, "linea_outer_words",
        \\    %column = spirv.CompositeExtract %ids[0 : i32] : vector<3xi32>
        \\    %row = spirv.CompositeExtract %ids[1 : i32] : vector<3xi32>
    , bindings);
    try writeOuterEntry(gpa, w, entry, "linea_outer_words_flat",
        \\    %local_width = spirv.Constant @LOCAL_WIDTH : i32
        \\    %index = spirv.FunctionCall @linea_dispatch_index(%ids, %local_width) : (vector<3xi32>, i32) -> i32
        \\    %column = spirv.UMod %index, %width : i32
        \\    %row = spirv.UDiv %index, %width : i32
    , bindings);
}

fn writeWideModes(w: *std.Io.Writer, entry: []const u8, converts: bool) !void {
    for ([_][]const u8{ "SignedZeroInfNanPreserve", "RoundingModeRTE", "DenormPreserve" }) |mode| {
        try w.print("  spirv.ExecutionMode @{s} \"{s}\", 64\n", .{ entry, mode });
        if (converts) try w.print("  spirv.ExecutionMode @{s} \"{s}\", 32\n", .{ entry, mode });
    }
}

fn writeElementwiseModes(gpa: std.mem.Allocator, w: *std.Io.Writer, entry: []const u8, profile: Profile) !void {
    if (profile == .software) return;
    for (elementwise_widths) |variant| {
        const variant_name = try std.fmt.allocPrint(gpa, "{s}{s}", .{ entry, variant.suffix });
        defer gpa.free(variant_name);
        try arithmetic.writeModes(w, profile, variant_name);
    }
}

fn writeWideElementwiseModes(gpa: std.mem.Allocator, w: *std.Io.Writer, entry: []const u8, converts: bool) !void {
    for (elementwise_widths) |variant| {
        const variant_name = try std.fmt.allocPrint(gpa, "{s}{s}", .{ entry, variant.suffix });
        defer gpa.free(variant_name);
        try writeWideModes(w, variant_name, converts);
    }
}

// A split map calls the ordinary aggregate ABI once, then returns the two
// storage words to the launch wrapper. No wide integer storage is needed.
fn writeSplitEntry(w: *std.Io.Writer, module: *const Module, root: FunctionId, projection: ?Projection, signature: ElementwiseSignature, profile: Profile, name: []const u8) !void {
    const input = registerType(signature.left, profile, false);
    const element = numericElement(module, signature.result).?;
    const word = storageScalarType(element, profile);
    try w.print("    func.func {s}(%a: i32) -> vector<2xi32> {{\n", .{name});
    const value = try writeBindingConversion(w, "a", "value", "i32", input);
    try w.print("      %pair = memref.alloca() : memref<2x{s}, #spirv.storage_class<Function>>\n", .{word});
    try w.writeAll("      func.call ");
    try writeDeviceName(w, root, projection);
    try w.print("(%{s}, %pair) : ({s}, memref<2x{s}, #spirv.storage_class<Function>>) -> ()\n", .{ value, input, word });
    try w.writeAll("      %zero = arith.constant 0 : index\n      %one = arith.constant 1 : index\n");
    try w.print("      %first = memref.load %pair[%zero] : memref<2x{s}, #spirv.storage_class<Function>>\n", .{word});
    try w.print("      %second = memref.load %pair[%one] : memref<2x{s}, #spirv.storage_class<Function>>\n", .{word});
    const first = try writeBindingConversion(w, "first", "first_bits", word, "i32");
    const second = try writeBindingConversion(w, "second", "second_bits", word, "i32");
    try w.print("      %words = spirv.CompositeConstruct %{s}, %{s} : (i32, i32) -> vector<2xi32>\n", .{ first, second });
    try w.writeAll("      return %words : vector<2xi32>\n    }\n");
}

const uniform_names = [_][]const u8{ "", "_second", "_third" };

fn writeNamedMixedEntry(w: *std.Io.Writer, root: FunctionId, projection: ?Projection, signature: ElementwiseSignature, bindings: Bindings, profile: Profile, native_integers: bool, name: []const u8) !void {
    const binary = signature.right != .unit;
    const left = registerType(signature.left, profile, native_integers);
    const right = registerType(signature.right, profile, native_integers);
    const result = registerType(signature.result, profile, native_integers);
    try w.print("    func.func {s}(%a: {s}", .{ name, bindings.input.ty() });
    if (binary) try w.print(", %b: {s}", .{bindings.right.ty()});
    for (uniform_names[0..signature.uniform_count]) |suffix| try w.print(", %scalar{s}: i32", .{suffix});
    try w.print(") -> {s} {{\n", .{bindings.output.ty()});
    const a = try writeBindingConversion(w, "a", "x", bindings.input.ty(), left);
    const b = if (binary) try writeBindingConversion(w, "b", "y", bindings.right.ty(), right) else "";
    for (uniform_names[0..signature.uniform_count]) |suffix|
        try w.print("      %factor{s} = arith.bitcast %scalar{s} : i32 to f32\n", .{ suffix, suffix });
    try w.writeAll("      %value = func.call ");
    try writeDeviceName(w, root, projection);
    try w.print("(%{s}", .{a});
    if (binary) try w.print(", %{s}", .{b});
    for (uniform_names[0..signature.uniform_count]) |suffix| try w.print(", %factor{s}", .{suffix});
    try w.print(") : ({s}", .{left});
    if (binary) try w.print(", {s}", .{right});
    for (0..signature.uniform_count) |_| try w.writeAll(", f32");
    try w.print(") -> {s}\n", .{result});
    const output = try writeBindingConversion(w, "value", "bits", result, bindings.output.ty());
    try w.print("      return %{s} : {s}\n    }}\n", .{ output, bindings.output.ty() });
}

// Storage bindings carry 32-bit Boolean words. Shader functions use i1 as
// their logical Boolean type, which SPIR-V represents as OpTypeBool.
fn writeBindingConversion(w: *std.Io.Writer, value: []const u8, converted: []const u8, from: []const u8, to: []const u8) ![]const u8 {
    if (std.mem.eql(u8, from, to)) return value;
    if (std.mem.eql(u8, to, "i1")) {
        try w.print("      %{s}_zero = arith.constant 0 : i32\n", .{converted});
        try w.print("      %{s} = arith.cmpi ne, %{s}, %{s}_zero : i32\n", .{ converted, value, converted });
    } else {
        const op = if (std.mem.eql(u8, from, "i1")) "extui" else "bitcast";
        try w.print("      %{s} = arith.{s} %{s} : {s} to {s}\n", .{ converted, op, value, from, to });
    }
    return converted;
}

fn wideCapabilities(strict_f64: bool, int64_storage: bool, profile: Profile) []const u8 {
    if (!strict_f64) return if (int64_storage) arithmetic.capabilitiesWithInt64(profile) else arithmetic.capabilities(profile);
    return if (int64_storage)
        "#spirv.vce<v1.3, [Shader, Int64, Float64, RoundingModeRTE, SignedZeroInfNanPreserve, DenormPreserve], [SPV_KHR_float_controls]>"
    else
        "#spirv.vce<v1.3, [Shader, Float64, RoundingModeRTE, SignedZeroInfNanPreserve, DenormPreserve], [SPV_KHR_float_controls]>";
}

fn writeIntegerConversionSupport(w: *std.Io.Writer, plan: *const Plan, profile: Profile) !void {
    if (profile == .software and plan.integer_to_f32)
        try w.writeAll(@embedFile("gpu/uint32_to_float32.mlir"));
    if (profile == .software and plan.wide_integer_to_f32)
        try w.writeAll(@embedFile("gpu/uint64_to_float32.mlir"));
}

fn emitWide(plan: *Plan, w: *std.Io.Writer, root: FunctionId, kind: Kind, projection: ?Projection, profile: Profile, usage: *DeviceUsage) !bool {
    const module = plan.module;
    const gpa = plan.gpa;
    const matrix = kind == .matmul_f64;
    const launch = if (projection) |view| view.launch_support else true;
    if (projection) |view| {
        var any = matrix and launch;
        for (plan.bodies.items) |id| any = any or view.definitions[id.index()];
        if (!any) return false;
    }
    const vce = wideCapabilities(plan.strict_f64, plan.needsInt64(), profile);
    if (matrix) {
        try w.print("spirv.module Logical GLSL450 requires {s} {{\n", .{vce});
        if (launch) {
            try writeBoundGlobals(w, kind, Bindings.homogeneous(.float64));
            try matmul.writeFor(w, .software, .float64);
            try writeWideModes(w, "linea_matmul", false);
            try matmul.writeBatched(w, .software, .float64);
            try writeWideModes(w, "linea_batched_matmul", false);
        }
        try w.writeAll("}\n");
        return true;
    }

    try w.writeAll("module {\n  gpu.module @linea_device");
    if (projection != null) try w.print("{d}", .{root.index()});
    try w.print(" attributes {{sym_visibility = \"private\", spirv.target_env = #spirv.target_env<{s}, #spirv.resource_limits<>>}} {{\n", .{vce});
    const signature = ElementwiseSignature.ofFunction(module.functionOf(root));
    const bindings = signature.bindings(plan.needsInt64());
    if (launch) try writeBoundGlobals(w, kind, bindings);
    try writeIntegerConversionSupport(w, plan, profile);
    var observation_arena = std.heap.ArenaAllocator.init(gpa);
    defer observation_arena.deinit();
    const observed: float_observations.Results = if (profile != .software)
        try plan.observe(observation_arena.allocator(), &.{root}, projection != null)
    else
        .empty;
    var divides = false;
    for (plan.bodies.items) |id| {
        if (projection) |view| if (!view.definitions[id.index()]) continue;
        const f = module.functionOf(id);
        const body = plan.functions.get(id).?;
        for (body.blocks) |block| for (f.instsOf(block)) |inst| {
            if (f.tagOf(inst) == .static_addr) try usage.statics.put(gpa, f.staticOf(inst), {});
            if (f.tagOf(inst) == .div and f.typeOf(inst) == .f64) divides = true;
        };
    }
    // SPIR-V serialization needs a global's result ID before any address of it.
    for (usage.statics.keys()) |index| try writeStaticTable(w, module, index);
    for (plan.bodies.items) |id| {
        if (projection) |view| if (!view.definitions[id.index()]) continue;
        try writeFunction(gpa, w, module, id, plan.functions.get(id).?, projection, usage, profile, .ordinary, observed.get(id) orelse &.{}, &.{});
    }
    if (divides) try w.writeAll(@embedFile("gpu/float64_division.mlir"));
    const epilogue = kind == .matmul_map_typed;
    if (usage.helpers.count() != 0 or (epilogue and bindings.input == .narrow))
        try arithmetic.writeHelpers(w, profile);
    if (profile != .software) try writeUsedNumericSpecializations(w, profile, usage, false);
    if (projection) |view| {
        if (launch) try usage.calls.put(gpa, root, {});
        for (plan.bodies.items) |id| {
            if (!view.definitions[id.index()] and usage.calls.contains(id)) try writeDeclaration(w, module, id, projection, plan.native_integers);
        }
    }
    if (launch) {
        const binary = signature.right != .unit;
        const entry = "@linea_f64_entry";
        try writeNamedMixedEntry(w, root, projection, signature, bindings, profile, true, entry);
        if (epilogue) {
            try matmul.writeEpilogue(w, .software, bindings, entry);
            if (plan.strict_f64) try writeWideModes(w, "linea_matmul", plan.mixed_conversion);
        } else if (binary) {
            if (kind == .reduce_f64) {
                try reduction.writeFor(w, entry, .staged, bindings.output);
                try writeBoundEntry(gpa, w, @embedFile("gpu/uniform_map.mlir"), entry, "linea_uniform", bindings);
                if (plan.strict_f64) {
                    try writeWideModes(w, "linea_reduce", false);
                    try writeWideElementwiseModes(gpa, w, "linea_uniform", false);
                } else {
                    try arithmetic.writeModes(w, profile, "linea_reduce");
                    try writeElementwiseModes(gpa, w, "linea_uniform", profile);
                }
            }
            try writeBinaryEntries(gpa, w, entry, bindings);
            for ([_][]const u8{ "linea_zip", "linea_zip_rows", "linea_zip_columns", "linea_outer_words", "linea_outer_words_flat" }) |symbol| {
                if (plan.strict_f64)
                    try writeWideElementwiseModes(gpa, w, symbol, plan.mixed_conversion)
                else
                    try writeElementwiseModes(gpa, w, symbol, profile);
            }
        } else {
            try writeBoundEntry(gpa, w, @embedFile("gpu/map.mlir"), entry, "linea_map", bindings);
            if (plan.strict_f64)
                try writeWideElementwiseModes(gpa, w, "linea_map", plan.mixed_conversion)
            else
                try writeElementwiseModes(gpa, w, "linea_map", profile);
        }
    }
    try w.writeAll("  }\n}\n");
    return true;
}

fn writeUsedNumericSpecializations(w: *std.Io.Writer, profile: Profile, usage: *DeviceUsage, replay: bool) !void {
    var ops = usage.unobserved.iterator();
    while (ops.next()) |helper|
        try arithmetic.writeSpecializedHelpers(w, profile, @tagName(helper), replay, .none, .unknown);
    if (usage.mul_observes_zero_sign) try arithmetic.writeSpecializedHelpers(w, profile, "mul", replay, .zero_sign, .unknown);
    if (usage.signed_products.get(.positive).count() != 0) try arithmetic.writePositiveProduct(w);
    for ([_]arithmetic.ProductSign{ .positive, .negative }) |sign| {
        var observations = usage.signed_products.get(sign).iterator();
        while (observations.next()) |observation|
            try arithmetic.writeSpecializedHelpers(w, profile, "mul", replay, observation, sign);
    }
}

fn emitPair(plan: *Plan, w: *std.Io.Writer, root: Candidate, projection: ?Projection, profile: Profile, usage: *DeviceUsage) !bool {
    const module = plan.module;
    const gpa = plan.gpa;
    const launch = if (projection) |view| view.launch_support else true;
    if (projection) |view| {
        var any = launch;
        for (plan.bodies.items) |id| any = any or view.definitions[id.index()];
        if (!any) return false;
    }
    const vce = if (plan.strict_f64 or plan.native_integers)
        wideCapabilities(plan.strict_f64, plan.needsInt64(), profile)
    else
        arithmetic.capabilities(profile);
    try w.writeAll("module {\n  gpu.module @linea_device");
    if (projection != null) try w.print("{d}_{d}", .{ root.function.index(), root.other.index() });
    try w.print(" attributes {{sym_visibility = \"private\", spirv.target_env = #spirv.target_env<{s}, #spirv.resource_limits<>>}} {{\n", .{vce});

    const mapper = ElementwiseSignature.ofFunction(module.functionOf(root.function));
    const combine = ElementwiseSignature.ofFunction(module.functionOf(root.other));
    const chain = root.kind.isPointwiseChain();
    const first_bindings = mapper.bindings(plan.needsInt64());
    const second_bindings = combine.bindings(plan.needsInt64());
    var bindings = first_bindings;
    if (chain) bindings.output = second_bindings.output;
    if (launch) {
        if (chain) try writeBoundGlobals(w, root.kind, bindings) else try reduction.writeMappedGlobals(w, bindings);
    }
    var observation_arena = std.heap.ArenaAllocator.init(gpa);
    defer observation_arena.deinit();
    const observed: float_observations.Results = if (profile != .software)
        try plan.observe(observation_arena.allocator(), &.{ root.function, root.other }, projection != null)
    else
        .empty;
    var divides = false;
    for (plan.bodies.items) |id| {
        if (projection) |view| if (!view.definitions[id.index()]) continue;
        const f = module.functionOf(id);
        const body = plan.functions.get(id).?;
        for (body.blocks) |block| for (f.instsOf(block)) |inst| {
            if (f.tagOf(inst) == .static_addr) try usage.statics.put(gpa, f.staticOf(inst), {});
            if (f.tagOf(inst) == .div and f.typeOf(inst) == .f64) divides = true;
        };
    }
    // SPIR-V serialization requires each static's ID before a body uses it.
    for (usage.statics.keys()) |index| try writeStaticTable(w, module, index);
    for (plan.bodies.items) |id| {
        if (projection) |view| if (!view.definitions[id.index()]) continue;
        try writeFunction(gpa, w, module, id, plan.functions.get(id).?, projection, usage, profile, .ordinary, observed.get(id) orelse &.{}, &.{});
    }
    if (divides) try w.writeAll(@embedFile("gpu/float64_division.mlir"));
    if (usage.helpers.count() != 0) try arithmetic.writeHelpers(w, profile);
    try writeIntegerConversionSupport(w, plan, profile);
    if (profile != .software) try writeUsedNumericSpecializations(w, profile, usage, false);
    if (projection) |view| {
        if (launch) {
            try usage.calls.put(gpa, root.function, {});
            try usage.calls.put(gpa, root.other, {});
        }
        for (plan.bodies.items) |id| {
            if (!view.definitions[id.index()] and usage.calls.contains(id)) try writeDeclaration(w, module, id, projection, plan.native_integers);
        }
    }
    if (launch and chain) {
        try writePointwiseChain(plan, w, root, projection, profile, mapper, combine, first_bindings, second_bindings, bindings);
    } else if (launch) {
        var map_name: std.Io.Writer.Allocating = .init(gpa);
        defer map_name.deinit();
        var combine_name: std.Io.Writer.Allocating = .init(gpa);
        defer combine_name.deinit();
        if (plan.strict_f64 or profile != .software or mapper.hasBoolean() or combine.hasBoolean()) {
            try map_name.writer.writeAll("@linea_reduce_map");
            try combine_name.writer.writeAll("@linea_reduce_combine");
            try writeNamedMixedEntry(w, root.function, projection, mapper, bindings, profile, plan.native_integers, map_name.written());
            try writeNamedMixedEntry(w, root.other, projection, combine, Bindings.homogeneous(bindings.output), profile, plan.native_integers, combine_name.written());
        } else {
            try writeDeviceName(&map_name.writer, root.function, projection);
            try writeDeviceName(&combine_name.writer, root.other, projection);
        }
        const form: reduction.Form = if (profile != .software and bindings.input == .narrow and bindings.output == .narrow)
            .staged_prefetch
        else
            .staged;
        try reduction.writeMapped(w, map_name.written(), combine_name.written(), form, bindings);
        if (plan.strict_f64)
            try writeWideModes(w, "linea_reduce", plan.mixed_conversion)
        else
            try arithmetic.writeModes(w, profile, "linea_reduce");
    }
    try w.writeAll("  }\n}\n");
    return true;
}

fn writePointwiseChain(plan: *const Plan, w: *std.Io.Writer, root: Candidate, projection: ?Projection, profile: Profile, first: ElementwiseSignature, second: ElementwiseSignature, first_bindings: Bindings, second_bindings: Bindings, bindings: Bindings) !void {
    try writeNamedMixedEntry(w, root.function, projection, first, first_bindings, profile, plan.native_integers, "@linea_chain_first");
    try writeNamedMixedEntry(w, root.other, projection, second, second_bindings, profile, plan.native_integers, "@linea_chain_second");
    const input = bindings.input.ty();
    const middle = first_bindings.output.ty();
    const output = bindings.output.ty();
    const binary = root.kind == .zip_map_typed;
    if (binary) {
        const right = bindings.right.ty();
        try w.print(
            \\    func.func @linea_pointwise_chain(%input: {s}, %right: {s}) -> {s} {{
            \\      %middle = func.call @linea_chain_first(%input, %right) : ({s}, {s}) -> {s}
            \\
        , .{ input, right, output, input, right, middle });
    } else {
        try w.print(
            \\    func.func @linea_pointwise_chain(%input: {s}) -> {s} {{
            \\      %middle = func.call @linea_chain_first(%input) : ({s}) -> {s}
            \\
        , .{ input, output, input, middle });
    }
    try w.print(
        \\      %output = func.call @linea_chain_second(%middle) : ({s}) -> {s}
        \\      return %output : {s}
        \\    }}
        \\
    , .{ middle, output, output });
    const entry = "@linea_pointwise_chain";
    if (binary) {
        try writeBinaryEntries(plan.gpa, w, entry, bindings);
        if (plan.strict_f64) {
            for ([_][]const u8{ "linea_zip", "linea_zip_rows", "linea_zip_columns", "linea_outer_words", "linea_outer_words_flat" }) |symbol|
                try writeWideElementwiseModes(plan.gpa, w, symbol, plan.mixed_conversion);
        }
    } else {
        try writeBoundEntry(plan.gpa, w, @embedFile("gpu/map.mlir"), entry, "linea_map", bindings);
        if (plan.strict_f64) try writeWideElementwiseModes(plan.gpa, w, "linea_map", plan.mixed_conversion);
    }
}

fn uniformZipLayout(kind: Kind) @FieldType(Bindings, "zip") {
    return switch (kind) {
        .zip_uniform => .uniform,
        .zip_uniform_pair => .uniform_pair,
        .zip_uniform_triple => .uniform_triple,
        else => unreachable,
    };
}

fn writeGlobals(w: *std.Io.Writer, kind: Kind) !void {
    return writeBoundGlobals(w, kind, Bindings.homogeneous(if (kind.inputType() == .f64) .wide else .narrow));
}

fn writeBoundGlobals(w: *std.Io.Writer, kind: Kind, bindings: Bindings) !void {
    try w.writeAll(@embedFile("gpu/dispatch.mlir"));
    var globals = bindings;
    switch (kind.base()) {
        .zip_uniform, .zip_uniform_pair, .zip_uniform_triple => globals.zip = uniformZipLayout(kind),
        else => {},
    }
    try globals.write(w, switch (kind.base()) {
        .map, .map_split_typed => @embedFile("gpu/globals.mlir"),
        .generate_words, .map_indexed_words => @embedFile("gpu/generate_globals.mlir"),
        .reduce, .zip_words, .scan_words, .zip_uniform, .zip_uniform_pair, .zip_uniform_triple => @embedFile("gpu/reduce_globals.mlir"),
        .matmul => @embedFile("gpu/matmul_globals.mlir"),
        else => unreachable,
    });
    if (kind == .map_indexed_words)
        try w.writeAll("  spirv.GlobalVariable @input bind(0, 0) : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>\n");
    if (kind == .map_split_typed)
        try w.writeAll("  spirv.GlobalVariable @right bind(0, 2) : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>\n");
}

fn writeStaticTable(w: *std.Io.Writer, module: *const Module, index: u32) !void {
    const parts = module.statics[index].parts;
    // MLIR gives the initializer a symbol through the specialization constant
    // operations. There are no SpecId decorations or runtime overrides.
    for (parts, 0..) |part, word| {
        const bits: i32 = @bitCast(@as(u32, @intCast(part.value.constant)));
        try w.print("    spirv.SpecConstant @linea_word{d}_{d} = {d} : i32\n", .{ index, word, bits });
    }
    try w.print("    spirv.SpecConstantComposite @linea_words{d} (", .{index});
    for (0..parts.len) |word| {
        if (word != 0) try w.writeAll(", ");
        try w.print("@linea_word{d}_{d}", .{ index, word });
    }
    try w.print(") : !spirv.array<{d} x i32>\n", .{parts.len});
    try w.print("    spirv.GlobalVariable @linea_table{d} initializer(@linea_words{d}) : !spirv.ptr<!spirv.array<{d} x i32>, Private>\n", .{ index, index, parts.len });
}

fn writeStaticRead(w: *std.Io.Writer, module: *const Module, table: u32, prefix: []const u8, index: []const u8, result: []const u8) !void {
    const words = module.statics[table].parts.len;
    try w.print("      %{s}_base = spirv.mlir.addressof @linea_table{d} : !spirv.ptr<!spirv.array<{d} x i32>, Private>\n", .{ prefix, table, words });
    try w.print("      %{s}_p = spirv.AccessChain %{s}_base[%{s}] : !spirv.ptr<!spirv.array<{d} x i32>, Private>, i32 -> !spirv.ptr<i32, Private>\n", .{ prefix, prefix, index, words });
    try w.print("      %{s} = spirv.Load \"Private\" %{s}_p : i32\n", .{ result, prefix });
}

/// SPIR-V conversion preserves the unprefixed linkage attribute. An ordinary
/// external func without this would become an invalid external spirv.func.
fn writeDeclaration(w: *std.Io.Writer, module: *const Module, id: FunctionId, projection: ?Projection, native_integers: bool) !void {
    const f = module.functionOf(id);
    try w.writeAll("    func.func private ");
    try writeDeviceName(w, id, projection);
    try w.writeByte('(');
    for (0..f.param_count) |i| {
        if (i != 0) try w.writeAll(", ");
        try writeAbiType(w, module, f.locals[i], .software, native_integers);
    }
    if (aggregate(module, f.return_type)) {
        if (f.param_count != 0) try w.writeAll(", ");
        try writeAbiType(w, module, f.return_type, .software, native_integers);
    }
    try w.print(") -> {s} attributes {{linkage_attributes = #spirv.linkage_attributes<linkage_name = \"", .{if (aggregate(module, f.return_type)) "()" else registerType(f.return_type, .software, native_integers)});
    if (projection) |view| {
        if (view.display_names) |names| {
            if (names[id.index()]) |name| {
                try writeString(w, name);
                try w.writeAll("\", linkage_type = <Import>>}\n");
                return;
            }
        }
    }
    try w.print("linea_dev{d}\", linkage_type = <Import>>}}\n", .{id.index()});
}

fn writeBufferCopy(w: *std.Io.Writer, module: *const Module, f: *const Mir, prefix: []const u8, source: Buffer, source_offset: ?InstId, destination: Buffer, destination_offset: ?InstId, words: u32, profile: Profile) !void {
    if (words == 0) return;
    var source_name: [96]u8 = undefined;
    var destination_name: [96]u8 = undefined;
    if (source_offset) |at|
        try w.print("      %{s}_src = arith.index_castui %a{d} : i32 to index\n", .{ prefix, at.index() });
    if (destination_offset) |at|
        try w.print("      %{s}_dst = arith.index_castui %a{d} : i32 to index\n", .{ prefix, at.index() });
    try w.print("      %{s}_count = arith.constant {d} : index\n      scf.for %{s}_i = %slot_index to %{s}_count step %index_one {{\n", .{ prefix, words, prefix, prefix });
    try w.print("        %{s}_from = arith.addi %{s}, %{s}_i : index\n", .{ prefix, if (source_offset != null) try std.fmt.bufPrint(&source_name, "{s}_src", .{prefix}) else "slot_index", prefix });
    try w.print("        %{s}_to = arith.addi %{s}, %{s}_i : index\n", .{ prefix, if (destination_offset != null) try std.fmt.bufPrint(&destination_name, "{s}_dst", .{prefix}) else "slot_index", prefix });
    if (source == .static) {
        var index_name: [96]u8 = undefined;
        var result_name: [96]u8 = undefined;
        const index = try std.fmt.bufPrint(&index_name, "{s}_word", .{prefix});
        const result = try std.fmt.bufPrint(&result_name, "{s}_value", .{prefix});
        try w.print("        %{s} = arith.index_castui %{s}_from : index to i32\n", .{ index, prefix });
        try writeStaticRead(w, module, source.static, prefix, index, result);
    } else {
        try w.print("        %{s}_value = memref.load ", .{prefix});
        try source.write(w);
        try w.print("[%{s}_from] : ", .{prefix});
        try writeBufferType(w, module, source.ty(module, f), profile, false);
        try w.writeByte('\n');
    }
    try w.print("        memref.store %{s}_value, ", .{prefix});
    try destination.write(w);
    try w.print("[%{s}_to] : ", .{prefix});
    try writeBufferType(w, module, destination.ty(module, f), profile, false);
    try w.writeAll("\n      }\n");
}

fn writeCopy(w: *std.Io.Writer, module: *const Module, f: *const Mir, body: Body, inst: InstId, profile: Profile) !void {
    const pair = f.binaryOf(inst);
    var name: [64]u8 = undefined;
    const prefix = try std.fmt.bufPrint(&name, "copy{d}", .{inst.index()});
    try writeBufferCopy(w, module, f, prefix, body.addresses[pair.rhs.index()].?.buffer, pair.rhs, body.addresses[pair.lhs.index()].?.buffer, pair.lhs, numericWords(module, f.typeOf(inst)).?, profile);
}

fn writeCounterOperation(w: *std.Io.Writer, f: *const Mir, inst: InstId, count: replay_induction.Count) !bool {
    const n = inst.index();
    if (inst == count.condition) {
        try w.print("      %counter_limit = arith.constant {d} : i32\n      %v{d} = arith.cmpi ult, %counter_read{d}, %counter_limit : i32\n", .{ count.limit, n, count.tested.index() });
    } else if (inst == count.update) {
        try w.print("      %counter_one = arith.constant 1 : i32\n      %counter_next = arith.addi %counter_read{d}, %counter_one : i32\n      %v{d} = arith.uitofp %counter_next : i32 to f32\n", .{ count.previous.index(), n });
    } else if (f.tagOf(inst) == .load and f.localOf(inst) == count.local) {
        try w.print("      %counter_read{d} = memref.load %s{d}[%slot_index] : memref<1xi32, #spirv.storage_class<Function>>\n      %v{d} = arith.uitofp %counter_read{d} : i32 to f32\n", .{ n, count.local.index(), n, n });
    } else if (f.tagOf(inst) == .store and f.storeOf(inst).local == count.local) {
        const initializes = inst == count.initial_store;
        if (initializes) try w.print("      %counter_initial = arith.constant {d} : i32\n", .{count.initial});
        try w.print("      memref.store %counter_{s}, %s{d}[%slot_index] : memref<1xi32, #spirv.storage_class<Function>>\n", .{ if (initializes) "initial" else "next", count.local.index() });
    } else return false;
    return true;
}

const ReplayVersion = enum { ordinary, replay, generic, qualified, entry_qualified };

fn writeReplayParameters(w: *std.Io.Writer, f: *const Mir, form: enum { declaration, values, types }) !void {
    for (f.locals[0..f.param_count], 0..) |ty, i| {
        if (i != 0) try w.writeAll(", ");
        if (form == .values) {
            try w.print("%p{d}", .{i});
        } else {
            if (form == .declaration) try w.print("%p{d}: ", .{i});
            try w.writeAll(gpuType(ty, .guarded));
        }
    }
}

fn writeReplayDispatch(w: *std.Io.Writer, f: *const Mir, id: FunctionId, loop: ReplayLoop) !void {
    const result = gpuType(f.return_type, .guarded);
    try w.print("    func.func @linea_replay_dev{d}(", .{id.index()});
    try writeReplayParameters(w, f, .declaration);
    const stronger = loop.qualified_checks.len != 0;
    try w.print(") -> {s} {{\n      %mask = arith.constant {d} : i32\n      %minimum = arith.constant {d} : i32\n      %initial = arith.constant true\n", .{
        result,
        if (stronger) @as(u32, 0x7fffffff) else arithmetic.sum_exponent_mask,
        if (stronger) replay_facts.qualified_addend_minimum else @as(u32, 0),
    });
    var previous: ?usize = null;
    for (loop.qualified_addends, 0..) |qualified, i| {
        if (!qualified) continue;
        try w.print(
            \\      %bits{0d} = arith.bitcast %p{0d} : f32 to i32
            \\      %magnitude{0d} = arith.andi %bits{0d}, %mask : i32
            \\      %safe{0d} = arith.cmpi {1s}, %magnitude{0d}, %minimum : i32
            \\
        , .{ i, if (stronger) "uge" else "ne" });
        try w.print("      %all{d} = arith.andi %safe{d}, ", .{ i, i });
        if (previous) |p| try w.print("%all{d}", .{p}) else try w.writeAll("%initial");
        try w.writeAll(" : i1\n");
        previous = i;
    }
    if (loop.poll_on_entry) {
        try w.writeAll("      %exact = spirv.FunctionCall @linea_replay_can_continue() : () -> i1\n");
        try w.print("      %qualified = arith.andi %all{d}, %exact : i1\n", .{previous.?});
        try w.writeAll("      cf.cond_br %qualified, ^qualified, ^generic\n");
    } else {
        try w.print("      cf.cond_br %all{d}, ^qualified, ^generic\n", .{previous.?});
    }
    for ([_][]const u8{ "qualified", "generic" }) |branch| {
        try w.print("    ^{s}:\n      %answer_{s} = func.call @linea_replay_{s}{d}(", .{ branch, branch, branch, id.index() });
        try writeReplayParameters(w, f, .values);
        try w.writeAll(") : (");
        try writeReplayParameters(w, f, .types);
        try w.print(") -> {s}\n      return %answer_{s} : {s}\n", .{ result, branch, result });
    }
    try w.writeAll("    }\n");
}

fn writeWideArithmetic(w: *std.Io.Writer, tag: mir_mod.Inst.Tag, n: u32, lhs: u32, rhs: u32) !void {
    if (tag == .div) {
        try w.print(
            \\      %wide_lhs{0d} = arith.bitcast %v{1d} : f64 to i64
            \\      %wide_rhs{0d} = arith.bitcast %v{2d} : f64 to i64
            \\      %wide_bits{0d} = spirv.FunctionCall @linea_f64_div(%wide_lhs{0d}, %wide_rhs{0d}) : (i64, i64) -> i64
            \\      %v{0d} = arith.bitcast %wide_bits{0d} : i64 to f64
            \\
        , .{ n, lhs, rhs });
        return;
    }
    const op = switch (tag) {
        .add => "FAdd",
        .sub => "FSub",
        .mul => "FMul",
        else => unreachable,
    };
    try w.print(
        \\      %wide_result{0d} = spirv.{1s} %v{2d}, %v{3d} {{no_contraction}} : f64
        \\      %wide_nan{0d} = spirv.IsNan %wide_result{0d} : f64
        \\      %wide_canonical{0d} = arith.constant 0x7FF8000000000000 : f64
        \\      %v{0d} = arith.select %wide_nan{0d}, %wide_canonical{0d}, %wide_result{0d} : f64
        \\
    , .{ n, op, lhs, rhs });
}

fn writeFunction(gpa: std.mem.Allocator, w: *std.Io.Writer, module: *const Module, id: FunctionId, body: Body, projection: ?Projection, usage: *DeviceUsage, profile: Profile, version: ReplayVersion, observed: []const arithmetic.Observation, entry_nan_results: []const entry_ranges.NaNResult) !void {
    const f = module.functionOf(id);
    const native = body.native_integers;
    const entry_qualified = version == .entry_qualified;
    const replay = version != .ordinary and !entry_qualified;
    const qualified_addends = if (version == .qualified) body.replay_loop.?.qualified_addends else &.{};
    const bounded_checks = if (version == .qualified) body.replay_loop.?.qualified_checks else &.{};
    const cached_checks: ?[]const replay_facts.Proof = if (bounded_checks.len != 0) bounded_checks else body.replay_checks;
    const owned_checks = if (cached_checks == null and profile != .software and (replay or replaySafeStorage(f, body)))
        try replay_facts.analyze(gpa, f, body.blocks, &.{})
    else
        &.{};
    defer gpa.free(owned_checks);
    const proofs = cached_checks orelse owned_checks;
    const checked_operands = if (replay) proofs else &.{};
    const poll_header = replay and !(version == .qualified and body.replay_loop.?.poll_on_entry);
    const counter = if ((replay or entry_qualified) and body.replay_loop != null) body.replay_loop.?.count else null;
    try w.writeAll("    func.func ");
    switch (version) {
        .ordinary => try writeDeviceName(w, id, projection),
        .replay => try w.print("@linea_replay_dev{d}", .{id.index()}),
        .entry_qualified => try w.print("@linea_range_dev{d}", .{id.index()}),
        .generic, .qualified => try w.print("@linea_replay_{s}{d}", .{ @tagName(version), id.index() }),
    }
    try w.writeByte('(');
    for (0..f.param_count) |i| {
        if (i != 0) try w.writeAll(", ");
        try w.print("%{s}{d}: ", .{ if (aggregate(module, f.locals[i])) "s" else "p", i });
        try writeAbiType(w, module, f.locals[i], profile, native);
    }
    if (aggregate(module, f.return_type)) {
        if (f.param_count != 0) try w.writeAll(", ");
        try w.writeAll("%result: ");
        try writeAbiType(w, module, f.return_type, profile, native);
    }
    try w.print(") -> {s} {{\n", .{if (aggregate(module, f.return_type)) "()" else registerType(f.return_type, profile, native)});
    try w.writeAll("      %slot_index = arith.constant 0 : index\n");
    try w.writeAll("      %word_bytes = arith.constant 4 : i32\n      %index_one = arith.constant 1 : index\n");
    for (f.locals, 0..) |ty, i| {
        if (i < f.param_count and aggregate(module, ty)) continue;
        try w.print("      %s{d} = memref.alloca() : ", .{i});
        try writeBufferType(w, module, if (counter != null and counter.?.local.index() == i) .u32 else ty, profile, native);
        try w.writeByte('\n');
    }
    for (body.blocks) |block| for (f.instsOf(block)) |inst| {
        if (f.tagOf(inst) != .call) continue;
        if (aggregate(module, f.typeOf(inst))) {
            try w.print("      %r{d} = memref.alloca() : ", .{inst.index()});
            try writeAbiType(w, module, f.typeOf(inst), profile, native);
            try w.writeByte('\n');
        }
        for (f.callOf(inst).args, 0..) |arg, i| if (aggregate(module, f.typeOf(arg))) {
            try w.print("      %arg{d}_{d} = memref.alloca() : ", .{ inst.index(), i });
            try writeAbiType(w, module, f.typeOf(arg), profile, native);
            try w.writeByte('\n');
        };
    };
    for (0..f.param_count) |i| {
        if (aggregate(module, f.locals[i])) continue;
        const ty = f.locals[i];
        if (ty == .bool_) try w.print("      %encoded_p{d} = arith.extui %p{d} : i1 to i32\n", .{ i, i });
        try w.print("      memref.store %{s}{d}, %s{d}[%slot_index] : ", .{ if (ty == .bool_) "encoded_p" else "p", i, i });
        try writeBufferType(w, module, ty, profile, native);
        try w.writeByte('\n');
    }
    try w.print("      cf.br ^b{d}\n", .{f.entry.index()});
    for (body.blocks) |block| {
        try w.print("    ^b{d}:\n", .{block.index()});
        for (f.instsOf(block)) |inst| {
            if (counter) |count| if (try writeCounterOperation(w, f, inst, count)) continue;
            const n = inst.index();
            switch (f.tagOf(inst)) {
                .constant => {
                    if (f.typeOf(inst) == .unit) continue;
                    if (f.typeOf(inst) == .bool_) {
                        try w.print("      %v{d} = arith.constant {s}\n", .{ n, if (f.constantOf(inst) == 0) "false" else "true" });
                    } else if (f.typeOf(inst) == .f64) {
                        const bits: u64 = @bitCast(f.floatConstantOf(inst));
                        try w.print("      %v{d} = arith.constant 0x{X:0>16} : f64\n", .{ n, bits });
                    } else if (f.typeOf(inst) == .f32 and profile != .software) {
                        const bits: u32 = @bitCast(@as(f32, @floatCast(f.floatConstantOf(inst))));
                        try w.print("      %v{d} = arith.constant 0x{X:0>8} : f32\n", .{ n, bits });
                    } else if (native and wideInteger(f.typeOf(inst))) {
                        const bits: i64 = @truncate(f.constantOf(inst));
                        try w.print("      %v{d} = arith.constant {d} : i64\n", .{ n, bits });
                    } else {
                        const bits: i32 = switch (f.typeOf(inst)) {
                            .i32 => @intCast(f.constantOf(inst)),
                            .i64 => @truncate(f.constantOf(inst)),
                            .u32, .u64 => @bitCast(@as(u32, @intCast(f.constantOf(inst)))),
                            else => @bitCast(@as(f32, @floatCast(f.floatConstantOf(inst)))),
                        };
                        try w.print("      %v{d} = arith.constant {d} : i32\n", .{ n, bits });
                    }
                },
                .load => {
                    const local = f.localOf(inst);
                    if (aggregate(module, f.typeOf(inst))) {
                        try w.print("      %a{d} = arith.constant 0 : i32\n", .{n});
                        continue;
                    }
                    if (f.typeOf(inst) == .bool_) {
                        try w.print("      %loaded{d} = memref.load %s{d}[%slot_index] : memref<1xi32, #spirv.storage_class<Function>>\n", .{ n, local.index() });
                        try w.print("      %zero{d} = arith.constant 0 : i32\n      %v{d} = arith.cmpi ne, %loaded{d}, %zero{d} : i32\n", .{ n, n, n, n });
                    } else {
                        const ty = f.typeOf(inst);
                        try w.print("      %v{d} = memref.load %s{d}[%slot_index] : ", .{ n, local.index() });
                        try writeBufferType(w, module, ty, profile, native);
                        try w.writeByte('\n');
                    }
                },
                .store => {
                    const store = f.storeOf(inst);
                    const ty = f.locals[store.local.index()];
                    const boolean = ty == .bool_;
                    if (boolean) try w.print("      %encoded{d} = arith.extui %v{d} : i1 to i32\n", .{ n, store.value.index() });
                    try w.print("      memref.store %{s}{d}, %s{d}[%slot_index] : ", .{ if (boolean) "encoded" else "v", if (boolean) n else store.value.index(), store.local.index() });
                    try writeBufferType(w, module, ty, profile, native);
                    try w.writeByte('\n');
                },
                .add, .sub, .mul, .div, .rem => {
                    const binary = f.binaryOf(inst);
                    if (f.typeOf(inst) == .f32) {
                        const op = Helper.arithmetic(f.tagOf(inst));
                        const checked = if (entry_qualified) .both else checkedOperands(f, inst, checked_operands, qualified_addends);
                        const sign = if (profile != .software and proofs.len != 0) proofs[n].product_sign else .unknown;
                        var observation: arithmetic.Observation = if (profile == .software) .all else observed[n];
                        if (observation == .all and entry_nan_results.len != 0 and entry_nan_results[n] == .excluded)
                            observation = .zero_sign;
                        try writeHelperCall(w, usage, f, inst, op, profile, replay, observation, checked, sign);
                    } else if (f.typeOf(inst) == .f64) {
                        try writeWideArithmetic(w, f.tagOf(inst), n, binary.lhs.index(), binary.rhs.index());
                    } else if (signedInteger(f.typeOf(inst)) and f.tagOf(inst) == .rem) {
                        // Vulkan without maintenance8 cannot use SRem on
                        // negative operands. Arith's absolute-value expansion
                        // also loses the dividend's sign at the signed minimum. Once
                        // division is proved safe, trunc(x/y)*y has x's sign
                        // and magnitude at most |x|, so both operations fit.
                        try w.print(
                            \\      %quotient{0d} = arith.divsi %v{1d}, %v{2d} : {3s}
                            \\      %product{0d} = arith.muli %quotient{0d}, %v{2d} : {3s}
                            \\      %v{0d} = arith.subi %v{1d}, %product{0d} : {3s}
                            \\
                        , .{ n, binary.lhs.index(), binary.rhs.index(), registerType(f.typeOf(inst), profile, native) });
                    } else {
                        const op = switch (f.tagOf(inst)) {
                            .add => "addi",
                            .sub => "subi",
                            .mul => "muli",
                            .div => if (signedInteger(f.typeOf(inst))) "divsi" else "divui",
                            .rem => "remui",
                            else => unreachable,
                        };
                        try w.print("      %v{d} = arith.{s} %v{d}, %v{d} : {s}\n", .{ n, op, binary.lhs.index(), binary.rhs.index(), registerType(f.typeOf(inst), profile, native) });
                    }
                },
                .addr_of, .static_addr => try w.print("      %a{d} = arith.constant 0 : i32\n", .{n}),
                .field_addr => {
                    const field = f.fieldAddrOf(inst);
                    const buffer_type = body.addresses[n].?.buffer.ty(module, f);
                    const wide = numericElement(module, buffer_type) == .f64;
                    if (wide) try w.print("      %wide_word_bytes{d} = arith.constant 8 : i32\n", .{n});
                    if (native) try w.print("      %device_offset{d} = arith.trunci %v{d} : i64 to i32\n", .{ n, field.offset.index() });
                    try w.print("      %words{d} = arith.divui %{s}{d}, %", .{ n, if (native) "device_offset" else "v", if (native) n else field.offset.index() });
                    if (wide) try w.print("wide_word_bytes{d}", .{n}) else try w.writeAll("word_bytes");
                    try w.print(" : i32\n      %a{d} = arith.addi %a{d}, %words{d} : i32\n", .{ n, field.base.index(), n });
                },
                .load_indirect => {
                    const pointer = f.unaryOf(inst);
                    const address = body.addresses[pointer.index()].?;
                    if (address.buffer == .static) {
                        var prefix_name: [32]u8 = undefined;
                        var index_name: [32]u8 = undefined;
                        var result_name: [32]u8 = undefined;
                        const prefix = try std.fmt.bufPrint(&prefix_name, "table{d}", .{n});
                        const index = try std.fmt.bufPrint(&index_name, "a{d}", .{pointer.index()});
                        const result = try std.fmt.bufPrint(&result_name, "v{d}", .{n});
                        try writeStaticRead(w, module, address.buffer.static, prefix, index, result);
                        continue;
                    }
                    try w.print("      %index{d} = arith.index_castui %a{d} : i32 to index\n      %v{d} = memref.load ", .{ n, pointer.index(), n });
                    try address.buffer.write(w);
                    try w.print("[%index{d}] : ", .{n});
                    try writeBufferType(w, module, address.buffer.ty(module, f), profile, native);
                    try w.writeByte('\n');
                },
                .store_indirect => {
                    const pair = f.binaryOf(inst);
                    const address = body.addresses[pair.lhs.index()].?;
                    try w.print("      %index{d} = arith.index_castui %a{d} : i32 to index\n      memref.store %v{d}, ", .{ n, pair.lhs.index(), pair.rhs.index() });
                    try address.buffer.write(w);
                    try w.print("[%index{d}] : ", .{n});
                    try writeBufferType(w, module, address.buffer.ty(module, f), profile, native);
                    try w.writeByte('\n');
                },
                .copy_value, .move_value => try writeCopy(w, module, f, body, inst, profile),
                .check => {
                    const value = f.checkOf(inst).value;
                    const from = f.typeOf(value);
                    const to = f.typeOf(inst);
                    if (native and wideInteger(from) != wideInteger(to)) {
                        const op = if (wideInteger(from)) "trunci" else if (signedInteger(from)) "extsi" else "extui";
                        try w.print("      %v{d} = arith.{s} %v{d} : {s} to {s}\n", .{ n, op, value.index(), registerType(from, profile, native), registerType(to, profile, native) });
                    } else {
                        try w.print("      %v{d} = arith.ori %v{d}, %v{d} : {s}\n", .{ n, value.index(), value.index(), registerType(to, profile, native) });
                    }
                },
                .float_to_int => {
                    const input = f.unaryOf(inst).index();
                    var name: []const u8 = "v";
                    var value = input;
                    if (profile == .software) {
                        try w.print("      %count_float{d} = arith.bitcast %v{d} : i32 to f32\n", .{ n, input });
                        name = "count_float";
                        value = n;
                    } else if (replay) {
                        // After failure, supply a member of this conversion's
                        // interval. Later integer proofs hold for independent
                        // choices of all operands, including exact conversions
                        // made before failure and substitutions made after it.
                        const range = body.indices.at(inst, inst).?;
                        const safe_bits: u32 = @bitCast(@as(f32, @floatFromInt(range.min)));
                        try w.print(
                            \\      %count_exact{0d} = spirv.FunctionCall @linea_replay_can_continue() : () -> i1
                            \\      %count_minimum{0d} = arith.constant 0x{1X} : f32
                            \\      %count_safe{0d} = arith.select %count_exact{0d}, %v{2d}, %count_minimum{0d} : f32
                            \\
                        , .{ n, safe_bits, input });
                        name = "count_safe";
                        value = n;
                    }
                    try w.print("      %v{d} = arith.fptoui %{s}{d} : f32 to {s}\n", .{ n, name, value, registerType(f.typeOf(inst), profile, native) });
                },
                .int_to_float => {
                    const operand = f.unaryOf(inst);
                    const input = operand.index();
                    const from = f.typeOf(operand);
                    const to = f.typeOf(inst);
                    if (to == .f32 and profile == .software) {
                        if (native and from == .i64) {
                            // Negation modulo 2^64 also represents the magnitude of Int64.min.
                            try w.print(
                                \\      %zero{0d} = arith.constant 0 : i64
                                \\      %negative{0d} = arith.cmpi slt, %v{1d}, %zero{0d} : i64
                                \\      %negated{0d} = arith.subi %zero{0d}, %v{1d} : i64
                                \\      %magnitude{0d} = arith.select %negative{0d}, %negated{0d}, %v{1d} : i64
                                \\      %rounded{0d} = spirv.FunctionCall @linea_u64_to_f32(%magnitude{0d}) : (i64) -> i32
                                \\      %sign_mask{0d} = arith.constant -2147483648 : i32
                                \\      %zero_word{0d} = arith.constant 0 : i32
                                \\      %sign{0d} = arith.select %negative{0d}, %sign_mask{0d}, %zero_word{0d} : i32
                                \\      %v{0d} = arith.ori %rounded{0d}, %sign{0d} : i32
                                \\
                            , .{ n, input });
                        } else if (native and from == .u64) {
                            try w.print("      %v{d} = spirv.FunctionCall @linea_u64_to_f32(%v{d}) : (i64) -> i32\n", .{ n, input });
                        } else if (from == .i32) {
                            // Modular negation produces the unsigned magnitude even for Int32.min.
                            try w.print(
                                \\      %zero{0d} = arith.constant 0 : i32
                                \\      %negative{0d} = arith.cmpi slt, %v{1d}, %zero{0d} : i32
                                \\      %negated{0d} = arith.subi %zero{0d}, %v{1d} : i32
                                \\      %magnitude{0d} = arith.select %negative{0d}, %negated{0d}, %v{1d} : i32
                                \\      %rounded{0d} = spirv.FunctionCall @linea_u32_to_f32(%magnitude{0d}) : (i32) -> i32
                                \\      %sign_mask{0d} = arith.constant -2147483648 : i32
                                \\      %sign{0d} = arith.andi %v{1d}, %sign_mask{0d} : i32
                                \\      %v{0d} = arith.ori %rounded{0d}, %sign{0d} : i32
                                \\
                            , .{ n, input });
                        } else {
                            try w.print("      %v{d} = spirv.FunctionCall @linea_u32_to_f32(%v{d}) : (i32) -> i32\n", .{ n, input });
                        }
                    } else {
                        const operation = if (signedInteger(from)) "sitofp" else "uitofp";
                        try w.print("      %v{d} = arith.{s} %v{d} : {s} to {s}\n", .{ n, operation, input, registerType(from, profile, native), registerType(to, profile, native) });
                    }
                },
                .float_extend => try w.print(
                    \\      %convert_input{0d} = arith.bitcast %v{1d} : i32 to f32
                    \\      %converted{0d} = arith.extf %convert_input{0d} : f32 to f64
                    \\      %convert_nan{0d} = spirv.IsNan %converted{0d} : f64
                    \\      %canonical_nan{0d} = arith.constant 0x7FF8000000000000 : f64
                    \\      %v{0d} = arith.select %convert_nan{0d}, %canonical_nan{0d}, %converted{0d} : f64
                    \\
                , .{ n, f.unaryOf(inst).index() }),
                .float_truncate => try w.print(
                    \\      %converted{0d} = arith.truncf %v{1d} : f64 to f32
                    \\      %convert_nan{0d} = spirv.IsNan %converted{0d} : f32
                    \\      %converted_bits{0d} = arith.bitcast %converted{0d} : f32 to i32
                    \\      %canonical_nan{0d} = arith.constant 2143289344 : i32
                    \\      %v{0d} = arith.select %convert_nan{0d}, %canonical_nan{0d}, %converted_bits{0d} : i32
                    \\
                , .{ n, f.unaryOf(inst).index() }),
                .neg => {
                    const input = f.unaryOf(inst).index();
                    if (signedInteger(f.typeOf(inst))) {
                        const ty = registerType(f.typeOf(inst), profile, native);
                        try w.print("      %zero{d} = arith.constant 0 : {s}\n      %v{d} = arith.subi %zero{d}, %v{d} : {s}\n", .{ n, ty, n, n, input, ty });
                        continue;
                    }
                    if (f.typeOf(inst) == .f64) {
                        try w.print(
                            \\      %sign{0d} = arith.constant -9223372036854775808 : i64
                            \\      %input_bits{0d} = arith.bitcast %v{1d} : f64 to i64
                            \\      %toggled{0d} = arith.xori %input_bits{0d}, %sign{0d} : i64
                            \\      %v{0d} = arith.bitcast %toggled{0d} : i64 to f64
                            \\
                        , .{ n, input });
                        continue;
                    }
                    try w.print("      %sign{d} = arith.constant -2147483648 : i32\n", .{n});
                    if (profile == .software) {
                        try w.print("      %v{d} = arith.xori %v{d}, %sign{d} : i32\n", .{ n, input, n });
                    } else {
                        try w.print("      %input_bits{d} = arith.bitcast %v{d} : f32 to i32\n", .{ n, input });
                        try w.print("      %toggled{d} = arith.xori %input_bits{d}, %sign{d} : i32\n", .{ n, n, n });
                        try w.print("      %v{d} = arith.bitcast %toggled{d} : i32 to f32\n", .{ n, n });
                    }
                },
                .bit_and, .bit_or, .bit_xor => {
                    const pair = f.binaryOf(inst);
                    const op = switch (f.tagOf(inst)) {
                        .bit_and => "andi",
                        .bit_or => "ori",
                        .bit_xor => "xori",
                        else => unreachable,
                    };
                    try w.print("      %v{d} = arith.{s} %v{d}, %v{d} : i32\n", .{ n, op, pair.lhs.index(), pair.rhs.index() });
                },
                .bit_cast => {
                    const input = f.unaryOf(inst);
                    if (profile == .software) {
                        try w.print("      %v{d} = arith.ori %v{d}, %v{d} : i32\n", .{ n, input.index(), input.index() });
                    } else {
                        try w.print("      %v{d} = arith.bitcast %v{d} : {s} to {s}\n", .{
                            n, input.index(), registerType(f.typeOf(input), profile, native), registerType(f.typeOf(inst), profile, native),
                        });
                    }
                },
                .cmp_eq, .cmp_ne, .cmp_lt, .cmp_le, .cmp_gt, .cmp_ge => {
                    const binary = f.binaryOf(inst);
                    const name = @tagName(f.tagOf(inst))[4..];
                    if (f.typeOf(binary.lhs) == .f32) {
                        try writeHelperCall(w, usage, f, inst, Helper.comparison(f.tagOf(inst)), profile, replay, .all, if (entry_qualified) .both else if (replay) checked_operands[n].operands else .none, .unknown);
                    } else if (f.typeOf(binary.lhs) == .f64) {
                        try w.print("      %v{d} = arith.cmpf {s}{s}, %v{d}, %v{d} : f64\n", .{ n, if (f.tagOf(inst) == .cmp_ne) "u" else "o", name, binary.lhs.index(), binary.rhs.index() });
                    } else {
                        const ty = f.typeOf(binary.lhs);
                        const predicate_prefix = switch (f.tagOf(inst)) {
                            .cmp_eq, .cmp_ne => "",
                            else => if (signedInteger(ty)) "s" else "u",
                        };
                        try w.print("      %v{d} = arith.cmpi {s}{s}, %v{d}, %v{d} : {s}\n", .{ n, predicate_prefix, name, binary.lhs.index(), binary.rhs.index(), registerType(ty, profile, native) });
                    }
                },
                .call => {
                    const call = f.callOf(inst);
                    if (projection != null) try usage.calls.put(gpa, call.func, {});
                    for (call.args, 0..) |arg, i| if (aggregate(module, f.typeOf(arg))) {
                        var name: [64]u8 = undefined;
                        const prefix = try std.fmt.bufPrint(&name, "call{d}_arg{d}", .{ n, i });
                        try writeBufferCopy(w, module, f, prefix, body.addresses[arg.index()].?.buffer, arg, .{ .argument = .{ .call = inst, .index = @intCast(i) } }, null, numericWords(module, f.typeOf(arg)).?, profile);
                    };
                    if (aggregate(module, f.typeOf(inst)))
                        try w.writeAll("      func.call ")
                    else
                        try w.print("      %v{d} = func.call ", .{n});
                    if (entry_qualified) {
                        try w.print("@linea_range_dev{d}", .{call.func.index()});
                    } else if (replay) {
                        try w.print("@linea_replay_dev{d}", .{call.func.index()});
                    } else try writeDeviceName(w, call.func, projection);
                    try w.writeByte('(');
                    for (call.args, 0..) |arg, i| {
                        if (i != 0) try w.writeAll(", ");
                        if (aggregate(module, f.typeOf(arg)))
                            try w.print("%arg{d}_{d}", .{ n, i })
                        else
                            try w.print("%v{d}", .{arg.index()});
                    }
                    if (aggregate(module, f.typeOf(inst))) {
                        if (call.args.len != 0) try w.writeAll(", ");
                        try w.print("%r{d}", .{n});
                    }
                    try w.writeAll(") : (");
                    for (call.args, 0..) |arg, i| {
                        if (i != 0) try w.writeAll(", ");
                        try writeAbiType(w, module, f.typeOf(arg), profile, native);
                    }
                    if (aggregate(module, f.typeOf(inst))) {
                        if (call.args.len != 0) try w.writeAll(", ");
                        try writeAbiType(w, module, f.typeOf(inst), profile, native);
                    }
                    try w.print(") -> {s}\n", .{if (aggregate(module, f.typeOf(inst))) "()" else registerType(f.typeOf(inst), profile, native)});
                    if (aggregate(module, f.typeOf(inst))) try w.print("      %a{d} = arith.constant 0 : i32\n", .{n});
                },
                else => unreachable,
            }
        }
        const term = f.terminatorOf(block);
        switch (f.tagOf(term)) {
            .ret => if (aggregate(module, f.return_type)) {
                const value = f.unaryOf(term);
                var name: [64]u8 = undefined;
                const prefix = try std.fmt.bufPrint(&name, "return{d}", .{term.index()});
                try writeBufferCopy(w, module, f, prefix, body.addresses[value.index()].?.buffer, value, .output, null, numericWords(module, f.return_type).?, profile);
                try w.writeAll("      return\n");
            } else try w.print("      return %v{d} : {s}\n", .{ f.unaryOf(term).index(), registerType(f.return_type, profile, native) }),
            .jump => try w.print("      cf.br ^b{d}\n", .{f.targetOf(term).index()}),
            .branch => {
                const branch = f.branchOf(term);
                if (body.indices.knownBranch(term)) |target| {
                    try w.print("      cf.br ^b{d}\n", .{target.index()});
                } else {
                    if (poll_header) if (body.replay_loop) |replay_loop| {
                        if (block == replay_loop.header) {
                            try w.writeAll("      %exact = spirv.FunctionCall @linea_replay_can_continue() : () -> i1\n");
                            const continuing = if (replay_loop.continue_when) branch.then_block else branch.else_block;
                            const exiting = if (replay_loop.continue_when) branch.else_block else branch.then_block;
                            if (replay_loop.continue_when) {
                                try w.print("      %keep_going = arith.andi %v{d}, %exact : i1\n", .{branch.cond.index()});
                            } else {
                                try w.writeAll("      %true = arith.constant true\n");
                                try w.print("      %loop_condition = arith.xori %v{d}, %true : i1\n", .{branch.cond.index()});
                                try w.writeAll("      %keep_going = arith.andi %loop_condition, %exact : i1\n");
                            }
                            try w.print("      cf.cond_br %keep_going, ^b{d}, ^b{d}\n", .{ continuing.index(), exiting.index() });
                            continue;
                        }
                    };
                    try w.print("      cf.cond_br %v{d}, ^b{d}, ^b{d}\n", .{ branch.cond.index(), branch.then_block.index(), branch.else_block.index() });
                }
            },
            else => unreachable,
        }
    }
    try w.writeAll("    }\n");
}

/// Verify once for the whole device-emission request, before traversing IDs.
/// Source text owns no compiler state and can be serialized by the driver.
pub fn emitAll(gpa: std.mem.Allocator, module: *const Module, sink: *Sink) !?[]Source {
    return emitSources(gpa, module, sink, null);
}

/// Inspection shares admission and emission with production. Only the choice
/// of source definitions versus matching import declarations differs.
pub fn emitAllInspected(gpa: std.mem.Allocator, module: *const Module, sink: *Sink, projection: Projection) !?[]Source {
    std.debug.assert(projection.definitions.len == module.functions.len);
    return emitSources(gpa, module, sink, projection);
}

fn emitSources(gpa: std.mem.Allocator, module: *const Module, sink: *Sink, projection: ?Projection) !?[]Source {
    if (!module.hasGpuSelectors()) return try gpa.alloc(Source, 0);
    if (!try verify(gpa, module, sink)) return null;
    const roots = try candidates(gpa, module);
    defer gpa.free(roots);
    var sources: std.ArrayList(Source) = .empty;
    errdefer {
        for (sources.items) |source| gpa.free(source.mlir);
        sources.deinit(gpa);
    }
    var all: std.ArrayList(Candidate) = .empty;
    defer all.deinit(gpa);
    try all.appendSlice(gpa, roots);
    const paired = try pairs.collect(gpa, module);
    defer gpa.free(paired);
    for (paired) |pair| {
        const first = ElementwiseSignature.ofFunction(module.functionOf(pair.first));
        const second = ElementwiseSignature.ofFunction(module.functionOf(pair.second));
        if ((first.right != .unit) != (pair.kind == .zip_map_typed) or second.left != first.result) continue;
        if (pair.kind.isPointwiseChain()) {
            if (second.right != .unit) continue;
        } else if (second.right != first.result or second.result != first.result) continue;
        try all.append(gpa, .{ .function = pair.first, .kind = pair.kind, .other = pair.second });
    }
    for ([_]Kind{ .matmul, .matmul_f64 }) |kind| {
        const function = module.gpuSelector(kind);
        if (function != .none) try all.append(gpa, .{ .function = function, .kind = kind });
    }
    for (all.items) |root| {
        const matrix = root.kind.base() == .matmul;
        const eager_matrix = matrix and !root.kind.isTyped();
        var kind = root.kind;
        var plan = Plan.forSelector(gpa, module, kind);
        defer plan.deinit();
        if (!eager_matrix and !try plan.admitsCandidate(root)) {
            var admitted = false;
            if (root.typed_fallback) |fallback| {
                kind = fallback;
                plan.deinit();
                plan = Plan.forSelector(gpa, module, kind);
                admitted = try plan.admitsCandidate(root);
            }
            if (!admitted) {
                if (!kind.isTyped()) continue;
                plan.deinit();
                plan = Plan.forSelector(gpa, module, kind);
                plan.native_integers = true;
                if (!try plan.admitsCandidate(root)) continue;
            }
        }
        var usage: DeviceUsage = .{};
        defer usage.deinit(gpa);
        for (std.enums.values(Profile)) |profile| {
            var output = std.Io.Writer.Allocating.init(gpa);
            defer output.deinit();
            const emitted = if (root.other != .none)
                try emitPair(&plan, &output.writer, root, projection, profile, &usage)
            else
                try emit(&plan, &output.writer, root.function, kind, projection, profile, &usage);
            if (!emitted) break;
            const source = try output.toOwnedSlice();
            errdefer gpa.free(source);
            try sources.append(gpa, .{
                .profile = profile,
                .function = root.function,
                .other = root.other,
                .kind = kind,
                .format = if (eager_matrix) .spirv else .staging,
                .mlir = source,
                .strict_f64 = plan.strict_f64,
                .mixed_conversion = plan.mixed_conversion,
                .int64_storage = plan.needsInt64(),
            });
            // Identity, integer-only and division-only bodies share one portable image.
            // Keep the scalar word semantics at the boundary between the two
            // maps, including the rounding and bits of an eager intermediate.
            // Mixed-width matrix epilogues retain the portable image: their
            // current matrix variant ABI also describes classifier dispatch.
            if (kind.isPointwiseChain() or projection != null or plan.strict_f64 or (matrix and plan.native_integers)) break;
            if (!matrix and !plan.integer_to_f32 and usage.helpers.differenceWith(std.EnumSet(Helper).initOne(.div)).count() == 0) break;
        }
    }
    return try sources.toOwnedSlice(gpa);
}

test "device proof checks scalar uses, parameter conventions and complete copy extents" {
    const Harness = @import("../mir/verify.zig").Harness;
    const span = @import("../support/span.zig").Span.empty;
    const Case = enum {
        valid,
        address_comparison,
        address_arithmetic,
        address_negation,
        address_argument,
        address_return,
        address_store,
        address_indirect_store,
        value_load_address,
        inout_parameter,
        stable_parameter,
        boolean_offset,
        misaligned,
        wide_copy,
        wide_destination,
        empty_load,
        empty_store,
        empty_at_end,
        empty_past_end,
        overlapping_copy,
        disjoint_copy,
        identical_copy,
        wide_argument,
        wide_return,
    };
    var unexpected = false;
    for (std.enums.values(Case)) |case| {
        const gpa = std.testing.allocator;
        var b = Mir.Builder.init(gpa);
        defer b.deinit();
        b.return_type = if (case == .wide_return) Harness.float_pair else .f32;
        b.param_count = 1;
        const block = try b.addBlock();
        const param = try b.addLocal(.f32, .value);
        const array_ty = switch (case) {
            .overlapping_copy, .disjoint_copy, .identical_copy => Harness.float_pairs,
            .empty_load, .empty_store => Harness.empty_floats,
            else => Harness.float_pair,
        };
        const array = try b.addLocal(array_ty, .value);
        const value = try b.addInst(block, .{ .tag = .load, .ty = .f32, .span = span, .data = .{ .local = param } });
        const address_ty: TypeId = if (case == .wide_argument or case == .wide_return) Harness.float_pair else .f32;
        const address = try b.addInst(block, .{ .tag = .addr_of, .result_role = .managed_address, .ty = address_ty, .span = span, .data = .{ .local = param } });
        const base = try b.addInst(block, .{ .tag = .addr_of, .result_role = .managed_address, .ty = array_ty, .span = span, .data = .{ .local = array } });
        const byte_offset: u32 = switch (case) {
            .boolean_offset, .identical_copy => 0,
            .misaligned => 2,
            .disjoint_copy, .empty_at_end => 8,
            .empty_past_end => 12,
            else => 4,
        };
        const offset = try b.addInst(block, .{ .tag = .constant, .ty = if (case == .boolean_offset) .bool_ else .u64, .span = span, .data = .{ .constant = byte_offset } });
        const part_ty: TypeId = if (case == .empty_at_end or case == .empty_past_end) Harness.empty_floats else .f32;
        const part = if (case == .empty_load or case == .empty_store) base else try b.addInst(block, .{ .tag = .field_addr, .result_role = .managed_address, .ty = part_ty, .span = span, .data = .{ .field = .{ .base = base, .offset = offset } } });
        var returned = value;
        switch (case) {
            .address_comparison, .address_arithmetic => _ = try b.addInst(block, .{ .tag = if (case == .address_comparison) .cmp_eq else .add, .ty = if (case == .address_comparison) .bool_ else .f32, .span = span, .data = .{ .binary = .{ .lhs = address, .rhs = address } } }),
            .address_negation => _ = try b.addInst(block, .{ .tag = .neg, .ty = .f32, .span = span, .data = .{ .unary = address } }),
            .address_argument, .wide_argument => _ = try b.addCall(block, .value, .f32, span, .at(1), &.{address}),
            .address_return => returned = address,
            .wide_return => returned = address,
            .address_store => _ = try b.addInst(block, .{ .tag = .store, .ty = .f32, .span = span, .data = .{ .store = .{ .local = param, .value = address } } }),
            .address_indirect_store => _ = try b.addInst(block, .{ .tag = .store_indirect, .ty = .f32, .span = span, .data = .{ .binary = .{ .lhs = address, .rhs = address } } }),
            .value_load_address => _ = try b.addInst(block, .{ .tag = .load_indirect, .ty = .f32, .span = span, .data = .{ .unary = value } }),
            .empty_load => _ = try b.addInst(block, .{ .tag = .load_indirect, .ty = .f32, .span = span, .data = .{ .unary = base } }),
            .empty_store => _ = try b.addInst(block, .{ .tag = .store_indirect, .ty = .f32, .span = span, .data = .{ .binary = .{ .lhs = base, .rhs = value } } }),
            .empty_at_end, .empty_past_end => _ = try b.addInst(block, .{ .tag = .copy_value, .ty = Harness.empty_floats, .span = span, .data = .{ .binary = .{ .lhs = base, .rhs = part } } }),
            .wide_destination => _ = try b.addInst(block, .{ .tag = .move_value, .ty = Harness.float_pair, .span = span, .data = .{ .binary = .{ .lhs = address, .rhs = base } } }),
            .wide_copy, .overlapping_copy, .disjoint_copy, .identical_copy => _ = try b.addInst(block, .{ .tag = .copy_value, .ty = Harness.float_pair, .span = span, .data = .{ .binary = .{ .lhs = base, .rhs = if (case == .wide_copy) address else part } } }),
            else => {},
        }
        _ = try b.setTerminator(block, .{ .tag = .ret, .ty = .unit, .span = span, .data = .{ .unary = returned } });
        var callee = Mir.Builder.init(gpa);
        defer callee.deinit();
        callee.param_count = 1;
        callee.return_type = .f32;
        const cb = try callee.addBlock();
        _ = try callee.addLocal(if (case == .wide_argument) Harness.float_pair else .f32, if (case == .wide_argument) .managed_address else .value);
        const zero = try callee.addInst(cb, .{ .tag = .constant, .ty = .f32, .span = span, .data = .{ .constant = 0 } });
        _ = try callee.setTerminator(cb, .{ .tag = .ret, .ty = .unit, .span = span, .data = .{ .unary = zero } });
        const functions = try gpa.dupe(Mir, &.{ try b.finish(block, .from(0)), try callee.finish(cb, .from(0)) });
        var harness = try Harness.initShaped(gpa, functions, &.{ .{}, .{ .conventions = &.{.read} } });
        defer harness.deinit();
        const p = &@constCast(harness.module.types.callable_params)[harness.module.types.get(functions[0].signature).callable.first_param];
        if (case == .inout_parameter) p.convention = .inout;
        if (case == .stable_parameter) p.stable_address = true;
        switch (case) {
            .valid => try std.testing.expect((try harness.run()).ok),
            .address_arithmetic,
            .address_negation,
            .address_argument,
            .address_return,
            .address_store,
            .address_indirect_store,
            .value_load_address,
            .inout_parameter,
            .stable_parameter,
            .wide_copy,
            .wide_argument,
            .wide_return,
            => try std.testing.expect(!(try harness.run()).ok),
            else => {},
        }
        if (case == .valid) {
            // A data-dependent word offset can coincide with a fixed one
            // on some iterations and be disjoint on others.
            const start: Address = .{ .buffer = .{ .local = array } };
            const selected: Address = .{ .buffer = start.buffer, .offset = .{ .min = 0, .max = 4, .alignment = 2 } };
            try std.testing.expect(!start.canCopy(selected, &harness.module, &functions[0], .f32));
            try std.testing.expect(!selected.canCopy(start, &harness.module, &functions[0], .f32));
        }
        var plan: Plan = .{
            .gpa = gpa,
            .module = &harness.module,
            .counts = .{ .gpa = gpa, .module = &harness.module },
        };
        defer plan.deinit();
        const admitted = try plan.admits(.at(0));
        const expected = switch (case) {
            .valid, .disjoint_copy, .identical_copy, .empty_at_end => true,
            else => false,
        };
        if (admitted != expected) {
            std.debug.print("unexpected device admission for {s}: {}\n", .{ @tagName(case), admitted });
            unexpected = true;
        }
    }
    try std.testing.expect(!unexpected);
}
