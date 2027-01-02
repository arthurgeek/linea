//! Extract a *forward* recording program from verified, homogeneous scalar
//! MIR. The tensor library evaluates it and differentiates with GradientTape.
//! No derivative arithmetic or execution of the source callable lives here.
const std = @import("std");
const mir = @import("../mir/mir.zig");
const floating = @import("floating.zig");
const control_flow = @import("../mir/control_flow.zig");
const local_values = @import("../mir/local_values.zig");

const Allocator = std.mem.Allocator;
const Module = mir.Module;
const FunctionId = mir.FunctionId;
const Mir = mir.Mir;
const InstId = mir.InstId;

// The corresponding library reader in std/tensor/scalar_grad.lin uses this
// descriptor ABI. The first two words are node count and result node; each
// subsequent triple records one constant, unary or binary operation. Node zero is
// the input. References always precede the node being constructed.
const Op = enum(u64) { constant = 1, add, subtract, multiply, divide, negate, exp, ln, sqrt };

pub const Program = struct {
    function: FunctionId,
    words: []u64,

    pub fn deinit(self: Program, gpa: Allocator) void {
        gpa.free(self.words);
    }
};

pub fn collect(gpa: Allocator, module: *const Module) ![]Program {
    const functions = try module.addressTakenFunctions(gpa);
    defer gpa.free(functions);
    var programs: std.ArrayList(Program) = .empty;
    errdefer {
        for (programs.items) |program| program.deinit(gpa);
        programs.deinit(gpa);
    }
    for (functions) |id| {
        if (module.isExternal(id)) continue;
        const body = module.functionOf(id);
        if (!scalarCallable(module, body)) continue;
        const words = (try extract(gpa, body, module)) orelse continue;
        errdefer gpa.free(words);
        try programs.append(gpa, .{ .function = id, .words = words });
    }
    return programs.toOwnedSlice(gpa);
}

// Selection and intrinsic wrappers share the same ordinary, read-only
// scalar callable boundary. This deliberately excludes optional/default
// arguments, address-bound parameters, and other callable conventions.
fn scalarCallable(module: *const Module, body: *const Mir) bool {
    if (body.param_count != 1 or body.locals.len == 0 or !body.hasOrdinaryCallableLayout()) return false;
    if (body.return_type != .f32 and body.return_type != .f64) return false;
    if (body.locals[0] != body.return_type) return false;
    const signature = module.types.get(body.signature).callable;
    if (signature.invocation != .read or signature.contracts.len != 0) return false;
    const param = module.types.callableParams(signature)[0];
    return param.convention == .read and !param.stable_address and param.default == .absent;
}

fn prior(values: []const ?u64, operand: InstId) ?u64 {
    if (operand == .none or operand.index() >= values.len) return null;
    return values[operand.index()];
}

fn append(words: *std.ArrayList(u64), gpa: Allocator, op: Op, first: u64, second: u64) !u64 {
    const node = 1 + (words.items.len - 2) / 3;
    try words.appendSlice(gpa, &.{ @intFromEnum(op), first, second });
    return @intCast(node);
}

fn mathOpcode(operation: @import("../support/float_math.zig").Operation) ?Op {
    return switch (operation) {
        .exp => .exp,
        .ln => .ln,
        .sqrt => .sqrt,
        else => null,
    };
}

// A standard scalar method delegates to a private verified math intrinsic.
// Admit that exact identity wrapper structurally. This is constant work per
// call: arbitrary helpers, recursion, storage and effects stay unsupported.
fn mathWrapper(module: *const Module, id: FunctionId) ?Op {
    if (module.isExternal(id)) return null;
    const body = module.functionOf(id);
    if (body.return_type != .f64 or !scalarCallable(module, body) or body.locals.len != 1 or body.slot_roles[0] != .value) return null;
    if (body.blocks.len != 1) return null;
    const instructions = body.instsOf(body.entry);
    if (instructions.len != 2) return null;
    const load, const math = .{ instructions[0], instructions[1] };
    if (body.tagOf(load) != .load or body.localOf(load).index() != 0 or body.tagOf(math) != .float_math) return null;
    const operation = body.floatMathOf(math);
    if (operation.lhs != load or operation.rhs != .none) return null;
    const ret = body.terminatorOf(body.entry);
    if (body.tagOf(ret) != .ret or body.unaryOf(ret) != math) return null;
    return mathOpcode(operation.operation);
}

// This consumes checked MIR, not source syntax. Follow only a single return
// chain of unconditional jumps, reading the shared named-slot snapshots.
// Each instruction and block is visited at most once; all scratch is bounded
// by this function's own locals, instructions and blocks.
fn extract(gpa: Allocator, body: *const Mir, module: ?*const Module) !?[]u64 {
    const ty = body.return_type;
    if (ty != .f32 and ty != .f64) return null;
    if (body.param_count != 1 or body.locals.len == 0 or body.locals[0] != ty) return null;
    for (body.locals, body.slot_roles) |local, role| {
        if (local != ty or role != .value) return null;
    }
    var flow = try control_flow.analyze(gpa, body);
    defer flow.deinit(gpa);
    if (!flow.acyclic()) return null;
    for (flow.reversePostorder()) |block| {
        switch (body.tagOf(body.terminatorOf(block))) {
            .jump, .ret => {},
            else => return null,
        }
    }
    var snapshot = try local_values.analyze(gpa, gpa, body, &flow);
    if (snapshot != .accepted) return null;
    defer snapshot.accepted.deinit(gpa);
    const values = try gpa.alloc(?u64, body.insts.len);
    defer gpa.free(values);
    @memset(values, null);
    var words: std.ArrayList(u64) = .empty;
    defer words.deinit(gpa);
    try words.appendSlice(gpa, &.{ 0, 0 });

    for (flow.reversePostorder()) |block| {
        for (body.instsOf(block)) |id| {
            switch (body.tagOf(id)) {
                .constant => {
                    // Assignment statements can leave an unused unit literal.
                    if (body.typeOf(id) == .unit) continue;
                    if (body.typeOf(id) != ty) return null;
                    const bits = floating.constantBits(body.floatConstantOf(id), if (ty == .f32) 32 else 64);
                    values[id.index()] = try append(&words, gpa, .constant, bits, 0);
                },
                .neg => {
                    // Fold a negative literal by flipping its sign bit.
                    // For any other value keep negation as its own operation:
                    // subtraction from zero changes the meaning of signed zeros.
                    if (body.typeOf(id) != ty or body.resultRoleOf(id) != .value) return null;
                    const source = prior(values, body.unaryOf(id)) orelse return null;
                    if (source != 0) {
                        const at: usize = @intCast(2 + (source - 1) * 3);
                        if (words.items[at] == @intFromEnum(Op.constant)) {
                            const sign: u64 = if (ty == .f32) 1 << 31 else 1 << 63;
                            values[id.index()] = try append(&words, gpa, .constant, words.items[at + 1] ^ sign, 0);
                            continue;
                        }
                    }
                    values[id.index()] = try append(&words, gpa, .negate, source, 0);
                },
                .load => {
                    if (body.typeOf(id) != ty or body.resultRoleOf(id) != .value) return null;
                    const source = switch (snapshot.accepted.loadOf(id)) {
                        .known => |source| source,
                        else => return null,
                    };
                    values[id.index()] = switch (source) {
                        .parameter => |param| if (param.index() == 0) 0 else return null,
                        .instruction => |instruction| prior(values, instruction) orelse return null,
                        .join => return null,
                    };
                },
                .store => {
                    const store = body.storeOf(id);
                    _ = prior(values, store.value) orelse return null;
                },
                .float_math => {
                    if (ty != .f64 or body.typeOf(id) != ty or body.resultRoleOf(id) != .value) return null;
                    const math = body.floatMathOf(id);
                    if (math.rhs != .none) return null;
                    const op = mathOpcode(math.operation) orelse return null;
                    const operand = prior(values, math.lhs) orelse return null;
                    values[id.index()] = try append(&words, gpa, op, operand, 0);
                },
                .call => {
                    if (ty != .f64 or body.typeOf(id) != ty or body.resultRoleOf(id) != .value) return null;
                    const owner = module orelse return null;
                    const call = body.callOf(id);
                    if (call.args.len != 1 or call.initializes != .none or call.forms_columnar_vec) return null;
                    const op = mathWrapper(owner, call.func) orelse return null;
                    const operand = prior(values, call.args[0]) orelse return null;
                    values[id.index()] = try append(&words, gpa, op, operand, 0);
                },
                .add, .sub, .mul, .div => {
                    if (body.typeOf(id) != ty or body.resultRoleOf(id) != .value) return null;
                    const operands = body.binaryOf(id);
                    const left = prior(values, operands.lhs) orelse return null;
                    const right = prior(values, operands.rhs) orelse return null;
                    const op: Op = switch (body.tagOf(id)) {
                        .add => .add,
                        .sub => .subtract,
                        .mul => .multiply,
                        .div => .divide,
                        else => unreachable,
                    };
                    values[id.index()] = try append(&words, gpa, op, left, right);
                },
                else => return null,
            }
        }
        const terminator = body.terminatorOf(block);
        switch (body.tagOf(terminator)) {
            .jump => {},
            .ret => {
                words.items[0] = @intCast(1 + (words.items.len - 2) / 3);
                words.items[1] = prior(values, body.unaryOf(terminator)) orelse return null;
                return try words.toOwnedSlice(gpa);
            },
            // Never speculate about effects, control flow or an unknown
            // derivative. The library receives UnsupportedDerivative.
            else => return null,
        }
    }
    return null;
}

test "scalar recording follows shared slot definitions and preserves constant bits" {
    const gpa = std.testing.allocator;
    for ([_]@import("../sema/types.zig").TypeId{ .f32, .f64 }) |ty| {
        var b = Mir.Builder.init(gpa);
        defer b.deinit();
        const argument = try b.addLocal(ty, .value);
        const local = try b.addLocal(ty, .value);
        b.param_count = 1;
        b.return_type = ty;
        const entry = try b.addBlock();
        const exit = try b.addBlock();
        const x = try b.addInst(entry, .{ .tag = .load, .ty = ty, .span = .empty, .data = .{ .local = argument } });
        const squared = try b.addInst(entry, .{ .tag = .mul, .ty = ty, .span = .empty, .data = .{ .binary = .{ .lhs = x, .rhs = x } } });
        _ = try b.addInst(entry, .{ .tag = .store, .ty = ty, .span = .empty, .data = .{ .store = .{ .local = local, .value = squared } } });
        _ = try b.setTerminator(entry, .{ .tag = .jump, .ty = .unit, .span = .empty, .data = .{ .target = exit } });
        const saved = try b.addInst(exit, .{ .tag = .load, .ty = ty, .span = .empty, .data = .{ .local = local } });
        const zero = try b.addInst(exit, .{ .tag = .constant, .ty = ty, .span = .empty, .data = .{ .constant = 0 } });
        const negative = try b.addInst(exit, .{ .tag = .neg, .ty = ty, .span = .empty, .data = .{ .unary = zero } });
        const result = try b.addInst(exit, .{ .tag = .add, .ty = ty, .span = .empty, .data = .{ .binary = .{ .lhs = saved, .rhs = negative } } });
        _ = try b.setTerminator(exit, .{ .tag = .ret, .ty = .unit, .span = .empty, .data = .{ .unary = result } });
        var body = try b.finish(entry, .from(0));
        defer body.deinit(gpa);
        const words = (try extract(gpa, &body, null)) orelse return error.TestUnexpectedResult;
        defer gpa.free(words);
        const sign: u64 = if (ty == .f32) 1 << 31 else 1 << 63;
        try std.testing.expectEqualSlices(u64, &.{ 5, 4, @intFromEnum(Op.multiply), 0, 0, @intFromEnum(Op.constant), 0, 0, @intFromEnum(Op.constant), sign, 0, @intFromEnum(Op.add), 1, 3 }, words);
    }
}

test "scalar recording refuses cycles and preserves variable negation" {
    const gpa = std.testing.allocator;
    for ([_]bool{ false, true }) |cycle| {
        var b = Mir.Builder.init(gpa);
        defer b.deinit();
        const argument = try b.addLocal(.f32, .value);
        b.param_count = 1;
        b.return_type = .f32;
        const entry = try b.addBlock();
        const x = try b.addInst(entry, .{ .tag = .load, .ty = .f32, .span = .empty, .data = .{ .local = argument } });
        if (cycle) {
            _ = try b.setTerminator(entry, .{ .tag = .jump, .ty = .unit, .span = .empty, .data = .{ .target = entry } });
        } else {
            const negative = try b.addInst(entry, .{ .tag = .neg, .ty = .f32, .span = .empty, .data = .{ .unary = x } });
            _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = .empty, .data = .{ .unary = negative } });
        }
        var body = try b.finish(entry, .from(0));
        defer body.deinit(gpa);
        if (cycle) {
            try std.testing.expect((try extract(gpa, &body, null)) == null);
        } else {
            const words = (try extract(gpa, &body, null)) orelse return error.TestUnexpectedResult;
            defer gpa.free(words);
            try std.testing.expectEqualSlices(u64, &.{ 2, 1, @intFromEnum(Op.negate), 0, 0 }, words);
        }
    }
}

test "scalar recording admits only exact ordinary intrinsic call wrappers" {
    const gpa = std.testing.allocator;
    const types = @import("../sema/types.zig");
    const Math = @import("../support/float_math.zig").Operation;
    var typing = try types.Typing.Builder.init(gpa);
    defer typing.deinit();
    const read_signature = try typing.internCallable(&.{.{
        .spelling = "value",
        .convention = .read,
        .ty = .f64,
        .default = .absent,
    }}, .f64, &.{}, .read);
    const sink_signature = try typing.internCallable(&.{.{
        .spelling = "value",
        .convention = .sink,
        .ty = .f64,
        .default = .absent,
    }}, .f64, &.{}, .read);
    const Case = struct {
        operation: Math,
        expected: ?Op,
        extra_arithmetic: bool = false,
        sink_input: bool = false,
    };
    const cases = [_]Case{
        .{ .operation = .exp, .expected = .exp },
        .{ .operation = .ln, .expected = .ln },
        .{ .operation = .sqrt, .expected = .sqrt },
        .{ .operation = .sin, .expected = null },
        .{ .operation = .exp, .expected = null, .extra_arithmetic = true },
        .{ .operation = .exp, .expected = null, .sink_input = true },
    };
    for (cases) |case| {
        var wrapper = Mir.Builder.init(gpa);
        defer wrapper.deinit();
        const argument = try wrapper.addLocal(.f64, .value);
        wrapper.param_count = 1;
        wrapper.return_type = .f64;
        wrapper.signature = if (case.sink_input) sink_signature else read_signature;
        const entry = try wrapper.addBlock();
        const loaded = try wrapper.addInst(entry, .{ .tag = .load, .ty = .f64, .span = .empty, .data = .{ .local = argument } });
        const operand = if (case.extra_arithmetic) try wrapper.addInst(entry, .{
            .tag = .add,
            .ty = .f64,
            .span = .empty,
            .data = .{ .binary = .{ .lhs = loaded, .rhs = loaded } },
        }) else loaded;
        const calculated = try wrapper.addInst(entry, .{
            .tag = .float_math,
            .ty = .f64,
            .span = .empty,
            .data = .{ .float_math = .{ .operation = case.operation, .lhs = operand, .rhs = .none } },
        });
        _ = try wrapper.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = .empty, .data = .{ .unary = calculated } });
        var target = try wrapper.finish(entry, .from(0));
        defer target.deinit(gpa);

        var functions = [_]Mir{target};
        var names = [_][]const u8{"wrapper"};
        const module: Module = .{
            .functions = &functions,
            .external = &.{false},
            .bytes = &.{},
            .names = &names,
            .origins = &.{},
            .types = typing.view(),
            .layouts = &.{},
            .entry = .none,
        };
        try std.testing.expectEqual(case.expected, mathWrapper(&module, .at(0)));

        var caller = Mir.Builder.init(gpa);
        defer caller.deinit();
        const local = try caller.addLocal(.f64, .value);
        caller.param_count = 1;
        caller.return_type = .f64;
        caller.signature = read_signature;
        const caller_entry = try caller.addBlock();
        const input = try caller.addInst(caller_entry, .{ .tag = .load, .ty = .f64, .span = .empty, .data = .{ .local = local } });
        const result = try caller.addCall(caller_entry, .value, .f64, .empty, .at(0), &.{input});
        _ = try caller.setTerminator(caller_entry, .{ .tag = .ret, .ty = .unit, .span = .empty, .data = .{ .unary = result } });
        var body = try caller.finish(caller_entry, .from(0));
        defer body.deinit(gpa);
        const words = try extract(gpa, &body, &module);
        defer if (words) |owned| gpa.free(owned);
        if (case.expected) |operation| {
            try std.testing.expectEqualSlices(u64, &.{ 2, 1, @intFromEnum(operation), 0, 0 }, words orelse return error.TestUnexpectedResult);
        } else {
            try std.testing.expect(words == null);
        }
    }
}
