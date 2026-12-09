//! Scalar evaluation of already checked declaration requirements. Selection,
//! expression types and argument order come from the existing semantic tables.
const std = @import("std");
const constfold = @import("constfold.zig");
const types = @import("types.zig");
const node = @import("../syntax/node.zig");
const Ast = @import("../syntax/ast.zig").Ast;
const Resolution = @import("resolve.zig").Resolution;
const ExprId = node.ExprId;

pub const Part = struct {
    expression: ExprId,
    kind: enum { scalar, count_receiver } = .scalar,
};

/// One sparse traversal shared by declaration validation and evaluation.
/// Unsupported actual-value syntax remains unavailable to constant folding.
pub fn collect(gpa: std.mem.Allocator, ast: *const Ast, root: ExprId, parts: *std.ArrayList(Part)) !?ExprId {
    const first = parts.items.len;
    try parts.append(gpa, .{ .expression = root });
    var next = first;
    while (next < parts.items.len) : (next += 1) {
        const expression = parts.items[next].expression;
        switch (ast.exprTag(expression)) {
            .err, .int_literal, .bool_literal, .name_ref, .field => {},
            .grouped, .bit_not, .negate, .not => try parts.append(gpa, .{ .expression = ast.unaryOperand(expression) }),
            .bit_and, .bit_xor, .bit_or, .shift_left, .shift_right, .add, .sub, .mul, .div, .rem, .eq, .ne, .lt, .le, .gt, .ge, .logical_and, .logical_or => {
                const pair = ast.binary(expression);
                try parts.appendSlice(gpa, &.{ .{ .expression = pair.lhs }, .{ .expression = pair.rhs } });
            },
            .call => {
                if (ast.callFallible(expression)) return expression;
                for (ast.call(expression).args) |argument| try parts.append(gpa, .{ .expression = argument });
            },
            else => return expression,
        }
    }
    return null;
}

/// Expand a checked fixed-array count receiver through pure places and literal
/// elements. Both declaration validation and scalar proof consume these same
/// descendants; each appended expression belongs to this receiver alone.
pub fn collectCountReceiver(gpa: std.mem.Allocator, ast: *const Ast, expression: ExprId, parts: *std.ArrayList(Part), typing: anytype, pool: *const types.Typing.Builder, resolution: *const Resolution, fields: *const std.AutoHashMapUnmanaged(@import("../lexer/token.zig").TokenId, types.FieldIdentity)) !bool {
    switch (ast.exprTag(expression)) {
        .name_ref => return true,
        .grouped => try parts.append(gpa, .{ .expression = ast.unaryOperand(expression), .kind = .count_receiver }),
        .field => {
            const binding = resolution.targetOf(expression);
            const constant = binding != .none and resolution.kindOf(binding) == .constant;
            if (!constant and !fields.contains(ast.exprMain(expression))) return false;
            try parts.append(gpa, .{ .expression = ast.unaryOperand(expression), .kind = .count_receiver });
        },
        .array_literal => for (ast.call(expression).args) |element| {
            if (pool.get(typing.exprType(element)) == .array) {
                // A fresh nested literal has scalar leaves. Inserting an
                // aggregate place instead would move ownership into this
                // temporary, even when only its outer extent is observed.
                if (ast.exprTag(ast.withoutGroups(element)) != .array_literal) return false;
                try parts.append(gpa, .{ .expression = element, .kind = .count_receiver });
            } else if (try collect(gpa, ast, element, parts) != null) return false;
        },
        else => return false,
    }
    return true;
}

pub fn operationOperand(ast: *const Ast, expression: ExprId) ExprId {
    return switch (ast.exprTag(expression)) {
        .eq, .ne, .lt, .le, .gt, .ge => ast.binary(expression).lhs,
        else => expression,
    };
}

pub fn checkedOperation(ast: *const Ast, expression: ExprId, ty: types.TypeId) ?constfold.ScalarOperation {
    return switch (ast.exprTag(expression)) {
        .not, .logical_and, .logical_or => if (ty == .bool_) .truth else null,
        .eq, .ne, .lt, .le, .gt, .ge, .bit_and, .bit_xor, .bit_or, .shift_left, .shift_right, .add, .sub, .mul, .div, .rem, .bit_not, .negate => if (ty.bounds()) |range|
            .{ .integer = .{ .min = range.min, .max = range.max } }
        else if (ty == .bool_) .truth else null,
        else => null,
    };
}

fn scalar(value: constfold.Value) ?constfold.ScalarInput {
    return switch (value) {
        .integer => |number| .{ .integer = number },
        .truth => |truth| .{ .truth = truth },
        else => null,
    };
}

/// Known scalar constants are already checked and owned by the semantic
/// producer. Reading that answer never follows its initializer again and never
/// treats an unavailable, aggregate or context-dependent value as a scalar.
pub fn constantInput(resolution: *const Resolution, values: *const std.AutoHashMapUnmanaged(@import("resolve.zig").BindingId, types.ConstantValue), expression: ExprId) ?constfold.ScalarInput {
    const binding = resolution.targetOf(expression);
    if (binding == .none) return null;
    return switch (values.get(binding) orelse return null) {
        .integer => |number| .{ .integer = number },
        .truth => |truth| .{ .truth = truth },
        else => null,
    };
}

/// The lexical environment of the authored requirement, not necessarily the
/// selected implementation body's environment. Every argument is read from
/// the accepted call row; no trait/receiver matching happens here.
pub const CallScope = struct {
    instance: types.Instantiation,
    owned_impl: ?[]types.TypeId = null,

    pub fn deinit(self: *CallScope, gpa: std.mem.Allocator) void {
        gpa.free(self.instance.args);
        if (self.owned_impl) |arguments| gpa.free(arguments);
    }

    pub fn init(gpa: std.mem.Allocator, ast: *const Ast, resolution: *const Resolution, typing: *const types.Typing, pool: *types.Typing.Builder, call: types.NormalizedCall, caller: ?types.Instantiation, body_parameters: types.BodyParameters) !?CallScope {
        if (call.target != .declared) return null;
        const declaration = typing.preconditionSource(call.target.declared);
        if (ast.declPreconditions(declaration).len == 0) return null;
        var parameters = body_parameters;
        var held = if (call.selection.implementation) |record| record.self_ty else types.TypeId.poison;
        var raw_impl = call.selection.impl_args;
        if (resolution.signatures.traitOf(ast, declaration)) |trait| {
            const record = call.selection.implementation orelse
                @panic("compiler defect: accepted trait requirement call has no selected environment");
            if (!record.ofATrait() or record.trait != trait.index())
                @panic("compiler defect: accepted trait requirement call has a different lexical owner");
            parameters = .{ .owner = trait, .provided = true };
            raw_impl = record.args;
        }
        var owned_own: ?[]types.TypeId = null;
        defer if (owned_own) |arguments| gpa.free(arguments);
        var own = call.selection.own_args;
        var owned_impl: ?[]types.TypeId = null;
        errdefer if (owned_impl) |arguments| gpa.free(arguments);
        var impl_arguments = raw_impl;
        if (caller) |under| {
            const substituted_own = try gpa.alloc(types.TypeId, own.len);
            owned_own = substituted_own;
            for (own, substituted_own) |argument, *out| out.* = try under.through(pool, argument);
            own = substituted_own;
            const substituted_impl = try gpa.alloc(types.TypeId, raw_impl.len);
            owned_impl = substituted_impl;
            for (raw_impl, substituted_impl) |argument, *out| out.* = try under.through(pool, argument);
            impl_arguments = substituted_impl;
            held = try under.through(pool, held);
        }
        return .{
            .instance = try parameters.instantiation(gpa, .{ .declaration = declaration }, declaration, own, held, impl_arguments),
            .owned_impl = owned_impl,
        };
    }
};

/// The authored entry's already accepted lexical type environment. Shared by
/// dependency discovery and lowering; parameter-slot remapping stays in lowering.
pub const EntryScope = struct {
    owner: node.DeclId,
    instance: types.Instantiation,
    owned_args: ?[]const types.TypeId = null,
    owned_trait_args: ?[]types.TypeId = null,

    pub fn deinit(self: *EntryScope, gpa: std.mem.Allocator) void {
        if (self.owned_args) |arguments| gpa.free(arguments);
        if (self.owned_trait_args) |arguments| gpa.free(arguments);
    }

    pub fn init(gpa: std.mem.Allocator, ast: *const Ast, resolution: *const Resolution, typing: *const types.Typing, pool: *types.Typing.Builder, entry: types.Instantiation) !?EntryScope {
        if (entry.body != .declaration) return null;
        const declaration = entry.body.declaration;
        const owner = typing.preconditionSource(declaration);
        if (ast.declPreconditions(owner).len == 0) return null;
        if (owner == declaration) return .{ .owner = owner, .instance = entry };
        const implementation = typing.implementationOf(declaration).?;
        const trait_arguments = try gpa.alloc(types.TypeId, implementation.args.len);
        errdefer gpa.free(trait_arguments);
        for (implementation.args, trait_arguments) |argument, *out|
            out.* = try entry.through(pool, argument);
        const trait = resolution.signatures.traitOf(ast, owner).?;
        const parameters: types.BodyParameters = .{ .owner = trait, .provided = true };
        const required = try parameters.instantiation(gpa, entry.body, owner, entry.args, try entry.through(pool, implementation.ty), trait_arguments);
        return .{ .owner = owner, .instance = required, .owned_args = required.args, .owned_trait_args = trait_arguments };
    }
};

/// Borrowed semantic context; only the sparse maps belong to this evaluation.
/// The same evaluator runs before publication and after caller substitution.
pub const Evaluation = struct {
    gpa: std.mem.Allocator,
    ast: *const Ast,
    resolution: *const Resolution,
    typing: *const types.Typing,
    calls: *const types.CallIndex,
    pool: *types.Typing.Builder,
    caller: ?types.Instantiation = null,
    callee: types.Instantiation,
    call: types.NormalizedCall,
    inputs: std.AutoHashMapUnmanaged(ExprId, constfold.ScalarInput) = .empty,
    operations: std.AutoHashMapUnmanaged(ExprId, constfold.ScalarOperation) = .empty,
    conversions: std.AutoHashMapUnmanaged(ExprId, constfold.Range) = .empty,
    actuals: std.AutoHashMapUnmanaged(ExprId, ?constfold.ScalarInput) = .empty,
    actual_memo: constfold.Memo = .empty,
    predicate_memo: constfold.Memo = .empty,

    pub fn deinit(self: *Evaluation) void {
        self.inputs.deinit(self.gpa);
        self.operations.deinit(self.gpa);
        self.conversions.deinit(self.gpa);
        self.actuals.deinit(self.gpa);
        self.actual_memo.deinit(self.gpa);
        self.predicate_memo.deinit(self.gpa);
    }

    fn names(self: *const Evaluation) constfold.Names {
        var result = self.resolution.nameSites();
        result.scalar_ctx = self;
        result.scalar_input = input;
        result.scalar_operation = operation;
        result.scalar_conversion = conversion;
        return result;
    }

    fn input(context: *const anyopaque, expression: ExprId) ?constfold.ScalarInput {
        const self: *const Evaluation = @ptrCast(@alignCast(context));
        return self.inputs.get(expression) orelse constantInput(self.resolution, &self.typing.constant_values, expression);
    }

    fn conversion(context: *const anyopaque, expression: ExprId) ?constfold.Range {
        const self: *const Evaluation = @ptrCast(@alignCast(context));
        return self.conversions.get(expression);
    }

    fn operation(context: *const anyopaque, expression: ExprId) ?constfold.ScalarOperation {
        const self: *const Evaluation = @ptrCast(@alignCast(context));
        return self.operations.get(expression) orelse checkedOperation(self.ast, expression, self.typing.exprType(operationOperand(self.ast, expression)));
    }

    fn through(self: *Evaluation, instance: ?types.Instantiation, ty: types.TypeId) !types.TypeId {
        return if (instance) |under| under.through(self.pool, ty) else ty;
    }

    fn prepare(self: *Evaluation, expression: ExprId, instance: ?types.Instantiation) !void {
        if (self.typing.conversionTarget(expression)) |target| {
            const concrete = try self.through(instance, target);
            if (concrete.bounds()) |range|
                try self.conversions.put(self.gpa, expression, .{ .min = range.min, .max = range.max });
        }
        const ty = try self.through(instance, self.typing.exprType(operationOperand(self.ast, expression)));
        if (checkedOperation(self.ast, expression, ty)) |op| try self.operations.put(self.gpa, expression, op);
        if (self.typing.integerProperty(expression)) |property| {
            const receiver = try self.through(instance, property.receiver);
            if (property.endpoint.value(receiver)) |number| try self.inputs.put(self.gpa, expression, .{ .integer = number });
        }
        if (self.typing.lengthRead(expression)) |length| {
            const substituted = try self.through(instance, length);
            if (self.pool.arrayCount(substituted)) |count| try self.inputs.put(self.gpa, expression, .{ .integer = count });
            return;
        }
    }

    fn prepareCount(self: *Evaluation, expression: ExprId) !void {
        const call = self.calls.callOf(self.typing, expression) orelse return;
        if (call.target != .array_length) return;
        // A known extent cannot erase evaluation of a literal receiver. Pure
        // place reads are total; literals need the canonical evaluator's
        // checked answer under the already prepared scalar substitutions.
        try self.inputs.put(self.gpa, expression, .unavailable);
        const receiver = call.args[0];
        var place = receiver;
        while (self.ast.exprTag(place) == .grouped or self.ast.exprTag(place) == .field)
            place = self.ast.unaryOperand(place);
        if (self.ast.exprTag(place) != .name_ref) {
            const known = try constfold.foldConstant(self.gpa, self.ast, self.names(), &self.predicate_memo, receiver);
            if (known != .aggregate) return;
        }
        const ty = try self.through(self.callee, call.receiver_adjustments[0].?.receiver);
        if (self.pool.get(ty) == .array) {
            if (self.pool.arrayCount(self.pool.get(ty).array.length)) |count|
                try self.inputs.put(self.gpa, expression, .{ .integer = count });
        }
    }

    fn actual(self: *Evaluation, expression: ExprId) !?constfold.ScalarInput {
        if (self.actuals.get(expression)) |cached| return cached;
        var parts: std.ArrayList(Part) = .empty;
        defer parts.deinit(self.gpa);
        _ = try collect(self.gpa, self.ast, expression, &parts);
        for (parts.items) |part| try self.prepare(part.expression, self.caller);
        const known = scalar(try constfold.foldConstant(self.gpa, self.ast, self.names(), &self.actual_memo, expression));
        try self.actuals.put(self.gpa, expression, known);
        return known;
    }

    pub fn value(self: *Evaluation, condition: ExprId) !constfold.Value {
        var parts: std.ArrayList(Part) = .empty;
        defer parts.deinit(self.gpa);
        if (try collect(self.gpa, self.ast, condition, &parts) != null) return .not_constant;
        var next: usize = 0;
        while (next < parts.items.len) : (next += 1) {
            const part = parts.items[next];
            const expression = part.expression;
            if (part.kind == .count_receiver and !try collectCountReceiver(self.gpa, self.ast, expression, &parts, self.typing, self.pool, self.resolution, &self.typing.field_names)) return .not_constant;
            if (self.calls.callOf(self.typing, expression)) |call| {
                if (call.target == .array_length)
                    try parts.append(self.gpa, .{ .expression = call.args[0], .kind = .count_receiver });
            }
            try self.prepare(expression, self.callee);
            if (self.ast.exprTag(expression) != .name_ref) continue;
            const binding = self.resolution.targetOf(expression);
            if (binding == .none or self.resolution.kindOf(binding) != .parameter) continue;
            const owner = self.resolution.parameterOwner(binding);
            if (owner != .declaration or owner.declaration != self.callee.decl) continue;
            const ordinal = self.resolution.paramIndexOf(binding);
            if (ordinal >= self.call.args.len) continue;
            const argument = self.call.args[ordinal];
            // The checked formal is valid scalar syntax even when its actual
            // has no constant value. This preserves ordinary short circuit
            // without admitting effectful syntax into the predicate itself.
            try self.inputs.put(self.gpa, expression, .unavailable);
            if (argument != .none) {
                if (try self.actual(argument)) |known| try self.inputs.put(self.gpa, expression, known);
            } else {
                const parameters = self.pool.callableParams(self.pool.get(self.call.signature).callable);
                if (ordinal < parameters.len and parameters[ordinal].default == .value) {
                    const known = switch (parameters[ordinal].default.value) {
                        .integer => |number| @as(?constfold.ScalarInput, .{ .integer = number }),
                        .truth => |truth| @as(?constfold.ScalarInput, .{ .truth = truth }),
                        else => null,
                    };
                    if (known) |input_value| try self.inputs.put(self.gpa, expression, input_value);
                }
            }
        }
        // Nested receiver counts precede the enclosing literal's proof. No
        // scalar substitution changes after this point, so one memo suffices.
        var pending = parts.items.len;
        while (pending != 0) {
            pending -= 1;
            try self.prepareCount(parts.items[pending].expression);
        }
        return constfold.foldConstant(self.gpa, self.ast, self.names(), &self.predicate_memo, condition);
    }
};
