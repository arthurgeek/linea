//! Attachment of an immutable checked type artifact to relocated expanded syntax.
const std = @import("std");
const types = @import("types.zig");
const node = @import("../syntax/node.zig");
const relocation_mod = @import("../syntax/relocation.zig");
const Relocation = relocation_mod.Relocation;
const Domain = relocation_mod.Domain;
const Allocator = std.mem.Allocator;

/// Storage belongs to a caller arena; unchanged tables and spellings borrow
/// `saved`, which must outlive this view and any builder reopened from it.
/// Do not call Typing.deinit on this borrowed view. Contextual constraints,
/// capabilities and implementation decisions must be prepared again before
/// checking additional bodies in the attached program.
/// The fields of a saved typing `attach` never reads, each left at its
/// default in the attached one. The implementation, capability and constraint
/// preparations are prepared again for the attached program. The checker
/// settles extern symbols over every declaration of the attached program, so a
/// symbol a later module repeats is grouped with the library's declaration of
/// it. The capability watch is lent only while declared answers are settled,
/// and the open types only while a check runs. The call and implementation
/// indexes are rebuilt from the relocated calls and implementations. The
/// closure and constructor names are computed again for the whole attached
/// program, library included.
pub const unread_fields = [_][]const u8{
    "scoped_capabilities", "prepared_implementations", "implementation_selections", "contextual_constraints", "extern_symbols",
    "capability_watch",    "open_types",               "call_index",                "impl_index",             "closure_names",
    "constructor_names",
};

/// The layout memos of a typing: each entry is an answer only where its stamp
/// (`placed_at` against `generation`, `sorted`, a layout's own generation)
/// says it was computed, and an unstamped entry holds whatever the
/// allocation held. Every one is computed again when it is first read.
pub const layout_memo_fields = [_][]const u8{ "laid_out", "columnar_fields", "offsets", "placed_at", "by_name", "sorted" };

pub fn attach(gpa: Allocator, saved: *const types.Typing, relocation: Relocation) !types.Typing {
    var result = saved.*;
    inline for (std.meta.fields(types.Typing)) |field| {
        try attachField(field, gpa, saved, relocation, &result);
    }
    result.defaults = .{};
    var defaults = saved.defaults.values.iterator();
    while (defaults.next()) |entry| {
        const decl: u32 = @intCast(entry.key_ptr.* >> 32);
        const param: u32 = @truncate(entry.key_ptr.*);
        try result.defaults.note(gpa, rawDecl(relocation, decl), param, entry.value_ptr.*);
    }
    result.impl_index = try types.ImplIndex.build(gpa, result.implementations);
    try result.impl_index.indexGround(gpa, result.implementations, &result);
    result.supply_index = try supplyIndex(gpa, relocation, &saved.supply_index);
    result.call_index = try types.CallIndex.build(gpa, @intCast(result.expr_types.len), &result);
    return result;
}

fn attachField(comptime field: std.builtin.Type.StructField, gpa: Allocator, saved: *const types.Typing, relocation: Relocation, result: *types.Typing) !void {
    const name = field.name;
    if (comptime std.mem.eql(u8, name, "representation_source_owners")) {
        result.representation_source_owners = if (saved.representation_source_owners) |owners|
            try mapMap(gpa, relocation, owners)
        else
            null;
    } else if (comptime in(name, &.{ "columnar_bindings", "columnar_constructions" }) or in(name, &.{
        "literal_values",            "conversion_targets",    "integer_properties",      "length_reads",           "selected_places",         "place_projections",     "swizzles",
        "implicit_test_successes",   "field_names",           "type_selections",         "contract_variants",      "readonly_places",         "carried_places",        "borrowed_temporaries",
        "constant_values",           "contract_parameters",   "variant_uses",            "part_selections",        "interpolation_positions", "refused",               "folded_indices",
        "field_name_spellings",      "traversal_positions",   "expansion_of_impl",       "try_conversions",        "declined_contracts",      "adopted_contracts",     "binding_labels",
        "call_type_defaults",        "type_applications",     "aliased",                 "defaulted_contracts",    "fixed_functions",         "refused_members",       "written_arrays",
        "value_names_in_type_slots", "associated_selections", "bound_admission_sources", "callable_bound_sources", "construction_contexts",   "adopted_preconditions", "written_parameter_sources",
    })) {
        @field(result, name) = try mapMap(gpa, relocation, @field(saved, name));
    } else if (comptime in(name, &.{
        "pool",             "closures",               "closure_release",             "raw_accesses", "float_math", "calls",        "recovered_call_args", "recovered_calls",
        "function_values",  "implementations",        "suppressed_generated_bodies", "projected",    "traversals", "expansions",   "range_places",        "postfix",
        "bound_admissions", "bound_admission_inputs", "named",                       "templates",    "instances",  "owned_bounds", "standins",            "tuple_decls",
        "matrix_decl",      "kept_body_contract",     "sum_declarations",
    })) {
        @field(result, name) = try mapValue(gpa, relocation, @field(saved, name));
    } else if (comptime in(name, &.{ "expr_types", "construction_types" })) {
        @field(result, name) = try dense(gpa, relocation, .exprs, @field(saved, name), types.TypeId.poison);
    } else if (comptime std.mem.eql(u8, name, "written_types")) {
        result.written_types = try dense(gpa, relocation, .tokens, saved.written_types, types.TypeId.poison);
    } else if (comptime std.mem.eql(u8, name, "observation_traits")) {
        result.observation_traits = try dense(gpa, relocation, .decls, saved.observation_traits, false);
    } else if (comptime std.mem.eql(u8, name, "impl_of_decl")) {
        result.impl_of_decl = try dense(gpa, relocation, .decls, saved.impl_of_decl, std.math.maxInt(u32));
    } else if (comptime in(name, &.{ "decl_returns", "decl_signatures" })) {
        @field(result, name).entries = try dense(gpa, relocation, .decls, @field(saved, name).entries, types.TypeId.poison);
    } else if (comptime std.mem.eql(u8, name, "declared_requirements")) {
        result.declared_requirements = try dense(gpa, relocation, .decls, saved.declared_requirements, types.CapabilityRequirement.unrestricted);
    } else if (comptime std.mem.eql(u8, name, "declared_traits")) {
        result.declared_traits = try dense(gpa, relocation, .decls, saved.declared_traits, @as([]const types.BoundTrait, &.{}));
    } else if (comptime std.mem.eql(u8, name, "declared_callables")) {
        result.declared_callables = try dense(gpa, relocation, .decls, saved.declared_callables, @as([]const types.TypeId, &.{}));
    } else if (comptime in(name, &unread_fields)) {
        @field(result, name) = field.defaultValue().?;
    } else if (comptime in(name, &layout_memo_fields)) {
        // These are mutable layout scratch even on an otherwise immutable Typing.
        @field(result, name) = try gpa.dupe(std.meta.Elem(field.type), @field(saved, name));
    } else if (comptime in(name, &.{ "supply_index", "defaults" })) {
        // Rebuilt below from relocated semantic records.
    } else if (comptime in(name, &.{
        "capabilities",               "dependency_containment", "writer_containment",    "unshareable_containment", "constant_texts",        "constant_pool",   "constant_materializations", "variants",           "fields",
        "interpolations",             "interpolation_pieces",   "interpolation_formats", "interpolation_borrows",   "interpolation_of",      "callable_params", "closure_args",              "template_of",        "module_paths",
        "instance_args",              "instance_of",            "owned_names",           "owned_contracts",         "owned_callable_bounds", "from_end",        "binding_types",             "generation",         "standin_args",
        "type_application_arguments", "associated_arguments",   "associated_admissions", "bound_admission_starts",  "standin_of",            "broken_types",    "alike_sources",             "templates_complete",
    })) {
        // Type, binding, closure, string and compact semantic-run IDs stay fixed.
    } else @compileError("classify retained Typing field: " ++ name);
}

fn in(comptime name: []const u8, comptime names: []const []const u8) bool {
    inline for (names) |candidate| if (std.mem.eql(u8, name, candidate)) return true;
    return false;
}

fn rawDecl(r: Relocation, value: u32) u32 {
    return @intFromEnum(r.id(node.DeclId, @enumFromInt(value)));
}

fn rawExpr(r: Relocation, value: u32) u32 {
    return @intFromEnum(r.id(node.ExprId, @enumFromInt(value)));
}

fn hasPointers(comptime T: type) bool {
    return switch (@typeInfo(T)) {
        .pointer => true,
        .@"struct" => |info| blk: {
            inline for (info.fields) |field| if (hasPointers(field.type)) break :blk true;
            break :blk false;
        },
        .@"union" => |info| blk: {
            inline for (info.fields) |field| if (hasPointers(field.type)) break :blk true;
            break :blk false;
        },
        .optional => |info| hasPointers(info.child),
        else => false,
    };
}

pub fn mapValue(gpa: Allocator, r: Relocation, value: anytype) Allocator.Error!@TypeOf(value) {
    const T = @TypeOf(value);
    if (T == types.Type) {
        var result = value;
        if (result == .parameter) {
            result.parameter.owner = rawDecl(r, value.parameter.owner);
            result.parameter.traits = try mapValue(gpa, r, value.parameter.traits);
        }
        return result;
    }
    if (comptime !hasPointers(T)) return r.value(value);
    var result: T = switch (@typeInfo(T)) {
        .pointer => |info| blk: {
            if (info.size != .slice) @compileError("unexpected pointer in retained semantic record");
            if (info.child == u8 or info.child == types.TypeId or info.child == types.FieldOrdinal) break :blk value;
            const mapped = try gpa.alloc(info.child, value.len);
            for (value, mapped) |old, *new| new.* = try mapValue(gpa, r, old);
            break :blk mapped;
        },
        .@"struct" => |info| blk: {
            var mapped = value;
            inline for (info.fields) |field| @field(mapped, field.name) = try mapValue(gpa, r, @field(value, field.name));
            break :blk mapped;
        },
        .@"union" => switch (value) {
            inline else => |payload, tag| @unionInit(T, @tagName(tag), try mapValue(gpa, r, payload)),
        },
        .optional => if (value) |some| try mapValue(gpa, r, some) else null,
        else => r.value(value),
    };
    if (T == types.Implementation or T == types.Standin or T == types.CallImpl) result.trait = rawDecl(r, value.trait);
    if (T == types.CallImpl) result.call = rawExpr(r, value.call);
    return result;
}

fn dense(gpa: Allocator, r: Relocation, comptime domain: Domain, values: anytype, fill: std.meta.Elem(@TypeOf(values))) ![]std.meta.Elem(@TypeOf(values)) {
    const T = std.meta.Elem(@TypeOf(values));
    if (values.len == 0) return &.{};
    const cut = @field(r.source, @tagName(domain));
    const destination = @field(r.destination, @tagName(domain));
    std.debug.assert(destination >= cut);
    const count = @max(values.len, cut) + (destination - cut);
    const result = try gpa.alloc(T, count);
    @memset(result, fill);
    for (values, 0..) |value, i| result[r.index(domain, @intCast(i))] = try mapValue(gpa, r, value);
    return result;
}

fn mapMap(gpa: Allocator, r: Relocation, source: anytype) !@TypeOf(source) {
    var result: @TypeOf(source) = .empty;
    var it = source.iterator();
    while (it.next()) |entry| try result.put(gpa, try mapValue(gpa, r, entry.key_ptr.*), try mapValue(gpa, r, entry.value_ptr.*));
    return result;
}

fn supplyIndex(gpa: Allocator, r: Relocation, source: *const types.SupplyIndex) !types.SupplyIndex {
    var result: types.SupplyIndex = .{};
    var entries = source.member_of.iterator();
    while (entries.next()) |entry| {
        const impl = rawDecl(r, @intCast(entry.key_ptr.* >> 32));
        const sig = rawDecl(r, @truncate(entry.key_ptr.*));
        try result.member_of.put(gpa, (@as(u64, impl) << 32) | sig, rawDecl(r, entry.value_ptr.*));
    }
    const by_sig = try gpa.alloc(u32, source.by_sig.len);
    for (source.by_sig, by_sig) |old, *new| new.* = rawDecl(r, old);
    result.by_sig = by_sig;
    const sig_of = try dense(gpa, r, .decls, source.sig_of, types.SupplyIndex.absent);
    for (sig_of) |*sig| sig.* = rawDecl(r, sig.*);
    result.sig_of = sig_of;
    if (source.sig_starts.len > 0) {
        const starts = try gpa.alloc(u32, sig_of.len + 1);
        const cut = r.source.decls;
        const gap = r.destination.decls - cut;
        for (starts, 0..) |*start, i| {
            const old = if (i < cut) i else if (i < cut + gap) cut else i - gap;
            start.* = source.sig_starts[@min(old, source.sig_starts.len - 1)];
        }
        result.sig_starts = starts;
    }
    return result;
}

test "retained typing relocates generated semantic records without changing type handles" {
    const testing = std.testing;
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var returns = [_]types.TypeId{ .u8, .u8, .u8 };
    var saved: types.Typing = .{
        .pool = &.{.{ .parameter = .{ .name = "T", .owner = 2, .index = 0, .traits = &.{.{ .trait = .at(2) }} } }},
        .variants = .empty,
        .fields = .empty,
        .expr_types = &.{ .u8, .u8, .u8, .u8 },
        .binding_types = .empty,
        .decl_returns = .{ .entries = &returns },
        .calls = &.{.{ .at = .at(3), .target = .{ .declared = .at(2) }, .signature = .u8, .args = &.{.at(2)} }},
        .postfix = &.{.{ .call = .at(3), .args = &.{.at(2)} }},
        .projected = &.{.{ .at = .at(2), .expansion = 0 }},
        .range_places = &.{.{ .at = .at(2), .first = 9 }},
        .expansions = &.{
            .{
                .member = .at(2),
                .path = .none,
                .receiver = types.Expansion.no_binding,
                .index = types.Expansion.no_binding,
                .impl_args = &.{ .u8, .u16 },
                .delegation = .{ .field_name = @as(@import("../support/interner.zig").StringId, @enumFromInt(7)), .field = 2, .field_type = .u16, .key_type = .u64, .backing = 1, .backing_args = &.{.u8} },
            },
            .{ .member = .at(1), .path = .at(3), .receiver = 2, .index = 3 },
            .{
                .member = .at(2),
                .path = .none,
                .receiver = types.Expansion.no_binding,
                .index = types.Expansion.no_binding,
                .delegation = .{ .field_name = @as(@import("../support/interner.zig").StringId, @enumFromInt(7)), .field = 0, .field_type = .u16, .key_type = .u64, .deferred_trait = .at(2) },
            },
            .{
                .member = .at(2),
                .path = .none,
                .receiver = types.Expansion.no_binding,
                .index = types.Expansion.no_binding,
                .delegation = .{ .owner = .at(2), .field_type = .u16, .key_type = .u64, .deferred_trait = .at(2) },
            },
        },
        .traversals = &.{
            .{ .at = .at(2), .decl = .at(2), .impl_args = &.{.u16}, .positions = .{ .array = .{ .key = .u64, .length = .u16, .iterator = .u32 } } },
            .{ .at = .at(3), .decl = .at(1), .positions = .{ .expression = .at(3) } },
        },
        .standins = &.{.{ .trait = 2, .member = .at(2), .held = .u8, .ty = .u8, .named = "Item" }},
    };
    const sqrt_index = @intFromEnum(@import("../support/float_math.zig").Operation.sqrt);
    saved.float_math.declarations[sqrt_index] = .at(2);
    saved.matrix_decl = .at(2);
    try saved.literal_values.put(gpa, .at(2), .{ .integer = 7 });
    try saved.swizzles.put(gpa, .at(3), .{ .base = .at(2), .receiver = .u16, .observations = 1, .lanes = .{ 2, 0, 0, 0 }, .count = 2 });
    try saved.contract_variants.put(gpa, .at(2), .{ .receiver = .u16, .ordinal = @enumFromInt(3) });
    try saved.traversal_positions.put(gpa, .at(2), .{ .array = .{ .key = .u64, .length = .u16, .iterator = .u32 } });
    try saved.traversal_positions.put(gpa, .at(1), .{ .expression = .at(3) });
    try saved.expansion_of_impl.put(gpa, .at(2), 2);
    try saved.try_conversions.put(gpa, .at(3), .{ .trait = .at(2), .member = .at(1), .source = .u8, .target = .u16 });
    try saved.defaults.note(gpa, 2, 9, .{ .value = .{ .integer = 11 } });
    saved.supply_index = try types.SupplyIndex.build(gpa, 3, &.{.{ .impl = .at(1), .sig = .at(2), .member = .at(0) }});
    const r: Relocation = .{
        .source = .{ .decls = 2, .exprs = 2, .tokens = 2 },
        .destination = .{ .decls = 5, .exprs = 4, .tokens = 6 },
    };
    const attached = try attach(gpa, &saved, r);
    try testing.expectEqual(node.DeclId.at(5), attached.float_math.declarations[sqrt_index]);
    try testing.expectEqual(node.DeclId.at(5), attached.matrix_decl);
    try testing.expectEqual(node.DeclId.at(2), saved.matrix_decl);
    try testing.expectEqual(node.DeclId.at(2), saved.float_math.declarations[sqrt_index]);
    try testing.expectEqual(@as(u32, 5), attached.pool[0].parameter.owner);
    try testing.expectEqual(node.DeclId.at(5), attached.pool[0].parameter.traits[0].trait);
    try testing.expectEqual(@as(usize, 6), attached.expr_types.len);
    try testing.expectEqual(types.TypeId.poison, attached.expr_types[2]);
    try testing.expectEqual(types.TypeId.u8, attached.expr_types[4]);
    const swizzle = attached.swizzles.get(.at(5)).?;
    try testing.expectEqual(node.ExprId.at(4), swizzle.base);
    try testing.expectEqual(types.TypeId.u16, swizzle.receiver);
    try testing.expectEqual(@as(u32, 1), swizzle.observations);
    try testing.expectEqual(@as(u8, 2), swizzle.count);
    try testing.expectEqualSlices(u8, &.{ 2, 0, 0, 0 }, &swizzle.lanes);
    const call = attached.call_index.callOf(&attached, .at(5)).?;
    try testing.expectEqual(node.DeclId.at(5), call.target.declared);
    try testing.expectEqual(node.ExprId.at(4), call.args[0]);
    try testing.expectEqual(types.TypeId.u8, call.signature);
    try testing.expectEqual(node.ExprId.at(5), attached.postfix[0].call);
    try testing.expectEqual(node.ExprId.at(4), attached.projected[0].at);
    try testing.expectEqual(node.ExprId.at(4), attached.range_places[0].at);
    try testing.expectEqual(@as(u32, 9), attached.range_places[0].first);
    try testing.expectEqual(@as(u32, 5), attached.standins[0].trait);
    const delegated = attached.expansions[0];
    try testing.expectEqual(node.DeclId.at(5), delegated.member);
    try testing.expectEqual(node.ExprId.none, delegated.path);
    try testing.expectEqual(types.Expansion.no_binding, delegated.receiver);
    try testing.expectEqual(types.Expansion.no_binding, delegated.index);
    try testing.expectEqualSlices(types.TypeId, &.{ .u8, .u16 }, delegated.impl_args);
    try testing.expectEqual(@as(u32, 7), @intFromEnum(delegated.delegation.?.field_name.?));
    try testing.expectEqual(@as(?u32, 2), delegated.delegation.?.field);
    try testing.expectEqual(types.TypeId.u16, delegated.delegation.?.field_type);
    try testing.expectEqual(types.TypeId.u64, delegated.delegation.?.key_type);
    try testing.expectEqual(@as(?u32, 1), delegated.delegation.?.backing);
    try testing.expectEqualSlices(types.TypeId, &.{.u8}, delegated.delegation.?.backing_args);
    try testing.expectEqual(node.DeclId.at(1), attached.expansions[1].member);
    try testing.expectEqual(node.ExprId.at(5), attached.expansions[1].path);
    try testing.expectEqual(@as(u32, 2), attached.expansions[1].receiver);
    try testing.expectEqual(@as(u32, 3), attached.expansions[1].index);
    try testing.expectEqual(node.DeclId.at(5), attached.expansions[2].delegation.?.deferred_trait.?);
    try testing.expectEqual(@as(u32, 2), attached.expansion_of_impl.get(.at(5)).?);
    try testing.expectEqualDeep(types.TryConversion{ .trait = .at(5), .member = .at(1), .source = .u8, .target = .u16 }, attached.try_conversions.get(.at(5)).?);
    try testing.expectEqual(node.DeclId.at(2), saved.expansions[2].delegation.?.deferred_trait.?);
    try testing.expectEqual(node.DeclId.at(5), attached.expansions[3].delegation.?.owner.?);
    try testing.expect(attached.expansions[3].delegation.?.field == null);
    try testing.expect(attached.expansions[3].delegation.?.field_name == null);
    try testing.expectEqual(node.DeclId.at(5), attached.traversals[0].decl);
    try testing.expectEqual(node.ExprId.at(4), attached.traversals[0].at);
    try testing.expectEqualSlices(types.TypeId, &.{.u16}, attached.traversals[0].impl_args);
    try testing.expectEqualDeep(saved.traversals[0].positions.array, attached.traversals[0].positions.array);
    try testing.expectEqual(node.ExprId.at(5), attached.traversals[1].positions.expression);
    try testing.expectEqual(node.DeclId.at(1), attached.traversals[1].decl);
    try testing.expectEqualDeep(saved.traversal_positions.get(.at(2)).?.array, attached.traversal_positions.get(.at(5)).?.array);
    try testing.expect(!attached.traversal_positions.contains(.at(2)));
    try testing.expectEqual(node.ExprId.at(5), attached.traversal_positions.get(.at(1)).?.expression);
    try testing.expectEqual(node.DeclId.at(2), saved.expansions[0].member);
    try testing.expectEqual(node.ExprId.at(3), saved.traversal_positions.get(.at(1)).?.expression);
    try testing.expectEqual(@as(i128, 7), attached.literal_values.get(.at(4)).?.integer);
    try testing.expectEqualDeep(types.VariantIdentity{ .receiver = .u16, .ordinal = @enumFromInt(3) }, attached.contract_variants.get(.at(6)).?);
    try testing.expect(!attached.contract_variants.contains(.at(2)));
    try testing.expectEqualDeep(types.VariantIdentity{ .receiver = .u16, .ordinal = @enumFromInt(3) }, saved.contract_variants.get(.at(2)).?);
    try testing.expectEqual(@as(i128, 11), attached.defaults.get(5, 9).?.value.integer);
    try testing.expectEqual(node.DeclId.at(0), attached.supply_index.memberOf(.at(1), .at(5)).?);
    try testing.expectEqualSlices(u32, &.{0}, attached.supply_index.membersOf(.at(5)));
    try testing.expectEqual(node.DeclId.at(5), attached.supply_index.signatureOf(.at(0)).?);
    try testing.expectEqual(@as(u32, 2), saved.pool[0].parameter.owner);
    try testing.expectEqual(node.ExprId.at(3), saved.calls[0].at);
}

test "type application recipes relocate fresh syntax and retain prefix identities" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var saved: types.Typing = .{ .pool = &.{}, .variants = .empty, .fields = .empty, .expr_types = &.{}, .binding_types = .empty, .decl_returns = .{ .entries = &.{} } };
    const prefix: types.TypeApplication = .{ .declaration = .at(1), .within = .at(0), .written = .{ .start = 0, .end = 2 }, .parameter_count = 2 };
    const fresh: types.TypeApplication = .{ .declaration = .at(2), .within = .at(3), .written = .{ .start = 2, .end = 4 }, .parameter_count = 2 };
    try saved.type_applications.put(gpa, .at(1), prefix);
    try saved.type_applications.put(gpa, .at(2), fresh);
    const relocation: Relocation = .{ .source = .{ .decls = 2, .tokens = 2, .type_refs = 2 }, .destination = .{ .decls = 5, .tokens = 6, .type_refs = 7 } };
    const attached = try attach(gpa, &saved, relocation);
    try std.testing.expectEqualDeep(prefix, attached.typeApplicationAt(.at(1)).?);
    try std.testing.expectEqualDeep(types.TypeApplication{ .declaration = .at(5), .within = .at(6), .written = .{ .start = 7, .end = 9 }, .parameter_count = 2 }, attached.typeApplicationAt(.at(6)).?);
    try std.testing.expect(attached.typeApplicationAt(.at(2)) == null);
    try std.testing.expectEqualDeep(fresh, saved.typeApplicationAt(.at(2)).?);
}

test "construction contexts relocate fresh source recipes and retain prefix identities" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var saved: types.Typing = .{ .pool = &.{}, .variants = .empty, .fields = .empty, .expr_types = &.{}, .binding_types = .empty, .decl_returns = .{ .entries = &.{} } };
    const prefix: types.ConstructionContext = .{ .written = .{ .reference = .{ .at = .at(1), .name = .at(1), .args = .{ .start = 0, .end = 2 } }, .within = .at(0) } };
    const fresh: types.ConstructionContext = .{ .written = .{ .reference = .{ .at = .at(2), .name = .at(2), .args = .{ .start = 2, .end = 4 }, .length = .at(3) }, .within = .at(3) } };
    try saved.construction_contexts.put(gpa, .at(1), prefix);
    try saved.construction_contexts.put(gpa, .at(2), fresh);
    try saved.construction_contexts.put(gpa, .at(3), .{ .component = .{ .construction = .at(2), .part = .{ .field = @enumFromInt(1) } } });
    try saved.construction_contexts.put(gpa, .at(4), .{ .component = .{ .construction = .at(1), .part = .element } });
    try saved.construction_contexts.put(gpa, .at(5), .{ .argument = .{ .call = .at(3), .argument = .at(1) } });
    try saved.construction_contexts.put(gpa, .at(6), .{ .argument = .{ .call = .at(1), .argument = .at(3) } });
    try saved.construction_contexts.put(gpa, .at(7), .{ .component = .{ .construction = .at(3), .part = .{ .payload = .{ .variant = @enumFromInt(2), .field = @enumFromInt(1) } } } });
    try saved.construction_contexts.put(gpa, .at(8), .{ .component = .{ .construction = .at(3), .part = .callable_result } });
    const attached = try attach(gpa, &saved, .{ .source = .{ .decls = 2, .exprs = 2, .tokens = 2, .type_refs = 2 }, .destination = .{ .decls = 5, .exprs = 6, .tokens = 6, .type_refs = 7 } });
    try std.testing.expectEqualDeep(prefix, attached.constructionContextOf(.at(1)).?);
    try std.testing.expectEqualDeep(types.ConstructionContext{ .written = .{ .reference = .{ .at = .at(6), .name = .at(6), .args = .{ .start = 7, .end = 9 }, .length = .at(7) }, .within = .at(6) } }, attached.constructionContextOf(.at(6)).?);
    try std.testing.expectEqualDeep(types.ConstructionContext{ .component = .{ .construction = .at(6), .part = .{ .field = @enumFromInt(1) } } }, attached.constructionContextOf(.at(7)).?);
    try std.testing.expectEqualDeep(types.ConstructionContext{ .component = .{ .construction = .at(1), .part = .element } }, attached.constructionContextOf(.at(8)).?);
    try std.testing.expectEqualDeep(types.ConstructionContext{ .argument = .{ .call = .at(7), .argument = .at(1) } }, attached.constructionContextOf(.at(9)).?);
    try std.testing.expectEqualDeep(types.ConstructionContext{ .argument = .{ .call = .at(1), .argument = .at(7) } }, attached.constructionContextOf(.at(10)).?);
    try std.testing.expectEqualDeep(types.ConstructionContext{ .component = .{ .construction = .at(7), .part = .{ .payload = .{ .variant = @enumFromInt(2), .field = @enumFromInt(1) } } } }, attached.constructionContextOf(.at(11)).?);
    try std.testing.expectEqualDeep(types.ConstructionContext{ .component = .{ .construction = .at(7), .part = .callable_result } }, attached.constructionContextOf(.at(12)).?);
    try std.testing.expect(attached.constructionContextOf(.at(2)) == null);
    try std.testing.expectEqualDeep(fresh, saved.constructionContextOf(.at(2)).?);
}

test "call type default sources relocate formal and declaration owners independently" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var saved: types.Typing = .{ .pool = &.{}, .variants = .empty, .fields = .empty, .expr_types = &.{}, .binding_types = .empty, .decl_returns = .{ .entries = &.{} } };
    try saved.call_type_defaults.put(gpa, .{ .call = .at(1), .owner = .at(1), .ordinal = 0 }, .{ .declaration = .at(1), .ordinal = 1 });
    try saved.call_type_defaults.put(gpa, .{ .call = .at(2), .owner = .at(2), .ordinal = 1 }, .{ .declaration = .at(3), .ordinal = 0 });
    const relocation: Relocation = .{ .source = .{ .decls = 2, .exprs = 2 }, .destination = .{ .decls = 5, .exprs = 6 } };
    const attached = try attach(gpa, &saved, relocation);
    try std.testing.expectEqualDeep(types.DefaultSource{ .declaration = .at(1), .ordinal = 1 }, attached.callTypeDefault(.at(1), .at(1), 0).?);
    try std.testing.expectEqualDeep(types.DefaultSource{ .declaration = .at(6), .ordinal = 0 }, attached.callTypeDefault(.at(6), .at(5), 1).?);
    try std.testing.expect(attached.callTypeDefault(.at(2), .at(2), 1) == null);
    try std.testing.expectEqualDeep(types.DefaultSource{ .declaration = .at(3), .ordinal = 0 }, saved.callTypeDefault(.at(2), .at(2), 1).?);
}

test "associated selection recipes relocate syntax without changing argument runs" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var saved: types.Typing = .{ .pool = &.{}, .variants = .empty, .fields = .empty, .expr_types = &.{}, .binding_types = .empty, .decl_returns = .{ .entries = &.{} } };
    saved.associated_arguments = &.{ .u8, .u16, .u32 };
    const prefix: types.AssociatedSelectionRecord = .{
        .trait = .at(1),
        .receiver = .u8,
        .member = .at(0),
        .within = .at(1),
        .arguments = .{ .start = 0, .end = 1 },
    };
    const fresh: types.AssociatedSelectionRecord = .{
        .trait = .at(2),
        .receiver = .u64,
        .member = .at(3),
        .within = .at(4),
        .arguments = .{ .start = 1, .end = 3 },
        .source_bound = .{ .trait = .at(3), .within = .at(4), .written = .{ .named = .{ .name = .at(3), .args = .{ .start = 2, .end = 4 } } } },
    };
    try saved.associated_selections.put(gpa, .at(1), prefix);
    try saved.associated_selections.put(gpa, .at(2), fresh);
    const relocation: Relocation = .{ .source = .{ .decls = 2, .tokens = 2, .type_refs = 2 }, .destination = .{ .decls = 5, .tokens = 6, .type_refs = 7 } };
    const attached = try attach(gpa, &saved, relocation);
    try std.testing.expectEqualDeep(prefix, attached.associated_selections.get(.at(1)).?);
    const mapped = attached.associatedSelectionAt(.at(6)).?;
    try std.testing.expectEqual(node.DeclId.at(5), mapped.trait);
    try std.testing.expectEqual(node.DeclId.at(6), mapped.member);
    try std.testing.expectEqual(node.DeclId.at(7), mapped.within);
    try std.testing.expectEqual(types.TypeId.u64, mapped.receiver);
    try std.testing.expectEqualSlices(types.TypeId, &.{ .u16, .u32 }, mapped.args);
    try std.testing.expectEqual(node.DeclId.at(6), mapped.source_bound.?.trait);
    try std.testing.expectEqual(node.DeclId.at(7), mapped.source_bound.?.within);
    try std.testing.expectEqual(@as(u32, 7), mapped.source_bound.?.written.named.name.index());
    try std.testing.expectEqual(@as(u32, 7), mapped.source_bound.?.written.named.args.start);
    try std.testing.expectEqual(@as(u32, 9), mapped.source_bound.?.written.named.args.end);
    try std.testing.expect(attached.associatedSelectionAt(.at(2)) == null);
    try std.testing.expectEqualDeep(fresh, saved.associated_selections.get(.at(2)).?);
    try std.testing.expectEqualSlices(types.TypeId, saved.associated_arguments, attached.associated_arguments);
}

test "bound admission graphs relocate recipes and owners preserving state IDs" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var saved: types.Typing = .{ .pool = &.{}, .variants = .empty, .fields = .empty, .expr_types = &.{}, .binding_types = .empty, .decl_returns = .{ .entries = &.{} } };
    saved.bound_admissions = &.{.{ .owner = .{ .parameter = .{ .declaration = .at(3), .ordinal = 1 } }, .representative = .at(4), .trait = .at(3), .args = &.{.u16}, .through_growing = false }};
    saved.bound_admission_inputs = &.{.{
        .to = @enumFromInt(0),
        .source = .{ .inherited = .{
            .from = @enumFromInt(0),
            .within = .at(3),
            .written = .{ .named = .{ .name = .at(4), .args = .{ .start = 2, .end = 3 } } },
        } },
    }};
    saved.bound_admission_starts = &.{ 0, 1 };
    saved.associated_admissions = &.{@enumFromInt(0)};
    try saved.bound_admission_sources.put(gpa, .{ .parameter = .{ .declaration = .at(3), .ordinal = 1 } }, &.{.{ .ordinary = @enumFromInt(0) }});
    const relocated = try attach(gpa, &saved, .{ .source = .{ .decls = 2, .tokens = 2, .type_refs = 2 }, .destination = .{ .decls = 5, .tokens = 6, .type_refs = 7 } });
    const id: types.BoundAdmissionId = @enumFromInt(0);
    const state = relocated.admission(id);
    try std.testing.expectEqual(node.DeclId.at(6), state.owner.parameter.declaration);
    try std.testing.expectEqual(node.DeclId.at(6), state.trait);
    try std.testing.expectEqual(@import("../lexer/token.zig").TokenId.at(8), state.representative);
    try std.testing.expectEqualSlices(types.TypeId, &.{.u16}, state.args);
    const edge = relocated.admissionInputs(id)[0].source.inherited;
    try std.testing.expectEqual(id, edge.from);
    try std.testing.expectEqual(node.DeclId.at(6), edge.within);
    try std.testing.expectEqual(@import("../lexer/token.zig").TokenId.at(8), edge.written.named.name);
    try std.testing.expectEqual(@as(u32, 7), edge.written.named.args.start);
    try std.testing.expectEqual(@as(u32, 8), edge.written.named.args.end);
    try std.testing.expect(relocated.bound_admission_sources.contains(.{ .parameter = .{ .declaration = .at(6), .ordinal = 1 } }));
    try std.testing.expectEqual(node.DeclId.at(3), saved.admission(id).trait);
}

test "logical type application argument runs preserve indices during source relocation" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var saved: types.Typing = .{ .pool = &.{}, .variants = .empty, .fields = .empty, .expr_types = &.{}, .binding_types = .empty, .decl_returns = .{ .entries = &.{} } };
    saved.type_application_arguments = &.{ .u8, .u16, .u32 };
    const prefix: types.TypeApplication = .{ .declaration = .at(1), .within = .at(0), .written = .{ .start = 0, .end = 2 }, .parameter_count = 1, .logical_arguments = .{ .start = 0, .end = 1 } };
    const fresh: types.TypeApplication = .{ .declaration = .at(2), .within = .at(3), .written = .{ .start = 2, .end = 4 }, .parameter_count = 2, .logical_arguments = .{ .start = 1, .end = 3 } };
    try saved.type_applications.put(gpa, .at(1), prefix);
    try saved.type_applications.put(gpa, .at(2), fresh);
    try saved.type_applications.put(gpa, .at(0), .{ .declaration = .at(1), .within = .at(0), .written = .empty, .parameter_count = 0, .logical_arguments = .{ .start = 3, .end = 3 } });
    try saved.type_applications.put(gpa, .at(3), .{ .declaration = .at(2), .within = .at(3), .written = .empty, .parameter_count = 1 });
    const relocation: Relocation = .{ .source = .{ .decls = 2, .tokens = 2, .type_refs = 2 }, .destination = .{ .decls = 5, .tokens = 6, .type_refs = 7 } };
    const attached = try attach(gpa, &saved, relocation);
    try std.testing.expectEqualDeep(prefix, attached.typeApplicationAt(.at(1)).?);
    try std.testing.expectEqual(node.DeclId.at(5), attached.typeApplicationAt(.at(6)).?.declaration);
    try std.testing.expectEqual(node.DeclId.at(6), attached.typeApplicationAt(.at(6)).?.within);
    try std.testing.expectEqual(@as(u32, 7), attached.typeApplicationAt(.at(6)).?.written.start);
    try std.testing.expectEqualSlices(types.TypeId, &.{ .u16, .u32 }, attached.typeApplicationArgumentsAt(.at(6)).?);
    try std.testing.expectEqualSlices(types.TypeId, &.{.u8}, attached.typeApplicationArgumentsAt(.at(1)).?);
    try std.testing.expectEqual(@as(usize, 0), attached.typeApplicationArgumentsAt(.at(0)).?.len);
    try std.testing.expect(attached.typeApplicationArgumentsAt(.at(7)) == null);
    try std.testing.expectEqualDeep(fresh, saved.typeApplicationAt(.at(2)).?);
}

test "columnar binding and construction modes survive source relocation" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var saved: types.Typing = .{ .pool = &.{}, .variants = .empty, .fields = .empty, .expr_types = &.{}, .binding_types = .empty, .decl_returns = .{ .entries = &.{} } };
    try saved.columnar_bindings.put(gpa, .at(0), .columnar);
    try saved.columnar_bindings.put(gpa, .at(2), .columnar_range);
    try saved.columnar_constructions.put(gpa, .at(3), .columnar_vec);
    const attached = try attach(gpa, &saved, .{
        .source = .{ .exprs = 3 },
        .destination = .{ .exprs = 5 },
    });
    try std.testing.expectEqual(@as(?types.ArrayStorage, .columnar), attached.columnar_bindings.get(.at(0)));
    try std.testing.expectEqual(@as(?types.ArrayStorage, .columnar_range), attached.columnar_bindings.get(.at(2)));
    try std.testing.expectEqual(@as(?types.ArrayStorage, .columnar_vec), attached.columnar_constructions.get(.at(5)));
    try std.testing.expect(attached.columnar_constructions.get(.at(3)) == null);
}

test "method bound provenance call relocation preserves admission IDs" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var saved: types.Typing = .{ .pool = &.{}, .variants = .empty, .fields = .empty, .expr_types = &.{}, .binding_types = .empty, .decl_returns = .{ .entries = &.{} } };
    saved.calls = &.{.{ .at = .at(3), .target = .{ .declared = .at(3) }, .signature = .u8, .args = &.{}, .trait_bound_admissions = &.{@enumFromInt(0)} }};
    saved.bound_admissions = &.{.{ .owner = .{ .parameter = .{ .declaration = .at(3), .ordinal = 1 } }, .representative = .at(4), .trait = .at(3), .args = &.{.u16}, .through_growing = false }};
    const relocated = try attach(gpa, &saved, .{ .source = .{ .decls = 2, .exprs = 2, .tokens = 2 }, .destination = .{ .decls = 5, .exprs = 6, .tokens = 6 } });
    try std.testing.expectEqual(node.ExprId.at(7), relocated.calls[0].at);
    try std.testing.expectEqual(node.DeclId.at(6), relocated.calls[0].target.declared);
    try std.testing.expectEqualSlices(types.BoundAdmissionId, saved.calls[0].trait_bound_admissions, relocated.calls[0].trait_bound_admissions);
    try std.testing.expect(saved.calls[0].trait_bound_admissions.ptr != relocated.calls[0].trait_bound_admissions.ptr);
    try std.testing.expectEqual(node.DeclId.at(6), relocated.admission(relocated.calls[0].trait_bound_admissions[0]).trait);
    try std.testing.expectEqual(node.DeclId.at(3), saved.admission(saved.calls[0].trait_bound_admissions[0]).trait);
}

test "callable bound sources relocate source owners while preserving semantic admission IDs" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var saved: types.Typing = .{ .pool = &.{}, .variants = .empty, .fields = .empty, .expr_types = &.{}, .binding_types = .empty, .decl_returns = .{ .entries = &.{} } };
    const prefix: types.CallableBoundSource = .{ .signature = .u8, .written = .{ .named = .{ .name = .at(1), .args = .empty } }, .within = .at(1) };
    const fresh: types.CallableBoundSource = .{ .signature = .u16, .written = .{ .named = .{ .name = .at(4), .args = .{ .start = 2, .end = 3 } } }, .within = .at(3), .via = @enumFromInt(7) };
    try saved.callable_bound_sources.put(gpa, .{ .declaration = .at(1) }, &.{prefix});
    try saved.callable_bound_sources.put(gpa, .{ .parameter = .{ .declaration = .at(3), .ordinal = 2 } }, &.{fresh});
    const attached = try attach(gpa, &saved, .{ .source = .{ .decls = 2, .tokens = 2, .type_refs = 2 }, .destination = .{ .decls = 5, .tokens = 6, .type_refs = 7 } });
    const original = saved.callableBoundSourcesOf(.{ .parameter = .{ .declaration = .at(3), .ordinal = 2 } });
    const retained = attached.callableBoundSourcesOf(.{ .parameter = .{ .declaration = .at(6), .ordinal = 2 } });
    try std.testing.expectEqual(@as(usize, 1), retained.len);
    try std.testing.expect(retained.ptr != original.ptr);
    try std.testing.expectEqualDeep(prefix, attached.callableBoundSourcesOf(.{ .declaration = .at(1) })[0]);
    try std.testing.expectEqualDeep(fresh, original[0]);
    try std.testing.expectEqual(types.TypeId.u16, retained[0].signature);
    try std.testing.expectEqual(node.DeclId.at(6), retained[0].within);
    try std.testing.expectEqual(@import("../lexer/token.zig").TokenId.at(8), retained[0].written.named.name);
    try std.testing.expectEqual(@as(u32, 7), retained[0].written.named.args.start);
    try std.testing.expectEqual(@as(u32, 8), retained[0].written.named.args.end);
    try std.testing.expectEqual(types.BoundAdmissionId, @TypeOf(retained[0].via.?));
    try std.testing.expectEqual(@as(usize, 7), retained[0].via.?.index());
}

test "synthetic Self sources relocate token and lexical owner independently" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var saved: types.Typing = .{ .pool = &.{}, .variants = .empty, .fields = .empty, .expr_types = &.{}, .binding_types = .empty, .decl_returns = .{ .entries = &.{} } };
    try saved.written_parameter_sources.put(gpa, .{ .at = .at(1), .within = .at(1) }, .{ .owner = .at(1), .ordinal = 2 });
    try saved.written_parameter_sources.put(gpa, .{ .at = .at(4), .within = .at(3) }, .{ .owner = .at(4), .ordinal = 5 });
    const attached = try attach(gpa, &saved, .{ .source = .{ .decls = 2, .tokens = 2 }, .destination = .{ .decls = 5, .tokens = 6 } });
    try std.testing.expectEqualDeep(types.WrittenParameterSource{ .owner = .at(1), .ordinal = 2 }, attached.writtenParameterSource(.at(1), .at(1)).?);
    try std.testing.expectEqualDeep(types.WrittenParameterSource{ .owner = .at(7), .ordinal = 5 }, attached.writtenParameterSource(.at(8), .at(6)).?);
    try std.testing.expect(attached.writtenParameterSource(.at(8), .at(3)) == null);
    try std.testing.expectEqualDeep(types.WrittenParameterSource{ .owner = .at(4), .ordinal = 5 }, saved.writtenParameterSource(.at(4), .at(3)).?);
    var extended = attached;
    try extended.written_parameter_sources.put(gpa, .{ .at = .at(9), .within = .at(6) }, .{ .owner = .at(7), .ordinal = 8 });
    try std.testing.expect(saved.writtenParameterSource(.at(9), .at(6)) == null);
}

test "retained representation source owners relocate with explicit availability" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var saved: types.Typing = .{ .pool = &.{}, .variants = .empty, .fields = .empty, .expr_types = &.{}, .binding_types = .empty, .decl_returns = .{ .entries = &.{} } };
    const relocation: Relocation = .{ .source = .{ .decls = 2 }, .destination = .{ .decls = 5 } };
    const unknown = try attach(gpa, &saved, relocation);
    try std.testing.expect(unknown.representationSourceOwners() == null);
    saved.representation_source_owners = types.RepresentationSourceOwners.empty;
    const empty = try attach(gpa, &saved, relocation);
    try std.testing.expectEqual(@as(usize, 0), empty.representationSourceOwners().?.count());
    try saved.representation_source_owners.?.put(gpa, .at(1), {});
    try saved.representation_source_owners.?.put(gpa, .at(3), {});
    try saved.representation_source_owners.?.put(gpa, .none, {});
    const attached = try attach(gpa, &saved, relocation);
    const original = saved.representationSourceOwners().?;
    const mapped = attached.representationSourceOwners().?;
    try std.testing.expectEqual(@as(usize, 3), mapped.count());
    try std.testing.expect(mapped.contains(.at(1)) and mapped.contains(.at(6)) and mapped.contains(.none));
    try std.testing.expect(!mapped.contains(.at(3)));
    try std.testing.expect(original.contains(.at(3)) and !original.contains(.at(6)));
    try std.testing.expect(original.getPtr(.at(1)).? != mapped.getPtr(.at(1)).?);
}

test "kept body contract ordinals remain local through typed attachment" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var saved: types.Typing = .{ .pool = &.{}, .variants = .empty, .fields = .empty, .expr_types = &.{}, .binding_types = .empty, .decl_returns = .{ .entries = &.{} } };
    const expected: types.KeptBodyContract = .{ .body_parameter = 3, .body_address = @enumFromInt(7) };
    saved.kept_body_contract = expected;
    saved.raw_accesses = .{ .keep_body = .at(1), .take_kept_body = .at(3), .kept = .at(4), .address = .at(0) };
    const attached = try attach(gpa, &saved, .{ .source = .{ .decls = 2, .tokens = 2 }, .destination = .{ .decls = 5, .tokens = 6 } });
    try std.testing.expectEqualDeep(expected, attached.kept_body_contract.?);
    try std.testing.expectEqual(node.DeclId.at(1), attached.raw_accesses.keep_body);
    try std.testing.expectEqual(node.DeclId.at(6), attached.raw_accesses.take_kept_body);
    try std.testing.expectEqual(node.DeclId.at(7), attached.raw_accesses.kept);
    try std.testing.expectEqual(node.DeclId.at(0), attached.raw_accesses.address);
    var independent = attached;
    independent.kept_body_contract = .{ .body_parameter = 5, .body_address = @enumFromInt(9) };
    try std.testing.expectEqualDeep(expected, saved.kept_body_contract.?);
    try std.testing.expectEqual(@as(u32, 5), independent.kept_body_contract.?.body_parameter);
}

test "kept body contract attachment owns caller arena allocations" {
    // This is the role admitted by the accepted task-source producer gate.
    // The role contains no allocation; the nonempty retained source table
    // exercises the real attach transaction's caller-owned arena allocation.
    const expected: types.KeptBodyContract = .{ .body_parameter = 1, .body_address = @enumFromInt(0) };
    var saved: types.Typing = .{ .pool = &.{}, .variants = .empty, .fields = .empty, .expr_types = &.{}, .binding_types = .empty, .decl_returns = .{ .entries = &.{} } };
    saved.kept_body_contract = expected;
    saved.raw_accesses = .{ .keep_body = .at(1), .take_kept_body = .at(3), .kept = .at(4), .address = .at(0) };
    defer saved.written_parameter_sources.deinit(std.testing.allocator);
    try saved.written_parameter_sources.put(std.testing.allocator, .{ .at = .at(1), .within = .at(1) }, .{ .owner = .at(1), .ordinal = 2 });
    try saved.written_parameter_sources.put(std.testing.allocator, .{ .at = .at(4), .within = .at(3) }, .{ .owner = .at(4), .ordinal = 5 });
    const Probe = struct {
        fn run(backing: Allocator, original: *const types.Typing) !void {
            var arena = std.heap.ArenaAllocator.init(backing);
            defer arena.deinit();
            const gpa = arena.allocator();
            var attached = try attach(gpa, original, .{ .source = .{ .decls = 2, .tokens = 2 }, .destination = .{ .decls = 5, .tokens = 6 } });
            try std.testing.expectEqualDeep(original.kept_body_contract.?, attached.kept_body_contract.?);
            try std.testing.expectEqual(node.DeclId.at(6), attached.raw_accesses.take_kept_body);
            try std.testing.expectEqual(node.DeclId.at(7), attached.raw_accesses.kept);
            const fresh = attached.writtenParameterSource(.at(8), .at(6)).?;
            try std.testing.expectEqualDeep(types.WrittenParameterSource{ .owner = .at(7), .ordinal = 5 }, fresh);
            try std.testing.expect(attached.written_parameter_sources.getPtr(.{ .at = .at(8), .within = .at(6) }).? != original.written_parameter_sources.getPtr(.{ .at = .at(4), .within = .at(3) }).?);
            try attached.written_parameter_sources.put(gpa, .{ .at = .at(9), .within = .at(6) }, .{ .owner = .at(7), .ordinal = 8 });
            attached.kept_body_contract = null;
            try std.testing.expect(original.kept_body_contract != null);
            try std.testing.expect(original.writtenParameterSource(.at(9), .at(6)) == null);
        }
    };
    var measured = std.testing.FailingAllocator.init(std.testing.allocator, .{ .resize_fail_index = 0 });
    try Probe.run(measured.allocator(), &saved);
    const positions = measured.allocations;
    try std.testing.expect(positions != 0);
    try std.testing.expectEqual(measured.allocated_bytes, measured.freed_bytes);
    var recovered: usize = 0;
    for (0..positions + 1) |position| {
        var failing = std.testing.FailingAllocator.init(std.testing.allocator, .{ .fail_index = position, .resize_fail_index = 0 });
        if (Probe.run(failing.allocator(), &saved)) |_| {
            if (position < positions) recovered += 1;
        } else |err| {
            try std.testing.expect(err == error.OutOfMemory);
            try std.testing.expect(position < positions);
        }
        try std.testing.expectEqual(position < positions, failing.has_induced_failure);
        try std.testing.expectEqual(failing.allocated_bytes, failing.freed_bytes);
        try std.testing.expectEqualDeep(expected, saved.kept_body_contract.?);
        try std.testing.expectEqual(@as(usize, 2), saved.written_parameter_sources.count());
    }
    std.debug.print("kept body attach arena failures: positions={d}, recovered={d}; role/query allocate nothing\n", .{ positions, recovered });
}

test "attached typing owns its qualified field layout memo" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var b = try types.Typing.Builder.init(gpa);
    const particle = try b.addStruct("Particle", .copyable, &.{
        .{ .name = "id", .ty = .u8 },
        .{ .name = "mass", .ty = .u64 },
        .{ .name = "kind", .ty = .u8 },
    });
    const pair = try b.arrayOf(particle, 2);
    const holder = try b.addStruct("Holder", .copyable, &.{
        .{ .name = "particles", .ty = pair, .layout = .columnar },
        .{ .name = "tag", .ty = .u8 },
    });
    try b.setExprCount(0);
    const saved = try b.finish(.empty);
    try std.testing.expectEqual(@as(u32, 32), saved.fieldOffset(holder, 1));
    const ordinal = saved.get(holder).struct_.first_field;
    try std.testing.expectEqual(saved.generation, saved.columnar_fields[ordinal].generation);

    const attached = try attach(gpa, &saved, .{ .source = .{}, .destination = .{} });
    attached.columnar_fields[ordinal].generation = 0;
    attached.placed_at[ordinal] = 0;
    try std.testing.expectEqual(saved.generation, saved.columnar_fields[ordinal].generation);
    try std.testing.expectEqual(saved.fieldStorage(holder, 0), attached.fieldStorage(holder, 0));
    try std.testing.expectEqual(@as(u32, 32), attached.fieldOffset(holder, 1));
    try std.testing.expectEqual(attached.generation, attached.columnar_fields[ordinal].generation);
}
